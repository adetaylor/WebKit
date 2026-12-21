// swift-format-ignore-file: AllPublicDeclarationsHaveDocumentation
// Copyright (C) 2008 Apple Inc. All rights reserved.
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

internal import WebCore_Private.Core.UnitBezier
internal import wtf.Core.MathExtras

private let bezierEpsilon = 1e-7
private let bisectionEpsilon = 1e-10
private let maxNewtonIterations = 4

extension Double {
    @inline(always)
    func addingProductAsCompiled(_ b: Double, _ c: Double) -> Double {
        #if arch(arm64)
        addingProduct(b, c)
        #else
        self + b * c
        #endif
    }
}

@inline(always)
private func bezierMin(_ a: Double, _ b: Double) -> Double {
    b < a ? b : a
}

@inline(always)
private func bezierMax(_ a: Double, _ b: Double) -> Double {
    a < b ? b : a
}

@inline(always)
private func bezierMidpoint(_ a: Double, _ b: Double) -> Double {
    let lo = Double.leastNormalMagnitude * 2
    let hi = Double.greatestFiniteMagnitude / 2
    if a.magnitude <= hi && b.magnitude <= hi {
        return (a + b) / 2
    }
    if a.magnitude < lo {
        return a + b / 2
    }
    if b.magnitude < lo {
        return a / 2 + b
    }
    return a / 2 + b / 2
}

extension WebCore.UnitBezier {
    @cxx
    @implementation
    public static func makeUnitBezier(_ p1x: Double, _ p1y: Double, _ p2x: Double, _ p2y: Double) -> WebCore.UnitBezier {
        var b = WebCore.UnitBezier()
        // Calculate the polynomial coefficients, implicit first and last control points are (0,0) and (1,1).
        b.cx = 3.0 * p1x
        b.bx = (-b.cx).addingProductAsCompiled(3.0, p2x - p1x)
        b.ax = 1.0 - b.cx - b.bx

        b.cy = 3.0 * p1y
        b.by = (-b.cy).addingProductAsCompiled(3.0, p2y - p1y)
        b.ay = 1.0 - b.cy - b.by

        // End-point gradients are used to calculate timing function results
        // outside the range [0, 1].
        //
        // There are four possibilities for the gradient at each end:
        // (1) the closest control point is not horizontally coincident with regard to
        //     (0, 0) or (1, 1). In this case the line between the end point and
        //     the control point is tangent to the bezier at the end point.
        // (2) the closest control point is coincident with the end point. In
        //     this case the line between the end point and the far control
        //     point is tangent to the bezier at the end point.
        // (3) both internal control points are coincident with an endpoint. There
        //     are two special case that fall into this category:
        //     CubicBezier(0, 0, 0, 0) and CubicBezier(1, 1, 1, 1). Both are
        //     equivalent to linear.
        // (4) the closest control point is horizontally coincident with the end
        //     point, but vertically distinct. In this case the gradient at the
        //     end point is Infinite. However, this causes issues when
        //     interpolating. As a result, we break down to a simple case of
        //     0 gradient under these conditions.
        if p1x > 0 {
            b.startGradient = p1y / p1x
        } else if p1y == 0 && p2x > 0 {
            b.startGradient = p2y / p2x
        } else if p1y == 0 && p2y == 0 {
            b.startGradient = 1
        } else {
            b.startGradient = 0
        }
        if p2x < 1 {
            b.endGradient = (p2y - 1) / (p2x - 1)
        } else if p2y == 1 && p1x < 1 {
            b.endGradient = (p1y - 1) / (p1x - 1)
        } else if p2y == 1 && p1y == 1 {
            b.endGradient = 1
        } else {
            b.endGradient = 0
        }

        let deltaT = 1.0 / Double(Int(CUBIC_BEZIER_SPLINE_SAMPLES) - 1)
        var i = 0
        while i < Int(CUBIC_BEZIER_SPLINE_SAMPLES) {
            b.splineSamples[i] = b.sampleCurveX(Double(i) * deltaT)
            i += 1
        }
        return b
    }

    @cxx
    @implementation
    public mutating func sampleCurveX(_ t: Double) -> Double {
        // `ax t^3 + bx t^2 + cx t' expanded using Horner's rule.
        cx.addingProductAsCompiled(bx.addingProductAsCompiled(ax, t), t) * t
    }

    @cxx
    @implementation
    public mutating func sampleCurveY(_ t: Double) -> Double {
        cy.addingProductAsCompiled(by.addingProductAsCompiled(ay, t), t) * t
    }

    @cxx
    @implementation
    public mutating func sampleCurveDerivativeX(_ t: Double) -> Double {
        cx.addingProductAsCompiled((2.0 * bx).addingProductAsCompiled(3.0 * ax, t), t)
    }

    // Given an x value, find a parametric value it came from.
    @cxx
    @implementation
    public mutating func solveCurveX(_ x: Double, _ epsilon: Double) -> Double {
        solveCurveXBody(x, epsilon)
    }

    @inline(always)
    private mutating func solveCurveXBody(_ x: Double, _ epsilon: Double) -> Double {
        var t0 = 0.0
        var t1 = 0.0
        var t2 = x
        var x2 = 0.0
        var d2 = 0.0

        // Linear interpolation of spline curve for initial guess.
        let deltaT = 1.0 / Double(Int(CUBIC_BEZIER_SPLINE_SAMPLES) - 1)
        var i = 1
        while i < Int(CUBIC_BEZIER_SPLINE_SAMPLES) {
            if x <= splineSamples[i] {
                t1 = deltaT * Double(i)
                t0 = t1 - deltaT
                t2 = t0 + (t1 - t0) * (x - splineSamples[i - 1]) / (splineSamples[i] - splineSamples[i - 1])
                break
            }
            i += 1
        }

        // Perform a few iterations of Newton's method -- normally very fast.
        // See https://en.wikipedia.org/wiki/Newton%27s_method.
        let newtonEpsilon = bezierMin(bezierEpsilon, epsilon)
        var iteration = 0
        while iteration < maxNewtonIterations {
            x2 = sampleCurveX(t2) - x
            if x2.magnitude < newtonEpsilon {
                return t2
            }
            d2 = sampleCurveDerivativeX(t2)
            if d2.magnitude < bezierEpsilon {
                break
            }
            t2 = t2 - x2 / d2
            iteration += 1
        }
        if x2.magnitude < epsilon {
            return t2
        }

        // Fall back to the bisection method for reliability.
        let bisection = bezierMax(bisectionEpsilon, epsilon)
        while t0 < t1 {
            x2 = sampleCurveX(t2)
            if (x2 - x).magnitude < bisection {
                return t2
            }
            if x > x2 {
                t0 = t2
            } else {
                t1 = t2
            }
            t2 = bezierMidpoint(t0, t1)
        }

        // Failure.
        return t2
    }

    @cxx
    @implementation
    public mutating func solve(_ x: Double, _ epsilon: Double) -> Double {
        if x < 0.0 {
            return (0.0).addingProductAsCompiled(startGradient, x)
        }
        if x > 1.0 {
            return (1.0).addingProductAsCompiled(endGradient, x - 1.0)
        }
        let t = solveCurveXBody(x, epsilon)
        return cy.addingProductAsCompiled(by.addingProductAsCompiled(ay, t), t) * t
    }
}
