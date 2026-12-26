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
// THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
// AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
// THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
// BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
// CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
// SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
// INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
// CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
// THE POSSIBILITY OF SUCH DAMAGE.

#if ENABLE_WEBCORE_SWIFT && USE_CG && ASSERT_ENABLED

// The safe Span overloads of the path's and the glyph run's span accessors come from Cxx.
private import Cxx
import CoreGraphics
import CoreText
import Foundation
import Synchronization
import System
import WebCore_Private.Core.AffineTransform
import WebCore_Private.Core.CGRendererSPI
import WebCore_Private.Core.CGRendererSwiftBridge
import WebCore_Private.Core.FloatSegment
import WebCore_Private.Core.GraphicsTypes
import WebCore_Private.Core.Pattern
import WebCore_Private.Core.RenderingMode
import WebCore_Private.Core.ShadowBlurSwiftBridge

// The calls a GraphicsContextCG receives, recorded for replay by the CG renderer's differential harness. Recorded by debug
// builds only, and only when the WEBKIT_CG_CAPTURE environment variable is set (__XPC_WEBKIT_CG_CAPTURE for the GPU
// process). Each process appends its streams to one file in its temporary directory, cgcapture/<pid>.gcop. A call the
// format can't describe ends its stream.
final class GraphicsContextCGCapture {
    private enum Op: UInt16 {
        case streamHeader = 1
        case streamEnd
        case unsupported
        case defineImage
        case stateUpdate
        case save
        case restore
        case beginTransparencyLayer
        case beginTransparencyLayerWithCompositeMode
        case endTransparencyLayer
        case translate
        case scale
        case rotate
        case concatCTM
        case setCTM
        case applyDeviceScaleFactor
        case clip
        case clipOut
        case resetClip
        case clipPath
        case clipOutPath
        case clearRect
        case fillRect
        case fillRectWithColor
        case strokeRect
        case fillRoundedRect
        case fillRectWithRoundedHole
        case fillEllipse
        case strokeEllipse
        case drawRect
        case drawLine
        case fillPath
        case strokePath
        case drawPath
        case strokeArc
        case strokeLine
        case setLineCap
        case setLineJoin
        case setMiterLimit
        case setLineDash
        case drawNativeImage
        case drawLinesForText
        case drawDotsForDocumentMarker
        case drawPattern
        case fillRectWithGradient
        case defineFont
        case drawGlyphs
        case setMaxEDRHeadroom
    }

    // GraphicsContextState::Change, in the order a state update writes the changes.
    private enum Change: UInt32, CaseIterable {
        case fillBrush = 0x1
        case fillRule = 0x2
        case strokeBrush = 0x4
        case strokeThickness = 0x8
        case strokeStyle = 0x10
        case compositeMode = 0x20
        case dropShadow = 0x40
        case style = 0x80
        case alpha = 0x100
        case textDrawingMode = 0x200
        case imageInterpolationQuality = 0x400
        case shouldAntialias = 0x800
        case shouldSmoothFonts = 0x1000
        case shouldSubpixelQuantizeFonts = 0x2000
        case shadowsIgnoreTransforms = 0x4000
    }

    // A font by PostScript name, with what WebCore draws it with.
    private struct FontKey: Hashable {
        var name: Swift.String
        var ctFontSize: UInt32
        var size: UInt32
        var flags: UInt8
    }

    // 2: brushes start with their kind (0 color, 1 gradient, 2 pattern). 3: fonts and glyphs. 4: setMaxEDRHeadroom().
    private static let graphicsContextCGCaptureVersion: UInt32 = 4

    private static let maximumStreamSize = 32 * 1024 * 1024
    private static let maximumFileSize = 512 * 1024 * 1024
    private static let maximumImageSize = 8 * 1024 * 1024

    private static let isEnabled = ProcessInfo.processInfo.environment["WEBKIT_CG_CAPTURE"] != nil
    private static let fileSize = Mutex<Int>(0)

    private var data: [UInt8] = []
    private var recordStart = 0
    private var imageIdentifiers: [UInt64: UInt32] = [:]
    private var fontIdentifiers: [FontKey: UInt32] = [:]
    private var depth = 0
    private var draws = 0
    private var isStopped = false

    private init() {
    }

    static func createIfEnabled(
        _ context: CGContext,
        _ renderingMode: WebCore.RenderingMode,
        _ isLayerContext: Bool
    ) -> GraphicsContextCGCapture? {
        guard isEnabled else {
            return nil
        }
        let type = CGContextGetType(context)
        guard type == kCGContextTypeBitmap || type == kCGContextTypeIOSurface else {
            return nil
        }

        let width: UInt32
        let height: UInt32
        let bitmapInfo: UInt32
        var bitsPerComponent: UInt32 = 8
        let colorSpace: CGColorSpace?
        if type == kCGContextTypeBitmap {
            width = UInt32(truncatingIfNeeded: context.width)
            height = UInt32(truncatingIfNeeded: context.height)
            bitmapInfo = context.bitmapInfo.rawValue
            bitsPerComponent = UInt32(truncatingIfNeeded: context.bitsPerComponent)
            colorSpace = context.colorSpace
        } else {
            let deviceBounds = context.convertToDeviceSpace(context.boundingBoxOfClipPath)
            width = pixelCount(deviceBounds.size.width)
            height = pixelCount(deviceBounds.size.height)
            bitmapInfo = UInt32(truncatingIfNeeded: CGIOSurfaceContextGetBitmapInfo(context))
            if bitmapInfo & CGBitmapInfo.floatComponents.rawValue != 0 {
                bitsPerComponent = 16
            }
            colorSpace = cgRendererIOSurfaceColorSpace(of: context)
        }
        guard width != 0, height != 0, width <= 8192, height <= 8192 else {
            return nil
        }

        let capture = GraphicsContextCGCapture()
        capture.record(.streamHeader) {
            capture.write(graphicsContextCGCaptureVersion)
            capture.write(width)
            capture.write(height)
            capture.write(UInt32(truncatingIfNeeded: type.rawValue))
            capture.write(bitmapInfo)
            capture.write(bitsPerComponent)
            capture.write(renderingMode.rawValue)
            capture.write(isLayerContext)
            capture.write(context.ctm)
            capture.write(CGContextGetBaseCTM(context))
            capture.write(colorSpace)
        }
        return capture
    }

    deinit {
        guard draws != 0 else {
            return
        }
        record(.streamEnd)
        Self.appendToProcessFile(data)
    }

    // MARK: Scope

    // Only the outermost call is recorded; what it does inside is replayed by replaying it. A call enters a scope unless
    // the stream has stopped, and exits it after an enter that returned true. Nothing is recorded once the stream has
    // stopped, or while the context lends its renderer to a Swift receiver (GraphicsContextCG::lendSwiftRenderer()).
    func enterScope() -> Bool {
        guard !isStopped else {
            return false
        }
        depth += 1
        return true
    }

    func exitScope() {
        depth -= 1
    }

    var isOutermost: Bool {
        depth == 1 && !isStopped && !isLent
    }

    var isLent = false

    // MARK: Records

    // A pattern brush's tile image is defined before the update that refers to it.
    func stateUpdate(
        _ changes: UInt32,
        _ state: CGRendererState,
        _ platformColors: [CGRendererPlatformColor],
        _ sources: [CGRendererSource]
    ) {
        guard changes != 0 else {
            return
        }
        for (change, brush) in [(Change.fillBrush, state.fill), (.strokeBrush, state.stroke)] where changes & change.rawValue != 0 {
            if let pattern = pattern(of: brush, sources), let tileImage = CGRendererCopyPatternTileImage(pattern) {
                _ = imageIdentifier(tileImage)
            }
        }
        guard !isStopped else {
            return
        }

        begin(.stateUpdate)
        write(changes)
        for change in Change.allCases where changes & change.rawValue != 0 {
            switch change {
            case .fillBrush, .strokeBrush:
                guard write(change == .fillBrush ? state.fill : state.stroke, platformColors, sources) else {
                    stop("pattern brush")
                    return
                }
            case .fillRule:
                write(state.fillRule)
            case .strokeThickness:
                write(state.strokeThickness)
            case .strokeStyle:
                write(state.strokeStyle)
            case .compositeMode:
                write(state.compositeOperator.rawValue)
                write(state.blendMode.rawValue)
            case .dropShadow:
                write(state.dropShadow != nil)
                if let shadow = state.dropShadow {
                    write(shadow, platformColors)
                }
            case .style:
                write(state.style, platformColors, sources)
            case .alpha:
                write(state.alpha)
            case .textDrawingMode:
                write(state.textDrawingMode)
            case .imageInterpolationQuality:
                write(state.imageInterpolationQuality.rawValue)
            case .shouldAntialias:
                write(state.shouldAntialias)
            case .shouldSmoothFonts:
                write(state.shouldSmoothFonts)
            case .shouldSubpixelQuantizeFonts:
                write(state.shouldSubpixelQuantizeFonts)
            case .shadowsIgnoreTransforms:
                write(state.shadowsIgnoreTransforms)
            }
        }
        end()
    }

    func save(_ purpose: UInt8) {
        record(.save) { write(purpose) }
    }

    func restore(_ purpose: UInt8) {
        record(.restore) { write(purpose) }
    }

    func beginTransparencyLayer(_ opacity: Float) {
        record(.beginTransparencyLayer) { write(opacity) }
    }

    func beginTransparencyLayer(_ compositeOperator: WebCore.CompositeOperator, _ blendMode: WebCore.BlendMode) {
        record(.beginTransparencyLayerWithCompositeMode) {
            write(compositeOperator.rawValue)
            write(blendMode.rawValue)
        }
    }

    func endTransparencyLayer() {
        record(.endTransparencyLayer)
    }

    func translate(_ x: Float, _ y: Float) {
        record(.translate) {
            write(x)
            write(y)
        }
    }

    func scale(_ width: Float, _ height: Float) {
        record(.scale) {
            write(width)
            write(height)
        }
    }

    func rotate(_ angle: Float) {
        record(.rotate) { write(angle) }
    }

    func concatCTM(_ transform: CGAffineTransform) {
        record(.concatCTM) { write(transform) }
    }

    func setCTM(_ transform: CGAffineTransform) {
        record(.setCTM) { write(transform) }
    }

    func applyDeviceScaleFactor(_ factor: Float) {
        record(.applyDeviceScaleFactor) { write(factor) }
    }

    func clip(_ rect: CGRect) {
        record(.clip) { write(rect) }
    }

    func clipOut(_ rect: CGRect) {
        record(.clipOut) { write(rect) }
    }

    func resetClip() {
        record(.resetClip)
    }

    func clipPath(_ path: borrowing CGRendererCapturePath, _ isEvenOdd: Bool) {
        begin(.clipPath)
        write(isEvenOdd)
        write(path)
        end()
    }

    func clipOut(_ path: borrowing CGRendererCapturePath) {
        begin(.clipOutPath)
        write(path)
        end()
    }

    func clearRect(_ rect: CGRect) {
        recordDraw(.clearRect) { write(rect) }
    }

    func fillRect(_ rect: CGRect, _ requiresClipToRect: Bool) {
        recordDraw(.fillRect) {
            write(rect)
            write(requiresClipToRect)
        }
    }

    func fillRect(_ rect: CGRect, color: CGRendererColorData) {
        recordDraw(.fillRectWithColor) {
            write(rect)
            write(color)
        }
    }

    func fillRect(_ rect: CGRect, gradient source: borrowing CGRendererBrushSource, _ requiresClipToRect: Bool) {
        guard let gradient = source.gradient() else {
            return
        }
        let spaceTransform = source.gradientSpaceTransform()
        recordDraw(.fillRectWithGradient) {
            write(rect)
            write(gradient)
            write(spaceTransform)
            write(requiresClipToRect)
        }
    }

    func strokeRect(_ rect: CGRect, _ lineWidth: Float) {
        recordDraw(.strokeRect) {
            write(rect)
            write(lineWidth)
        }
    }

    func fillRoundedRect(_ rect: CGRendererRoundedRect, color: CGRendererColorData) {
        recordDraw(.fillRoundedRect) {
            write(rect)
            write(color)
        }
    }

    func fillRectWithRoundedHole(_ rect: CGRect, _ hole: CGRendererRoundedRect, color: CGRendererColorData) {
        recordDraw(.fillRectWithRoundedHole) {
            write(rect)
            write(hole)
            write(color)
        }
    }

    func fillEllipse(_ rect: CGRect) {
        recordDraw(.fillEllipse) { write(rect) }
    }

    func strokeEllipse(_ rect: CGRect) {
        recordDraw(.strokeEllipse) { write(rect) }
    }

    func drawRect(_ rect: CGRect, _ borderThickness: Float) {
        recordDraw(.drawRect) {
            write(rect)
            write(borderThickness)
        }
    }

    func drawLine(_ x1: Float, _ y1: Float, _ x2: Float, _ y2: Float) {
        recordDraw(.drawLine) {
            write(x1)
            write(y1)
            write(x2)
            write(y2)
        }
    }

    func fillPath(_ path: borrowing CGRendererCapturePath) {
        draws += 1
        begin(.fillPath)
        write(path)
        end()
    }

    func strokePath(_ path: borrowing CGRendererCapturePath) {
        draws += 1
        begin(.strokePath)
        write(path)
        end()
    }

    func drawPath(_ path: borrowing CGRendererCapturePath) {
        draws += 1
        begin(.drawPath)
        write(path)
        end()
    }

    func strokeArc(_ x: Float, _ y: Float, _ radius: Float, _ startAngle: Float, _ endAngle: Float, _ isCounterclockwise: Bool) {
        recordDraw(.strokeArc) {
            write(x)
            write(y)
            write(radius)
            write(startAngle)
            write(endAngle)
            // RotationDirection: 0 counterclockwise, 1 clockwise.
            write(!isCounterclockwise)
        }
    }

    func strokeLine(_ x1: Float, _ y1: Float, _ x2: Float, _ y2: Float) {
        recordDraw(.strokeLine) {
            write(x1)
            write(y1)
            write(x2)
            write(y2)
        }
    }

    func setLineCap(_ cap: UInt8) {
        record(.setLineCap) { write(cap) }
    }

    func setLineJoin(_ join: UInt8) {
        record(.setLineJoin) { write(join) }
    }

    func setMiterLimit(_ limit: Float) {
        record(.setMiterLimit) { write(limit) }
    }

    func setLineDash(_ dashes: [CGFloat], _ dashOffset: Float) {
        record(.setLineDash) {
            write(dashOffset)
            write(UInt32(dashes.count))
            for dash in dashes {
                write(Double(dash))
            }
        }
    }

    func drawNativeImage(_ image: CGImage?, _ destination: CGRect, _ source: CGRect, _ options: CGRendererImageOptions) {
        guard let image else {
            return
        }
        guard let identifier = imageIdentifier(image) else {
            stop("image")
            return
        }
        recordDraw(.drawNativeImage) {
            write(identifier)
            write(destination)
            write(source)
            write(options.compositeOperator.rawValue)
            write(options.blendMode.rawValue)
            write(options.orientation)
            write(options.interpolationQuality.rawValue)
            write(options.headroom)
            write(options.dynamicRangeLimit)
            write(options.drawsHDRContent)
        }
    }

    func drawPattern(
        _ image: CGImage?,
        _ destination: CGRect,
        _ tile: CGRect,
        _ patternTransform: WebCore.AffineTransform,
        _ phaseX: Float,
        _ phaseY: Float,
        _ spacingWidth: Float,
        _ spacingHeight: Float,
        _ compositeOperator: WebCore.CompositeOperator,
        _ blendMode: WebCore.BlendMode,
        _ interpolationQuality: WebCore.InterpolationQuality
    ) {
        guard let image else {
            return
        }
        guard let identifier = imageIdentifier(image) else {
            stop("image")
            return
        }
        recordDraw(.drawPattern) {
            write(identifier)
            write(destination)
            write(tile)
            write(patternTransform)
            write(phaseX)
            write(phaseY)
            write(spacingWidth)
            write(spacingHeight)
            write(compositeOperator.rawValue)
            write(blendMode.rawValue)
            write(interpolationQuality.rawValue)
        }
    }

    func drawLinesForText(
        _ x: Float,
        _ y: Float,
        _ thickness: Float,
        _ segments: Span<WebCore.FloatSegment>,
        _ isPrinting: Bool,
        _ doubleLines: Bool,
        _ strokeStyle: UInt8
    ) {
        draws += 1
        begin(.drawLinesForText)
        write(x)
        write(y)
        write(thickness)
        write(UInt32(segments.count))
        for index in segments.indices {
            write(segments[index].begin)
            write(segments[index].end)
        }
        write(isPrinting)
        write(doubleLines)
        write(strokeStyle)
        end()
    }

    func drawDotsForDocumentMarker(_ rect: CGRect, _ mode: UInt8, color: CGRendererColorData) {
        recordDraw(.drawDotsForDocumentMarker) {
            write(rect)
            write(mode)
            write(color)
        }
    }

    func drawGlyphs(
        _ run: borrowing CGRendererGlyphRun,
        _ facts: CGRendererGlyphFontFacts,
        _ x: Float,
        _ y: Float,
        _ smoothingMode: UInt8
    ) {
        let identifier = fontIdentifier(CGRendererCopyGlyphRunFont(run), facts)
        draws += 1
        begin(.drawGlyphs)
        write(identifier)
        write(x)
        write(y)
        write(smoothingMode)
        let glyphs: Span<CGGlyph> = run.glyphs()
        write(UInt32(glyphs.count))
        for index in glyphs.indices {
            write(glyphs[index])
        }
        let advances: Span<CGSize> = run.advances()
        write(UInt32(advances.count))
        for index in advances.indices {
            write(Double(advances[index].width))
            write(Double(advances[index].height))
        }
        end()
    }

    // A glyph run whose font has no CTFont, which the format can't describe.
    func fontUnavailable() {
        stop("font")
    }

    func setMaxEDRHeadroom(_ headroom: Float?) {
        record(.setMaxEDRHeadroom) {
            write(headroom != nil)
            write(headroom ?? 0)
        }
    }

    func unsupported(_ name: Swift.String) {
        recordStart = data.count
        stop(name)
    }

    // MARK: Stream

    private func record(_ op: Op, _ body: () -> Void = {}) {
        begin(op)
        body()
        end()
    }

    private func recordDraw(_ op: Op, _ body: () -> Void) {
        draws += 1
        record(op, body)
    }

    private func begin(_ op: Op) {
        recordStart = data.count
        write(op.rawValue)
        write(UInt16(0))
        write(UInt32(0))
    }

    private func end() {
        writeLength()
        if data.count > Self.maximumStreamSize {
            stop("stream size")
        }
    }

    private func stop(_ reason: Swift.String) {
        guard !isStopped else {
            return
        }
        data.removeSubrange(recordStart...)
        begin(.unsupported)
        let characters = Array(reason.utf8)
        write(UInt32(characters.count))
        data.append(contentsOf: characters)
        isStopped = true
        writeLength()
    }

    private func writeLength() {
        let length = UInt32(truncatingIfNeeded: data.count - recordStart - 8)
        for index in 0..<4 {
            data[recordStart + 4 + index] = UInt8(truncatingIfNeeded: length >> (8 * index))
        }
    }

    // MARK: Writers

    // In the byte order of the processes that write and read the stream, which is little-endian.
    private func write<T: FixedWidthInteger>(_ value: T) {
        let bits = UInt64(truncatingIfNeeded: value)
        for index in 0..<MemoryLayout<T>.size {
            data.append(UInt8(truncatingIfNeeded: bits >> (8 * index)))
        }
    }

    private func write(_ value: Float) {
        write(value.bitPattern)
    }

    private func write(_ value: Double) {
        write(value.bitPattern)
    }

    private func write(_ value: Bool) {
        write(UInt8(value ? 1 : 0))
    }

    private func write(_ rect: CGRect) {
        write(Float(rect.origin.x))
        write(Float(rect.origin.y))
        write(Float(rect.size.width))
        write(Float(rect.size.height))
    }

    private func write(_ transform: WebCore.AffineTransform) {
        for value in [transform.a(), transform.b(), transform.c(), transform.d(), transform.e(), transform.f()] {
            write(value)
        }
    }

    private func write(_ transform: CGAffineTransform) {
        for value in [transform.a, transform.b, transform.c, transform.d, transform.tx, transform.ty] {
            write(Double(value))
        }
    }

    private func write(_ color: CGRendererColorData) {
        switch color.form {
        case 1:
            write(UInt8(0))
            write(color.packedColor)
        case 2:
            write(UInt8(1))
            write(color.colorSpace)
            // Color::colorSpaceAndResolvedColorComponents(): a missing component is 0.
            for component in [color.c1, color.c2, color.c3, color.alpha] {
                write(component.isNaN ? 0 : component)
            }
        default:
            write(UInt8(2))
        }
    }

    // A brush's or a shadow's color: packed unless it is in the side table, and invalid when neither.
    private func writeColor(
        _ packedColor: UInt32,
        _ platformColorSlot: UInt32,
        isValid: Bool,
        _ platformColors: [CGRendererPlatformColor]
    ) {
        if platformColorSlot != 0 {
            write(platformColors[Int(platformColorSlot) - 1].data)
            return
        }
        guard isValid else {
            write(UInt8(2))
            return
        }
        write(UInt8(0))
        write(packedColor)
    }

    private func write(_ path: borrowing CGRendererCapturePath) {
        let elements: Span<CGRendererPathSegment> = path.elements()
        if elements.count == 1, elements[0].kind == .DataLine {
            let values = elements[0].values
            write(UInt8(1))
            write(values.0)
            write(values.1)
            write(values.2)
            write(values.3)
            return
        }
        write(UInt8(0))
        write(UInt32(elements.count))
        for index in elements.indices {
            let element = elements[index]
            let values = element.values
            switch element.kind {
            case .MoveTo:
                write(UInt8(0))
                write(values.0)
                write(values.1)
            case .LineTo:
                write(UInt8(1))
                write(values.0)
                write(values.1)
            case .QuadCurveTo:
                write(UInt8(2))
                write(values.0)
                write(values.1)
                write(values.2)
                write(values.3)
            case .BezierCurveTo:
                write(UInt8(3))
                write(values.0)
                write(values.1)
                write(values.2)
                write(values.3)
                write(values.4)
                write(values.5)
            default:
                write(UInt8(4))
            }
        }
    }

    private func write(_ rect: CGRendererRoundedRect) {
        write(rect.rect.x)
        write(rect.rect.y)
        write(rect.rect.width)
        write(rect.rect.height)
        for radius in [rect.radii.topLeft, rect.radii.topRight, rect.radii.bottomLeft, rect.radii.bottomRight] {
            write(radius.width)
            write(radius.height)
        }
    }

    private func write(_ shadow: CGRendererShadow, _ platformColors: [CGRendererPlatformColor]) {
        write(shadow.width)
        write(shadow.height)
        write(shadow.radius)
        writeColor(shadow.packedColor, shadow.platformColorSlot, isValid: shadow.isValid, platformColors)
        write(shadow.isLegacyRadius)
        write(shadow.opacity)
    }

    private func write(_ style: CGRendererStyle, _ platformColors: [CGRendererPlatformColor], _ sources: [CGRendererSource]) {
        switch style {
        case .none:
            write(UInt8(0))
        case .dropShadow(let shadow):
            write(UInt8(1))
            write(shadow, platformColors)
        case .gaussianBlur(let width, let height):
            write(UInt8(2))
            write(width)
            write(height)
        case .colorMatrix(let slot):
            write(UInt8(3))
            for value in colorMatrixValues(slot, sources) {
                write(value)
            }
        }
    }

    private func colorMatrixValues(_ slot: UInt32, _ sources: [CGRendererSource]) -> [Float] {
        #if HAVE_CGSTYLE_COLORMATRIX_BLUR
        if case .colorMatrix(let matrix) = sources[Int(slot) - 1] {
            let v = matrix.values
            return [
                v.0, v.1, v.2, v.3, v.4, v.5, v.6, v.7, v.8, v.9, v.10, v.11, v.12, v.13, v.14, v.15, v.16, v.17, v.18, v.19,
            ]
        }
        #endif
        return Array(repeating: 0, count: 20)
    }

    // False for a pattern brush whose tile has no image the stream can define.
    private func write(_ brush: CGRendererBrush, _ platformColors: [CGRendererPlatformColor], _ sources: [CGRendererSource]) -> Bool {
        if let pattern = pattern(of: brush, sources) {
            guard let tileImage = CGRendererCopyPatternTileImage(pattern), let identifier = imageIdentifier(tileImage) else {
                return false
            }
            write(UInt8(2))
            write(identifier)
            write(pattern.repeatX())
            write(pattern.repeatY())
            write(patternSpaceTransformValue(of: pattern))
        } else if let source = source(of: brush, sources), let gradient = source.gradient() {
            write(UInt8(1))
            write(gradient)
            write(source.gradientSpaceTransform())
        } else {
            write(UInt8(0))
        }
        writeColor(brush.packedColor, brush.platformColorSlot, isValid: true, platformColors)
        return true
    }

    private func source(of brush: CGRendererBrush, _ sources: [CGRendererSource]) -> CGRendererBrushSource? {
        guard brush.sourceSlot != 0, case .brush(let source) = sources[Int(brush.sourceSlot) - 1] else {
            return nil
        }
        return source
    }

    private func pattern(of brush: CGRendererBrush, _ sources: [CGRendererSource]) -> WebCore.Pattern? {
        guard let source = source(of: brush, sources) else {
            return nil
        }
        return source.pattern()
    }

    private func write(_ gradient: WebCore.Gradient) {
        if let data = Optional(fromCxx: gradient.linearData()) {
            write(UInt8(0))
            write(data.point0.x())
            write(data.point0.y())
            write(data.point1.x())
            write(data.point1.y())
        } else if let data = Optional(fromCxx: gradient.radialData()) {
            write(UInt8(1))
            write(data.point0.x())
            write(data.point0.y())
            write(data.point1.x())
            write(data.point1.y())
            write(data.startRadius)
            write(data.endRadius)
            write(data.aspectRatio)
        } else if let data = Optional(fromCxx: gradient.conicData()) {
            write(UInt8(2))
            write(data.point0.x())
            write(data.point0.y())
            write(data.angleRadians)
        }
        write(gradient.spreadMethod().rawValue)
        let method = CGRendererGradientInterpolationMethod(gradient)
        for index in 0..<3 {
            write(UInt8(truncatingIfNeeded: method >> (8 * index)))
        }
        let stopCount = gradient.stopCount()
        write(UInt32(stopCount))
        for index in 0..<stopCount {
            write(gradient.stopOffset(index))
            write(WebCore.colorData(gradient.stopColor(index)))
        }
    }

    private func write(_ colorSpace: CGColorSpace?) {
        if let name = colorSpace?.name {
            let utf8 = Array((name as Swift.String).utf8)
            write(UInt8(0))
            write(UInt32(utf8.count))
            data.append(contentsOf: utf8)
            return
        }
        if let icc = colorSpace?.copyICCData() {
            let bytes = [UInt8](icc as Data)
            write(UInt8(1))
            write(UInt32(bytes.count))
            data.append(contentsOf: bytes)
            return
        }
        write(UInt8(2))
    }

    // MARK: Identifiers

    private func imageIdentifier(_ image: CGImage) -> UInt32? {
        guard let imageData = image.dataProvider?.data else {
            return nil
        }
        let bytes = [UInt8](imageData as Data)
        guard bytes.count <= Self.maximumImageSize else {
            return nil
        }
        var hash: UInt64 = 14_695_981_039_346_656_037
        for value in [UInt64(image.width), UInt64(image.height), UInt64(image.bytesPerRow), UInt64(image.bitmapInfo.rawValue)] {
            hash = (hash ^ value) &* 1_099_511_628_211
        }
        for byte in bytes {
            hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211
        }
        if let identifier = imageIdentifiers[hash] {
            return identifier
        }
        let identifier = UInt32(imageIdentifiers.count + 1)
        imageIdentifiers[hash] = identifier

        record(.defineImage) {
            write(identifier)
            write(UInt32(truncatingIfNeeded: image.width))
            write(UInt32(truncatingIfNeeded: image.height))
            write(UInt32(truncatingIfNeeded: image.bitsPerComponent))
            write(UInt32(truncatingIfNeeded: image.bitsPerPixel))
            write(UInt32(truncatingIfNeeded: image.bytesPerRow))
            write(image.bitmapInfo.rawValue)
            write(image.shouldInterpolate)
            write(UInt32(truncatingIfNeeded: image.renderingIntent.rawValue))
            write(image.colorSpace)
            write(UInt32(bytes.count))
            data.append(contentsOf: bytes)
        }
        return identifier
    }

    // A font by PostScript name, which a replay looks up on its own system, with what WebCore draws it with.
    private func fontIdentifier(_ font: CTFont, _ facts: CGRendererGlyphFontFacts) -> UInt32 {
        let name = CTFontCopyPostScriptName(font) as Swift.String
        let ctFontSize = Float(CTFontGetSize(font))
        let key = FontKey(name: name, ctFontSize: ctFontSize.bitPattern, size: facts.platformSize.bitPattern, flags: facts.captureFlags)
        if let identifier = fontIdentifiers[key] {
            return identifier
        }
        let identifier = UInt32(fontIdentifiers.count + 1)
        fontIdentifiers[key] = identifier

        record(.defineFont) {
            write(identifier)
            let utf8 = Array(name.utf8)
            write(UInt32(utf8.count))
            data.append(contentsOf: utf8)
            write(ctFontSize)
            write(facts.platformSize)
            write(facts.captureFlags)
        }
        return identifier
    }

    // MARK: File

    // A write that fails or is interrupted ends the append, and what it wrote before counts toward maximumFileSize.
    private static func appendToProcessFile(_ bytes: [UInt8]) {
        fileSize.withLock { fileSize in
            guard fileSize + bytes.count <= maximumFileSize, let temporaryDirectory = temporaryDirectory() else {
                return
            }
            let directory = temporaryDirectory + "cgcapture"
            makeDirectory(directory)
            let path = FilePath("\(directory)/\(getpid()).gcop")
            guard
                let file = try? FileDescriptor.open(
                    path,
                    .writeOnly,
                    options: [.append, .create],
                    permissions: .ownerReadWrite,
                    retryOnInterrupt: false
                )
            else {
                return
            }
            var written = 0
            while written < bytes.count {
                let result = writeBytes(bytes, from: written, to: file)
                if result <= 0 {
                    break
                }
                written += result
            }
            try? file.close()
            fileSize += written
        }
    }

    // The process's temporary directory, with its trailing slash; empty if not UTF-8, as String::fromUTF8() made it.
    private static func temporaryDirectory() -> Swift.String? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        // Safety: confstr() writes at most buffer.count bytes, its terminating NUL included, into the array it is lent.
        guard unsafe confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count) != 0 else {
            return nil
        }
        return Swift.String(bytes: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, encoding: .utf8) ?? ""
    }

    // Safety: mkdir() reads the path's NUL-terminated UTF-8, which the string lends it for the call.
    private static func makeDirectory(_ path: Swift.String) {
        _ = unsafe mkdir(path, 0o700)
    }

    // One write(2) of the bytes from offset on, not retried when interrupted: its result, -1 for an error.
    // Safety: write(2) reads at most the count of bytes it is given from the array, which is lent to it for the call.
    private static func writeBytes(_ bytes: [UInt8], from offset: Int, to file: FileDescriptor) -> Int {
        let remaining = offset == 0 ? bytes : Array(bytes[offset...])
        return unsafe Darwin.write(file.rawValue, remaining, remaining.count)
    }

    // std::round() of a device size, as a count of pixels: 0 for one no count can hold.
    private static func pixelCount(_ length: CGFloat) -> UInt32 {
        let rounded = length.rounded()
        guard rounded >= 0, rounded <= CGFloat(UInt32.max) else {
            return 0
        }
        return UInt32(rounded)
    }
}

#endif // ENABLE_WEBCORE_SWIFT && USE_CG && ASSERT_ENABLED
