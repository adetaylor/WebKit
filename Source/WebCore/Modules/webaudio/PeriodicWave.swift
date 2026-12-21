// Copyright (C) 2012 Google Inc. All rights reserved.
// Copyright (C) 2026 Apple Inc. All rights reserved.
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

// The wave tables of a PeriodicWave, which PeriodicWave holds in a PeriodicWaveKernel, and the lookup of the two tables
// that bracket a frequency. The tables are one flat array of numberOfRanges tables of periodicWaveSize floats; each is
// the inverse FFT of the coefficients with the partials above its range culled.

public import WebCore_Private.AudioDSPBoundaryTypes
internal import WebCore_Private.Core.AudioNode
internal import WebCore_Private.Core.Exception
internal import WebCore_Private.Core.ExceptionCode
internal import WebCore_Private.Core.PeriodicWave
internal import wtf.Core.Stopwatch

#if canImport(JavaScriptCore_Private) // Not a module outside Apple platforms, where the headers are textual.
internal import JavaScriptCore_Private.Cxx.DOMJITCallDOMGetterSnippet
// These imports make the operators JavaScriptCore declares visible before WebCore's C++ operators are
// (rdar://192229293).
internal import JavaScriptCore_Private.Cxx.Snippet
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

// std::numbers::pi_v<float>: π rounded to the nearest Float (Float.pi rounds toward zero).
private let piFloat: Float = 3.14159265358979323846

// The number of bands per octave. Each octave will have this many entries in the wave tables.
private let numberOfOctaveBands: UInt32 = 3

// The max length of a periodic wave. This must be a power of two greater than
// or equal to 2048 and must be supported by the FFT routines.
private let maxPeriodicWaveSize = 16384

private let centsPerRange = Float(1200 / numberOfOctaveBands)

// PeriodicWave::Type.
private enum PeriodicWaveShape: UInt8 {
    case sine
    case square
    case sawtooth
    case triangle
}

// Choose an appropriate wave size for the given sample rate. This allows us
// to use shorter FFTs when possible to limit the complexity. The breakpoints
// here are somewhat arbitrary, but we want sample rates around 44.1 kHz or so
// to have a size of 4096 to preserve backward compatibility.
private func periodicWaveSize(_ sampleRate: Float) -> Int {
    if sampleRate <= 24000 {
        return 2048
    }
    if sampleRate <= 88200 {
        return 4096
    }
    return maxPeriodicWaveSize
}

// The number of partials that range `rangeIndex` keeps.
private func numberOfPartialsForRange(_ rangeIndex: Int, _ size: Int) -> Int {
    // Number of cents below nyquist where we cull partials.
    let centsToCull = Float(rangeIndex) * centsPerRange

    // A value from 0 -> 1 representing what fraction of the partials to keep.
    let cullingScale = Float(pow(2.0, Double(-centsToCull / 1200)))

    // Maximum possible number of partials (before culling).
    let maxNumberOfPartials = size / 2

    // The very top range will have all the partials culled.
    return Int(cullingScale * Float(maxNumberOfPartials))
}

/// The tables for `sampleRate`: the table size, the number of ranges, the lowest frequency where playback includes all of
/// the partials, and the factor from the oscillator frequency to the phase increment.
@_expose(Cxx)
public func periodicWaveLayout(_ sampleRate: Float) -> PeriodicWaveLayout {
    let size = periodicWaveSize(sampleRate)
    let nyquist = Float(0.5 * Double(sampleRate))
    return PeriodicWaveLayout(
        size: UInt32(size),
        numberOfRanges: UInt32(0.5 + Double(Float(numberOfOctaveBands) * log2(Float(size)))),
        lowestFundamentalFrequency: nyquist / Float(size / 2),
        rateScale: Float(size) / sampleRate
    )
}

private struct PeriodicWaveRange {
    let lowerOffset: Int
    let higherOffset: Int
    let factor: Float
}

/// The offsets in floats, in the flat table array, of the table with the lower and of the table with the higher number
/// of partials for the pitch range of `fundamentalFrequency`, and the factor from 0 to 1 that interpolates from the
/// lower to the higher.
@inline(always)
private func periodicWaveRange(
    _ fundamentalFrequency: Float,
    _ numberOfRanges: UInt32,
    _ lowestFundamentalFrequency: Float,
    _ size: UInt32
) -> PeriodicWaveRange {
    // Negative frequencies are allowed, in which case we alias to the positive frequency.
    let frequency = abs(fundamentalFrequency)

    // Calculate the pitch range.
    let ratio: Float = frequency > 0 ? frequency / lowestFundamentalFrequency : 0.5
    let centsAboveLowestFrequency = log2(ratio) * 1200

    // Add one to round-up to the next range just in time to truncate partials before aliasing occurs.
    var pitchRange = 1 + centsAboveLowestFrequency / centsPerRange

    pitchRange = max(pitchRange, 0)
    let lastRange = numberOfRanges &- 1
    let highestRange = Float(lastRange)
    pitchRange = min(pitchRange, highestRange)

    // The words "lower" and "higher" refer to the table data having the lower and higher numbers of partials.
    // It's a little confusing since the range index gets larger the more partials we cull out.
    // So the lower table data will have a larger range index.
    let rangeIndex1 = WebCore.AudioUtilities.truncatedToUnsigned(pitchRange)
    let rangeIndex2 = rangeIndex1 < lastRange ? rangeIndex1 &+ 1 : rangeIndex1

    return PeriodicWaveRange(
        lowerOffset: Int(rangeIndex2) &* Int(size),
        higherOffset: Int(rangeIndex1) &* Int(size),
        // Ranges from 0 -> 1 to interpolate between lower -> higher.
        factor: pitchRange - Float(rangeIndex1)
    )
}

// Convert into time-domain wave tables.
// One table is created for each range for non-aliasing playback at different playback rates.
// Thus, higher ranges have more high-frequency partials culled out.
private func fillBandLimitedTables(
    _ tables: inout MutableSpan<Float>,
    _ size: Int,
    _ real: Span<Float>,
    _ imag: Span<Float>,
    _ disableNormalization: Bool
) {
    precondition(size >= 4 && size & (size - 1) == 0 && tables.count % size == 0)
    var normalizationScale: Float = 0.5

    let halfSize = size / 2
    let numberOfComponents = min(real.count, halfSize)
    let numberOfRanges = tables.count / size

    // The inverse FFT's output: on a 64-byte boundary, as vDSP's results need, wherever the flat array starts.
    var table = AlignedFloats(count: size)

    for rangeIndex in 0..<numberOfRanges {
        // This FFTFrame is used to cull partials (represented by frequency bins).
        var frame = FFTFrame(fftSize: size)

        // Find the starting bin where we should start culling.
        // We need to clear out the highest frequencies to band-limit the waveform.
        let clampedNumberOfComponents = min(numberOfComponents, numberOfPartialsForRange(rangeIndex, size) + 1)
        do {
            var realP = frame.realData.mutableSpan
            var imagP = frame.imagData.mutableSpan
            precondition(realP.count >= numberOfComponents && imagP.count >= numberOfComponents)

            // Copy from loaded frequency data and scale.
            VectorMathPlatform.multiplyByScalar(real.extracting(0..<numberOfComponents), numberOfComponents, Float(size), &realP)
            VectorMathPlatform.multiplyByScalar(imag.extracting(0..<numberOfComponents), numberOfComponents, -Float(size), &imagP)

            // If fewer components were provided than 1/2 FFT size, then clear the
            // remaining bins. We also need to cull the aliasing partials for this
            // pitch range.
            if clampedNumberOfComponents < halfSize {
                for i in clampedNumberOfComponents..<halfSize {
                    realP[i] = 0
                    imagP[i] = 0
                }
            }

            // Clear packed-nyquist and any DC-offset.
            realP[0] = 0
            imagP[0] = 0
        }

        // Create the band-limited table.
        var data = table.mutableSpan

        // Apply an inverse FFT to generate the time-domain table data.
        frame.doInverseFFT(&data)

        // For the first range (which has the highest power), calculate its peak value then compute normalization scale.
        if !disableNormalization && rangeIndex == 0 {
            let maxValue = VectorMathPlatform.maximumMagnitude(data.span, 0)
            if maxValue != 0 {
                normalizationScale = 1.0 / maxValue
            }
        }

        // Apply normalization scale.
        VectorMathPlatform.multiplyByScalar(nil, size, normalizationScale, &data)

        let start = rangeIndex * size
        copySpan(from: data.span, at: 0, to: &tables, at: start, count: size)
    }
}

private func generateBasicWaveform(_ tables: inout MutableSpan<Float>, _ size: Int, _ shape: PeriodicWaveShape) {
    let halfSize = size / 2

    // Clear DC and Nyquist.
    let real = [Float](repeating: 0, count: halfSize)
    var imag = [Float](repeating: 0, count: halfSize)

    for n in 1..<halfSize {
        let piFactor = 2 / (Float(n) * piFloat)

        // All waveforms are odd functions with a positive slope at time 0. Hence
        // the coefficients for cos() are always 0.

        // Fourier coefficients according to standard definition:
        // b = 1/pi*integrate(f(x)*sin(n*x), x, -pi, pi)
        //   = 2/pi*integrate(f(x)*sin(n*x), x, 0, pi)
        // since f(x) is an odd function.

        let b: Float // Coefficient for sin().

        // Calculate Fourier coefficients depending on the shape.
        // Note that the overall scaling (magnitude) of the waveforms is normalized in fillBandLimitedTables().
        switch shape {
        case .sine:
            // Standard sine wave function.
            b = n == 1 ? 1 : 0
        case .square:
            // Square-shaped waveform with the first half its maximum value and the
            // second half its minimum value.
            //
            // See http://mathworld.wolfram.com/FourierSeriesSquareWave.html
            //
            // b[n] = 2/n/pi*(1-(-1)^n)
            //      = 4/n/pi for n odd and 0 otherwise.
            //      = 2*(2/(n*pi)) for n odd
            b = n & 1 != 0 ? 2 * piFactor : 0
        case .sawtooth:
            // Sawtooth-shaped waveform with the first half ramping from zero to
            // maximum and the second half from minimum to zero.
            //
            // b[n] = -2*(-1)^n/pi/n
            //      = (2/(n*pi))*(-1)^(n+1)
            b = piFactor * (n & 1 != 0 ? 1 : -1)
        case .triangle:
            // Triangle-shaped waveform going from 0 at time 0 to 1 at time pi/2 and
            // back to 0 at time pi.
            //
            // See http://mathworld.wolfram.com/FourierSeriesTriangleWave.html
            //
            // b[n] = 8*sin(pi*k/2)/(pi*k)^2
            //      = 8/pi^2/n^2*(-1)^((n-1)/2) for n odd and 0 otherwise
            //      = 2*(2/(n*pi))^2 * (-1)^((n-1)/2)
            if n & 1 != 0 {
                b = 2 * (piFactor * piFactor) * ((n - 1) >> 1 & 1 != 0 ? -1 : 1)
            } else {
                b = 0
            }
        }

        imag[n] = b
    }

    fillBandLimitedTables(&tables, size, real.span, imag.span, false)
}

/// A PeriodicWave's tables, filled when it is made and only read after, by the oscillators that play it.
@_expose(!Cxx)
final class PeriodicWaveTables: Sendable {
    let size: Int
    let numberOfRanges: UInt32

    // The lowest frequency (in Hertz) where playback will include all of the partials.
    // Playing back lower than this frequency will gradually lose more high-frequency information.
    // This frequency is quite low (~10Hz @ 44.1KHz)
    let lowestFundamentalFrequency: Float
    let rateScale: Float
    private let tables: AlignedFloats

    fileprivate init(_ sampleRate: Float, _ fill: (inout MutableSpan<Float>, Int) -> Void) {
        let layout = periodicWaveLayout(sampleRate)
        size = Int(layout.size)
        numberOfRanges = layout.numberOfRanges
        lowestFundamentalFrequency = layout.lowestFundamentalFrequency
        rateScale = layout.rateScale
        var tables = AlignedFloats(count: size * Int(numberOfRanges))
        var tablesSpan = tables.mutableSpan
        fill(&tablesSpan, size)
        self.tables = tables
    }

    // Returns pointers to the lower and higher wave data for the pitch range containing
    // the given fundamental frequency. These two tables are in adjacent "pitch" ranges
    // where the higher table will have the maximum number of partials which won't alias when played back
    // at this fundamental frequency. The lower wave is the next range containing fewer partials than the higher wave.
    // Interpolation between these two tables can be made according to factor.
    // Where values from 0 -> 1 interpolate between lower -> higher.
    @inline(always)
    func waveData<Result>(
        _ fundamentalFrequency: Float,
        _ body: (_ all: Span<Float>, _ lowerOffset: Int, _ higherOffset: Int, _ factor: Float) -> Result
    ) -> Result {
        let range = periodicWaveRange(fundamentalFrequency, numberOfRanges, lowestFundamentalFrequency, UInt32(size))
        let all = tables.span
        return body(all, range.lowerOffset, range.higherOffset, range.factor)
    }
}

// Reflection is not needed on the render thread's tables.
extension PeriodicWaveTables: CustomReflectable {
    var customMirror: Mirror { Mirror(self, children: [:]) }
}

/// The tables a PeriodicWave holds.
@_expose(Cxx)
public struct PeriodicWaveKernel {
    fileprivate let tables: PeriodicWaveTables
}

/// The tables `kernel` holds, for the oscillators that play them.
@_expose(!Cxx)
func periodicWaveTables(_ kernel: borrowing PeriodicWaveKernel) -> PeriodicWaveTables {
    kernel.tables
}

/// PeriodicWave::create()'s tables for `sampleRate` from the options' Fourier coefficients `real` and `imag`.
///
/// The spans are owned by the caller, which keeps them allocated, at their lengths, and unchanged for the call; every
/// float bit pattern is valid.
/// FIXME: (rdar://186723514) Receiving a std::span safely.
@_expose(Cxx)
public func makePeriodicWaveKernel(
    _ sampleRate: Float,
    _ optionReal: AudioDSPSpanConstFloat,
    _ optionImag: AudioDSPSpanConstFloat,
    _ disableNormalization: Bool
) -> PeriodicWaveKernel {
    let optionRealSpan = unsafe Span<Float>(_unsafeCxxSpan: optionReal)
    let optionImagSpan = unsafe Span<Float>(_unsafeCxxSpan: optionImag)
    let count = max(optionRealSpan.count, optionImagSpan.count, 2)
    var real = [Float](repeating: 0, count: count)
    var imag = [Float](repeating: 0, count: count)
    if optionRealSpan.isEmpty && optionImagSpan.isEmpty {
        imag[1] = 1
    }
    for index in 0..<optionRealSpan.count {
        real[index] = optionRealSpan[index]
    }
    for index in 0..<optionImagSpan.count {
        imag[index] = optionImagSpan[index]
    }
    real[0] = 0
    imag[0] = 0
    let realSpan = real.span
    let imagSpan = imag.span
    return PeriodicWaveKernel(
        tables: PeriodicWaveTables(sampleRate) { tables, size in
            fillBandLimitedTables(&tables, size, realSpan, imagSpan, disableNormalization)
        }
    )
}

/// The tables for `sampleRate` of the waveform `shape`, PeriodicWave::Type's raw value.
@_expose(Cxx)
public func makeBasicPeriodicWaveKernel(_ sampleRate: Float, _ shape: UInt8) -> PeriodicWaveKernel {
    guard let shape = PeriodicWaveShape(rawValue: shape) else {
        preconditionFailure("unknown periodic wave shape")
    }
    return PeriodicWaveKernel(
        tables: PeriodicWaveTables(sampleRate) { tables, size in
            generateBasicWaveform(&tables, size, shape)
        }
    )
}

// The shortest real and imag arrays of a PeriodicWave, which keep its fundamental.
private let periodicWaveMinimumLength = 2

extension WebCore.PeriodicWave {
    /// PeriodicWave::create()'s checks of the options' real and imag arrays, which are present or not and have these
    /// lengths: they agree, and neither is shorter than 2.
    @cxx
    @implementation
    public static func checkOptionLengths(
        _ hasReal: Bool,
        _ realLength: Int,
        _ hasImag: Bool,
        _ imagLength: Int
    ) -> WebCore.AudioNodeExceptionOrVoid {
        if hasReal && hasImag && realLength != imagLength {
            return audioNodeException(.IndexSizeError, "real and imag have different lengths")
        }

        if hasReal && realLength < periodicWaveMinimumLength {
            return audioNodeException(.IndexSizeError, "real's length cannot be less than 2")
        }

        if hasImag && imagLength < periodicWaveMinimumLength {
            return audioNodeException(.IndexSizeError, "imag's length cannot be less than 2")
        }

        return WebCore.AudioNodeExceptionOrVoid()
    }
}
