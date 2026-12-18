// Copyright (C) 2007-2025 Apple Inc. All rights reserved.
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
// THIS SOFTWARE IS PROVIDED BY APPLE INC. ``AS IS'' AND ANY
// EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
// IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
// CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
// EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
// PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
// PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
// OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
// OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

#if ENABLE_VIDEO

internal import WebCore_Private

extension WebCore.RenderMedia {
    @cxx
    @implementation
    public override func layout() {
        let oldSize = borderBoxSize()
        renderImageLayout()
        if !(oldSize == borderBoxSize()) {
            mediaElementForSwift().layoutSizeChanged()
        }
    }

    /// C++ `RenderMedia::styleDidChange` implementation, after the base call.
    @cxx
    @implementation
    public func styleDidChangeBody(_ visibilityChanged: Bool, _ dynamicRangeLimitChanged: Bool, _ transformChanged: Bool) {
        let mediaElement = mediaElementForSwift()
        if visibilityChanged {
            mediaElement.visibilityDidChange()
        }

        if dynamicRangeLimitChanged {
            mediaElement.dynamicRangeLimitDidChange(platformDynamicRangeLimit())
        }

        if transformChanged {
            mediaElement.layoutSizeChanged()
        }
    }
}

#endif // ENABLE_VIDEO
