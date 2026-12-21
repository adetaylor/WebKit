// Copyright (C) 2026 Apple Inc. All rights reserved.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions
// are met:
// 1. Redistributions of source code must retain the above copyright
//    notice, this list of conditions and the following disclaimer.
// 2. Redistributions in binary form must reproduce the above copyright
//    notice, this list of conditions and the following disclaimer in the
//    documentation and/or other materials provided with the distribution.
//
// THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
// AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
// THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
// BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
// CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
// SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
// INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
// CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
// THE POSSIBILITY OF SUCH DAMAGE.

public import WebCore_Private.Core.FloatSize
public import WebCore_Private.Core.PlatformTimeRanges
public import wtf

/// The WebCore values that media code logs, as their C++ LogArgument and ConsoleLogValue give them.
extension WTF.LogMessage.StringInterpolation {
    /// Adds the JSON of `value`, which observers get as JSON.
    @_alwaysEmitIntoClient
    public mutating func appendInterpolation(_ value: WebCore.FloatSize) {
        appendInterpolation(json: value.toJSONString())
    }

    /// Adds the JSON of `value` as a string, or `nullopt`.
    @_alwaysEmitIntoClient
    public mutating func appendInterpolation(_ value: WebCore.FloatSize?) {
        appendInterpolation(value.map { WTF.LogMessage.Argument(json: $0.toJSONString()) })
    }

    /// Adds the text of `value`.
    @_alwaysEmitIntoClient
    public mutating func appendInterpolation(_ value: WebCore.PlatformTimeRanges) {
        appendInterpolation(value.toString())
    }

    /// Adds the text of `value`, or `nullopt`.
    @_alwaysEmitIntoClient
    public mutating func appendInterpolation(_ value: WebCore.PlatformTimeRanges?) {
        appendInterpolation(value.map { WTF.LogMessage.Argument($0.toString()) })
    }
}
