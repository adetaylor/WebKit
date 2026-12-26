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

#if ENABLE_WEBCORE_SWIFT && USE_CG

import CoreGraphics
import WebCore_Private.Core.CGRendererSwiftBridge
import WebCore_Private.Core.Pattern
import WebCore_Private.Core.SourceImage

// swift-format-ignore: AlwaysUseLowerCamelCase
/// Pattern::createPlatformPattern(): the C++ member forwards here and adopts the pattern.
@cxx
@implementation
public func CGRendererCreatePlatformPattern(
    _ pattern: borrowing WebCore.Pattern,
    _ userSpaceTransform: WebCore.AffineTransform
) -> CGPattern? {
    createPlatformPattern(pattern, userSpaceTransform)
}

private func createPlatformPattern(_ pattern: borrowing WebCore.Pattern, _ userSpaceTransform: WebCore.AffineTransform) -> CGPattern? {
    guard let platformImage = CGRendererCopyPatternTileImage(pattern) else {
        return nil
    }

    let tileWidth = CGFloat(platformImage.width)
    let tileHeight = CGFloat(platformImage.height)

    // userSpaceTransform * patternSpaceTransform(), in AffineTransform's arithmetic.
    let other = patternSpaceTransform(of: pattern)
    let a = other.a() * userSpaceTransform.a() + other.b() * userSpaceTransform.c()
    let b = other.a() * userSpaceTransform.b() + other.b() * userSpaceTransform.d()
    var c = other.c() * userSpaceTransform.a() + other.d() * userSpaceTransform.c()
    var d = other.c() * userSpaceTransform.b() + other.d() * userSpaceTransform.d()
    var e = other.e() * userSpaceTransform.a() + other.f() * userSpaceTransform.c() + userSpaceTransform.e()
    var f = other.e() * userSpaceTransform.b() + other.f() * userSpaceTransform.d() + userSpaceTransform.f()

    // scaleNonUniform(1, -1)
    c *= -1
    d *= -1

    // translate(0, -tileRect.height())
    let translateY = Double(-Float(tileHeight))
    e += 0 * a + translateY * c
    f += 0 * b + translateY * d
    let matrix = CGAffineTransform(a: a, b: b, c: c, d: d, tx: e, ty: f)

    // FIXME: rdar://170607038 ('CGPatternCreateWithImage2' is deprecated: Don't use CGPatternCreateWithImage2; use CGDataProviderGetSizeOfData instead.)
    // If we're repeating in both directions, we can use image-backed patterns
    // instead of custom patterns, and avoid tiling-edge pixel cracks.
    if pattern.repeatX() && pattern.repeatY() {
        return CGPatternCreateWithImage2(platformImage, matrix, .constantSpacing)
    }

    // If FLT_MAX should also be used for xStep or yStep, nothing is rendered. Using fractions of FLT_MAX also
    // result in nothing being rendered.
    // INT_MAX is almost correct, but there seems to be some number wrapping occurring making the fill
    // pattern is not filled correctly.
    // To make error of floating point less than 0.5, we use the half of the number of mantissa of float (1 << 22).
    let xStep = pattern.repeatX() ? tileWidth : CGFloat(1 << 22)
    let yStep = pattern.repeatY() ? tileHeight : CGFloat(1 << 22)

    // The pattern releases the image when it's done rendering.
    return CGRendererCreateImagePattern(
        platformImage,
        CGRect(x: 0, y: 0, width: tileWidth, height: tileHeight),
        matrix,
        xStep,
        yStep
    )
}

// patternSpaceTransform() returns a reference into the pattern, read through pointee and copied out while the caller
// holds the pattern.
private func patternSpaceTransform(of pattern: borrowing WebCore.Pattern) -> WebCore.AffineTransform {
    #if compiler(>=6.2) && hasFeature(ImportUnsafeCxxMethodsAsAlwaysUnsafe)
    return unsafe pattern.patternSpaceTransform().pointee
    #else
    return unsafe pattern.__patternSpaceTransformUnsafe().pointee
    #endif
}

extension WebCore.Pattern {
    /// A new pattern with the same tile and repeat flags, and another pattern space transform.
    @cxx
    @implementation
    public func withPatternSpaceTransform(_ patternSpaceTransform: WebCore.AffineTransform) -> WebCore.RefConstPattern {
        WebCore.Pattern.create(
            consuming: tileImageCopy(),
            WebCore.PatternParameters(repeatX(), repeatY(), patternSpaceTransform)
        )
    }
}

// The pattern's patternSpaceTransform(), read by the one member above; GraphicsContextCGCapture records it too.
func patternSpaceTransformValue(of pattern: borrowing WebCore.Pattern) -> WebCore.AffineTransform {
    patternSpaceTransform(of: pattern)
}

#endif // ENABLE_WEBCORE_SWIFT && USE_CG
