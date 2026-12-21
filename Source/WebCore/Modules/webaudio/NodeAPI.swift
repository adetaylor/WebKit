// Copyright (C) 2010 Google Inc. All rights reserved.
// Copyright (C) 2022 Apple Inc. All rights reserved.
// Copyright (C) 2010-2014 Google Inc. All rights reserved.
// Copyright (C) 2023 Apple Inc. All rights reserved.
// Copyright (C) 2012 Google Inc. All rights reserved.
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

// AudioNode's graph API (connect(), disconnect(), the channel setters, reference counting) and the bodies of
// AudioNodeInput, AudioSummingJunction and AudioNodeOutput members. Each function's U5 marks name the lock or thread it
// runs under.

internal import WebCore_Private.Core.AudioBus
internal import WebCore_Private.Core.AudioNode
internal import WebCore_Private.Core.AudioNodeInput
internal import WebCore_Private.Core.AudioNodeOptions
internal import WebCore_Private.Core.AudioNodeOutput
internal import WebCore_Private.Core.AudioParam
internal import WebCore_Private.Core.BaseAudioContext
internal import WebCore_Private.Core.EventTargetInterfaces
internal import WebCore_Private.Core.Exception
internal import WebCore_Private.Core.ExceptionCode
internal import WebCore_Private.Core.Logging
internal import wtf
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

// MARK: - Exceptions

// FIXME: Swift has no string literal that becomes a WTF::String, so each message converts through latin1String().
func audioNodeException(_ code: WebCore.ExceptionCode, _ message: Swift.String) -> WebCore.AudioNodeExceptionOrVoid {
    WebCore.AudioNodeExceptionOrVoid(consuming: WebCore.Exception(code, latin1String(message)))
}

// BaseAudioContext::maxNumberOfChannels; AudioNode.cpp static_asserts they match.
let maxNumberOfChannels: UInt32 = 32

// MARK: - Initialization

func audioNodeInitialize(_ node: WebCore.AudioNode) {
    // C++: Source/WebCore/Modules/webaudio/AudioNode.cpp:150
    unsafe node.setIsInitialized(true)
}

func audioNodeUninitialize(_ node: WebCore.AudioNode) {
    // C++: Source/WebCore/Modules/webaudio/AudioNode.cpp:155
    unsafe node.setIsInitialized(false)
}

/// The virtual AudioNode::updatePullStatus(), protected in C++, for the subclasses' Swift that calls it as their C++ did.
func updateNodePullStatus(_ node: WebCore.AudioNode) {
    node.updatePullStatus()
}

extension WebCore.AudioNode {
    /// AudioNode::propagatesSilence(): whether the node has been silent longer than its latency and tail.
    @cxx
    @implementation
    public func propagatesSilence() -> Bool {
        let time = unsafe m_lastNonSilentTime + latencyTime() + tailTime() // U5(audio thread): both its callers assert it
        return time < context().currentTime()
    }
}

extension WebCore.AudioNode {
    /// AudioNode::checkNumberOfChannelsForInput(): resizes one of the node's inputs to its channel count.
    @cxx
    @implementation
    public func checkNumberOfChannelsForInput(_ input: WebCore.AudioNodeInput?) {
        checkNumberOfChannelsForInputBody(input)
    }

    fileprivate func checkNumberOfChannelsForInputBody(_ input: WebCore.AudioNodeInput?) {
        let context = context()
        precondition(context.isAudioThread() && context.isGraphOwner())

        guard let input else {
            preconditionFailure("checkNumberOfChannelsForInput with no input")
        }
        assert((0..<numberOfInputs()).contains { index in self.input(index).map { WebCore.isSameAudioNodeInput($0, input) } == true })
        input.updateInternalBusBody()
    }
}

/// AudioNode::checkNumberOfChannelsForInput(), the base's, for the subclasses' Swift overrides that call it.
func checkNumberOfChannelsForInputOnBase(_ node: WebCore.AudioNode, _ input: WebCore.AudioNodeInput?) {
    node.checkNumberOfChannelsForInputBody(input)
}

extension WebCore.AudioNodeInput {
    /// AudioNodeInput::updateInternalBus(): resizes the summing bus to the input's channel count.
    @cxx
    @implementation
    public func updateInternalBus() {
        updateInternalBusBody()
    }

    fileprivate func updateInternalBusBody() {
        guard let context = context() else {
            preconditionFailure("AudioNodeInput::updateInternalBus with no context")
        }
        precondition(context.isAudioThread() && context.isGraphOwner())

        let numberOfInputChannels = numberOfChannelsBody()
        guard numberOfInputChannels != m_internalSummingBus.get().numberOfChannels() else {
            return
        }

        unsafe reallocateInternalSummingBus(numberOfInputChannels) // U5(graph lock): asserted above, on the audio thread
    }

    /// AudioNodeInput::numberOfChannels(): the channel count the input mixes to, by its node's channel count mode.
    @cxx
    @implementation
    public func numberOfChannels() -> UInt32 {
        numberOfChannelsBody()
    }

    fileprivate func numberOfChannelsBody() -> UInt32 {
        guard let node = node() else {
            preconditionFailure("AudioNodeInput::numberOfChannels with no node")
        }
        let mode = node.channelCountMode()
        if mode == .Explicit {
            return node.channelCount()
        }

        // Find the number of channels of the connection with the largest number of channels.
        var maxChannels = max(maximumNumberOfChannels(), 1) // One channel is the minimum allowed.

        if mode == .ClampedMax {
            maxChannels = min(maxChannels, node.channelCount())
        }

        return maxChannels
    }

    /// AudioNodeInput::connect(): connects an output, set aside in the disabled outputs if the output is disabled.
    @cxx
    @implementation
    public func connect(_ output: WebCore.AudioNodeOutput?) {
        guard let graphContext = context() else {
            preconditionFailure("AudioNodeInput::connect with no context")
        }
        precondition(graphContext.isGraphOwner())

        assert(output != nil && node() != nil)
        guard let output, node() != nil else {
            return
        }

        let isNewConnection: Bool
        if unsafe output.isEnabled() { // U5(graph lock): asserted above
            isNewConnection = unsafe addOutput(output) // U5(graph lock): asserted above
        } else {
            isNewConnection = unsafe m_disabledOutputs.add(output).isNewEntry // U5(graph lock): asserted above
        }
        if isNewConnection {
            output.addInputForConnect(self)
        }
    }

    /// AudioNodeInput::didUpdate(): has the node recheck this input's channel count.
    @cxx
    @implementation
    public func didUpdate() {
        guard let node = node() else {
            preconditionFailure("AudioNodeInput::didUpdate with no node")
        }
        unsafe node.dispatchCheckNumberOfChannelsForInput(self) // U5(graph lock): updateRenderingState asserts it
    }
}

// MARK: - Summing junction

extension WebCore.AudioSummingJunction {
    /// AudioSummingJunction::markRenderingStateAsDirty(): tells the context to update the rendering outputs.
    @cxx
    @implementation
    public func markRenderingStateAsDirty() {
        markRenderingStateAsDirtyBody()
    }

    fileprivate func markRenderingStateAsDirtyBody() {
        guard let context = context() else {
            preconditionFailure("AudioSummingJunction::markRenderingStateAsDirty with no context")
        }
        precondition(context.isGraphOwner())
        if unsafe !m_renderingStateNeedUpdating && canUpdateState() { // U5(graph lock): asserted above
            unsafe context.markSummingJunctionDirty(self) // U5(graph lock): asserted above
            m_renderingStateNeedUpdating = true
        }
    }

    /// AudioSummingJunction::addOutput(): adds a connection; returns whether it is new.
    @cxx
    @implementation
    public func addOutput(_ output: WebCore.AudioNodeOutput) -> Bool {
        guard let graphContext = context() else {
            preconditionFailure("AudioSummingJunction::addOutput with no context")
        }
        precondition(graphContext.isGraphOwner())
        // C++: Source/WebCore/Modules/webaudio/AudioSummingJunction.cpp:68
        if unsafe !m_outputs.add(output).isNewEntry {
            return false
        }

        if !hasPendingRenderingOutputs() {
            // C++: Source/WebCore/Modules/webaudio/AudioSummingJunction.cpp:72
            unsafe m_pendingRenderingOutputs.clear()
            unsafe m_pendingRenderingOutputs.reserveInitialCapacity(Int(numberOfConnections())) // U5(graph lock): asserted above
            // C++: Source/WebCore/Modules/webaudio/AudioSummingJunction.cpp:72
            for unsafe connectedOutput in unsafe m_outputs {
                // C++: Source/WebCore/Modules/webaudio/AudioSummingJunction.cpp:72
                unsafe m_pendingRenderingOutputs.append(consuming: connectedOutput)
            }
        } else {
            // C++: Source/WebCore/Modules/webaudio/AudioSummingJunction.cpp:74
            unsafe m_pendingRenderingOutputs.append(consuming: output)
        }

        markRenderingStateAsDirtyBody()
        return true
    }

    /// AudioSummingJunction::updateRenderingState(): makes the pending connections the rendering ones.
    @cxx
    @implementation
    public func updateRenderingState() {
        guard let context = context() else {
            preconditionFailure("AudioSummingJunction::updateRenderingState with no context")
        }
        precondition(context.isAudioThread() && context.isGraphOwner())

        if unsafe m_renderingStateNeedUpdating && canUpdateState() { // U5(graph lock): asserted above, on the audio thread
            // Copy from m_outputs to m_renderingOutputs.
            unsafe swapPendingAndRenderingOutputs() // U5(graph lock): asserted above, on the audio thread
            // C++: Source/WebCore/Modules/webaudio/AudioSummingJunction.cpp:108
            unsafe m_pendingRenderingOutputs.clear()
            let renderingOutputCount = unsafe numberOfRenderingConnections() // U5(graph lock): asserted above, on the audio thread
            for index in 0..<renderingOutputCount {
                guard let output = unsafe renderingOutput(index) else { // U5(graph lock): asserted above, on the audio thread
                    preconditionFailure("AudioSummingJunction::updateRenderingState with a null rendering output")
                }
                output.updateRenderingStateBody()
            }

            unsafe didUpdate() // U5(graph lock): asserted above, on the audio thread

            m_renderingStateNeedUpdating = false
        }
    }

    /// AudioSummingJunction::maximumNumberOfChannels(): the largest channel count of the connections.
    @cxx
    @implementation
    public func maximumNumberOfChannels() -> UInt32 {
        var maxChannels: UInt32 = 0
        // C++: Source/WebCore/Modules/webaudio/AudioSummingJunction.cpp:121
        for unsafe output in unsafe m_outputs {
            // The bus is not safe to read here; the output's channel count is.
            guard let output else {
                preconditionFailure("AudioSummingJunction::maximumNumberOfChannels with a null output")
            }
            maxChannels = max(maxChannels, output.currentNumberOfChannels())
        }
        return maxChannels
    }
}

// MARK: - Node outputs

extension WebCore.AudioNodeOutput {
    /// AudioNodeOutput::addInput(), private to AudioNodeInput's friend; this file's extensions see it.
    fileprivate func addInputForConnect(_ input: WebCore.AudioNodeInput) {
        addInput(input)
    }

    /// AudioNodeOutput::setNumberOfChannels(): sets the channel count, now on the audio thread or at its next render quantum.
    @cxx
    @implementation
    public func setNumberOfChannels(_ numberOfChannels: UInt32) {
        assert(numberOfChannels <= maxNumberOfChannels)
        let context = context()
        precondition(context.isGraphOwner())

        m_desiredNumberOfChannels = numberOfChannels

        if context.isAudioThread() {
            // If we're in the audio thread then we can take care of it right away (we should be at the very start or end of a rendering quantum).
            updateNumberOfChannelsBody()
        } else {
            // Let the context take care of it in the audio thread in the pre and post render tasks.
            unsafe context.markAudioNodeOutputDirty(self) // U5(graph lock): asserted above
        }
    }

    /// AudioNodeOutput::updateRenderingState(): picks up channel and connection changes at a render quantum's edge.
    @cxx
    @implementation
    public func updateRenderingState() {
        updateRenderingStateBody()
    }

    fileprivate func updateRenderingStateBody() {
        updateNumberOfChannelsBody()
        m_renderingFanOutCount = fanOutCountBody()
        m_renderingParamFanOutCount = paramFanOutCountBody()
    }

    /// The channel count numberOfChannels() returns, for the summing junction, which cannot read the field.
    fileprivate func currentNumberOfChannels() -> UInt32 {
        m_numberOfChannels
    }

    /// AudioNodeOutput::updateNumberOfChannels(): takes the desired channel count.
    @cxx
    @implementation
    public func updateNumberOfChannels() {
        updateNumberOfChannelsBody()
    }

    fileprivate func updateNumberOfChannelsBody() {
        let context = context()
        precondition(context.isAudioThread() && context.isGraphOwner())

        if m_numberOfChannels != m_desiredNumberOfChannels {
            m_numberOfChannels = m_desiredNumberOfChannels
            updateInternalBus()
            propagateChannelCountBody()
        }
    }

    /// AudioNodeOutput::propagateChannelCount(): tells the connected nodes the channel count changed.
    @cxx
    @implementation
    public func propagateChannelCount() {
        propagateChannelCountBody()
    }

    fileprivate func propagateChannelCountBody() {
        let context = context()
        precondition(context.isAudioThread() && context.isGraphOwner())

        if m_numberOfChannels > 0 {
            // Announce to any nodes we're connected to that we changed our channel count for its input.
            // C++: Source/WebCore/Modules/webaudio/AudioNodeOutput.cpp:105
            for unsafe entry in unsafe m_inputs {
                guard let input = entry.key else {
                    preconditionFailure("AudioNodeOutput::propagateChannelCount with a null input")
                }
                guard let node = input.node() else {
                    preconditionFailure("AudioNodeOutput::propagateChannelCount with an input with no node")
                }
                unsafe node.dispatchCheckNumberOfChannelsForInput(input) // U5(graph lock): asserted above, on the audio thread
            }
        }
    }

    /// AudioNodeOutput::fanOutCount(): the number of inputs connected.
    @cxx
    @implementation
    public func fanOutCount() -> UInt32 {
        fanOutCountBody()
    }

    fileprivate func fanOutCountBody() -> UInt32 {
        assert(context().isGraphOwner())
        return unsafe inputCount() // U5(graph lock): the caller's contract, debug-asserted as in the C++
    }

    /// AudioNodeOutput::paramFanOutCount(): the number of AudioParams connected.
    @cxx
    @implementation
    public func paramFanOutCount() -> UInt32 {
        paramFanOutCountBody()
    }

    fileprivate func paramFanOutCountBody() -> UInt32 {
        assert(context().isGraphOwner())
        return unsafe paramCount() // U5(graph lock): the caller's contract, debug-asserted as in the C++
    }

    /// AudioNodeOutput::removeInput(): forgets a connection to an input.
    @cxx
    @implementation
    public func removeInput(_ input: WebCore.AudioNodeInput?) {
        precondition(context().isGraphOwner())

        assert(input != nil)
        guard let input else {
            return
        }

        // C++: Source/WebCore/Modules/webaudio/AudioNodeOutput.cpp:160
        _ = unsafe m_inputs.take(input)
    }

    /// AudioNodeOutput::addParam(): records a connection to an AudioParam.
    @cxx
    @implementation
    public func addParam(_ param: WebCore.AudioParam?) {
        addParamBody(param)
    }

    /// AudioNodeOutput::addParam(), for AudioParam::connect() in AudioParam.swift too: Swift cannot call the member it
    /// implements (@_spi).
    func addParamBody(_ param: WebCore.AudioParam?) {
        precondition(context().isGraphOwner())

        assert(param != nil)
        if let param {
            m_params.addVoid(type(of: m_params).ValueType(param))
        }
    }

    /// AudioNodeOutput::removeParam(): forgets a connection to an AudioParam.
    @cxx
    @implementation
    public func removeParam(_ param: WebCore.AudioParam?) {
        removeParamBody(param)
    }

    /// AudioNodeOutput::removeParam(), for AudioParam::disconnect() in AudioParam.swift too.
    func removeParamBody(_ param: WebCore.AudioParam?) {
        precondition(context().isGraphOwner())

        assert(param != nil)
        if let param {
            _ = m_params.remove(type(of: m_params).ValueType(param))
        }
    }

    /// AudioNodeOutput::disconnectAllInputs(): disconnects every input.
    @cxx
    @implementation
    public func disconnectAllInputs() {
        disconnectAllInputsBody()
    }

    fileprivate func disconnectAllInputsBody() {
        precondition(context().isGraphOwner())

        // AudioNodeInput::disconnect() changes m_inputs by calling removeInput().
        while unsafe inputCount() != 0 { // U5(graph lock): asserted above
            // The first entry, as m_inputs.begin()->key; the loop ends before disconnect() changes m_inputs.
            var first: WebCore.AudioNodeInput? = nil
            // C++: Source/WebCore/Modules/webaudio/AudioNodeOutput.cpp:177
            for unsafe entry in unsafe m_inputs {
                first = entry.key
                break
            }
            guard let input = first else {
                preconditionFailure("AudioNodeOutput::disconnectAllInputs with a null input")
            }
            unsafe input.disconnect(self) // U5(graph lock): asserted above
        }
    }

    /// AudioNodeOutput::disconnectAllParams(): disconnects every AudioParam.
    @cxx
    @implementation
    public func disconnectAllParams() {
        disconnectAllParamsBody()
    }

    fileprivate func disconnectAllParamsBody() {
        precondition(context().isGraphOwner())

        // AudioParam::disconnect() changes m_params by calling removeParam().
        while unsafe paramCount() != 0 { // U5(graph lock): asserted above
            // The first entry, as m_params.begin()->get(); the loop ends before disconnect() changes m_params.
            var first: WebCore.AudioParam? = nil
            for entry in m_params {
                first = entry.get()
                break
            }
            guard let param = first else {
                preconditionFailure("AudioNodeOutput::disconnectAllParams with a null parameter")
            }
            unsafe param.disconnect(self) // U5(graph lock): asserted above
        }
    }

    /// AudioNodeOutput::disconnectAll(): disconnects every input and AudioParam.
    @cxx
    @implementation
    public func disconnectAll() {
        disconnectAllInputsBody()
        disconnectAllParamsBody()
    }

    /// AudioNodeOutput::disable(): takes the output out of its inputs' rendering connections.
    @cxx
    @implementation
    public func disable() {
        precondition(context().isGraphOwner())

        if m_isEnabled {
            m_isEnabled = false
            // C++: Source/WebCore/Modules/webaudio/AudioNodeOutput.cpp:223
            for unsafe entry in unsafe m_inputs {
                guard let input = entry.key else {
                    preconditionFailure("AudioNodeOutput::disable with a null input")
                }
                unsafe input.disable(self) // U5(graph lock): asserted above
            }
        }
    }

    /// AudioNodeOutput::enable(): puts the output back in its inputs' rendering connections.
    @cxx
    @implementation
    public func enable() {
        precondition(context().isGraphOwner())

        if !m_isEnabled {
            m_isEnabled = true
            // C++: Source/WebCore/Modules/webaudio/AudioNodeOutput.cpp:234
            for unsafe entry in unsafe m_inputs {
                guard let input = entry.key else {
                    preconditionFailure("AudioNodeOutput::enable with a null input")
                }
                unsafe input.enable(self) // U5(graph lock): asserted above
            }
        }
    }
}

extension WebCore.AudioNode {
    /// AudioNode::initialize(): marks the node initialized.
    @cxx
    @implementation
    public func initialize() {
        audioNodeInitialize(self)
    }

    /// AudioNode::uninitialize(): marks the node uninitialized.
    @cxx
    @implementation
    public func uninitialize() {
        audioNodeUninitialize(self)
    }

    /// AudioNode::sampleRate(): the context's sample rate.
    @cxx
    @implementation
    public func sampleRate() -> Float {
        context().sampleRate()
    }

    /// AudioNode::initializeDefaultNodeOptions(): sets the channel count, mode and interpretation a node starts with.
    @cxx
    @implementation
    public func initializeDefaultNodeOptions(
        _ count: UInt32,
        _ mode: WebCore.ChannelCountMode,
        _ interpretation: WebCore.ChannelInterpretation
    ) {
        unsafe storeChannelCount(count) // U5(main thread): node constructors, before the node is connected
        unsafe storeChannelCountMode(mode) // U5(main thread): node constructors, before the node is connected
        unsafe storeChannelInterpretation(interpretation) // U5(main thread): node constructors, before the node is connected
    }

    /// AudioNode::handleAudioNodeOptions(): applies a node's options, or its defaults, through the channel setters.
    @cxx
    @implementation
    public func handleAudioNodeOptions(
        _ options: WebCore.AudioNodeOptions,
        _ defaults: WebCore.AudioNode.DefaultAudioNodeOptions
    ) -> WebCore.AudioNodeExceptionOrVoid {
        let countResult = setChannelCount(options.channelCount.value ?? defaults.channelCount)
        if countResult.hasException() {
            return countResult
        }

        let modeResult = setChannelCountMode(options.channelCountMode.value ?? defaults.channelCountMode)
        if modeResult.hasException() {
            return modeResult
        }

        let interpretationResult = setChannelInterpretation(options.channelInterpretation.value ?? defaults.channelInterpretation)
        if interpretationResult.hasException() {
            return interpretationResult
        }

        return WebCore.AudioNodeExceptionOrVoid()
    }

    /// AudioNode::noiseInjectionPolicies(): the context's noise injection policies.
    @cxx
    @implementation
    public func noiseInjectionPolicies() -> WebCore.AudioNodeNoiseInjectionPolicies {
        context().noiseInjectionPolicies()
    }

    /// AudioNode::eventTargetInterface(): the event target interface of every AudioNode.
    @cxx
    @implementation
    public func eventTargetInterface() -> WebCore.EventTargetInterfaceType {
        .AudioNode
    }

    /// AudioNode::connectWithLock(AudioNode&, unsigned, unsigned): connects an output to another node's input.
    ///
    /// The caller holds `destination` (a Ref) for the call.
    @cxx
    @implementation
    public func connectWithLock(
        _ destination: WebCore.AudioNode,
        _ outputIndex: UInt32,
        _ inputIndex: UInt32
    ) -> WebCore.AudioNodeExceptionOrVoid {
        // Sanity check input and output indices.
        if outputIndex >= numberOfOutputs() {
            return audioNodeException(.IndexSizeError, "Output index exceeds number of outputs")
        }
        if inputIndex >= destination.numberOfInputs() {
            return audioNodeException(.IndexSizeError, "Input index exceeds number of inputs")
        }
        if !WebCore.isSameAudioContext(context(), destination.context()) {
            return audioNodeException(
                .InvalidAccessError,
                "Source and destination nodes belong to different audio contexts"
            )
        }

        if outputNumberOfChannels(outputIndex) == 0 {
            return audioNodeException(.InvalidAccessError, "Node has zero output channels")
        }

        // Tells the AudioContext when its default destination gets its first connection.
        willConnectTo(destination)

        // inputIndex < numberOfInputs(), so input() is non-null.
        guard let input = destination.input(inputIndex) else {
            preconditionFailure("AudioNode::connect with a null input")
        }
        connectOutput(outputIndex, input)

        updatePullStatus()
        return WebCore.AudioNodeExceptionOrVoid()
    }

    /// AudioNode::connectWithLock(AudioParam&, unsigned): connects an output to an AudioParam.
    @cxx
    @implementation
    public func connectWithLock(_ param: WebCore.AudioParam, _ outputIndex: UInt32) -> WebCore.AudioNodeExceptionOrVoid {
        if outputIndex >= numberOfOutputs() {
            return audioNodeException(.IndexSizeError, "Output index exceeds number of outputs")
        }

        // AudioParam::context() is a pointer, null once the context is gone: then it is not this node's.
        guard let paramContext = param.context(), WebCore.isSameAudioContext(context(), paramContext) else {
            return audioNodeException(.InvalidAccessError, "Node and AudioParam belong to different audio contexts")
        }

        connectOutput(outputIndex, param)
        return WebCore.AudioNodeExceptionOrVoid()
    }

    private func logDisconnect() {
        #if !RELEASE_LOG_DISABLED
        WTF.LogContext(logger: self.logger(), channel: WebCore.LogChannel.Media(), className: logClassName(), identifier: logIdentifier())
            .info("\(WebCore.convertEnumerationToString(nodeType()))", function: "disconnect")
        #endif
    }

    /// AudioNode::disconnectWithLock(): disconnects every output.
    @cxx
    @implementation
    public func disconnectWithLock() {
        for outputIndex in 0..<numberOfOutputs() {
            logDisconnect()
            disconnectAllFromOutput(outputIndex)
        }
        updatePullStatus()
    }

    /// AudioNode::disconnectWithLock(unsigned): disconnects one output.
    @cxx
    @implementation
    public func disconnectWithLock(_ outputIndex: UInt32) -> WebCore.AudioNodeExceptionOrVoid {
        if outputIndex >= numberOfOutputs() {
            return audioNodeException(.IndexSizeError, "output index is out of bounds")
        }

        logDisconnect()
        disconnectAllFromOutput(outputIndex)
        updatePullStatus()
        return WebCore.AudioNodeExceptionOrVoid()
    }

    /// Disconnects `outputIndex` from every input of `destination` it is connected to; returns whether any was.
    private func disconnectOutputFromNode(_ outputIndex: UInt32, _ destination: WebCore.AudioNode) -> Bool {
        var didDisconnection = false
        for inputIndex in 0..<destination.numberOfInputs() {
            guard let input = destination.input(inputIndex) else {
                preconditionFailure("AudioNode::disconnect with a null input")
            }
            if isOutputConnectedTo(outputIndex, input) {
                disconnectOutput(outputIndex, input)
                didDisconnection = true
            }
        }
        return didDisconnection
    }

    /// AudioNode::disconnectWithLock(AudioNode&): disconnects every output from a destination node.
    @cxx
    @implementation
    public func disconnectWithLock(_ destinationNode: WebCore.AudioNode) -> WebCore.AudioNodeExceptionOrVoid {
        var didDisconnection = false
        for outputIndex in 0..<numberOfOutputs() {
            didDisconnection = disconnectOutputFromNode(outputIndex, destinationNode) || didDisconnection
        }

        if !didDisconnection {
            return audioNodeException(.InvalidAccessError, "The given destination is not connected")
        }

        updatePullStatus()
        return WebCore.AudioNodeExceptionOrVoid()
    }

    /// AudioNode::disconnectWithLock(AudioNode&, unsigned): disconnects one output from a destination node.
    @cxx
    @implementation
    public func disconnectWithLock(_ destinationNode: WebCore.AudioNode, _ outputIndex: UInt32) -> WebCore.AudioNodeExceptionOrVoid {
        if outputIndex >= numberOfOutputs() {
            return audioNodeException(.IndexSizeError, "output index is out of bounds")
        }

        if !disconnectOutputFromNode(outputIndex, destinationNode) {
            return audioNodeException(.InvalidAccessError, "The given destination is not connected")
        }

        updatePullStatus()
        return WebCore.AudioNodeExceptionOrVoid()
    }

    /// AudioNode::disconnectWithLock(AudioNode&, unsigned, unsigned): disconnects one output from one input of a destination node.
    @cxx
    @implementation
    public func disconnectWithLock(
        _ destinationNode: WebCore.AudioNode,
        _ outputIndex: UInt32,
        _ inputIndex: UInt32
    ) -> WebCore.AudioNodeExceptionOrVoid {
        if outputIndex >= numberOfOutputs() {
            return audioNodeException(.IndexSizeError, "output index is out of bounds")
        }
        if inputIndex >= destinationNode.numberOfInputs() {
            return audioNodeException(.IndexSizeError, "input index is out of bounds")
        }

        guard let input = destinationNode.input(inputIndex) else {
            preconditionFailure("AudioNode::disconnect with a null input")
        }
        if !isOutputConnectedTo(outputIndex, input) {
            return audioNodeException(.InvalidAccessError, "The given destination is not connected")
        }

        disconnectOutput(outputIndex, input)

        updatePullStatus()
        return WebCore.AudioNodeExceptionOrVoid()
    }

    /// AudioNode::disconnectWithLock(AudioParam&): disconnects every output from a destination AudioParam.
    @cxx
    @implementation
    public func disconnectWithLock(_ destinationParam: WebCore.AudioParam) -> WebCore.AudioNodeExceptionOrVoid {
        var didDisconnection = false
        for outputIndex in 0..<numberOfOutputs() where isOutputConnectedTo(outputIndex, destinationParam) {
            disconnectOutput(outputIndex, destinationParam)
            didDisconnection = true
        }

        if !didDisconnection {
            return audioNodeException(.InvalidAccessError, "The given destination is not connected")
        }

        updatePullStatus()
        return WebCore.AudioNodeExceptionOrVoid()
    }

    /// AudioNode::disconnectWithLock(AudioParam&, unsigned): disconnects one output from a destination AudioParam.
    @cxx
    @implementation
    public func disconnectWithLock(_ destinationParam: WebCore.AudioParam, _ outputIndex: UInt32) -> WebCore.AudioNodeExceptionOrVoid {
        if outputIndex >= numberOfOutputs() {
            return audioNodeException(.IndexSizeError, "output index is out of bounds")
        }

        if !isOutputConnectedTo(outputIndex, destinationParam) {
            return audioNodeException(.InvalidAccessError, "The given destination is not connected")
        }

        disconnectOutput(outputIndex, destinationParam)

        updatePullStatus()
        return WebCore.AudioNodeExceptionOrVoid()
    }

    /// AudioNode::setChannelCountWithLock(): sets the channel count and updates the connected inputs.
    @cxx
    @implementation
    public func setChannelCountWithLock(_ channelCount: UInt32) -> WebCore.AudioNodeExceptionOrVoid {
        if channelCount == 0 {
            return audioNodeException(.NotSupportedError, "Channel count cannot be 0")
        }
        if channelCount > maxNumberOfChannels {
            return audioNodeException(.NotSupportedError, "Channel count exceeds maximum limit")
        }

        if self.channelCount() == channelCount {
            return WebCore.AudioNodeExceptionOrVoid()
        }

        unsafe storeChannelCount(channelCount) // U5(graph lock): held by setChannelCount's forwarder
        if channelCountMode() != .Max {
            updateChannelsForInputsBody()
        }
        return WebCore.AudioNodeExceptionOrVoid()
    }

    /// AudioNode::setChannelCountModeWithLock(): sets the channel count mode and updates the connected inputs.
    @cxx
    @implementation
    public func setChannelCountModeWithLock(_ mode: WebCore.ChannelCountMode) -> WebCore.AudioNodeExceptionOrVoid {
        let oldMode = channelCountMode()
        unsafe storeChannelCountMode(mode) // U5(graph lock): held by setChannelCountMode's forwarder

        if mode != oldMode {
            updateChannelsForInputsBody()
        }
        return WebCore.AudioNodeExceptionOrVoid()
    }

    /// AudioNode::setChannelInterpretationWithLock(): sets the channel interpretation.
    @cxx
    @implementation
    public func setChannelInterpretationWithLock(_ interpretation: WebCore.ChannelInterpretation) -> WebCore.AudioNodeExceptionOrVoid {
        unsafe storeChannelInterpretation(interpretation) // U5(graph lock): held by setChannelInterpretation's forwarder
        return WebCore.AudioNodeExceptionOrVoid()
    }

    /// AudioNode::enableOutputsIfNecessaryWithLock(): enables the outputs of a node that was disabled.
    @cxx
    @implementation
    public func enableOutputsIfNecessaryWithLock() {
        if isTailProcessing() {
            context().removeTailProcessingNode(self)
        }

        if isDisabled() && connectionRefCountUnderGraphLock() > 0 {
            assert(WTF.isMainThread())
            unsafe setIsDisabled(false) // U5(graph lock): held by enableOutputsIfNecessary's forwarder
            for outputIndex in 0..<numberOfOutputs() {
                enableOutput(outputIndex)
            }
        }
    }

    /// AudioNode::updateChannelsForInputs(): tells every input to recompute its channel count.
    @cxx
    @implementation
    public func updateChannelsForInputs() {
        updateChannelsForInputsBody()
    }

    /// AudioNode::updateChannelsForInputs(): forces all inputs to take channel changes into account.
    fileprivate func updateChannelsForInputsBody() {
        for inputIndex in 0..<numberOfInputs() {
            guard let input = self.input(inputIndex) else {
                preconditionFailure("AudioNode::updateChannelsForInputs with a null input")
            }
            unsafe input.markRenderingStateAsDirty() // U5(graph lock): held by every caller (the setters' forwarders)
        }
    }

    /// AudioNode::disableOutputsIfNecessary(): disables the outputs of a node with no connections.
    @cxx
    @implementation
    public func disableOutputsIfNecessary() {
        disableOutputsIfNecessaryBody()
    }

    fileprivate func disableOutputsIfNecessaryBody() {
        // Disable outputs if appropriate. We do this if the number of connections is 0 or 1. The case of 0 is from
        // decrementConnectionCountWithLock() where there are no connections left. The case of 1 is from
        // AudioNodeInput::disable() where we want to disable outputs when there's only one connection left because we're
        // ready to go away, but can't quite yet.
        guard connectionRefCountUnderGraphLock() <= 1, !isDisabled() else {
            return
        }

        // Still may have JavaScript references, but no more "active" connection references, so put all of our outputs in
        // a "dormant" disabled state. Garbage collection may take a very long time after this time, so the "dormant"
        // disabled nodes should not bog down the rendering...

        // As far as JavaScript is concerned, our outputs must still appear to be connected. But internally our outputs
        // should be disabled from the inputs they're connected to. disable() can recursively deref connections (and call
        // disable()) down a whole chain of connected nodes.

        // If a node requires tail processing, we defer the disabling of the outputs so that the tail for the node can be
        // output. Otherwise, we can disable the outputs right away.
        if requiresTailProcessing() {
            addToTailProcessingNodes()
        } else {
            disableOutputsBody()
        }
    }

    /// AudioNode::disableOutputs(): disables every output.
    @cxx
    @implementation
    public func disableOutputs() {
        disableOutputsBody()
    }

    fileprivate func disableOutputsBody() {
        unsafe setIsDisabled(true) // U5(graph lock): held by every caller; disableOutput traps without it
        for outputIndex in 0..<numberOfOutputs() {
            disableOutput(outputIndex)
        }
    }

    /// AudioNode::decrementConnectionCountWithLock(): gives up one connection reference.
    @cxx
    @implementation
    public func decrementConnectionCountWithLock() {
        decrementConnectionRefCountForSwift()

        if connectionRefCountUnderGraphLock() == 0 {
            if normalRefCountForSwift() != 0 {
                disableOutputsIfNecessaryBody()
            } else if !isDisabled() && requiresTailProcessing() {
                let context = context()
                if context.isInitialized() && !context.isAudioThreadFinished() {
                    addToTailProcessingNodes()
                }
            }
        }

        markNodeForDeletionIfNecessaryBody()
    }

    /// AudioNode::derefWithLock(): gives up one normal reference, marking the node for deletion when none are left.
    @cxx
    @implementation
    public func derefWithLock() {
        decrementNormalRefCountForSwift()
        markNodeForDeletionIfNecessaryBody()
    }

    /// AudioNode::markNodeForDeletionIfNecessary(): marks the node for deletion when no reference is left.
    @cxx
    @implementation
    public func markNodeForDeletionIfNecessary() {
        markNodeForDeletionIfNecessaryBody()
    }

    fileprivate func markNodeForDeletionIfNecessaryBody() {
        precondition(context().isGraphOwner())

        if unsafe connectionRefCountUnderGraphLock() != 0 || normalRefCountForSwift() != 0 // U5(graph lock): asserted above
            || isMarkedForDeletion()
        {
            return
        }

        // AudioDestinationNodes are owned by their BaseAudioContext so there is no need to mark them for deletion.
        if nodeType() == WebCore.AudioNode.NodeTypeDestination {
            return
        }

        // All references are gone - we need to go away.
        for outputIndex in 0..<numberOfOutputs() {
            disconnectAllFromOutput(outputIndex) // This will deref() nodes we're connected to.
        }

        // Mark for deletion at end of each render quantum or when context shuts down.
        unsafe context().markForDeletion(self) // U5(graph lock): asserted above
        m_isMarkedForDeletion = true
    }

    /// AudioNode::unmarkNodeForDeletionIfNecessary(): takes back that mark when a reference has returned.
    @cxx
    @implementation
    public func unmarkNodeForDeletionIfNecessary() {
        precondition(context().isGraphOwner())

        if unsafe !isMarkedForDeletion() { // U5(graph lock): asserted above
            return
        }
        if connectionRefCountUnderGraphLock() == 0 && normalRefCountForSwift() == 0 {
            return
        }

        m_isMarkedForDeletion = false
        context().unmarkForDeletion(self)
    }
}
