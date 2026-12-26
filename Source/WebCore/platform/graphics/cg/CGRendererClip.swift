// Copyright (C) 2003-2026 Apple Inc. All rights reserved.
// Copyright (C) 2008 Eric Seidel <eric@webkit.org>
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

#if ENABLE_WEBCORE_SWIFT && USE_CG

import CoreGraphics
import WebCore_Private.Core.CGRendererBoundaryTypes
import WebCore_Private.Core.CGRendererSPI
import WebCore_Private.Core.CGRendererSwiftBridge

// The renderer's entries for GraphicsContextCG's path and image clips, its line dash and two CGContext queries. Each entry
// that uses the context sets hasDrawn, as GraphicsContextCG::contextForDraw() marks the context as drawn into.
extension CGRendererCore {
    // GraphicsContextCG::clipTransformedPath(): the path clipped to as the transform places it, the context's transform as it
    // was after. The clip is stored in device space, so the transform can be restored without affecting it. The caller
    // clips to no path, with clipToPath(), for an empty one.
    @_expose(Cxx)
    mutating func clipTransformedPath(_ transform: CGAffineTransform, _ path: CGPath, _ evenOdd: Bool) {
        hasDrawn = true
        let ctm = context.ctm
        context.concatenate(transform)
        context.beginPath()
        context.addPath(path)
        if evenOdd {
            CGRendererClipEvenOdd(context)
        } else {
            CGRendererClipWinding(context)
        }
        CGContextSetCTM(context, ctm)
    }

    // GraphicsContextCG::clipToNativeImage(): the image as an alpha mask of the rect. FIXME: This image needs to be grayscale
    // to be used as one. A null image (a NativeImage without a platform image) clips to the rect alone.
    @_expose(Cxx)
    mutating func clipToMask(_ image: CGImage?, _ rect: CGRect) {
        hasDrawn = true
        let size = CGRect(origin: .zero, size: rect.size)
        // FloatRect::maxY() adds in Float: a huge height absorbs the origin.
        let maxY = CGFloat(Float(rect.origin.y) + Float(rect.size.height))
        context.translateBy(x: rect.origin.x, y: maxY)
        context.scaleBy(x: 1, y: -1)
        context.clip(to: size)
        if let image {
            context.clip(to: size, mask: image)
        }
        context.scaleBy(x: 1, y: -1)
        context.translateBy(x: -rect.origin.x, y: -maxY)
    }

    // GraphicsContextCG::clipPath() of a path's CGPath, which is added to the context's path: no path, for a Path that has no
    // segments, clips everything out.
    @_expose(Cxx)
    mutating func clipToPath(_ path: CGPath?, _ evenOdd: Bool) {
        hasDrawn = true
        guard let path else {
            context.clip(to: .zero)
            return
        }
        context.beginPath()
        context.addPath(path)
        if evenOdd {
            CGRendererClipEvenOdd(context)
        } else {
            CGRendererClipWinding(context)
        }
    }

    // GraphicsContextCG::knownToHaveFloatBasedBacking(): whether the context's pixels are floats.
    @_expose(Cxx)
    mutating func knownToHaveFloatBasedBacking() -> Bool {
        hasDrawn = true
        let type = CGContextGetType(context)
        if type == kCGContextTypeIOSurface {
            return CGIOSurfaceContextGetBitmapInfo(context) & Int(CGBitmapInfo.floatComponents.rawValue) != 0
        }
        if type == kCGContextTypeBitmap {
            return context.bitmapInfo.contains(.floatComponents)
        }
        return false
    }
}

// swift-format-ignore: AlwaysUseLowerCamelCase
/// CGRendererClipOutToPlatformPath(): the clip's bounds, even-odd with the CGPath as the context's transform places it.
///
/// Public, as its C++ declaration is exported.
@cxx
@implementation
public func CGRendererClipOutToPlatformPath(_ context: CGContext, _ path: CGPath) {
    context.beginPath()
    context.addRect(context.boundingBoxOfClipPath)
    addPathInDeviceSpace(path, to: context)
    CGRendererClipEvenOdd(context)
}

// swift-format-ignore
/// GraphicsContextCG::setLineDash(): the dashes replace the line's, and a negative offset is moved into the first cycle. The
/// context's GraphicsContextCGCapture, if it has one, then records the call where it is the outermost, with the dashes as the
/// caller gave them.
///
/// `dashes` is the caller's `std::span` of the line's dash lengths. The caller owns it and keeps it allocated, at its
/// length, for the call. Nothing else writes it while the span exists, from any thread or code path, and the Swift called
/// here doesn't call C++. Its elements are `Double`s, which have no invalid bit patterns. It is converted once, at entry,
/// and not stored or returned.
///
/// FIXME: Receive the span safely once Swift can (rdar://186723514).
@_expose(Cxx)
func CGRendererSetLineDash(_ core: inout CGRendererCore, _ dashes: CGRendererDashes, _ offset: Float) {
    core.receiveSetLineDash(unsafe Span<Double>(_unsafeCxxSpan: dashes), offset)
    #if ASSERT_ENABLED
    core.captureSetLineDash(offset)
    #endif
}

#endif
