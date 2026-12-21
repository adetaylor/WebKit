// swift-format-ignore-file: AllPublicDeclarationsHaveDocumentation
// Copyright (C) 2005-2025 Apple Inc. All rights reserved.
// Copyright (C) 2016-2020 Google Inc. All rights reserved.
// Copyright (C) 2009 Torch Mobile, Inc.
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

internal import WebCore_Private.Core.CompositeOperation
internal import WebCore_Private.Core.TransformationMatrix
// Operators that WebCore's headers declare use these JavaScriptCore and WTF types. Without their definitions, * and +
// do not typecheck in this file.
#if canImport(JavaScriptCore_Private) // Not a module outside Apple platforms, where the headers are textual.
internal import JavaScriptCore_Private.Cxx.Snippet
internal import JavaScriptCore_Private.Cxx.DOMJITCallDOMGetterSnippet
internal import JavaScriptCore_Private.Cxx.WasmInstanceAnchor
internal import JavaScriptCore_Private.Cxx.WasmCalleeGroup
internal import JavaScriptCore_Private.Cxx.WasmModule
internal import JavaScriptCore_Private.Cxx.WasmModuleDebugInfo
#endif
internal import wtf.Core.Stopwatch
internal import wtf.Core.MathExtras
#if arch(arm64) && canImport(simd)
internal import func simd.fma
#endif

// The C library's math functions (<cmath>).
#if canImport(Darwin)
internal import Darwin
#elseif canImport(ucrt)
internal import ucrt
#elseif canImport(Glibc)
internal import Glibc
#endif

// Adapted from Matrix Inversion by Richard Carling, Graphics Gems <http://tog.acm.org/GraphicsGems/index.html>.

// EULA: The Graphics Gems code is copyright-protected. In other words, you cannot claim the text of the code
// as your own and resell it. Using the code is permitted in any program, product, or library, non-commercial
// or commercial. Giving credit is not required, though is a nice gesture. The code comes as-is, and if there
// are any flaws or problems with any Gems code, nobody involved with Gems - authors, editors, publishers, or
// webmasters - are to be held responsible. Basically, don't be a jerk, and remember that anything free comes
// with no guarantee.

private typealias Matrix4 = WebCore.TransformationMatrix.Matrix4

// sum + a * b, rounded once on ARM64 and twice elsewhere, matching TransformationMatrix.cpp on each CPU.
@inline(always)
private func multiplyAdd(_ sum: SIMD2<Double>, _ a: SIMD2<Double>, _ b: Double) -> SIMD2<Double> {
    #if arch(arm64)
    fusedMultiplyAdd(sum, a, b)
    #else
    sum + a * b
    #endif
}

// The rows of the right-hand matrix of a product, each split into two vectors.
private struct MatrixRows {
    typealias Row = (low: SIMD2<Double>, high: SIMD2<Double>)

    let row1Low: SIMD2<Double>, row1High: SIMD2<Double>, row2Low: SIMD2<Double>, row2High: SIMD2<Double>
    let row3Low: SIMD2<Double>, row3High: SIMD2<Double>, row4Low: SIMD2<Double>, row4High: SIMD2<Double>

    // The row (a, b, c, d) times this matrix.
    @inline(always)
    func product(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Row {
        let low = multiplyAdd(multiplyAdd(multiplyAdd(row1Low * a, row2Low, b), row3Low, c), row4Low, d)
        let high = multiplyAdd(multiplyAdd(multiplyAdd(row1High * a, row2High, b), row3High, c), row4High, d)
        return (low, high)
    }
}

@inline(always)
private func store(
    _ result1: MatrixRows.Row,
    _ result2: MatrixRows.Row,
    _ result3: MatrixRows.Row,
    _ result4: MatrixRows.Row,
    to matrix: inout WebCore.TransformationMatrix
) {
    matrix.setM11(result1.low.x)
    matrix.setM12(result1.low.y)
    matrix.setM13(result1.high.x)
    matrix.setM14(result1.high.y)
    matrix.setM21(result2.low.x)
    matrix.setM22(result2.low.y)
    matrix.setM23(result2.high.x)
    matrix.setM24(result2.high.y)
    matrix.setM31(result3.low.x)
    matrix.setM32(result3.low.y)
    matrix.setM33(result3.high.x)
    matrix.setM34(result3.high.y)
    matrix.setM41(result4.low.x)
    matrix.setM42(result4.low.y)
    matrix.setM43(result4.high.x)
    matrix.setM44(result4.high.y)
}

// matrix = other * matrix. Out of line so that callers pass other by reference: with its elements in registers, the
// compiler merges a caller's sin() and cos() into one sincos call, whose results can differ in the last bit.
@inline(never)
func transformationMatrixMultiply(_ matrix: inout WebCore.TransformationMatrix, _ other: WebCore.TransformationMatrix) {
    multiplyRows(
        SIMD2(other.m11(), other.m12()),
        SIMD2(other.m13(), other.m14()),
        SIMD2(other.m21(), other.m22()),
        SIMD2(other.m23(), other.m24()),
        SIMD2(other.m31(), other.m32()),
        SIMD2(other.m33(), other.m34()),
        SIMD2(other.m41(), other.m42()),
        SIMD2(other.m43(), other.m44()),
        into: &matrix
    )
}

// matrix = other * matrix for the shapes of `other` that TransformationMatrix.cpp builds with constant entries. Where
// multiplyRows() is inlined (not on ARM64, where it stays out of line), the constants fold: the products by 1 dropped
// and each row's product by 0 computed once. The folds are exact, so the results are those of
// transformationMatrixMultiply() either way.
@inline(always)
private func multiply(
    _ matrix: inout WebCore.TransformationMatrix,
    _ o11: Double, _ o12: Double, _ o13: Double, _ o14: Double,
    _ o21: Double, _ o22: Double, _ o23: Double, _ o24: Double,
    _ o31: Double, _ o32: Double, _ o33: Double, _ o34: Double,
    _ o41: Double, _ o42: Double, _ o43: Double, _ o44: Double
) {
    multiplyRows(
        SIMD2(o11, o12), SIMD2(o13, o14), SIMD2(o21, o22), SIMD2(o23, o24),
        SIMD2(o31, o32), SIMD2(o33, o34), SIMD2(o41, o42), SIMD2(o43, o44),
        into: &matrix
    )
}

// The rotation rotate3d() builds about the x axis.
func transformationMatrixRotateX(_ matrix: inout WebCore.TransformationMatrix, _ sinTheta: Double, _ cosTheta: Double) {
    multiply(&matrix, 1, 0, 0, 0, 0, cosTheta, sinTheta, 0, 0, -sinTheta, cosTheta, 0, 0, 0, 0, 1)
}

// About the y axis.
func transformationMatrixRotateY(_ matrix: inout WebCore.TransformationMatrix, _ sinTheta: Double, _ cosTheta: Double) {
    multiply(&matrix, cosTheta, 0, -sinTheta, 0, 0, 1, 0, 0, sinTheta, 0, cosTheta, 0, 0, 0, 0, 1)
}

// About the z axis, as rotateRadians() does too.
func transformationMatrixRotateZ(_ matrix: inout WebCore.TransformationMatrix, _ sinTheta: Double, _ cosTheta: Double) {
    multiply(&matrix, cosTheta, sinTheta, 0, 0, -sinTheta, cosTheta, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1)
}

// A rotation about an arbitrary axis: a 3x3 linear part, with no translation or perspective.
func transformationMatrixMultiplyLinear(
    _ matrix: inout WebCore.TransformationMatrix,
    _ m11: Double, _ m12: Double, _ m13: Double,
    _ m21: Double, _ m22: Double, _ m23: Double,
    _ m31: Double, _ m32: Double, _ m33: Double
) {
    multiply(&matrix, m11, m12, m13, 0, m21, m22, m23, 0, m31, m32, m33, 0, 0, 0, 0, 1)
}

// skew(), with the angles in degrees.
func transformationMatrixSkew(_ matrix: inout WebCore.TransformationMatrix, _ angleX: Double, _ angleY: Double) {
    let tanY = tan(wtf.deg2rad(angleY))
    let tanX = tan(wtf.deg2rad(angleX))
    multiply(&matrix, 1, tanY, 0, 0, tanX, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1)
}

// applyPerspective(). A distance of 0 applies no perspective.
func transformationMatrixApplyPerspective(_ matrix: inout WebCore.TransformationMatrix, _ distance: Double) {
    let m34 = distance != 0 ? -1 / distance : 0.0
    multiply(&matrix, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, m34, 0, 0, 0, 1)
}

// sum + a * b, rounded once on ARM64 and twice elsewhere, like multiplyAdd().
@inline(always)
func contractedMultiplyAdd(_ sum: Double, _ a: Double, _ b: Double) -> Double {
    #if arch(arm64)
    sum.addingProduct(a, b)
    #else
    sum + a * b
    #endif
}

@inline(never)
private func sine(_ angle: Double) -> Double {
    sin(angle)
}

@inline(never)
private func cosine(_ angle: Double) -> Double {
    cos(angle)
}

// Values within DBL_EPSILON of zero become zero, so that rotations by multiples of 90 degrees are exact.
@inline(always)
private func snapped(_ value: Double, _ snap: Bool) -> Double {
    snap && -Double.ulpOfOne < value && value < Double.ulpOfOne ? 0.0 : value
}

@inline(always)
private func stdMaxDouble(_ a: Double, _ b: Double) -> Double {
    a < b ? b : a
}

// std::hypot(x, y, z) as libc++ computes it: the arguments are scaled when their squares could overflow or underflow.
@inline(always)
func transformationMatrixHypot(_ x: Double, _ y: Double, _ z: Double) -> Double {
    let overflowThreshold = 0x1p512
    let overflowScale = 0x1p-532
    let maximum = stdMaxDouble(x.magnitude, stdMaxDouble(y.magnitude, z.magnitude))
    var scale = 1.0
    if maximum > overflowThreshold {
        scale = overflowScale
    } else if maximum < 1 / overflowThreshold {
        scale = 1 / overflowScale
    }
    let scaledX = x * scale
    let scaledY = y * scale
    let scaledZ = z * scale
    let sum = contractedMultiplyAdd(contractedMultiplyAdd(scaledY * scaledY, scaledX, scaledX), scaledZ, scaledZ)
    return sum.squareRoot() / scale
}

// scaleNonUniform().
func transformationMatrixScaleNonUniform(_ matrix: inout WebCore.TransformationMatrix, _ sx: Double, _ sy: Double) {
    matrix.setM11(matrix.m11() * sx)
    matrix.setM12(matrix.m12() * sx)
    matrix.setM13(matrix.m13() * sx)
    matrix.setM14(matrix.m14() * sx)
    matrix.setM21(matrix.m21() * sy)
    matrix.setM22(matrix.m22() * sy)
    matrix.setM23(matrix.m23() * sy)
    matrix.setM24(matrix.m24() * sy)
}

// scale3d().
func transformationMatrixScale3d(_ matrix: inout WebCore.TransformationMatrix, _ sx: Double, _ sy: Double, _ sz: Double) {
    transformationMatrixScaleNonUniform(&matrix, sx, sy)
    matrix.setM31(matrix.m31() * sz)
    matrix.setM32(matrix.m32() * sz)
    matrix.setM33(matrix.m33() * sz)
    matrix.setM34(matrix.m34() * sz)
}

// tx * m1 + ty * m2 + tz * m3, as clang contracts it.
@inline(always)
private func translateOffset(_ tx: Double, _ ty: Double, _ tz: Double, _ m1: Double, _ m2: Double, _ m3: Double) -> Double {
    contractedMultiplyAdd(contractedMultiplyAdd(ty * m2, tx, m1), tz, m3)
}

// translate3d(): each element of the last row gains tx, ty and tz times the elements above it.
func transformationMatrixTranslate3d(_ matrix: inout WebCore.TransformationMatrix, _ tx: Double, _ ty: Double, _ tz: Double) {
    matrix.setM41(matrix.m41() + translateOffset(tx, ty, tz, matrix.m11(), matrix.m21(), matrix.m31()))
    matrix.setM42(matrix.m42() + translateOffset(tx, ty, tz, matrix.m12(), matrix.m22(), matrix.m32()))
    matrix.setM43(matrix.m43() + translateOffset(tx, ty, tz, matrix.m13(), matrix.m23(), matrix.m33()))
    matrix.setM44(matrix.m44() + translateOffset(tx, ty, tz, matrix.m14(), matrix.m24(), matrix.m34()))
}

func transformationMatrixRotateRadians(_ matrix: inout WebCore.TransformationMatrix, _ angle: Double, _ snap: Bool) {
    let sinZ = snapped(sin(angle), snap)
    let cosZ = snapped(cos(angle), snap)
    transformationMatrixRotateZ(&matrix, sinZ, cosZ)
}

// rotate(), with the angle in degrees. A whole number of turns leaves the matrix unchanged.
func transformationMatrixRotate(_ matrix: inout WebCore.TransformationMatrix, _ angle: Double, _ snap: Bool) {
    if fmod(angle, 360) == 0 {
        return
    }
    transformationMatrixRotateRadians(&matrix, wtf.deg2rad(angle), snap)
}

@inline(never)
func transformationMatrixRotateRadiansApart(
    _ matrix: inout WebCore.TransformationMatrix,
    _ angle: Double,
    _ snap: Bool
) {
    let sinZ = snapped(sine(angle), snap)
    let cosZ = snapped(cosine(angle), snap)
    transformationMatrixRotateZ(&matrix, sinZ, cosZ)
}

@inline(never)
func transformationMatrixRotateApart(_ matrix: inout WebCore.TransformationMatrix, _ angle: Double, _ snap: Bool) {
    if fmod(angle, 360) == 0 {
        return
    }
    transformationMatrixRotateRadiansApart(&matrix, wtf.deg2rad(angle), snap)
}

// rotate3d() about the axis (x, y, z), with the angle in degrees. An axis of length 0 leaves the matrix unchanged.
func transformationMatrixRotate3d(
    _ matrix: inout WebCore.TransformationMatrix,
    _ x: Double, _ y: Double, _ z: Double,
    _ angle: Double,
    _ snap: Bool
) {
    var x = x
    var y = y
    var z = z
    let length = transformationMatrixHypot(x, y, z)
    if length == 0 {
        return
    }
    if length != 1 {
        x /= length
        y /= length
        z /= length
    }

    let radians = wtf.deg2rad(angle)
    let sinTheta = snapped(sine(radians), snap)
    let cosTheta = snapped(cosine(radians), snap)

    if x == 1.0 {
        transformationMatrixRotateX(&matrix, sinTheta, cosTheta)
    } else if y == 1.0 {
        transformationMatrixRotateY(&matrix, sinTheta, cosTheta)
    } else if z == 1.0 {
        transformationMatrixRotateZ(&matrix, sinTheta, cosTheta)
    } else {
        let oneMinusCosTheta = 1 - cosTheta
        transformationMatrixMultiplyLinear(
            &matrix,
            contractedMultiplyAdd(cosTheta, x * x, oneMinusCosTheta),
            contractedMultiplyAdd(z * sinTheta, y * x, oneMinusCosTheta),
            contractedMultiplyAdd(-(y * sinTheta), z * x, oneMinusCosTheta),
            contractedMultiplyAdd(-(z * sinTheta), x * y, oneMinusCosTheta),
            contractedMultiplyAdd(cosTheta, y * y, oneMinusCosTheta),
            contractedMultiplyAdd(x * sinTheta, z * y, oneMinusCosTheta),
            contractedMultiplyAdd(y * sinTheta, x * z, oneMinusCosTheta),
            contractedMultiplyAdd(-(x * sinTheta), y * z, oneMinusCosTheta),
            contractedMultiplyAdd(cosTheta, z * z, oneMinusCosTheta)
        )
    }
}

// zoom(): the perspective column divided by the zoom factor and the translation multiplied by it.
func transformationMatrixZoom(_ matrix: inout WebCore.TransformationMatrix, _ zoomFactor: Double) {
    matrix.setM14(matrix.m14() / zoomFactor)
    matrix.setM24(matrix.m24() / zoomFactor)
    matrix.setM34(matrix.m34() / zoomFactor)
    matrix.setM41(matrix.m41() * zoomFactor)
    matrix.setM42(matrix.m42() * zoomFactor)
    matrix.setM43(matrix.m43() * zoomFactor)
}

// matrix = other * matrix, with the rows of `other` passed as values. Out of line on ARM64, where the eight vectors
// arrive in v0-v7. Inlined elsewhere: the Windows x64 convention passes each 16-byte vector by reference, so a call
// costs eight stores to the stack, eight pointers and eight loads per product.
#if arch(arm64)
@inline(never)
#else
@inline(always)
#endif
private func multiplyRows(
    _ other1Low: SIMD2<Double>,
    _ other1High: SIMD2<Double>,
    _ other2Low: SIMD2<Double>,
    _ other2High: SIMD2<Double>,
    _ other3Low: SIMD2<Double>,
    _ other3High: SIMD2<Double>,
    _ other4Low: SIMD2<Double>,
    _ other4High: SIMD2<Double>,
    into matrix: inout WebCore.TransformationMatrix
) {
    let rows = MatrixRows(
        row1Low: SIMD2(matrix.m11(), matrix.m12()),
        row1High: SIMD2(matrix.m13(), matrix.m14()),
        row2Low: SIMD2(matrix.m21(), matrix.m22()),
        row2High: SIMD2(matrix.m23(), matrix.m24()),
        row3Low: SIMD2(matrix.m31(), matrix.m32()),
        row3High: SIMD2(matrix.m33(), matrix.m34()),
        row4Low: SIMD2(matrix.m41(), matrix.m42()),
        row4High: SIMD2(matrix.m43(), matrix.m44())
    )
    store(
        rows.product(other1Low.x, other1Low.y, other1High.x, other1High.y),
        rows.product(other2Low.x, other2Low.y, other2High.x, other2High.y),
        rows.product(other3Low.x, other3Low.y, other3High.x, other3High.y),
        rows.product(other4Low.x, other4Low.y, other4High.x, other4High.y),
        to: &matrix
    )
}

#if arch(arm64)

// sum + a * b and sum - a * b, each a single fused vector operation. Where the simd module does not exist (Linux),
// the standard library's lane-wise fused multiply-add rounds the same way.
@inline(always)
private func fusedMultiplyAdd(_ sum: SIMD2<Double>, _ a: SIMD2<Double>, _ b: Double) -> SIMD2<Double> {
    #if canImport(simd)
    simd.fma(a, SIMD2(repeating: b), sum)
    #else
    sum.addingProduct(a, SIMD2(repeating: b))
    #endif
}

@inline(always)
private func fusedMultiplySubtract(_ sum: SIMD2<Double>, _ a: SIMD2<Double>, _ b: Double) -> SIMD2<Double> {
    #if canImport(simd)
    simd.fma(a, SIMD2(repeating: -b), sum)
    #else
    sum.addingProduct(a, SIMD2(repeating: -b))
    #endif
}

// Two rows of the inverse, from the 2x2 minors of the column pair d and the other column pair l. Each vector holds two
// adjacent elements of a row. Signs are applied with the scale, as the ARM64 assembly in TransformationMatrix.cpp does.
@inline(always)
private func scaledAdjointRows(
    _ d1: SIMD2<Double>,
    _ d2: SIMD2<Double>,
    _ d3: SIMD2<Double>,
    _ d4: SIMD2<Double>,
    _ l1: SIMD2<Double>,
    _ l2: SIMD2<Double>,
    _ l3: SIMD2<Double>,
    _ l4: SIMD2<Double>,
    _ scale: Double
)
    -> (SIMD2<Double>, SIMD2<Double>, SIMD2<Double>, SIMD2<Double>)
{
    let d21x = SIMD2(d2.x, d1.x)
    let d21y = SIMD2(d2.y, d1.y)
    let l21x = SIMD2(l2.x, l1.x)
    let l21y = SIMD2(l2.y, l1.y)
    let l43x = SIMD2(l4.x, l3.x)
    let l43y = SIMD2(l4.y, l3.y)
    let minor12 = (d1.x * d2.y).addingProduct(-d1.y, d2.x)
    let minor34 = (d3.x * d4.y).addingProduct(-d3.y, d4.x)
    let minors24And14 = fusedMultiplySubtract(d21x * d4.y, d21y, d4.x)
    let minors23And13 = fusedMultiplySubtract(d21x * d3.y, d21y, d3.x)
    let minors24And23 = SIMD2(minors24And14.x, minors23And13.x)
    let minors14And13 = SIMD2(minors24And14.y, minors23And13.y)

    let cofactorsY = fusedMultiplyAdd(fusedMultiplySubtract(l21y * minor34, minors24And14, l3.y), minors23And13, l4.y)
    let cofactorsYHigh = fusedMultiplyAdd(fusedMultiplySubtract(minors24And23 * l1.y, minors14And13, l2.y), l43y, minor12)
    let cofactorsX = fusedMultiplyAdd(fusedMultiplySubtract(l21x * minor34, minors24And14, l3.x), minors23And13, l4.x)
    let cofactorsXHigh = fusedMultiplyAdd(fusedMultiplySubtract(minors24And23 * l1.x, minors14And13, l2.x), l43x, minor12)

    let negatedSecond = SIMD2(scale, -scale)
    let negatedFirst = SIMD2(-scale, scale)
    return (
        cofactorsY * negatedSecond, cofactorsYHigh * negatedSecond, cofactorsX * negatedFirst,
        cofactorsXHigh * negatedFirst
    )
}

@_expose(Cxx)
func transformationMatrixScaledAdjoint(
    _ matrix: WebCore.TransformationMatrix.Matrix4,
    _ inverseDeterminant: Double,
    _ result: inout WebCore.TransformationMatrix.Matrix4
) {
    let row1 = matrix[0]
    let row2 = matrix[1]
    let row3 = matrix[2]
    let row4 = matrix[3]
    let low1 = SIMD2(row1[0], row1[1])
    let high1 = SIMD2(row1[2], row1[3])
    let low2 = SIMD2(row2[0], row2[1])
    let high2 = SIMD2(row2[2], row2[3])
    let low3 = SIMD2(row3[0], row3[1])
    let high3 = SIMD2(row3[2], row3[3])
    let low4 = SIMD2(row4[0], row4[1])
    let high4 = SIMD2(row4[2], row4[3])

    let top = scaledAdjointRows(high1, high2, high3, high4, low1, low2, low3, low4, inverseDeterminant)
    let bottom = scaledAdjointRows(low1, low2, low3, low4, high1, high2, high3, high4, inverseDeterminant)
    store(top.0, top.1, to: &result, row: 0)
    store(top.2, top.3, to: &result, row: 1)
    store(bottom.0, bottom.1, to: &result, row: 2)
    store(bottom.2, bottom.3, to: &result, row: 3)
}

#else

// result = adjoint(matrix) * inverseDeterminant. Adapted from Matrix Inversion by Richard Carling, Graphics Gems.
@_expose(Cxx)
func transformationMatrixScaledAdjoint(
    _ matrix: WebCore.TransformationMatrix.Matrix4,
    _ inverseDeterminant: Double,
    _ result: inout WebCore.TransformationMatrix.Matrix4
) {
    scaledAdjoint(matrix, inverseDeterminant, &result)
}

// inverse(original_matrix, inverse_matrix)
//
// calculate the inverse of a 4x4 matrix
//
// -1
// A  = ___1__ adjoint A
//       det A
#if os(Windows)
@_expose(Cxx)
func transformationMatrixInverse(
    _ matrix: WebCore.TransformationMatrix.Matrix4,
    _ result: inout WebCore.TransformationMatrix.Matrix4
) -> Bool {
    let determinant = determinant4x4(matrix)
    guard determinant.isNormal else {
        return false
    }
    scaledAdjoint(matrix, 1 / determinant, &result)
    return true
}
#endif

@inline(always)
private func scaledAdjoint(
    _ matrix: WebCore.TransformationMatrix.Matrix4,
    _ inverseDeterminant: Double,
    _ result: inout WebCore.TransformationMatrix.Matrix4
) {
    let a1 = matrix[0][0]
    let b1 = matrix[0][1]
    let c1 = matrix[0][2]
    let d1 = matrix[0][3]
    let a2 = matrix[1][0]
    let b2 = matrix[1][1]
    let c2 = matrix[1][2]
    let d2 = matrix[1][3]
    let a3 = matrix[2][0]
    let b3 = matrix[2][1]
    let c3 = matrix[2][2]
    let d3 = matrix[2][3]
    let a4 = matrix[3][0]
    let b4 = matrix[3][1]
    let c4 = matrix[3][2]
    let d4 = matrix[3][3]
    let s = inverseDeterminant

    result[0][0] = determinant3x3(b2, b3, b4, c2, c3, c4, d2, d3, d4) * s
    result[1][0] = -determinant3x3(a2, a3, a4, c2, c3, c4, d2, d3, d4) * s
    result[2][0] = determinant3x3(a2, a3, a4, b2, b3, b4, d2, d3, d4) * s
    result[3][0] = -determinant3x3(a2, a3, a4, b2, b3, b4, c2, c3, c4) * s

    result[0][1] = -determinant3x3(b1, b3, b4, c1, c3, c4, d1, d3, d4) * s
    result[1][1] = determinant3x3(a1, a3, a4, c1, c3, c4, d1, d3, d4) * s
    result[2][1] = -determinant3x3(a1, a3, a4, b1, b3, b4, d1, d3, d4) * s
    result[3][1] = determinant3x3(a1, a3, a4, b1, b3, b4, c1, c3, c4) * s

    result[0][2] = determinant3x3(b1, b2, b4, c1, c2, c4, d1, d2, d4) * s
    result[1][2] = -determinant3x3(a1, a2, a4, c1, c2, c4, d1, d2, d4) * s
    result[2][2] = determinant3x3(a1, a2, a4, b1, b2, b4, d1, d2, d4) * s
    result[3][2] = -determinant3x3(a1, a2, a4, b1, b2, b4, c1, c2, c4) * s

    result[0][3] = -determinant3x3(b1, b2, b3, c1, c2, c3, d1, d2, d3) * s
    result[1][3] = determinant3x3(a1, a2, a3, c1, c2, c3, d1, d2, d3) * s
    result[2][3] = -determinant3x3(a1, a2, a3, b1, b2, b3, d1, d2, d3) * s
    result[3][3] = determinant3x3(a1, a2, a3, b1, b2, b3, c1, c2, c3) * s
}

#endif

//  double = determinant2x2(double a, double b, double c, double d)
//
//  calculate the determinant of a 2x2 matrix.
@inline(always)
private func determinant2x2(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double {
    contractedMultiplyAdd(-(b * c), a, d)
}

//  double = determinant3x3(a1, a2, a3, b1, b2, b3, c1, c2, c3)
//
//  Calculate the determinant of a 3x3 matrix
//  in the form
//
//      | a1,  b1,  c1 |
//      | a2,  b2,  c2 |
//      | a3,  b3,  c3 |
@inline(always)
private func determinant3x3(
    _ a1: Double,
    _ a2: Double,
    _ a3: Double,
    _ b1: Double,
    _ b2: Double,
    _ b3: Double,
    _ c1: Double,
    _ c2: Double,
    _ c3: Double
) -> Double {
    contractedMultiplyAdd(
        contractedMultiplyAdd(-(b1 * determinant2x2(a2, a3, c2, c3)), a1, determinant2x2(b2, b3, c2, c3)),
        c1,
        determinant2x2(a2, a3, b2, b3)
    )
}

//  double = determinant4x4(matrix)
//
//  calculate the determinant of a 4x4 matrix.
@inline(always)
private func determinant4x4(_ m: WebCore.TransformationMatrix.Matrix4) -> Double {
    // Assign to individual variable names to aid selecting
    // correct elements
    let a1 = m[0][0]
    let b1 = m[0][1]
    let c1 = m[0][2]
    let d1 = m[0][3]
    let a2 = m[1][0]
    let b2 = m[1][1]
    let c2 = m[1][2]
    let d2 = m[1][3]
    let a3 = m[2][0]
    let b3 = m[2][1]
    let c3 = m[2][2]
    let d3 = m[2][3]
    let a4 = m[3][0]
    let b4 = m[3][1]
    let c4 = m[3][2]
    let d4 = m[3][3]
    let first = contractedMultiplyAdd(
        -(b1 * determinant3x3(a2, a3, a4, c2, c3, c4, d2, d3, d4)),
        a1,
        determinant3x3(b2, b3, b4, c2, c3, c4, d2, d3, d4)
    )
    let second = contractedMultiplyAdd(first, c1, determinant3x3(a2, a3, a4, b2, b3, b4, d2, d3, d4))
    return contractedMultiplyAdd(second, -d1, determinant3x3(a2, a3, a4, b2, b3, b4, c2, c3, c4))
}

@inline(always)
private func store(_ low: SIMD2<Double>, _ high: SIMD2<Double>, to result: inout Matrix4, row: Int) {
    result[row][0] = low.x
    result[row][1] = low.y
    result[row][2] = high.x
    result[row][3] = high.y
}

// The scalar form of the vector multiplyAdd() above.
@inline(always)
private func multiplyAdd(_ sum: Double, _ a: Double, _ b: Double) -> Double {
    #if arch(arm64)
    sum.addingProduct(a, b)
    #else
    sum + a * b
    #endif
}

private struct Vector3 {
    let x: Double, y: Double, z: Double

    var length: Double {
        transformationMatrixHypot(x, y, z)
    }

    // The vector divided by its length, unless that is 0.
    func normalized(length: Double) -> Vector3 {
        guard length != 0 else { return self }
        let scale = 1.0 / length
        return Vector3(x: x * scale, y: y * scale, z: z * scale)
    }

    func dot(_ other: Vector3) -> Double {
        multiplyAdd(multiplyAdd(y * other.y, x, other.x), z, other.z)
    }

    func cross(_ other: Vector3) -> Vector3 {
        Vector3(
            x: multiplyAdd(-(z * other.y), y, other.z),
            y: multiplyAdd(-(x * other.z), z, other.x),
            z: multiplyAdd(-(y * other.x), x, other.y)
        )
    }

    func subtracting(_ other: Vector3, scaledBy scale: Double) -> Vector3 {
        Vector3(x: x - scale * other.x, y: y - scale * other.y, z: z - scale * other.z)
    }

    static prefix func - (vector: Vector3) -> Vector3 {
        Vector3(x: -vector.x, y: -vector.y, z: -vector.z)
    }
}

// Transpose rotation portion of matrix a, return b
// Multiply a homogeneous point by a matrix and return the transformed point
@inline(always)
private func perspectiveProduct(_ inverse: Matrix4, _ row: Int, _ p1: Double, _ p2: Double, _ p3: Double, _ p4: Double) -> Double {
    multiplyAdd(
        multiplyAdd(multiplyAdd(p2 * inverse[row][1], p1, inverse[row][0]), p3, inverse[row][2]),
        p4,
        inverse[row][3]
    )
}

// Perform a decomposition on the passed matrix, return false if unsuccessful
// From Graphics Gems: unmatrix.c
// FIXME: Make this a method of TransformationMatrix that returns an optional Decomposed4Type, not a free function with
// an out parameter.
func transformationMatrixDecompose4(
    _ matrix: WebCore.TransformationMatrix,
    _ result: inout WebCore.TransformationMatrix.Decomposed4Type
) -> Bool {
    if matrix.isIdentity() {
        result.scaleX = 1
        result.scaleY = 1
        result.scaleZ = 1
        result.skewXY = 0
        result.skewXZ = 0
        result.skewYZ = 0
        result.quaternion.x = 0
        result.quaternion.y = 0
        result.quaternion.z = 0
        result.quaternion.w = 1
        result.translateX = 0
        result.translateY = 0
        result.translateZ = 0
        result.perspectiveX = 0
        result.perspectiveY = 0
        result.perspectiveZ = 0
        result.perspectiveW = 1
        return true
    }

    // Normalize the matrix by m44.
    let m44 = matrix.m44()
    if m44 == 0 {
        return false
    }
    let m11 = matrix.m11() / m44
    let m12 = matrix.m12() / m44
    let m13 = matrix.m13() / m44
    let m14 = matrix.m14() / m44
    let m21 = matrix.m21() / m44
    let m22 = matrix.m22() / m44
    let m23 = matrix.m23() / m44
    let m24 = matrix.m24() / m44
    let m31 = matrix.m31() / m44
    let m32 = matrix.m32() / m44
    let m33 = matrix.m33() / m44
    let m34 = matrix.m34() / m44
    let m41 = matrix.m41() / m44
    let m42 = matrix.m42() / m44
    let m43 = matrix.m43() / m44

    // The normalized matrix with its perspective partition cleared. It is used to solve for perspective, and it tests
    // the upper 3x3 for singularity.
    var perspectiveMatrix = Matrix4()
    store(SIMD2(m11, m12), SIMD2(m13, 0), to: &perspectiveMatrix, row: 0)
    store(SIMD2(m21, m22), SIMD2(m23, 0), to: &perspectiveMatrix, row: 1)
    store(SIMD2(m31, m32), SIMD2(m33, 0), to: &perspectiveMatrix, row: 2)
    store(SIMD2(m41, m42), SIMD2(m43, 1), to: &perspectiveMatrix, row: 3)
    let determinant = determinant4x4(perspectiveMatrix)
    if !determinant.isNormal {
        return false
    }

    // Solve for perspective: the inverse of perspectiveMatrix times the perspective partition.
    let perspective: (x: Double, y: Double, z: Double, w: Double)
    if m14 != 0 || m24 != 0 || m34 != 0 {
        let p1 = m14
        let p2 = m24
        let p3 = m34
        // 1, unless m44 is infinite or NaN, as the C++ normalization gives.
        let p4 = m44 / m44
        var inverse = Matrix4()
        transformationMatrixScaledAdjoint(perspectiveMatrix, 1 / determinant, &inverse)
        perspective = (
            perspectiveProduct(inverse, 0, p1, p2, p3, p4),
            perspectiveProduct(inverse, 1, p1, p2, p3, p4),
            perspectiveProduct(inverse, 2, p1, p2, p3, p4),
            perspectiveProduct(inverse, 3, p1, p2, p3, p4)
        )
    } else {
        perspective = (0, 0, 0, 1)
    }

    // Scale and shear, from the columns of the upper 3x3 (the specification's pseudocode calls them rows).
    var column1 = Vector3(x: m11, y: m12, z: m13)
    var column2 = Vector3(x: m21, y: m22, z: m23)
    var column3 = Vector3(x: m31, y: m32, z: m33)

    // X scale, and the first column normalized.
    var scaleX = column1.length
    column1 = column1.normalized(length: scaleX)

    // XY shear, making the second column orthogonal to the first; then Y scale.
    var skewXY = column1.dot(column2)
    column2 = column2.subtracting(column1, scaledBy: skewXY)
    var scaleY = column2.length
    column2 = column2.normalized(length: scaleY)
    skewXY /= scaleY

    // XZ and YZ shears, making the third column orthogonal to the others; then Z scale.
    var skewXZ = column1.dot(column3)
    column3 = column3.subtracting(column1, scaledBy: skewXZ)
    var skewYZ = column2.dot(column3)
    column3 = column3.subtracting(column2, scaledBy: skewYZ)
    var scaleZ = column3.length
    column3 = column3.normalized(length: scaleZ)
    skewXZ /= scaleZ
    skewYZ /= scaleZ

    // The columns are now orthonormal. If their determinant is -1, the coordinate system is flipped: negate them and
    // the scales.
    if column1.dot(column2.cross(column3)) < 0 {
        scaleX = -scaleX
        scaleY = -scaleY
        scaleZ = -scaleZ
        column1 = -column1
        column2 = -column2
        column3 = -column3
    }

    // The rotation as a quaternion: from the trace when 1 + trace is not close to 0, otherwise from the largest diagonal
    // element. See https://en.wikipedia.org/wiki/Rotation_matrix#Quaternion.
    let q11 = column1.x
    let q22 = column2.y
    let q33 = column3.z
    let x: Double
    let y: Double
    let z: Double
    let w: Double
    let trace = q11 + q22 + q33
    if 1 + trace > 0.001 {
        let r = (1.0 + trace).squareRoot()
        let s = 0.5 / r
        w = 0.5 * r
        x = (column2.z - column3.y) * s
        y = (column3.x - column1.z) * s
        z = (column1.y - column2.x) * s
    } else if q11 > q22 && q11 > q33 {
        let r = (1.0 + q11 - q22 - q33).squareRoot()
        let s = 0.5 / r
        x = 0.5 * r
        y = (column2.x + column1.y) * s
        z = (column3.x + column1.z) * s
        w = (column2.z - column3.y) * s
    } else if q22 > q33 {
        let r = (1.0 - q11 + q22 - q33).squareRoot()
        let s = 0.5 / r
        x = (column2.x + column1.y) * s
        y = 0.5 * r
        z = (column3.y + column2.z) * s
        w = (column3.x - column1.z) * s
    } else {
        let r = (1.0 - q11 - q22 + q33).squareRoot()
        let s = 0.5 / r
        x = (column3.x + column1.z) * s
        y = (column3.y + column2.z) * s
        z = 0.5 * r
        w = (column1.y - column2.x) * s
    }

    result.scaleX = scaleX
    result.scaleY = scaleY
    result.scaleZ = scaleZ
    result.skewXY = skewXY
    result.skewXZ = skewXZ
    result.skewYZ = skewYZ
    result.quaternion.x = x
    result.quaternion.y = y
    result.quaternion.z = z
    result.quaternion.w = w
    result.translateX = m41
    result.translateY = m42
    result.translateZ = m43
    result.perspectiveX = perspective.x
    result.perspectiveY = perspective.y
    result.perspectiveZ = perspective.z
    result.perspectiveW = perspective.w
    return true
}

// End of Supporting Math Functions

@inline(always)
private func hasAffineShape(_ m: WebCore.TransformationMatrix) -> Bool {
    m.m13() == 0 && m.m14() == 0 && m.m23() == 0 && m.m24() == 0 && m.m34() == 0 && m.m31() == 0 && m.m32() == 0
        && m.m33() == 1 && m.m44() == 1
}

@inline(always)
private func isIdentityOrTranslationType(_ m: WebCore.TransformationMatrix) -> Bool {
    hasAffineShape(m) && m.m12() == 0 && m.m21() == 0 && m.m11() == 1 && m.m22() == 1
}

@inline(always)
private func isAffineType(_ m: WebCore.TransformationMatrix) -> Bool {
    hasAffineShape(m) && !isIdentityOrTranslationType(m) && m.m43() == 0
}

@inline(always)
private func matrix4(of m: WebCore.TransformationMatrix) -> Matrix4 {
    var result = Matrix4()
    result[0][0] = m.m11()
    result[0][1] = m.m12()
    result[0][2] = m.m13()
    result[0][3] = m.m14()
    result[1][0] = m.m21()
    result[1][1] = m.m22()
    result[1][2] = m.m23()
    result[1][3] = m.m24()
    result[2][0] = m.m31()
    result[2][1] = m.m32()
    result[2][2] = m.m33()
    result[2][3] = m.m34()
    result[3][0] = m.m41()
    result[3][1] = m.m42()
    result[3][2] = m.m43()
    result[3][3] = m.m44()
    return result
}

@inline(always)
private func multipliedPoint(_ m: WebCore.TransformationMatrix, _ x: Double, _ y: Double) -> (x: Double, y: Double) {
    var resultX = contractedMultiplyAdd(contractedMultiplyAdd(m.m41(), x, m.m11()), y, m.m21())
    var resultY = contractedMultiplyAdd(contractedMultiplyAdd(m.m42(), x, m.m12()), y, m.m22())
    let w = contractedMultiplyAdd(contractedMultiplyAdd(m.m44(), x, m.m14()), y, m.m24())
    if w != 1 && w != 0 {
        resultX /= w
        resultY /= w
    }
    return (resultX, resultY)
}

@inline(always)
private func multipliedPoint(
    _ m: WebCore.TransformationMatrix,
    _ x: Double,
    _ y: Double,
    _ z: Double
) -> (x: Double, y: Double, z: Double) {
    var resultX = contractedMultiplyAdd(
        contractedMultiplyAdd(contractedMultiplyAdd(m.m41(), x, m.m11()), y, m.m21()),
        z,
        m.m31()
    )
    var resultY = contractedMultiplyAdd(
        contractedMultiplyAdd(contractedMultiplyAdd(m.m42(), x, m.m12()), y, m.m22()),
        z,
        m.m32()
    )
    var resultZ = contractedMultiplyAdd(
        contractedMultiplyAdd(contractedMultiplyAdd(m.m43(), x, m.m13()), y, m.m23()),
        z,
        m.m33()
    )
    let w = contractedMultiplyAdd(
        contractedMultiplyAdd(contractedMultiplyAdd(m.m44(), x, m.m14()), y, m.m24()),
        z,
        m.m34()
    )
    if w != 1 && w != 0 {
        resultX /= w
        resultY /= w
        resultZ /= w
    }
    return (resultX, resultY, resultZ)
}

@inline(always)
private func mapPointInternal(_ m: WebCore.TransformationMatrix, _ p: WebCore.FloatPoint) -> WebCore.FloatPoint {
    let result = multipliedPoint(m, Double(p.x()), Double(p.y()))
    return WebCore.FloatPoint(Float(result.x), Float(result.y))
}

@inline(always)
private func mapPointInternal(_ m: WebCore.TransformationMatrix, _ p: WebCore.FloatPoint3D) -> WebCore.FloatPoint3D {
    let result = multipliedPoint(m, Double(p.x()), Double(p.y()), Double(p.z()))
    return WebCore.FloatPoint3D(Float(result.x), Float(result.y), Float(result.z))
}

@inline(always)
private func floatRect(_ r: WebCore.LayoutRect) -> WebCore.FloatRect {
    WebCore.FloatRect(r.x().toFloat(), r.y().toFloat(), r.width().toFloat(), r.height().toFloat())
}

private typealias HomogeneousPoint = (x: Double, y: Double, w: Double)

private typealias ProjectedBounds = (minX: Double, minY: Double, maxX: Double, maxY: Double)

@inline(always)
private func projectionDepth(_ m: WebCore.TransformationMatrix, _ x: Double, _ y: Double) -> Double {
    -(contractedMultiplyAdd(m.m23() * y, m.m13(), x) + m.m43()) / m.m33()
}

@inline(always)
private func homogeneousProjection(_ m: WebCore.TransformationMatrix, _ p: WebCore.FloatPoint) -> HomogeneousPoint {
    let x = Double(p.x())
    let y = Double(p.y())
    let z = projectionDepth(m, x, y)
    return (
        contractedMultiplyAdd(contractedMultiplyAdd(y * m.m21(), x, m.m11()), z, m.m31()) + m.m41(),
        contractedMultiplyAdd(contractedMultiplyAdd(y * m.m22(), x, m.m12()), z, m.m32()) + m.m42(),
        contractedMultiplyAdd(contractedMultiplyAdd(y * m.m24(), x, m.m14()), z, m.m34()) + m.m44()
    )
}

@inline(always)
private func include(_ p: HomogeneousPoint, in bounds: inout ProjectedBounds) {
    let x = p.x / p.w
    let y = p.y / p.w
    bounds.minX = x < bounds.minX ? x : bounds.minX
    bounds.minY = y < bounds.minY ? y : bounds.minY
    bounds.maxX = bounds.maxX < x ? x : bounds.maxX
    bounds.maxY = bounds.maxY < y ? y : bounds.maxY
}

@inline(always)
private func includeEdge(
    _ p: HomogeneousPoint,
    _ next: HomogeneousPoint,
    minW: Double,
    in bounds: inout ProjectedBounds
) {
    let pIsVisible = p.w >= minW
    let nextIsVisible = next.w >= minW
    if pIsVisible {
        include(p, in: &bounds)
    }
    if (pIsVisible && !nextIsVisible) || (!pIsVisible && nextIsVisible) {
        let t = (minW - p.w) / (next.w - p.w)
        include(
            (
                contractedMultiplyAdd(p.x, t, next.x - p.x),
                contractedMultiplyAdd(p.y, t, next.y - p.y),
                minW
            ),
            in: &bounds
        )
    }
}

@inline(always)
private func clampEdgeValue(_ value: Double) -> Float {
    let maxEdgeValue = Double(Int(WebCore.LayoutUnit.max().rawValue() / 2)) / 64.0
    let lowest = -maxEdgeValue
    return Float(value < lowest ? lowest : (maxEdgeValue < value ? maxEdgeValue : value))
}

@inline(always)
private func nonOneBasedOperation(_ compositeOperation: WebCore.CompositeOperation) -> WebCore.CompositeOperation {
    compositeOperation.rawValue == WebCore.CompositeOperation.Accumulate.rawValue ? .Add : compositeOperation
}

@inline(always)
private func blendFloat(
    _ from: inout Double,
    _ to: Double,
    _ progress: Double,
    _ compositeOperation: WebCore.CompositeOperation
) {
    if compositeOperation.rawValue == WebCore.CompositeOperation.Replace.rawValue {
        from = contractedMultiplyAdd(from, to - from, progress)
    } else if compositeOperation.rawValue == WebCore.CompositeOperation.Accumulate.rawValue {
        from += to - 1
    } else if compositeOperation.rawValue == WebCore.CompositeOperation.Add.rawValue {
        from += to
    }
}

extension WebCore.TransformationMatrix.RotationSnapping {
    fileprivate var snaps90degRotations: Bool {
        rawValue == WebCore.TransformationMatrix.RotationSnapping.Snap90degRotations.rawValue
    }
}

extension WebCore.TransformationMatrix {
    @cxx
    @implementation
    public static func fromQuaternion(_ q: WebCore.Quaternion) -> WebCore.TransformationMatrix {
        let xx = q.x * q.x
        let yy = q.y * q.y
        let zz = q.z * q.z
        let xz = q.x * q.z
        let xy = q.x * q.y
        let yz = q.y * q.z
        let xw = q.w * q.x
        let yw = q.w * q.y
        let zw = q.w * q.z

        return WebCore.TransformationMatrix(
            1 - 2 * (yy + zz),
            2 * (xy + zw),
            2 * (xz - yw),
            0,
            2 * (xy - zw),
            1 - 2 * (xx + zz),
            2 * (yz + xw),
            0,
            2 * (xz + yw),
            2 * (yz - xw),
            1 - 2 * (xx + yy),
            0,
            0,
            0,
            0,
            1
        )
    }

    @cxx
    @implementation
    public static func fromProjection(
        _ fovUp: Double,
        _ fovDown: Double,
        _ fovLeft: Double,
        _ fovRight: Double,
        _ depthNear: Double,
        _ depthFar: Double
    ) -> WebCore.TransformationMatrix {
        let upTan = tan(fovUp)
        let downTan = tan(fovDown)
        let leftTan = tan(fovLeft)
        let rightTan = tan(fovRight)
        let xScale = 2.0 / (leftTan + rightTan)
        let yScale = 2.0 / (upTan + downTan)
        let invDepth = 1.0 / (depthNear - depthFar)

        return WebCore.TransformationMatrix(
            xScale,
            0,
            0,
            0,
            0,
            yScale,
            0,
            0,
            (leftTan - rightTan) * xScale * -0.5,
            (upTan - downTan) * yScale * 0.5,
            (depthNear + depthFar) * invDepth,
            -1,
            0,
            0,
            (2.0 * depthFar * depthNear) * invDepth,
            0
        )
    }

    @cxx
    @implementation
    public static func fromProjection(
        _ fovy: Double,
        _ aspect: Double,
        _ depthNear: Double,
        _ depthFar: Double
    ) -> WebCore.TransformationMatrix {
        let f = 1.0 / tan(fovy / 2)
        let invDepth = 1.0 / (depthNear - depthFar)

        return WebCore.TransformationMatrix(
            f / aspect,
            0,
            0,
            0,
            0,
            f,
            0,
            0,
            0,
            0,
            (depthFar + depthNear) * invDepth,
            -1,
            0,
            0,
            (2.0 * depthFar * depthNear) * invDepth,
            0
        )
    }

    @cxx
    @implementation
    public mutating func scaleInPlace(_ s: Double) {
        transformationMatrixScaleNonUniform(&self, s, s)
    }

    @cxx
    @implementation
    public mutating func rotateFromVectorInPlace(_ x: Double, _ y: Double) {
        transformationMatrixRotateRadiansApart(&self, atan2(y, x), true)
    }

    @cxx
    @implementation
    public mutating func flipXInPlace() {
        transformationMatrixScaleNonUniform(&self, -1.0, 1.0)
    }

    @cxx
    @implementation
    public mutating func flipYInPlace() {
        transformationMatrixScaleNonUniform(&self, 1.0, -1.0)
    }

    @cxx
    @implementation
    public func projectedPoint(_ p: WebCore.FloatPoint) -> WebCore.TransformationMatrix.ProjectedPoint {
        // This is basically raytracing. We have a point in the destination
        // plane with z=0, and we cast a ray parallel to the z-axis from that
        // point to find the z-position at which it intersects the z=0 plane
        // with the transform applied. Once we have that point we apply the
        // inverse transform to find the corresponding point in the source
        // space.
        //
        // Given a plane with normal Pn, and a ray starting at point R0 and
        // with direction defined by the vector Rd, we can find the
        // intersection point as a distance d from R0 in units of Rd by:
        //
        // d = -dot (Pn', R0) / dot (Pn', Rd)
        var result = WebCore.TransformationMatrix.ProjectedPoint()
        result.wasClamped = false
        if m33() == 0 {
            // In this case, the projection plane is parallel to the ray we are trying to
            // trace, and there is no well-defined value for the projection.
            return result
        }

        // FIXME: use multVecMatrix()
        let projected = homogeneousProjection(self, p)
        var outX = projected.x
        var outY = projected.y
        if projected.w <= 0 {
            // Using int max causes overflow when other code uses the projected point. To
            // represent infinity yet reduce the risk of overflow, we use a large but
            // not-too-large number here when clamping.
            let largeNumber = 100_000_000.0 / 64.0
            outX = copysign(largeNumber, outX)
            outY = copysign(largeNumber, outY)
            result.wasClamped = true
        } else if projected.w != 1 {
            outX /= projected.w
            outY /= projected.w
        }

        result.point = WebCore.FloatPoint(Float(outX), Float(outY))
        return result
    }

    @cxx
    @implementation
    public func projectedQuad(_ q: WebCore.FloatQuad) -> WebCore.TransformationMatrix.ProjectedQuad {
        var projectedQuad = WebCore.FloatQuad()

        let projected1 = projectedPoint(q.p1())
        let projected2 = projectedPoint(q.p2())
        let projected3 = projectedPoint(q.p3())
        let projected4 = projectedPoint(q.p4())
        projectedQuad.setP1(projected1.point)
        projectedQuad.setP2(projected2.point)
        projectedQuad.setP3(projected3.point)
        projectedQuad.setP4(projected4.point)

        var result = WebCore.TransformationMatrix.ProjectedQuad()
        result.quad = projectedQuad
        result.wasClamped = projected1.wasClamped || projected2.wasClamped || projected3.wasClamped || projected4.wasClamped

        // If all points on the quad had w < 0, then the entire quad would not be visible to the projected surface.
        if projected1.wasClamped && projected2.wasClamped && projected3.wasClamped && projected4.wasClamped {
            result.quad = WebCore.FloatQuad()
        }
        return result
    }

    @cxx
    @implementation
    public func clampedBoundsOfProjectedQuad(_ q: WebCore.FloatQuad) -> WebCore.LayoutRect {
        if m33() == 0 {
            return WebCore.LayoutRect()
        }

        let vertex1 = homogeneousProjection(self, q.p1())
        let vertex2 = homogeneousProjection(self, q.p2())
        let vertex3 = homogeneousProjection(self, q.p3())
        let vertex4 = homogeneousProjection(self, q.p4())
        let minW = Double(Float.ulpOfOne)

        var bounds: ProjectedBounds = (Double.infinity, Double.infinity, -Double.infinity, -Double.infinity)
        includeEdge(vertex1, vertex2, minW: minW, in: &bounds)
        includeEdge(vertex2, vertex3, minW: minW, in: &bounds)
        includeEdge(vertex3, vertex4, minW: minW, in: &bounds)
        includeEdge(vertex4, vertex1, minW: minW, in: &bounds)

        // A quad entirely behind the eye is not visible.
        if bounds.minX > bounds.maxX {
            return WebCore.LayoutRect()
        }

        let left = clampEdgeValue(floor(bounds.minX))
        let top = clampEdgeValue(floor(bounds.minY))
        let right = clampEdgeValue(ceil(bounds.maxX))
        let bottom = clampEdgeValue(ceil(bounds.maxY))
        return WebCore.LayoutRect(
            WebCore.LayoutUnit.clamp(Double(left)),
            WebCore.LayoutUnit.clamp(Double(top)),
            WebCore.LayoutUnit.clamp(Double(right - left)),
            WebCore.LayoutUnit.clamp(Double(bottom - top))
        )
    }

    @cxx
    @implementation
    public func map4ComponentPoint(_ point: WebCore.TransformationMatrix.Vector4D) -> WebCore.TransformationMatrix.Vector4D {
        var result = point
        if isIdentityOrTranslation() {
            result[0] = contractedMultiplyAdd(point[0], point[3], m41())
            result[1] = contractedMultiplyAdd(point[1], point[3], m42())
            result[2] = contractedMultiplyAdd(point[2], point[3], m43())
            return result
        }

        let m = matrix4(of: self)
        result[0] = contractedMultiplyAdd(
            contractedMultiplyAdd(contractedMultiplyAdd(point[1] * m[1][0], point[0], m[0][0]), point[2], m[2][0]),
            point[3],
            m[3][0]
        )
        result[1] = contractedMultiplyAdd(
            contractedMultiplyAdd(contractedMultiplyAdd(point[1] * m[1][1], point[0], m[0][1]), point[2], m[2][1]),
            point[3],
            m[3][1]
        )
        result[2] = contractedMultiplyAdd(
            contractedMultiplyAdd(contractedMultiplyAdd(point[1] * m[1][2], point[0], m[0][2]), point[2], m[2][2]),
            point[3],
            m[3][2]
        )
        result[3] = contractedMultiplyAdd(
            contractedMultiplyAdd(contractedMultiplyAdd(point[1] * m[1][3], point[0], m[0][3]), point[2], m[2][3]),
            point[3],
            m[3][3]
        )
        return result
    }

    @cxx
    @implementation
    public func mapPoint(_ p: WebCore.FloatPoint) -> WebCore.FloatPoint {
        if isIdentityOrTranslation() {
            return WebCore.FloatPoint(p.x() + Float(m41()), p.y() + Float(m42()))
        }

        return mapPointInternal(self, p)
    }

    @cxx
    @implementation
    public func mapPoint(_ p: WebCore.FloatPoint3D) -> WebCore.FloatPoint3D {
        if isIdentityOrTranslation() {
            return WebCore.FloatPoint3D(p.x() + Float(m41()), p.y() + Float(m42()), p.z() + Float(m43()))
        }

        return mapPointInternal(self, p)
    }

    @cxx
    @implementation
    public func mapRect(_ rect: WebCore.IntRect) -> WebCore.IntRect {
        enclosingIntRect(mapRect(WebCore.FloatRect(rect)))
    }

    @cxx
    @implementation
    public func mapRect(_ r: WebCore.LayoutRect) -> WebCore.LayoutRect {
        enclosingLayoutRect(mapRect(floatRect(r)))
    }

    @cxx
    @implementation
    public func mapRect(_ r: WebCore.FloatRect) -> WebCore.FloatRect {
        if isIdentityOrTranslationType(self) {
            var mappedRect = r
            mappedRect.move(Float(m41()), Float(m42()))
            return mappedRect
        }

        let minX = r.x()
        let minY = r.y()
        let maxX = r.maxX()
        let maxY = r.maxY()

        if isAffineType(self) {
            let a = m11()
            let b = m12()
            let c = m21()
            let d = m22()

            var minResultX: Double
            var minResultY: Double
            var maxResultX: Double
            var maxResultY: Double

            if a > 0 {
                maxResultX = a * Double(maxX)
                minResultX = a * Double(minX)
            } else {
                maxResultX = a * Double(minX)
                minResultX = a * Double(maxX)
            }

            if b > 0 {
                maxResultY = b * Double(maxX)
                minResultY = b * Double(minX)
            } else {
                maxResultY = b * Double(minX)
                minResultY = b * Double(maxX)
            }

            if c > 0 {
                maxResultX = contractedMultiplyAdd(maxResultX, c, Double(maxY))
                minResultX = contractedMultiplyAdd(minResultX, c, Double(minY))
            } else {
                maxResultX = contractedMultiplyAdd(maxResultX, c, Double(minY))
                minResultX = contractedMultiplyAdd(minResultX, c, Double(maxY))
            }

            if d > 0 {
                maxResultY = contractedMultiplyAdd(maxResultY, d, Double(maxY))
                minResultY = contractedMultiplyAdd(minResultY, d, Double(minY))
            } else {
                maxResultY = contractedMultiplyAdd(maxResultY, d, Double(minY))
                minResultY = contractedMultiplyAdd(minResultY, d, Double(maxY))
            }

            return WebCore.FloatRect(
                Float(minResultX + m41()),
                Float(minResultY + m42()),
                Float(maxResultX - minResultX),
                Float(maxResultY - minResultY)
            )
        }

        var result = WebCore.FloatQuad()
        result.setP1(mapPointInternal(self, WebCore.FloatPoint(minX, minY)))
        result.setP2(mapPointInternal(self, WebCore.FloatPoint(maxX, minY)))
        result.setP3(mapPointInternal(self, WebCore.FloatPoint(maxX, maxY)))
        result.setP4(mapPointInternal(self, WebCore.FloatPoint(minX, maxY)))
        return result.boundingBox()
    }

    @cxx
    @implementation
    public func mapQuad(_ q: WebCore.FloatQuad) -> WebCore.FloatQuad {
        if isIdentityOrTranslation() {
            var mappedQuad = q
            mappedQuad.move(Float(m41()), Float(m42()))
            return mappedQuad
        }

        var result = WebCore.FloatQuad()
        result.setP1(mapPointInternal(self, q.p1()))
        result.setP2(mapPointInternal(self, q.p2()))
        result.setP3(mapPointInternal(self, q.p3()))
        result.setP4(mapPointInternal(self, q.p4()))
        return result
    }

    @cxx
    @implementation
    public mutating func scaleNonUniformInPlace(_ sx: Double, _ sy: Double) {
        transformationMatrixScaleNonUniform(&self, sx, sy)
    }

    @cxx
    @implementation
    public mutating func scale3dInPlace(_ sx: Double, _ sy: Double, _ sz: Double) {
        transformationMatrixScale3d(&self, sx, sy, sz)
    }

    @cxx
    @implementation
    public mutating func rotate3dInPlace(
        _ x: Double,
        _ y: Double,
        _ z: Double,
        _ angle: Double,
        _ snapping: WebCore.TransformationMatrix.RotationSnapping
    ) {
        let snap = snapping.snaps90degRotations
        transformationMatrixRotate3d(&self, x, y, z, angle, snap)
    }

    @cxx
    @implementation
    public mutating func rotateInPlace(_ angle: Double, _ snapping: WebCore.TransformationMatrix.RotationSnapping) {
        let snap = snapping.snaps90degRotations
        transformationMatrixRotate(&self, angle, snap)
    }

    @cxx
    @implementation
    public mutating func rotateRadiansInPlace(_ angle: Double, _ snapping: WebCore.TransformationMatrix.RotationSnapping) {
        let snap = snapping.snaps90degRotations
        transformationMatrixRotateRadians(&self, angle, snap)
    }

    @cxx
    @implementation
    public mutating func rotate3dInPlace(
        _ rx: Double,
        _ ry: Double,
        _ rz: Double,
        _ snapping: WebCore.TransformationMatrix.RotationSnapping
    ) {
        let snap = snapping.snaps90degRotations

        // Angles are in degrees. Switch to radians.
        let radiansX = wtf.deg2rad(rx)
        let radiansY = wtf.deg2rad(ry)
        let radiansZ = wtf.deg2rad(rz)

        let sinZ = snapped(sine(radiansZ), snap)
        let cosZ = snapped(cosine(radiansZ), snap)
        var rotation = WebCore.TransformationMatrix(
            cosZ,
            sinZ,
            0.0,
            0.0,
            -sinZ,
            cosZ,
            0.0,
            0.0,
            0.0,
            0.0,
            1.0,
            0.0,
            0.0,
            0.0,
            0.0,
            1.0
        )

        let sinY = snapped(sine(radiansY), snap)
        let cosY = snapped(cosine(radiansY), snap)
        transformationMatrixRotateY(&rotation, sinY, cosY)

        let rawSinX = sin(radiansX)
        let rawCosX = cos(radiansX)
        let sinX = snapped(rawSinX, snap)
        let cosX = snapped(rawCosX, snap)
        transformationMatrixRotateX(&rotation, sinX, cosX)

        transformationMatrixMultiply(&self, rotation)
    }

    @cxx
    @implementation
    public mutating func translateInPlace(_ tx: Double, _ ty: Double) {
        setM41(m41() + contractedMultiplyAdd(ty * m21(), tx, m11()))
        setM42(m42() + contractedMultiplyAdd(ty * m22(), tx, m12()))
        setM43(m43() + contractedMultiplyAdd(ty * m23(), tx, m13()))
        setM44(m44() + contractedMultiplyAdd(ty * m24(), tx, m14()))
    }

    @cxx
    @implementation
    public mutating func translate3dInPlace(_ tx: Double, _ ty: Double, _ tz: Double) {
        transformationMatrixTranslate3d(&self, tx, ty, tz)
    }

    @cxx
    @implementation
    public mutating func translateRightInPlace(_ tx: Double, _ ty: Double) {
        if tx != 0 {
            setM11(contractedMultiplyAdd(m11(), m14(), tx))
            setM21(contractedMultiplyAdd(m21(), m24(), tx))
            setM31(contractedMultiplyAdd(m31(), m34(), tx))
            setM41(contractedMultiplyAdd(m41(), m44(), tx))
        }

        if ty != 0 {
            setM12(contractedMultiplyAdd(m12(), m14(), ty))
            setM22(contractedMultiplyAdd(m22(), m24(), ty))
            setM32(contractedMultiplyAdd(m32(), m34(), ty))
            setM42(contractedMultiplyAdd(m42(), m44(), ty))
        }
    }

    @cxx
    @implementation
    public mutating func translateRight3dInPlace(_ tx: Double, _ ty: Double, _ tz: Double) {
        translateRightBy(tx, ty)
        if tz != 0 {
            setM13(contractedMultiplyAdd(m13(), m14(), tz))
            setM23(contractedMultiplyAdd(m23(), m24(), tz))
            setM33(contractedMultiplyAdd(m33(), m34(), tz))
            setM43(contractedMultiplyAdd(m43(), m44(), tz))
        }
    }

    @cxx
    @implementation
    public mutating func skewInPlace(_ sx: Double, _ sy: Double) {
        transformationMatrixSkew(&self, sx, sy)
    }

    @cxx
    @implementation
    public mutating func applyPerspectiveInPlace(_ p: Double) {
        transformationMatrixApplyPerspective(&self, p)
    }

    @cxx
    @implementation
    public static func rectToRect(_ from: WebCore.FloatRect, _ to: WebCore.FloatRect) -> WebCore.TransformationMatrix {
        WebCore.TransformationMatrix(
            Double(to.width() / from.width()),
            0,
            0,
            Double(to.height() / from.height()),
            Double(to.x() - from.x()),
            Double(to.y() - from.y())
        )
    }

    @cxx
    @implementation
    public mutating func zoomInPlace(_ zoomFactor: Double) {
        transformationMatrixZoom(&self, zoomFactor)
    }

    @cxx
    @implementation
    public mutating func unzoomInPlace(_ zoomFactor: Double) {
        setM14(m14() * zoomFactor)
        setM24(m24() * zoomFactor)
        setM34(m34() * zoomFactor)
        setM41(m41() / zoomFactor)
        setM42(m42() / zoomFactor)
        setM43(m43() / zoomFactor)
    }

    // this = mat * this.
    @cxx
    @implementation
    public mutating func multiplyInPlace(_ mat: WebCore.TransformationMatrix) {
        transformationMatrixMultiply(&self, mat)
    }

    @cxx
    @implementation
    public mutating func multiplyAffineTransformInPlace(_ matrix: WebCore.AffineTransform) {
        if matrix.isIdentity() {
            return
        }

        if matrix.isIdentityOrTranslation() {
            translateBy(matrix.e(), matrix.f())
            return
        }

        transformationMatrixMultiply(&self, matrix.toTransformationMatrix())
    }

    @cxx
    @implementation
    public func multVecMatrix(_ x: Double, _ y: Double) -> WebCore.TransformationMatrix.Vector2D {
        let point = multipliedPoint(self, x, y)
        var result = WebCore.TransformationMatrix.Vector2D()
        result[0] = point.x
        result[1] = point.y
        return result
    }

    @cxx
    @implementation
    public func multVecMatrix(_ x: Double, _ y: Double, _ z: Double) -> WebCore.TransformationMatrix.Vector3D {
        let point = multipliedPoint(self, x, y, z)
        var result = WebCore.TransformationMatrix.Vector3D()
        result[0] = point.x
        result[1] = point.y
        result[2] = point.z
        return result
    }

    @cxx
    @implementation
    public mutating func makeAffine() {
        setM13(0)
        setM14(0)

        setM23(0)
        setM24(0)

        setM31(0)
        setM32(0)
        setM33(1)
        setM34(0)

        setM43(0)
        setM44(1)
    }

    @cxx
    @implementation
    public mutating func flatten() {
        setM13(0)

        setM23(0)

        setM31(0)
        setM32(0)
        setM33(1)
        setM34(0)

        setM43(0)
    }

    @cxx
    @implementation
    public func toAffineTransform() -> WebCore.AffineTransform {
        WebCore.AffineTransform(m11(), m12(), m21(), m22(), m41(), m42())
    }

    @cxx
    @implementation
    public mutating func blend2(_ from: WebCore.TransformationMatrix, _ progress: Double, _ compositeOperation: WebCore.CompositeOperation)
    {
        var fromDecomp = from.decomposed2()
        var toDecomp = decomposed2()

        // If x-axis of one is flipped, and y-axis of the other, convert to an unflipped rotation.
        if (fromDecomp.scaleX < 0 && toDecomp.scaleY < 0) || (fromDecomp.scaleY < 0 && toDecomp.scaleX < 0) {
            fromDecomp.scaleX = -fromDecomp.scaleX
            fromDecomp.scaleY = -fromDecomp.scaleY
            fromDecomp.angle += fromDecomp.angle < 0 ? 180 : -180
        }

        // Don't rotate the long way around.
        if fromDecomp.angle == 0 {
            fromDecomp.angle = 360
        }
        if toDecomp.angle == 0 {
            toDecomp.angle = 360
        }

        if (fromDecomp.angle - toDecomp.angle).magnitude > 180 {
            if fromDecomp.angle > toDecomp.angle {
                fromDecomp.angle -= 360
            } else {
                toDecomp.angle -= 360
            }
        }

        // When compositeOperation is accumulate, if the decomposed function is a 1-based value (for affine matrix these properties are
        // m11, m22, scaleX and scaleY), use one based accumulation. Otherwise, use behavior for add.
        let operationForNonOneBasedValues = nonOneBasedOperation(compositeOperation)
        blendFloat(&fromDecomp.m11, toDecomp.m11, progress, compositeOperation)
        blendFloat(&fromDecomp.m12, toDecomp.m12, progress, operationForNonOneBasedValues)
        blendFloat(&fromDecomp.m21, toDecomp.m21, progress, operationForNonOneBasedValues)
        blendFloat(&fromDecomp.m22, toDecomp.m22, progress, compositeOperation)
        blendFloat(&fromDecomp.translateX, toDecomp.translateX, progress, operationForNonOneBasedValues)
        blendFloat(&fromDecomp.translateY, toDecomp.translateY, progress, operationForNonOneBasedValues)
        blendFloat(&fromDecomp.scaleX, toDecomp.scaleX, progress, compositeOperation)
        blendFloat(&fromDecomp.scaleY, toDecomp.scaleY, progress, compositeOperation)
        blendFloat(&fromDecomp.angle, toDecomp.angle, progress, operationForNonOneBasedValues)
        recompose2(fromDecomp)
    }

    @cxx
    @implementation
    public mutating func blend4(_ from: WebCore.TransformationMatrix, _ progress: Double, _ compositeOperation: WebCore.CompositeOperation)
    {
        var fromDecomp = WebCore.TransformationMatrix.Decomposed4Type()
        var toDecomp = WebCore.TransformationMatrix.Decomposed4Type()
        if !transformationMatrixDecompose4(from, &fromDecomp) || !transformationMatrixDecompose4(self, &toDecomp) {
            if progress < 0.5 {
                self = from
            }
            return
        }

        // When compositeOperation is accumulate, if the decomposed function is a 1-based value (for non-affine matrix these properties are
        // scaleX, scaleY, scaleZ, and perspectiveW), use one based accumulation. Otherwise, use behavior for add.
        let operationForNonOneBasedValues = nonOneBasedOperation(compositeOperation)

        blendFloat(&fromDecomp.scaleX, toDecomp.scaleX, progress, compositeOperation)
        blendFloat(&fromDecomp.scaleY, toDecomp.scaleY, progress, compositeOperation)
        blendFloat(&fromDecomp.scaleZ, toDecomp.scaleZ, progress, compositeOperation)
        blendFloat(&fromDecomp.skewXY, toDecomp.skewXY, progress, operationForNonOneBasedValues)
        blendFloat(&fromDecomp.skewXZ, toDecomp.skewXZ, progress, operationForNonOneBasedValues)
        blendFloat(&fromDecomp.skewYZ, toDecomp.skewYZ, progress, operationForNonOneBasedValues)
        blendFloat(&fromDecomp.translateX, toDecomp.translateX, progress, operationForNonOneBasedValues)
        blendFloat(&fromDecomp.translateY, toDecomp.translateY, progress, operationForNonOneBasedValues)
        blendFloat(&fromDecomp.translateZ, toDecomp.translateZ, progress, operationForNonOneBasedValues)
        blendFloat(&fromDecomp.perspectiveX, toDecomp.perspectiveX, progress, operationForNonOneBasedValues)
        blendFloat(&fromDecomp.perspectiveY, toDecomp.perspectiveY, progress, operationForNonOneBasedValues)
        blendFloat(&fromDecomp.perspectiveZ, toDecomp.perspectiveZ, progress, operationForNonOneBasedValues)
        blendFloat(&fromDecomp.perspectiveW, toDecomp.perspectiveW, progress, compositeOperation)
        let interpolated = fromDecomp.quaternion.interpolate(toDecomp.quaternion, progress, compositeOperation)
        fromDecomp.quaternion = interpolated

        recompose4(fromDecomp)
    }

    @cxx
    @implementation
    public mutating func blend(_ from: WebCore.TransformationMatrix, _ progress: Double, _ compositeOperation: WebCore.CompositeOperation) {
        let isReplace = compositeOperation.rawValue == WebCore.CompositeOperation.Replace.rawValue

        if progress == 0 && isReplace {
            self = from
            return
        }

        if progress == 1 && isReplace {
            return
        }

        if from.isIdentity() && isIdentity() {
            return
        }

        if from.isAffine() && isAffine() {
            blend2(from, progress, compositeOperation)
        } else {
            blend4(from, progress, compositeOperation)
        }
    }

    @cxx
    @implementation
    public func decomposed2() -> WebCore.TransformationMatrix.Decomposed2Type {
        var decomp = WebCore.TransformationMatrix.Decomposed2Type()
        if isIdentity() {
            decomp.scaleX = 1
            decomp.scaleY = 1
            decomp.m11 = 1
            decomp.m22 = 1
            return decomp
        }

        var row0x = m11()
        var row0y = m12()
        var row1x = m21()
        var row1y = m22()
        decomp.translateX = m41()
        decomp.translateY = m42()

        // Compute scaling factors.
        decomp.scaleX = hypot(row0x, row0y)
        decomp.scaleY = hypot(row1x, row1y)

        // If determinant is negative, one axis was flipped.
        let determinant = contractedMultiplyAdd(-(row0y * row1x), row0x, row1y)
        if determinant < 0 {
            // Flip axis with minimum unit vector dot product.
            if row0x < row1y {
                decomp.scaleX = -decomp.scaleX
            } else {
                decomp.scaleY = -decomp.scaleY
            }
        }

        // Renormalize matrix to remove scale.
        if decomp.scaleX != 0 {
            row0x *= 1 / decomp.scaleX
            row0y *= 1 / decomp.scaleX
        }
        if decomp.scaleY != 0 {
            row1x *= 1 / decomp.scaleY
            row1y *= 1 / decomp.scaleY
        }

        // Compute rotation and renormalize matrix.
        decomp.angle = atan2(row0y, row0x)

        if decomp.angle != 0 {
            // Rotate(-angle) = [cos(angle), sin(angle), -sin(angle), cos(angle)]
            //                = [row0x, -row0y, row0y, row0x]
            // Thanks to the normalization above.
            let sn = -row0y
            let cs = row0x
            let a11 = row0x
            let a12 = row0y
            let a21 = row1x
            let a22 = row1y

            row0x = contractedMultiplyAdd(sn * a21, cs, a11)
            row0y = contractedMultiplyAdd(sn * a22, cs, a12)
            row1x = contractedMultiplyAdd(cs * a21, -sn, a11)
            row1y = contractedMultiplyAdd(cs * a22, -sn, a12)
        }

        decomp.m11 = row0x
        decomp.m12 = row0y
        decomp.m21 = row1x
        decomp.m22 = row1y

        // Convert into degrees because our rotation functions expect it.
        decomp.angle = wtf.rad2deg(decomp.angle)

        return decomp
    }

    @cxx
    @implementation
    public func decomposed4() -> WebCore.TransformationMatrix.OptionalDecomposed4Type {
        var decomp = WebCore.TransformationMatrix.Decomposed4Type()
        if !transformationMatrixDecompose4(self, &decomp) {
            return .init()
        }
        return .init(decomp)
    }

    @cxx
    @implementation
    public mutating func recompose2(_ decomp: WebCore.TransformationMatrix.Decomposed2Type) {
        self = WebCore.TransformationMatrix()

        setM11(decomp.m11)
        setM12(decomp.m12)
        setM21(decomp.m21)
        setM22(decomp.m22)

        translateRightBy(decomp.translateX, decomp.translateY)
        transformationMatrixRotateApart(&self, decomp.angle, true)
        transformationMatrixScale3d(&self, decomp.scaleX, decomp.scaleY, 1)
    }

    @cxx
    @implementation
    public mutating func recompose4(_ decomp: WebCore.TransformationMatrix.Decomposed4Type) {
        self = WebCore.TransformationMatrix()

        // First apply perspective.
        setM14(decomp.perspectiveX)
        setM24(decomp.perspectiveY)
        setM34(decomp.perspectiveZ)
        setM44(decomp.perspectiveW)

        // Next, translate.
        transformationMatrixTranslate3d(&self, decomp.translateX, decomp.translateY, decomp.translateZ)

        // Apply rotation.
        let rotationMatrix = WebCore.TransformationMatrix.fromQuaternion(decomp.quaternion)
        transformationMatrixMultiply(&self, rotationMatrix)

        // Apply skew.
        if decomp.skewYZ != 0 {
            var tmp = WebCore.TransformationMatrix()
            tmp.setM32(decomp.skewYZ)
            transformationMatrixMultiply(&self, tmp)
        }

        if decomp.skewXZ != 0 {
            var tmp = WebCore.TransformationMatrix()
            tmp.setM31(decomp.skewXZ)
            transformationMatrixMultiply(&self, tmp)
        }

        if decomp.skewXY != 0 {
            var tmp = WebCore.TransformationMatrix()
            tmp.setM21(decomp.skewXY)
            transformationMatrixMultiply(&self, tmp)
        }

        // Finally, apply scale.
        transformationMatrixScale3d(&self, decomp.scaleX, decomp.scaleY, decomp.scaleZ)
    }

    @cxx
    @implementation
    public func isIntegerTranslation() -> Bool {
        if !isIdentityOrTranslation() {
            return false
        }

        // Check for translate Z.
        if m43() != 0 {
            return false
        }

        // Check for non-integer translate X/Y.
        if Double(Int(Int32(arm64Truncating: m41()))) != m41() || Double(Int(Int32(arm64Truncating: m42()))) != m42() {
            return false
        }

        return true
    }

    @cxx
    @implementation
    public func containsOnlyFiniteValues() -> Bool {
        m11().isFinite && m12().isFinite && m13().isFinite && m14().isFinite
            && m21().isFinite && m22().isFinite && m23().isFinite && m24().isFinite
            && m31().isFinite && m32().isFinite && m33().isFinite && m34().isFinite
            && m41().isFinite && m42().isFinite && m43().isFinite && m44().isFinite
    }

    @cxx
    @implementation
    public func to2dTransform() -> WebCore.TransformationMatrix {
        WebCore.TransformationMatrix(
            m11(),
            m12(),
            0,
            m14(),
            m21(),
            m22(),
            0,
            m24(),
            0,
            0,
            1,
            0,
            m41(),
            m42(),
            0,
            m44()
        )
    }

    @cxx
    @implementation
    public func toColumnMajorFloatArray() -> WebCore.TransformationMatrix.FloatMatrix4 {
        var result = WebCore.TransformationMatrix.FloatMatrix4()
        result[0] = Float(m11())
        result[1] = Float(m12())
        result[2] = Float(m13())
        result[3] = Float(m14())
        result[4] = Float(m21())
        result[5] = Float(m22())
        result[6] = Float(m23())
        result[7] = Float(m24())
        result[8] = Float(m31())
        result[9] = Float(m32())
        result[10] = Float(m33())
        result[11] = Float(m34())
        result[12] = Float(m41())
        result[13] = Float(m42())
        result[14] = Float(m43())
        result[15] = Float(m44())
        return result
    }

    @cxx
    @implementation
    public func isBackFaceVisible() -> Bool {
        // Back-face visibility is determined by transforming the normal vector (0, 0, 1) and
        // checking the sign of the resulting z component. However, normals cannot be
        // transformed by the original matrix, they require being transformed by the
        // inverse-transpose.
        //
        // Since we know we will be using (0, 0, 1), and we only care about the z-component of
        // the transformed normal, then we only need the m33() element of the
        // inverse-transpose. Therefore we do not need the transpose.
        //
        // Additionally, if we only need the m33() element, we do not need to compute a full
        // inverse. Instead, knowing the inverse of a matrix is adjoint(matrix) / determinant,
        // we can simply compute the m33() of the adjoint (adjugate) matrix, without computing
        // the full adjoint.
        let determinant = determinant4x4(matrix4(of: self))

        // If the matrix is not invertible, then we assume its backface is not visible.
        if !determinant.isNormal {
            return false
        }

        let cofactor33 = determinant3x3(m11(), m12(), m14(), m21(), m22(), m24(), m41(), m42(), m44())
        let zComponentOfTransformedNormal = cofactor33 / determinant

        return zComponentOfTransformedNormal < 0
    }

    @cxx
    @implementation
    public func transpose() -> WebCore.TransformationMatrix {
        WebCore.TransformationMatrix(
            m11(),
            m21(),
            m31(),
            m41(),
            m12(),
            m22(),
            m32(),
            m42(),
            m13(),
            m23(),
            m33(),
            m43(),
            m14(),
            m24(),
            m34(),
            m44()
        )
    }
}
