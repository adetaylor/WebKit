// Copyright (C) 2022-2026 Apple Inc. All rights reserved.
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
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
// THE POSSIBILITY OF SUCH DAMAGE.

internal import WebCore_Private.Core.ActiveDOMObject
internal import WebCore_Private.Core.AudioSession
internal import WebCore_Private.Core.DOMAudioSession
internal import WebCore_Private.Core.Document
internal import WebCore_Private.Core.Exception
internal import WebCore_Private.Core.ExceptionCode
internal import WebCore_Private.Core.MediaSessionManagerInterface
internal import WebCore_Private.Core.Page
internal import WebCore_Private.Core.PermissionsPolicy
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

private func audioSessionCategory(for type: WebCore.DOMAudioSessionType) -> WebCore.AudioSessionCategory {
    switch type {
    case .Auto: return .None
    case .Playback: return .MediaPlayback
    case .Transient: return .AmbientSound
    case .TransientSolo: return .SoloAmbientSound
    case .Ambient: return .AmbientSound
    case .PlayAndRecord: return .PlayAndRecord
    @unknown default:
        assertionFailure()
        return .None
    }
}

private func computeAudioSessionState() -> WebCore.DOMAudioSessionState {
    if WebCore.AudioSession.singleton().isInterrupted() {
        return .Interrupted
    }
    if !WebCore.AudioSession.singleton().isActive() {
        return .Inactive
    }
    return .Active
}

extension WebCore.DOMAudioSession {
    /// Names DOMAudioSession as the interface of the events it receives.
    @cxx
    @implementation
    public func eventTargetInterface() -> WebCore.EventTargetInterfaceType {
        .DOMAudioSession
    }

    /// Releases nothing when the context stops.
    @cxx
    @implementation
    public func stop() {}

    /// Sets the page's audio session type and applies its category override.
    @cxx
    @implementation
    public func setType(_ type: WebCore.DOMAudioSessionType) -> WebCore.DOMAudioSessionExceptionOrVoid {
        guard let document = document(), let page = document.page() else {
            return WebCore.DOMAudioSessionExceptionOrVoid(
                consuming: WebCore.Exception(.InvalidStateError, WTF.String())
            )
        }

        if !WebCore.PermissionsPolicy.isFeatureEnabled(.Microphone, document, .No) {
            return WebCore.DOMAudioSessionExceptionOrVoid()
        }

        page.setAudioSessionType(type)

        let categoryOverride = audioSessionCategory(for: type)
        WebCore.AudioSession.singleton().setCategoryOverride(categoryOverride)

        if categoryOverride == .None {
            if let manager = page.mediaSessionManagerIfExists() {
                manager.updateAudioSessionCategoryIfNecessary()
            }
        }

        return WebCore.DOMAudioSessionExceptionOrVoid()
    }

    /// Applies the category override that a type implies to this process's audio session.
    @cxx
    @implementation
    public static func applyTypeToAudioSessionCategoryOverride(_ type: WebCore.DOMAudioSessionType) {
        WebCore.AudioSession.singleton().setCategoryOverride(audioSessionCategory(for: type))
    }

    /// Returns the page's audio session type, or Auto without a document, a page or the microphone permission.
    @cxx
    @implementation
    public func type() -> WebCore.DOMAudioSessionType {
        guard let document = document(),
            WebCore.PermissionsPolicy.isFeatureEnabled(.Microphone, document, .No),
            let page = document.page()
        else {
            return .Auto
        }
        return page.audioSessionType()
    }

    /// Returns the audio session's state, or Inactive without a document or the microphone permission.
    @cxx
    @implementation
    public func state() -> WebCore.DOMAudioSessionState {
        guard let document = document(),
            WebCore.PermissionsPolicy.isFeatureEnabled(.Microphone, document, .No)
        else {
            return .Inactive
        }
        if let state = Optional(fromCxx: m_state) {
            return state
        }
        let state = currentState()
        m_state = .init(state)
        return state
    }

    private func currentState() -> WebCore.DOMAudioSessionState {
        // The audio session belongs to the page, not to the process a document happens to live in. A process that
        // does not host the local main frame has no audio session of its own to look at, so it reads the state the
        // top document synchronized to it.
        let document = document()
        let page = document?.page()
        if let page, page.localMainFrame() == nil {
            return page.audioSessionState()
        }

        let state = computeAudioSessionState()
        if let page, let document, document.isTopDocument() {
            page.setAudioSessionState(state)
        }
        return state
    }

    /// Schedules a state change event when the top document's audio session state has changed.
    @cxx
    @implementation
    public func topDocumentAudioSessionStateChanged() {
        scheduleStateChangeEvent()
    }

    /// Schedules a state change event when an audio session interruption begins.
    @cxx
    @implementation
    public func beginAudioSessionInterruption() {
        scheduleStateChangeEvent()
    }

    /// Schedules a state change event when an audio session interruption ends.
    @cxx
    @implementation
    public func endAudioSessionInterruption(_: WebCore.AudioSession.MayResume) {
        scheduleStateChangeEvent()
    }

    /// Schedules a state change event when the audio session becomes active or inactive.
    @cxx
    @implementation
    public func audioSessionActiveStateChanged() {
        scheduleStateChangeEvent()
    }

    private func scheduleStateChangeEvent() {
        if let document = document(),
            !WebCore.PermissionsPolicy.isFeatureEnabled(.Microphone, document, .No)
        {
            return
        }

        if m_hasScheduleStateChangeEvent {
            return
        }

        // Capture the state at queue time, not at task-run time. With async session activation, the audio session
        // can transition multiple times within the task-queue debounce window (e.g., activate-then-deactivate when
        // getUserMedia + stop() interleave). Recomputing at run time would miss the intermediate transition. If the
        // state has changed again by task-run time, the task re-queues itself to dispatch the now-current state.
        let queuedState = currentState()
        m_hasScheduleStateChangeEvent = true
        queueStateChangeTask(queuedState)
    }

    /// The body of the queued task.
    @cxx
    @implementation
    public func runQueuedStateChange(_ queuedState: WebCore.DOMAudioSessionState) {
        m_hasScheduleStateChangeEvent = false

        if Optional(fromCxx: m_state) != queuedState {
            m_state = .init(queuedState)
            dispatchStateChangeEvent()
        }

        // If the audio session state has changed again since we queued this task (e.g., a deactivation came in during the
        // debounce window after we captured "active"), queue another task for the current state.
        if currentState() != queuedState {
            scheduleStateChangeEvent()
        }
    }
}
