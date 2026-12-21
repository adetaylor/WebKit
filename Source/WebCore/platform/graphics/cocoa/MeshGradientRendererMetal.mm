/*
 * Copyright (C) 2026 Samuel Weinig <sam@webkit.org>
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

#import "config.h"
#import "MeshGradientRendererMetal.h"

#import "ColorInterpolationMethod.h"
#import "ColorSpace.h"
#import "ColorSpaceName.h"
#import "IntSize.h"
#import "MeshGradient.h"
#import "MetalColorConversion.h"
#import "PixelBufferConversion.h"
#import "PixelBufferSwiftBridge.h"
#import "WebCore-Swift.h"
#import <wtf/NeverDestroyed.h>
#import <wtf/StdLibExtras.h>
#import <wtf/TZoneMallocInlines.h>

namespace WebCore {

WTF_MAKE_TZONE_ALLOCATED_IMPL(MeshGradientRendererMetal);

MeshGradientRendererMetal* MeshGradientRendererMetal::singleton()
{
    static NeverDestroyed<std::unique_ptr<MeshGradientRendererMetal>> renderer = meshGradientMetalIsAvailable() ? makeUnique<MeshGradientRendererMetal>() : nullptr;
    return renderer.get().get();
}

// FIXME: A member of a C++ value type can't be @cxx @implementation (its `this` is assumed unchanged across C++ calls): rdar://192181049.
// The color space switch and the uniforms also need templates Swift can't call: rdar://170854276.
bool MeshGradientRendererMetal::render(const MeshGradient& gradient, const PixelBufferConversionView& destination, const IntSize& size, float scale)
{
    ASSERT(destination.format.alphaFormat == AlphaPremultiplication::Premultiplied);

    auto& method = gradient.colorInterpolationMethod();
    auto sourceColorSpace = WTF::switchOn(method.colorSpace, []<typename MethodColorSpace>(const MethodColorSpace&) {
        return ColorSpaceFor<typename MethodColorSpace::ColorType>;
    });

    auto colorSpace = MeshGradient::renderingColorSpace(destination.format.colorSpace);
    auto colorConversion = makeMetalColorConversionUniforms(sourceColorSpace, destination.format.colorSpace);

    // Unlike the CPU renderer, this doesn't assert, so that a caller can fall back to the CPU renderer.
    if (!colorSpace || !colorConversion)
        return false;

    // What the destination alone settles is decided before the triangles are built.
    // 0 is false, 1 is true, 2 is to draw.
    if (auto early = meshGradientMetalPreflight(destination.format.pixelFormat, destination.bytesPerRow, destination.rows.size(), size.width(), size.height()); early != 2)
        return early;

    auto [red, green, blue, alpha] = gradient.premultipliedBackgroundColor(*colorSpace);

    // The triangles are three vertices of five four-byte words each (x, y, u, v, patchIndex), the shader's vertices.
    static_assert(sizeof(MeshGradient::Vertex) == 20 && offsetof(MeshGradient::Vertex, patchIndex) == 16 && sizeof(MeshGradient::Triangle) == 60);
    auto triangles = gradient.triangles(scale);
    PixelBytes vertexBytes { asByteSpan(triangles.span()) };
    PixelBytes controlValueBytes { gradient.colorControlValueBytes() };
    PixelBytes controlValueMissingAlphaBytes { gradient.colorControlValueMissingAlphaBytes() };
    MutablePixelBytes rows { destination.rows };
    return meshGradientMetalRender(*colorConversion, destination.format.pixelFormat, destination.bytesPerRow, rows, size.width(), size.height(), red, green, blue, alpha, vertexBytes, controlValueBytes, controlValueMissingAlphaBytes);
}

} // namespace WebCore
