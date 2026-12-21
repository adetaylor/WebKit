/*
 * Copyright (C) 2021-2026 Apple Inc. All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 *
 * 1.  Redistributions of source code must retain the above copyright
 *     notice, this list of conditions and the following disclaimer.
 * 2.  Redistributions in binary form must reproduce the above copyright
 *     notice, this list of conditions and the following disclaimer in the
 *     documentation and/or other materials provided with the distribution.
 * 3.  Neither the name of Apple Inc. ("Apple") nor the names of
 *     its contributors may be used to endorse or promote products derived
 *     from this software without specific prior written permission.
 *
 * THIS SOFTWARE IS PROVIDED BY APPLE AND ITS CONTRIBUTORS "AS IS" AND ANY
 * EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
 * WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
 * DISCLAIMED. IN NO EVENT SHALL APPLE OR ITS CONTRIBUTORS BE LIABLE FOR ANY
 * DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
 * (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
 * LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND
 * ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF
 * THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

#pragma once

#include <WebCore/FloatPoint.h>
#include <WebCore/FloatQuad.h>
#include <WebCore/FloatRect.h>
#include <optional>

namespace WebCore {

class FloatLine {
public:
    FloatLine() = default;
    FloatLine(FloatPoint start, FloatPoint end)
        : m_start(start)
        , m_end(end)
        , m_length(std::hypot(start.x() - end.x(), start.y() - end.y()))
    {
    }
    
    FloatPoint start() const { return m_start; }
    FloatPoint end() const { return m_end; }
    // Swift imports end() as unsafe (its name reads as an iterator's end); Swift calls endPoint().
    FloatPoint endPoint() const { return m_end; }
    
    float length() const { return m_length; }

    NODELETE WEBCORE_EXPORT const FloatPoint pointAtAbsoluteDistance(float) const;
    NODELETE WEBCORE_EXPORT const FloatPoint pointAtRelativeDistance(float) const;
    NODELETE WEBCORE_EXPORT const FloatLine extendedToBounds(FloatRect) const;
    // FIXME: Remove this alias once Swift can spell a C++ class template specialization.
    using OptionalPoint = std::optional<FloatPoint>;
    NODELETE WEBCORE_EXPORT const OptionalPoint intersectionWith(FloatLine) const;
    
private:
    FloatPoint m_start { 0, 0 };
    FloatPoint m_end { 0, 0 };
    float m_length { 0 };
};

}
