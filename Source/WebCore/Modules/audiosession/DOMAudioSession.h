/*
 * Copyright (C) 2022 Apple Inc. All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
 * AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
 * THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
 * BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
 * CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
 * SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
 * INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
 * CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
 * THE POSSIBILITY OF SUCH DAMAGE.
 */

#pragma once

#if ENABLE(DOM_AUDIO_SESSION)

#include <WebCore/ActiveDOMObject.h>
#include <WebCore/AudioSession.h>
#include <WebCore/ContextDestructionObserver.h>
#include <WebCore/EventTarget.h>
#include <WebCore/EventTargetInterfaces.h>
#include <WebCore/ExceptionOr.h>
#include <wtf/RefCounted.h>
#include <wtf/TZoneMallocInlines.h>

namespace WebCore {

class Document;

enum class DOMAudioSessionType : uint8_t { Auto, Playback, Transient, TransientSolo, Ambient, PlayAndRecord };
enum class DOMAudioSessionState : uint8_t { Inactive, Active, Interrupted };

// FIXME: Remove this when Swift can name a C++ template specialization without a using declaration.
using DOMAudioSessionExceptionOrVoid = ExceptionOr<void>;

class SWIFT_PRIVATE_FILEID("WebCore/DOMAudioSession.swift") DOMAudioSession final : public RefCounted<DOMAudioSession>, public ActiveDOMObject, public EventTarget, public AudioSessionInterruptionObserver {
    WTF_MAKE_TZONE_ALLOCATED(DOMAudioSession);
public:
    USING_CAN_MAKE_WEAKPTR(EventTarget);

    SWIFT_UNSAFE void ref() const final { RefCounted::ref(); }
    SWIFT_UNSAFE void deref() const final { RefCounted::deref(); }

    static Ref<DOMAudioSession> create(ScriptExecutionContext*);
    ~DOMAudioSession();

    using Type = DOMAudioSessionType;
    using State = DOMAudioSessionState;

    DOMAudioSessionExceptionOrVoid setType(Type);
    Type type() const;

    // Applies the category override a type implies to this process's audio session. Called when the
    // type set by another process's document arrives through DocumentSyncData, so that every process
    // of the page computes its category with the same override.
    static void applyTypeToAudioSessionCategoryOverride(Type);
    State state() const;

    void topDocumentAudioSessionStateChanged();

private:
    explicit DOMAudioSession(ScriptExecutionContext*);

    // EventTarget
    EventTargetInterfaceType eventTargetInterface() const final;
    NODELETE ScriptExecutionContext* scriptExecutionContext() const final;
    void refEventTarget() final { ref(); }
    void derefEventTarget() final { deref(); }

    // ActiveDOMObject
    NODELETE void stop() final;
    bool virtualHasPendingActivity() const final;

    // InterruptionObserver
    void beginAudioSessionInterruption() final;
    void endAudioSessionInterruption(AudioSession::MayResume) final;
    void audioSessionActiveStateChanged() final;

    // FIXME: Downcast in Swift when Swift can downcast a reference-counted C++ class.
    Document* document() const;

    // FIXME: Queue the task from Swift when a Swift closure can be a WebCore task.
    void queueStateChangeTask(State);
    void runQueuedStateChange(State);
    // FIXME: Dispatch the event from Swift when Swift can pass a Ref<Event> to the event dispatch.
    void dispatchStateChangeEvent();

    bool m_hasScheduleStateChangeEvent { false };
    mutable std::optional<State> m_state;
};

} // namespace WebCore

SPECIALIZE_TYPE_TRAITS_EVENTTARGET(DOMAudioSession)

#endif // ENABLE(DOM_AUDIO_SESSION)
