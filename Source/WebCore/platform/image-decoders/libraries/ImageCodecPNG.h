/*
 * Copyright (C) 2026 Apple Inc. All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
 * AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
 * THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
 * BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
 * CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
 * SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
 * INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
 * CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
 * THE POSSIBILITY OF SUCH DAMAGE.
 */

#pragma once

// libpng's progressive reading for PNGReader (PNGReader.swift).
//
// libpng reports a fatal error by calling its error function, which longjmps to the setjmp in
// wkPNGReaderProcess, so no Swift frame is ever between the two: the handler libpng's callbacks call is
// given data only, and calls no libpng function. What the handler asks for (failing, pausing, the gamma) is
// done by the callback after the handler returns.
//
// wkPNGReaderProcess takes the bytes received so far, which start with the bytes every earlier call was given,
// and gives libpng those it has not had. libpng keeps no pointer into them after the call.

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct WKPNGReader WKPNGReader;

typedef enum __attribute__((enum_extensibility(closed))) WKPNGEvent {
    // The info callback: the header chunks before the first IDAT have been read.
    WKPNGEventHeader,
    // The row callback: bytes is the transformed row for image row index, or null for a row this pass leaves
    // unchanged.
    WKPNGEventRow,
    // The user chunk callback, for an acTL, fcTL or fdAT chunk: chunkType is its type, bytes its data.
    WKPNGEventChunk,
} WKPNGEvent;

typedef enum __attribute__((enum_extensibility(closed))) WKPNGReply {
    WKPNGReplyProceed,
    // png_process_data_pause: stop, keeping the position after what has been read.
    WKPNGReplyPause,
    // png_error: decoding failed.
    WKPNGReplyFail,
} WKPNGReply;

typedef enum __attribute__((enum_extensibility(closed))) WKPNGResult {
    WKPNGResultNeedMoreData,
    WKPNGResultPaused,
    WKPNGResultComplete,
    WKPNGResultFailed,
} WKPNGResult;

typedef WKPNGReply (*WKPNGHandler)(void* _Nullable context, WKPNGEvent event, uint32_t index, const uint8_t* _Nullable bytes, size_t length, uint32_t chunkType);

// The image's reader (isFrameStream false): it reports acTL, fcTL and fdAT chunks, and fails on libpng's
// "Missing PLTE before tRNS" warning. An APNG frame's reader (isFrameStream true): it uses data whatever its
// CRCs, and always sets up interlace handling. Null when libpng cannot make one.
WKPNGReader* _Nullable wkPNGReaderCreate(bool isFrameStream);
void wkPNGReaderDestroy(WKPNGReader* _Nonnull);

// png_process_data of the bytes received past those already given; handler is called with context for each
// event until the call returns. A reader whose call failed answers WKPNGResultFailed from then on.
WKPNGResult wkPNGReaderProcess(WKPNGReader* _Nonnull, const uint8_t* _Nullable data, size_t size, WKPNGHandler _Nonnull handler, void* _Nullable context);

// During the header event: the gamma png_set_gamma_fixed is called with once the handler returns.
void wkPNGReaderSetGamma(WKPNGReader* _Nonnull, int32_t screenGamma, int32_t fileGamma);

// The IHDR, once libpng has read it (0 before): from the header event on, as it was then, since
// png_read_update_info changes the info struct to the transformed rows'.
uint32_t wkPNGReaderWidth(const WKPNGReader* _Nonnull);
uint32_t wkPNGReaderHeight(const WKPNGReader* _Nonnull);
int wkPNGReaderBitDepth(const WKPNGReader* _Nonnull);
int wkPNGReaderColorType(const WKPNGReader* _Nonnull);
bool wkPNGReaderInterlaced(const WKPNGReader* _Nonnull);
// The bytes a pixel of the transformed rows has: 4 when the image has alpha or tRNS, else 3.
int wkPNGReaderOutputChannels(const WKPNGReader* _Nonnull);
// The interlace pass of the row being reported.
int wkPNGReaderPass(const WKPNGReader* _Nonnull);

// The PLTE entries (0 without one), copied as R, G, B into buffer of bufferSize bytes; returns the entry count
// copied.
size_t wkPNGReaderPalette(const WKPNGReader* _Nonnull, uint8_t* _Nonnull buffer, size_t bufferSize);
// Whether there is a tRNS; its alpha values (palette images) are copied into buffer and their count returned in
// alphaCount, and its color in red, green, blue and gray.
bool wkPNGReaderTransparency(const WKPNGReader* _Nonnull, uint8_t* _Nonnull buffer, size_t bufferSize, size_t* _Nonnull alphaCount, uint16_t* _Nonnull red, uint16_t* _Nonnull green, uint16_t* _Nonnull blue, uint16_t* _Nonnull gray);
// png_get_gAMA_fixed: whether there is a gamma, and it.
bool wkPNGReaderGamma(const WKPNGReader* _Nonnull, int32_t* _Nonnull gamma);
// png_get_iCCP: the profile's length (0 without one), and the profile, copied into buffer when it fits.
size_t wkPNGReaderICCProfileLength(const WKPNGReader* _Nonnull);
size_t wkPNGReaderICCProfile(const WKPNGReader* _Nonnull, uint8_t* _Nonnull buffer, size_t bufferSize);

#ifdef __cplusplus
}
#endif
