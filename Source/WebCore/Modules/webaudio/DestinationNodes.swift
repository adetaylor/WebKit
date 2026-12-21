// Copyright (C) 2011 Google Inc. All rights reserved.
// Copyright (C) 2020-2021 Apple Inc. All rights reserved.
// Copyright (C) 2026 Apple Inc. All rights reserved.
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
internal import WebCore_Private.Core.AudioContext
internal import WebCore_Private.Core.AudioDestination
internal import WebCore_Private.Core.AudioDestinationNode
internal import WebCore_Private.Core.AudioIOCallback
internal import WebCore_Private.Core.AudioNode
internal import WebCore_Private.Core.AudioNodeInput
internal import WebCore_Private.Core.DefaultAudioDestinationNode
internal import WebCore_Private.Core.Exception
internal import WebCore_Private.Core.ExceptionCode
internal import WebCore_Private.Core.Logging
internal import wtf

extension WebCore.DefaultAudioDestinationNode {
    /// ALWAYS_LOG(LOGIDENTIFIER, message), where function is the C++ member's name.
    private func logAlways(_ function: Swift.String, _ message: @autoclosure () -> Swift.String = "") {
        #if !RELEASE_LOG_DISABLED
        WTF.LogContext(logger: self.logger(), channel: WebCore.LogChannel.Media(), className: logClassName(), identifier: logIdentifier())
            .always("\(message())", function: function)
        #endif
    }

    /// The device, which the node holds from initialize() to uninitialize().
    private var createdDestination: WebCore.AudioDestination {
        guard let destination = m_destination.get() else {
            preconditionFailure("The audio destination is used outside initialize() and uninitialize()")
        }
        return destination
    }

    /// Main thread: AudioContext initializes the node when it is created, and the destructor and close() uninitialize it.
    @cxx
    @implementation
    public override func initialize() {
        assert(WTF.isMainThread())
        if isInitialized() {
            return
        }
        logAlways("initialize")

        createDestination()
        unsafe super.initialize() // U5(main thread): this entry runs there
    }

    /// Main thread.
    @cxx
    @implementation
    public override func uninitialize() {
        assert(WTF.isMainThread())
        if !isInitialized() {
            return
        }

        logAlways("uninitialize")
        clearDestination()
        m_numberOfInputChannels = 0

        unsafe super.uninitialize() // U5(main thread): this entry runs there
    }

    @cxx
    @implementation
    private func clearDestination() {
        let destination = createdDestination
        if m_wasDestinationStarted {
            destination.stop(consuming: .init { _ in })
            m_wasDestinationStarted = false
        }
        destination.clearCallback()
        m_destination = .init()
    }

    /// Main thread: stops the destination and creates it again, restarting it if it was started.
    @cxx
    @implementation
    public func recreateDestination() {
        let wasDestinationStarted = m_wasDestinationStarted
        clearDestination()
        createDestination()
        if wasDestinationStarted {
            m_wasDestinationStarted = true
            createdDestination.start(consuming: dispatchToRenderThreadFunction(), consuming: .init { _ in })
        }
    }

    @cxx
    @implementation
    public override func restartRendering() {
        if !m_wasDestinationStarted {
            return
        }

        let destination = createdDestination
        destination.stop(consuming: .init { _ in })
        destination.start(consuming: dispatchToRenderThreadFunction(), consuming: .init { _ in })
    }

    /// The most channels the device takes: what the override of maxChannelCount() below returns, and the limit
    /// setChannelCount() checks, taken in one place.
    private var deviceMaxChannelCount: UInt32 {
        UInt32(truncatingIfNeeded: WebCore.AudioDestination.maxChannelCount())
    }

    @cxx
    @implementation
    public override func maxChannelCount() -> UInt32 {
        deviceMaxChannelCount
    }

    @cxx
    @implementation
    public override func setChannelCount(_ channelCount: UInt32) -> WebCore.AudioNodeExceptionOrVoid {
        // The channelCount for the input to this node controls the actual number of channels we
        // send to the audio hardware. It can only be set depending on the maximum number of
        // channels supported by the hardware.

        assert(WTF.isMainThread())
        logAlways("setChannelCount", "\(channelCount)")

        if channelCount > deviceMaxChannelCount {
            return audioNodeException(.IndexSizeError, "Channel count exceeds maximum limit")
        }

        let oldChannelCount = self.channelCount()
        let result = super.setChannelCount(channelCount)
        if result.hasException() {
            return result
        }

        if self.channelCount() != oldChannelCount && isInitialized() {
            recreateDestination()
        }

        return WebCore.AudioNodeExceptionOrVoid()
    }

    /// The destination's frames per buffer, 0 when there is no destination.
    @cxx
    @implementation
    public func framesPerBuffer() -> UInt32 {
        guard let destination = m_destination.get() else {
            return 0
        }
        return destination.framesPerBuffer()
    }

    /// The destination's output latency, zero when there is no destination.
    @cxx
    @implementation
    public func outputLatency() -> WTF.MediaTime {
        guard let destination = m_destination.get() else {
            return WTF.MediaTime.zero
        }
        return destination.outputLatency()
    }

    /// Main thread: AudioContext and AudioNode::connect() ask whether the destination has an input connection.
    @cxx
    @implementation
    public func isConnected() -> Bool {
        // Safety: numberOfConnections() must not run on the audio thread, and this entry runs on the main thread.
        (unsafe input(0)?.numberOfConnections() ?? 0) > 0 // U5(main thread): this entry runs there
    }

    /// The audio thread, from render().
    @cxx
    @implementation
    public func setIsSilent(_ isSilent: Bool) {
        if m_isSilent == isSilent {
            return
        }

        m_isSilent = isSilent
        updateIsEffectivelyPlayingAudio()
    }

    /// The device's callback thread.
    @cxx
    @implementation
    public func isPlayingDidChange() {
        updateIsEffectivelyPlayingAudio()
    }

    private func updateIsEffectivelyPlayingAudio() {
        let isEffectivelyPlayingAudio =
            if let destination = m_destination.get() {
                destination.isPlaying() && !m_isSilent
            } else {
                false
            }
        if m_isEffectivelyPlayingAudio == isEffectivelyPlayingAudio {
            return
        }

        m_isEffectivelyPlayingAudio = isEffectivelyPlayingAudio
        context().isPlayingAudioDidChange()
    }
}
