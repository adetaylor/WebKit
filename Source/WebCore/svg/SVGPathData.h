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
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. ``AS IS'' AND ANY
 * EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
 * CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
 * EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
 * PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
 * PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
 * OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
 * OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

#pragma once

#include <cstdint>
#include <span>

namespace WebCore {

// What SVGPathData.swift reads and writes: plain values in spans the C++ caller owns, for the length of one call.
// A call parses path text into at most svgPathChunkRecordLimit command records (a command that starts below the limit may
// finish above it, by at most svgPathMaximumRecordsPerCommand), and the caller replays them into an SVGPathConsumer.
using SVGPathLatin1Span = std::span<const uint8_t>;
using SVGPathUTF16Span = std::span<const char16_t>;
using SVGPathStateSpan = std::span<uint32_t>;
using SVGPathRecordTypeSpan = std::span<uint8_t>;
using SVGPathRecordCoordinateSpan = std::span<float>;
// The records as encodeSVGPathRecords() reads them, which it does not write.
using SVGPathConstRecordTypeSpan = std::span<const uint8_t>;
using SVGPathConstRecordCoordinateSpan = std::span<const float>;

// The bytes of an SVGPathByteStream, and room for the bytes of one SVGPathData.swift writes.
using SVGPathStreamSpan = std::span<const uint8_t>;
using SVGPathOutputSpan = std::span<uint8_t>;

constexpr size_t svgPathChunkRecordLimit = 64;
constexpr size_t svgPathMaximumRecordsPerCommand = 8;
constexpr size_t svgPathRecordCapacity = svgPathChunkRecordLimit + svgPathMaximumRecordsPerCommand;
constexpr size_t svgPathStateSize = 16;
constexpr size_t svgPathTypeBytesPerRecord = 2; // The SVGPathSegType of the consumer call (0 for none), then its flags.
constexpr size_t svgPathCoordinatesPerRecord = 6; // Up to three points, in the order of the consumer call's arguments.
constexpr size_t svgPathMaximumBytesPerRecord = 25; // An SVGPathByteStream's longest segment: a cubic, its type and six floats.

constexpr uint32_t svgPathInvalidBuffers = 0xFFFFFFFF;

// state[0].
constexpr uint32_t svgPathPhaseStart = 0;
constexpr uint32_t svgPathPhaseRunning = 1;
constexpr uint32_t svgPathPhaseDone = 2;
constexpr uint32_t svgPathPhaseFailed = 3;

// The options argument.
constexpr uint32_t svgPathOptionUnaltered = 1;
constexpr uint32_t svgPathOptionCheckForInitialMoveTo = 2;

// A record's flags byte.
constexpr uint8_t svgPathFlagClosed = 1 << 0; // moveTo's `closed`.
constexpr uint8_t svgPathFlagLargeArc = 1 << 1;
constexpr uint8_t svgPathFlagSweep = 1 << 2;
constexpr uint8_t svgPathFlagIncrementSegmentCount = 1 << 6; // Call incrementPathSegmentCount() after this record.
constexpr uint8_t svgPathFlagEndOfCommand = 1 << 7; // Call continueConsuming() after this record; stop if it is false.
constexpr uint8_t svgPathKnownFlags = svgPathFlagClosed | svgPathFlagLargeArc | svgPathFlagSweep | svgPathFlagIncrementSegmentCount | svgPathFlagEndOfCommand;

// blendSVGPathBytes()'s mode, and where its result holds whether the blend succeeded (the count of bytes written is below).
constexpr uint32_t svgPathBlendModeCanBlend = 0;
constexpr uint32_t svgPathBlendModeInterpolate = 1;
constexpr uint32_t svgPathBlendModeAdd = 2;
constexpr unsigned svgPathBlendSucceededShift = 32;

} // namespace WebCore
