/*
 * Copyright (C) 2021 Apple Inc. All rights reserved.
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

#import "config.h"

#if USE(CG)

#import "Helpers/Test.h"
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <WebCore/ColorSpace.h>
#import <WebCore/FloatRoundedRect.h>
#import <WebCore/GraphicsContextCG.h>
#import <WebCore/GraphicsContextSwiftBridge.h>
#import <WebCore/IOSurface.h>
#import <WebCore/NativeImage.h>
#import <WebCore/Path.h>
#import <pal/spi/cocoa/QuartzCoreSPI.h>

@interface TestDrawingLayer : CALayer
@property (nonatomic) bool didDraw;
@property (nonatomic) WebCore::RenderingMode lastRenderingMode;
@end

@implementation TestDrawingLayer

- (void)drawInContext:(CGContextRef)cgContext
{
    WebCore::GraphicsContextCG context { cgContext, WebCore::GraphicsContextCG::CGContextFromCALayer };
    self.didDraw = true;
    self.lastRenderingMode = context.renderingMode();
}

@end

namespace TestWebKitAPI {
using namespace WebCore;

constexpr CGFloat contextWidth = 1;
constexpr CGFloat contextHeight = 1;

RetainPtr<CGImageRef> greenImage()
{
    auto colorSpace = ColorSpace::SRGB();
    RetainPtr cgContext = adoptCF(CGBitmapContextCreate(nullptr, contextWidth, contextHeight, 8, 4 * contextWidth, colorSpace.platformColorSpace(), kCGImageAlphaPremultipliedLast));
    GraphicsContextCG ctx(cgContext.get());
    ctx.fillRect(FloatRect(0, 0, contextWidth, contextHeight), Color::green);
    return adoptCF(CGBitmapContextCreateImage(cgContext.get()));
}

TEST(GraphicsContextTests, DrawNativeImageDoesNotLeakCompositeOperator)
{
    auto colorSpace = ColorSpace::SRGB();
    RetainPtr cgContext = adoptCF(CGBitmapContextCreate(nullptr, contextWidth, contextHeight, 8, 4 * contextWidth, colorSpace.platformColorSpace(), kCGImageAlphaPremultipliedLast));
    GraphicsContextCG ctx(cgContext.get());

    EXPECT_EQ(ctx.compositeOperation(), CompositeOperator::SourceOver);
    EXPECT_EQ(ctx.blendMode(), BlendMode::Normal);

    auto greenPixelCG = greenImage();
    auto greenPixelNative = NativeImage::create(greenPixelCG.get());
    FloatRect rect(0, 0, contextWidth, contextHeight);
    FloatRect sourceRect(0, 0, contextWidth / 2, contextHeight / 2);
    ctx.drawNativeImage(*greenPixelNative, rect, sourceRect, { WebCore::CompositeOperator::Copy });

    CGContextSetRGBFillColor(cgContext.get(), 0, 0, 0, 0);
    CGContextFillRect(cgContext.get(), rect);

    // The context should have one green pixel.
    CGContextFlush(cgContext.get());
    uint8_t* primaryData = static_cast<uint8_t*>(CGBitmapContextGetData(cgContext.get()));
    EXPECT_EQ(primaryData[0], 0);
    EXPECT_EQ(primaryData[1], 255);
    EXPECT_EQ(primaryData[2], 0);

    EXPECT_EQ(ctx.compositeOperation(), CompositeOperator::SourceOver);
    EXPECT_EQ(ctx.blendMode(), BlendMode::Normal);
}

TEST(GraphicsContextTests, FillRoundedRectPreservesActiveBlendMode)
{
    auto colorSpace = ColorSpace::SRGB();
    RetainPtr cgContext = adoptCF(CGBitmapContextCreate(nullptr, contextWidth, contextHeight, 8, 4 * contextWidth, colorSpace.platformColorSpace(), kCGImageAlphaPremultipliedLast));
    GraphicsContextCG ctx(cgContext.get());

    // A non-Normal blend mode that was set on the context before the fill
    // should still be active afterwards: fillRoundedRect only changes the
    // blend mode temporarily and must restore the previous state in full.
    ctx.setCompositeOperation(CompositeOperator::SourceOver, BlendMode::Multiply);
    EXPECT_EQ(ctx.compositeOperation(), CompositeOperator::SourceOver);
    EXPECT_EQ(ctx.blendMode(), BlendMode::Multiply);

    FloatRoundedRect roundedRect({ 0, 0, contextWidth, contextHeight }, CornerRadii { 1 });
    ctx.fillRoundedRect(roundedRect, Color::green, BlendMode::Screen);

    EXPECT_EQ(ctx.compositeOperation(), CompositeOperator::SourceOver);
    EXPECT_EQ(ctx.blendMode(), BlendMode::Multiply);
}

TEST(GraphicsContextTests, FillRectWithBlendModePreservesActiveBlendMode)
{
    auto colorSpace = ColorSpace::SRGB();
    RetainPtr cgContext = adoptCF(CGBitmapContextCreate(nullptr, contextWidth, contextHeight, 8, 4 * contextWidth, colorSpace.platformColorSpace(), kCGImageAlphaPremultipliedLast));
    GraphicsContextCG ctx(cgContext.get());

    // Same expectation for the fillRect(rect, color, op, blendMode) overload.
    ctx.setCompositeOperation(CompositeOperator::SourceOver, BlendMode::Multiply);
    EXPECT_EQ(ctx.compositeOperation(), CompositeOperator::SourceOver);
    EXPECT_EQ(ctx.blendMode(), BlendMode::Multiply);

    ctx.fillRect(FloatRect(0, 0, contextWidth, contextHeight), Color::green, CompositeOperator::Copy, BlendMode::Screen);

    EXPECT_EQ(ctx.compositeOperation(), CompositeOperator::SourceOver);
    EXPECT_EQ(ctx.blendMode(), BlendMode::Multiply);
}

TEST(GraphicsContextTests, StrokeRectPreservesStrokeThickness)
{
    auto colorSpace = ColorSpace::SRGB();
    RetainPtr cgContext = adoptCF(CGBitmapContextCreate(nullptr, contextWidth, contextHeight, 8, 4 * contextWidth, colorSpace.platformColorSpace(), kCGImageAlphaPremultipliedLast));
    GraphicsContextCG ctx(cgContext.get());

    // strokeRect() strokes with the width it is passed rather than the context's, which it used to do
    // by calling setStrokeThickness() inside a CGContextStateSaver. That restored the CGContext's line
    // width but left the new value in the context's own state, so the two disagreed from then on and
    // every later stroke used the wrong width.
    ctx.setStrokeThickness(3);
    EXPECT_EQ(3, ctx.strokeThickness());

    ctx.strokeRect(FloatRect(0, 0, contextWidth, contextHeight), 7);

    EXPECT_EQ(3, ctx.strokeThickness());
}

TEST(GraphicsContextTests, StrokeRectDoesNotDesynchroniseLineWidth)
{
    auto colorSpace = ColorSpace::SRGB();
    constexpr int width = 16;
    constexpr int height = 16;
    RetainPtr cgContext = adoptCF(CGBitmapContextCreate(nullptr, width, height, 8, 4 * width, colorSpace.platformColorSpace(), kCGImageAlphaPremultipliedLast));
    GraphicsContextCG ctx(cgContext.get());

    // The same desynchronisation as above, observed through what actually gets drawn. strokeRect()
    // used to leave its line width in the context's state while the CGContext kept the old one, and
    // the damage only shows up later: asking for the width the state wrongly believes it already has
    // is then a no-op, so the CGContext never gets it and the stroke comes out at the old width.
    ctx.setStrokeColor(Color::green);
    ctx.setStrokeThickness(2);
    ctx.strokeRect(FloatRect(2, 2, 12, 12), 10);

    // Discard whatever the stroked rect drew; only the line below should be visible.
    ctx.clearRect(FloatRect(0, 0, width, height));

    ctx.setStrokeThickness(10);
    Path linePath;
    linePath.moveTo({ 0, height / 2 });
    linePath.addLineTo({ width, height / 2 });
    ctx.strokePath(linePath);
    CGContextFlush(cgContext.get());

    auto* data = static_cast<uint8_t*>(CGBitmapContextGetData(cgContext.get()));
    auto isGreenAtRow = [&](int row) {
        auto* pixel = data + row * CGBitmapContextGetBytesPerRow(cgContext.get()) + (width / 2) * 4;
        return pixel[1] > 128;
    };
    // A 10 unit wide horizontal line down the middle covers rows 3 to 12 but not row 1. If the line
    // width had stayed at 2 it would only cover rows 7 and 8.
    EXPECT_TRUE(isGreenAtRow(4));
    EXPECT_TRUE(isGreenAtRow(8));
    EXPECT_FALSE(isGreenAtRow(1));
}

TEST(GraphicsContextTests, StrokeRectUsesPendingStrokeColor)
{
    auto colorSpace = ColorSpace::SRGB();
    constexpr int width = 16;
    constexpr int height = 16;
    RetainPtr cgContext = adoptCF(CGBitmapContextCreate(nullptr, width, height, 8, 4 * width, colorSpace.platformColorSpace(), kCGImageAlphaPremultipliedLast));
    GraphicsContextCG ctx(cgContext.get());

    ctx.setStrokeColor(Color::green);
    ctx.strokeRect(FloatRect(2, 2, 12, 12), 4);
    CGContextFlush(cgContext.get());

    auto* data = static_cast<uint8_t*>(CGBitmapContextGetData(cgContext.get()));
    auto* pixel = data + 2 * CGBitmapContextGetBytesPerRow(cgContext.get()) + (width / 2) * 4;
    EXPECT_EQ(0, pixel[0]);
    EXPECT_GT(pixel[1], 128);
}

TEST(GraphicsContextTests, BeginTransparencyLayerUsesPendingAlpha)
{
    auto colorSpace = ColorSpace::SRGB();
    constexpr int width = 4;
    constexpr int height = 4;
    RetainPtr cgContext = adoptCF(CGBitmapContextCreate(nullptr, width, height, 8, 4 * width, colorSpace.platformColorSpace(), kCGImageAlphaPremultipliedLast));
    GraphicsContextCG ctx(cgContext.get());

    ctx.setAlpha(0.5);
    ctx.beginTransparencyLayer(CompositeOperator::SourceOver, BlendMode::Normal);
    ctx.fillRect(FloatRect(0, 0, width, height), Color::green);
    ctx.endTransparencyLayer();
    CGContextFlush(cgContext.get());

    auto* data = static_cast<uint8_t*>(CGBitmapContextGetData(cgContext.get()));
    auto* pixel = data + 2 * CGBitmapContextGetBytesPerRow(cgContext.get()) + 2 * 4;
    EXPECT_NEAR(pixel[3], 128, 2);
}

TEST(GraphicsContextTests, CGBitmapRenderingModeIsUnaccelerated)
{
    auto srgb = ColorSpace::SRGB();
    RetainPtr cgContext = adoptCF(CGBitmapContextCreate(nullptr, 3, 3, 8, 4 * 3, srgb.platformColorSpace(), kCGImageAlphaPremultipliedLast));
    ASSERT_NE(cgContext.get(), nullptr);
    GraphicsContextCG context(cgContext.get());
    EXPECT_EQ(context.renderingMode(), RenderingMode::Unaccelerated);
}

TEST(GraphicsContextTests, IOSurfaceRenderingModeIsAccelerated)
{
    auto srgb = ColorSpace::SRGB();
    IntSize size { 3, 3 };
    auto surface = WebCore::IOSurface::create(nullptr, size, srgb);
    ASSERT_NE(surface, nullptr);
    auto bitsPerPixel = 32;
    auto bitsPerComponent = 8;
    auto bitmapInfo = static_cast<CGBitmapInfo>(kCGImageAlphaPremultipliedFirst) | static_cast<CGBitmapInfo>(kCGBitmapByteOrder32Host);
    RetainPtr cgContext = adoptCF(CGIOSurfaceContextCreate(surface->surface(), size.width(), size.height(), bitsPerComponent, bitsPerPixel, srgb.platformColorSpace(), bitmapInfo));
    GraphicsContextCG context(cgContext.get());
    EXPECT_EQ(context.renderingMode(), RenderingMode::Accelerated);
}

TEST(GraphicsContextTests, SmallLayerRenderingModeIsUnaccelerated)
{
    RetainPtr device = adoptNS(MTLCreateSystemDefaultDevice());
    if (!device)
        return;
#if !PLATFORM(IOS_FAMILY)
    uint32_t displayMask = CGDisplayIDToOpenGLDisplayMask(CGMainDisplayID());
    auto registryID = [device registryID];
    if (!registryID || !displayMask)
        return; // Skip if no GPU.
#endif
    [CATransaction begin];
    CAContext* context = [CAContext localContext];
#if !PLATFORM(IOS_FAMILY)
    context.displayMask = displayMask;
    context.GPURegistryID = registryID;
#endif
    TestDrawingLayer* drawingLayer = [TestDrawingLayer layer];
    drawingLayer.drawsAsynchronously = TRUE;
    context.layer = drawingLayer;
    [CATransaction commit];
    for (int i = 0; i < 10; ++i) {
        [CATransaction begin];
        drawingLayer.frame = CGRectMake(0, 0, 10 + i, 10 + i);
        [drawingLayer setNeedsDisplay];
        [drawingLayer displayIfNeeded];
        EXPECT_TRUE(drawingLayer.didDraw);
        EXPECT_EQ(drawingLayer.lastRenderingMode, WebCore::RenderingMode::Unaccelerated);
        [CATransaction commit];
        drawingLayer.didDraw = false;
    }
}

TEST(GraphicsContextTests, LargeLayerRenderingModeIsExpected)
{
    WebCore::RenderingMode expected = WebCore::RenderingMode::Accelerated;
#if PLATFORM(IOS_FAMILY_SIMULATOR)
    expected = WebCore::RenderingMode::Unaccelerated;
#endif
    RetainPtr device = adoptNS(MTLCreateSystemDefaultDevice());
    if (!device)
        return;
#if !PLATFORM(IOS_FAMILY)
    uint32_t displayMask = CGDisplayIDToOpenGLDisplayMask(CGMainDisplayID());
    auto registryID = [device registryID];
    if (!registryID || !displayMask)
        return; // Skip if no GPU.
#endif
    [CATransaction begin];
    CAContext* context = [CAContext localContext];
#if !PLATFORM(IOS_FAMILY)
    context.displayMask = displayMask;
    context.GPURegistryID = registryID;
#endif
    TestDrawingLayer* drawingLayer = [TestDrawingLayer layer];
    drawingLayer.drawsAsynchronously = TRUE;
    context.layer = drawingLayer;
    [CATransaction commit];
    for (int i = 0; i < 10; ++i) {
        [CATransaction begin];
        drawingLayer.frame = CGRectMake(0, 0, 260 + i, 260 + i);
        [drawingLayer setNeedsDisplay];
        [drawingLayer displayIfNeeded];
        EXPECT_TRUE(drawingLayer.didDraw);
        EXPECT_EQ(drawingLayer.lastRenderingMode, expected);
        [CATransaction commit];
        drawingLayer.didDraw = false;
    }
}

TEST(GraphicsContextTests, DrawsReportHasDrawn)
{
    auto srgb = ColorSpace::SRGB();
    IntSize size { 3, 3 };
    auto surface = WebCore::IOSurface::create(nullptr, size, srgb);
    ASSERT_NE(surface, nullptr);
    auto bitsPerPixel = 32;
    auto bitsPerComponent = 8;
    auto bitmapInfo = static_cast<CGBitmapInfo>(kCGImageAlphaPremultipliedFirst) | static_cast<CGBitmapInfo>(kCGBitmapByteOrder32Host);
    RetainPtr cgContext = adoptCF(CGIOSurfaceContextCreate(surface->surface(), size.width(), size.height(), bitsPerComponent, bitsPerPixel, srgb.platformColorSpace(), bitmapInfo));
    GraphicsContextCG context(cgContext.get());

    // Context starts saying has drawn, conservative estimate.
    EXPECT_TRUE(context.consumeHasDrawn());
    EXPECT_FALSE(context.consumeHasDrawn());

    context.fillRect({ 0, 0, 1, 1 });
    EXPECT_TRUE(context.consumeHasDrawn());
    EXPECT_FALSE(context.consumeHasDrawn());
}

TEST(GraphicsContextTests, OutOfGamutSRGBNotDrawn)
{
    auto colorSpace = ColorSpace::ExtendedSRGB();
    auto bitmapInfo = static_cast<CGBitmapInfo>(kCGImageAlphaPremultipliedLast) | static_cast<CGBitmapInfo>(kCGBitmapByteOrder16Host) | static_cast<CGBitmapInfo>(kCGBitmapFloatComponents);
    RetainPtr cgContext = adoptCF(CGBitmapContextCreate(nullptr, contextWidth, contextHeight, 16, 8 * contextWidth, colorSpace.platformColorSpace(), bitmapInfo));
    GraphicsContextCG ctx(cgContext.get());

    // Draw an out of gamut white
    ctx.fillRect(FloatRect(0, 0, contextWidth, contextHeight), { ExtendedSRGBA<float> { 5.0, 5.0, 5.0, 1.0 } });

    // Copy the first pixel as bytes (4 float16s = 8 bytes)
    CGContextFlush(cgContext.get());
    std::array<uint8_t, 8> firstPixel;
    uint8_t* primaryData = static_cast<uint8_t*>(CGBitmapContextGetData(cgContext.get()));
    memcpySpan(std::span { firstPixel }, std::span(primaryData, 8));

    // Draw normal SDR white.
    ctx.fillRect(FloatRect(0, 0, contextWidth, contextHeight), Color::white);

    CGContextFlush(cgContext.get());
    primaryData = static_cast<uint8_t*>(CGBitmapContextGetData(cgContext.get()));

    // Compare the bytes to confirm that out of gamut was restricted
    // to the SDR range.
    for (size_t i = 0; i < 8; i++)
        EXPECT_EQ(firstPixel[i], primaryData[i]);
}

TEST(GraphicsContextTests, ScaleFactorForDrawingHandlesDegenerateSourceRect)
{
    auto colorSpace = ColorSpace::SRGB();
    RetainPtr cgContext = adoptCF(CGBitmapContextCreate(nullptr, contextWidth, contextHeight, 8, 4 * contextWidth, colorSpace.platformColorSpace(), kCGImageAlphaPremultipliedLast));
    GraphicsContextCG ctx(cgContext.get());

    FloatRect destRect(0, 0, 100, 100);

    // A non-empty source rect yields the dest/src ratio.
    auto normal = ctx.scaleFactorForDrawing(destRect, FloatRect(0, 0, 50, 25));
    EXPECT_FLOAT_EQ(normal.width(), 2);
    EXPECT_FLOAT_EQ(normal.height(), 4);

    // A degenerate source rect must not produce a non-finite scale factor. BitmapImage::drawImage()
    // already bails out on an empty source rect, so this is defensive hardening for other callers.
    // It falls back to the device scale factor, which is 1x for this untransformed bitmap context.
    for (auto srcRect : { FloatRect(0, 0, 0, 25), FloatRect(0, 0, 50, 0), FloatRect(0, 0, 0, 0) }) {
        auto scale = ctx.scaleFactorForDrawing(destRect, srcRect);
        EXPECT_TRUE(std::isfinite(scale.width()));
        EXPECT_TRUE(std::isfinite(scale.height()));
        EXPECT_FLOAT_EQ(scale.width(), 1);
        EXPECT_FLOAT_EQ(scale.height(), 1);
    }
}

TEST(GraphicsContextTests, RestoreTransformRestoresCTMAndKeepsClip)
{
    auto colorSpace = ColorSpace::SRGB();
    constexpr size_t width = 20;
    constexpr size_t height = 20;
    RetainPtr cgContext = adoptCF(CGBitmapContextCreate(nullptr, width, height, 8, 4 * width, protect(colorSpace.platformColorSpace()).get(), kCGImageAlphaPremultipliedLast));
    GraphicsContextCG ctx(cgContext.get());
    ctx.translate(1, 2);
    auto ctm = ctx.getCTM();

    ctx.saveTransform();
    ctx.translate(3, 4);
    ctx.clip({ 0, 0, 5, 6 });
    ctx.restoreTransform(); // This is being tested. The CTM should be restored, the clip should be kept.

    EXPECT_EQ(ctm, ctx.getCTM());
    EXPECT_EQ(ctm, AffineTransform { CGContextGetCTM(protect(ctx.platformContext()).get()) });
    EXPECT_EQ(IntRect(3, 4, 5, 6), ctx.clipBounds());
    EXPECT_EQ(0u, ctx.stackSize());
}

TEST(GraphicsContextTests, RestoreDoesNotRestoreSaveTransform)
{
    auto colorSpace = ColorSpace::SRGB();
    constexpr size_t width = 20;
    constexpr size_t height = 20;
    RetainPtr cgContext = adoptCF(CGBitmapContextCreate(nullptr, width, height, 8, 4 * width, protect(colorSpace.platformColorSpace()).get(), kCGImageAlphaPremultipliedLast));
    GraphicsContextCG ctx(cgContext.get());
    ctx.save();
    ctx.clip({ 0, 0, 10, 10 });
    ctx.saveTransform();
    EXPECT_FALSE(ctx.restore()); // This is being tested. A restore() that does not match the saveTransform() is ignored.
    EXPECT_EQ(2u, ctx.stackSize());
    EXPECT_EQ(IntRect(0, 0, 10, 10), ctx.clipBounds());

    EXPECT_TRUE(ctx.restoreTransform());
    EXPECT_TRUE(ctx.restore());
    EXPECT_EQ(0u, ctx.stackSize());
    EXPECT_EQ(IntRect(0, 0, 20, 20), ctx.clipBounds());
}

TEST(GraphicsContextTests, FillsWithBlurredShadowWithoutShadowBlurDrawCGShadows)
{
    constexpr size_t width = 64;
    constexpr size_t height = 64;
    auto colorSpace = ColorSpace::SRGB();
    auto makeContext = [&] {
        return adoptCF(CGBitmapContextCreate(nullptr, width, height, 8, 4 * width, colorSpace.platformColorSpace(), kCGImageAlphaPremultipliedLast));
    };
    auto draw = [](GraphicsContextCG& context) {
        context.setDropShadow({ { 4, 6 }, 5, Color::black });
        context.setFillColor(Color::blue);
        context.fillRect({ 8, 8, 12, 12 });
        context.fillRect({ 30, 8, 12, 12 }, Color::green);
        context.fillRoundedRect(FloatRoundedRect({ 8, 34, 20, 16 }, CornerRadii { 4 }), Color::red);
    };
    auto pixels = [](CGContextRef context) {
        CGContextFlush(context);
        auto* data = static_cast<const uint8_t*>(CGBitmapContextGetData(context));
        return Vector<uint8_t>(std::span { data, CGBitmapContextGetBytesPerRow(context) * CGBitmapContextGetHeight(context) });
    };

    RetainPtr recording = makeContext();
    GraphicsContextCG recordingContext(recording.get(), GraphicsContextCG::Unknown, RenderingMode::Unaccelerated, GraphicsContextCG::AllowsShadowBlur::No);
    draw(recordingContext);
    EXPECT_FALSE(recordingContext.canUseShadowBlur());

    // An accelerated context draws its shadows with CG.
    RetainPtr expected = makeContext();
    GraphicsContextCG expectedContext(expected.get(), GraphicsContextCG::Unknown, RenderingMode::Accelerated);
    draw(expectedContext);

    auto actualPixels = pixels(recording.get());
    EXPECT_EQ(actualPixels, pixels(expected.get()));

    // The fills cover about 600 pixels; their shadows cover more around them.
    size_t visiblePixels = 0;
    for (size_t i = 3; i < actualPixels.size(); i += 4)
        visiblePixels += !!actualPixels[i];
    EXPECT_GT(visiblePixels, 900u);
}

// A renderer call that reaches back into its own context: Swift's call made through a GraphicsContextView or a
// LentGraphicsContext of it, as callInRendererCallForTesting() does from C++. The renderer's call has the state borrowed, so
// a draw nested in it overlaps its access to the renderer, and a setter would free a brush or colour the call borrows.
static RetainPtr<CGContextRef> makeBusyGuardContext()
{
    return adoptCF(CGBitmapContextCreate(nullptr, 4, 4, 8, 16, ColorSpace::SRGB().platformColorSpace(), kCGImageAlphaPremultipliedLast));
}

TEST(GraphicsContextBusyGuardDeathTest, NestedDrawTraps)
{
    RetainPtr cgContext = makeBusyGuardContext();
    GraphicsContextCG ctx(cgContext.get());
    ASSERT_DEATH_IF_SUPPORTED(ctx.callInRendererCallForTesting([&] {
        ctx.fillRect(FloatRect { 0, 0, 1, 1 });
    }), "");
}

TEST(GraphicsContextBusyGuardDeathTest, NestedViewSettersTrap)
{
    RetainPtr cgContext = makeBusyGuardContext();
    GraphicsContextCG ctx(cgContext.get());
    GraphicsContextView view { ctx };
    ASSERT_DEATH_IF_SUPPORTED(ctx.callInRendererCallForTesting([&] {
        view.setFillColor(Color::red);
    }), "");
    ASSERT_DEATH_IF_SUPPORTED(ctx.callInRendererCallForTesting([&] {
        view.setFillRule(WindRule::EvenOdd);
    }), "");
    ASSERT_DEATH_IF_SUPPORTED(ctx.callInRendererCallForTesting([&] {
        view.setAlpha(0.5f);
    }), "");
    ASSERT_DEATH_IF_SUPPORTED(ctx.callInRendererCallForTesting([&] {
        view.setCompositeOperation(CompositeOperator::Copy, BlendMode::Normal);
    }), "");
    ASSERT_DEATH_IF_SUPPORTED(ctx.callInRendererCallForTesting([&] {
        view.setImageInterpolationQuality(InterpolationQuality::High);
    }), "");
    ASSERT_DEATH_IF_SUPPORTED(ctx.callInRendererCallForTesting([&] {
        view.clearDropShadow();
    }), "");
}

TEST(GraphicsContextBusyGuardDeathTest, NestedLentSettersTrap)
{
    RetainPtr cgContext = makeBusyGuardContext();
    GraphicsContextCG ctx(cgContext.get());
    LentGraphicsContext lent { ctx };
    ASSERT_DEATH_IF_SUPPORTED(ctx.callInRendererCallForTesting([&] {
        lent.setAlpha(0.5f);
    }), "");
    ASSERT_DEATH_IF_SUPPORTED(ctx.callInRendererCallForTesting([&] {
        lent.setCompositeOperation(CompositeOperator::Copy, BlendMode::Normal);
    }), "");
    ASSERT_DEATH_IF_SUPPORTED(ctx.callInRendererCallForTesting([&] {
        lent.setShouldSubpixelQuantizeFonts(true);
    }), "");
    ASSERT_DEATH_IF_SUPPORTED(ctx.callInRendererCallForTesting([&] {
        lent.setFillRule(WindRule::EvenOdd);
    }), "");
    ASSERT_DEATH_IF_SUPPORTED(ctx.callInRendererCallForTesting([&] {
        lent.setFillColor(Color::red);
    }), "");
    ASSERT_DEATH_IF_SUPPORTED(ctx.callInRendererCallForTesting([&] {
        lent.setStrokeColor(Color::red);
    }), "");
    ASSERT_DEATH_IF_SUPPORTED(ctx.callInRendererCallForTesting([&] {
        lent.setStrokeConicGradient(FloatPoint { }, 0, GradientColorStops { });
    }), "");
    ASSERT_DEATH_IF_SUPPORTED(ctx.callInRendererCallForTesting([&] {
        lent.setFillLinearGradient(FloatPoint { }, FloatPoint { 1, 1 }, GradientColorStops { });
    }), "");
    ASSERT_DEATH_IF_SUPPORTED(ctx.callInRendererCallForTesting([&] {
        lent.setStrokeThickness(2);
    }), "");
    ASSERT_DEATH_IF_SUPPORTED(ctx.callInRendererCallForTesting([&] {
        lent.setStrokeStyle(StrokeStyle::DashedStroke);
    }), "");
    ASSERT_DEATH_IF_SUPPORTED(ctx.callInRendererCallForTesting([&] {
        lent.setDropShadow(FloatSize { 1, 1 }, 2, Color::red);
    }), "");
}

// The control: what the guard must not stop. The same setters outside a renderer call, in one of another context, and in
// the context after a call has ended all run.
TEST(GraphicsContextBusyGuardTests, SettersOutsideTheCallRun)
{
    RetainPtr cgContext = makeBusyGuardContext();
    GraphicsContextCG ctx(cgContext.get());
    GraphicsContextView view { ctx };
    LentGraphicsContext lent { ctx };
    view.setFillColor(Color::red);
    view.setFillRule(WindRule::EvenOdd);
    view.setAlpha(0.5f);
    view.setCompositeOperation(CompositeOperator::Copy, BlendMode::Normal);
    view.setImageInterpolationQuality(InterpolationQuality::High);
    lent.setAlpha(0.25f);
    lent.setCompositeOperation(CompositeOperator::SourceOver, BlendMode::Normal);
    lent.setShouldSubpixelQuantizeFonts(true);
    lent.setFillRule(WindRule::EvenOdd);
    lent.setStrokeColor(Color::blue);
    lent.setStrokeConicGradient(FloatPoint { }, 0, GradientColorStops { });
    lent.setFillLinearGradient(FloatPoint { }, FloatPoint { 1, 1 }, GradientColorStops { });
    lent.setStrokeThickness(2);
    lent.setStrokeStyle(StrokeStyle::DashedStroke);
    lent.setDropShadow(FloatSize { 1, 1 }, 2, Color::red);
    lent.setFillColor(Color::red);
    EXPECT_EQ(ctx.fillColor(), Color::red);
    EXPECT_EQ(ctx.fillRule(), WindRule::EvenOdd);
    EXPECT_EQ(ctx.alpha(), 0.25f);

    RetainPtr otherCGContext = makeBusyGuardContext();
    GraphicsContextCG other(otherCGContext.get());
    GraphicsContextView otherView { other };
    ctx.callInRendererCallForTesting([&] {
        otherView.setFillColor(Color::blue);
        other.fillRect(FloatRect { 0, 0, 1, 1 });
    });
    EXPECT_EQ(other.fillColor(), Color::blue);

    // The call left the context idle: a call after it, and a setter, run.
    ctx.callInRendererCallForTesting([] { });
    view.setFillColor(Color::green);
    ctx.fillRect(FloatRect { 0, 0, 1, 1 });
    EXPECT_EQ(ctx.fillColor(), Color::green);
}

// A scaled image buffer is enlarged by the scale to whole pixels, and its context maps the size, or the rect, onto it: the
// same buffer and transform as an image buffer of the enlarged size scaled, or translated and scaled, by hand.
TEST(GraphicsContextScaledImageBufferTests, MapsTheSizeOrRectOntoTheBuffer)
{
    RetainPtr cgContext = makeBusyGuardContext();
    GraphicsContextCG ctx(cgContext.get());

    RefPtr sizeBuffer = ctx.createScaledImageBuffer(FloatSize { 10.25, 5 }, FloatSize { 2, 3 });
    ASSERT_TRUE(sizeBuffer);
    EXPECT_EQ(sizeBuffer->logicalSize(), (FloatSize { 21, 15 }));
    RefPtr expectedSizeBuffer = ctx.createImageBuffer(FloatSize { 21, 15 });
    ASSERT_TRUE(expectedSizeBuffer);
    expectedSizeBuffer->context().scale(FloatSize { 21, 15 } / FloatSize { 10.25, 5 });
    EXPECT_EQ(sizeBuffer->context().getCTM(), expectedSizeBuffer->context().getCTM());

    // The rect scales to (2.5, 5, 6, 8), whose enclosing rect is (2, 5, 7, 8).
    RefPtr rectBuffer = ctx.createScaledImageBuffer(FloatRect { 1.25, 2.5, 3, 4 }, FloatSize { 2, 2 });
    ASSERT_TRUE(rectBuffer);
    EXPECT_EQ(rectBuffer->logicalSize(), (FloatSize { 7, 8 }));
    RefPtr expectedRectBuffer = ctx.createImageBuffer(FloatSize { 7, 8 });
    ASSERT_TRUE(expectedRectBuffer);
    expectedRectBuffer->context().translate(-2, -5);
    expectedRectBuffer->context().scale(FloatSize { 2, 2 });
    EXPECT_EQ(rectBuffer->context().getCTM(), expectedRectBuffer->context().getCTM());

    EXPECT_FALSE(ctx.createScaledImageBuffer(FloatSize { 0, 5 }, FloatSize { 2, 2 }));
    EXPECT_FALSE(ctx.createScaledImageBuffer(FloatRect { 1, 1, 0, 4 }, FloatSize { 2, 2 }));
}

} // namespace TestWebKitAPI

#endif // USE(CG)
