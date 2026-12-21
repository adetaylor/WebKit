/*
 * Copyright (C) 2014-2021 Apple Inc. All rights reserved.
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

#include "config.h"
#include "PlatformMediaSession.h"

#if ENABLE(VIDEO) || ENABLE(WEB_AUDIO)

#include "EventTarget.h"
#include "HTMLMediaElement.h"
#include "Logging.h"
#include "MediaPlayer.h"
#include "NowPlayingInfo.h"
#include "PlatformMediaSessionManager.h"
#include <wtf/MediaTime.h>
#include <wtf/RunLoop.h>
#include <wtf/RuntimeApplicationChecks.h>
#include <wtf/TZoneMallocInlines.h>
#include <wtf/text/MakeString.h>

namespace WebCore {

WTF_MAKE_TZONE_ALLOCATED_IMPL(PlatformMediaSession);

PlatformMediaSession::~PlatformMediaSession()
{
    setActive(false);
}

Ref<GenericPromise> PlatformMediaSession::clientWillBeginPlayback()
{
    if (m_notifyingClient)
        return GenericPromise::createAndResolve();

    ALWAYS_LOG(LOGIDENTIFIER, "state = ", m_state);

    // If we're already in Playing state, a prior admission already succeeded.
    // Skip re-running sessionWillBeginPlayback (which would re-do setCurrentSession
    // and ConcurrentCheck at completion time, potentially reordering session state
    // when async admissions interleave with the redundant clientWillBeginPlayback
    // call from updatePlayState).
    if (state() == State::Playing)
        return GenericPromise::createAndResolve();

    RefPtr manager = sessionManager();
    if (!manager)
        return GenericPromise::createAndReject();

    // m_preparingToPlay tracks "play is still intended". It is cleared by
    // processClientWillPausePlayback if pause() is called while admission is
    // in flight, and by commitPlaybackAdmission() once the manager's admission
    // settles successfully.
    m_preparingToPlay = true;

    return manager->sessionWillBeginPlayback(*this)->whenSettled(RunLoop::mainSingleton(), [weakThis = WeakPtr { *this }](auto&& result) {
        RefPtr protectedThis = weakThis.get();
        if (!protectedThis)
            return GenericPromise::createAndReject();

        if (!result) {
            protectedThis->m_preparingToPlay = false;
            if (protectedThis->state() == State::Interrupted)
                protectedThis->m_stateToRestore = State::Playing;
            return GenericPromise::createAndReject();
        }

        return GenericPromise::createAndResolve();
    });
}

#if !RELEASE_LOG_DISABLED
void PlatformMediaSession::logFromSwift(const String& method, const String& message) const
{
    auto methodUTF8 = method.ascii();
    ALWAYS_LOG(Logger::LogSiteIdentifier(logClassName(), methodUTF8.data(), logIdentifier()), message);
}
#endif

void PlatformMediaSession::didReceiveRemoteControlCommand(RemoteControlCommandType command, const PlatformMediaSession::RemoteCommandArgument& argument)
{
    ALWAYS_LOG(LOGIDENTIFIER, command);

    protect(client())->didReceiveRemoteControlCommand(command, argument);
}

WeakPtr<PlatformMediaSessionInterface> PlatformMediaSession::selectBestMediaSession(const Vector<WeakPtr<PlatformMediaSessionInterface>>& sessions, PlaybackControlsPurpose purpose)
{
    return protect(client())->selectBestMediaSession(sessions, purpose);
}

#if !RELEASE_LOG_DISABLED
const Logger& PlatformMediaSession::logger() const
{
    return protect(client())->logger();
}

uint64_t PlatformMediaSession::logIdentifier() const
{
    return protect(client())->logIdentifier();
}

WTFLogChannel& PlatformMediaSession::logChannel() const
{
    return LogMedia;
}
#endif

} // namespace WebCore

#endif // ENABLE(VIDEO) || ENABLE(WEB_AUDIO)
