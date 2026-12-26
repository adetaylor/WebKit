/*
 * Copyright (C) Research In Motion Limited 2010, 2012. All rights reserved.
 * Copyright (C) 2015-2019 Apple Inc. All rights reserved.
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

#pragma once

#include <WebCore/SVGPathConsumer.h>
#include <wtf/text/WTFString.h>

namespace WebCore {

class FloatPoint;
class Path;
class SVGPathByteStream;

// Path -> String
WEBCORE_EXPORT String buildStringFromPath(const Path&);

// String/SVGPathByteStream -> Path
WEBCORE_EXPORT Path buildPathFromString(StringView);
WEBCORE_EXPORT Path buildPathFromByteStream(const SVGPathByteStream&);

// Path text -> the consumer's calls. Returns false where SVGPathParser::parse() does.
WEBCORE_EXPORT bool parseSVGPathString(StringView, SVGPathConsumer&, PathParsingMode, bool checkForInitialMoveTo = true);

// String -> SVGPathByteStream
WEBCORE_EXPORT bool buildSVGPathByteStreamFromString(StringView, SVGPathByteStream&, PathParsingMode);

// SVGPathByteStream -> String
WEBCORE_EXPORT bool buildStringFromByteStream(const SVGPathByteStream&, String&, PathParsingMode, bool checkForInitialMoveTo = true);

WEBCORE_EXPORT bool canBlendSVGPathByteStreams(const SVGPathByteStream& from, const SVGPathByteStream& to);

WEBCORE_EXPORT bool buildAnimatedSVGPathByteStream(const SVGPathByteStream& from, const SVGPathByteStream& to, SVGPathByteStream& result, float progress);
WEBCORE_EXPORT bool addToSVGPathByteStream(SVGPathByteStream& streamToAppendTo, const SVGPathByteStream& from, unsigned repeatCount = 1);

WEBCORE_EXPORT unsigned getSVGPathSegAtLengthFromSVGPathByteStream(const SVGPathByteStream&, float length);
WEBCORE_EXPORT float getTotalLengthOfSVGPathByteStream(const SVGPathByteStream&);
WEBCORE_EXPORT FloatPoint getPointAtLengthOfSVGPathByteStream(const SVGPathByteStream&, float length);

// Convert an SVG path byte stream containing a mixed of relative/absolute draw commands into another byte stream
// such that all draw commands are absolute. Returns nullptr if an error occurs.
WEBCORE_EXPORT std::optional<SVGPathByteStream> convertSVGPathByteStreamToAbsoluteCoordinates(const SVGPathByteStream&);

} // namespace WebCore
