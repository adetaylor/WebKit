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
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
// POSSIBILITY OF SUCH DAMAGE.

internal import Synchronization
internal import WebCore_Private.Core.AnalyserNode
internal import WebCore_Private.Core.AudioBus
internal import WebCore_Private.Core.AudioUtilities

#if canImport(JavaScriptCore_Private) // Not a module outside Apple platforms, where the headers are textual.
internal import JavaScriptCore_Private.Cxx.DOMJITCallDOMGetterSnippet
internal import JavaScriptCore_Private.Cxx.Float32Array
// These imports make the operators JavaScriptCore declares visible before WebCore's C++ operators are
// (rdar://192229293).
internal import JavaScriptCore_Private.Cxx.Snippet
internal import JavaScriptCore_Private.Cxx.Uint8Array
internal import JavaScriptCore_Private.Cxx.WasmCalleeGroup
internal import JavaScriptCore_Private.Cxx.WasmInstanceAnchor
internal import JavaScriptCore_Private.Cxx.WasmModule
internal import JavaScriptCore_Private.Cxx.WasmModuleDebugInfo
#endif

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

private let defaultSmoothingTimeConstant = 0.8
private let defaultMinDecibels = -100.0
private let defaultMaxDecibels = -30.0

// All FFT implementations are expected to handle power-of-two sizes minFFTSize <= size <= maxFFTSize.
private let defaultFFTSize = 2048
private let minFFTSize = 32
private let maxFFTSize = 32768

/// What the audio thread writes and the main thread reads: the last 65536 input frames as Float bit patterns, the
/// position written next, and whether a quantum was written since the last analysis.
final class AnalyserRing: Sendable {
    static let size = maxFFTSize * 2

    private let samples = InlineArray<65536, Atomic<UInt32>> { _ in Atomic<UInt32>(0) }
    fileprivate let writeIndex = Atomic<Int>(0)
    fileprivate let shouldDoFFTAnalysis = Atomic<Bool>(true)

    fileprivate init() {
        // The inline array's length is a literal: it must be size, or the index math reads out of bounds.
        precondition(samples.count == Self.size)
    }
    fileprivate func sample(_ index: Int) -> Float {
        Float(bitPattern: samples[index].load(ordering: .relaxed))
    }

    fileprivate func setSample(_ index: Int, _ value: Float) {
        samples[index].store(value.bitPattern, ordering: .relaxed)
    }

    // The input from fftSize frames before the write index, oldest first.
    fileprivate func sample(_ i: Int, before writeIndex: Int, _ fftSize: Int) -> Float {
        sample((i + writeIndex - fftSize + Self.size) % Self.size)
    }
}

/// What only the audio thread uses: the bus each quantum's input is downmixed into before it is written.
final class AnalyserAudioState {
    fileprivate let downmixBus: WebCore.AudioBus

    fileprivate init(downmixBus: WebCore.AudioBus) {
        self.downmixBus = downmixBus
    }
}

/// What only the main thread uses: the analysis and the getters' parameters.
final class AnalyserMainState {
    fileprivate var analysis: AnalyserAnalysis

    fileprivate init(appliesNoise: Bool) {
        analysis = AnalyserAnalysis(appliesNoise: appliesNoise)
    }
}

// These extensions keep thread-confined state out of reflection, so they are empty on purpose.
// Reflection would read the ring off the thread that synchronizes it, and the buses and analysis off theirs.
extension AnalyserRing: CustomReflectable {
    var customMirror: Mirror { Mirror(self, children: [:]) }
}

extension AnalyserAudioState: CustomReflectable {
    var customMirror: Mirror { Mirror(self, children: [:]) }
}

extension AnalyserMainState: CustomReflectable {
    var customMirror: Mirror { Mirror(self, children: [:]) }
}

/// The C++'s cast of a clamped Double to a byte, which is undefined for NaN: arm64 converts NaN to 0, kept here.
private func clampedByte(_ scaledValue: Double) -> UInt8 {
    var scaledValue = scaledValue
    if scaledValue < 0 {
        scaledValue = 0
    }
    if scaledValue > 255 {
        scaledValue = 255
    }
    return scaledValue.isNaN ? 0 : UInt8(scaledValue)
}

// Blackman window.
private func applyWindow(_ p: inout MutableSpan<Float>) {
    let alpha = 0.16
    let a0 = 0.5 * (1 - alpha)
    let a1 = 0.5
    let a2 = 0.5 * alpha

    let n = p.count
    for i in 0..<n {
        let x = Double(i) / Double(n)
        let window = a0.addingProduct(-a1, cos(2 * Double.pi * x)).addingProduct(a2, cos(4 * Double.pi * x))
        p[i] *= Float(window)
    }
}

private struct AnalyserAnalysis {
    private(set) var fftSize = defaultFFTSize
    // The buffers are made at the first getter after the size is set, at the size that is then set, and are the
    // smallest ones until then: an analyser nobody reads from holds none at its size.
    private var buffersSize = 0
    private var analysisFrame = FFTFrame(fftSize: minFFTSize)
    // The buffers the frame's FFT and vForce read and write are aligned like the C++ AudioFloatArray's: vDSP's FFT of
    // 512 points or more gives other bits for parts that are not. Also what the time domain getter fills.
    private var temporaryBuffer = AlignedFloats(count: minFFTSize)
    // fftSize / 2 magnitudes, reduced from the frame's complex values.
    private var magnitudeBuffer = AlignedFloats(count: minFFTSize / 2)
    private var decibels = AlignedFloats(count: minFFTSize / 2)
    // What the byte getters fill before they copy it to the array.
    private var byteBuffer = [UInt8](repeating: 0, count: minFFTSize)
    var smoothingTimeConstant = defaultSmoothingTimeConstant
    var minDecibels = defaultMinDecibels
    var maxDecibels = defaultMaxDecibels
    private let appliesNoise: Bool

    init(appliesNoise: Bool) {
        self.appliesNoise = appliesNoise
    }

    mutating func setFftSize(_ size: Int) -> Bool {
        if size.nonzeroBitCount != 1 || size > maxFFTSize || size < minFFTSize {
            return false
        }

        if fftSize != size {
            // The next getter makes the buffers at the new size, zeroed.
            buffersSize = 0
            fftSize = size
        }
        return true
    }

    private mutating func makeBuffersIfNecessary() {
        guard buffersSize != fftSize else {
            return
        }
        analysisFrame = FFTFrame(fftSize: fftSize)
        temporaryBuffer = AlignedFloats(count: fftSize)
        magnitudeBuffer = AlignedFloats(count: fftSize / 2)
        decibels = AlignedFloats(count: fftSize / 2)
        byteBuffer = [UInt8](repeating: 0, count: fftSize)
        buffersSize = fftSize
    }

    private mutating func doFFTAnalysisIfNecessary(_ ring: AnalyserRing) {
        guard ring.shouldDoFFTAnalysis.exchange(false, ordering: .acquiring) else {
            return
        }

        let fftSize = self.fftSize
        let writeIndex = ring.writeIndex.load(ordering: .acquiring)
        do {
            var temporary = temporaryBuffer.mutableSpan
            for i in 0..<fftSize {
                temporary[i] = ring.sample(i, before: writeIndex, fftSize)
            }
            applyWindow(&temporary)
        }

        analysisFrame.doFFT(temporaryBuffer.span)

        // Blow away the packed nyquist component.
        do {
            var imag = analysisFrame.imagData.mutableSpan
            imag[0] = 0
        }

        // Normalize so that an input sine wave at 0dBfs registers as 0dBfs (undo FFT scaling factor).
        let magnitudeScale = 1.0 / Double(fftSize)

        // A value of 0 does no averaging with the previous result. Larger values produce slower, but smoother changes.
        var k = smoothingTimeConstant
        k = 0 < k ? k : 0
        k = k < 1 ? k : 1

        var destination = magnitudeBuffer.mutableSpan
        let real = analysisFrame.realData.span
        let imag = analysisFrame.imagData.span
        for i in 0..<destination.count {
            let scalarMagnitude = PolarComplex(real[i], imag[i]).magnitude * magnitudeScale
            destination[i] = Float(((1 - k) * scalarMagnitude).addingProduct(k, Double(destination[i])))
        }

        if appliesNoise {
            WebCore.AudioUtilities.applyNoise(&destination, 0.25)
        }
    }

    mutating func getFloatFrequencyData(_ ring: AnalyserRing, _ array: JSC.Float32Array) {
        makeBuffersIfNecessary()
        doFFTAnalysisIfNecessary(ring)

        let length = min(magnitudeBuffer.count, array.length())
        var output = decibels.mutableSpan
        VectorMathPlatform.linearToDecibels(magnitudeBuffer.span.extracting(0..<length), length, &output)
        WebCore.copyToFloat32Array(array, output.span.extracting(0..<length))
    }

    mutating func getByteFrequencyData(_ ring: AnalyserRing, _ array: JSC.Uint8Array) {
        makeBuffersIfNecessary()
        doFFTAnalysisIfNecessary(ring)

        let length = min(magnitudeBuffer.count, array.length())
        guard length > 0 else {
            return
        }
        let rangeScaleFactor = maxDecibels == minDecibels ? 1 : 1 / (maxDecibels - minDecibels)
        let minimum = minDecibels
        let source = magnitudeBuffer.span
        var output = byteBuffer.mutableSpan
        for i in 0..<length {
            let linearValue = source[i]
            let dbMag = linearValue == 0 ? minimum : Double(20 * log10(linearValue))
            // The range minDecibels to maxDecibels is scaled to byte values from 0 to 255.
            output[i] = clampedByte(255 * (dbMag - minimum) * rangeScaleFactor)
        }
        WebCore.copyToUint8Array(array, output.span.extracting(0..<length))
    }

    mutating func getFloatTimeDomainData(_ ring: AnalyserRing, _ array: JSC.Float32Array) {
        let length = min(fftSize, array.length())
        guard length > 0 else {
            return
        }
        let writeIndex = ring.writeIndex.load(ordering: .acquiring)
        makeBuffersIfNecessary()
        var output = temporaryBuffer.mutableSpan
        for i in 0..<length {
            output[i] = ring.sample(i, before: writeIndex, fftSize)
        }
        WebCore.copyToFloat32Array(array, output.span.extracting(0..<length))
    }

    mutating func getByteTimeDomainData(_ ring: AnalyserRing, _ array: JSC.Uint8Array) {
        let length = min(fftSize, array.length())
        guard length > 0 else {
            return
        }
        let writeIndex = ring.writeIndex.load(ordering: .acquiring)
        makeBuffersIfNecessary()
        var output = byteBuffer.mutableSpan
        for i in 0..<length {
            // Scale from nominal -1 -> +1 to unsigned byte.
            let scaledValue = Double(128 * (ring.sample(i, before: writeIndex, fftSize) + 1))
            output[i] = clampedByte(scaledValue)
        }
        WebCore.copyToUint8Array(array, output.span.extracting(0..<length))
    }
}

/// An AnalyserNode's input ring, the audio thread's downmix bus and the main thread's analysis.
@_expose(Cxx)
public struct AnalyserKernel {
    fileprivate let ring = AnalyserRing()
    fileprivate let audio: AnalyserAudioState
    fileprivate let main: AnalyserMainState
}

/// Main thread: a kernel at the default FFT size, downmixing into downmixBus, a one-channel render-quantum bus.
@_expose(Cxx)
public func makeAnalyserKernel(_ downmixBus: WebCore.AudioBus, _ appliesNoise: Bool) -> AnalyserKernel {
    AnalyserKernel(audio: AnalyserAudioState(downmixBus: downmixBus), main: AnalyserMainState(appliesNoise: appliesNoise))
}

/// Audio thread: downmixes the quantum's input into the ring, then marks the analysis out of date.
@_expose(Cxx)
public func analyserWriteInput(_ kernel: borrowing AnalyserKernel, _ bus: WebCore.AudioBus, _ framesToProcess: UInt) {
    let frames = Int(framesToProcess)
    let isBusGood = bus.numberOfChannels() > 0 && bus.withChannel(0) { $0.count } >= frames
    assert(isBusGood)
    guard isBusGood else {
        return
    }

    let ring = kernel.ring
    let writeIndex = ring.writeIndex.load(ordering: .relaxed)
    let isDestinationGood = writeIndex < AnalyserRing.size && writeIndex + frames <= AnalyserRing.size
    assert(isDestinationGood)
    guard isDestinationGood else {
        return
    }

    let downmixBus = kernel.audio.downmixBus
    downmixBus.zero()
    downmixBus.sumFrom(bus, .Speakers)
    downmixBus.withChannel(0) { source in
        for i in 0..<frames {
            ring.setSample(writeIndex + i, source[i])
        }
    }

    let nextWriteIndex = writeIndex + frames
    ring.writeIndex.store(nextWriteIndex >= AnalyserRing.size ? 0 : nextWriteIndex, ordering: .releasing)
    ring.shouldDoFFTAnalysis.store(true, ordering: .releasing)
}

/// Main thread: false, changing nothing, unless size is a power of two from 32 to 32768.
@_expose(Cxx)
public func analyserSetFftSize(_ kernel: borrowing AnalyserKernel, _ size: UInt32) -> Bool {
    kernel.main.analysis.setFftSize(Int(size))
}

/// Main thread.
@_expose(Cxx)
public func analyserFftSize(_ kernel: borrowing AnalyserKernel) -> UInt32 {
    UInt32(kernel.main.analysis.fftSize)
}

/// Main thread.
@_expose(Cxx)
public func analyserFrequencyBinCount(_ kernel: borrowing AnalyserKernel) -> UInt32 {
    UInt32(kernel.main.analysis.fftSize / 2)
}

/// Main thread.
@_expose(Cxx)
public func analyserMinDecibels(_ kernel: borrowing AnalyserKernel) -> Double {
    kernel.main.analysis.minDecibels
}

/// Main thread.
@_expose(Cxx)
public func analyserSetMinDecibels(_ kernel: borrowing AnalyserKernel, _ value: Double) {
    kernel.main.analysis.minDecibels = value
}

/// Main thread.
@_expose(Cxx)
public func analyserMaxDecibels(_ kernel: borrowing AnalyserKernel) -> Double {
    kernel.main.analysis.maxDecibels
}

/// Main thread.
@_expose(Cxx)
public func analyserSetMaxDecibels(_ kernel: borrowing AnalyserKernel, _ value: Double) {
    kernel.main.analysis.maxDecibels = value
}

/// Main thread.
@_expose(Cxx)
public func analyserSmoothingTimeConstant(_ kernel: borrowing AnalyserKernel) -> Double {
    kernel.main.analysis.smoothingTimeConstant
}

/// Main thread.
@_expose(Cxx)
public func analyserSetSmoothingTimeConstant(_ kernel: borrowing AnalyserKernel, _ value: Double) {
    kernel.main.analysis.smoothingTimeConstant = value
}

/// Main thread: the analysis, if a quantum was written since the last, in decibels, to the array's length.
@_expose(Cxx)
public func analyserGetFloatFrequencyData(_ kernel: borrowing AnalyserKernel, _ array: JSC.Float32Array) {
    kernel.main.analysis.getFloatFrequencyData(kernel.ring, array)
}

/// Main thread: the analysis, if a quantum was written since the last, scaled from minDecibels to maxDecibels as bytes.
@_expose(Cxx)
public func analyserGetByteFrequencyData(_ kernel: borrowing AnalyserKernel, _ array: JSC.Uint8Array) {
    kernel.main.analysis.getByteFrequencyData(kernel.ring, array)
}

/// Main thread: the last fftSize input frames, oldest first, to the array's length.
@_expose(Cxx)
public func analyserGetFloatTimeDomainData(_ kernel: borrowing AnalyserKernel, _ array: JSC.Float32Array) {
    kernel.main.analysis.getFloatTimeDomainData(kernel.ring, array)
}

/// Main thread: the last fftSize input frames, oldest first, scaled from -1 to 1 as bytes, to the array's length.
@_expose(Cxx)
public func analyserGetByteTimeDomainData(_ kernel: borrowing AnalyserKernel, _ array: JSC.Uint8Array) {
    kernel.main.analysis.getByteTimeDomainData(kernel.ring, array)
}

/// The tail time in seconds: the largest FFT's frames at sampleRate.
///
/// AnalyserNode::tailTime() calls it so that maxFFTSize, which the analysis also limits fftSize with, is defined only here.
@_expose(Cxx)
public func analyserTailTime(_ sampleRate: Float) -> Double {
    Double(maxFFTSize) / Double(sampleRate)
}
