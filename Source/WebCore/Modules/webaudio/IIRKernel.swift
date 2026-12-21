// Copyright 2016 The Chromium Authors. All rights reserved.
// Copyright (C) 2020 Apple Inc. All rights reserved.
// Copyright (C) 2020-2022 Apple Inc. All rights reserved.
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

// The IIR filter. Multiply-adds are fused where Clang's
// -ffp-contract=on fuses them (addingContractedProduct).
//
// FIXME: (rdar://186723514) Receiving a std::span safely.
// Each @_expose(Cxx) function views its std::span parameters through Span(_unsafeCxxSpan:). The C++ caller owns every
// buffer, allocated at its length for the call; nothing else writes one during it (the Swift calls no C++); and the
// elements have no invalid bit patterns.

internal import WebCore_Private.Core.AudioBuffer
internal import WebCore_Private.Core.AudioNode
internal import WebCore_Private.Core.AudioUtilities
internal import WebCore_Private.Core.Exception
internal import WebCore_Private.Core.ExceptionCode
internal import WebCore_Private.Core.IIRFilterNode
internal import wtf.Core.text.WTFString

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
public import WebCore_Private.AudioDSPBoundaryTypes
internal import wtf.Core.Stopwatch

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

// The length of the memory buffers for the IIR filter. This MUST be a power of
// two and must be greater than the possible length of the filter coefficients.
private let iirBufferLength = 32

// Use Horner's method to evaluate the polynomial P(z) = sum(coef[k]*z^k, k, 0, order);
@inline(always)
private func evaluatePolynomial(_ coefficients: Span<Double>, _ z: ComplexDouble, _ order: Int) -> ComplexDouble {
    var result = ComplexDouble(0, 0)
    var k = order
    while k >= 0 {
        result = result * z + ComplexDouble(coefficients[k], 0)
        k -= 1
    }
    return result
}

// size_t(double) as arm64 computes it where the conversion is undefined: NaN and negative give 0, large values
// saturate.
@inline(always)
func webAudioSizeFromDouble(_ value: Double) -> Int {
    guard value > 0 else { return 0 }
    if value >= 9.2e18 { return Int.max }
    return Int(value)
}

// int(double) as arm64 computes it where the conversion is undefined: NaN gives 0, out of range saturates.
@inline(always)
private func int32FromDouble(_ value: Double) -> Int32 {
    if value.isNaN { return 0 }
    if value >= 2147483647.0 { return Int32.max }
    if value <= -2147483648.0 { return Int32.min }
    return Int32(value)
}

/// An array holding a copy of the span's elements, for the coefficient and curve copies the processors keep.
@inline(always)
func copyOf<Element>(_ span: Span<Element>) -> [Element] {
    span.indices.map { span[$0] }
}

/// The state of an IIR filter for one channel.
struct IIRKernel {
    // The old input and output values, as doubles to minimise roundoff. yBuffer[bufferIndex] is the most recent output.
    private var xBuffer: [32 of Double] = .init(repeating: 0)
    private var yBuffer: [32 of Double] = .init(repeating: 0)
    private var bufferIndex = 0
    // Copies of the processor's coefficient vectors, which never change after construction.
    private let feedforward: [Double]
    private let feedback: [Double]
    private(set) var tailTime = 0.0

    init(feedforward: Span<Double>, feedback: Span<Double>, sampleRate: Float, isFilterStable: Bool, knownTailTime: Double) {
        self.feedforward = copyOf(feedforward)
        self.feedback = copyOf(feedback)
        // NaN: not known.
        tailTime = knownTailTime.isNaN ? computeTailTime(sampleRate: Double(sampleRate), isFilterStable: isFilterStable) : knownTailTime
    }

    @inline(always)
    mutating func reset() {
        xBuffer = .init(repeating: 0)
        yBuffer = .init(repeating: 0)
        bufferIndex = 0
    }

    // Filters the first `count` frames of `buffer` in place. A frame is read before it is written.
    //
    // Compute
    //
    //   y[n] = sum(b[k] * x[n - k], k = 0, M) - sum(a[k] * y[n - k], k = 1, N)
    //
    // where b[k] are the feedforward coefficients and a[k] are the feedback
    // coefficients of the filter.
    // This is a Direct Form I implementation of an IIR Filter. Should we
    // consider doing a different implementation such as Transposed Direct Form
    // II?
    @inline(always)
    mutating func process(_ buffer: inout MutableSpan<Float>, _ count: Int) {
        let feedforward = self.feedforward.span
        let feedback = self.feedback.span
        let feedbackLength = feedback.count
        let feedforwardLength = feedforward.count
        let minLength = min(feedbackLength, feedforwardLength)

        // The history and its index are worked on as locals, so that the loop reads and writes registers and the stack,
        // not the kernel, which the compiler would otherwise have to reload around the stores to `buffer`.
        var xBuffer = self.xBuffer
        var yBuffer = self.yBuffer
        var bufferIndex = self.bufferIndex

        // The previous frame's input and output, which the k == 1 terms read. They are also in the buffers, but a load
        // that follows the store of the previous frame would sit on the dependency chain.
        var previousInput = xBuffer[(bufferIndex &- 1) & (iirBufferLength - 1)] // wraps on purpose, then masked
        var previousOutput = yBuffer[(bufferIndex &- 1) & (iirBufferLength - 1)]

        for n in 0..<count {
            // To help minimize roundoff, we compute using double's, even though the
            // filter coefficients only have single precision values.
            let input = Double(buffer[n])
            var yn = feedforward[0] * input

            // Run both the feedforward and feedback terms together, when possible.
            var k = 1
            if minLength > 1 {
                yn = yn.addingContractedProduct(feedforward[1], previousInput)
                yn = yn.addingContractedProduct(-feedback[1], previousOutput)
                k = 2
            }
            while k < minLength {
                let m = (bufferIndex &- k) & (iirBufferLength - 1) // wraps on purpose, then masked
                yn = yn.addingContractedProduct(feedforward[k], xBuffer[m])
                yn = yn.addingContractedProduct(-feedback[k], yBuffer[m])
                k += 1
            }

            // Handle any remaining feedforward or feedback terms.
            k = minLength
            while k < feedforwardLength {
                yn = yn.addingContractedProduct(feedforward[k], xBuffer[(bufferIndex &- k) & (iirBufferLength - 1)])
                k += 1
            }
            k = minLength
            while k < feedbackLength {
                yn = yn.addingContractedProduct(-feedback[k], yBuffer[(bufferIndex &- k) & (iirBufferLength - 1)])
                k += 1
            }

            // Save the current input and output values in the memory buffers for the
            // next output.
            xBuffer[bufferIndex] = input
            yBuffer[bufferIndex] = yn
            bufferIndex = (bufferIndex + 1) & (iirBufferLength - 1)
            previousInput = input
            previousOutput = yn

            buffer[n] = Float(yn)
        }

        self.xBuffer = xBuffer
        self.yBuffer = yBuffer
        self.bufferIndex = bufferIndex
    }

    private mutating func computeTailTime(sampleRate: Double, isFilterStable: Bool) -> Double {
        let renderQuantumSize = WebCore.AudioUtilities.renderQuantumSize
        // The maximum tail time. This is somewhat arbitrary, but we're assuming that
        // no one is going to expect the IIRFilter to produce an output after this
        // much time after the inputs have stopped.
        let maxTailTime = 10.0

        // If the maximum amplitude of the impulse response is less than this, we
        // assume that we've reached the tail of the response. Currently, this means
        // that the impulse is less than 1 bit of a 16-bit PCM value.
        let maxTailAmplitude = Float(1 / 32768.0)

        // If filter is not stable, just return max tail. Since the filter is not
        // stable, the impulse response won't converge to zero, so we don't need to
        // find the impulse response to find the actual tail time.
        if !isFilterStable || sampleRate == 0 {
            return maxTailTime
        }

        // How to compute the tail time? We're going to filter an impulse
        // for |maxTailTime| seconds, in blocks of kRenderQuantumFrames at
        // a time. The maximum magnitude of this block is saved. After all
        // of the samples have been computed, find the last block with a
        // maximum magnitude greater than |kMaxTaileAmplitude|. That block
        // index + 1 will be the tail time. We don't need to be
        // super-accurate in computing the tail time since we process on
        // blocks, block accuracy is good enough, and the value just needs
        // to be larger than the "real" tail time, so we don't prematurely
        // zero out the output of the node.

        // Number of render quanta needed to reach the max tail time.
        let numberOfBlocks = Int(int32FromDouble((sampleRate * maxTailTime / Double(renderQuantumSize)).rounded(.up)))
        precondition(numberOfBlocks != 0)

        var block = [Float](repeating: 0, count: renderQuantumSize)
        var magnitudes = [Float](repeating: 0, count: numberOfBlocks)

        // Create the impulse input signal.
        block[0] = 1

        // Process the first block and get the max magnitude of the output.
        do {
            var blockSpan = block.mutableSpan
            process(&blockSpan, renderQuantumSize)
        }
        // An AudioFloatArray starts on a 16-byte boundary: alignment 0.
        magnitudes[0] = VectorMathPlatform.maximumMagnitude(block.span, 0)

        // Process the rest of the signal, getting the max magnitude of the
        // output for each block.
        for k in 1..<numberOfBlocks {
            do {
                var blockSpan = block.mutableSpan
                blockSpan.update(repeating: 0)
                process(&blockSpan, renderQuantumSize)
            }
            magnitudes[k] = VectorMathPlatform.maximumMagnitude(block.span, 0)
        }

        // Done computing the impulse response; reset the state so the actual node
        // starts in the expected initial state.
        reset()

        // Find the last block with amplitude greater than the threshold.
        let index = magnitudes.lastIndex { $0 > maxTailAmplitude } ?? numberOfBlocks - 1

        // The magnitude first become lower than the threshold at the next block.
        // Compute the corresponding time value value; that's the tail time.
        return Double((index + 1) * renderQuantumSize) / sampleRate
    }

    func frequencyResponse(
        _ frequencyHz: Span<Float>,
        _ magResponse: inout MutableSpan<Float>,
        _ phaseResponse: inout MutableSpan<Float>,
        _ nyquist: Double
    ) {
        // Evaluate the z-transform of the filter at the given normalized frequencies
        // from 0 to 1. (One corresponds to the Nyquist frequency.)
        //
        // The z-tranform of the filter is
        //
        // H(z) = sum(b[k]*z^(-k), k, 0, M) / sum(a[k]*z^(-k), k, 0, N);
        //
        // The desired frequency response is H(exp(j*omega)), where omega is in [0,
        // 1).
        //
        // Let P(x) = sum(c[k]*x^k, k, 0, P) be a polynomial of order P. Then each of
        // the sums in H(z) is equivalent to evaluating a polynomial at the point
        // 1/z.
        let feedforward = self.feedforward.span
        let feedback = self.feedback.span
        for k in 0..<frequencyHz.count {
            // Convert from frequency in Hz to normalized frequency (0 -> 1), with 1 equal to the Nyquist frequency.
            let frequency = Float(Double(frequencyHz[k]) / nyquist)

            if frequency < 0 || frequency > 1 {
                // Out-of-bounds frequencies should return NaN.
                magResponse[k] = Float.nan
                phaseResponse[k] = Float.nan
            } else {
                // zRecip = 1/z = exp(-j*frequency)
                let omega = -Double.pi * Double(frequency)
                let zRecip = ComplexDouble(cos(omega), sin(omega))

                let numerator = evaluatePolynomial(feedforward, zRecip, feedforward.count - 1)
                let denominator = evaluatePolynomial(feedback, zRecip, feedback.count - 1)
                let response = numerator / denominator
                magResponse[k] = Float(hypot(response.re, response.im))
                phaseResponse[k] = Float(atan2(response.im, response.re))
            }
        }
    }
}

// Determine if filter is stable based on the feedback coefficients.
// We compute the reflection coefficients for the filter. If, at any
// point, the magnitude of the reflection coefficient is greater than
// or equal to 1, the filter is declared unstable.
//
// Let A(z) be the feedback polynomial given by
//   A[n](z) = 1 + a[1]/z + a[2]/z^2 + ... + a[n]/z^n
//
// The first reflection coefficient k[n] = a[n]. Then, recursively compute
//
//   A[n-1](z) = (A[n](z) - k[n]*A[n](1/z)/z^n)/(1-k[n]^2);
//
// stopping at A[1](z). If at any point |k[n]| >= 1, the filter is unstable.
@_expose(Cxx)
public func iirIsFilterStable(_ feedback: AudioDSPSpanConstDouble) -> Bool {
    // Safety: the caller owns this buffer for the call and nothing else writes it, as the top of the file says.
    let feedbackSpan = unsafe Span<Double>(_unsafeCxxSpan: feedback)
    // Make a copy of the feedback coefficients
    var coefficients = copyOf(feedbackSpan)
    let order = coefficients.count - 1

    // If necessary, normalize filter coefficients so that constant term is 1.
    if coefficients[0] != 1 {
        for m in stride(from: 1, through: order, by: 1) {
            coefficients[m] /= coefficients[0]
        }
        coefficients[0] = 1
    }

    // Begin recursion, using a work array to hold intermediate results.
    var work = [Double](repeating: 0, count: order + 1)
    for n in stride(from: order, through: 1, by: -1) {
        let k = coefficients[n]

        if abs(k) >= 1 {
            return false
        }

        // Note that A[n](1/z)/z^n is basically the coefficients of A[n] in reverse order.
        let factor = Double(1).addingContractedProduct(-k, k)
        for m in 0...n {
            work[m] = coefficients[m].addingContractedProduct(-k, coefficients[n - m]) / factor
        }
        swap(&coefficients, &work)
    }

    return true
}

// IIRFilter::maxOrder; IIRFilterNode.cpp static_asserts they match.
private let iirMaximumOrder = 20

/// IIRFilterNode::create()'s checks of the coefficient arrays, in this order: each length, then that the
/// feedforward has a non-zero value and the feedback does not start with zero.
@_expose(Cxx)
public func iirCheckCoefficients(
    _ feedforward: AudioDSPSpanConstDouble,
    _ feedback: AudioDSPSpanConstDouble
) -> WebCore.AudioNodeExceptionOrVoid {
    // Safety: the caller owns this buffer for the call and nothing else writes it, as the top of the file says.
    let feedforwardSpan = unsafe Span<Double>(_unsafeCxxSpan: feedforward)
    // Safety: the caller owns this buffer for the call and nothing else writes it, as the top of the file says.
    let feedbackSpan = unsafe Span<Double>(_unsafeCxxSpan: feedback)

    guard feedforwardSpan.count != 0 && feedforwardSpan.count <= iirMaximumOrder else {
        return audioNodeException(.NotSupportedError, "feedforward array must have a length between 1 and 20")
    }

    let hasNonZeroValue = feedforwardSpan.indices.contains { feedforwardSpan[$0] != 0 }
    guard hasNonZeroValue else {
        return audioNodeException(.InvalidStateError, "feedforward array must contain a non-zero value")
    }

    guard feedbackSpan.count != 0 && feedbackSpan.count <= iirMaximumOrder else {
        return audioNodeException(.NotSupportedError, "feedback array must have a length between 1 and 20")
    }

    guard feedbackSpan[0] != 0 else {
        return audioNodeException(.InvalidStateError, "first value of feedback array cannot be zero")
    }

    return WebCore.AudioNodeExceptionOrVoid()
}

/// The check of getFrequencyResponse() that the magnitude and phase arrays have the frequency array's length.
func checkFrequencyResponseLengths(
    _ frequencyLength: Int,
    _ magnitudeLength: Int,
    _ phaseLength: Int,
    _ message: Swift.String
) -> WebCore.AudioNodeExceptionOrVoid {
    guard magnitudeLength == frequencyLength && phaseLength == frequencyLength else {
        return audioNodeException(.InvalidAccessError, message)
    }
    return WebCore.AudioNodeExceptionOrVoid()
}

extension WebCore.IIRFilterNode {
    /// IIRFilterNode::getFrequencyResponse()'s check that the three arrays have the same length.
    @cxx
    @implementation
    public static func checkResponseLengths(
        _ frequencyLength: Int,
        _ magnitudeLength: Int,
        _ phaseLength: Int
    ) -> WebCore.AudioNodeExceptionOrVoid {
        checkFrequencyResponseLengths(frequencyLength, magnitudeLength, phaseLength, "Arrays must have the same length")
    }
}
