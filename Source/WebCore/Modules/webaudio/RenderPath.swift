// Copyright (C) 2010 Google Inc. All rights reserved.
// Copyright (C) 2020-2021 Apple Inc. All rights reserved.
// Copyright (C) 2022 Apple Inc. All rights reserved.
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

// FIXME: (rdar://192678485) Swift reaches the uniquely owned AudioNodeOutput only through unsafe pointers, so
// AudioNodeOutput::pull is pullRenderingOutput, over the input's rendering output members.
//
// FIXME: (rdar://191135319) Swift retains a reference it holds across a second C++ call, so state comes by value.

internal import WebCore_Private.Core.AudioBus
internal import WebCore_Private.Core.AudioNode
internal import WebCore_Private.Core.AudioNodeInput
internal import WebCore_Private.Core.AudioNodeOutput
internal import WebCore_Private.Core.BaseAudioContext

extension WebCore.AudioNode {
    /// This method ensures that the AudioNode will only process once per rendering time quantum even if it's called repeatedly.
    @cxx
    @implementation
    public func processIfNecessary(_ framesToProcess: Int) {
        assert(context().isAudioThread())

        guard isInitialized() else { return }

        // Ensure that we only process once per rendering quantum.
        // This handles the "fanout" problem where an output is connected to multiple inputs.
        // The first time we're called during this time slice we process, but after that we don't want to re-process,
        // instead our output(s) will already have the results cached in their bus;
        let time = contextTime()
        if unsafe lastProcessingTime() != time.currentTime { // U5(audio thread): render quantum's processIfNecessary
            // important to first update this time because of feedback loops in the rendering graph
            unsafe setLastProcessingTime(time.currentTime) // U5(audio thread): render quantum's processIfNecessary

            if numberOfInputs() != 0 {
                unsafe dispatchPullInputs(framesToProcess) // U5(audio thread): render quantum's processIfNecessary
            }

            let silentInputs = inputsAreSilent()
            if !silentInputs {
                let lastNonSilentTime = Double(time.currentSampleFrame &+ framesToProcess) / Double(time.sampleRate)
                unsafe setLastNonSilentTime(lastNonSilentTime) // U5(audio thread): render quantum's processIfNecessary
            }

            if unsafe silentInputs && dispatchPropagatesSilence() { // U5(audio thread): render quantum's processIfNecessary
                silenceOutputs()
                // AudioParams still need to be processed so that the value can be updated
                // if there are automations or so that the upstream nodes get pulled if
                // any are connected to the AudioParam.
                unsafe processOnlyAudioParams(framesToProcess) // U5(audio thread): render quantum's processIfNecessary
            } else {
                unsafe process(framesToProcess) // U5(audio thread): render quantum's processIfNecessary
            }
        }
    }

    /// Processes all of the AudioNodes connected to our inputs.
    @cxx
    @implementation
    public func pullInputs(_ framesToProcess: Int) {
        assert(context().isAudioThread())

        for i in 0..<numberOfInputs() {
            let state = unsafe inputAt(i).renderState() // U5(audio thread): render quantum's pullInputs
            pullRenderingConnections(of: { inputAt(i) }, state, nil, framesToProcess)
        }
    }

    @inline(always)
    private func inputsAreSilent() -> Bool {
        for i in 0..<numberOfInputs() where unsafe !inputBus(i).isSilent() { // U5(audio thread): render quantum's processIfNecessary
            return false
        }
        return true
    }

    @inline(always)
    private func silenceOutputs() {
        for i in 0..<numberOfOutputs() {
            unsafe outputBus(i).zero() // U5(audio thread): render quantum's processIfNecessary
        }
    }
}

extension WebCore.AudioNodeInput {
    /// AudioNodeInput::pullConnections(): renders the input's connections, in place into `inPlaceBus` when there is one
    /// connection, else summed into the internal summing bus.
    @cxx
    @implementation
    public func pullConnections(_ state: WebCore.AudioNodeInputRenderState, _ inPlaceBus: WebCore.AudioBus?, _ framesToProcess: Int) {
        pullRenderingConnections(of: { self }, state, inPlaceBus, framesToProcess)
    }
}

@inline(always)
private func pullRenderingConnections(
    of input: () -> WebCore.AudioNodeInput,
    _ state: WebCore.AudioNodeInputRenderState,
    _ inPlaceBus: WebCore.AudioBus?,
    _ framesToProcess: Int
) {
    // Handle single connection case.
    if state.numberOfRenderingConnections == 1 && state.channelCountMode == .Max {
        // The output will optimize processing using inPlaceBus if it's able.
        unsafe input().pullRenderingOutput(0, inPlaceBus, framesToProcess) // U5(audio thread): render quantum's pull
        return
    }

    // At least, generate silence if we're not connected to anything.
    // FIXME: if we wanted to get fancy, we could propagate a 'silent hint' here to optimize the downstream graph processing.
    // Handle multiple connections case.
    unsafe input().zeroInternalSummingBus() // U5(audio thread): render quantum's pull

    for i in 0..<state.numberOfRenderingConnections {
        // Render audio from this output.
        unsafe input().pullRenderingOutput(i, nil, framesToProcess) // U5(audio thread): render quantum's pull

        // Sum, with unity-gain.
        unsafe input().sumRenderingOutput(i, state.channelInterpretation) // U5(audio thread): render quantum's pull
    }
}

extension WebCore {
    /// AudioDestinationNode::renderQuantum()'s rendering: pulls the graph into `destinationBus`, then processes the
    /// automatic pull nodes.
    @cxx
    @implementation
    public static func audioDestinationRender(
        _ destination: WebCore.AudioNode,
        _ destinationBus: WebCore.AudioBus,
        _ framesToProcess: Int
    ) {
        // This will cause the node(s) connected to us to process, which in turn will pull on their input(s),
        // all the way backwards through the rendering graph.
        let state = unsafe destination.inputAt(0).renderState() // U5(audio thread): the render callback
        pullRenderingConnections(of: { destination.inputAt(0) }, state, destinationBus, framesToProcess)

        if unsafe !WebCore.isSameAudioBus(destination.inputRenderedBus(0, state), destinationBus) { // U5(audio thread): the render callback
            // in-place processing was not possible - so copy
            unsafe destinationBus.copyFrom(destination.inputRenderedBus(0, state), .Speakers) // U5(audio thread): the render callback
        }

        // Process nodes which need a little extra help because they are not connected to anything, but still need to process.
        unsafe destination.context().processAutomaticPullNodes(framesToProcess) // U5(audio thread): the render callback
    }
}
