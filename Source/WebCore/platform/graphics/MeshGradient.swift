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

#if ENABLE_WEBCORE_SWIFT

// The safe Span overloads Swift synthesizes for the C++ span parameters call Cxx's Span(_unsafeCxxSpan:), which Xcode
// builds don't find unless this file imports Cxx.
private import Cxx
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(ucrt)
import ucrt
#endif
import WebCore_Private.Core.ColorComponents
import WebCore_Private.Core.ColorInterpolation
import WebCore_Private.Core.ColorInterpolationMethod
import WebCore_Private.Core.ColorSpace
import WebCore_Private.Core.FloatPoint
import WebCore_Private.Core.MeshGradient

// MARK: - Values the patches are made of

// A point, or a color's two sums. A patch's control values and the Bernstein-weighted sum of them are both made of these.
private protocol PatchValue {
    static var zero: Self { get }
    func scaled(by weight: Float) -> Self
    mutating func add(_ other: Self)
}

private struct PatchPoint: PatchValue {
    var x: Float
    var y: Float

    init(x: Float, y: Float) {
        self.x = x
        self.y = y
    }

    init(_ point: WebCore.FloatPoint) {
        x = point.x()
        y = point.y()
    }

    static var zero: PatchPoint { PatchPoint(x: 0, y: 0) }

    func scaled(by weight: Float) -> PatchPoint { PatchPoint(x: x * weight, y: y * weight) }

    mutating func add(_ other: PatchPoint) {
        x = x + other.x
        y = y + other.y
    }
}

private struct PatchColor: PatchValue {
    var weightedValues: SIMD4<Float>
    var weights: SIMD4<Float>

    init(weightedValues: SIMD4<Float>, weights: SIMD4<Float>) {
        self.weightedValues = weightedValues
        self.weights = weights
    }

    init(_ color: WebCore.MeshGradient.WeightedColor) {
        weightedValues = SIMD4<Float>(color.weightedValues)
        weights = SIMD4<Float>(color.weights)
    }

    static var zero: PatchColor { PatchColor(weightedValues: .zero, weights: .zero) }

    func scaled(by weight: Float) -> PatchColor {
        PatchColor(weightedValues: weightedValues * weight, weights: weights * weight)
    }

    mutating func add(_ other: PatchColor) {
        weightedValues = weightedValues + other.weightedValues
        weights = weights + other.weights
    }

    var cxxColor: WebCore.MeshGradient.WeightedColor {
        WebCore.MeshGradient.WeightedColor(weightedValues: weightedValues.cxxComponents, weights: weights.cxxComponents)
    }
}

extension SIMD4<Float> {
    fileprivate init(_ components: WebCore.MeshGradient.Components) {
        self.init(components.components[0], components.components[1], components.components[2], components.components[3])
    }

    fileprivate var cxxComponents: WebCore.MeshGradient.Components {
        var result = WebCore.MeshGradient.Components()
        result[0] = self[0]
        result[1] = self[1]
        result[2] = self[2]
        result[3] = self[3]
        return result
    }
}

// Four values along an edge.
private struct Quad<T> {
    var e0: T
    var e1: T
    var e2: T
    var e3: T

    subscript(_ i: Int) -> T {
        switch i {
        case 0: e0
        case 1: e1
        case 2: e2
        default: e3
        }
    }
}

// MARK: - Bicubic Bézier patches

// The weights of a cubic Bézier curve's four control points. The 3s are the binomial coefficients of (s + t)^3.
private func cubicBernsteinPolynomialsAt(_ t: Float) -> SIMD4<Float> {
    let s = 1 - t
    return SIMD4<Float>(s * s * s, 3 * s * s * t, 3 * s * t * t, t * t * t)
}

// A Coons patch is the tensor-product patch whose interior control points are "implicitly defined by the boundary curves".
// Rows run along u. The top and bottom edges run along u, and the left and right edges run along v.
//
// PDF 1.7 Section 8.7.4.5.8, Type 7 Shadings (Tensor-Product Patch Meshes)
// https://opensource.adobe.com/dc-acrobat-sdk-docs/pdfstandards/PDF32000_2008.pdf
private func coonsPatch<T: PatchValue>(top: Quad<T>, right: Quad<T>, bottom: Quad<T>, left: Quad<T>) -> [T] {
    var patch = [T](repeating: .zero, count: 16)
    for i in 0..<4 {
        patch[i] = top[i]
        patch[4 * i + 3] = right[i]
        patch[12 + i] = bottom[i]
        patch[4 * i] = left[i]
    }

    // The PDF specification gives the interior control values as equations:
    //
    //     p11 = 1/9 × [-4 × p00 + 6 × (p01 + p10) - 2 × (p03 + p30) + 3 × (p31 + p13) - 1 × p33]
    //     p12 = 1/9 × [-4 × p03 + 6 × (p02 + p13) - 2 × (p00 + p33) + 3 × (p32 + p10) - 1 × p30]
    //     p21 = 1/9 × [-4 × p30 + 6 × (p31 + p20) - 2 × (p33 + p00) + 3 × (p01 + p23) - 1 × p03]
    //     p22 = 1/9 × [-4 × p33 + 6 × (p32 + p23) - 2 × (p30 + p03) + 3 × (p02 + p20) - 1 × p00]
    //
    // Each starts with the near corner, the one next to the interior value, and ends with the far corner, the one
    // diagonally opposite it.
    //
    // The constants come from the surface in 8.7.4.5.7, S = S_C + S_D - S_B. S_C interpolates linearly between the top
    // and bottom edges, S_D does the same between the left and right edges, and S_B interpolates bilinearly between the
    // corners.
    //
    // A straight line written as a cubic has its inner control values a third of the way from each end. So at this
    // control value, the three surfaces are:
    //
    //     S_C: (2 × near edge's value in this column + far edge's value in this column) / 3
    //     S_D: (2 × near edge's value in this row + far edge's value in this row) / 3
    //     S_B: (4 × near corner + 2 × each of the two side corners + far corner) / 9
    //
    // Adding S_C and S_D and subtracting S_B gives the constants below, over 9. Here pRC is `patch[4 * R + C]`.
    for row in 1...2 {
        for column in 1...2 {
            let nearRow = row == 1 ? 0 : 3
            let nearColumn = column == 1 ? 0 : 3
            let farRow = 3 - nearRow
            let farColumn = 3 - nearColumn

            var value = T.zero
            value.add(patch[4 * nearRow + nearColumn].scaled(by: -4))
            value.add(patch[4 * nearRow + column].scaled(by: 6))
            value.add(patch[4 * row + nearColumn].scaled(by: 6))
            value.add(patch[4 * nearRow + farColumn].scaled(by: -2))
            value.add(patch[4 * farRow + nearColumn].scaled(by: -2))
            value.add(patch[4 * farRow + column].scaled(by: 3))
            value.add(patch[4 * row + farColumn].scaled(by: 3))
            value.add(patch[4 * farRow + farColumn].scaled(by: -1))
            patch[4 * row + column] = value.scaled(by: Float(1) / 9)
        }
    }
    return patch
}

private func evaluatePosition(_ patch: [PatchPoint], _ base: Int, _ basisU: SIMD4<Float>, _ basisV: SIMD4<Float>) -> PatchPoint {
    var result = PatchPoint.zero
    for row in 0..<4 {
        for column in 0..<4 {
            result.add(patch[base + 4 * row + column].scaled(by: basisV[row] * basisU[column]))
        }
    }
    return result
}

private func evaluateColor(_ patch: Span<WebCore.MeshGradient.WeightedColor>, _ basisU: SIMD4<Float>, _ basisV: SIMD4<Float>) -> PatchColor
{
    var result = PatchColor.zero
    for row in 0..<4 {
        for column in 0..<4 {
            result.add(PatchColor(patch[4 * row + column]).scaled(by: basisV[row] * basisU[column]))
        }
    }
    return result
}

// PCHIP (Piecewise Cubic Hermite Interpolating Polynomial) slopes keep the curve through a sequence of values from
// overshooting them. The slope at `value` is the harmonic mean of the slopes on either side of it, or zero at a peak or
// a trough.
//
// F. N. Fritsch and J. Butland, "A Method for Constructing Local Monotone Piecewise Cubic Interpolants" (1984)
// https://doi.org/10.1137/0905021
private func monotoneSlope(_ previous: Float, _ value: Float, _ next: Float) -> Float {
    let before = value - previous
    let after = next - value
    if before * after <= 0 {
        return 0
    }
    return 2 * before * after / (before + after)
}

// The cubic Bézier curve from `value1` to `value2`. `value0` and `value3` are their neighbors on either side.
// The slope at each end of a cubic Bézier curve is three times the distance to the next control value, so the slopes
// here are divided by 3.
private func monotoneSegment(_ value0: Float, _ value1: Float, _ value2: Float, _ value3: Float) -> (Float, Float, Float, Float) {
    (value1, value1 + monotoneSlope(value0, value1, value2) / 3, value2 - monotoneSlope(value1, value2, value3) / 3, value2)
}

private func monotoneSegment(_ v0: SIMD4<Float>, _ v1: SIMD4<Float>, _ v2: SIMD4<Float>, _ v3: SIMD4<Float>) -> Quad<SIMD4<Float>> {
    var segment = Quad<SIMD4<Float>>(e0: .zero, e1: .zero, e2: .zero, e3: .zero)
    for component in 0..<4 {
        let values = monotoneSegment(v0[component], v1[component], v2[component], v3[component])
        segment.e0[component] = values.0
        segment.e1[component] = values.1
        segment.e2[component] = values.2
        segment.e3[component] = values.3
    }
    return segment
}

private func monotoneSegment(_ c0: PatchColor, _ c1: PatchColor, _ c2: PatchColor, _ c3: PatchColor) -> Quad<PatchColor> {
    let values = monotoneSegment(c0.weightedValues, c1.weightedValues, c2.weightedValues, c3.weightedValues)
    let weights = monotoneSegment(c0.weights, c1.weights, c2.weights, c3.weights)
    return Quad(
        e0: PatchColor(weightedValues: values.e0, weights: weights.e0),
        e1: PatchColor(weightedValues: values.e1, weights: weights.e1),
        e2: PatchColor(weightedValues: values.e2, weights: weights.e2),
        e3: PatchColor(weightedValues: values.e3, weights: weights.e3)
    )
}

// MARK: - Building a patch

// Past the edge of the grid the colors are mirrored, so column -1 is column 1. That makes the slope zero at the edge of
// the mesh.
private func mirrored(_ index: Int, _ count: Int) -> Int {
    let last = count - 1
    if index < 0 {
        return stdMin(-index, last)
    }
    if index > last {
        return stdMax(2 * last - index, 0)
    }
    return index
}

private func gridColor(
    _ colors: Span<WebCore.MeshGradient.WeightedColor>,
    _ row: Int,
    _ column: Int,
    _ rows: Int,
    _ columns: Int
) -> PatchColor {
    PatchColor(colors[mirrored(row, rows) * columns + mirrored(column, columns)])
}

// The control point of the point at (row, column): 0 is its position, then 1 top, 2 right, 3 bottom and 4 left.
private func gridPoint(_ positions: Span<WebCore.FloatPoint>, _ row: Int, _ column: Int, _ columns: Int, _ which: Int) -> PatchPoint {
    PatchPoint(positions[(row * columns + column) * 5 + which])
}

private func makePositionPatch(_ positions: Span<WebCore.FloatPoint>, _ row: Int, _ column: Int, _ columns: Int) -> [PatchPoint] {
    let top = Quad(
        e0: gridPoint(positions, row, column, columns, 0),
        e1: gridPoint(positions, row, column, columns, 2),
        e2: gridPoint(positions, row, column + 1, columns, 4),
        e3: gridPoint(positions, row, column + 1, columns, 0)
    )
    let right = Quad(
        e0: gridPoint(positions, row, column + 1, columns, 0),
        e1: gridPoint(positions, row, column + 1, columns, 3),
        e2: gridPoint(positions, row + 1, column + 1, columns, 1),
        e3: gridPoint(positions, row + 1, column + 1, columns, 0)
    )
    let bottom = Quad(
        e0: gridPoint(positions, row + 1, column, columns, 0),
        e1: gridPoint(positions, row + 1, column, columns, 2),
        e2: gridPoint(positions, row + 1, column + 1, columns, 4),
        e3: gridPoint(positions, row + 1, column + 1, columns, 0)
    )
    let left = Quad(
        e0: gridPoint(positions, row, column, columns, 0),
        e1: gridPoint(positions, row, column, columns, 3),
        e2: gridPoint(positions, row + 1, column, columns, 1),
        e3: gridPoint(positions, row + 1, column, columns, 0)
    )
    return coonsPatch(top: top, right: right, bottom: bottom, left: left)
}

// Each edge is a cubic curve through the colors along its row or column, and the interior is the Coons patch of
// those edges.
private func makeColorPatch(
    _ colors: Span<WebCore.MeshGradient.WeightedColor>,
    _ r: Int,
    _ c: Int,
    _ rows: Int,
    _ columns: Int
) -> [PatchColor] {
    func color(_ row: Int, _ column: Int) -> PatchColor {
        gridColor(colors, row, column, rows, columns)
    }
    return coonsPatch(
        top: monotoneSegment(color(r, c - 1), color(r, c), color(r, c + 1), color(r, c + 2)),
        right: monotoneSegment(color(r - 1, c + 1), color(r, c + 1), color(r + 1, c + 1), color(r + 2, c + 1)),
        bottom: monotoneSegment(color(r + 1, c - 1), color(r + 1, c), color(r + 1, c + 1), color(r + 1, c + 2)),
        left: monotoneSegment(color(r - 1, c), color(r, c), color(r + 1, c), color(r + 2, c))
    )
}

// MARK: - Entries

// The two entries below that take a std::span have each their own safety contract in the doc comment, which the
// `// Safety:` comments at their Span(_unsafeCxxSpan:) and MutableSpan(_unsafeCxxSpan:) calls rely on.

/// Fills one patch of a grid.
///
/// The patch is at (`row`, `column`) of a `rows` by `columns` grid. This fills the control points of its position patch
/// and the control values of its color patch. `positions` has five points for each grid point, in row order: its
/// position, then the control points of its top, right, bottom and left. With no `positions` the position patch is left
/// as it is.
///
/// Safety contract of the four spans. Owner: the C++ caller, whose grid data `positions` and `colors` view and whose
/// patch arrays `positionPatch` and `colorPatch` view. Nothing else reads or writes them: the call is synchronous, makes
/// no call back into C++, and the caller touches none of them until it returns; `positions` and `colors` are only read.
/// No overlap: `positionPatch` and `colorPatch` are arrays of their own, apart from each other and from the two inputs.
/// Valid elements: FloatPoint and WeightedColor hold only floats, with no invalid bit pattern.
///
/// FIXME: Take the spans as Spans when Swift can receive a std::span safely (rdar://186723514).
@_expose(Cxx)
internal func meshFillPatches(
    _ rows: UInt32,
    _ columns: UInt32,
    _ row: UInt32,
    _ column: UInt32,
    _ positions: WebCore.MeshGradient.ConstFloatPointSpan,
    _ colors: WebCore.MeshGradient.ConstWeightedColorSpan,
    _ positionPatch: WebCore.MeshGradient.FloatPointPatchSpan,
    _ colorPatch: WebCore.MeshGradient.WeightedColorPatchSpan
) {
    // Safety: the caller owns `positions` for the call and nothing else writes it meanwhile.
    let inputPositions = unsafe Span<WebCore.FloatPoint>(_unsafeCxxSpan: positions)
    // Safety: the caller owns `colors` for the call and nothing else writes it meanwhile.
    let inputColors = unsafe Span<WebCore.MeshGradient.WeightedColor>(_unsafeCxxSpan: colors)
    // Safety: the caller owns `positionPatch` for the call, nothing else reads or writes it meanwhile, and it does not
    // overlap `colorPatch`.
    var outputPositions = unsafe MutableSpan<WebCore.FloatPoint>(_unsafeCxxSpan: positionPatch)
    // Safety: the caller owns `colorPatch` for the call, nothing else reads or writes it meanwhile, and it does not
    // overlap `positionPatch`.
    var outputColors = unsafe MutableSpan<WebCore.MeshGradient.WeightedColor>(_unsafeCxxSpan: colorPatch)

    if !inputPositions.isEmpty {
        let patch = makePositionPatch(inputPositions, Int(row), Int(column), Int(columns))
        for i in 0..<16 {
            outputPositions[i] = WebCore.FloatPoint(patch[i].x, patch[i].y)
        }
    }

    let patch = makeColorPatch(inputColors, Int(row), Int(column), Int(rows), Int(columns))
    for i in 0..<16 {
        outputColors[i] = patch[i].cxxColor
    }
}

// The two sums of the weighted mean at (u, v), with the terms of the points missing their alpha added in.
private func weightedMean(
    _ patch: Span<WebCore.MeshGradient.WeightedColor>,
    _ missingAlphaPatch: Span<WebCore.MeshGradient.WeightedColor>,
    _ u: Float,
    _ v: Float
) -> PatchColor {
    let basisU = cubicBernsteinPolynomialsAt(u)
    let basisV = cubicBernsteinPolynomialsAt(v)
    var mean = evaluateColor(patch, basisU, basisV)

    // Like interpolateAlphaPremulitplied(), premultiply the points missing their alpha by the interpolated alpha. If
    // every point is missing its alpha, they aren't premultiplied.
    if !missingAlphaPatch.isEmpty {
        let alpha: Float = mean.weights[3] > 0 ? clampedAlpha(mean.weightedValues[3] / mean.weights[3]) : 1
        let missingAlpha = evaluateColor(missingAlphaPatch, basisU, basisV)
        mean.weightedValues = mean.weightedValues + missingAlpha.weightedValues * alpha
        mean.weights = mean.weights + missingAlpha.weights * alpha
    }
    return mean
}

@inline(always)
private func clampedAlpha(_ alpha: Float) -> Float {
    stdClamp(alpha, 0, 1)
}

// The color at (u, v), in the interpolation color space. Components missing from every point that contributes are 0.
private func interpolatedColor(
    _ patch: Span<WebCore.MeshGradient.WeightedColor>,
    _ missingAlphaPatch: Span<WebCore.MeshGradient.WeightedColor>,
    _ u: Float,
    _ v: Float
) -> SIMD4<Float> {
    let mean = weightedMean(patch, missingAlphaPatch, u, v)

    var color = SIMD4<Float>.zero
    var hasComponentWithoutWeight = false
    for component in 0..<4 {
        if mean.weights[component] > 0 {
            color[component] = mean.weightedValues[component] / mean.weights[component]
        } else {
            hasComponentWithoutWeight = true
        }
    }
    if !hasComponentWithoutWeight {
        return color
    }

    // At a point missing a component, the points that have it have no weight. The same goes along an edge between two
    // such points. interpolateColorComponents() takes the other color's value in this case, even at either end. To
    // match it, take the value just inside the patch, toward its center:
    //
    //     A x---------o B      A is missing red. At A, and along A-C if C is missing it too, no point has any
    //       | \       |        weight for red, so it's evaluated a little way toward the center instead.
    //       |  *      |
    //       |         |
    //     C o---------o D
    let nudge: Float = 1.0 / 1024.0
    // Each nudged coordinate is one fused multiply-add.
    let nudged = weightedMean(patch, missingAlphaPatch, u.addingProduct(0.5 - u, nudge), v.addingProduct(0.5 - v, nudge))

    for component in 0..<4 {
        if mean.weights[component] > 0 {
            continue
        }
        color[component] = nudged.weights[component] > 0 ? nudged.weightedValues[component] / nudged.weights[component] : 0
    }
    return color
}

/// The color at (u, v) of a color patch, converted to `colorSpace`, not premultiplied. `missingAlphaPatch` is empty
/// when no point is missing its alpha.
///
/// Safety contract of the two spans. Owner: the C++ caller, whose color control values they view. Nothing else writes
/// them: the call is synchronous, calls no C++ that can reach the spans, and the caller touches neither until it
/// returns; both are
/// only read here. No overlap needed: nothing is written, so the two may view one array. Valid elements: WeightedColor
/// holds only floats, with no invalid bit pattern.
///
/// FIXME: Take the spans as Spans when Swift can receive a std::span safely (rdar://186723514).
@_expose(Cxx)
internal func meshConvertedColor(
    _ patch: WebCore.MeshGradient.ConstWeightedColorSpan,
    _ missingAlphaPatch: WebCore.MeshGradient.ConstWeightedColorSpan,
    _ facts: WebCore.ColorInterpolationFacts,
    _ u: Float,
    _ v: Float,
    _ colorSpace: WebCore.ColorSpaceName
) -> WebCore.MeshGradient.Components {
    // Safety: the caller owns `patch` for the call and nothing else writes it meanwhile.
    let colors = unsafe Span<WebCore.MeshGradient.WeightedColor>(_unsafeCxxSpan: patch)
    // Safety: the caller owns `missingAlphaPatch` for the call and nothing else writes it meanwhile.
    let missingAlphaColors = unsafe Span<WebCore.MeshGradient.WeightedColor>(_unsafeCxxSpan: missingAlphaPatch)

    var components = interpolatedColor(colors, missingAlphaColors, u, v)
    components[3] = clampedAlpha(components[3])

    // Hues were moved by whole turns before interpolating, so normalize them back.
    if facts.hasHue {
        let hue = Int(facts.hueComponentIndex)
        components[hue] = Float(fmod(fmod(Double(components[hue]), 360.0) + 360.0, 360.0))
    }

    return WebCore.normalizeAndConvertInterpolatedComponents(facts.colorSpace, components.cxxComponents, colorSpace)
}

// MARK: - Triangles

// The number of steps along each direction that keeps the triangles within a quarter of a pixel of the surface.
//
// With a step of h, triangles stay within h^2 / 8 * (|Puu| + 2 |Puv| + |Pvv|) of a surface P, using its second
// derivatives. On a bicubic patch, |Puu| and |Pvv| are at most 6 times the largest second difference of the control
// points, and |Puv| is at most 9 times the largest twist. A twist is how far four neighboring control points are from
// being a parallelogram.
//
// D. Filip, R. Magedson and R. Markot, "Surface Algorithms Using Bounds on Derivatives" (1986)
// https://doi.org/10.1016/0167-8396(86)90005-1
private func subdivisions(_ points: [PatchPoint], _ base: Int, _ scale: Float) -> UInt32 {
    let maximumSubdivisions: Float = 256

    func control(_ row: Int, _ column: Int) -> PatchPoint {
        points[base + 4 * row + column]
    }

    // `a - 2 * b + c` is `(a - 2 * b) + c`, and clang fuses the first part.
    func secondDifference(_ a: PatchPoint, _ b: PatchPoint, _ c: PatchPoint) -> Float {
        hypot(a.x.addingProduct(-2, b.x) + c.x, a.y.addingProduct(-2, b.y) + c.y)
    }

    var alongU: Float = 0
    var alongV: Float = 0
    var twist: Float = 0
    for first in 0..<4 {
        for second in 0..<2 {
            alongU = stdMax(alongU, secondDifference(control(first, second), control(first, second + 1), control(first, second + 2)))
            alongV = stdMax(alongV, secondDifference(control(second, first), control(second + 1, first), control(second + 2, first)))
        }
    }
    for row in 0..<3 {
        for column in 0..<3 {
            let a = control(row, column)
            let b = control(row, column + 1)
            let c = control(row + 1, column)
            let d = control(row + 1, column + 1)
            twist = stdMax(twist, hypot(d.x - c.x - b.x + a.x, d.y - c.y - b.y + a.y))
        }
    }

    // `alongU + 3 * twist` is fused by clang too.
    let count = (3 * scale * (alongU.addingProduct(3, twist) + alongV)).squareRoot()

    // A position that isn't finite can't be drawn, so there is nothing to subdivide.
    if !count.isFinite {
        return 1
    }

    return UInt32(stdClamp(count.rounded(.up), 1, maximumSubdivisions))
}

extension WebCore.MeshGradient {
    /// The triangles that approximate the gradient's surface, in drawing order, with positions scaled by `scale`.
    @cxx
    @implementation
    public func triangles(_ scale: Swift.Float) -> WebCore.MeshGradient.Triangles {
        let patchRows = Int(rows()) - 1
        let patchColumns = Int(columns()) - 1
        let patchCount = patchRows * patchColumns

        var points: [PatchPoint] = []
        points.reserveCapacity(patchCount * 16)
        for patchIndex in 0..<patchCount {
            let patch = positionPatchControlPoints(UInt32(patchIndex))
            for i in 0..<16 {
                points.append(PatchPoint(patch[i]))
            }
        }

        // Two neighboring patches have to split the edge they share at the same points. Otherwise, each side approximates a
        // curved edge with a different polyline, and the background shows between them. The patches in a row share edges
        // that run along v, and the patches in a column share edges that run along u.
        var subdivisionsAlongV = [UInt32](repeating: 1, count: patchRows)
        var subdivisionsAlongU = [UInt32](repeating: 1, count: patchColumns)
        for row in 0..<patchRows {
            for column in 0..<patchColumns {
                let count = subdivisions(points, (row * patchColumns + column) * 16, scale)
                subdivisionsAlongV[row] = max(subdivisionsAlongV[row], count)
                subdivisionsAlongU[column] = max(subdivisionsAlongU[column], count)
            }
        }

        var cellCount = 0
        for row in 0..<patchRows {
            for column in 0..<patchColumns {
                cellCount += Int(subdivisionsAlongU[column]) * Int(subdivisionsAlongV[row])
            }
        }

        var triangles = WebCore.MeshGradient.Triangles()
        triangles.reserveCapacity(2 * cellCount)

        for row in 0..<patchRows {
            for column in 0..<patchColumns {
                let patchIndex = row * patchColumns + column

                // Evaluate the patch on an evenly spaced grid of (u, v), then split each grid cell into two triangles.
                let columnsInGrid = Int(subdivisionsAlongU[column])
                let rowsInGrid = Int(subdivisionsAlongV[row])

                var basesU: [SIMD4<Float>] = []
                basesU.reserveCapacity(columnsInGrid + 1)
                for i in 0...columnsInGrid {
                    basesU.append(cubicBernsteinPolynomialsAt(Float(i) / Float(columnsInGrid)))
                }

                var grid: [WebCore.MeshGradient.Vertex] = []
                grid.reserveCapacity((rowsInGrid + 1) * (columnsInGrid + 1))
                for j in 0...rowsInGrid {
                    let v = Float(j) / Float(rowsInGrid)
                    let basisV = cubicBernsteinPolynomialsAt(v)
                    for i in 0...columnsInGrid {
                        let u = Float(i) / Float(columnsInGrid)
                        let position = evaluatePosition(points, patchIndex * 16, basesU[i], basisV)
                        grid.append(
                            WebCore.MeshGradient.Vertex(
                                position: WebCore.FloatPoint(position.x * scale, position.y * scale),
                                u: u,
                                v: v,
                                patchIndex: UInt32(patchIndex)
                            )
                        )
                    }
                }

                func appendTriangle(_ a: WebCore.MeshGradient.Vertex, _ b: WebCore.MeshGradient.Vertex, _ c: WebCore.MeshGradient.Vertex) {
                    if a.position.isFinite() && b.position.isFinite() && c.position.isFinite() {
                        triangles.append(consuming: WebCore.MeshGradient.Triangle(a: a, b: b, c: c))
                    }
                }

                // Each triangle draws over the ones before it, and each patch over the ones before it. So where a patch
                // folds over itself, the point with the largest v shows, and among those, the one with the largest u. This
                // is the rule in 8.7.4.5.7 of the PDF specification, except that there v goes from the bottom of a patch to
                // the top.
                for j in 0..<rowsInGrid {
                    for i in 0..<columnsInGrid {
                        let topLeft = grid[j * (columnsInGrid + 1) + i]
                        let topRight = grid[j * (columnsInGrid + 1) + i + 1]
                        let bottomLeft = grid[(j + 1) * (columnsInGrid + 1) + i]
                        let bottomRight = grid[(j + 1) * (columnsInGrid + 1) + i + 1]
                        appendTriangle(topLeft, topRight, bottomLeft)
                        appendTriangle(topRight, bottomRight, bottomLeft)
                    }
                }
            }
        }

        return triangles
    }
}

#endif // ENABLE_WEBCORE_SWIFT
