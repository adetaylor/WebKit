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

#if USE_AUDIO_SESSION

import Testing
@_spi(WebKitGPU) import WebCore
import WebCore_Private.Core.AudioSession

// An observer that records each interruption it hears and runs what the test gives it from its call.
@MainActor
private final class RecordingObserver: AudioSessionObserver {
    let name: Swift.String
    var onBegin: (() -> Void)?
    private let record: (Swift.String) -> Void

    init(_ name: Swift.String, record: @escaping (Swift.String) -> Void) {
        self.name = name
        self.record = record
    }

    func beginAudioSessionInterruption() {
        record(name)
        onBegin?()
    }

    func endAudioSessionInterruption(mayResume: Bool) {
    }

    func audioSessionConfigurationDidChange() {
    }
}

// The observations a callback ends or starts, which a closure cannot capture by themselves since they cannot be copied.
@MainActor
private final class Observations {
    var first: AudioSessionObservation?
    var second: AudioSessionObservation?
    var third: AudioSessionObservation?
}

@MainActor
private func interruptSession() {
    WebCore.AudioSession.singleton().beginInterruptionForTesting()
    WebCore.AudioSession.singleton().endInterruptionForTesting()
}

@MainActor
@Suite(.serialized)
struct AudioSessionObserverTests {
    // An observer that drops its own observation and registers another from its call: the round it is in still tells the
    // observers it began with, and the next round tells the new one and not the dropped one.
    @Test
    func dropAndRegisterDuringCallback() {
        var heard: [Swift.String] = []
        let record = { (name: Swift.String) in heard.append(name) }

        let first = RecordingObserver("first", record: record)
        let second = RecordingObserver("second", record: record)
        let third = RecordingObserver("third", record: record)

        let observations = Observations()
        observations.first = observeAudioSession(first)
        observations.second = observeAudioSession(second)

        first.onBegin = {
            observations.first = nil
            observations.third = observeAudioSession(third)
        }

        interruptSession()
        #expect(heard == ["first", "second"])
        let firstEnded = observations.first == nil
        #expect(firstEnded)

        heard = []
        first.onBegin = nil
        interruptSession()
        #expect(heard == ["second", "third"])

        observations.second = nil
        observations.third = nil
    }

    // An observer whose last reference goes while its observation lives is not called, and its observation still ends.
    @Test
    func observerReleasedBeforeItsObservation() {
        var heard: [Swift.String] = []
        // The observer's one strong reference is this function's, so it goes when the function returns.
        func observeTemporaryObserver() -> AudioSessionObservation {
            observeAudioSession(RecordingObserver("released", record: { heard.append($0) }))
        }
        let observation = observeTemporaryObserver()

        interruptSession()
        #expect(heard.isEmpty)

        _ = consume observation
        interruptSession()
        #expect(heard.isEmpty)
    }

    // An observation that ends unregisters only its own observer.
    @Test
    func endingOneObservationKeepsTheOthers() {
        var heard: [Swift.String] = []
        let record = { (name: Swift.String) in heard.append(name) }
        let kept = RecordingObserver("kept", record: record)
        let ended = RecordingObserver("ended", record: record)

        let keptObservation = observeAudioSession(kept)
        let endedObservation = observeAudioSession(ended)
        _ = consume endedObservation

        interruptSession()
        #expect(heard == ["kept"])

        _ = consume keptObservation
    }
}

#endif // USE_AUDIO_SESSION
