/*
 * Copyright (C) 2003-2023 Apple Inc. All rights reserved.
 * Copyright (C) 2006, 2008 Rob Buis <buis@kde.org>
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

#include "config.h"
#include "PathCG.h"

#if USE(CG)

#include "CGUtilities.h"
#include "GraphicsContextCG.h"
#include "PathStream.h"
#include <array>
#include <mutex>
#include <pal/spi/cg/CoreGraphicsSPI.h>
#include <wtf/NeverDestroyed.h>
#include <wtf/RetainPtr.h>
#include <wtf/TZoneMallocInlines.h>
namespace WebCore {

// Below contains two implementations per path element implementation:
// the member to add the path element to the PathCG, and correspoding implementation
// for adding path segment directly to the CGContext. Keep these in sync.

WTF_MAKE_TZONE_ALLOCATED_IMPL(PathCG);

Ref<PathCG> PathCG::create(std::span<const PathSegment> segments)
{
    RetainPtr platformPath = adoptCF(CGPathCreateMutable());
    for (auto& segment : segments)
        addToCGPath(platformPath.get(), segment);
    return PathCG::create(WTF::move(platformPath));
}

Ref<PathCG> PathCG::create(RetainPtr<CGMutablePathRef>&& platformPath)
{
    return adoptRef(*new PathCG(WTF::move(platformPath)));
}

PlatformPathPtr PathCG::emptyPlatformPath()
{
    static LazyNeverDestroyed<RetainPtr<CGMutablePathRef>> emptyPath;
    static std::once_flag onceFlag;
    std::call_once(onceFlag, [] {
        emptyPath.construct(adoptCF(CGPathCreateMutable()));
    });
    return emptyPath.get().get();
}

PathCG::PathCG(RetainPtr<CGMutablePathRef>&& platformPath)
    : m_platformPath(WTF::move(platformPath))
{
    ASSERT(m_platformPath);
}

bool PathCG::definitelyEqual(const PathImpl& otherImpl) const
{
    RefPtr otherAsPathCGImpl = dynamicDowncast<PathCG>(otherImpl);
    if (!otherAsPathCGImpl) {
        // We could convert other to a CG path to compare, but that would be expensive.
        return false;
    }

    if (otherAsPathCGImpl.get() == this)
        return true;

    if (!m_platformPath && !otherAsPathCGImpl->m_platformPath)
        return true;

    return CGPathEqualToPath(m_platformPath, otherAsPathCGImpl->m_platformPath);
}

Ref<PathImpl> PathCG::copy() const
{
    return create({ platformPath() });
}

PlatformPathPtr PathCG::platformPath() const
{
    return m_platformPath.get();
}

const RetainPtr<CGMutablePathRef>& PathCG::ensureMutablePlatformPath()
{
    if (CFGetRetainCount(m_platformPath.get()) > 1)
        m_platformPath = adoptCF(CGPathCreateMutableCopy(m_platformPath.get()));
    return m_platformPath;
}

void PathCG::add(PathMoveTo moveTo)
{
    addToCGPath(ensureMutablePlatformPath(), moveTo);
}

void PathCG::add(PathLineTo lineTo)
{
    addToCGPath(ensureMutablePlatformPath(), lineTo);
}

void PathCG::add(PathQuadCurveTo quadTo)
{
    addToCGPath(ensureMutablePlatformPath(), quadTo);
}

void PathCG::add(PathBezierCurveTo bezierTo)
{
    addToCGPath(ensureMutablePlatformPath(), bezierTo);
}

void PathCG::add(PathArcTo arcTo)
{
    addToCGPath(ensureMutablePlatformPath(), arcTo);
}

void PathCG::add(PathArc arc)
{
    addToCGPath(ensureMutablePlatformPath(), arc);
}

void PathCG::add(PathClosedArc closedArc)
{
    addToCGPath(ensureMutablePlatformPath(), closedArc);
}

void PathCG::add(PathEllipse ellipse)
{
    addToCGPath(ensureMutablePlatformPath(), ellipse);
}

void PathCG::add(PathEllipseInRect ellipseInRect)
{
    addToCGPath(ensureMutablePlatformPath(), ellipseInRect);
}

void PathCG::add(PathRect rect)
{
    addToCGPath(ensureMutablePlatformPath(), rect);
}

void PathCG::add(PathRoundedRect roundedRect)
{
    addToCGPath(ensureMutablePlatformPath(), roundedRect);
}

void PathCG::add(PathContinuousRoundedRect continuousRoundedRect)
{
    addToCGPath(ensureMutablePlatformPath(), continuousRoundedRect);
}

void PathCG::add(PathCloseSubpath closeSubPath)
{
    addToCGPath(ensureMutablePlatformPath(), closeSubPath);
}

void PathCG::addPath(const PathCG& path, const AffineTransform& transform)
{
    CGAffineTransform transformCG = transform;

    // CG doesn't allow adding a path to itself. Optimize for the common case
    // and copy the path for the self referencing case.
    if (platformPath() != path.platformPath()) {
        CGPathAddPath(ensureMutablePlatformPath(), &transformCG, protect(path.platformPath()));
        return;
    }

    RetainPtr pathCopy = adoptCF(CGPathCreateCopy(protect(path.platformPath())));
    CGPathAddPath(ensureMutablePlatformPath(), &transformCG, pathCopy.get());
}

static void pathElementApplierCallback(void* info, const CGPathElement* element)
{
    const auto& applier = *(PathElementApplier*)info;
    auto cgPoints = pointsSpan(element);

    switch (element->type) {
    case kCGPathElementMoveToPoint:
        applier({ PathElement::Type::MoveToPoint, { cgPoints[0] } });
        break;

    case kCGPathElementAddLineToPoint:
        applier({ PathElement::Type::AddLineToPoint, { cgPoints[0] } });
        break;

    case kCGPathElementAddQuadCurveToPoint:
        applier({ PathElement::Type::AddQuadCurveToPoint, { cgPoints[0], cgPoints[1] } });
        break;

    case kCGPathElementAddCurveToPoint:
        applier({ PathElement::Type::AddCurveToPoint, { cgPoints[0], cgPoints[1], cgPoints[2] } });
        break;

    case kCGPathElementCloseSubpath:
        applier({ PathElement::Type::CloseSubpath, { } });
        break;
    }
}

bool PathCG::applyElements(NOESCAPE const PathElementApplier& applier) const
{
    CGPathApply(m_platformPath, (void*)&applier, pathElementApplierCallback);
    return true;
}

FloatPoint PathCG::currentPoint() const
{
    return CGPathGetCurrentPoint(m_platformPath);
}

bool PathCG::transform(AffineTransform transform)
{
    CGAffineTransform transformCG = transform;
    m_platformPath = adoptCF(CGPathCreateMutableCopyByTransformingPath(m_platformPath, &transformCG));
    return true;
}

static void copyClosingSubpathsApplierFunction(void* info, const CGPathElement* element)
{
    CGMutablePathRef path = static_cast<CGMutablePathRef>(info);
    auto points = pointsSpan(element);

    switch (element->type) {
    case kCGPathElementMoveToPoint:
        if (!CGPathIsEmpty(path)) // to silence a warning when trying to close an empty path
            CGPathCloseSubpath(path); // This is the only change from CGPathCreateMutableCopy
        CGPathMoveToPoint(path, 0, points[0].x, points[0].y);
        break;
    case kCGPathElementAddLineToPoint:
        CGPathAddLineToPoint(path, 0, points[0].x, points[0].y);
        break;
    case kCGPathElementAddQuadCurveToPoint:
        CGPathAddQuadCurveToPoint(path, 0, points[0].x, points[0].y, points[1].x, points[1].y);
        break;
    case kCGPathElementAddCurveToPoint:
        CGPathAddCurveToPoint(path, 0, points[0].x, points[0].y, points[1].x, points[1].y, points[2].x, points[2].y);
        break;
    case kCGPathElementCloseSubpath:
        CGPathCloseSubpath(path);
        break;
    }
}

static RetainPtr<CGMutablePathRef> copyCGPathClosingSubpaths(CGPathRef originalPath)
{
    auto path = adoptCF(CGPathCreateMutable());
    CGPathApply(originalPath, path.get(), copyClosingSubpathsApplierFunction);
    CGPathCloseSubpath(path.get());
    return path;
}

bool PathCG::contains(const FloatPoint &point, WindRule rule) const
{
    if (!fastBoundingRect().contains(point))
        return false;

    // CGPathContainsPoint returns false for non-closed paths, as a work-around, we copy
    // and close the path first. Radar 4758998 asks for a better CG API to use.
    auto path = copyCGPathClosingSubpaths(m_platformPath);
    return CGPathContainsPoint(path.get(), nullptr, point, rule == WindRule::EvenOdd);
}

NODELETE static size_t putBytesNowhere(void*, const void*, size_t count)
{
    return count;
}

static RetainPtr<CGContextRef> createScratchContext()
{
    CGDataConsumerCallbacks callbacks = { putBytesNowhere, 0 };
    auto consumer = adoptCF(CGDataConsumerCreate(0, &callbacks));
    auto context = adoptCF(CGPDFContextCreate(consumer.get(), 0, 0));

    constexpr std::array<CGFloat, 4> black { 0, 0, 0, 1 };
    CGContextSetFillColor(context.get(), black.data());
    CGContextSetStrokeColor(context.get(), black.data());

    return context;
}

static inline CGContextRef scratchContext()
{
    static NeverDestroyed<ThreadSpecific<RetainPtr<CGContextRef>>> context;

    auto& result = *context.get();
    if (!result)
        result = createScratchContext();

    return result.get();
}

bool PathCG::strokeContains(const FloatPoint& point, NOESCAPE const Function<void(GraphicsContext&)>& strokeStyleApplier) const
{
    ASSERT(strokeStyleApplier);

    RetainPtr context = scratchContext();

    CGContextSaveGState(context);
    CGContextBeginPath(context);
    CGContextAddPath(context, m_platformPath);

    GraphicsContextCG graphicsContext(context);
    strokeStyleApplier(graphicsContext);

    bool hitSuccess = CGContextPathContainsPoint(graphicsContext.platformContext(), point, kCGPathStroke);
    CGContextRestoreGState(context);

    return hitSuccess;
}

FloatRect PathCG::fastBoundingRect() const
{
    return zeroRectIfNull(CGPathGetBoundingBox(m_platformPath));
}

FloatRect PathCG::boundingRect() const
{
    // CGPathGetBoundingBox includes the path's control points, CGPathGetPathBoundingBox does not.
    return zeroRectIfNull(CGPathGetPathBoundingBox(m_platformPath));
}

FloatRect PathCG::strokeBoundingRect(const Path& path, NOESCAPE const Function<void(GraphicsContext&)>& strokeStyleApplier)
{
    RetainPtr context = scratchContext();

    CGContextSaveGState(context);
    CGContextBeginPath(context);
    addToCGContextPath(context.get(), path);

    if (strokeStyleApplier) {
        GraphicsContextCG graphicsContext(context);
        strokeStyleApplier(graphicsContext);
        CGContextReplacePathWithStrokedPath(graphicsContext.platformContext());
    } else
        CGContextReplacePathWithStrokedPath(context);
    CGRect box = CGContextIsPathEmpty(context) ? CGRectZero : CGContextGetPathBoundingBox(context);
    CGContextRestoreGState(context);

    return zeroRectIfNull(box);
}

void addToCGContextPath(CGContextRef context, Path path)
{
    if (auto* singleSegment = path.singleSegmentIfExists(); singleSegment) [[likely]] {
        addToCGContextPath(context, *singleSegment);
        return;
    }
    if (auto* segments = path.segmentsIfExists(); segments) [[likely]] {
        for (auto& segment : *segments)
            addToCGContextPath(context, segment);
        return;
    }
    CGContextAddPath(context, protect(path.platformPath()));
}

void addToCGContextPath(CGContextRef context, const PathImpl& impl)
{
    if (auto* segments = impl.segmentsIfExists()) {
        for (auto& segment : *segments)
            addToCGContextPath(context, segment);
        return;
    }
    CGContextAddPath(context, downcast<PathCG>(impl).platformPath());
}

} // namespace WebCore

template<typename Segment> static constexpr bool isPathSegmentKind(CGRendererPathSegmentKind kind)
{
    return static_cast<size_t>(kind) == WTF::alternativeIndexV<Segment, WebCore::PathSegment::Data>;
}
static_assert(isPathSegmentKind<WebCore::PathMoveTo>(CGRendererPathSegmentKind::MoveTo));
static_assert(isPathSegmentKind<WebCore::PathLineTo>(CGRendererPathSegmentKind::LineTo));
static_assert(isPathSegmentKind<WebCore::PathQuadCurveTo>(CGRendererPathSegmentKind::QuadCurveTo));
static_assert(isPathSegmentKind<WebCore::PathBezierCurveTo>(CGRendererPathSegmentKind::BezierCurveTo));
static_assert(isPathSegmentKind<WebCore::PathArcTo>(CGRendererPathSegmentKind::ArcTo));
static_assert(isPathSegmentKind<WebCore::PathArc>(CGRendererPathSegmentKind::Arc));
static_assert(isPathSegmentKind<WebCore::PathClosedArc>(CGRendererPathSegmentKind::ClosedArc));
static_assert(isPathSegmentKind<WebCore::PathEllipse>(CGRendererPathSegmentKind::Ellipse));
static_assert(isPathSegmentKind<WebCore::PathEllipseInRect>(CGRendererPathSegmentKind::EllipseInRect));
static_assert(isPathSegmentKind<WebCore::PathRect>(CGRendererPathSegmentKind::Rect));
static_assert(isPathSegmentKind<WebCore::PathRoundedRect>(CGRendererPathSegmentKind::RoundedRect));
static_assert(isPathSegmentKind<WebCore::PathContinuousRoundedRect>(CGRendererPathSegmentKind::ContinuousRoundedRect));
static_assert(isPathSegmentKind<WebCore::PathDataLine>(CGRendererPathSegmentKind::DataLine));
static_assert(isPathSegmentKind<WebCore::PathDataQuadCurve>(CGRendererPathSegmentKind::DataQuadCurve));
static_assert(isPathSegmentKind<WebCore::PathDataBezierCurve>(CGRendererPathSegmentKind::DataBezierCurve));
static_assert(isPathSegmentKind<WebCore::PathDataArc>(CGRendererPathSegmentKind::DataArc));
static_assert(isPathSegmentKind<WebCore::PathCloseSubpath>(CGRendererPathSegmentKind::CloseSubpath));
static_assert(WTF::VariantSizeV<WebCore::PathSegment::Data> == static_cast<size_t>(CGRendererPathSegmentKind::CloseSubpath) + 1);

WebCore::Path CGRendererPathOfPlatformPath(CGPathRef platformPath)
{
    return WebCore::Path { WebCore::PathCG::create(adoptCF(CGPathCreateMutableCopy(platformPath))) };
}

CGPathRef CGRendererCopyPlatformPath(const WebCore::PathImpl& impl)
{
    if (auto* stream = dynamicDowncast<WebCore::PathStream>(impl)) {
        RetainPtr path = adoptCF(CGPathCreateMutable());
        for (auto& segment : *stream->segmentsIfExists())
            WebCore::addToCGPath(path.get(), segment);
        return path.leakRef();
    }
    return RetainPtr<CGPathRef> { downcast<WebCore::PathCG>(impl).platformPath() }.leakRef();
}

#endif // USE(CG)
