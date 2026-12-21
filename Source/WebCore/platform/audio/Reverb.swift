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

// Multi-channel convolution reverb with channel matrixing - one or more ReverbConvolver objects are used internally.
struct Reverb: Sendable {
    private static let maxFrameSize = 256

    // Empirical gain calibration tested across many impulse responses to ensure perceived volume is same as dry (unprocessed) signal
    private static let gainCalibration: Float = -58
    private static let gainCalibrationSampleRate: Float = 44100

    // A minimum power value to when normalizing a silent (or very quiet) impulse response
    private static let minPower: Float = 0.000125

    private var convolvers: [ReverbConvolver]
    // The actual number of channels in the response. This can be less
    // than the number of ReverbConvolver's in convolvers.
    private let numberOfResponseChannels: Int

    // For "True" stereo processing we allocate a temporary buffer to avoid repeatedly allocating it in the process() method.
    // It can be bad to allocate memory in a real-time thread.
    private var temporaryLeft: [Float]
    private var temporaryRight: [Float]

    // renderSliceSize is a rendering hint, so the FFTs can be optimized to not all occur at the same time (very bad when rendering on a real-time thread).
    init(impulseResponse: WebCore.AudioBus, renderSliceSize: Int, maxFFTSize: Int, useBackgroundThreads: Bool, scale: Float) {
        // The reverb can handle a mono impulse response and still do stereo processing
        let numberOfResponseChannels = Int(impulseResponse.numberOfChannels())
        let convolverCount = max(numberOfResponseChannels, 2)
        var convolvers: [ReverbConvolver] = []
        convolvers.reserveCapacity(convolverCount)

        var convolverRenderPhase = 0
        for i in 0..<convolverCount {
            impulseResponse.withChannel(min(i, numberOfResponseChannels - 1)) { response in
                let convolver = ReverbConvolver(
                    impulseResponse: response,
                    renderSliceSize: renderSliceSize,
                    maxFFTSize: maxFFTSize,
                    convolverRenderPhase: convolverRenderPhase,
                    useBackgroundThreads: useBackgroundThreads,
                    scale: scale
                )
                convolvers.append(convolver)
            }

            convolverRenderPhase += renderSliceSize
        }

        self.convolvers = convolvers
        self.numberOfResponseChannels = numberOfResponseChannels
        let temporaryLength = numberOfResponseChannels == 4 ? Self.maxFrameSize : 0
        temporaryLeft = Array(repeating: 0, count: temporaryLength)
        temporaryRight = Array(repeating: 0, count: temporaryLength)
    }

    // The channel counts are passed in so the buses are not retained here.
    mutating func process(
        _ sourceBus: WebCore.AudioBus,
        channels numInputChannels: Int,
        into destinationBus: WebCore.AudioBus,
        channels numOutputChannels: Int,
        frames framesToProcess: Int
    ) {
        // Do a fairly comprehensive sanity check.
        // If these conditions are satisfied, all of the source and destination
        // pointers will be valid for the various matrixing cases.
        assert(numInputChannels > 0)
        assert(numOutputChannels > 0)
        assert(framesToProcess <= Self.maxFrameSize)

        // For now only handle mono or stereo output
        if numOutputChannels > 2 {
            destinationBus.zero()
            return
        }

        // Handle input -> output matrixing...
        let numberOfResponseChannels = self.numberOfResponseChannels

        assert(numInputChannels <= 2)
        assert(numOutputChannels <= 2)
        assert(numberOfResponseChannels == 1 || numberOfResponseChannels == 2 || numberOfResponseChannels == 4)

        // These are the possible combinations of number inputs, response
        // channels and outputs channels that need to be supported:
        //
        //   numInputChannels:         1 or 2
        //   numberOfResponseChannels: 1, 2, or 4
        //   numOutputChannels:        1 or 2
        //
        // Not all possible combinations are valid. numOutputChannels is
        // one only if both numInputChannels and numberOfResponseChannels are 1.
        // Otherwise numOutputChannels MUST be 2.
        //
        // The valid combinations are
        //
        //   Case     in -> resp -> out
        //   1        1 -> 1 -> 1
        //   2        1 -> 2 -> 2
        //   3        1 -> 4 -> 2
        //   4        2 -> 1 -> 2
        //   5        2 -> 2 -> 2
        //   6        2 -> 4 -> 2

        if numInputChannels == 2 && (numberOfResponseChannels == 1 || numberOfResponseChannels == 2) && numOutputChannels == 2 {
            // Case 4 and 5: 2 -> 2 -> 2 or 2 -> 1 -> 2.
            //
            // These can be handled in the same way because in the latter
            // case, two connvolvers are still created with the second being a
            // copy of the first.
            processStereo(sourceBus, destinationBus, framesToProcess)
        } else if numInputChannels == 1 && numOutputChannels == 2 && numberOfResponseChannels == 2 {
            // Case 2: 1 -> 2 -> 2
            processStereo(sourceBus, destinationBus, framesToProcess)
        } else if numInputChannels == 1 && numberOfResponseChannels == 1 {
            // Case 1: 1 -> 1 -> 1
            assert(numOutputChannels == 1)
            sourceBus.withChannel(0, writingTo: destinationBus, channel: 0) { sourceL, destinationL in
                convolvers[0].process(sourceL, into: &destinationL, frames: framesToProcess)
            }
        } else if (numInputChannels == 1 || numInputChannels == 2) && numberOfResponseChannels == 4 && numOutputChannels == 2 {
            // Case 6: 2 -> 4 -> 2 ("True" stereo)
            // Case 3: 1 -> 4 -> 2 (Processing mono with "True" stereo impulse
            // response) This is an inefficient use of a four-channel impulse
            // response, but we should handle the case.
            processTrueStereo(sourceBus, destinationBus, framesToProcess)
        } else {
            assertionFailure()
            destinationBus.zero()
        }
    }

    // The source's left channel is its mono channel when it has one.
    private mutating func processStereo(_ sourceBus: WebCore.AudioBus, _ destinationBus: WebCore.AudioBus, _ framesToProcess: Int) {
        sourceBus.withStereoChannels(writingTo: destinationBus) { sourceL, sourceR, destinationL, destinationR in
            convolvers[0].process(sourceL, into: &destinationL, frames: framesToProcess)
            convolvers[1].process(sourceR, into: &destinationR, frames: framesToProcess)
        }
    }

    private mutating func processTrueStereo(_ sourceBus: WebCore.AudioBus, _ destinationBus: WebCore.AudioBus, _ framesToProcess: Int) {
        sourceBus.withStereoChannels(writingTo: destinationBus) { sourceL, sourceR, destinationL, destinationR in
            var temporaryL = temporaryLeft.mutableSpan
            var temporaryR = temporaryRight.mutableSpan

            // Process left virtual source
            convolvers[0].process(sourceL, into: &destinationL, frames: framesToProcess)
            convolvers[1].process(sourceL, into: &destinationR, frames: framesToProcess)

            // Process right virtual source
            convolvers[2].process(sourceR, into: &temporaryL, frames: framesToProcess)
            convolvers[3].process(sourceR, into: &temporaryR, frames: framesToProcess)

            addTemporary(temporaryL.span, &destinationL)
            addTemporary(temporaryR.span, &destinationR)
        }
    }

    mutating func reset() {
        for i in convolvers.indices {
            convolvers[i].reset()
        }
    }

    var latencyFrames: Int {
        convolvers.first?.latencyFrames ?? 0
    }
}

// AudioBus::sumFrom's sum of a channel, over the destination's length.
private func addTemporary(_ temporary: Span<Float>, _ destination: inout MutableSpan<Float>) {
    let frames = destination.count
    let isSafe = temporary.count >= frames
    guard isSafe else {
        assertionFailure()
        return
    }
    VectorMathPlatform.add(nil, frames, temporary.extracting(0..<frames), frames, &destination)
}

extension Reverb {
    /// The RMS normalization of an impulse response, given each channel's alignment in floats.
    static func normalizationScale(_ response: WebCore.AudioBus, _ alignments: InlineArray<4, Int>) -> Float {
        let numberOfChannels = Int(response.numberOfChannels())
        let length = response.length()

        var power: Float = 0

        for i in 0..<numberOfChannels {
            power += response.withChannel(i) { VectorMathPlatform.sumOfSquares($0, alignments[i]) }
        }

        power = (power / Float(numberOfChannels * length)).squareRoot()

        // Protect against accidental overload
        if !power.isFinite || power < minPower {
            power = minPower
        }

        var scale = 1 / power

        scale *= powf(10, gainCalibration * 0.05) // calibrate to make perceived volume same as unprocessed

        // Scale depends on sample-rate.
        if response.sampleRate() != 0 {
            scale *= gainCalibrationSampleRate / response.sampleRate()
        }

        // True-stereo compensation
        if numberOfChannels == 4 {
            scale *= 0.5
        }

        return scale
    }
}
