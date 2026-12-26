// Copyright (C) 2023 Apple Inc. All rights reserved.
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

#if ENABLE_WEBCORE_SWIFT

import WebCore_Private.Core.FloatRect
import WebCore_Private.Core.PathImpl
import WebCore_Private.Core.PathSegment

extension WebCore.PathImpl {
    /// Whether the path's fast bounding rect has a nonzero width or height.
    @cxx
    @implementation
    public func hasSubpaths() -> Bool {
        let rect = fastBoundingRect()
        return rect.height() != 0 || rect.width() != 0
    }

    /// PathImpl::addLinesForRect(): the four corners as lines from the top left, clockwise, then a close.
    @cxx
    @implementation
    public func addLinesForRect(_ rect: WebCore.FloatRect) {
        add(WebCore.PathMoveTo(point: rect.minXMinYCorner()))
        add(WebCore.PathLineTo(point: rect.maxXMinYCorner()))
        add(WebCore.PathLineTo(point: rect.maxXMaxYCorner()))
        add(WebCore.PathLineTo(point: rect.minXMaxYCorner()))
        add(WebCore.PathCloseSubpath())
    }
}

#endif // ENABLE_WEBCORE_SWIFT
