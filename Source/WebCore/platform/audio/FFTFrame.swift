// Copyright (C) 2010 Google Inc. All rights reserved.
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

internal import WebCore_Private.AudioDSPBoundaryTypes
internal import WebCore_Private.Core.FFTFrameEntry

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// A complex number's magnitude and phase, and the number from them, as libc++'s `abs`, `arg` and `polar` compute
/// them for `std::complex<double>`.
struct PolarComplex {
    let real: Double
    let imag: Double

    var magnitude: Double { hypot(real, imag) }
    var phase: Double { atan2(imag, real) }

    init(_ real: Float, _ imag: Float) {
        self.real = Double(real)
        self.imag = Double(imag)
    }

    init(magnitude: Double, phase: Double) {
        if magnitude.isNaN || magnitude.sign == .minus {
            (real, imag) = (.nan, .nan)
        } else if phase.isNaN {
            (real, imag) = magnitude.isInfinite ? (magnitude, phase) : (phase, phase)
        } else if phase.isInfinite {
            (real, imag) = magnitude.isInfinite ? (magnitude, .nan) : (.nan, .nan)
        } else {
            let x = magnitude * cos(phase)
            let y = magnitude * sin(phase)
            (real, imag) = (x.isNaN ? 0 : x, y.isNaN ? 0 : y)
        }
    }
}

private func unwrapped(_ phase: Double) -> Double {
    var phase = phase
    if phase > Double.pi {
        phase -= 2.0 * Double.pi
    }
    if phase < -Double.pi {
        phase += 2.0 * Double.pi
    }
    return phase
}

/// `count` floats on a 64-byte boundary on Cocoa, as AudioFloatArray's are: vDSP's FFT of 512 points or more gives
/// other bits for parts that are not.
@_expose(!Cxx)
struct AlignedFloats {
    #if canImport(Accelerate)
    private static let slack = 15
    #else
    private static let slack = 0
    #endif

    private var storage: ArraySlice<Float>
    let count: Int

    init(count: Int) {
        self.count = count
        storage = Self.alignedWindow(count: count)
    }

    private static func alignedWindow(count: Int) -> ArraySlice<Float> {
        var all = [Float](repeating: 0, count: count + slack)
        #if canImport(Accelerate)
        var allSpan = all.mutableSpan
        let offset = WebCore.alignedFloatOffset(&allSpan, count)
        // The array holds the window and its slack, so the offset is at most the slack.
        precondition(offset + count <= all.count)
        #else
        let offset = 0
        #endif
        return all[offset..<offset + count]
    }

    var span: Span<Float> {
        @_lifetime(borrow self)
        get { storage.span }
    }

    var mutableSpan: MutableSpan<Float> {
        @_lifetime(&self)
        mutating get {
            #if canImport(Accelerate)
            realignAfterCopy()
            #endif
            return storage.mutableSpan
        }
    }

    #if canImport(Accelerate)
    private mutating func realignAfterCopy() {
        var window = storage.mutableSpan
        guard WebCore.alignedFloatOffset(&window, 0) != 0 else {
            return
        }
        var aligned = Self.alignedWindow(count: count)
        var alignedSpan = aligned.mutableSpan
        copySpan(from: window.span, at: 0, to: &alignedSpan, at: 0, count: count)
        storage = aligned
    }
    #endif
}

/// A frequency-domain frame of `fftSize` frames, which owns its real and imaginary parts.
///
/// On Cocoa the parts hold `fftSize / 2` components, the DC and Nyquist components packed in element 0; elsewhere
/// they hold `fftSize / 2 + 1`.
@_expose(!Cxx)
struct FFTFrame {
    var realData: AlignedFloats
    var imagData: AlignedFloats
    #if !canImport(Accelerate)
    private var complexData: [Float]
    #endif
    let fftSize: Int
    let log2FFTSize: Int

    static var minFFTSize: Int { 1 << Int(WebCore.kMinFFTPow2Size) }
    static var maxFFTSize: Int { 1 << Int(WebCore.kMaxFFTPow2Size) }

    init(fftSize: Int) {
        // We only allow power of two.
        assert(fftSize > 0 && fftSize & (fftSize - 1) == 0)
        self.fftSize = fftSize
        log2FFTSize = fftSize.bitWidth - fftSize.leadingZeroBitCount - 1
        #if canImport(Accelerate)
        let size = fftSize / 2
        #else
        let size = fftSize / 2 + 1
        complexData = Array(repeating: 0, count: 2 * size)
        #endif
        realData = AlignedFloats(count: size)
        imagData = AlignedFloats(count: size)
    }

    mutating func doFFT(_ data: Span<Float>) {
        var real = realData.mutableSpan
        var imag = imagData.mutableSpan
        #if canImport(Accelerate)
        WebCore.accelerateFFTForward(data, &real, &imag, CUnsignedInt(log2FFTSize))

        let halfSize = fftSize / 2
        VectorMathPlatform.multiplyByScalar(nil, halfSize, 0.5, &real)
        VectorMathPlatform.multiplyByScalar(nil, halfSize, 0.5, &imag)
        #else
        var complex = complexData.mutableSpan
        WebCore.gstreamerFFTForward(data, &real, &imag, &complex, CUnsignedInt(log2FFTSize))
        #endif
    }

    mutating func doInverseFFT(_ data: inout MutableSpan<Float>) {
        #if canImport(Accelerate)
        var real = realData.mutableSpan
        var imag = imagData.mutableSpan
        WebCore.accelerateFFTInverse(&real, &imag, &data, CUnsignedInt(log2FFTSize))
        #else
        var complex = complexData.mutableSpan
        WebCore.gstreamerFFTInverse(realData.span, imagData.span, &complex, &data, CUnsignedInt(log2FFTSize))
        #endif

        // Scale so that a forward then inverse FFT yields exactly the original data.
        VectorMathPlatform.multiplyByScalar(nil, fftSize, 1.0 / Float(fftSize), &data)
    }

    // zero-padding with data.count <= fftSize
    mutating func doPaddedFFT(_ data: Span<Float>) {
        var scratch = AlignedFloats(count: fftSize)
        doPaddedFFT(data, scratch: &scratch)
    }

    // zero-padding with data.count <= fftSize
    mutating func doPaddedFFT(_ data: Span<Float>, scratch: inout AlignedFloats) {
        assert(scratch.count == fftSize)

        // Zero-pad the impulse response
        var paddedResponse = scratch.mutableSpan
        copySpan(from: data, at: 0, to: &paddedResponse, at: 0, count: data.count)
        zeroSpan(&paddedResponse, at: data.count, count: fftSize - data.count)

        // Get the frequency-domain version of padded response
        doFFT(scratch.span)
    }

    // Interpolates from frame1 -> frame2 as x goes from 0.0 -> 1.0, using scratch, which holds fftSize floats
    mutating func interpolate(_ frame1: borrowing FFTFrame, _ frame2: borrowing FFTFrame, _ x: Double, scratch: inout AlignedFloats) {
        assert(frame1.fftSize == fftSize && scratch.count == fftSize)

        interpolateFrequencyComponents(frame1, frame2, x)

        #if !canImport(Accelerate)
        // The Nyquist component is not interpolated.
        do {
            var real = realData.mutableSpan
            var imag = imagData.mutableSpan
            real[fftSize / 2] = 0
            imag[fftSize / 2] = 0
        }
        #endif

        // In the time-domain, the 2nd half of the response must be zero, to avoid circular convolution aliasing...
        var buffer = scratch.mutableSpan
        doInverseFFT(&buffer)
        zeroSpan(&buffer, at: fftSize / 2, count: fftSize / 2)

        // Put back into frequency domain.
        doFFT(scratch.span)
    }

    private mutating func interpolateFrequencyComponents(_ frame1: borrowing FFTFrame, _ frame2: borrowing FFTFrame, _ interp: Double) {
        // FIXME : with some work, this method could be optimized

        let real1 = frame1.realData.span
        let imag1 = frame1.imagData.span
        let real2 = frame2.realData.span
        let imag2 = frame2.imagData.span
        var real = realData.mutableSpan
        var imag = imagData.mutableSpan

        let s1base = 1.0 - interp
        let s2base = interp

        var phaseAccum = 0.0
        var lastPhase1 = 0.0
        var lastPhase2 = 0.0

        // A sum of two products adds the first product, unrounded, to the rounded second, as Clang contracts the C++.
        real[0] = Float((s2base * Double(real2[0])).addingProduct(s1base, Double(real1[0])))
        imag[0] = Float((s2base * Double(imag2[0])).addingProduct(s1base, Double(imag1[0])))

        let n = fftSize / 2

        for i in stride(from: 1, to: n, by: 1) {
            let c1 = PolarComplex(real1[i], imag1[i])
            let c2 = PolarComplex(real2[i], imag2[i])

            // Interpolate magnitudes in decibels
            let mag1db = 20.0 * log10(c1.magnitude)
            let mag2db = 20.0 * log10(c2.magnitude)

            var s1 = s1base
            var s2 = s2base

            let magdbdiff = mag1db - mag2db

            // Empirical tweak to retain higher-frequency zeroes
            let threshold = i > 16 ? 5.0 : 2.0

            if magdbdiff < -threshold && mag1db < 0.0 {
                s1 = pow(s1, 0.75)
                s2 = 1.0 - s1
            } else if magdbdiff > threshold && mag2db < 0.0 {
                s2 = pow(s2, 0.75)
                s1 = 1.0 - s2
            }

            // Average magnitude by decibels instead of linearly
            let magdb = (s2 * mag2db).addingProduct(s1, mag1db)
            let mag = exp10(0.05 * magdb)

            // Now, deal with phase
            let phase1 = c1.phase
            let phase2 = c2.phase

            // Unwrap phase deltas
            let deltaPhase1 = unwrapped(phase1 - lastPhase1)
            let deltaPhase2 = unwrapped(phase2 - lastPhase2)
            lastPhase1 = phase1
            lastPhase2 = phase2

            // Blend group-delays
            let deltaPhaseBlend: Double
            if deltaPhase1 - deltaPhase2 > Double.pi {
                deltaPhaseBlend = (s2 * (2.0 * Double.pi + deltaPhase2)).addingProduct(s1, deltaPhase1)
            } else if deltaPhase2 - deltaPhase1 > Double.pi {
                deltaPhaseBlend = (s2 * deltaPhase2).addingProduct(s1, 2.0 * Double.pi + deltaPhase1)
            } else {
                deltaPhaseBlend = (s2 * deltaPhase2).addingProduct(s1, deltaPhase1)
            }

            // Unwrap
            phaseAccum = unwrapped(phaseAccum + deltaPhaseBlend)

            let c = PolarComplex(magnitude: mag, phase: phaseAccum)

            real[i] = Float(c.real)
            imag[i] = Float(c.imag)
        }
    }

    mutating func scaleFFT(_ factor: Float) {
        var real = realData.mutableSpan
        var imag = imagData.mutableSpan
        VectorMathPlatform.multiplyByScalar(nil, real.count, factor, &real)
        VectorMathPlatform.multiplyByScalar(nil, imag.count, factor, &imag)
    }

    /// Multiplies this frame's components by those of the frame with parts real2 and imag2.
    mutating func multiply(_ real2: Span<Float>, _ imag2: Span<Float>) {
        var real = realData.mutableSpan
        var imag = imagData.mutableSpan

        let halfSize = fftSize / 2

        let real0 = real[0]
        let imag0 = imag[0]

        // Complex multiply
        let counts = VectorMathArithmetic.ComplexCounts(real1: halfSize, imag1: halfSize, real2: halfSize, imag2: halfSize)
        let inPlace: Span<Float>? = nil
        let simdAligned = true
        VectorMathPlatform.multiplyComplex(inPlace, inPlace, real2, imag2, counts, &real, &imag, simdAligned)

        // Multiply the packed DC/nyquist component
        real[0] = real0 * real2[0]
        imag[0] = imag0 * imag2[0]
    }

    mutating func extractAverageGroupDelay() -> Double {
        var aveSum = 0.0
        var weightSum = 0.0
        var lastPhase = 0.0

        let halfSize = fftSize / 2

        let samplePhaseDelay = (2.0 * Double.pi) / Double(fftSize)

        // Calculate weighted average group delay
        do {
            let real = realData.span
            let imag = imagData.span
            for i in 0..<halfSize {
                let c = PolarComplex(real[i], imag[i])
                let mag = c.magnitude
                let phase = c.phase

                var deltaPhase = phase - lastPhase
                lastPhase = phase

                // Unwrap
                if deltaPhase < -Double.pi {
                    deltaPhase += 2.0 * Double.pi
                }
                if deltaPhase > Double.pi {
                    deltaPhase -= 2.0 * Double.pi
                }

                aveSum = aveSum.addingProduct(mag, deltaPhase)
                weightSum += mag
            }
        }

        // Note how we invert the phase delta wrt frequency since this is how group delay is defined
        let ave = aveSum / weightSum
        var aveSampleDelay = -ave / samplePhaseDelay

        // Leave 20 sample headroom (for leading edge of impulse)
        if aveSampleDelay > 20.0 {
            aveSampleDelay -= 20.0
        }

        // Remove average group delay (minus 20 samples for headroom)
        addConstantGroupDelay(-aveSampleDelay)

        // Remove DC offset
        var real = realData.mutableSpan
        real[0] = 0.0

        return aveSampleDelay
    }

    mutating func addConstantGroupDelay(_ sampleFrameDelay: Double) {
        let halfSize = fftSize / 2

        let samplePhaseDelay = (2.0 * Double.pi) / Double(fftSize)

        let phaseAdj = -sampleFrameDelay * samplePhaseDelay

        // Add constant group delay
        var real = realData.mutableSpan
        var imag = imagData.mutableSpan
        for i in stride(from: 1, to: halfSize, by: 1) {
            let c = PolarComplex(real[i], imag[i])
            let phase = c.phase.addingProduct(Double(i), phaseAdj)

            let c2 = PolarComplex(magnitude: c.magnitude, phase: phase)

            real[i] = Float(c2.real)
            imag[i] = Float(c2.imag)
        }
    }
}
