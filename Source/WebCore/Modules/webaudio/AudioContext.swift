// Copyright (C) 2010 Google Inc. All rights reserved.
// Copyright (C) 2016-2026 Apple Inc. All rights reserved.
// Copyright (C) 2010-2014 Google Inc. All rights reserved.
// Copyright (C) 2016-2025 Apple Inc. All rights reserved.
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

internal import WebCore_Private.Core.ActiveDOMObject
internal import WebCore_Private.Core.AudioContext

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
internal import WebCore_Private.Core.AudioNode
internal import WebCore_Private.Core.AudioSession
internal import WebCore_Private.Core.BaseAudioContext
internal import WebCore_Private.Core.Document
internal import WebCore_Private.Core.Exception
internal import WebCore_Private.Core.ExceptionCode
internal import WebCore_Private.Core.MediaSessionManagerInterface
internal import WebCore_Private.Core.Page
internal import WebCore_Private.Core.PlatformMediaSession
internal import wtf.Core.text.WTFString

extension WebCore.BaseAudioContext {
    /// BaseAudioContext::isSupportedSampleRate().
    @cxx
    @implementation
    public static func isSupportedSampleRate(_ sampleRate: Float) -> Bool {
        sampleRate >= 3000 && sampleRate <= 384000
    }

    /// BaseAudioContext::eventTargetInterface().
    @cxx
    @implementation
    public func eventTargetInterface() -> WebCore.EventTargetInterfaceType {
        .BaseAudioContext
    }

    /// BaseAudioContext::checkScriptProcessorArguments(): refuses what createScriptProcessor() cannot build, first
    /// failure first.
    @cxx
    @implementation
    public static func checkScriptProcessorArguments(
        _ bufferSize: Int,
        _ numberOfInputChannels: Int,
        _ numberOfOutputChannels: Int
    ) -> WebCore.AudioNodeExceptionOrVoid {
        // W3C Editor's Draft 06 June 2017
        //  https://webaudio.github.io/web-audio-api/#widl-BaseAudioContext-createScriptProcessor-ScriptProcessorNode-unsigned-long-bufferSize-unsigned-long-numberOfInputChannels-unsigned-long-numberOfOutputChannels

        // The bufferSize parameter determines the buffer size in units of sample-frames. If it's not passed in,
        // or if the value is 0, then the implementation will choose the best buffer size for the given environment,
        // which will be constant power of 2 throughout the lifetime of the node. ... If the value of this parameter
        // is not one of the allowed power-of-2 values listed above, an IndexSizeError must be thrown.
        switch bufferSize {
        case 0, 256, 512, 1024, 2048, 4096, 8192, 16384:
            break
        default:
            return audioNodeException(.IndexSizeError, "Unsupported buffer size for ScriptProcessorNode")
        }

        // An IndexSizeError exception must be thrown if bufferSize or numberOfInputChannels or numberOfOutputChannels
        // are outside the valid range. It is invalid for both numberOfInputChannels and numberOfOutputChannels to be zero.
        // In this case an IndexSizeError must be thrown.

        if numberOfInputChannels == 0 && numberOfOutputChannels == 0 {
            return audioNodeException(
                .IndexSizeError,
                "numberOfInputChannels and numberOfOutputChannels cannot both be 0"
            )
        }

        // This parameter [numberOfInputChannels] determines the number of channels for this node's input. Values of
        // up to 32 must be supported. A NotSupportedError must be thrown if the number of channels is not supported.

        if numberOfInputChannels > maxNumberOfChannels {
            return audioNodeException(.IndexSizeError, "numberOfInputChannels exceeds maximum number of channels")
        }

        // This parameter [numberOfOutputChannels] determines the number of channels for this node's output. Values of
        // up to 32 must be supported. A NotSupportedError must be thrown if the number of channels is not supported.

        if numberOfOutputChannels > maxNumberOfChannels {
            return audioNodeException(.IndexSizeError, "numberOfOutputChannels exceeds maximum number of channels")
        }
        return WebCore.AudioNodeExceptionOrVoid()
    }

    /// BaseAudioContext::scriptProcessorBufferSize(): the buffer size a ScriptProcessorNode gets.
    @cxx
    @implementation
    public static func scriptProcessorBufferSize(_ bufferSize: Int) -> Int {
        if bufferSize != 0 {
            return bufferSize
        }

        #if USE_AUDIO_SESSION
        // Pick a value between 256 (2^8) and 16384 (2^14), based on the buffer size of the current AudioSession.
        // Guard against a zero session buffer size: std::log2(0) is -infinity, and converting that to size_t is undefined behavior.
        let sessionBufferSize = WebCore.AudioSession.singleton().bufferSize()
        let logarithm = sessionBufferSize == 0 ? 0 : Int.bitWidth - 1 - sessionBufferSize.leadingZeroBitCount
        return 1 << max(8, min(14, logarithm))
        #else
        return 2048
        #endif
    }
}

extension WebCore.AudioContext {
    /// AudioContext::isPlaying().
    @cxx
    @implementation
    public func isPlaying() -> Bool {
        state() == .Running
    }

    /// AudioContext::virtualHasPendingActivity().
    @cxx
    @implementation
    public func virtualHasPendingActivity() -> Bool {
        !isClosed()
    }

    /// AudioContext::mediaCanStart().
    @cxx
    @implementation
    public func mediaCanStart(_ document: WebCore.Document) {
        assert(isContextDocument(document))
        removeBehaviorRestriction(
            WebCore.AudioContext.BehaviorRestrictions(
                WebCore.AudioContext.BehaviorRestrictionFlags.RequirePageConsentForAudioStartRestriction
            )
        )
        mayResumePlayback(true)
    }

    /// AudioContext::constructCommon().
    @cxx
    @implementation
    public func constructCommon() {
        guard let document = document() else {
            preconditionFailure("an audio context is constructed with its document")
        }
        if document.page()?.requiresUserGestureForAudioPlayback() ?? true {
            addBehaviorRestriction(
                WebCore.AudioContext.BehaviorRestrictions(
                    WebCore.AudioContext.BehaviorRestrictionFlags.RequireUserGestureForAudioStartRestriction
                )
            )
        }

        #if WTF_PLATFORM_COCOA
        addBehaviorRestriction(
            WebCore.AudioContext.BehaviorRestrictions(
                WebCore.AudioContext.BehaviorRestrictionFlags.RequirePageConsentForAudioStartRestriction
            )
        )
        #endif
    }

    /// AudioContext::suspend(ReasonForSuspension).
    ///
    /// Not marked override: the virtual belongs to ActiveDOMObject, a base Swift does not import.
    @cxx
    @implementation
    public func suspend(_ reason: WebCore.ReasonForSuspension) {
        if isClosed() || wasSuspendedByScript() {
            return
        }

        mediaSession().beginInterruption(.PlaybackSuspended)
        document()?.updateIsPlayingMedia()
    }

    /// AudioContext::resume().
    @cxx
    @implementation
    public func resume() {
        if isClosed() || wasSuspendedByScript() {
            return
        }

        mediaSession().endInterruption(WebCore.PlatformMediaSessionEndInterruptionFlagsSet(.MayResumePlaying))
        document()?.updateIsPlayingMedia()
    }

    /// AudioContext::defaultDestinationWillBecomeConnected().
    @cxx
    @implementation
    public func defaultDestinationWillBecomeConnected() {
        // We might need to interrupt if we previously overrode a background interruption.
        if let manager = document()?.page()?.mediaSessionManagerIfExists(),
            !manager.isApplicationInBackground() || mediaSession().state() == .Interrupted
        {
            manager.updateNowPlayingInfoIfNecessary()
            return
        }

        // We end the overriden interruption (if any) to get the right count of interruptions and start a new interruption.
        mediaSession().endInterruption(WebCore.PlatformMediaSessionEndInterruptionFlagsSet(.NoFlags))

        setCanOverrideBackgroundPlaybackRestriction(false)
        mediaSession().beginInterruption(.EnteringBackground)
        setCanOverrideBackgroundPlaybackRestriction(true)
    }
}
