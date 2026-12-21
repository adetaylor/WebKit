// Copyright (C) 2011 Google Inc. All rights reserved.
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
//
// Copyright (C) 2011 Google Inc. All rights reserved.
// Copyright (C) 2020 Apple Inc. All rights reserved.
// Copyright (C) 2026 Apple Inc. All rights reserved.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions
// are met:
// 1.  Redistributions of source code must retain the above copyright
//    notice, this list of conditions and the following disclaimer.
// 2.  Redistributions in binary form must reproduce the above copyright
//    notice, this list of conditions and the following disclaimer in the
//    documentation and/or other materials provided with the distribution.
//
// THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS'' AND ANY
// EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
// WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
// DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS BE LIABLE FOR ANY
// DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
// (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
// LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON
// ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
// SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

// DynamicsCompressor's and DynamicsCompressorKernel's processing.

internal import WebCore_Private.Core.AudioBus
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
internal import wtf.Core.Stopwatch

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif hasFeature(Embedded)
// Embedded Swift has no Glibc overlay, whose Float forms of the C library's math functions this file uses.
internal import SwiftGlibc

@inline(always)
private func log10(_ x: Float) -> Float { SwiftGlibc.log10f(x) }
@inline(always)
private func pow(_ x: Float, _ y: Float) -> Float { SwiftGlibc.powf(x, y) }
@inline(always)
private func exp(_ x: Float) -> Float { SwiftGlibc.expf(x) }
@inline(always)
private func sin(_ x: Float) -> Float { SwiftGlibc.sinf(x) }
@inline(always)
private func asin(_ x: Float) -> Float { SwiftGlibc.asinf(x) }
#endif

private let maxPreDelayFrames = 1024
private let maxPreDelayFramesMask = maxPreDelayFrames - 1
private let defaultPreDelayFrames = 256

// Metering hits peaks instantly, but releases this fast (in seconds).
private let meteringReleaseTimeConstant: Float = 0.325

// WTF's piOverTwoFloat: π/2 rounded to the nearest Float (Float.pi rounds toward zero).
private let piOverTwoFloat: Float = 0x1.921fb6p0

// AudioUtilities::linearToDecibels and decibelsToLinear. Clang and Swift -O turn powf(10, y) into __exp10f;
// Swift -Onone calls powf, whose result can differ in the last bit, so decibelsToLinear calls __exp10f.
@inline(always)
private func linearToDecibels(_ linear: Float) -> Float {
    20 * log10(linear)
}

@inline(always)
private func decibelsToLinear(_ decibels: Float) -> Float {
    #if canImport(Darwin)
    __exp10f(0.05 * decibels)
    #else
    pow(10, 0.05 * decibels)
    #endif
}

// A float converted to unsigned as arm64 converts it: NaN and negative values give 0, large values saturate.
@inline(always)
private func saturatingUnsigned(_ value: Float) -> UInt32 {
    if !(value > 0) { return 0 }
    return value >= 4294967296.0 ? UInt32.max : UInt32(value)
}

// c1*y1 + c2*y2 + c3*y3 + c4*y4 as Clang contracts it: the second product is rounded, the other three are
// fused into the running sum. The signs are the constants' own.
@inline(always)
private func polynomialCoefficient(
    _ y1: Float,
    _ y2: Float,
    _ y3: Float,
    _ y4: Float,
    _ c1: Float,
    _ c2: Float,
    _ c3: Float,
    _ c4: Float
) -> Float {
    (y2 * c2).addingContractedProduct(y1, c1).addingContractedProduct(y3, c3).addingContractedProduct(y4, c4)
}

/// The state of a dynamics compressor kernel.
@_expose(Cxx)
public struct CompressorKernel {
    private let sampleRate: Float
    let numberOfChannels: UInt32

    private var detectorAverage: Float = 0
    private var compressorGain: Float = 1

    private let meteringReleaseK: Float
    private var meteringGain: Float = 1

    // Lookahead section: the pre-delay line of each of the two channels.
    private var lastPreDelayFrames: UInt32 = UInt32(defaultPreDelayFrames)
    private var leftPreDelay = InlineArray<1024, Float>(repeating: 0)
    private var rightPreDelay = InlineArray<1024, Float>(repeating: 0)
    private var preDelayReadIndex = 0
    private var preDelayWriteIndex = defaultPreDelayFrames
    private var maxAttackCompressionDiffDb: Float = -1

    // Static compression curve.
    private var ratio: Float = -1
    private var slope: Float = -1
    private var linearThreshold: Float = -1
    private var dbThreshold: Float = -1
    private var dbKnee: Float = -1
    private var kneeThreshold: Float = -1
    private var kneeThresholdDb: Float = -1
    private var ykneeThresholdDb: Float = -1
    private var kneeK: Float = -1

    init(sampleRate: Float, numberOfChannels: UInt32) {
        self.sampleRate = sampleRate
        self.numberOfChannels = numberOfChannels
        // AudioUtilities::discreteTimeConstantForSampleRate, in double precision.
        let timeConstant = Double(meteringReleaseTimeConstant)
        meteringReleaseK = Float(1 - exp(-1 / (Double(sampleRate) * timeConstant)))
    }

    var latencyFrames: UInt32 { lastPreDelayFrames }
    var currentMeteringGain: Float { meteringGain }

    mutating func reset() {
        detectorAverage = 0
        compressorGain = 1
        meteringGain = 1
        zeroPreDelay()
        preDelayReadIndex = 0
        preDelayWriteIndex = defaultPreDelayFrames
        maxAttackCompressionDiffDb = -1 // uninitialized state
    }

    private mutating func zeroPreDelay() {
        leftPreDelay = InlineArray<1024, Float>(repeating: 0)
        rightPreDelay = InlineArray<1024, Float>(repeating: 0)
    }

    // Re-configure look-ahead section pre-delay if delay time has changed.
    private mutating func setPreDelayTime(_ preDelayTime: Float) {
        var preDelayFrames = saturatingUnsigned(preDelayTime * sampleRate)
        if preDelayFrames > UInt32(maxPreDelayFrames - 1) {
            preDelayFrames = UInt32(maxPreDelayFrames - 1)
        }
        if lastPreDelayFrames != preDelayFrames {
            lastPreDelayFrames = preDelayFrames
            zeroPreDelay()
            preDelayReadIndex = 0
            preDelayWriteIndex = Int(preDelayFrames)
        }
    }

    // Exponential curve for the knee.
    // It is 1st derivative matched at linearThreshold and asymptotically approaches the value linearThreshold + 1 / k.
    @inline(always)
    private func kneeCurve(_ x: Float, _ k: Float) -> Float {
        // Linear up to threshold.
        if x < linearThreshold { return x }
        return linearThreshold + (1 - exp(-k * (x - linearThreshold))) / k
    }

    // Full compression curve with constant ratio after knee.
    @inline(always)
    private func saturate(_ x: Float, _ k: Float) -> Float {
        if x < kneeThreshold { return kneeCurve(x, k) }
        // Constant ratio after knee.
        let xDb = linearToDecibels(x)
        let yDb = ykneeThresholdDb.addingContractedProduct(slope, xDb - kneeThresholdDb)
        return decibelsToLinear(yDb)
    }

    // Approximate 1st derivative with input and output expressed in dB.
    private func slopeAt(_ x: Float, _ k: Float) -> Float {
        if x < linearThreshold { return 1 }
        let x2 = Float(Double(x) * 1.001)
        let xDb = linearToDecibels(x)
        let x2Db = linearToDecibels(x2)
        let yDb = linearToDecibels(kneeCurve(x, k))
        let y2Db = linearToDecibels(kneeCurve(x2, k))
        return (y2Db - yDb) / (x2Db - xDb)
    }

    private func kAtSlope(_ desiredSlope: Float) -> Float {
        let xDb = dbThreshold + dbKnee
        let x = decibelsToLinear(xDb)
        // Approximate k given initial values.
        var minK: Float = 0.1
        var maxK: Float = 10000
        var k: Float = 5
        for _ in 0..<15 {
            // A high value for k will more quickly asymptotically approach a slope of 0.
            let slope = slopeAt(x, k)
            if slope < desiredSlope {
                // k is too high.
                maxK = k
            } else {
                // k is too low.
                minK = k
            }
            // Re-calculate based on geometric mean.
            k = (minK * maxK).squareRoot()
        }
        return k
    }

    private mutating func updateStaticCurveParameters(_ dbThreshold: Float, _ dbKnee: Float, _ ratio: Float) -> Float {
        if dbThreshold != self.dbThreshold || dbKnee != self.dbKnee || ratio != self.ratio {
            // Threshold and knee.
            self.dbThreshold = dbThreshold
            linearThreshold = decibelsToLinear(dbThreshold)
            self.dbKnee = dbKnee
            // Compute knee parameters.
            self.ratio = ratio
            slope = 1 / ratio
            let k = kAtSlope(1 / ratio)
            kneeThresholdDb = dbThreshold + dbKnee
            kneeThreshold = decibelsToLinear(kneeThresholdDb)
            ykneeThresholdDb = linearToDecibels(kneeCurve(kneeThreshold, k))
            kneeK = k
        }
        return kneeK
    }

    // The sources do not overlap the destinations; the two sources may be the same buffer (a duplicated mono input).
    mutating func process(
        _ sourceLeft: Span<Float>,
        _ sourceRight: Span<Float>,
        _ destinationLeft: inout MutableSpan<Float>,
        _ destinationRight: inout MutableSpan<Float>,
        _ framesToProcess: Int,
        _ dbThreshold: Float,
        _ dbKnee: Float,
        _ ratio: Float,
        _ attackTime: Float,
        _ releaseTime: Float,
        _ preDelayTime: Float,
        _ dbPostGain: Float,
        _ effectBlend: Float,
        _ releaseZone1: Float,
        _ releaseZone2: Float,
        _ releaseZone3: Float,
        _ releaseZone4: Float
    ) {
        // One pre-delay line per channel; a missing one traps.
        precondition(numberOfChannels >= 2)

        let sampleRate = self.sampleRate

        let dryMix = 1 - effectBlend
        let wetMix = effectBlend

        let k = updateStaticCurveParameters(dbThreshold, dbKnee, ratio)

        // Makeup gain.
        let fullRangeGain = saturate(1, k)
        var fullRangeMakeupGain = 1 / fullRangeGain

        // Empirical/perceptual tuning.
        fullRangeMakeupGain = pow(fullRangeMakeupGain, 0.6)

        let masterLinearGain = decibelsToLinear(dbPostGain) * fullRangeMakeupGain

        // Attack parameters.
        let attackTime = 0.001 < attackTime ? attackTime : 0.001
        let attackFrames = attackTime * sampleRate

        // Release parameters.
        let releaseFrames = sampleRate * releaseTime

        // Detector release time.
        let satReleaseTime: Float = 0.0025
        let satReleaseFrames = satReleaseTime * sampleRate

        // Create a smooth function which passes through four points: a polynomial of the form
        // y = a + b*x + c*x^2 + d*x^3 + e*x^4.
        let y1 = releaseFrames * releaseZone1
        let y2 = releaseFrames * releaseZone2
        let y3 = releaseFrames * releaseZone3
        let y4 = releaseFrames * releaseZone4

        // All of these coefficients were derived for 4th order polynomial curve fitting where the y values
        // match the evenly spaced x values as follows: (y1 : x == 0, y2 : x == 1, y3 : x == 2, y4 : x == 3)
        let kA = polynomialCoefficient(
            y1,
            y2,
            y3,
            y4,
            0.9999999999999998,
            1.8432219684323923e-16,
            -1.9373394351676423e-16,
            8.824516011816245e-18
        )
        let kB = polynomialCoefficient(
            y1,
            y2,
            y3,
            y4,
            -1.5788320352845888,
            2.3305837032074286,
            -0.9141194204840429,
            0.1623677525612032
        )
        let kC = polynomialCoefficient(
            y1,
            y2,
            y3,
            y4,
            0.5334142869106424,
            -1.272736789213631,
            0.9258856042207512,
            -0.18656310191776226
        )
        let kD = polynomialCoefficient(
            y1,
            y2,
            y3,
            y4,
            0.08783463138207234,
            -0.1694162967925622,
            0.08588057951595272,
            -0.00429891410546283
        )
        let kE = polynomialCoefficient(
            y1,
            y2,
            y3,
            y4,
            -0.042416883008123074,
            0.1115693827987602,
            -0.09764676325265872,
            0.028494263462021576
        )

        // x ranges from 0 -> 3       0    1    2   3
        //                           -15  -10  -5   0db

        // y calculates adaptive release frames depending on the amount of compression.

        setPreDelayTime(preDelayTime)

        let nDivisionFrames = 32
        let nDivisions = framesToProcess / nDivisionFrames

        var frameIndex = 0
        for _ in 0..<nDivisions {
            // Fix gremlins.
            if detectorAverage.isNaN { detectorAverage = 1 }
            if detectorAverage.isInfinite { detectorAverage = 1 }

            let desiredGain = detectorAverage

            // Pre-warp so we get desiredGain after sin() warp below.
            let scaledDesiredGain = asin(desiredGain) / piOverTwoFloat

            // envelopeRate is the rate we slew from current compressor level to the desired level.
            // The exact rate depends on if we're attacking or releasing and by how much.
            let envelopeRate: Float

            let isReleasing = scaledDesiredGain > compressorGain

            // compressionDiffDb is the difference between current compression level and the desired level.
            var compressionDiffDb = linearToDecibels(compressorGain / scaledDesiredGain)

            if isReleasing {
                // Release mode - compressionDiffDb should be negative dB
                maxAttackCompressionDiffDb = -1

                // Fix gremlins.
                if compressionDiffDb.isNaN { compressionDiffDb = -1 }
                if compressionDiffDb.isInfinite { compressionDiffDb = -1 }

                // Adaptive release - higher compression (lower compressionDiffDb) releases faster.

                // Contain within range: -12 -> 0 then scale to go from 0 -> 3
                var x = compressionDiffDb
                x = -12 < x ? x : -12
                x = x < 0 ? x : 0
                x = 0.25 * (x + 12)

                // Compute adaptive release curve using 4th order polynomial.
                let x2 = x * x
                let x3 = x2 * x
                let x4 = x2 * x2
                let adaptiveReleaseFrames = kA.addingContractedProduct(kB, x).addingContractedProduct(kC, x2)
                    .addingContractedProduct(kD, x3)
                    .addingContractedProduct(kE, x4)

                let kSpacingDb: Float = 5
                let dbPerFrame = kSpacingDb / adaptiveReleaseFrames

                envelopeRate = decibelsToLinear(dbPerFrame)
            } else {
                // Attack mode - compressionDiffDb should be positive dB

                // Fix gremlins.
                if compressionDiffDb.isNaN { compressionDiffDb = 1 }
                if compressionDiffDb.isInfinite { compressionDiffDb = 1 }

                // As long as we're still in attack mode, use a rate based off
                // the largest compressionDiffDb we've encountered so far.
                if maxAttackCompressionDiffDb == -1 || maxAttackCompressionDiffDb < compressionDiffDb {
                    maxAttackCompressionDiffDb = compressionDiffDb
                }

                let effAttenDiffDb = 0.5 < maxAttackCompressionDiffDb ? maxAttackCompressionDiffDb : 0.5

                let x = 0.25 / effAttenDiffDb
                envelopeRate = 1 - pow(x, 1 / attackFrames)
            }

            // Inner loop - calculate shaped power average - apply compression.
            var preDelayReadIndex = self.preDelayReadIndex
            var preDelayWriteIndex = self.preDelayWriteIndex
            var detectorAverage = self.detectorAverage
            var compressorGain = self.compressorGain
            var meteringGain = self.meteringGain

            for _ in 0..<nDivisionFrames {
                var compressorInput: Float = 0

                // Predelay signal, computing compression amount from un-delayed version.
                let undelayedLeft = sourceLeft[frameIndex]
                leftPreDelay[preDelayWriteIndex & maxPreDelayFramesMask] = undelayedLeft
                let absUndelayedLeft = undelayedLeft > 0 ? undelayedLeft : -undelayedLeft
                if compressorInput < absUndelayedLeft { compressorInput = absUndelayedLeft }

                let undelayedRight = sourceRight[frameIndex]
                rightPreDelay[preDelayWriteIndex & maxPreDelayFramesMask] = undelayedRight
                let absUndelayedRight = undelayedRight > 0 ? undelayedRight : -undelayedRight
                if compressorInput < absUndelayedRight { compressorInput = absUndelayedRight }

                // Calculate shaped power on undelayed input.

                let scaledInput = compressorInput
                let absInput = scaledInput > 0 ? scaledInput : -scaledInput

                // Put through shaping curve.
                // This is linear up to the threshold, then enters a "knee" portion followed by the "ratio" portion.
                // The transition from the threshold to the knee is smooth (1st derivative matched).
                // The transition from the knee to the ratio portion is smooth (1st derivative matched).
                let shapedInput = saturate(absInput, k)

                let attenuation = absInput <= 0.0001 ? 1 : shapedInput / absInput

                var attenuationDb = -linearToDecibels(attenuation)
                attenuationDb = 2 < attenuationDb ? attenuationDb : 2

                let dbPerFrame = attenuationDb / satReleaseFrames

                let satReleaseRate = decibelsToLinear(dbPerFrame) - 1

                let isRelease = attenuation > detectorAverage
                let rate = isRelease ? satReleaseRate : 1

                detectorAverage = detectorAverage.addingContractedProduct(attenuation - detectorAverage, rate)
                detectorAverage = detectorAverage < 1 ? detectorAverage : 1

                // Fix gremlins.
                if detectorAverage.isNaN { detectorAverage = 1 }
                if detectorAverage.isInfinite { detectorAverage = 1 }

                // Exponential approach to desired gain.
                if envelopeRate < 1 {
                    // Attack - reduce gain to desired.
                    compressorGain = compressorGain.addingContractedProduct(scaledDesiredGain - compressorGain, envelopeRate)
                } else {
                    // Release - exponentially increase gain to 1.0
                    compressorGain *= envelopeRate
                    compressorGain = compressorGain < 1 ? compressorGain : 1
                }

                // Warp pre-compression gain to smooth out sharp exponential transition points.
                let postWarpCompressorGain = sin(piOverTwoFloat * compressorGain)

                // Calculate total gain using master gain and effect blend.
                let totalGain = dryMix.addingContractedProduct(wetMix * masterLinearGain, postWarpCompressorGain)

                // Calculate metering.
                let dbRealGain = 20 * log10(postWarpCompressorGain)
                if dbRealGain < meteringGain {
                    meteringGain = dbRealGain
                } else {
                    meteringGain = meteringGain.addingContractedProduct(dbRealGain - meteringGain, meteringReleaseK)
                }

                // Apply final gain.
                destinationLeft[frameIndex] = leftPreDelay[preDelayReadIndex & maxPreDelayFramesMask] * totalGain
                destinationRight[frameIndex] = rightPreDelay[preDelayReadIndex & maxPreDelayFramesMask] * totalGain

                // The frame index is below a span's count, and the delay indices are masked to the line's size.
                frameIndex &+= 1
                preDelayReadIndex = (preDelayReadIndex &+ 1) & maxPreDelayFramesMask
                preDelayWriteIndex = (preDelayWriteIndex &+ 1) & maxPreDelayFramesMask
            }

            // Locals back to member variables.
            self.preDelayReadIndex = preDelayReadIndex
            self.preDelayWriteIndex = preDelayWriteIndex
            self.meteringGain = meteringGain
            self.detectorAverage = flushDenormalFloat(detectorAverage)
            self.compressorGain = flushDenormalFloat(compressorGain)
        }
    }
}

/// The parameters of a compressor, with their indices in its parameter array.
///
/// AudioDSPBenchProcessor::CompressorParameter repeats the first five.
enum CompressorParameter: Int {
    case threshold = 0
    case knee = 1
    case ratio = 2
    case attack = 3
    case release = 4
    case preDelay = 5
    case releaseZone1 = 6
    case releaseZone2 = 7
    case releaseZone3 = 8
    case releaseZone4 = 9
    case postGain = 10
    case effectBlend = 11
    case reduction = 12
}

/// The compressor that DynamicsCompressorNode and the DSP benchmarks own: its tweakable parameters and its kernel.
///
/// CompressorNodeState implements a flexible audio dynamics compression effect such as
/// is commonly used in musical production and game audio. It lowers the volume
/// of the loudest parts of the signal and raises the volume of the softest parts,
/// making the sound richer, fuller, and more controlled.
@_expose(Cxx)
public struct CompressorNodeState {
    private let sampleRate: Float
    // parameters holds the tweakable compressor parameters.
    private var parameters = InlineArray<13, Float>(repeating: 0)

    // The core compressor.
    private var kernel: CompressorKernel

    init(sampleRate: Float, numberOfChannels: UInt32) {
        self.sampleRate = sampleRate
        kernel = CompressorKernel(sampleRate: sampleRate, numberOfChannels: numberOfChannels)

        // Initializes compressor to default values.
        self[.threshold] = -24 // dB
        self[.knee] = 30 // dB
        self[.ratio] = 12 // unit-less
        self[.attack] = 0.003 // seconds
        self[.release] = 0.250 // seconds
        self[.preDelay] = 0.006 // seconds

        // Release zone values 0 -> 1.
        self[.releaseZone1] = 0.09
        self[.releaseZone2] = 0.16
        self[.releaseZone3] = 0.42
        self[.releaseZone4] = 0.98

        self[.postGain] = 0 // dB
        self[.reduction] = 0 // dB

        // Linear crossfade (0 -> 1).
        self[.effectBlend] = 1
    }

    /// The amount, in decibels, by which the last process compressed the signal.
    var reduction: Float { self[.reduction] }

    var latencyTime: Double { Double(kernel.latencyFrames) / Double(sampleRate) }

    private subscript(_ parameter: CompressorParameter) -> Float {
        get { parameters[parameter.rawValue] }
        set { parameters[parameter.rawValue] = newValue }
    }

    mutating func setParameter(_ parameter: CompressorParameter, _ value: Float) {
        self[parameter] = value
    }

    /// The parameter at `index`, as the C++ callers number them; the indices past the last parameter are ignored.
    mutating func setParameter(_ index: UInt32, _ value: Float) {
        let index = Int(index)
        assert(index < parameters.count)
        if index < parameters.count {
            parameters[index] = value
        }
    }

    mutating func reset() {
        kernel.reset()
    }

    /// Compresses sourceBus into destinationBus and keeps the metering gain as the reduction.
    ///
    /// Only the first `framesToProcess` frames (rounded down to a multiple of 32) are compressed. The source has one
    /// or two channels and the destination has two; other channel counts output silence.
    mutating func process(_ sourceBus: WebCore.AudioBus, _ destinationBus: WebCore.AudioBus, _ framesToProcess: UInt32) {
        // Though numberOfChannels is retrived from destinationBus, we still name it numberOfChannels instead of numberOfDestinationChannels.
        // It's because we internally match sourceChannels's size to destinationBus by channel up/down mix. Thus we need numberOfChannels
        // to do the loop work for both m_sourceChannels and m_destinationChannels.

        let numberOfChannels = destinationBus.numberOfChannels()
        let numberOfSourceChannels = sourceBus.numberOfChannels()

        assert(numberOfChannels == kernel.numberOfChannels && numberOfSourceChannels != 0)

        if numberOfChannels != kernel.numberOfChannels || numberOfSourceChannels == 0 {
            destinationBus.zero()
            return
        }

        if numberOfChannels != 2 {
            // FIXME : support other number of channels.
            assertionFailure()
            destinationBus.zero()
            return
        }

        let dbThreshold = self[.threshold]
        let dbKnee = self[.knee]
        let ratio = self[.ratio]
        let attackTime = self[.attack]
        let releaseTime = self[.release]
        let preDelayTime = self[.preDelay]

        // This is effectively a master volume on the compressed signal (pre-blending).
        let dbPostGain = self[.postGain]

        // Linear blending value from dry to completely processed (0 -> 1)
        // 0 means the signal is completely unprocessed.
        // 1 mixes in only the compressed signal.
        let effectBlend = self[.effectBlend]

        let releaseZone1 = self[.releaseZone1]
        let releaseZone2 = self[.releaseZone2]
        let releaseZone3 = self[.releaseZone3]
        let releaseZone4 = self[.releaseZone4]

        // Apply compression to the source signal.
        // Simply duplicate mono channel input data to right channel for stereo processing.
        sourceBus.withStereoChannels(writingTo: destinationBus) { sourceLeft, sourceRight, destinationLeft, destinationRight in
            kernel.process(
                sourceLeft,
                sourceRight,
                &destinationLeft,
                &destinationRight,
                Int(framesToProcess),
                dbThreshold,
                dbKnee,
                ratio,
                attackTime,
                releaseTime,
                preDelayTime,
                dbPostGain,
                effectBlend,
                releaseZone1,
                releaseZone2,
                releaseZone3,
                releaseZone4
            )
        }

        // Update the compression amount.
        self[.reduction] = kernel.currentMeteringGain
    }
}

/// DynamicsCompressorNode::tailTime(), in seconds.
///
/// The reduction value of the compressor is computed from the gain using an exponential filter
/// with a time constant of |meteringReleaseTimeConstant|. We need to keep he compressor running
/// for some time after the inputs go away so that the reduction value approaches 0. This is a
/// tradeoff between how long we keep the node alive and how close we approach the final value.
/// A value of 5 to 10 times the time constant is a reasonable trade-off.
var compressorTailTime: Double { Double(5 * meteringReleaseTimeConstant) }

/// Creates a compressor for `numberOfChannels` channels at `sampleRate`, with the default parameters.
@_expose(Cxx)
public func makeCompressorNodeState(_ sampleRate: Float, _ numberOfChannels: UInt32) -> CompressorNodeState {
    CompressorNodeState(sampleRate: sampleRate, numberOfChannels: numberOfChannels)
}

/// Sets the parameter at `index`; the indices past the last parameter are ignored.
@_expose(Cxx)
public func compressorNodeSetParameter(_ state: inout CompressorNodeState, _ index: UInt32, _ value: Float) {
    state.setParameter(index, value)
}

/// Resets the kernel to its initial state.
@_expose(Cxx)
public func compressorNodeReset(_ state: inout CompressorNodeState) {
    state.reset()
}

/// Compresses sourceBus into destinationBus, as CompressorNodeState.process does.
@_expose(Cxx)
public func compressorNodeProcess(
    _ state: inout CompressorNodeState,
    _ sourceBus: WebCore.AudioBus,
    _ destinationBus: WebCore.AudioBus,
    _ framesToProcess: UInt32
) {
    state.process(sourceBus, destinationBus, framesToProcess)
}

/// DynamicsCompressorNode::latencyTime(): the look-ahead delay in seconds.
@_expose(Cxx)
public func compressorNodeLatencyTime(_ state: borrowing CompressorNodeState) -> Double {
    state.latencyTime
}
