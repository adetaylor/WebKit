// Copyright (C) 2010 Google Inc. All rights reserved.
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

// swift-format-ignore-file: AllPublicDeclarationsHaveDocumentation

internal import WebCore_Private.Core.AudioParam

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
internal import WebCore_Private.Core.AudioListener
internal import WebCore_Private.Core.AudioNode
internal import WebCore_Private.Core.AudioNodeOutput
internal import WebCore_Private.Core.BaseAudioContext
internal import WebCore_Private.Core.Exception
internal import WebCore_Private.Core.ExceptionCode
internal import WebCore_Private.Core.FloatPoint3D
internal import WebCore_Private.Core.Logging
internal import wtf
internal import wtf.Core.text.WTFString

private let smoothingConstant: Double = 0.05
private let snapThreshold: Double = 0.001

private func paramException(_ code: WebCore.ExceptionCode, _ message: Swift.String) -> WebCore.AudioParamExceptionOr {
    WebCore.AudioParamExceptionOr(consuming: WebCore.Exception(code, latin1String(message)))
}

/// std::max(a, b): b only when a < b, so a stays when they compare equal or unordered.
private func stdMax(_ a: Double, _ b: Double) -> Double {
    a < b ? b : a
}

extension WebCore.AudioParam {
    @cxx
    @implementation
    public func setValueAtTime(_ value: Float, _ startTime: Double) -> WebCore.AudioParamExceptionOr {
        guard let context = context() else {
            return timelineResult(consuming: WebCore.AudioNodeExceptionOrVoid())
        }

        guard !(startTime < 0) else {
            return paramException(.RangeError, "startTime must be a positive value")
        }

        return timelineSetValueAtTime(value, stdMax(startTime, context.currentTime()))
    }

    @cxx
    @implementation
    public func linearRampToValueAtTime(_ value: Float, _ endTime: Double) -> WebCore.AudioParamExceptionOr {
        guard let context = context() else {
            return timelineResult(consuming: WebCore.AudioNodeExceptionOrVoid())
        }

        guard !(endTime < 0) else {
            return paramException(.RangeError, "endTime must be a positive value")
        }

        let clampedEndTime = stdMax(endTime, context.currentTime())
        return timelineLinearRampToValueAtTime(value, clampedEndTime, context.currentTime())
    }

    @cxx
    @implementation
    public func exponentialRampToValueAtTime(_ value: Float, _ endTime: Double) -> WebCore.AudioParamExceptionOr {
        guard let context = context() else {
            return timelineResult(consuming: WebCore.AudioNodeExceptionOrVoid())
        }

        if value == 0 {
            return paramException(.RangeError, "value cannot be 0")
        }
        if endTime < 0 {
            return paramException(.RangeError, "endTime must be a positive value")
        }

        let clampedEndTime = stdMax(endTime, context.currentTime())
        return timelineExponentialRampToValueAtTime(value, clampedEndTime, context.currentTime())
    }

    @cxx
    @implementation
    public func setTargetAtTime(_ target: Float, _ startTime: Double, _ timeConstant: Float) -> WebCore.AudioParamExceptionOr {
        guard let context = context() else {
            return timelineResult(consuming: WebCore.AudioNodeExceptionOrVoid())
        }

        if startTime < 0 {
            return paramException(.RangeError, "startTime must be a positive value")
        }
        if timeConstant < 0 {
            return paramException(.RangeError, "timeConstant must be a positive value")
        }

        return timelineSetTargetAtTime(target, stdMax(startTime, context.currentTime()), timeConstant)
    }

    @cxx
    @implementation
    public func cancelScheduledValues(_ cancelTime: Double) -> WebCore.AudioParamExceptionOr {
        if cancelTime < 0 {
            return paramException(.RangeError, "cancelTime must be a positive value")
        }

        return timelineCancelScheduledValues(cancelTime)
    }

    @cxx
    @implementation
    public func cancelAndHoldAtTime(_ cancelTime: Double) -> WebCore.AudioParamExceptionOr {
        if cancelTime < 0 {
            return paramException(.RangeError, "cancelTime must be a positive value")
        }

        return timelineCancelAndHoldAtTime(cancelTime)
    }
}

extension WebCore.AudioParam {
    private func logOutput(_ method: Swift.String, _ output: WebCore.AudioNodeOutput) {
        #if !RELEASE_LOG_DISABLED
        guard let node = output.node() else {
            return
        }
        WTF.LogContext(logger: self.logger(), channel: WebCore.LogChannel.Media(), className: logClassName(), identifier: logIdentifier())
            .info("\(WebCore.convertEnumerationToString(node.nodeType()))", function: method)
        #endif
    }

    @cxx
    @implementation
    public func value() -> Float {
        // Update value for timeline.
        if let context = context(), context.isAudioThread() {
            if let timelineValue = timelineValueForContextTime(context).value {
                m_value = timelineValue
            }
        }

        return m_value
    }

    @cxx
    @implementation
    public func valueForBindings() -> Float {
        assert(WTF.isMainThread())
        return m_value
    }

    @cxx
    @implementation
    public func setAutomationRate(_ automationRate: WebCore.AutomationRate) -> WebCore.AudioNodeExceptionOrVoid {
        guard m_automationRateMode != .Fixed else {
            return audioNodeException(.InvalidStateError, "automationRate cannot be changed for this node")
        }

        m_automationRate = automationRate
        return WebCore.AudioNodeExceptionOrVoid()
    }

    @cxx
    @implementation
    public func connect(_ output: WebCore.AudioNodeOutput?) {
        guard let graphContext = context() else {
            preconditionFailure("AudioParam::connect with no context")
        }
        precondition(graphContext.isGraphOwner())

        assert(output != nil)
        guard let output else {
            return
        }

        guard unsafe addOutput(output) else { // U5(graph lock): asserted above
            return
        }

        logOutput("connect", output)
        output.addParamBody(self)
    }

    @cxx
    @implementation
    public func disconnect(_ output: WebCore.AudioNodeOutput?) {
        guard let graphContext = context() else {
            preconditionFailure("AudioParam::disconnect with no context")
        }
        precondition(graphContext.isGraphOwner())

        assert(output != nil)
        guard let output else {
            return
        }

        if !graphContext.isAudioThread() {
            logOutput("disconnect", output)
        }

        if unsafe removeOutput(output) { // U5(graph lock): asserted above
            output.removeParamBody(self)
        }
    }

    @cxx
    @implementation
    public func smooth() -> Bool {
        let input = smoothInputFromSwift()
        guard input.hasContext else {
            return true
        }

        // If values have been explicitly scheduled on the timeline, then use the exact value.
        // Smoothing effectively is performed by the timeline.
        let timelineValue = input.timelineValue.value
        if let timelineValue {
            m_value = timelineValue
        }

        if m_smoothedValue == m_value {
            // Smoothed value has already approached and snapped to value.
            return true
        }

        if timelineValue != nil {
            m_smoothedValue = m_value
        } else {
            // Dezipper - exponential approach.
            let difference = Double(m_value - m_smoothedValue)
            m_smoothedValue = Float(Double(m_smoothedValue).addingContractedProduct(difference, smoothingConstant))

            // If we get close enough then snap to actual value.
            // FIXME: the threshold needs to be adjustable depending on range - but this is OK general purpose value.
            if Double(abs(m_smoothedValue - m_value)) < snapThreshold {
                m_smoothedValue = m_value
            }
        }

        return false
    }

    /// AudioParam::hasSampleAccurateValues().
    ///
    /// Audio thread: the nodes' process() calls it in the render quantum.
    @cxx
    @implementation
    public func hasSampleAccurateValues() -> Bool {
        if unsafe numberOfRenderingConnections() != 0 { // U5(audio thread): the node's process() calls it
            return true
        }

        return timelineHasValuesFromSwift()
    }
}

/// FloatPoint3D's defaulted operator!=, member by member, which Swift does not import.
private func differs(_ a: WebCore.FloatPoint3D, _ b: WebCore.FloatPoint3D) -> Bool {
    a.x() != b.x() || a.y() != b.y() || a.z() != b.z()
}

extension WebCore.AudioListener {
    @cxx
    @implementation
    public func hasSampleAccurateValues() -> Bool {
        m_positionX.get().hasSampleAccurateValues()
            || m_positionY.get().hasSampleAccurateValues()
            || m_positionZ.get().hasSampleAccurateValues()
            || m_forwardX.get().hasSampleAccurateValues()
            || m_forwardY.get().hasSampleAccurateValues()
            || m_forwardZ.get().hasSampleAccurateValues()
            || m_upX.get().hasSampleAccurateValues()
            || m_upY.get().hasSampleAccurateValues()
            || m_upZ.get().hasSampleAccurateValues()
    }

    @cxx
    @implementation
    public func shouldUseARate() -> Bool {
        m_positionX.get().automationRate() == .ARate
            || m_positionY.get().automationRate() == .ARate
            || m_positionZ.get().automationRate() == .ARate
            || m_forwardX.get().automationRate() == .ARate
            || m_forwardY.get().automationRate() == .ARate
            || m_forwardZ.get().automationRate() == .ARate
            || m_upX.get().automationRate() == .ARate
            || m_upY.get().automationRate() == .ARate
            || m_upZ.get().automationRate() == .ARate
    }

    @cxx
    @implementation
    public func position() -> WebCore.FloatPoint3D {
        WebCore.FloatPoint3D(m_positionX.get().value(), m_positionY.get().value(), m_positionZ.get().value())
    }

    @cxx
    @implementation
    public func orientation() -> WebCore.FloatPoint3D {
        WebCore.FloatPoint3D(m_forwardX.get().value(), m_forwardY.get().value(), m_forwardZ.get().value())
    }

    @cxx
    @implementation
    public func upVector() -> WebCore.FloatPoint3D {
        WebCore.FloatPoint3D(m_upX.get().value(), m_upY.get().value(), m_upZ.get().value())
    }

    @cxx
    @implementation
    public func updateDirtyState() {
        assert(!WTF.isMainThread())

        let lastPosition = m_lastPosition
        m_lastPosition = position()
        m_isPositionDirty = differs(lastPosition, m_lastPosition)

        let lastOrientation = m_lastOrientation
        m_lastOrientation = orientation()
        m_isOrientationDirty = differs(lastOrientation, m_lastOrientation)

        let lastUpVector = m_lastUpVector
        m_lastUpVector = upVector()
        m_isUpVectorDirty = differs(lastUpVector, m_lastUpVector)
    }

    @cxx
    @implementation
    public func setPosition(_ x: Float, _ y: Float, _ z: Float) -> WebCore.AudioNodeExceptionOrVoid {
        assert(WTF.isMainThread())
        guard let context = m_positionX.get().context() else {
            return WebCore.AudioNodeExceptionOrVoid()
        }

        let now = context.currentTime()
        for (parameter, value) in [(m_positionX.get(), x), (m_positionY.get(), y), (m_positionZ.get(), z)] {
            let result = scheduleValueAtTime(parameter, value, now)
            if result.hasException() {
                return result
            }
        }
        return WebCore.AudioNodeExceptionOrVoid()
    }

    @cxx
    @implementation
    public func setOrientation(
        _ x: Float,
        _ y: Float,
        _ z: Float,
        _ upX: Float,
        _ upY: Float,
        _ upZ: Float
    ) -> WebCore.AudioNodeExceptionOrVoid {
        assert(WTF.isMainThread())
        guard let context = m_forwardX.get().context() else {
            return WebCore.AudioNodeExceptionOrVoid()
        }

        let now = context.currentTime()
        let parametersAndValues = [
            (m_forwardX.get(), x), (m_forwardY.get(), y), (m_forwardZ.get(), z),
            (m_upX.get(), upX), (m_upY.get(), upY), (m_upZ.get(), upZ),
        ]
        for (parameter, value) in parametersAndValues {
            let result = scheduleValueAtTime(parameter, value, now)
            if result.hasException() {
                return result
            }
        }
        return WebCore.AudioNodeExceptionOrVoid()
    }
}
