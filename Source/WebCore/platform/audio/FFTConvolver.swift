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

@_expose(!Cxx)
struct FFTConvolver {
    private var frame: FFTFrame

    // Buffer input until we get fftSize / 2 samples then do an FFT
    private var readWriteIndex = 0
    private var inputBuffer: [Float] // 2nd half of buffer is always zeroed

    // Stores output which we read a little at a time
    private var outputBuffer: [Float]

    // Saves the 2nd half of the FFT buffer, so we can do an overlap-add with the 1st half of the next one
    private var lastOverlapBuffer: [Float]

    // fftSize must be a power of two
    init(fftSize: Int) {
        frame = FFTFrame(fftSize: fftSize)
        inputBuffer = [Float](repeating: 0, count: fftSize)
        outputBuffer = [Float](repeating: 0, count: fftSize)
        lastOverlapBuffer = [Float](repeating: 0, count: fftSize / 2)
    }

    var fftSize: Int { frame.fftSize }

    // For now, with multiple calls to process(), source.count MUST add up EXACTLY to fftSize / 2
    //
    // FIXME: Later, we can do more sophisticated buffering to relax this requirement...
    //
    // The input to output latency is equal to fftSize / 2
    mutating func process(_ fftKernel: borrowing FFTFrame, _ source: Span<Float>, _ destination: inout MutableSpan<Float>) {
        process(fftKernel.realData.span, fftKernel.imagData.span, source, &destination)
    }

    mutating func process(
        _ kernelReal: Span<Float>,
        _ kernelImag: Span<Float>,
        _ source: Span<Float>,
        _ destination: inout MutableSpan<Float>,
        destinationOffset: Int = 0
    ) {
        let halfSize = fftSize / 2

        // source.count must be an exact multiple of halfSize,
        // or halfSize is a multiple of source.count when halfSize > source.count.
        let isGood = halfSize % source.count == 0 || source.count % halfSize == 0
        guard isGood else {
            assertionFailure()
            return
        }

        let numberOfDivisions = halfSize <= source.count ? source.count / halfSize : 1
        let divisionSize = numberOfDivisions == 1 ? source.count : halfSize

        for division in 0..<numberOfDivisions {
            let offset = division * divisionSize

            // Sanity check
            let isCopyGood1 = readWriteIndex + divisionSize <= inputBuffer.count
            guard isCopyGood1 else {
                assertionFailure()
                return
            }

            // Copy samples to input buffer (note contraint above!)
            do {
                var input = inputBuffer.mutableSpan
                copySpan(from: source, at: offset, to: &input, at: readWriteIndex, count: divisionSize)
            }

            // Sanity check
            let isCopyGood2 = readWriteIndex + divisionSize <= outputBuffer.count
            guard isCopyGood2 else {
                assertionFailure()
                return
            }

            // Copy samples from output buffer
            do {
                let output = outputBuffer.span
                copySpan(from: output, at: readWriteIndex, to: &destination, at: destinationOffset + offset, count: divisionSize)
            }
            readWriteIndex += divisionSize

            // Check if it's time to perform the next FFT
            if readWriteIndex == halfSize {
                performFFT(kernelReal, kernelImag)
            }
        }
    }

    private mutating func performFFT(_ kernelReal: Span<Float>, _ kernelImag: Span<Float>) {
        let halfSize = fftSize / 2

        // The input buffer is now filled (get frequency-domain version)
        frame.doFFT(inputBuffer.span)
        frame.multiply(kernelReal, kernelImag)
        var output = outputBuffer.mutableSpan
        frame.doInverseFFT(&output)

        // Overlap-add 1st half from previous time
        VectorMathPlatform.add(nil, halfSize, lastOverlapBuffer.span, halfSize, &output)

        // Finally, save 2nd half of result
        let isCopyGood3 = output.count == 2 * halfSize && lastOverlapBuffer.count == halfSize
        guard isCopyGood3 else {
            assertionFailure()
            return
        }

        var lastOverlap = lastOverlapBuffer.mutableSpan
        copySpan(from: output.span, at: halfSize, to: &lastOverlap, at: 0, count: halfSize)

        // Reset index back to start for next time
        readWriteIndex = 0
    }

    mutating func reset() {
        var lastOverlap = lastOverlapBuffer.mutableSpan
        lastOverlap.update(repeating: 0)
        readWriteIndex = 0
    }
}
