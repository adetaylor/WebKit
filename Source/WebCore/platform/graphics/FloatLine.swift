// swift-format-ignore-file: AllPublicDeclarationsHaveDocumentation
// Copyright (C) 2021 Apple Inc. All rights reserved.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions
// are met:
//
// 1.  Redistributions of source code must retain the above copyright
//     notice, this list of conditions and the following disclaimer.
// 2.  Redistributions in binary form must reproduce the above copyright
//     notice, this list of conditions and the following disclaimer in the
//     documentation and/or other materials provided with the distribution.
// 3.  Neither the name of Apple Inc. ("Apple") nor the names of
//     its contributors may be used to endorse or promote products derived
//     from this software without specific prior written permission.
//
// THIS SOFTWARE IS PROVIDED BY APPLE AND ITS CONTRIBUTORS "AS IS" AND ANY
// EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
// WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
// DISCLAIMED. IN NO EVENT SHALL APPLE OR ITS CONTRIBUTORS BE LIABLE FOR ANY
// DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
// (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
// LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND
// ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF
// THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

internal import WebCore_Private.Core.FloatLine
internal import WebCore_Private.Core.FloatPoint
internal import WebCore_Private.Core.FloatRect

extension Float {
    @inline(always)
    fileprivate func lineAddingProduct(_ a: Float, _ b: Float) -> Float {
        #if arch(arm64)
        addingProduct(a, b)
        #else
        self + a * b
        #endif
    }
}

extension WebCore.FloatLine {
    @cxx
    @implementation
    public func pointAtAbsoluteDistance(_ absoluteDistance: Float) -> WebCore.FloatPoint {
        if length() == 0 {
            return start()
        }
        let relativeDistance = absoluteDistance / length()
        return pointAtRelativeDistance(relativeDistance)
    }

    @cxx
    @implementation
    public func pointAtRelativeDistance(_ relativeDistance: Float) -> WebCore.FloatPoint {
        let s = start()
        let e = endPoint()
        return WebCore.FloatPoint(
            s.x().lineAddingProduct(-relativeDistance, s.x() - e.x()),
            s.y().lineAddingProduct(-relativeDistance, s.y() - e.y())
        )
    }

    @cxx
    @implementation
    public func extendedToBounds(_ bounds: WebCore.FloatRect) -> WebCore.FloatLine {
        let s = start()
        let e = endPoint()
        if (s.x() - e.x()).magnitude <= (s.y() - e.y()).magnitude {
            // The line is roughly vertical, so construct points at the top and bottom of the bounds.
            let top = WebCore.FloatPoint(
                (((bounds.y() - s.y()) * (e.x() - s.x())) / (e.y() - s.y())) + s.x(),
                bounds.y()
            )
            let bottom = WebCore.FloatPoint(
                (((bounds.y() + bounds.height() - s.y()) * (e.x() - s.x())) / (e.y() - s.y())) + s.x(),
                bounds.y() + bounds.height()
            )
            return WebCore.FloatLine(top, bottom)
        }

        // The line is roughly horizontal, so construct points at the left and right of the bounds.
        let left = WebCore.FloatPoint(
            bounds.x(),
            (((bounds.x() - s.x()) * (e.y() - s.y())) / (e.x() - s.x())) + s.y()
        )
        let right = WebCore.FloatPoint(
            bounds.x() + bounds.width(),
            (((bounds.x() + bounds.width() - s.x()) * (e.y() - s.y())) / (e.x() - s.x())) + s.y()
        )
        return WebCore.FloatLine(left, right)
    }

    @cxx
    @implementation
    public func intersectionWith(_ otherLine: WebCore.FloatLine) -> WebCore.FloatLine.OptionalPoint {
        let s = start()
        let e = endPoint()
        let os = otherLine.start()
        let oe = otherLine.endPoint()
        let denominator = (-((s.y() - e.y()) * (os.x() - oe.x())))
            .lineAddingProduct(
                s.x() - e.x(),
                os.y() - oe.y()
            )

        // A denominator of zero indicates the lines are parallel or coincident, which means there is no true intersection.
        if denominator == 0 {
            return WebCore.FloatLine.OptionalPoint()
        }

        let thisLineCommonNumeratorFactor = (-(s.y() * e.x())).lineAddingProduct(s.x(), e.y())
        let otherLineCommonNumeratorFactor = (-(os.y() * oe.x())).lineAddingProduct(os.x(), oe.y())

        let x =
            (-(otherLineCommonNumeratorFactor * (s.x() - e.x())))
            .lineAddingProduct(
                thisLineCommonNumeratorFactor,
                os.x() - oe.x()
            ) / denominator
        let y =
            (-(otherLineCommonNumeratorFactor * (s.y() - e.y())))
            .lineAddingProduct(
                thisLineCommonNumeratorFactor,
                os.y() - oe.y()
            ) / denominator
        return WebCore.FloatLine.OptionalPoint(WebCore.FloatPoint(x, y))
    }
}
