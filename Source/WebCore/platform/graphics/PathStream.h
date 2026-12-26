/*
 * Copyright (C) 2023 Apple Inc. All rights reserved.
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

#pragma once

#include "PathImpl.h"
#include "PathSegment.h"
#include <wtf/DataRef.h>
#include <wtf/TZoneMalloc.h>
#include <wtf/ThreadSafeRefCounted.h>
#include <wtf/Vector.h>

namespace WebCore {

using OptionalPathSegment = std::optional<PathSegment>;

enum class IsTransient : bool { No, Yes };

// What the Swift compute functions of a segment span (pathStreamCompute*) take, named for Swift (PathStream.swift), which cannot spell a std::span.
using PathSegmentSpan = std::span<const PathSegment>;

class PathStream;

// What Swift calls PathStream::create(PathPointVector)'s parameter and result.
using PathPointVector = Vector<FloatPoint>;
using RefPathStream = Ref<PathStream>;
using RefPathImpl = Ref<PathImpl>;

class SWIFT_PRIVATE_FILEID("WebCore/PathStream.swift") PathStream final : public PathImpl {
    WTF_MAKE_TZONE_ALLOCATED(PathStream);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(PathStream);
public:
    // Out of line and declared first, so it is the key function and the vtable is emitted in PathStream.cpp. Otherwise the key function
    // is definitelyEqual(), which PathStream.swift defines, and the Swift module emits the vtable with RTTI that PathImpl (-fno-rtti) lacks.
    ~PathStream() final;

    NODELETE static Ref<PathStream> create();
    static Ref<PathStream> create(PathSegment&&);
    static Ref<PathStream> create(PathPointVector);
    NODELETE static Ref<PathStream> create(Vector<PathSegment>&&, IsTransient = IsTransient::Yes);

    bool definitelyEqual(const PathImpl&) const final;
    Ref<PathImpl> copy() const final;

    void add(PathMoveTo) final;
    void add(PathLineTo) final;
    void add(PathQuadCurveTo) final;
    void add(PathBezierCurveTo) final;
    void add(PathArcTo) final;
    void add(PathArc) final;
    void add(PathClosedArc) final;
    void add(PathEllipse) final;
    void add(PathEllipseInRect) final;
    void add(PathRect) final;
    void add(PathRoundedRect) final;
    void add(PathContinuousRoundedRect) final;
    void add(PathCloseSubpath) final;

    const Vector<PathSegment>* segmentsIfExists() const LIFETIME_BOUND final { return &m_segments; }
    Vector<PathSegment> segments() const final { return m_segments; }

    void applySegments(NOESCAPE const PathSegmentApplier&) const final;
    bool applyElements(NOESCAPE const PathElementApplier&) const final;

    bool transform(AffineTransform) final;

    FloatRect fastBoundingRect() const final;
    FloatRect boundingRect() const final;

    bool hasSubpaths() const final;

    bool isTransient() const final { return m_isTransient == IsTransient::Yes; }

private:
    PathStream() = default;
    PathStream(PathSegment&&);
    PathStream(Vector<PathSegment>&&, IsTransient);
    PathStream(const Vector<PathSegment>&);

    NODELETE static Ref<PathStream> create(const Vector<PathSegment>&);

    // FIXME: (rdar://155050719) Swift cannot build or read a PathSegment's variant, so PathStream.swift does it through these.
    // It also cannot downcast a PathImpl or convert a Ref, so these do that too.
    template<typename Alternative> static PathSegment segmentOf(Alternative alternative) { return PathSegment { PathSegment::Data { alternative } }; }
    static std::optional<FloatPoint> moveToPoint(const PathSegment& segment) { auto* moveTo = std::get_if<PathMoveTo>(&segment.data()); return moveTo ? std::optional { moveTo->point } : std::nullopt; }
    static RefPtr<const PathStream> asPathStream(const PathImpl& pathImpl) { return dynamicDowncast<PathStream>(pathImpl); }
    // Swift copies the whole Vector to pass m_segments to create() (a copy_addr under a dynamic access, and
    // create() copies it again), so copy() builds the stream here, in place.
    Ref<PathImpl> copiedStream() const { return create(m_segments); }
    static bool streamsEqual(const PathStream& a, const PathStream& b) { return &a == &b || a.m_segments == b.m_segments; }

    bool isPathStream() const final { return true; }

    OptionalPathSegment singleSegment() const final;

    bool isClosed() const final;
    FloatPoint currentPoint() const final;

    // FIXME: Swift copies the whole Vector to call m_segments.size() (a copy_addr under a dynamic access),
    // so transform() and singleSegment() read the count through this, in place.
    size_t segmentCount() const { return m_segments.size(); }

    Vector<PathSegment> m_segments;
    const IsTransient m_isTransient { IsTransient::Yes };
};

} // namespace WebCore

SPECIALIZE_TYPE_TRAITS_BEGIN(WebCore::PathStream)
    static bool isType(const WebCore::PathImpl& pathImpl) { return pathImpl.isPathStream(); }
SPECIALIZE_TYPE_TRAITS_END()
