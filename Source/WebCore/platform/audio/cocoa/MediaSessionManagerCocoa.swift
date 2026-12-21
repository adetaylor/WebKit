// Copyright (C) 2013-2026 Apple Inc. All rights reserved.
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

#if USE_AUDIO_SESSION && WTF_PLATFORM_COCOA

internal import WebCore_Private.Core.MediaSessionManagerCocoa

extension WebCore.MediaSessionManagerCocoa {
    /// Updates the session status once an admission completes.
    @cxx
    @implementation
    public override func sessionDidCompleteAdmission(_: WebCore.PlatformMediaSessionInterface) {
        scheduleSessionStatusUpdate()
    }

    /// Updates the session status once a remote scrub ends.
    @cxx
    @implementation
    public override func sessionDidEndRemoteScrubbing(_: WebCore.PlatformMediaSessionInterface) {
        scheduleSessionStatusUpdate()
    }

    /// Updates the session status when a client's characteristics change.
    @cxx
    @implementation
    public override func clientCharacteristicsChanged(_: WebCore.PlatformMediaSessionInterface, _: Bool) {
        scheduleSessionStatusUpdate()
    }

    /// Does nothing here; a platform's manager overrides it to follow the active now playing session.
    @cxx
    @implementation
    public func activeNowPlayingSessionChanged(_: WebCore.PlatformMediaSessionInterface?) {
    }

    /// The now playing info's update interval, in seconds.
    @cxx
    @implementation
    public override func nowPlayingUpdateInterval() -> Double {
        m_nowPlayingUpdateInterval.value()
    }

    /// Logs, then does the base's work, then updates the session status.
    @cxx
    @implementation
    public override func sessionCanProduceAudioChanged() {
        logCocoaSessionCanProduceAudioChanged()
        super.sessionCanProduceAudioChanged()
        scheduleSessionStatusUpdate()
    }
}

#endif // USE_AUDIO_SESSION && WTF_PLATFORM_COCOA
