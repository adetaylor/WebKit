// Copyright (C) 2010 Google Inc. All rights reserved.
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
//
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

internal import WebCore_Private.Core.AudioBus
internal import WebCore_Private.Core.AudioUtilities
internal import WebCore_Private.Core.HRTFElevation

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

// The layout of the default HRTF database: 24 azimuths 15 degrees apart and 10 elevations, each pair one response in
// the resource, the responses of an azimuth together.
extension HRTFDatabase {
    fileprivate static let numberOfRawElevations = 10
    fileprivate static let minElevation = -45.0
    fileprivate static let maxElevation = 90.0
    fileprivate static let rawElevationAngleSpacing = 15.0
}

extension HRTFDatabase.Elevation {
    fileprivate static let azimuthSpacing = 15
    fileprivate static let numberOfRawAzimuths = 360 / azimuthSpacing
    fileprivate static let interpolationFactor = 8
    fileprivate static let numberOfTotalAzimuths = numberOfRawAzimuths * interpolationFactor
    // The elevation angle of each of the concatenated responses' elevations, in the order they are stored, with
    // negative elevations expressed as angle + 360. See https://bugs.webkit.org/show_bug.cgi?id=98294#c9 for details.
    fileprivate static let elevationIndexTable = [0, 15, 30, 45, 60, 75, 90, 315, 330, 345]
    // The number of responses in the concatenated resource, which HRTFElevation.cpp checks its length against.
    fileprivate static let totalNumberOfResponses = numberOfRawAzimuths * HRTFDatabase.numberOfRawElevations
    // Number of frames in an individual impulse response.
    fileprivate static let responseFrameSize = 256
    // The range of elevations for the IRCAM impulse responses varies depending on azimuth, but the minimum elevation
    // appears to always be -45. The maximum for each raw azimuth, 0 -> 345 degrees:
    fileprivate static let maxElevations = [
        90, 45, 60, 45, 75, 45, 60, 45, 75, 45, 60, 45,
        75, 45, 60, 45, 75, 45, 60, 45, 75, 45, 60, 45,
    ]
}

// Takes the input AudioChannel as an input impulse response and calculates the average group delay.
// This represents the initial delay before the most energetic part of the impulse response.
// The sample-frame delay is removed from the impulseResponse impulse response, and this value  is returned.
// the length of the passed in AudioChannel must be a power of 2.
private func extractAverageGroupDelay(
    _ impulseResponse: inout [Float],
    _ analysisFFTSize: Int,
    _ estimationFrame: inout FFTFrame
) -> Float {
    let isSizeGood = impulseResponse.count >= analysisFFTSize
    guard isSizeGood else {
        assertionFailure()
        return 0
    }

    // Check for power-of-2.
    assert(analysisFFTSize > 0 && analysisFFTSize & (analysisFFTSize - 1) == 0)
    assert(estimationFrame.fftSize == analysisFFTSize)

    estimationFrame.doFFT(impulseResponse.span)

    let frameDelay = Float(estimationFrame.extractAverageGroupDelay())
    var impulseSpan = impulseResponse.mutableSpan
    estimationFrame.doInverseFFT(&impulseSpan)

    return frameDelay
}

// HRTF stands for Head-Related Transfer Function.
// HRTFKernel is a frequency-domain representation of an impulse-response used as part of the spatialized panning system.
// For a given azimuth / elevation angle there will be one HRTFKernel for the left ear transfer function, and one for the right ear.
// The leading delay (average group delay) for each impulse response is extracted:
//      fftFrame is the frequency-domain representation of the impulse response with the delay removed
//      frameDelay is the leading delay of the original impulse response.
private struct HRTFKernel {
    private(set) var fftFrame: FFTFrame
    private(set) var frameDelay: Float = 0
    let sampleRate: Float

    init(fftSize: Int, sampleRate: Float) {
        fftFrame = FFTFrame(fftSize: fftSize)
        self.sampleRate = sampleRate
    }

    mutating func setImpulseResponse(_ impulseResponse: Span<Float>, scratch: inout HRTFBuildScratch) {
        let fftSize = fftFrame.fftSize
        if scratch.samples.count != impulseResponse.count {
            scratch.samples = [Float](repeating: 0, count: impulseResponse.count)
        }
        do {
            var samples = scratch.samples.mutableSpan
            copySpan(from: impulseResponse, at: 0, to: &samples, at: 0, count: impulseResponse.count)
        }

        // Determine the leading delay (average group delay) for the response.
        frameDelay = extractAverageGroupDelay(&scratch.samples, fftSize / 2, &scratch.estimationFrame)

        let responseLength = scratch.samples.count

        // We need to truncate to fit into 1/2 the FFT size (with zero padding) in order to do proper convolution.
        let truncatedResponseLength = min(responseLength, fftSize / 2)

        // Quick fade-out (apply window) at truncation point
        let numberOfFadeOutFrames = Int(sampleRate / 4410)
        assert(numberOfFadeOutFrames < truncatedResponseLength)
        if numberOfFadeOutFrames < truncatedResponseLength {
            var samples = scratch.samples.mutableSpan
            for i in (truncatedResponseLength - numberOfFadeOutFrames)..<truncatedResponseLength {
                let x = 1.0 - Float(i - (truncatedResponseLength - numberOfFadeOutFrames)) / Float(numberOfFadeOutFrames)
                samples[i] *= x
            }
        }

        fftFrame.doPaddedFFT(scratch.samples.span.extracting(0..<truncatedResponseLength), scratch: &scratch.timeBuffer)
    }
}

// What the database's build reuses for every kernel: the interpolated frame, the analysis frame, the response and the
// time-domain buffer.
private struct HRTFBuildScratch {
    private(set) var frame: FFTFrame
    var estimationFrame: FFTFrame
    var timeBuffer: AlignedFloats
    var samples: [Float] = []

    init(fftSize: Int) {
        frame = FFTFrame(fftSize: fftSize)
        estimationFrame = FFTFrame(fftSize: fftSize / 2)
        timeBuffer = AlignedFloats(count: fftSize)
    }

    // Interpolates two kernels with x: 0 -> 1 into frame and returns the interpolated delay.
    mutating func interpolate(_ kernel1: borrowing HRTFKernel, _ kernel2: borrowing HRTFKernel, _ x: Float) -> Float {
        assert(x >= 0.0 && x < 1.0)
        let x = min(1.0, max(0.0, x))

        assert(kernel1.sampleRate == kernel2.sampleRate)

        let frameDelay = (x * kernel2.frameDelay).addingProduct(1 - x, kernel1.frameDelay)
        frame.interpolate(kernel1.fftFrame, kernel2.fftFrame, Double(x), scratch: &timeBuffer)
        return frameDelay
    }
}

/// The HRTF kernels of the default subject: one left ear and one right ear kernel per azimuth, for each loaded elevation.
@_expose(Cxx)
public struct HRTFDatabase {
    // An Elevation contains all of the kernels' frame delays (one left ear and one right ear per azimuth angle) for a particular elevation.
    fileprivate struct Elevation {
        let frameDelaysL: [Float]
        let frameDelaysR: [Float]

        // Returns the left and right kernels for the given azimuth index.
        // The interpolated delays based on azimuthBlend: 0 -> 1 are returned in frameDelayL and frameDelayR.
        func frameDelays(_ azimuthBlend: Double, _ azimuthIndex: Int) -> (frameDelayL: Double, frameDelayR: Double)? {
            var azimuthBlend = azimuthBlend
            let checkAzimuthBlend = azimuthBlend >= 0.0 && azimuthBlend < 1.0
            assert(checkAzimuthBlend)
            if !checkAzimuthBlend {
                azimuthBlend = 0.0
            }

            let numKernels = frameDelaysL.count

            let isIndexGood = azimuthIndex < numKernels
            guard isIndexGood else {
                assertionFailure()
                return nil
            }

            let frameDelaysL = frameDelaysL.span
            let frameDelaysR = frameDelaysR.span
            let frameDelayL = Double(frameDelaysL[azimuthIndex])
            let frameDelayR = Double(frameDelaysR[azimuthIndex])

            let azimuthIndex2 = (azimuthIndex + 1) % numKernels
            let frameDelay2L = Double(frameDelaysL[azimuthIndex2])
            let frameDelay2R = Double(frameDelaysR[azimuthIndex2])

            // Linearly interpolate delays.
            return (
                (azimuthBlend * frameDelay2L).addingProduct(1.0 - azimuthBlend, frameDelayL),
                (azimuthBlend * frameDelay2R).addingProduct(1.0 - azimuthBlend, frameDelayR)
            )
        }
    }

    /// One ear's kernels, kernelFrameSize components each, in a window on a 64-byte boundary like AudioFloatArray's
    /// kernel parts, since kernelFrameSize is a multiple of eight.
    fileprivate struct EarKernels {
        let real: AlignedFloats
        let imag: AlignedFloats
    }

    fileprivate let elevations: [Elevation]
    fileprivate let left: EarKernels
    fileprivate let right: EarKernels
    fileprivate let kernelFrameSize: Int

    private static func indexFromElevationAngle(_ elevationAngle: Double) -> Int {
        // Clamp to allowed range.
        let elevationAngle = min(maxElevation, max(minElevation, elevationAngle))

        return Int((elevationAngle - minElevation) / rawElevationAngleSpacing)
    }

    // elevationIndexAndFrameDelays() returns the elevation index, and an interpolated left and right frame delay for the given azimuth and elevation.
    // azimuthBlend must be in the range 0 -> 1.
    // Valid values for azimuthIndex are 0 -> Elevation.numberOfTotalAzimuths - 1 (corresponding to angles of 0 -> 360).
    // Valid values for elevationAngle are minElevation -> maxElevation.
    fileprivate func elevationIndexAndFrameDelays(
        _ azimuthBlend: Double,
        _ azimuthIndex: Int,
        _ elevationAngle: Double
    ) -> (elevationIndex: Int, frameDelayL: Double, frameDelayR: Double)? {
        var elevationIndex = Self.indexFromElevationAngle(elevationAngle)
        if elevationIndex > Self.numberOfRawElevations - 1 {
            elevationIndex = Self.numberOfRawElevations - 1
        }

        let isElevationLoaded = elevationIndex < elevations.count
        guard isElevationLoaded else {
            assertionFailure()
            return nil
        }

        guard let (frameDelayL, frameDelayR) = elevations.span[elevationIndex].frameDelays(azimuthBlend, azimuthIndex) else {
            return nil
        }
        return (elevationIndex, frameDelayL, frameDelayR)
    }
}

private struct HRTFEarKernelsBuilder {
    private(set) var real: AlignedFloats
    private(set) var imag: AlignedFloats
    private let kernelFrameSize: Int
    private var offset = 0
    private var frameDelays: [Float] = []

    init(count: Int, kernelFrameSize: Int) {
        real = AlignedFloats(count: count)
        imag = AlignedFloats(count: count)
        self.kernelFrameSize = kernelFrameSize
        frameDelays.reserveCapacity(HRTFDatabase.Elevation.numberOfTotalAzimuths)
    }

    mutating func append(_ fftFrame: borrowing FFTFrame, _ frameDelay: Float) {
        let sourceReal = fftFrame.realData.span
        let sourceImag = fftFrame.imagData.span
        var destinationReal = real.mutableSpan
        var destinationImag = imag.mutableSpan
        copySpan(from: sourceReal, at: 0, to: &destinationReal, at: offset, count: kernelFrameSize)
        copySpan(from: sourceImag, at: 0, to: &destinationImag, at: offset, count: kernelFrameSize)
        offset += kernelFrameSize
        frameDelays.append(frameDelay)
    }

    // Returns the frame delays appended since the last call.
    mutating func takeFrameDelays() -> [Float] {
        let delays = frameDelays
        frameDelays = []
        frameDelays.reserveCapacity(HRTFDatabase.Elevation.numberOfTotalAzimuths)
        return delays
    }
}

/// What loading the HRTF database keeps while it builds it: the elevation being loaded's kernels, refilled for each
/// elevation, and what their build reuses.
private struct HRTFDatabaseBuilder {
    private var elevations: [HRTFDatabase.Elevation] = []
    private var left: HRTFEarKernelsBuilder
    private var right: HRTFEarKernelsBuilder
    private let kernelFrameSize: Int
    private var rawKernelsL: ContiguousArray<HRTFKernel> = []
    private var rawKernelsR: ContiguousArray<HRTFKernel> = []
    private var rawKernelCount = 0
    private var buildScratch: HRTFBuildScratch
    private let sampleRate: Float
    private let fftSize: Int

    init(sampleRate: Float, fftSize: Int) {
        self.sampleRate = sampleRate
        self.fftSize = fftSize
        kernelFrameSize = fftSize / 2
        let kernelsCapacity =
            HRTFDatabase.numberOfRawElevations * HRTFDatabase.Elevation.numberOfTotalAzimuths * kernelFrameSize
        left = HRTFEarKernelsBuilder(count: kernelsCapacity, kernelFrameSize: kernelFrameSize)
        right = HRTFEarKernelsBuilder(count: kernelsCapacity, kernelFrameSize: kernelFrameSize)
        buildScratch = HRTFBuildScratch(fftSize: fftSize)
        elevations.reserveCapacity(HRTFDatabase.numberOfRawElevations)
    }

    consuming func finish() -> HRTFDatabase {
        HRTFDatabase(
            elevations: elevations,
            left: HRTFDatabase.EarKernels(real: left.real, imag: left.imag),
            right: HRTFDatabase.EarKernels(real: right.real, imag: right.imag),
            kernelFrameSize: kernelFrameSize
        )
    }

    mutating func addAzimuthResponse(_ impulseResponse: WebCore.AudioBus) {
        let index = rawKernelCount
        if index == rawKernelsL.count {
            rawKernelsL.append(HRTFKernel(fftSize: fftSize, sampleRate: sampleRate))
            rawKernelsR.append(HRTFKernel(fftSize: fftSize, sampleRate: sampleRate))
        }
        impulseResponse.withChannel(0) { rawKernelsL[index].setImpulseResponse($0, scratch: &buildScratch) }
        impulseResponse.withChannel(1) { rawKernelsR[index].setImpulseResponse($0, scratch: &buildScratch) }
        rawKernelCount += 1
    }

    mutating func addElevation() {
        assert(rawKernelCount == HRTFDatabase.Elevation.numberOfRawAzimuths)

        // Now go back and interpolate intermediate azimuth values.
        for i in 0..<rawKernelCount {
            let j = (i + 1) % rawKernelCount
            left.append(rawKernelsL[i].fftFrame, rawKernelsL[i].frameDelay)
            right.append(rawKernelsR[i].fftFrame, rawKernelsR[i].frameDelay)

            // Create the interpolated convolution kernels and delays.
            for jj in 1..<HRTFDatabase.Elevation.interpolationFactor {
                let x = Float(jj) / Float(HRTFDatabase.Elevation.interpolationFactor)
                let frameDelayL = buildScratch.interpolate(rawKernelsL[i], rawKernelsL[j], x)
                left.append(buildScratch.frame, frameDelayL)
                let frameDelayR = buildScratch.interpolate(rawKernelsR[i], rawKernelsR[j], x)
                right.append(buildScratch.frame, frameDelayR)
            }
        }

        rawKernelCount = 0
        elevations.append(
            HRTFDatabase.Elevation(frameDelaysL: left.takeFrameDelays(), frameDelaysR: right.takeFrameDelays())
        )
    }
}

/// The state of an HRTF panner: two sets of convolvers to crossfade between, and the inter-aural delay lines.
@_expose(Cxx)
public struct HRTFPannerKernel {
    // We maintain two sets of convolvers for smooth cross-faded interpolations when
    // then azimuth and elevation are dynamically changing.
    // When the azimuth and elevation are not changing, we simply process with one of the two sets.
    // Initially we use CrossfadeSelection.first corresponding to convolverL1 and convolverR1.
    // Whenever the azimuth or elevation changes, a crossfade is initiated to transition
    // to the new position. So if we're currently processing with CrossfadeSelection.first, then
    // we transition to CrossfadeSelection.second (and vice versa).
    // If we're in the middle of a transition, then we wait until it is complete before
    // initiating a new transition.
    //
    // Selects either the convolver set (convolverL1, convolverR1) or (convolverL2, convolverR2).
    private enum CrossfadeSelection {
        case first
        case second
    }

    private struct Position {
        var azimuthIndex: Int
        var elevation: Double
    }

    private var crossfadeSelection = CrossfadeSelection.first

    // azimuth/elevation for CrossfadeSelection.first.
    private var position1: Position?

    // azimuth/elevation for CrossfadeSelection.second.
    private var position2: Position?

    // A crossfade value 0 <= crossfadeX <= 1.
    private var crossfadeX: Float = 0

    // Per-sample-frame crossfade value increment.
    private var crossfadeIncr: Float = 0

    private var convolverL1: FFTConvolver
    private var convolverR1: FFTConvolver
    private var convolverL2: FFTConvolver
    private var convolverR2: FFTConvolver

    private var delayLineL: DelayKernel
    private var delayLineR: DelayKernel

    private var tempL1: [Float]
    private var tempR1: [Float]
    private var tempL2: [Float]
    private var tempR2: [Float]

    private var delayedL: [Float]
    private var delayedR: [Float]

    private let sampleRate: Float
    private let maxDelayTimeSeconds: Double

    private static var framesPerSegment: Int { Int(WebCore.AudioUtilities.renderQuantumSize) }

    init(sampleRate: Float, fftSize: Int, maxDelayTimeSeconds: Double, maxDelayFrames: UInt) {
        convolverL1 = FFTConvolver(fftSize: fftSize)
        convolverR1 = FFTConvolver(fftSize: fftSize)
        convolverL2 = FFTConvolver(fftSize: fftSize)
        convolverR2 = FFTConvolver(fftSize: fftSize)
        delayLineL = makeDelayKernelWithMaxDelayTime(maxDelayTimeSeconds, sampleRate, maxDelayFrames)
        delayLineR = makeDelayKernelWithMaxDelayTime(maxDelayTimeSeconds, sampleRate, maxDelayFrames)
        tempL1 = [Float](repeating: 0, count: Self.framesPerSegment)
        tempR1 = [Float](repeating: 0, count: Self.framesPerSegment)
        tempL2 = [Float](repeating: 0, count: Self.framesPerSegment)
        tempR2 = [Float](repeating: 0, count: Self.framesPerSegment)
        delayedL = [Float](repeating: 0, count: Self.framesPerSegment)
        delayedR = [Float](repeating: 0, count: Self.framesPerSegment)
        self.sampleRate = sampleRate
        self.maxDelayTimeSeconds = maxDelayTimeSeconds
    }

    // Given an azimuth angle in the range -180 -> +180, returns the corresponding azimuth index for the database,
    // and azimuthBlend which is an interpolation value from 0 -> 1.
    private static func desiredAzimuthIndexAndBlend(_ azimuth: Double) -> (index: Int, blend: Double) {
        var azimuth = azimuth

        // Convert the azimuth angle from the range -180 -> +180 into the range 0 -> 360.
        // The azimuth index may then be calculated from this positive value.
        if azimuth < 0 {
            azimuth += 360.0
        }

        let numberOfAzimuths = HRTFDatabase.Elevation.numberOfTotalAzimuths
        let angleBetweenAzimuths = 360.0 / Double(numberOfAzimuths)

        // Calculate the azimuth index and the blend (0 -> 1) for interpolation.
        let desiredAzimuthIndexFloat = azimuth / angleBetweenAzimuths
        var desiredAzimuthIndex = Int(desiredAzimuthIndexFloat)
        let azimuthBlend = desiredAzimuthIndexFloat - Double(desiredAzimuthIndex)

        // We don't immediately start using this azimuth index, but instead approach this index from the last index we rendered at.
        // This minimizes the clicks and graininess for moving sources which occur otherwise.
        desiredAzimuthIndex = max(0, desiredAzimuthIndex)
        desiredAzimuthIndex = min(numberOfAzimuths - 1, desiredAzimuthIndex)
        return (desiredAzimuthIndex, azimuthBlend)
    }

    private static func convolve(
        _ convolver: inout FFTConvolver,
        kernelReal: Span<Float>,
        kernelImag: Span<Float>,
        source: Span<Float>,
        temporary: inout [Float],
        destination: inout MutableSpan<Float>,
        offset: Int,
        needsCrossfading: Bool
    ) {
        if needsCrossfading {
            var temporarySpan = temporary.mutableSpan
            convolver.process(kernelReal, kernelImag, source, &temporarySpan)
            return
        }
        convolver.process(kernelReal, kernelImag, source, &destination, destinationOffset: offset)
    }

    mutating func pan(
        _ database: borrowing HRTFDatabase,
        azimuth: Double,
        elevation: Double,
        from inputBus: WebCore.AudioBus,
        into outputBus: WebCore.AudioBus,
        framesToProcess: Int,
        alignmentL: Int,
        alignmentR: Int
    ) -> Bool {
        let (desiredAzimuthIndex, azimuthBlend) = Self.desiredAzimuthIndexAndBlend(azimuth)

        // Initially snap azimuth and elevation values to first values encountered.
        let desiredPosition = Position(azimuthIndex: desiredAzimuthIndex, elevation: elevation)
        var position1 = self.position1 ?? desiredPosition
        var position2 = self.position2 ?? desiredPosition

        // Cross-fade / transition over a period of around 45 milliseconds.
        // This is an empirical value tuned to be a reasonable trade-off between
        // smoothness and speed.
        let fadeFrames: Double = sampleRate <= 48000 ? 2048 : 4096

        // Check for azimuth and elevation changes, initiating a cross-fade if needed.
        if crossfadeX == 0 && crossfadeSelection == .first {
            if desiredAzimuthIndex != position1.azimuthIndex || elevation != position1.elevation {
                // Cross-fade from 1 -> 2
                crossfadeIncr = Float(1 / fadeFrames)
                position2 = desiredPosition
            }
        }
        if crossfadeX == 1 && crossfadeSelection == .second {
            if desiredAzimuthIndex != position2.azimuthIndex || elevation != position2.elevation {
                // Cross-fade from 2 -> 1
                crossfadeIncr = Float(-1 / fadeFrames)
                position1 = desiredPosition
            }
        }
        self.position1 = position1
        self.position2 = position2

        // This algorithm currently requires that we process in power-of-two size chunks at least AudioUtilities::renderQuantumSize.
        assert(framesToProcess > 0 && framesToProcess & (framesToProcess - 1) == 0)
        assert(framesToProcess >= Self.framesPerSegment)

        let framesPerSegment = Self.framesPerSegment
        let numberOfSegments = framesToProcess / framesPerSegment

        // Normally, we'll just be dealing with mono sources.
        // If we have a stereo input, implement stereo panning with left source processed by left HRTF, and right source by right HRTF.
        return inputBus.withStereoChannels(writingTo: outputBus) { sourceL, sourceR, destinationL, destinationR in
            let kernelRealL = database.left.real.span
            let kernelImagL = database.left.imag.span
            let kernelRealR = database.right.real.span
            let kernelImagR = database.right.imag.span
            let kernelFrameSize = database.kernelFrameSize
            for segment in 0..<numberOfSegments {
                // Get the HRTFKernels and interpolated delays.
                guard
                    let (elevationIndex1, frameDelayL1, frameDelayR1) =
                        database.elevationIndexAndFrameDelays(azimuthBlend, position1.azimuthIndex, position1.elevation),
                    let (elevationIndex2, frameDelayL2, frameDelayR2) =
                        database.elevationIndexAndFrameDelays(azimuthBlend, position2.azimuthIndex, position2.elevation)
                else {
                    return false
                }

                assert(frameDelayL1 / Double(sampleRate) < maxDelayTimeSeconds)
                assert(frameDelayR1 / Double(sampleRate) < maxDelayTimeSeconds)
                assert(frameDelayL2 / Double(sampleRate) < maxDelayTimeSeconds)
                assert(frameDelayR2 / Double(sampleRate) < maxDelayTimeSeconds)

                // Crossfade inter-aural delays based on transitions.
                let frameDelayL = (Double(crossfadeX) * frameDelayL2).addingProduct(Double(1 - crossfadeX), frameDelayL1)
                let frameDelayR = (Double(crossfadeX) * frameDelayR2).addingProduct(Double(1 - crossfadeX), frameDelayR1)

                // Calculate the source and destination pointers for the current segment.
                let offset = segment * framesPerSegment
                let segmentSourceL = sourceL.extracting(offset..<offset + framesPerSegment)
                let segmentSourceR = sourceR.extracting(offset..<offset + framesPerSegment)

                // First run through delay lines for inter-aural time difference.
                var delayedLSpan = delayedL.mutableSpan
                var delayedRSpan = delayedR.mutableSpan
                delayLineL.processKRate(segmentSourceL, &delayedLSpan, frameDelayL / Double(sampleRate), alignmentL)
                delayLineR.processKRate(segmentSourceR, &delayedRSpan, frameDelayR / Double(sampleRate), alignmentR)

                let needsCrossfading = crossfadeIncr != 0

                // Now do the convolutions.
                // Note that we avoid doing convolutions on both sets of convolvers if we're not currently cross-fading.
                if crossfadeSelection == .first || needsCrossfading {
                    let start =
                        (elevationIndex1 * HRTFDatabase.Elevation.numberOfTotalAzimuths + position1.azimuthIndex)
                        * kernelFrameSize
                    let range = start..<start + kernelFrameSize
                    Self.convolve(
                        &convolverL1,
                        kernelReal: kernelRealL.extracting(range),
                        kernelImag: kernelImagL.extracting(range),
                        source: delayedL.span,
                        temporary: &tempL1,
                        destination: &destinationL,
                        offset: offset,
                        needsCrossfading: needsCrossfading
                    )
                    Self.convolve(
                        &convolverR1,
                        kernelReal: kernelRealR.extracting(range),
                        kernelImag: kernelImagR.extracting(range),
                        source: delayedR.span,
                        temporary: &tempR1,
                        destination: &destinationR,
                        offset: offset,
                        needsCrossfading: needsCrossfading
                    )
                }

                if crossfadeSelection == .second || needsCrossfading {
                    let start =
                        (elevationIndex2 * HRTFDatabase.Elevation.numberOfTotalAzimuths + position2.azimuthIndex)
                        * kernelFrameSize
                    let range = start..<start + kernelFrameSize
                    Self.convolve(
                        &convolverL2,
                        kernelReal: kernelRealL.extracting(range),
                        kernelImag: kernelImagL.extracting(range),
                        source: delayedL.span,
                        temporary: &tempL2,
                        destination: &destinationL,
                        offset: offset,
                        needsCrossfading: needsCrossfading
                    )
                    Self.convolve(
                        &convolverR2,
                        kernelReal: kernelRealR.extracting(range),
                        kernelImag: kernelImagR.extracting(range),
                        source: delayedR.span,
                        temporary: &tempR2,
                        destination: &destinationR,
                        offset: offset,
                        needsCrossfading: needsCrossfading
                    )
                }

                if needsCrossfading {
                    // Apply linear cross-fade.
                    var x = crossfadeX
                    let incr = crossfadeIncr
                    let convolutionDestinationL1 = tempL1.span
                    let convolutionDestinationR1 = tempR1.span
                    let convolutionDestinationL2 = tempL2.span
                    let convolutionDestinationR2 = tempR2.span
                    for i in 0..<framesPerSegment {
                        destinationL[offset + i] = (x * convolutionDestinationL2[i]).addingProduct(1 - x, convolutionDestinationL1[i])
                        destinationR[offset + i] = (x * convolutionDestinationR2[i]).addingProduct(1 - x, convolutionDestinationR1[i])
                        x += incr
                    }
                    // Update cross-fade value from local.
                    crossfadeX = x

                    if crossfadeIncr > 0 && abs(crossfadeX - 1) < crossfadeIncr {
                        // We've fully made the crossfade transition from 1 -> 2.
                        crossfadeSelection = .second
                        crossfadeX = 1
                        crossfadeIncr = 0
                    } else if crossfadeIncr < 0 && abs(crossfadeX) < -crossfadeIncr {
                        // We've fully made the crossfade transition from 2 -> 1.
                        crossfadeSelection = .first
                        crossfadeX = 0
                        crossfadeIncr = 0
                    }
                }
            }
            return true
        }
    }
}

/// Returns the FFT size of the HRTF kernels and convolvers for sampleRate, as HRTFPanner::fftSizeForSampleRate() does.
@_expose(Cxx)
public func hrtfFFTSizeForSampleRate(_ sampleRate: Float) -> UInt {
    // The HRTF impulse responses (loaded as audio resources) are 512
    // sample-frames @44.1KHz. Currently, we truncate the impulse responses to
    // half this size, but an FFT-size of twice impulse response size is needed
    // (for convolution). So for sample rates around 44.1KHz an FFT size of 512
    // is good. For different sample rates, the truncated response is resampled.
    // The resampled length is used to compute the FFT size by choosing a power
    // of two that is greater than or equal the resampled length. This power of
    // two is doubled to get the actual FFT size.

    let truncatedImpulseLength = HRTFDatabase.Elevation.responseFrameSize
    let sampleRateRatio = Double(sampleRate / 44100)
    let resampledLength = Double(truncatedImpulseLength) * sampleRateRatio

    // This is the size used for analysis frames in the HRTF kernel. The
    // convolvers used by the kernel are twice this size.
    let truncatedLength = UInt32(resampledLength)
    var analysisFFTSize = truncatedLength == 0 ? 0 : 1 << (UInt32.bitWidth - 1 - truncatedLength.leadingZeroBitCount)

    // Don't let the analysis size be smaller than the supported size
    analysisFFTSize = max(analysisFFTSize, FFTFrame.minFFTSize)

    let convolverFFTSize = 2 * analysisFFTSize

    // Make sure this size of convolver is supported.
    assert(convolverFFTSize <= FFTFrame.maxFFTSize)

    return UInt(convolverFFTSize)
}

/// Loads the default HRTF database of subjectName, whose kernels are for sampleRate and have fftSize, one elevation at a time
/// from -45 to 90 degrees, and stops at the first elevation that does not load.
@_expose(Cxx)
public func loadHRTFDatabase(_ sampleRate: Float, _ fftSize: UInt, _ subjectName: consuming WTF.String) -> HRTFDatabase {
    var builder = HRTFDatabaseBuilder(sampleRate: sampleRate, fftSize: Int(fftSize))
    assert(HRTFDatabase.Elevation.maxElevations.count == HRTFDatabase.Elevation.numberOfRawAzimuths)
    assert(HRTFDatabase.Elevation.elevationIndexTable.count == HRTFDatabase.numberOfRawElevations)
    assert(
        HRTFDatabase.numberOfRawElevations
            == Int((HRTFDatabase.maxElevation - HRTFDatabase.minElevation) / HRTFDatabase.rawElevationAngleSpacing) + 1
    )
    for elevation in stride(from: -45, through: 90, by: 15) {
        let isElevationLoaded = builder.loadElevation(subjectName, elevation, sampleRate)
        guard isElevationLoaded else {
            assertionFailure()
            break
        }
    }
    return builder.finish()
}

extension HRTFDatabaseBuilder {
    /// Loads the HRTFKernels of the given HRTF database subject name and elevation, and adds them as the next elevation.
    ///
    /// There is one left ear and one right ear kernel per azimuth angle. Interpolated azimuths are generated based on the
    /// interpolation factor.
    /// Valid values for elevation are -45 -> +90 in 15 degree increments. Returns true on success.
    fileprivate mutating func loadElevation(_ subjectName: borrowing WTF.String, _ elevation: Int, _ sampleRate: Float) -> Bool {
        let isElevationGood = elevation >= -45 && elevation <= 90 && (elevation / 15) * 15 == elevation
        guard isElevationGood else {
            assertionFailure()
            return false
        }

        // Load convolution kernels from HRTF files.
        for rawIndex in 0..<HRTFDatabase.Elevation.numberOfRawAzimuths {
            // Don't let elevation exceed maximum for this azimuth.
            let actualElevation = min(elevation, HRTFDatabase.Elevation.maxElevations[rawIndex])

            if !addResponses(rawIndex * HRTFDatabase.Elevation.azimuthSpacing, actualElevation, sampleRate, subjectName) {
                return false
            }
        }

        addElevation()
        return true
    }

    /// Adds the left and right ear impulse responses of the given azimuth and elevation.
    ///
    /// Valid values for azimuth are 0 -> 345 in 15 degree increments.
    /// Valid values for elevation are -45 -> +90 in 15 degree increments. Returns true on success.
    private mutating func addResponses(
        _ azimuth: Int,
        _ elevation: Int,
        _ sampleRate: Float,
        _ subjectName: borrowing WTF.String
    ) -> Bool {
        let isAzimuthGood = azimuth >= 0 && azimuth <= 345 && (azimuth / 15) * 15 == azimuth
        guard isAzimuthGood else {
            assertionFailure()
            return false
        }

        let isElevationGood = elevation >= -45 && elevation <= 90 && (elevation / 15) * 15 == elevation
        guard isElevationGood else {
            assertionFailure()
            return false
        }

        let positiveElevation = elevation < 0 ? elevation + 360 : elevation

        if WebCore.HRTFElevation.usesConcatenatedImpulseResponses() {
            // The isElevationGood check above restricts elevation to the multiples of azimuthSpacing in [-45, 90],
            // so positiveElevation is always one of the ten values in elevationIndexTable and the lookup above always
            // finds a match. This is defense-in-depth in case that invariant is ever broken.
            guard let elevationIndex = HRTFDatabase.Elevation.elevationIndexTable.firstIndex(of: positiveElevation) else {
                assertionFailure()
                return false
            }

            // The concatenated impulse response is a bus containing all the elevations per azimuth, for all azimuths by
            // increasing order. So for a given azimuth and elevation we need to compute the index of the wanted audio
            // frames in the concatenated table.
            let index = (azimuth / HRTFDatabase.Elevation.azimuthSpacing) * HRTFDatabase.numberOfRawElevations + elevationIndex
            let isIndexGood = index < HRTFDatabase.Elevation.totalNumberOfResponses
            guard isIndexGood else {
                assertionFailure()
                return false
            }

            // Extract the individual impulse response from the concatenated responses and potentially sample-rate convert
            // it to the desired (hardware) sample-rate.
            let startFrame = index * HRTFDatabase.Elevation.responseFrameSize
            let stopFrame = startFrame + HRTFDatabase.Elevation.responseFrameSize
            let preSampleRateConvertedResponse = WebCore.HRTFElevation
                .concatenatedImpulseResponse(
                    subjectName,
                    UInt32(startFrame),
                    UInt32(stopFrame)
                )
                .get()
            guard let preSampleRateConvertedResponse else {
                assertionFailure()
                return false
            }
            guard
                let response = WebCore.AudioBus
                    .createBySampleRateConverting(
                        preSampleRateConvertedResponse,
                        false,
                        Double(sampleRate)
                    )
                    .get()
            else {
                return false
            }
            addAzimuthResponse(response)
        } else {
            guard
                let impulseResponse = WebCore.HRTFElevation
                    .impulseResponse(subjectName, Int32(azimuth), Int32(positiveElevation), sampleRate)
                    .get()
            else {
                assertionFailure()
                return false
            }

            let responseLength = Int(impulseResponse.length())
            let expectedLength = Int(Double(HRTFDatabase.Elevation.responseFrameSize) * (Double(sampleRate) / 44100.0))

            // Check number of channels and length. For now these are fixed and known.
            let isBusGood = responseLength == expectedLength && impulseResponse.numberOfChannels() == 2
            guard isBusGood else {
                assertionFailure()
                return false
            }

            addAzimuthResponse(impulseResponse)
        }

        return true
    }
}

/// Creates the state of an HRTF panner at sampleRate, with convolvers of fftSize and delay lines of maxDelayFrames.
@_expose(Cxx)
public func makeHRTFPannerKernel(
    _ sampleRate: Float,
    _ fftSize: UInt,
    _ maxDelayTimeSeconds: Double,
    _ maxDelayFrames: UInt
) -> HRTFPannerKernel {
    HRTFPannerKernel(
        sampleRate: sampleRate,
        fftSize: Int(fftSize),
        maxDelayTimeSeconds: maxDelayTimeSeconds,
        maxDelayFrames: maxDelayFrames
    )
}

/// The latency of an HRTF panner at sampleRate: that of its FFT convolvers, half their FFT size.
@_expose(Cxx)
public func hrtfPannerLatencyTime(_ sampleRate: Float) -> Double {
    Double(hrtfFFTSizeForSampleRate(sampleRate) / 2) / Double(sampleRate)
}

/// The tail of an HRTF panner at sampleRate: the tail of its delay lines, maxDelayTimeSeconds, plus that of its FFT
/// convolvers, half their FFT size.
@_expose(Cxx)
public func hrtfPannerTailTime(_ sampleRate: Float, _ maxDelayTimeSeconds: Double) -> Double {
    maxDelayTimeSeconds + hrtfPannerLatencyTime(sampleRate)
}

/// Pans framesToProcess frames of inputBus into outputBus with database's kernels; returns false if it lacks them.
@_expose(Cxx)
public func hrtfPan(
    _ kernel: inout HRTFPannerKernel,
    _ database: borrowing HRTFDatabase,
    azimuth: Double,
    elevation: Double,
    from inputBus: WebCore.AudioBus,
    into outputBus: WebCore.AudioBus,
    framesToProcess: UInt,
    alignmentL: UInt,
    alignmentR: UInt
) -> Bool {
    kernel.pan(
        database,
        azimuth: azimuth,
        elevation: elevation,
        from: inputBus,
        into: outputBus,
        framesToProcess: Int(framesToProcess),
        alignmentL: Int(alignmentL),
        alignmentR: Int(alignmentR)
    )
}
