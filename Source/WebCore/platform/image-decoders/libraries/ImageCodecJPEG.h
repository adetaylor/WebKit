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

// libjpeg's decompression calls for JPEGDecompressor (JPEGDecompressor.swift), one function each.
//
// libjpeg reports a fatal error by calling error_exit, which here longjmps back to the setjmp in the function that
// made the call, so no Swift frame is ever between the two: each function runs one libjpeg call inside its own
// setjmp and returns what happened. A reader whose call failed answers WKJPEGResultError from then on.
//
// The functions that read input take the bytes received so far. libjpeg keeps a pointer into them only during the
// call: each call points the source at them and clears it before returning. The bytes a call is given start with
// the bytes every earlier call was given.

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct WKJPEGReader WKJPEGReader;

typedef enum __attribute__((enum_extensibility(closed))) WKJPEGResult {
    WKJPEGResultDone,
    WKJPEGResultSuspended,
    WKJPEGResultError,
} WKJPEGResult;

// jpeg_consume_input's results, and WKJPEGConsumeError.
typedef enum __attribute__((enum_extensibility(closed))) WKJPEGConsumeResult {
    WKJPEGConsumeSuspended,
    WKJPEGConsumeReachedSOS,
    WKJPEGConsumeReachedEOI,
    WKJPEGConsumeRowCompleted,
    WKJPEGConsumeScanCompleted,
    WKJPEGConsumeError,
} WKJPEGConsumeResult;

typedef enum __attribute__((enum_extensibility(closed))) WKJPEGColorSpace {
    WKJPEGColorSpaceUnknown,
    WKJPEGColorSpaceGrayscale,
    WKJPEGColorSpaceRGB,
    WKJPEGColorSpaceYCbCr,
    WKJPEGColorSpaceCMYK,
    WKJPEGColorSpaceYCCK,
} WKJPEGColorSpace;

// A reader that keeps APP1 markers, and APP2 markers when savesICCMarkers; null when it cannot be made.
WKJPEGReader* _Nullable wkJPEGReaderCreate(bool savesICCMarkers);
void wkJPEGReaderDestroy(WKJPEGReader* _Nonnull);

// jpeg_read_header; when done, also chooses the output: B, G, R, 0xFF for grayscale, RGB and YCbCr, C, M, Y, K
// (inverted, as Adobe writes it) for CMYK and YCCK, and buffered-image mode for a file of several scans.
WKJPEGResult wkJPEGReaderReadHeader(WKJPEGReader* _Nonnull, const uint8_t* _Nullable data, size_t size);
// jpeg_start_decompress, with WebKit's settings: the accurate integer DCT, Floyd-Steinberg dithering, fancy
// upsampling and block smoothing.
WKJPEGResult wkJPEGReaderStartDecompress(WKJPEGReader* _Nonnull, const uint8_t* _Nullable data, size_t size);
// jpeg_read_scanlines of one row into row, which holds rowSize bytes: done with a row of 4 bytes a pixel, suspended
// with none. An error when rowSize is under 4 bytes for each pixel of the row.
WKJPEGResult wkJPEGReaderReadScanline(WKJPEGReader* _Nonnull, const uint8_t* _Nullable data, size_t size, uint8_t* _Nonnull row, size_t rowSize);
WKJPEGConsumeResult wkJPEGReaderConsumeInput(WKJPEGReader* _Nonnull, const uint8_t* _Nullable data, size_t size);
WKJPEGResult wkJPEGReaderStartOutput(WKJPEGReader* _Nonnull, const uint8_t* _Nullable data, size_t size, int scan);
WKJPEGResult wkJPEGReaderFinishOutput(WKJPEGReader* _Nonnull, const uint8_t* _Nullable data, size_t size);
WKJPEGResult wkJPEGReaderFinishDecompress(WKJPEGReader* _Nonnull, const uint8_t* _Nullable data, size_t size);
// Sets output_scanline to 0, for the next output pass of buffered-image mode.
void wkJPEGReaderResetOutputScanline(WKJPEGReader* _Nonnull);

// The decompression object's fields, read after the call that sets each.
WKJPEGColorSpace wkJPEGReaderColorSpace(const WKJPEGReader* _Nonnull);
bool wkJPEGReaderOutputsCMYK(const WKJPEGReader* _Nonnull);
bool wkJPEGReaderBufferedImage(const WKJPEGReader* _Nonnull);
uint32_t wkJPEGReaderImageWidth(const WKJPEGReader* _Nonnull);
uint32_t wkJPEGReaderImageHeight(const WKJPEGReader* _Nonnull);
uint32_t wkJPEGReaderOutputWidth(const WKJPEGReader* _Nonnull);
uint32_t wkJPEGReaderOutputHeight(const WKJPEGReader* _Nonnull);
uint32_t wkJPEGReaderOutputScanline(const WKJPEGReader* _Nonnull);
int wkJPEGReaderInputScanNumber(const WKJPEGReader* _Nonnull);
int wkJPEGReaderOutputScanNumber(const WKJPEGReader* _Nonnull);
// jpeg_input_complete; false once a call has failed.
bool wkJPEGReaderInputComplete(WKJPEGReader* _Nonnull);

// The saved markers, in file order, once the header is read. wkJPEGReaderMarkerData copies marker index's data into
// buffer, which holds bufferSize bytes, and returns how many it copied: the marker's length when it fits, else 0.
size_t wkJPEGReaderMarkerCount(const WKJPEGReader* _Nonnull);
uint8_t wkJPEGReaderMarkerCode(const WKJPEGReader* _Nonnull, size_t index);
size_t wkJPEGReaderMarkerLength(const WKJPEGReader* _Nonnull, size_t index);
size_t wkJPEGReaderMarkerData(const WKJPEGReader* _Nonnull, size_t index, uint8_t* _Nonnull buffer, size_t bufferSize);

#ifdef __cplusplus
}
#endif
