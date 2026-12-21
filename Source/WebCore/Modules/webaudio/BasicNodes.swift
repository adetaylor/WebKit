// Copyright (C) 2010 Google Inc. All rights reserved.
// Copyright (C) 2010-2014 Google Inc. All rights reserved.
// Copyright 2014 The Chromium Authors. All rights reserved.
// Copyright (C) 2020 Apple Inc. All rights reserved.
// Copyright (C) 2016-2020 Apple Inc. All rights reserved.
// Copyright (C) 2011 Google Inc. All rights reserved.
// Copyright (C) 2012, Intel Corporation. All rights reserved.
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
//
// Copyright (C) 2010 Google Inc. All rights reserved.
// Copyright (C) 2020 Apple Inc. All rights reserved.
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

internal import WebCore_Private.Core.AnalyserNode
internal import WebCore_Private.Core.AudioBasicInspectorNode
internal import WebCore_Private.Core.AudioBasicProcessorNode
internal import WebCore_Private.Core.AudioBuffer
internal import WebCore_Private.Core.AudioBus
internal import WebCore_Private.Core.AudioNode
internal import WebCore_Private.Core.AudioNodeInput
internal import WebCore_Private.Core.AudioParam
internal import WebCore_Private.Core.AudioProcessingEvent
internal import WebCore_Private.Core.AudioWorkletNode
internal import WebCore_Private.Core.BaseAudioContext
internal import WebCore_Private.Core.ChannelMergerNode
internal import WebCore_Private.Core.ChannelSplitterNode
internal import WebCore_Private.Core.DelayNode
internal import WebCore_Private.Core.DynamicsCompressorNode
internal import WebCore_Private.Core.Event
internal import WebCore_Private.Core.Exception
internal import WebCore_Private.Core.ExceptionCode
internal import WebCore_Private.Core.GainNode
internal import WebCore_Private.Core.PannerNode
internal import WebCore_Private.Core.ScriptProcessorNode
internal import WebCore_Private.Core.StereoPannerNode
internal import wtf.Core.text.WTFString

// AudioChannel::copyFrom(): copies one channel of source into one channel of destination, or zeroes the destination
// channel when the source is silent or shorter, which is asserted never to happen.
//
// Inlined, so the caller holds each bus once: a call would take a retain pair on each bus for every channel.
@inline(always)
private func copyChannel(
    _ source: WebCore.AudioBus,
    _ sourceChannel: UInt32,
    into destination: WebCore.AudioBus,
    _ destinationChannel: UInt32
) {
    if source.isSameBus(destination) && sourceChannel == destinationChannel {
        // A node rendering into the bus it reads, as one connected to itself does: the copy changes nothing.
        return
    }

    let isSafe = source.withChannel(Int(sourceChannel)) { sourceSamples in
        destination.withChannel(Int(destinationChannel)) { sourceSamples.count >= $0.count }
    }
    assert(isSafe)
    if !isSafe || source.channelIsSilent(sourceChannel) {
        destination.zeroChannel(destinationChannel)
        return
    }

    source.withChannel(Int(sourceChannel), writingTo: destination, channel: Int(destinationChannel)) { samples, output in
        copySpan(from: samples, at: 0, to: &output, at: 0, count: output.count)
    }
}

// DelayNode's largest maxDelayTime, exclusive, in seconds.
private let maximumAllowedDelayTime: Double = 180

extension WebCore.DelayNode {
    /// DelayNode::create()'s checks of maxDelayTime: positive, and less than 180 seconds, which NaN is not.
    @cxx
    @implementation
    public static func checkMaxDelayTime(_ maxDelayTime: Double) -> WebCore.AudioNodeExceptionOrVoid {
        if maxDelayTime <= 0 {
            return audioNodeException(.NotSupportedError, "maxDelayTime should be a positive value")
        }

        if maxDelayTime >= maximumAllowedDelayTime || maxDelayTime.isNaN {
            // The limit, 180.0, in the shortest form of the double, as the WPT expectation
            // delaynode-maxdelaylimit-expected.txt records.
            return audioNodeException(.NotSupportedError, "maxDelayTime should be less than 180")
        }

        return WebCore.AudioNodeExceptionOrVoid()
    }
}

extension WebCore.AudioBasicProcessorNode {
    /// AudioBasicProcessorNode::pullInputs().
    ///
    /// Nice optimization in the very common case allowing for "in-place" processing
    @cxx
    @implementation
    public override func pullInputs(_ framesToProcess: Int) {
        // Render input stream - suggest to the input to render directly into output bus for in-place processing in process() if possible.
        unsafe _ = inputAt(0).pull(outputBus(0), framesToProcess) // U5(audio thread): render quantum's pullInputs
    }

    /// AudioBasicProcessorNode::initialize(): initializes the processor, then the node.
    @cxx
    @implementation
    public override func initialize() {
        if isInitialized() {
            return
        }

        unsafe setProcessorInitialized(true) // U5(graph lock): held, or no rendering thread yet
        audioNodeInitialize(self)
    }

    /// AudioBasicProcessorNode::uninitialize(): uninitializes the processor, then the node.
    @cxx
    @implementation
    public override func uninitialize() {
        if !isInitialized() {
            return
        }

        unsafe setProcessorInitialized(false) // U5(graph lock): held by checkNumberOfChannelsForInput
        audioNodeUninitialize(self)
    }

    /// AudioBasicProcessorNode::requiresTailProcessing(): always, as the processor's tail time may be anything.
    @cxx
    @implementation
    public override func requiresTailProcessing() -> Bool {
        true
    }
}

extension WebCore.AudioBasicInspectorNode {
    /// AudioBasicInspectorNode::pullInputs().
    ///
    /// We override pullInputs() as an optimization allowing this node to take advantage of in-place processing,
    /// where the input is simply passed through unprocessed to the output.
    @cxx
    @implementation
    public override func pullInputs(_ framesToProcess: Int) {
        // Render input stream - try to render directly into output bus for pass-through processing where process() doesn't need to do anything...
        unsafe _ = inputAt(0).pull(numberOfOutputs() > 0 ? outputBus(0) : nil, framesToProcess) // U5(audio thread): pullInputs
    }
}

/// Puts the node on the context's automatic pull list, or takes it off, with the graph lock held.
private func setAutomaticPull(of node: WebCore.AudioNode, _ pull: Bool) {
    let context = node.context()
    precondition(context.isGraphOwner())
    if pull {
        unsafe context.addAutomaticPullNode(node) // U5(graph lock): asserted above
    } else {
        unsafe context.removeAutomaticPullNode(node) // U5(graph lock): asserted above
    }
}

extension WebCore.AudioBasicInspectorNode {
    /// AudioBasicInspectorNode::checkNumberOfChannelsForInput().
    @cxx
    @implementation
    public override func checkNumberOfChannelsForInput(_ input: WebCore.AudioNodeInput?) {
        let context = context()
        precondition(context.isAudioThread() && context.isGraphOwner())

        guard let input, let firstInput = self.input(0), WebCore.isSameAudioNodeInput(input, firstInput) else {
            assertionFailure("checkNumberOfChannelsForInput with an input other than the node's")
            return
        }

        if let output = output(0) {
            let numberOfChannels = unsafe input.numberOfChannels() // U5(graph lock): asserted above, on the audio thread
            if unsafe numberOfChannels != output.numberOfChannels() { // U5(graph lock): asserted above, on the audio thread
                // This will propagate the channel count to any nodes connected further downstream in the graph.
                unsafe output.setNumberOfChannels(numberOfChannels) // U5(graph lock): asserted above, on the audio thread
            }
        }

        checkNumberOfChannelsForInputOnBase(self, input)
        updateNodePullStatus(self)
    }

    /// AudioBasicInspectorNode::updatePullStatus().
    @cxx
    @implementation
    public override func updatePullStatus() {
        precondition(context().isGraphOwner())

        if isOutputConnected() {
            // When an AudioBasicInspectorNode is connected to a downstream node, it will get pulled by the
            // downstream node, thus remove it from the context's automatic pull list.
            if needAutomaticPull() {
                pullAutomatically(false)
            }
        } else {
            let hasInput = renderingConnectionCount() != 0
            if hasInput && !needAutomaticPull() {
                // When an AudioBasicInspectorNode is not connected to any downstream node while still connected from
                // upstream node(s), add it to the context's automatic pull list.
                pullAutomatically(true)
            } else if !hasInput && needAutomaticPull() {
                // The AudioBasicInspectorNode is connected to nothing and is not an AnalyserNode, remove it from the
                // context's automatic pull list. AnalyserNode's need to be pulled even with no inputs so that the
                // internal state gets updated to hold the right time and FFT data.
                pullAutomatically(false)
            }
        }
    }

    /// Adds the node to the context's automatic pull list, or takes it off, and records which, with the graph lock held.
    fileprivate func pullAutomatically(_ pull: Bool) {
        setAutomaticPull(of: self, pull)
        setNeedAutomaticPull(pull)
    }

    /// The number of connections the input renders from, with the graph lock held.
    fileprivate func renderingConnectionCount() -> UInt32 {
        precondition(context().isGraphOwner())
        return unsafe inputAt(0).numberOfRenderingConnections() // U5(graph lock): asserted above
    }
}

extension WebCore.AnalyserNode {
    /// AnalyserNode::updatePullStatus().
    @cxx
    @implementation
    public override func updatePullStatus() {
        precondition(context().isGraphOwner())

        if isOutputConnected() {
            // When an AudioBasicInspectorNode is connected to a downstream node, it
            // will get pulled by the downstream node, thus remove it from the context's
            // automatic pull list.
            if needAutomaticPull() {
                pullAutomatically(false)
            }
        } else if renderingConnectionCount() != 0 && !needAutomaticPull() {
            // When an AnalyserNode is not connected to any downstream node
            // while still connected from upstream node(s), add it to the context's
            // automatic pull list.
            //
            // But don't remove the AnalyserNode if there are no inputs
            // connected to the node. The node needs to be pulled so that the
            // internal state is updated with the correct input signal (of
            // zeroes).
            pullAutomatically(true)
        }
    }

    /// AnalyserNode::requiresTailProcessing().
    @cxx
    @implementation
    public override func requiresTailProcessing() -> Bool {
        // Tail time is always non-zero so tail processing is required.
        true
    }

    /// AnalyserNode::propagatesSilence().
    @cxx
    @implementation
    public override func propagatesSilence() -> Bool {
        // An AnalyserNode does actually propogate silence, but to get the
        // time and FFT data updated correctly, process() needs to be
        // called even if all the inputs are silent.
        false
    }
}

extension WebCore.GainNode {
    /// GainNode::process().
    @cxx
    @implementation
    public override func process(_ framesToProcess: Int) {
        // FIXME: for some cases there is a nice optimization to avoid processing here, and let the gain change
        // happen in the summing junction input of the AudioNode we're connected to.
        // Then we can avoid all of the following:

        let destination = unsafe outputBus(0) // U5(audio thread): the render quantum's process
        if !isInitialized() || !(unsafe inputAt(0).isConnected()) { // U5(audio thread): the render quantum's process
            destination.zero()
            return
        }

        let source = unsafe inputBus(0) // U5(audio thread): the render quantum's process
        if hasARateSampleAccurateGain() {
            // Apply sample-accurate gain scaling for precise envelopes, grain windows, etc.
            var values = RenderQuantumValues(repeating: 0)
            assert(framesToProcess <= values.count)
            if framesToProcess <= values.count {
                do {
                    var valuesSpan = values.mutableSpan
                    gainParam().calculateSampleAccurateValues(&valuesSpan, framesToProcess)
                }
                destination.copyWithSampleAccurateGainValuesFrom(source, gains: values.span, framesToProcess)
            }
            return
        }

        // Apply the gain with de-zippering into the output bus.
        let gainValue = gainValueForQuantum()
        if gainValue == 0 {
            // If the gain is 0 just zero the bus.
            destination.zero()
        } else {
            destination.copyWithGainFrom(source, gainValue)
        }
    }

    /// GainNode::processOnlyAudioParams(): runs the gain's timeline for a render quantum the node does not render.
    @cxx
    @implementation
    public override func processOnlyAudioParams(_ framesToProcess: Int) {
        assert(framesToProcess <= WebCore.AudioUtilities.renderQuantumSize)
        var values = RenderQuantumValues(repeating: 0)
        var valuesSpan = values.mutableSpan
        gainParam().calculateSampleAccurateValues(&valuesSpan, framesToProcess)
    }

    /// GainNode::checkNumberOfChannelsForInput().
    ///
    /// FIXME: this can go away when we do mixing with gain directly in summing junction of AudioNodeInput
    ///
    /// As soon as we know the channel count of our input, we can lazily initialize.
    /// Sometimes this may be called more than once with different channel counts, in which case we must safely
    /// uninitialize and then re-initialize with the new channel count.
    @cxx
    @implementation
    public override func checkNumberOfChannelsForInput(_ input: WebCore.AudioNodeInput?) {
        let context = context()
        precondition(context.isAudioThread() && context.isGraphOwner())

        guard let input, let firstInput = self.input(0), WebCore.isSameAudioNodeInput(input, firstInput), let output = output(0) else {
            assertionFailure("checkNumberOfChannelsForInput with an input other than the node's")
            return
        }

        let (numberOfChannels, outputChannels) =
            unsafe (input.numberOfChannels(), output.numberOfChannels()) // U5(graph lock): asserted above
        if isInitialized() && numberOfChannels != outputChannels {
            // We're already initialized but the channel count has changed.
            audioNodeUninitialize(self)
        }

        if !isInitialized() {
            // This will propagate the channel count to any nodes connected further downstream in the graph.
            unsafe output.setNumberOfChannels(numberOfChannels) // U5(graph lock): asserted above, on the audio thread
            audioNodeInitialize(self)
        }

        checkNumberOfChannelsForInputOnBase(self, input)
    }

    // The getter is LIFETIME_BOUND to the node: the param is the node's for the node's lifetime, retained as it is read.
    fileprivate func gainParam() -> WebCore.AudioParam {
        unsafe gain()
    }
}

extension WebCore.StereoPannerNode {
    /// StereoPannerNode::process(): equal-power pans the input into the stereo output.
    ///
    /// Audio thread: the render quantum's process().
    ///
    /// The pan has one value per frame when it is a-rate and automated, and one for the quantum otherwise. An
    /// uninitialized or unconnected node outputs silence.
    @cxx
    @implementation
    public override func process(_ framesToProcess: Int) {
        let destination = unsafe outputBus(0) // U5(audio thread): the render quantum's process
        if !isInitialized() || !(unsafe inputAt(0).isConnected()) { // U5(audio thread): the render quantum's process
            destination.zero()
            return
        }

        let source = unsafe inputBus(0) // U5(audio thread): the render quantum's process
        let pan = panParam()
        if pan.hasSampleAccurateValues() && pan.automationRate() == .ARate {
            var values = RenderQuantumValues(repeating: 0)
            do {
                var valuesSpan = values.mutableSpan
                pan.calculateSampleAccurateValues(&valuesSpan, framesToProcess)
            }
            stereoPanWithSampleAccurateValues(source, destination, values.span.extracting(0..<framesToProcess))
            return
        }

        // The pan value is not sample-accurate or not a-rate. In this case, we have
        // a fixed pan value for the render and just need to incorporate any inputs to
        // the value, if any.
        let panValue = pan.hasSampleAccurateValues() ? pan.finalValue() : pan.value()
        stereoPanToTargetValue(source, destination, panValue, framesToProcess)
    }

    /// StereoPannerNode::processOnlyAudioParams(): runs the pan's timeline for a render quantum the node does not render.
    @cxx
    @implementation
    public override func processOnlyAudioParams(_ framesToProcess: Int) {
        assert(framesToProcess <= WebCore.AudioUtilities.renderQuantumSize)
        var values = RenderQuantumValues(repeating: 0)
        var valuesSpan = values.mutableSpan
        panParam().calculateSampleAccurateValues(&valuesSpan, framesToProcess)
    }

    // The getter is LIFETIME_BOUND to the node: the param is the node's for the node's lifetime, retained as it is read.
    fileprivate func panParam() -> WebCore.AudioParam {
        unsafe pan()
    }

    /// StereoPannerNode::setChannelCount(): at most two channels, then AudioNode's.
    @cxx
    @implementation
    public override func setChannelCount(_ channelCount: UInt32) -> WebCore.AudioNodeExceptionOrVoid {
        if channelCount > 2 {
            return audioNodeException(.NotSupportedError, "StereoPannerNode's channelCount cannot be greater than 2.")
        }

        return super.setChannelCount(channelCount)
    }

    /// StereoPannerNode::setChannelCountMode(): any mode but max, then AudioNode's.
    @cxx
    @implementation
    public override func setChannelCountMode(_ mode: WebCore.ChannelCountMode) -> WebCore.AudioNodeExceptionOrVoid {
        if mode == .Max {
            return audioNodeException(.NotSupportedError, "StereoPannerNode's channelCountMode cannot be max.")
        }

        return super.setChannelCountMode(mode)
    }
}

extension WebCore.DynamicsCompressorNode {
    /// DynamicsCompressorNode::processOnlyAudioParams(): runs each parameter's timeline for a render quantum the node does
    /// not render.
    @cxx
    @implementation
    public override func processOnlyAudioParams(_ framesToProcess: Int) {
        var values = RenderQuantumValues(repeating: 0)
        var valuesSpan = values.mutableSpan
        let (threshold, knee, ratio, attack, release) = params()
        threshold.calculateSampleAccurateValues(&valuesSpan, framesToProcess)
        knee.calculateSampleAccurateValues(&valuesSpan, framesToProcess)
        ratio.calculateSampleAccurateValues(&valuesSpan, framesToProcess)
        attack.calculateSampleAccurateValues(&valuesSpan, framesToProcess)
        release.calculateSampleAccurateValues(&valuesSpan, framesToProcess)
    }

    // The getters are LIFETIME_BOUND to the node: each param is the node's for the node's lifetime, retained as it is read.
    fileprivate func params() -> (WebCore.AudioParam, WebCore.AudioParam, WebCore.AudioParam, WebCore.AudioParam, WebCore.AudioParam) {
        unsafe (threshold(), knee(), ratio(), attack(), release())
    }

    /// DynamicsCompressorNode::requiresTailProcessing(): always, even if the tail time and latency might both be zero.
    @cxx
    @implementation
    public override func requiresTailProcessing() -> Bool {
        true
    }

    /// DynamicsCompressorNode::tailTime(): the time the reduction takes to approach 0 once the inputs go away.
    @cxx
    @implementation
    public override func tailTime() -> Double {
        compressorTailTime
    }

    /// DynamicsCompressorNode::setChannelCount(): at most two channels, then AudioNode's.
    @cxx
    @implementation
    public override func setChannelCount(_ count: UInt32) -> WebCore.AudioNodeExceptionOrVoid {
        if count > 2 {
            return audioNodeException(
                .NotSupportedError,
                "DynamicsCompressorNode's channel count cannot be greater than 2"
            )
        }

        return super.setChannelCount(count)
    }

    /// DynamicsCompressorNode::setChannelCountMode(): any mode but max, then AudioNode's.
    @cxx
    @implementation
    public override func setChannelCountMode(_ mode: WebCore.ChannelCountMode) -> WebCore.AudioNodeExceptionOrVoid {
        if mode == .Max {
            return audioNodeException(
                .NotSupportedError,
                "DynamicsCompressorNode's channel count mode cannot be set to 'max'"
            )
        }

        return super.setChannelCountMode(mode)
    }
}

/// DynamicsCompressorNode::process(): compresses the input into the output with the params' values for the quantum.
///
/// Then it keeps the compressor's reduction as the node's. Audio thread: the node's process() calls it in the render
/// quantum.
@_expose(Cxx)
public func dynamicsCompressorNodeProcess(
    _ state: inout CompressorNodeState,
    _ node: WebCore.DynamicsCompressorNode,
    _ framesToProcess: Int
) {
    let outputBus = unsafe node.outputBus(0) // U5(audio thread): the render quantum's process

    let values = node.finalParameterValues()

    state.setParameter(.threshold, values.threshold)
    state.setParameter(.knee, values.knee)
    state.setParameter(.ratio, values.ratio)
    state.setParameter(.attack, values.attack)
    state.setParameter(.release, values.release)

    // A render quantum fits in an unsigned.
    let frames = UInt32(truncatingIfNeeded: framesToProcess)
    state.process(unsafe node.inputBus(0), outputBus, frames) // U5(audio thread): the render quantum's process

    node.setReduction(state.reduction)
}

extension WebCore.PannerNode {
    /// PannerNode::setChannelCount(): at most two channels, then AudioNode's.
    @cxx
    @implementation
    public override func setChannelCount(_ channelCount: UInt32) -> WebCore.AudioNodeExceptionOrVoid {
        if channelCount > 2 {
            return audioNodeException(.NotSupportedError, "PannerNode's channelCount cannot be greater than 2")
        }

        return super.setChannelCount(channelCount)
    }

    /// PannerNode::setChannelCountMode(): any mode but max, then AudioNode's.
    @cxx
    @implementation
    public override func setChannelCountMode(_ mode: WebCore.ChannelCountMode) -> WebCore.AudioNodeExceptionOrVoid {
        if mode == .Max {
            return audioNodeException(.NotSupportedError, "PannerNode's channelCountMode cannot be max")
        }

        return super.setChannelCountMode(mode)
    }

    /// The check of PannerNode's refDistance, which the setter makes before it takes the process lock.
    static func checkRefDistance(_ refDistance: Double) -> WebCore.AudioNodeExceptionOrVoid {
        if refDistance < 0 {
            return audioNodeException(.RangeError, "refDistance cannot be set to a negative value")
        }
        return WebCore.AudioNodeExceptionOrVoid()
    }

    /// The check of PannerNode's maxDistance, which the setter makes before it takes the process lock.
    static func checkMaxDistance(_ maxDistance: Double) -> WebCore.AudioNodeExceptionOrVoid {
        if maxDistance <= 0 {
            return audioNodeException(.RangeError, "maxDistance cannot be set to a non-positive value")
        }
        return WebCore.AudioNodeExceptionOrVoid()
    }

    /// The check of PannerNode's rolloffFactor, which the setter makes before it takes the process lock.
    static func checkRolloffFactor(_ rolloffFactor: Double) -> WebCore.AudioNodeExceptionOrVoid {
        if rolloffFactor < 0 {
            return audioNodeException(.RangeError, "rolloffFactor cannot be set to a negative value")
        }
        return WebCore.AudioNodeExceptionOrVoid()
    }

    /// The check of PannerNode's coneOuterGain, which the setter makes before it takes the process lock.
    static func checkConeOuterGain(_ gain: Double) -> WebCore.AudioNodeExceptionOrVoid {
        if gain < 0 || gain > 1 {
            return audioNodeException(.InvalidStateError, "coneOuterGain must be in [0, 1]")
        }
        return WebCore.AudioNodeExceptionOrVoid()
    }
}

extension WebCore.ChannelMergerNode {
    /// ChannelMergerNode::process().
    @cxx
    @implementation
    public override func process(_ framesToProcess: Int) {
        let destination = unsafe outputBus(0) // U5(audio thread): the render quantum's process
        assert(framesToProcess == destination.length())
        assert(numberOfInputs() == destination.numberOfChannels())

        // Merge all the channels from all the inputs into one output.
        for i in 0..<numberOfInputs() {
            let input = inputAt(i)
            assert(unsafe input.numberOfChannels() == 1) // U5(audio thread): the render quantum's process
            if unsafe input.isConnected() { // U5(audio thread): the render quantum's process
                // The mixing rules will be applied so multiple channels are down-
                // mixed to mono (when the mixing rule is defined). Note that only
                // the first channel will be taken for the undefined input channel
                // layout.
                //
                // See:
                // http://webaudio.github.io/web-audio-api/#channel-up-mixing-and-down-mixing
                let source = unsafe inputBus(i) // U5(audio thread): the render quantum's process
                copyChannel(source, 0, into: destination, i)
            } else {
                // If input is unconnected, fill zeros in the channel.
                destination.zeroChannel(i)
            }
        }
    }

    /// ChannelMergerNode::setChannelCount(): the count stays 1.
    @cxx
    @implementation
    public override func setChannelCount(_ channelCount: UInt32) -> WebCore.AudioNodeExceptionOrVoid {
        if channelCount != 1 {
            return audioNodeException(.InvalidStateError, "Channel count cannot be changed from 1.")
        }

        return super.setChannelCount(channelCount)
    }

    /// ChannelMergerNode::setChannelCountMode(): the mode stays explicit.
    @cxx
    @implementation
    public override func setChannelCountMode(_ mode: WebCore.ChannelCountMode) -> WebCore.AudioNodeExceptionOrVoid {
        if mode != .Explicit {
            return audioNodeException(.InvalidStateError, "Channel count mode cannot be changed from explicit.")
        }

        return super.setChannelCountMode(mode)
    }
}

extension WebCore.ChannelSplitterNode {
    /// ChannelSplitterNode::process().
    @cxx
    @implementation
    public override func process(_ framesToProcess: Int) {
        let source = unsafe inputBus(0) // U5(audio thread): the render quantum's process
        assert(framesToProcess == source.length())

        let numberOfSourceChannels = source.numberOfChannels()

        for i in 0..<numberOfOutputs() {
            let destination = unsafe outputBus(i) // U5(audio thread): the render quantum's process

            if i < numberOfSourceChannels {
                // Split the channel out if it exists in the source.
                // It would be nice to avoid the copy and simply pass along pointers, but this becomes extremely difficult with fanout and fanin.
                copyChannel(source, i, into: destination, 0)
            } else if unsafe outputRenderingFanOutCount(i) > 0 { // U5(audio thread): the render quantum's process
                // Only bother zeroing out the destination if it's connected to anything
                destination.zero()
            }
        }
    }

    /// ChannelSplitterNode::setChannelCount(): the count stays the number of outputs.
    @cxx
    @implementation
    public override func setChannelCount(_ channelCount: UInt32) -> WebCore.AudioNodeExceptionOrVoid {
        if channelCount != numberOfOutputs() {
            return audioNodeException(.InvalidStateError, "Channel count must be set to number of outputs.")
        }

        return super.setChannelCount(channelCount)
    }

    /// ChannelSplitterNode::setChannelCountMode(): the mode stays explicit.
    @cxx
    @implementation
    public override func setChannelCountMode(_ mode: WebCore.ChannelCountMode) -> WebCore.AudioNodeExceptionOrVoid {
        if mode != .Explicit {
            return audioNodeException(.InvalidStateError, "Channel count mode cannot be changed from explicit.")
        }

        return super.setChannelCountMode(mode)
    }

    /// ChannelSplitterNode::setChannelInterpretation(): the interpretation stays discrete.
    @cxx
    @implementation
    public override func setChannelInterpretation(_ interpretation: WebCore.ChannelInterpretation) -> WebCore.AudioNodeExceptionOrVoid {
        if interpretation != .Discrete {
            return audioNodeException(.InvalidStateError, "Channel interpretation cannot be changed from discrete.")
        }

        return super.setChannelInterpretation(interpretation)
    }
}

extension WebCore.ScriptProcessorNode {
    /// ScriptProcessorNode::setChannelCount(), on the main thread: the count cannot change.
    @cxx
    @implementation
    public override func setChannelCount(_ channelCount: UInt32) -> WebCore.AudioNodeExceptionOrVoid {
        assert(WTF.isMainThread())

        if channelCount != self.channelCount() {
            return audioNodeException(.IndexSizeError, "ScriptProcessorNode's channelCount cannot be changed")
        }
        return WebCore.AudioNodeExceptionOrVoid()
    }

    /// ScriptProcessorNode::setChannelCountMode(), on the main thread: the mode cannot change.
    @cxx
    @implementation
    public override func setChannelCountMode(_ mode: WebCore.ChannelCountMode) -> WebCore.AudioNodeExceptionOrVoid {
        assert(WTF.isMainThread())

        if mode != channelCountMode() {
            return audioNodeException(
                .NotSupportedError,
                "ScriptProcessorNode's channelCountMode cannot be changed from 'explicit'"
            )
        }

        return WebCore.AudioNodeExceptionOrVoid()
    }

    /// ScriptProcessorNode::initialize(), on the main thread: creates the double buffers on both sides, which JavaScript
    /// reads and writes on the main thread.
    @cxx
    @implementation
    public override func initialize() {
        if isInitialized() {
            return
        }

        let sampleRate = context().sampleRate()

        // FIXME: Swift does not import ScriptProcessorNode::bufferCount, the arrays' size.
        let bufferCount = readCxxContainerInPlace(&m_inputBuffers) { Int($0.size()) }

        // We prevent detaching the AudioBuffers here since we pass those to JS and reuse them.
        for i in 0..<bufferCount {
            m_inputBuffers[i] =
                m_numberOfInputChannels != 0
                ? WebCore.AudioBuffer.create(m_numberOfInputChannels, bufferSize(), sampleRate, .Yes)
                : WebCore.ScriptProcessorRefPtrAudioBuffer()
            m_outputBuffers[i] =
                m_numberOfOutputChannels != 0
                ? WebCore.AudioBuffer.create(m_numberOfOutputChannels, bufferSize(), sampleRate, .Yes)
                : WebCore.ScriptProcessorRefPtrAudioBuffer()
        }

        audioNodeInitialize(self)
    }

    /// ScriptProcessorNode::uninitialize(): drops the double buffers, each under its lock.
    @cxx
    @implementation
    public override func uninitialize() {
        if !isInitialized() {
            return
        }

        clearBuffersUnderLocks()
        audioNodeUninitialize(self)
    }

    /// ScriptProcessorNode::tailTime(): never zero.
    @cxx
    @implementation
    public override func tailTime() -> Double {
        .infinity
    }

    /// ScriptProcessorNode::latencyTime(): never zero.
    @cxx
    @implementation
    public override func latencyTime() -> Double {
        .infinity
    }

    /// ScriptProcessorNode::requiresTailProcessing(): always, since the tail and latency are never zero.
    @cxx
    @implementation
    public override func requiresTailProcessing() -> Bool {
        true
    }

    /// ActiveDOMObject::virtualHasPendingActivity(), on the main thread: while an audioprocess listener waits and the
    /// context is open.
    ///
    /// Not marked override: the virtual belongs to ActiveDOMObject, a base Swift does not import.
    @cxx
    @implementation
    public func virtualHasPendingActivity() -> Bool {
        if context().isClosed() {
            return false
        }

        return m_hasAudioProcessEventListener
    }

    /// ScriptProcessorNode::createInputBufferForJS(), on the main thread: a copy of the input buffer for the event,
    /// reusing last time's copy when its topology matches.
    @cxx
    @implementation
    public func createInputBufferForJS(_ inputBuffer: WebCore.AudioBuffer?) -> WebCore.ScriptProcessorRefPtrAudioBuffer {
        guard let inputBuffer else {
            return WebCore.ScriptProcessorRefPtrAudioBuffer()
        }

        // As an optimization, we reuse the same buffer as last time when possible.
        if let cachedInputBufferForJS = m_cachedInputBufferForJS.get(), inputBuffer.copyTo(cachedInputBufferForJS) {
            return m_cachedInputBufferForJS
        }
        m_cachedInputBufferForJS = WebCore.ScriptProcessorRefPtrAudioBuffer(inputBuffer.clone(.Yes).get())

        return m_cachedInputBufferForJS
    }

    /// ScriptProcessorNode::createOutputBufferForJS(), on the main thread: a zeroed buffer of the output buffer's topology
    /// for the event, reusing last time's when its topology matches.
    @cxx
    @implementation
    public func createOutputBufferForJS(_ outputBuffer: WebCore.AudioBuffer) -> WebCore.ScriptProcessorRefPtrAudioBuffer {
        // As an optimization, we reuse the same buffer as last time when possible.
        if let cachedOutputBufferForJS = m_cachedOutputBufferForJS.get(), cachedOutputBufferForJS.topologyMatches(outputBuffer) {
            cachedOutputBufferForJS.zero()
        } else {
            m_cachedOutputBufferForJS = WebCore.ScriptProcessorRefPtrAudioBuffer(outputBuffer.clone(.No).get())
        }

        return m_cachedOutputBufferForJS
    }

    /// ScriptProcessorNode::fireProcessEvent(), on the main thread.
    ///
    /// Hands the buffers at `bufferIndex` to the audioprocess listeners and keeps what they wrote. The caller in
    /// process() holds the buffer's lock when the context is online, and waits for this when it is offline.
    @cxx
    @implementation
    public func fireProcessEvent(_ bufferIndex: UInt32) {
        precondition(WTF.isMainThread())

        let inputBuffer = readCxxContainerInPlace(&m_inputBuffers) { $0[Int(bufferIndex)] }
        let outputBuffer = readCxxContainerInPlace(&m_outputBuffers) { $0[Int(bufferIndex)] }
        assert(outputBuffer.get() != nil)
        guard let outputBuffer = outputBuffer.get() else {
            return
        }

        // Avoid firing the event if the document has already gone away.
        let context = context()
        if context.isStopped() {
            return
        }

        // Calculate playbackTime with the buffersize which needs to be processed each time when onaudioprocess is called.
        // The outputBuffer being passed to JS will be played after exhausting previous outputBuffer by double-buffering.
        let playbackTime = Double(context.currentSampleFrame() + m_bufferSize) / Double(context.sampleRate())

        let inputBufferForJS = createInputBufferForJS(inputBuffer.get())
        let outputBufferForJS = createOutputBufferForJS(outputBuffer)

        // Call the JavaScript event handler which will do the audio processing.
        let event = WebCore.AudioProcessingEvent.create(consuming: inputBufferForJS, consuming: outputBufferForJS, playbackTime)
        dispatchProcessEvent(event.get())

        guard let outputBufferForJS = outputBufferForJS.get() else {
            preconditionFailure("ScriptProcessorNode::fireProcessEvent without a buffer for JS")
        }
        if !outputBufferForJS.copyTo(outputBuffer) {
            outputBuffer.zero()
        }
    }
}

extension WebCore.AudioWorkletNode {
    /// AudioWorkletNode::updatePullStatus(): the context pulls the node only while none of its outputs is connected.
    @cxx
    @implementation
    public override func updatePullStatus() {
        precondition(context().isGraphOwner())

        let outputs = 0..<numberOfOutputs()
        let hasConnectedOutput = outputs.contains { i in
            unsafe output(i)?.isConnected() == true // U5(graph lock): asserted above
        }

        setAutomaticPull(of: self, !hasConnectedOutput)
    }

    /// ActiveDOMObject::virtualHasPendingActivity(), on the main thread: while the context is open.
    ///
    /// Not marked override: the virtual belongs to ActiveDOMObject, a base Swift does not import.
    @cxx
    @implementation
    public func virtualHasPendingActivity() -> Bool {
        !context().isClosed()
    }
}
