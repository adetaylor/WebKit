// Copyright (C) 2020 Apple Inc. All rights reserved.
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
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
// THE POSSIBILITY OF SUCH DAMAGE.

#if ENABLE_GPU_PROCESS && USE_AUDIO_SESSION

import WebKit_Internal

extension WebKit.RemoteAudioSession {
    @cxx
    @implementation
    func setCategory(_ type: WebCore.AudioSession.CategoryType, _ mode: WebCore.AudioSession.Mode, _ policy: WebCore.RouteSharingPolicy) {
        #if WTF_PLATFORM_COCOA
        if type == m_category && mode == m_mode && policy == m_routeSharingPolicy && !m_isPlayingToBluetoothOverrideChanged {
            return
        }

        m_category = type
        m_mode = mode
        m_routeSharingPolicy = policy
        m_isPlayingToBluetoothOverrideChanged = false

        RemoteAudioSessionProxyMessages.setCategory(
            on: ensureConnection().get(),
            to: 0,
            type: IPCTypes.AudioSessionCategory(type),
            mode: IPCTypes.AudioSessionMode(mode),
            policy: IPCTypes.RouteSharingPolicy(policy)
        )
        #endif
    }

    @cxx
    @implementation
    func setIsPlayingToBluetoothOverride(_ value: WebKit.RemoteAudioSession.OptionalBool) {
        m_isPlayingToBluetoothOverrideChanged = true
        RemoteAudioSessionProxyMessages.setIsPlayingToBluetoothOverride(
            on: ensureConnection().get(),
            to: 0,
            value: Optional(fromCxx: value)
        )
    }

    @cxx
    @implementation
    func beginAudioSessionInterruption() {
        RemoteAudioSessionProxyMessages.beginInterruptionRemote(on: ensureConnection().get(), to: 0)
    }

    @cxx
    @implementation
    func endAudioSessionInterruption(_ mayResume: WebCore.AudioSession.MayResume) {
        RemoteAudioSessionProxyMessages.endInterruptionRemote(
            on: ensureConnection().get(),
            to: 0,
            flags: IPCTypes.AudioSessionMayResume(mayResume)
        )
    }

    @cxx
    @implementation
    func beginInterruptionForTesting() {
        m_isInterruptedForTesting = true
        RemoteAudioSessionProxyMessages.triggerBeginInterruptionForTesting(on: ensureConnection().get(), to: 0)
    }

    @cxx
    @implementation
    func endInterruptionForTesting() {
        if !m_isInterruptedForTesting {
            return
        }

        m_isInterruptedForTesting = false
        RemoteAudioSessionProxyMessages.triggerEndInterruptionForTesting(on: ensureConnection().get(), to: 0)
    }

    @cxx
    @implementation
    func gpuProcessConnectionDidClose(_ connection: WebKit.GPUProcessConnection) {
        assert(isGPUProcessConnection(connection))
        m_gpuProcessConnection = .init()
        setActive(false)
        removeAsMessageReceiver(connection)
    }

    @cxx
    @implementation
    func category() -> WebCore.AudioSession.CategoryType {
        m_category
    }

    @cxx
    @implementation
    func mode() -> WebCore.AudioSession.Mode {
        m_mode
    }

    @cxx
    @implementation
    func applyConfiguration(_ configuration: WebKit.RemoteAudioSessionConfiguration) {
        let previous = Optional(fromCxx: m_configuration)
        let mutedStateChanged = previous?.isMuted != configuration.isMuted
        let bufferSizeChanged = previous?.bufferSize != configuration.bufferSize
        let sampleRateChanged = previous?.sampleRate != configuration.sampleRate
        let routingContextUIDChanged = previous.map { !($0.routingContextUID == configuration.routingContextUID) } ?? true
        let activeChanged = configuration.isActive != isActive()

        m_configuration = .init(configuration)

        // The GPU process is the source of truth for whether the audio session is active. Mirror it here so
        // AudioSession::isActive() and its observers see an active-state change the GPU process decided on its
        // own, such as this process losing the session to another one.
        if activeChanged {
            setActive(configuration.isActive)
            activeStateChanged()
        }

        notifyConfigurationChangeObservers(mutedStateChanged, bufferSizeChanged, sampleRateChanged, routingContextUIDChanged)
    }

    @cxx
    @implementation
    func beginInterruptionRemote() {
        removeAsInterruptionObserver()
        beginInterruption()
        addAsInterruptionObserver()
    }

    @cxx
    @implementation
    func endInterruptionRemote(_ mayResume: WebCore.AudioSession.MayResume) {
        removeAsInterruptionObserver()
        endInterruption(mayResume)
        addAsInterruptionObserver()
    }

    @cxx
    @implementation
    func setPreferredBufferSize(_ size: Int) {
        let preferredBufferSize = UInt64(truncatingIfNeeded: size)
        setConfiguration(\.preferredBufferSize, preferredBufferSize)
        RemoteAudioSessionProxyMessages.setPreferredBufferSize(
            on: ensureConnection().get(),
            to: 0,
            preferredBufferSize: preferredBufferSize
        )
    }

    @cxx
    @implementation
    func setSoundStageSize(_ size: WebCore.AudioSession.SoundStageSize) {
        setConfiguration(\.soundStageSize, size)
        RemoteAudioSessionProxyMessages.setSoundStageSize(
            on: ensureConnection().get(),
            to: 0,
            size: IPCTypes.AudioSessionSoundStageSize(size)
        )
    }

    // configuration() returns *m_configuration after ensuring the connection, which sets m_configuration, so the
    // reference is to this session's own engaged optional.
    fileprivate func setConfiguration<Value>(_ member: WritableKeyPath<WebKit.RemoteAudioSessionConfiguration, Value>, _ value: Value) {
        #if compiler(>=6.5)
        unsafe configurationMutating().pointee[keyPath: member] = value
        #else
        unsafe __configurationMutatingUnsafe().pointee[keyPath: member] = value
        #endif
    }
}

// The senders take IPCTypes' enums (WebCoreArgumentCodersMedia.serialization.in), each converted case by case.
// IPCTypes.AudioSessionCategory's init is RemoteAudioSessionProxyManager.swift's.
extension IPCTypes.AudioSessionMode {
    fileprivate init(_ mode: WebCore.AudioSessionMode) {
        switch mode {
        case .Default: self = .default
        case .VideoChat: self = .videoChat
        case .MoviePlayback: self = .moviePlayback
        @unknown default: preconditionFailure()
        }
    }
}

extension IPCTypes.RouteSharingPolicy {
    fileprivate init(_ policy: WebCore.RouteSharingPolicy) {
        switch policy {
        case .Default: self = .default
        case .LongFormAudio: self = .longFormAudio
        case .Independent: self = .independent
        case .LongFormVideo: self = .longFormVideo
        @unknown default: preconditionFailure()
        }
    }
}

extension IPCTypes.AudioSessionSoundStageSize {
    fileprivate init(_ size: WebCore.AudioSessionSoundStageSize) {
        switch size {
        case .Automatic: self = .automatic
        case .Small: self = .small
        case .Medium: self = .medium
        case .Large: self = .large
        @unknown default: preconditionFailure()
        }
    }
}

extension IPCTypes.AudioSessionMayResume {
    fileprivate init(_ mayResume: WebCore.AudioSessionMayResume) {
        self = mayResume == .Yes ? .yes : .no
    }
}

#endif
