/*
 * Copyright (C) Research In Motion Limited 2010, 2012. All rights reserved.
 * Copyright (C) 2015 Apple Inc. All rights reserved.
 *
 * This library is free software; you can redistribute it and/or
 * modify it under the terms of the GNU Library General Public
 * License as published by the Free Software Foundation; either
 * version 2 of the License, or (at your option) any later version.
 *
 * This library is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
 * Library General Public License for more details.
 *
 * You should have received a copy of the GNU Library General Public License
 * along with this library; see the file COPYING.LIB.  If not, write to
 * the Free Software Foundation, Inc., 51 Franklin Street, Fifth Floor,
 * Boston, MA 02110-1301, USA.
 */

#include "config.h"
#include "SVGPathUtilities.h"

#include "FloatPoint.h"
#include "Path.h"
#include "SVGPathBuilder.h"
#include "SVGPathByteStreamSource.h"
#include "SVGPathConsumer.h"
#include "SVGPathData.h"
#include "SVGPathElement.h"
#include "SVGPathParser.h"
#include "SVGPathStringBuilder.h"
#include "WebCore-Swift.h"
#include <array>
#include <wtf/StdLibExtras.h>

namespace WebCore {

// Calls the consumer as the records say, which SVGPathData.swift produced. Returns false for a record that is not one it
// writes, and clears `keepGoing` when the consumer stops the parse.
static bool replaySVGPathRecords(SVGPathConsumer& consumer, std::span<const uint8_t> types, std::span<const float> coordinates, size_t count, bool& keepGoing)
{
    if (count > svgPathRecordCapacity)
        return false;

    for (size_t i = 0; i < count; ++i) {
        auto type = types[i * svgPathTypeBytesPerRecord];
        auto flags = types[i * svgPathTypeBytesPerRecord + 1];
        if (type > static_cast<uint8_t>(SVGPathSegType::CurveToQuadraticSmoothRel) || (flags & ~svgPathKnownFlags))
            return false;

        auto record = coordinates.subspan(i * svgPathCoordinatesPerRecord, svgPathCoordinatesPerRecord);
        FloatPoint a { record[0], record[1] };
        FloatPoint b { record[2], record[3] };
        FloatPoint c { record[4], record[5] };
        // Each type's odd value is its relative form.
        auto mode = (type & 1) ? RelativeCoordinates : AbsoluteCoordinates;

        switch (static_cast<SVGPathSegType>(type)) {
        case SVGPathSegType::Unknown:
            break;
        case SVGPathSegType::ClosePath:
            consumer.closePath();
            break;
        case SVGPathSegType::MoveToAbs:
        case SVGPathSegType::MoveToRel:
            consumer.moveTo(a, flags & svgPathFlagClosed, mode);
            break;
        case SVGPathSegType::LineToAbs:
        case SVGPathSegType::LineToRel:
            consumer.lineTo(a, mode);
            break;
        case SVGPathSegType::CurveToCubicAbs:
        case SVGPathSegType::CurveToCubicRel:
            consumer.curveToCubic(a, b, c, mode);
            break;
        case SVGPathSegType::CurveToQuadraticAbs:
        case SVGPathSegType::CurveToQuadraticRel:
            consumer.curveToQuadratic(a, b, mode);
            break;
        case SVGPathSegType::ArcAbs:
        case SVGPathSegType::ArcRel:
            consumer.arcTo(a.x(), a.y(), b.x(), flags & svgPathFlagLargeArc, flags & svgPathFlagSweep, c, mode);
            break;
        case SVGPathSegType::LineToHorizontalAbs:
        case SVGPathSegType::LineToHorizontalRel:
            consumer.lineToHorizontal(a.x(), mode);
            break;
        case SVGPathSegType::LineToVerticalAbs:
        case SVGPathSegType::LineToVerticalRel:
            consumer.lineToVertical(a.x(), mode);
            break;
        case SVGPathSegType::CurveToCubicSmoothAbs:
        case SVGPathSegType::CurveToCubicSmoothRel:
            consumer.curveToCubicSmooth(a, b, mode);
            break;
        case SVGPathSegType::CurveToQuadraticSmoothAbs:
        case SVGPathSegType::CurveToQuadraticSmoothRel:
            consumer.curveToQuadraticSmooth(a, mode);
            break;
        default:
            return false;
        }

        if ((flags & svgPathFlagEndOfCommand) && !consumer.continueConsuming()) {
            keepGoing = false;
            return true;
        }
        if (flags & svgPathFlagIncrementSegmentCount)
            consumer.incrementPathSegmentCount();
    }
    return true;
}

// SVGPathParser::parse() over path text, which SVGPathData.swift parses a chunk at a time: `handle` is called with the records of
// each chunk before the next is parsed, so a consumer that stops the parse costs at most one chunk's parsing. It returns false for
// records it cannot use, and clears `keepGoing` to stop the parse.
// FIXME: Replay the records in Swift, and delete this and replaySVGPathRecords(), when Swift can receive a std::span safely
// (rdar://186723514).
template<typename Handler>
static bool parseSVGPathChunks(StringView d, PathParsingMode parsingMode, bool checkForInitialMoveTo, Handler&& handle)
{
    std::array<uint32_t, svgPathStateSize> state { };
    std::array<uint8_t, svgPathRecordCapacity * svgPathTypeBytesPerRecord> types;
    std::array<float, svgPathRecordCapacity * svgPathCoordinatesPerRecord> coordinates;
    uint32_t options = (parsingMode == UnalteredParsing ? svgPathOptionUnaltered : 0) | (checkForInitialMoveTo ? svgPathOptionCheckForInitialMoveTo : 0);

    uint32_t cursor = 0;
    while (true) {
        uint32_t count = d.is8Bit()
            ? parseSVGPathChunk8(WTF::bytesOfLatin1Characters(d.span8()), options, std::span { state }, std::span { types }, std::span { coordinates })
            : parseSVGPathChunk16(d.span16(), options, std::span { state }, std::span { types }, std::span { coordinates });
        if (count == svgPathInvalidBuffers)
            return false;

        bool keepGoing = true;
        if (!handle(std::span { types }, std::span { coordinates }, count, keepGoing))
            return false;
        if (!keepGoing)
            return true;

        switch (state[0]) {
        case svgPathPhaseDone:
            return true;
        case svgPathPhaseRunning:
            // A parse that is still running has consumed text, so a call that did not move the cursor is a bug: stop, as a failed parse does.
            if (state[1] <= cursor)
                return false;
            cursor = state[1];
            break;
        default:
            return false;
        }
    }
}

bool parseSVGPathString(StringView d, SVGPathConsumer& consumer, PathParsingMode parsingMode, bool checkForInitialMoveTo)
{
    return parseSVGPathChunks(d, parsingMode, checkForInitialMoveTo, [&](std::span<const uint8_t> types, std::span<const float> coordinates, size_t count, bool& keepGoing) {
        return replaySVGPathRecords(consumer, types, coordinates, count, keepGoing);
    });
}

Path buildPathFromString(StringView d)
{
    if (d.isEmpty())
        return { };

    Path path;
    SVGPathBuilder builder(path);
    parseSVGPathString(d, builder, NormalizedParsing);
    return path;
}

String buildStringFromPath(const Path& path)
{
    StringBuilder builder;

    if (!path.isEmpty()) {
        path.applyElements([&builder] (const PathElement& element) {
            switch (element.type) {
            case PathElement::Type::MoveToPoint:
                builder.append('M', element.points[0].x(), ' ', element.points[0].y());
                break;
            case PathElement::Type::AddLineToPoint:
                builder.append('L', element.points[0].x(), ' ', element.points[0].y());
                break;
            case PathElement::Type::AddQuadCurveToPoint:
                builder.append('Q', element.points[0].x(), ' ', element.points[0].y(), ',', element.points[1].x(), ' ', element.points[1].y());
                break;
            case PathElement::Type::AddCurveToPoint:
                builder.append('C', element.points[0].x(), ' ', element.points[0].y(), ',', element.points[1].x(), ' ', element.points[1].y(), ',', element.points[2].x(), ' ', element.points[2].y());
                break;
            case PathElement::Type::CloseSubpath:
                builder.append('Z');
                break;
            }
        });
    }

    return builder.toString();
}

Path buildPathFromByteStream(const SVGPathByteStream& stream)
{
    if (stream.isEmpty())
        return { };

    if (auto path = stream.cachedPath())
        return path.value();

    Path path;
    SVGPathBuilder builder(path);
    SVGPathByteStreamSource source(stream);
    SVGPathParser::parse(source, builder);
    path = Path::createNonTransient(path.segments());
    stream.cachePath(path);
    return path;
}

bool buildStringFromByteStream(const SVGPathByteStream& stream, String& result, PathParsingMode parsingMode, bool checkForInitialMoveTo)
{
    if (stream.isEmpty())
        return true;

    SVGPathByteStreamSource source(stream);
    return SVGPathParser::parseToString(source, result, parsingMode, checkForInitialMoveTo);
}

bool buildSVGPathByteStreamFromString(StringView d, SVGPathByteStream& result, PathParsingMode parsingMode)
{
    result.clear();
    if (d.isEmpty())
        return true;

    std::array<uint8_t, svgPathRecordCapacity * svgPathMaximumBytesPerRecord> bytes;
    bool ok = parseSVGPathChunks(d, parsingMode, true, [&](std::span<uint8_t> types, std::span<float> coordinates, uint32_t count, bool&) {
        auto size = encodeSVGPathRecords(types, coordinates, count, std::span { bytes });
        if (size == svgPathInvalidBuffers)
            return false;
        result.append(std::span<const uint8_t> { bytes }.first(size));
        return true;
    });
    result.shrinkToFit();
    return ok;
}

// Blends the bytes of two streams in SVGPathData.swift and appends the bytes it wrote to `result`, if there is one.
static bool blendSVGPathByteStreams(const SVGPathByteStream& fromStream, const SVGPathByteStream& toStream, SVGPathByteStream* result, uint32_t mode, float progress, unsigned repeatCount)
{
    Vector<uint8_t> output(result ? toStream.size() : 0);
    uint64_t packed = blendSVGPathBytes(fromStream.bytes().span(), toStream.bytes().span(), output.mutableSpan(), mode, progress, repeatCount);
    if (result)
        result->append(output.span().first(static_cast<uint32_t>(packed)));
    return packed >> svgPathBlendSucceededShift;
}

bool canBlendSVGPathByteStreams(const SVGPathByteStream& fromStream, const SVGPathByteStream& toStream)
{
    return blendSVGPathByteStreams(fromStream, toStream, nullptr, svgPathBlendModeCanBlend, 0, 0);
}

bool buildAnimatedSVGPathByteStream(const SVGPathByteStream& fromStream, const SVGPathByteStream& toStream, SVGPathByteStream& result, float progress)
{
    ASSERT(&toStream != &result);
    result.clear();
    if (toStream.isEmpty())
        return true;

    return blendSVGPathByteStreams(fromStream, toStream, &result, svgPathBlendModeInterpolate, progress, 0);
}

bool addToSVGPathByteStream(SVGPathByteStream& streamToAppendTo, const SVGPathByteStream& byStream, unsigned repeatCount)
{
    // The byStream will be blended with streamToAppendTo. So streamToAppendTo has to have elements.
    if (streamToAppendTo.isEmpty() || byStream.isEmpty())
        return true;

    // The blend is appended to streamToAppendTo, which has to be cleared first.
    SVGPathByteStream fromStreamCopy = WTF::move(streamToAppendTo);
    return blendSVGPathByteStreams(fromStreamCopy, byStream, &streamToAppendTo, svgPathBlendModeAdd, 0, repeatCount);
}

unsigned getSVGPathSegAtLengthFromSVGPathByteStream(const SVGPathByteStream& stream, float length)
{
    return segmentAtLengthOfSVGPathBytes(stream.bytes().span(), length);
}

float getTotalLengthOfSVGPathByteStream(const SVGPathByteStream& stream)
{
    return totalLengthOfSVGPathBytes(stream.bytes().span());
}

FloatPoint getPointAtLengthOfSVGPathByteStream(const SVGPathByteStream& stream, float length)
{
    return pointAtLengthOfSVGPathBytes(stream.bytes().span(), length);
}

std::optional<SVGPathByteStream> convertSVGPathByteStreamToAbsoluteCoordinates(const SVGPathByteStream& stream)
{
    SVGPathByteStream result;
    Vector<uint8_t> output(stream.size());
    auto size = convertSVGPathBytesToAbsolute(stream.bytes().span(), output.mutableSpan());
    if (size == svgPathInvalidBuffers)
        return std::nullopt;
    result.append(output.span().first(size));
    return result;
}

}
