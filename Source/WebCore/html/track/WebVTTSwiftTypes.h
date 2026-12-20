/*
 * Copyright (C) 2011, 2013 Google Inc. All rights reserved.
 * Copyright (C) 2012-2026 Apple Inc. All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions are
 * met:
 *
 *     * Redistributions of source code must retain the above copyright
 * notice, this list of conditions and the following disclaimer.
 *     * Redistributions in binary form must reproduce the above
 * copyright notice, this list of conditions and the following disclaimer
 * in the documentation and/or other materials provided with the
 * distribution.
 *     * Neither the name of Google Inc. nor the names of its
 * contributors may be used to endorse or promote products derived from
 * this software without specific prior written permission.
 *
 * THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
 * "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
 * LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
 * A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
 * OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
 * SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
 * LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
 * DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
 * THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
 * OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

#pragma once

#include <cstdint>
#include <span>
#include <wtf/text/Latin1Character.h>

// The types that the Swift WebVTT parsing functions and their C++ callers exchange.

namespace WebCore {

enum class VTTDirectionSetting : uint8_t {
    Horizontal,
    VerticalGrowingLeft,
    VerticalGrowingRight,

    // IDL equivalents:
    EmptyString = Horizontal,
    Rl = VerticalGrowingLeft,
    Lr = VerticalGrowingRight,

    // For static-assert convenience.
    MaxValue = VerticalGrowingRight,
};

enum class VTTLineAlignSetting : uint8_t {
    Start,
    Center,
    End,
};

enum class VTTPositionAlignSetting : uint8_t {
    LineLeft,
    Center,
    LineRight,
    Auto,
};

enum class VTTAlignSetting : uint8_t {
    Start,
    Center,
    End,
    Left,
    Right,

    // For static-assert convenience.
    MaxValue = Right,
};

// A string's characters are passed as a span of their width, to the function for that width.
using WebVTTSpan8 = std::span<const Latin1Character>;
using WebVTTSpan16 = std::span<const char16_t>;

// Where a parser stands in the data it has buffered: position is the index of the first character not yet read, scanned
// is how far the characters from position are known to have no line ending (at least position), and the line read last
// is the characters [start, start + length).
struct WebVTTLineReaderState {
    unsigned position, start, length, scanned;
    bool endOfStream, maybeSkipLF;
};

struct WebVTTTimeStamp {
    unsigned hours, minutes, seconds, milliseconds;
};

// The timestamps of a cue's timings line, each set when it was collected, and the cue's settings, which are the
// characters from settingsStart to the end of the line once both are.
struct WebVTTTimings {
    WebVTTTimeStamp start, end;
    unsigned settingsStart;
    bool hasStart, hasEnd;
};

// The settings found in a cue's settings string: which of the line, the position and the region are there, and whether
// one that is there is not valid. A region id is the characters [regionStart, regionStart + regionLength).
struct WebVTTCueSettings {
    double line, position, size;
    unsigned regionStart, regionLength;
    VTTDirectionSetting writingDirection;
    VTTLineAlignSetting lineAlignment;
    VTTPositionAlignSetting positionAlignment;
    VTTAlignSetting alignment;
    bool snapToLines, hasLine, hasPosition, hasRegion, invalid;
};

// The settings found in a region's settings string: whether there is an id, and whether a setting that is there is not
// valid. An id is the characters [idStart, idStart + idLength).
struct WebVTTRegionSettings {
    double width;
    unsigned lines, idStart, idLength;
    float regionAnchorX, regionAnchorY, viewportAnchorX, viewportAnchorY;
    bool scrollUp, hasId, invalid;
};

} // namespace WebCore
