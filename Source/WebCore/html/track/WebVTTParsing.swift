// Copyright (C) 2011, 2013 Google Inc. All rights reserved.
// Copyright (C) 2013 Cable Television Labs, Inc.
// Copyright (C) 2011-2020 Apple Inc. All rights reserved.
// Copyright (C) 2013, Opera Software ASA. All rights reserved.
// Copyright (C) 2013 Google Inc. All rights reserved.
// Copyright (C) 2014 Apple Inc. All rights reserved.
// Copyright (C) 2011-2023 Apple Inc. All rights reserved.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions are
// met:
//
//     * Redistributions of source code must retain the above copyright
// notice, this list of conditions and the following disclaimer.
//     * Redistributions in binary form must reproduce the above
// copyright notice, this list of conditions and the following disclaimer
// in the documentation and/or other materials provided with the
// distribution.
//     * Neither the name of Google Inc. nor the names of its
// contributors may be used to endorse or promote products derived from
// this software without specific prior written permission.
//
// THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
// "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
// LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
// A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
// OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
// SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
// LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
// DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
// THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
// OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

internal import WebCore_Private.Core.WebVTTSwiftTypes
internal import wtf.Core.StdLibExtras
internal import wtf.Core.Stopwatch

// WebCore_Private.Core's headers use types defined in these JavaScriptCore_Private.Cxx submodules and in
// wtf.Core.Stopwatch.
#if canImport(JavaScriptCore_Private) // Not a module outside Apple platforms, where the headers are textual.
internal import JavaScriptCore_Private.Cxx.Snippet
internal import JavaScriptCore_Private.Cxx.DOMJITCallDOMGetterSnippet
internal import JavaScriptCore_Private.Cxx.WasmInstanceAnchor
internal import JavaScriptCore_Private.Cxx.WasmCalleeGroup
internal import JavaScriptCore_Private.Cxx.WasmModule
internal import JavaScriptCore_Private.Cxx.WasmModuleDebugInfo
#endif

// The functions exposed to C++ only make Spans of their arguments and call a function marked @inline(never). That
// keeps them small enough for link-time optimization to inline them into their C++ callers, where the std::span
// accessors they call are inlined too. The characters passed to each are those of the caller's String, which the caller
// holds, so they stay allocated and unchanged for the call.

// MARK: Lines

// FIXME: Take the characters as Spans when Swift can receive a std::span safely (rdar://186723514).
/// The next line of the data a parser has buffered, for an 8-bit String.
///
/// The line starts at the position in `state`. The characters of a line that is not complete yet are not read: they
/// stay in the buffer, where `state.position` is the index of the first of them.
@_expose(Cxx)
func webVTTNextLine8(
    _ characters: WebCore.WebVTTSpan8,
    _ state: inout WebCore.WebVTTLineReaderState
) -> Bool {
    // Safety: the caller holds the String, so the characters stay allocated and unchanged for the call.
    let span = unsafe Span<WTF.Latin1Character>(_unsafeCxxSpan: characters)
    return nextLine(span, &state)
}

// FIXME: Take the characters as Spans when Swift can receive a std::span safely (rdar://186723514).
/// webVTTNextLine8() for a 16-bit String.
@_expose(Cxx)
func webVTTNextLine16(
    _ characters: WebCore.WebVTTSpan16,
    _ state: inout WebCore.WebVTTLineReaderState
) -> Bool {
    // Safety: the caller holds the String, so the characters stay allocated and unchanged for the call.
    let span = unsafe Span<UInt16>(_unsafeCxxSpan: characters)
    return nextLine(span, &state)
}

@inline(never)
private func nextLine<Unit: HTMLMicrosyntaxCodeUnit>(
    _ buffer: Span<Unit>,
    _ state: inout WebCore.WebVTTLineReaderState
) -> Bool {
    var position = Int(state.position)
    if state.maybeSkipLF {
        // We ran out of data after a CR (U+000D), which means that we may be
        // in the middle of a CRLF pair. If the next character is a LF (U+000A)
        // then skip it, and then (unconditionally) return the buffered line.
        if position < buffer.count {
            if buffer[position].htmlMicrosyntaxCodeUnit == 0x0A {
                position += 1
            }
            state.maybeSkipLF = false
        }
        // If there was no (new) data available, then keep maybeSkipLF set,
        // and fall through all the way down to the EOS check at the end of the function.
    }

    let lineStart = position
    // The characters of a line that has no end yet were scanned by an earlier call: they are not scanned again.
    position = max(position, Int(state.scanned))
    var lineEnd = position
    var shouldReturnLine = false
    var checkForLF = false
    while position < buffer.count {
        let character = buffer[position].htmlMicrosyntaxCodeUnit
        position += 1

        if character == 0x0A || character == 0x0D {
            // We found a line ending. Return the accumulated line.
            shouldReturnLine = true
            checkForLF = character == 0x0D
            break
        }

        lineEnd = position
    }

    if checkForLF {
        // May be in the middle of a CRLF pair.
        if position < buffer.count {
            if buffer[position].htmlMicrosyntaxCodeUnit == 0x0A {
                position += 1
            }
        } else {
            // Check for the newline on the next call (unless we reached EOS, in
            // which case we'll return the contents of the line buffer, and
            // reset state for the next line.)
            state.maybeSkipLF = true
        }
    }

    if state.endOfStream && position == buffer.count {
        // We've reached the end of the stream proper. Emit a line if the
        // current line buffer is non-empty. (Note that if shouldReturnLine is
        // set already, we want to return a line nonetheless.)
        shouldReturnLine = shouldReturnLine || lineEnd > lineStart
    }

    guard shouldReturnLine else {
        state.position = UInt32(truncatingIfNeeded: lineStart)
        state.scanned = UInt32(truncatingIfNeeded: position)
        return false
    }
    state.position = UInt32(truncatingIfNeeded: position)
    state.scanned = state.position
    state.start = UInt32(truncatingIfNeeded: lineStart)
    state.length = UInt32(truncatingIfNeeded: lineEnd - lineStart)
    return true
}

// MARK: Timestamps

// FIXME: Take the characters as Spans when Swift can receive a std::span safely (rdar://186723514).
/// Whether a non-empty 8-bit String starts with a timestamp, which is then in `timeStamp`.
@_expose(Cxx)
func webVTTCollectTimeStamp8(_ characters: WebCore.WebVTTSpan8, _ timeStamp: inout WebCore.WebVTTTimeStamp) -> Bool {
    // Safety: the caller holds the String, so the characters stay allocated and unchanged for the call.
    let span = unsafe Span<WTF.Latin1Character>(_unsafeCxxSpan: characters)
    return collectTimeStamp(span, &timeStamp)
}

// FIXME: Take the characters as Spans when Swift can receive a std::span safely (rdar://186723514).
/// webVTTCollectTimeStamp8() for a 16-bit String.
@_expose(Cxx)
func webVTTCollectTimeStamp16(_ characters: WebCore.WebVTTSpan16, _ timeStamp: inout WebCore.WebVTTTimeStamp) -> Bool {
    // Safety: the caller holds the String, so the characters stay allocated and unchanged for the call.
    let span = unsafe Span<UInt16>(_unsafeCxxSpan: characters)
    return collectTimeStamp(span, &timeStamp)
}

@inline(never)
private func collectTimeStamp<Unit: HTMLMicrosyntaxCodeUnit>(
    _ line: Span<Unit>,
    _ timeStamp: inout WebCore.WebVTTTimeStamp
) -> Bool {
    var input = WebVTTScanner(line)
    guard let found = input.scanTimeStamp() else {
        return false
    }
    timeStamp = found
    return true
}

// FIXME: Take the characters as Spans when Swift can receive a std::span safely (rdar://186723514).
/// The timings of a non-empty 8-bit cue timings line.
@_expose(Cxx)
func webVTTScanTimings8(_ characters: WebCore.WebVTTSpan8, _ timings: inout WebCore.WebVTTTimings) {
    // Safety: the caller holds the String, so the characters stay allocated and unchanged for the call.
    let span = unsafe Span<WTF.Latin1Character>(_unsafeCxxSpan: characters)
    scanTimings(span, &timings)
}

// FIXME: Take the characters as Spans when Swift can receive a std::span safely (rdar://186723514).
/// webVTTScanTimings8() for a 16-bit String.
@_expose(Cxx)
func webVTTScanTimings16(_ characters: WebCore.WebVTTSpan16, _ timings: inout WebCore.WebVTTTimings) {
    // Safety: the caller holds the String, so the characters stay allocated and unchanged for the call.
    let span = unsafe Span<UInt16>(_unsafeCxxSpan: characters)
    scanTimings(span, &timings)
}

@inline(never)
private func scanTimings<Unit: HTMLMicrosyntaxCodeUnit>(_ line: Span<Unit>, _ timings: inout WebCore.WebVTTTimings) {
    var input = WebVTTScanner(line)

    // Collect WebVTT cue timings and settings. (5.3 WebVTT cue timings and settings parsing.)
    // Steps 1 - 3 - Let input be the string being parsed and position be a pointer into input
    input.skipWhile({ $0.htmlMicrosyntaxIsASCIIWhitespace })

    // Steps 4 - 5 - Collect a WebVTT timestamp. If that fails, then abort and return failure. Otherwise, let cue's text track cue start time be the collected time.
    guard let start = input.scanTimeStamp() else {
        return
    }
    timings.start = start
    timings.hasStart = true

    input.skipWhile({ $0.htmlMicrosyntaxIsASCIIWhitespace })

    // Steps 6 - 9 - If the next three characters are not "-->", abort and return failure.
    guard input.scanPrefix("-->") else {
        return
    }

    input.skipWhile({ $0.htmlMicrosyntaxIsASCIIWhitespace })

    // Steps 10 - 11 - Collect a WebVTT timestamp. If that fails, then abort and return failure. Otherwise, let cue's text track cue end time be the collected time.
    guard let end = input.scanTimeStamp() else {
        return
    }
    timings.end = end
    timings.hasEnd = true

    input.skipWhile({ $0.htmlMicrosyntaxIsASCIIWhitespace })

    // Step 12 - Parse the WebVTT settings for the cue (conducted in TextTrackCue).
    timings.settingsStart = UInt32(truncatingIfNeeded: input.position)
}

extension WebVTTScanner {
    fileprivate mutating func scanTimeStamp() -> WebCore.WebVTTTimeStamp? {
        // Collect a WebVTT timestamp (5.3 WebVTT cue timings and settings parsing.)
        // Steps 1 - 4 - Initial checks, let most significant units be minutes.
        // Steps 5 - 7 - Collect a sequence of characters that are 0-9.
        // If not 2 characters or value is greater than 59, interpret as hours.
        let first = scanDigits()
        if first.count == 0 {
            return nil
        }
        let isHoursMode = first.count != 2 || first.value > 59

        // Steps 8 - 11 - Collect the next sequence of 0-9 after ':' (must be 2 chars).
        guard scan(":") else {
            return nil
        }
        let second = scanDigits()
        guard second.count == 2 else {
            return nil
        }

        // Step 12 - Detect whether this timestamp includes hours.
        let hours: UInt32
        let minutes: UInt32
        let seconds: UInt32
        if isHoursMode || match(":") {
            guard scan(":") else {
                return nil
            }
            let third = scanDigits()
            guard third.count == 2 else {
                return nil
            }
            hours = first.value
            minutes = second.value
            seconds = third.value
        } else {
            hours = 0
            minutes = first.value
            seconds = second.value
        }

        // Steps 13 - 17 - Collect next sequence of 0-9 after '.' (must be 3 chars).
        guard scan(".") else {
            return nil
        }
        let fraction = scanDigits()
        guard fraction.count == 3, minutes <= 59, seconds <= 59 else {
            return nil
        }

        return WebCore.WebVTTTimeStamp(hours: hours, minutes: minutes, seconds: seconds, milliseconds: fraction.value)
    }
}

// MARK: Cue settings

// FIXME: Take the characters as Spans when Swift can receive a std::span safely (rdar://186723514).
/// The settings of a non-empty 8-bit cue settings string.
@_expose(Cxx)
func webVTTParseCueSettings8(_ characters: WebCore.WebVTTSpan8, _ settings: inout WebCore.WebVTTCueSettings) {
    // Safety: the caller holds the String, so the characters stay allocated and unchanged for the call.
    let span = unsafe Span<WTF.Latin1Character>(_unsafeCxxSpan: characters)
    parseCueSettings(span, &settings)
}

// FIXME: Take the characters as Spans when Swift can receive a std::span safely (rdar://186723514).
/// webVTTParseCueSettings8() for a 16-bit String.
@_expose(Cxx)
func webVTTParseCueSettings16(_ characters: WebCore.WebVTTSpan16, _ settings: inout WebCore.WebVTTCueSettings) {
    // Safety: the caller holds the String, so the characters stay allocated and unchanged for the call.
    let span = unsafe Span<UInt16>(_unsafeCxxSpan: characters)
    parseCueSettings(span, &settings)
}

// The settings of a cue settings string.
private enum CueSetting {
    case vertical
    case line
    case position
    case size
    case align
    case region
}

extension HTMLMicrosyntaxCodeUnit {
    @inline(always)
    fileprivate var isWebVTTTabOrSpace: Bool {
        htmlMicrosyntaxMatches(" ") || htmlMicrosyntaxMatches("\t")
    }
}

extension WebVTTScanner {
    // A WebVTT percentage: a number, then '%', that is not negative and not above 100.
    @inline(always)
    fileprivate mutating func scanFloatPercentageValue() -> Double? {
        guard let (number, isNegative) = scanDouble() else {
            return nil
        }
        // '%' must be present and at the end of the setting value.
        guard scan("%") else {
            return nil
        }

        if isNegative || number > 100 {
            return nil
        }
        return number
    }

    // Two WebVTT percentages with `delimiter` between them.
    @inline(always)
    fileprivate mutating func scanFloatPercentageValuePair(delimiter: Unicode.Scalar) -> (Double, Double)? {
        guard let firstCoordinate = scanFloatPercentageValue() else {
            return nil
        }

        guard scan(delimiter) else {
            return nil
        }

        guard let secondCoordinate = scanFloatPercentageValue() else {
            return nil
        }
        return (firstCoordinate, secondCoordinate)
    }

    // The name of a cue setting and the ':' after it, or nil when there is none.
    fileprivate mutating func scanCueSettingName() -> CueSetting? {
        let name: CueSetting
        if scanPrefix("vertical") {
            name = .vertical
        } else if scanPrefix("line") {
            name = .line
        } else if scanPrefix("position") {
            name = .position
        } else if scanPrefix("size") {
            name = .size
        } else if scanPrefix("align") {
            name = .align
        } else if scanPrefix("region") {
            name = .region
        } else {
            return nil
        }
        return scan(":") ? name : nil
    }

    // The line setting's value: a number, then an optional '%' and an optional ',' and alignment. nil when it is not valid.
    @inline(always)
    fileprivate mutating func scanLineSetting(
        valueEnd: Int
    ) -> (line: Double, alignment: WebCore.VTTLineAlignSetting, snapToLines: Bool)? {
        guard let (linePosition, isNegative) = scanDouble() else {
            return nil
        }

        var alignment = WebCore.VTTLineAlignSetting.Start
        let isPercentage = scan("%")
        if !isAt(valueEnd) {
            guard scan(",") else {
                return nil
            }

            let alignmentRun = collectUntil { $0.isWebVTTTabOrSpace }
            if scanRun(alignmentRun, "start") {
                alignment = .Start
            } else if scanRun(alignmentRun, "center") {
                alignment = .Center
            } else if scanRun(alignmentRun, "end") {
                alignment = .End
            } else {
                return nil
            }
        }

        if isPercentage && (isNegative || linePosition > 100) {
            return nil
        }
        return (linePosition, alignment, !isPercentage)
    }

    // The position setting's value: a percentage, then an optional ',' and alignment. nil when it is not valid.
    @inline(always)
    fileprivate mutating func scanPositionSetting(
        valueEnd: Int
    ) -> (position: Double, alignment: WebCore.VTTPositionAlignSetting)? {
        // 1. a position value consisting of: a WebVTT percentage.
        guard let position = scanFloatPercentageValue() else {
            return nil
        }

        var alignment = WebCore.VTTPositionAlignSetting.Auto
        // 2. an optional alignment value consisting of:
        if !isAt(valueEnd) {
            // 2.1 A U+002C COMMA character (,).
            guard scan(",") else {
                return nil
            }

            // 2.2 One of the following strings: "line-left", "center", "line-right"
            let alignmentRun = collectUntil { $0.isWebVTTTabOrSpace }
            if scanRun(alignmentRun, "line-left") {
                alignment = .LineLeft
            } else if scanRun(alignmentRun, "center") {
                alignment = .Center
            } else if scanRun(alignmentRun, "line-right") {
                alignment = .LineRight
            } else {
                return nil
            }
        }
        return (position, alignment)
    }
}

@inline(never)
private func parseCueSettings<Unit: HTMLMicrosyntaxCodeUnit>(
    _ characters: Span<Unit>,
    _ settings: inout WebCore.WebVTTCueSettings
) {
    var input = WebVTTScanner(characters)

    while !input.isAtEnd {
        // The WebVTT cue settings part of a WebVTT cue consists of zero or more of the following components, in any order,
        // separated from each other by one or more U+0020 SPACE characters or U+0009 CHARACTER TABULATION (tab) characters.
        input.skipWhile { $0.isWebVTTTabOrSpace }
        if input.isAtEnd {
            break
        }

        // When the user agent is to parse the WebVTT settings given by a string input for a text track cue cue,
        // the user agent must run the following steps:
        // 1. Let settings be the result of splitting input on spaces.
        // 2. For each token setting in the list settings, run the following substeps:
        //    1. If setting does not contain a U+003A COLON character (:), or if the first U+003A COLON character (:)
        //       in setting is either the first or last character of setting, then jump to the step labeled next setting.
        //    2. Let name be the leading substring of setting up to and excluding the first U+003A COLON character (:) in that string.
        let name = input.scanCueSettingName()

        // 3. Let value be the trailing substring of setting starting from the character immediately after the first U+003A COLON character (:) in that string.
        let valueRun = input.collectUntil { $0.isWebVTTTabOrSpace }

        switch name {
        case .vertical:
            if input.scanRun(valueRun, "rl") {
                // 1. If value is a case-sensitive match for the string "rl", then let cue's text track cue writing direction
                //    be vertical growing left.
                settings.writingDirection = .VerticalGrowingLeft
            } else if input.scanRun(valueRun, "lr") {
                // 2. Otherwise, if value is a case-sensitive match for the string "lr", then let cue's text track cue writing
                //    direction be vertical growing right.
                settings.writingDirection = .VerticalGrowingRight
            } else {
                settings.invalid = true
            }
        case .line:
            if let (line, alignment, snapToLines) = input.scanLineSetting(valueEnd: valueRun.upperBound) {
                settings.line = line
                settings.lineAlignment = alignment
                settings.snapToLines = snapToLines
                settings.hasLine = true
            } else {
                settings.invalid = true
            }
        case .position:
            if let (position, alignment) = input.scanPositionSetting(valueEnd: valueRun.upperBound) {
                settings.position = position
                settings.positionAlignment = alignment
                settings.hasPosition = true
            } else {
                settings.invalid = true
            }
        case .size:
            if let size = input.scanFloatPercentageValue(), input.isAt(valueRun.upperBound) {
                settings.size = size
            } else {
                settings.invalid = true
            }
        case .align:
            if input.scanRun(valueRun, "start") {
                // 1. If value is a case-sensitive match for the string "start", then let cue's text track cue alignment be start alignment.
                settings.alignment = .Start
            } else if input.scanRun(valueRun, "center") {
                // 2. If value is a case-sensitive match for the string "center", then let cue's text track cue alignment be center alignment.
                settings.alignment = .Center
            } else if input.scanRun(valueRun, "end") {
                // 3. If value is a case-sensitive match for the string "end", then let cue's text track cue alignment be end alignment.
                settings.alignment = .End
            } else if input.scanRun(valueRun, "left") {
                // 4. If value is a case-sensitive match for the string "left", then let cue's text track cue alignment be left alignment.
                settings.alignment = .Left
            } else if input.scanRun(valueRun, "right") {
                // 5. If value is a case-sensitive match for the string "right", then let cue's text track cue alignment be right alignment.
                settings.alignment = .Right
            } else {
                settings.invalid = true
            }
        case .region:
            settings.regionStart = UInt32(truncatingIfNeeded: valueRun.lowerBound)
            settings.regionLength = UInt32(truncatingIfNeeded: valueRun.count)
            settings.hasRegion = true
        case nil:
            break
        }

        // Make sure the entire run is consumed.
        input.skipRun(valueRun)
    }
}

// MARK: Region settings

// FIXME: Take the characters as Spans when Swift can receive a std::span safely (rdar://186723514).
/// The settings of an 8-bit region settings string.
@_expose(Cxx)
func webVTTParseRegionSettings8(_ characters: WebCore.WebVTTSpan8, _ settings: inout WebCore.WebVTTRegionSettings) {
    // Safety: the caller holds the String, so the characters stay allocated and unchanged for the call.
    let span = unsafe Span<WTF.Latin1Character>(_unsafeCxxSpan: characters)
    parseRegionSettings(span, &settings)
}

// FIXME: Take the characters as Spans when Swift can receive a std::span safely (rdar://186723514).
/// webVTTParseRegionSettings8() for a 16-bit String.
@_expose(Cxx)
func webVTTParseRegionSettings16(_ characters: WebCore.WebVTTSpan16, _ settings: inout WebCore.WebVTTRegionSettings) {
    // Safety: the caller holds the String, so the characters stay allocated and unchanged for the call.
    let span = unsafe Span<UInt16>(_unsafeCxxSpan: characters)
    parseRegionSettings(span, &settings)
}

// The settings of a region settings string.
private enum RegionSetting {
    case id
    case width
    case lines
    case regionAnchor
    case viewportAnchor
    case scroll
}

extension WebVTTScanner {
    // The name of a region setting and the ':' after it, or nil when there is none.
    fileprivate mutating func scanRegionSettingName() -> RegionSetting? {
        if scanPrefix("id:") {
            return .id
        }
        if scanPrefix("lines:") {
            return .lines
        }
        if scanPrefix("width:") {
            return .width
        }
        if scanPrefix("viewportanchor:") {
            return .viewportAnchor
        }
        if scanPrefix("regionanchor:") {
            return .regionAnchor
        }
        if scanPrefix("scroll:") {
            return .scroll
        }
        return nil
    }
}

@inline(never)
private func parseRegionSettings<Unit: HTMLMicrosyntaxCodeUnit>(
    _ characters: Span<Unit>,
    _ settings: inout WebCore.WebVTTRegionSettings
) {
    var input = WebVTTScanner(characters)

    while !input.isAtEnd {
        // Step 1 - Split input on spaces.
        input.skipWhile({ $0.htmlMicrosyntaxIsASCIIWhitespace })
        let tokenRun = input.collectUntil({ $0.htmlMicrosyntaxIsASCIIWhitespace })
        input.skipRun(tokenRun)
        var setting = WebVTTScanner(characters.extracting(tokenRun))

        // Step 2.2 - Let name be the leading substring of setting up to and excluding the first U+003A COLON character (:) in that string.
        // Step 2.1 - If the first ':' in setting is the last character of setting, then jump to the next setting.
        guard let name = setting.scanRegionSettingName(), !setting.isAtEnd else {
            continue
        }

        // Steps 2.3-2.4 - Scan the value part.
        let valueRun = setting.collectUntil({ $0.htmlMicrosyntaxIsASCIIWhitespace })

        switch name {
        case .id:
            let value = characters.extracting(tokenRun).extracting(valueRun)
            let hasArrow = value.indices.dropLast(2)
                .contains {
                    value[$0].htmlMicrosyntaxMatches("-") && value[$0 + 1].htmlMicrosyntaxMatches("-")
                        && value[$0 + 2].htmlMicrosyntaxMatches(">")
                }
            if !hasArrow {
                settings.idStart = UInt32(truncatingIfNeeded: tokenRun.lowerBound + valueRun.lowerBound)
                settings.idLength = UInt32(truncatingIfNeeded: valueRun.count)
                settings.hasId = true
            }
        case .width:
            if let width = setting.scanFloatPercentageValue(), setting.isAt(valueRun.upperBound) {
                settings.width = width
            } else {
                settings.invalid = true
            }
        case .lines:
            let digits = setting.scanDigits()
            if digits.count != 0 && setting.isAt(valueRun.upperBound) {
                settings.lines = digits.value
            } else {
                settings.invalid = true
            }
        case .regionAnchor:
            if let (x, y) = setting.scanFloatPercentageValuePair(delimiter: ","), setting.isAt(valueRun.upperBound) {
                settings.regionAnchorX = Float(x)
                settings.regionAnchorY = Float(y)
            } else {
                settings.invalid = true
            }
        case .viewportAnchor:
            if let (x, y) = setting.scanFloatPercentageValuePair(delimiter: ","), setting.isAt(valueRun.upperBound) {
                settings.viewportAnchorX = Float(x)
                settings.viewportAnchorY = Float(y)
            } else {
                settings.invalid = true
            }
        case .scroll:
            if setting.scanRun(valueRun, "up") {
                settings.scrollUp = true
            } else {
                settings.invalid = true
            }
        }
    }
}
