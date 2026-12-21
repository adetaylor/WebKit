// Copyright 2017 The Chromium Authors. All rights reserved.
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

/// The frame counts and indices of a PushPullFIFO, whose bus holds the frames.
@_expose(Cxx)
public struct PushPullFIFOKernel {
    // The size of the FIFO.
    fileprivate let fifoLength: Int

    // The number of frames in the FIFO actually available for pulling.
    fileprivate var framesAvailable = 0

    fileprivate var indexRead = 0
    fileprivate var indexWrite = 0

    fileprivate init(fifoLength: Int) {
        self.fifoLength = fifoLength
    }
}

/// Creates the state of an empty FIFO of fifoLength frames.
@_expose(Cxx)
public func makePushPullFIFOKernel(_ fifoLength: UInt) -> PushPullFIFOKernel {
    PushPullFIFOKernel(fifoLength: Int(fifoLength))
}

/// Pushes the frames of inputBus into the FIFO's bus at the write index, wrapping around the end of the FIFO.
///
/// The size of the push is the length of inputBus.
@_expose(Cxx)
public func pushPullFIFOPush(
    _ kernel: inout PushPullFIFOKernel,
    _ fifoBus: WebCore.AudioBus,
    _ inputBus: WebCore.AudioBus
) {
    let inputBusLength = inputBus.length()
    assert(inputBusLength <= kernel.fifoLength)
    assert(kernel.indexWrite < kernel.fifoLength)
    let indexWrite = kernel.indexWrite
    let remainder = kernel.fifoLength - indexWrite

    for i in 0..<Int(fifoBus.numberOfChannels()) {
        inputBus.withChannel(i, writingTo: fifoBus, channel: i) { input, fifo in
            if remainder >= inputBusLength {
                // The remainder is big enough for the input data.
                copySpan(from: input, at: 0, to: &fifo, at: indexWrite, count: input.count)
            } else {
                // The input data overflows the remainder size. Wrap around the index.
                copySpan(from: input, at: 0, to: &fifo, at: indexWrite, count: remainder)
                copySpan(from: input, at: remainder, to: &fifo, at: 0, count: input.count - remainder)
            }
        }
    }

    didPush(&kernel, inputBusLength)
}

// Moves the indices past a push of inputBusLength frames, once each channel is copied.
private func didPush(_ kernel: inout PushPullFIFOKernel, _ inputBusLength: Int) {
    // Update the write index; wrap it around if necessary.
    // Cannot overflow: the index is below the FIFO's length and the push is a bus's length, both allocated.
    kernel.indexWrite = (kernel.indexWrite &+ inputBusLength) % kernel.fifoLength

    // In case of overflow, move the |indexRead| to the updated |indexWrite| to
    // avoid reading overwritten frames by the next pull.
    if inputBusLength > kernel.fifoLength - kernel.framesAvailable {
        kernel.indexRead = kernel.indexWrite
    }

    // Update the number of frames available in FIFO.
    // Cannot overflow: the frames available are at most the FIFO's length, and the push is a bus's length.
    kernel.framesAvailable = min(kernel.framesAvailable &+ inputBusLength, kernel.fifoLength)
    assert((kernel.indexRead + kernel.framesAvailable) % kernel.fifoLength == kernel.indexWrite)
}

/// Pulls framesRequested frames of the FIFO's bus into outputBus, filling what the FIFO lacks with silence, and returns
/// how many frames it lacked after the pull.
@_expose(Cxx)
public func pushPullFIFOPull(
    _ kernel: inout PushPullFIFOKernel,
    _ fifoBus: WebCore.AudioBus,
    _ outputBus: WebCore.AudioBus,
    _ framesRequested: UInt
) -> UInt {
    let framesRequested = Int(framesRequested)
    assert(framesRequested <= outputBus.length())
    assert(framesRequested <= kernel.fifoLength)
    assert(kernel.indexRead < kernel.fifoLength)

    let indexRead = kernel.indexRead
    let remainder = kernel.fifoLength - indexRead
    let framesToFill = min(kernel.framesAvailable, framesRequested)

    for i in 0..<Int(fifoBus.numberOfChannels()) {
        fifoBus.withChannel(i, writingTo: outputBus, channel: i) { fifoBusChannel, outputBusChannel in
            // Fill up the output bus with the available frames first.
            if remainder >= framesToFill {
                // The remainder is big enough for the frames to pull.
                copySpan(from: fifoBusChannel, at: indexRead, to: &outputBusChannel, at: 0, count: framesToFill)
            } else {
                // The frames to pull is bigger than the remainder size.
                // Wrap around the index.
                copySpan(from: fifoBusChannel, at: indexRead, to: &outputBusChannel, at: 0, count: remainder)
                copySpan(
                    from: fifoBusChannel,
                    at: 0,
                    to: &outputBusChannel,
                    at: remainder,
                    count: framesToFill - remainder
                )
            }

            // The frames available was not enough to fulfill the requested frames. Fill
            // the rest of the channel with silence.
            if framesRequested > framesToFill {
                zeroSpan(&outputBusChannel, at: framesToFill, count: framesRequested - framesToFill)
            }
        }
    }

    // Update the read index; wrap it around if necessary.
    // Cannot overflow: the index and the frames pulled are each at most the FIFO's length.
    kernel.indexRead = (indexRead &+ framesToFill) % kernel.fifoLength

    // In case of underflow, move the |indexWrite| to the updated |indexRead|.
    if framesRequested > framesToFill {
        kernel.indexWrite = kernel.indexRead
    }

    // Update the number of frames in FIFO.
    kernel.framesAvailable -= framesToFill
    assert((kernel.indexRead + kernel.framesAvailable) % kernel.fifoLength == kernel.indexWrite)

    // |framesRequested > framesAvailable| means the frames in FIFO is not
    // enough to fulfill the requested frames from the audio device.
    return UInt(framesRequested > kernel.framesAvailable ? framesRequested - kernel.framesAvailable : 0)
}

/// Empties the FIFO's indices; the caller zeroes its bus.
@_expose(Cxx)
public func pushPullFIFOReset(_ kernel: inout PushPullFIFOKernel) {
    kernel.framesAvailable = 0
    kernel.indexRead = 0
    kernel.indexWrite = 0
}

/// The number of frames in the FIFO actually available for pulling.
@_expose(Cxx)
public func pushPullFIFOFramesAvailable(_ kernel: borrowing PushPullFIFOKernel) -> UInt {
    UInt(kernel.framesAvailable)
}
