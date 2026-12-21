/*
 * Copyright (C) 2020 Apple Inc. All rights reserved.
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
#include "RemoteAudioSession.h"

#if ENABLE(GPU_PROCESS) && USE(AUDIO_SESSION)

#include "GPUConnectionToWebProcessMessages.h"
#include "GPUProcessProxy.h"
#include "RemoteAudioSessionMessages.h"
#include "RemoteAudioSessionProxyMessages.h"
#include "WebProcess.h"
#include <WebCore/PlatformMediaSessionManager.h>
#include <wtf/Borrow.h>
#include <wtf/RunLoop.h>
#include <wtf/TZoneMallocInlines.h>

namespace WebKit {

using namespace WebCore;

WTF_MAKE_TZONE_ALLOCATED_IMPL(RemoteAudioSession);

Ref<RemoteAudioSession> RemoteAudioSession::create(WebProcess& webProcess)
{
    return adoptRef(*new RemoteAudioSession(webProcess));
}

RemoteAudioSession::RemoteAudioSession(WebProcess& webProcess)
    : m_webProcess(webProcess)
{
    AudioSession::addInterruptionObserver(*this);
}

RemoteAudioSession::~RemoteAudioSession()
{
    if (auto gpuProcessConnection = m_gpuProcessConnection.get())
        removeAsMessageReceiver(*gpuProcessConnection);

    AudioSession::removeInterruptionObserver(*this);
}

void RemoteAudioSession::removeAsMessageReceiver(GPUProcessConnection& connection)
{
    connection.messageReceiverMap().removeMessageReceiver(Messages::RemoteAudioSession::messageReceiverName());
}

Ref<IPC::Connection> RemoteAudioSession::ensureConnection()
{
    RefPtr gpuProcessConnection = m_gpuProcessConnection.get();
    if (!gpuProcessConnection) {
        gpuProcessConnection = WebProcess::singleton().ensureGPUProcessConnection();
        m_gpuProcessConnection = gpuProcessConnection;
        gpuProcessConnection->addClient(*this);
        gpuProcessConnection->messageReceiverMap().addMessageReceiver(Messages::RemoteAudioSession::messageReceiverName(), *this);

        auto sendResult = ensureConnection()->sendSync(Messages::GPUConnectionToWebProcess::EnsureAudioSession(), { });
        std::tie(m_configuration) = sendResult.takeReplyOr(RemoteAudioSessionConfiguration { });
    }
    return gpuProcessConnection->connection();
}

const RemoteAudioSessionConfiguration& RemoteAudioSession::configuration() const
{
    if (!m_configuration)
        const_cast<RemoteAudioSession*>(this)->ensureConnection();
    return *m_configuration;
}

RemoteAudioSessionConfiguration& RemoteAudioSession::configuration()
{
    if (!m_configuration)
        ensureConnection();
    return *m_configuration;
}

Ref<AudioSession::SetActivePromise> RemoteAudioSession::tryToSetActiveInternal(bool active)
{
    if (active && m_isInterruptedForTesting)
        return SetActivePromise::createAndReject();

    SetActivePromise::Producer producer;
    Ref<SetActivePromise> promise = producer.promise();

    // Coalesce same-state requests against the tail of the chain; different-state
    // requests append a new entry. We keep at most one IPC in flight at a time so
    // ordering is preserved even when the underlying activation becomes truly
    // non-blocking.
    if (!m_pendingActivationChain.isEmpty() && m_pendingActivationChain.last().active == active) {
        m_pendingActivationChain.last().waiters.append(WTF::move(producer));
        return promise;
    }

    PendingActivation entry { active, { } };
    entry.waiters.append(WTF::move(producer));
    m_pendingActivationChain.append(WTF::move(entry));

    // Optimistically reflect the requested state so JS observers (e.g.
    // internals.audioSessionActive()) see the new value without waiting for the
    // IPC round-trip. The base class whenSettled callback sets m_active again
    // before calling activeStateChanged(), so activeStateChanged() always sees
    // the correct state regardless of later optimistic updates from enqueued
    // deactivations. Reverted to !active on IPC failure in sendNextActivationIPC.
    setActive(active);

    sendNextActivationIPC();
    return promise;
}

void RemoteAudioSession::sendNextActivationIPC()
{
    if (m_activationIPCInFlight || m_pendingActivationChain.isEmpty())
        return;

    bool active = m_pendingActivationChain.first().active;
    m_activationIPCInFlight = true;

    auto processResult = [this, protectedThis = Ref { *this }, active](bool succeeded) mutable {
        ASSERT(!m_pendingActivationChain.isEmpty() && m_pendingActivationChain.first().active == active);
        auto pending = m_pendingActivationChain.takeFirst();
        m_activationIPCInFlight = false;

        if (!succeeded)
            setActive(!active); // revert optimistic update
        sendNextActivationIPC();

        for (auto& waiter : borrow(pending.waiters)) {
            if (succeeded)
                waiter.resolve();
            else
                waiter.reject();
        }
    };

    bool useAsyncIPC = WebProcess::singleton().sharedPreferencesForWebProcessValue().asyncAudioSessionActivationEnabled;
    if (useAsyncIPC) {
        ensureConnection()->sendWithPromisedReply(
            Messages::RemoteAudioSessionProxy::TryToSetActive(active)
        )->whenSettled(RunLoop::mainSingleton(),
            [processResult = WTF::move(processResult)](auto&& result) mutable {
                processResult(result.has_value() && *result);
            });
    } else {
        auto sendResult = ensureConnection()->sendSync(Messages::RemoteAudioSessionProxy::TryToSetActiveSync(active), { });
        auto [succeeded] = sendResult.takeReplyOr(false);
        processResult(succeeded);
    }
}

void RemoteAudioSession::addConfigurationChangeObserver(AudioSessionConfigurationChangeObserver& observer)
{
    m_configurationChangeObservers.add(observer);
}

void RemoteAudioSession::removeConfigurationChangeObserver(AudioSessionConfigurationChangeObserver& observer)
{
    m_configurationChangeObservers.remove(observer);
}

void RemoteAudioSession::notifyConfigurationChangeObservers(bool mutedStateChanged, bool bufferSizeChanged, bool sampleRateChanged, bool routingContextUIDChanged)
{
    m_configurationChangeObservers.forEach([&](auto& observer) {
        if (mutedStateChanged)
            observer.hardwareMutedStateDidChange(*this);

        if (bufferSizeChanged)
            observer.bufferSizeDidChange(*this);

        if (sampleRateChanged)
            observer.sampleRateDidChange(*this);

        if (routingContextUIDChanged)
            observer.routingContextUIDDidChange(*this);
    });

    if (!mutedStateChanged && !bufferSizeChanged && !sampleRateChanged && !routingContextUIDChanged)
        return;

    Ref protectedProcess = m_webProcess;
    if (!protectedProcess->sharedPreferencesForWebProcessValue().remoteMediaSessionManagerEnabled)
        return;

    protectedProcess->remoteAudioSessionConfigurationChanged(*m_configuration);
}

Ref<AudioSession::CategoryPromise> RemoteAudioSession::systemCategoryForTesting()
{
    return ensureConnection()->sendWithPromisedReply(Messages::RemoteAudioSessionProxy::SystemCategoryForTesting())->whenSettled(RunLoop::mainSingleton(),
        [](auto&& result) -> Ref<CategoryPromise> {
            if (!result)
                return CategoryPromise::createAndReject();
            return CategoryPromise::createAndResolve(*result);
        });
}

Ref<AudioSession::ActivationCountPromise> RemoteAudioSession::systemActivationCountForTesting()
{
    return ensureConnection()->sendWithPromisedReply(Messages::RemoteAudioSessionProxy::SystemActivationCountForTesting())->whenSettled(RunLoop::mainSingleton(),
        [](auto&& result) {
            if (!result)
                return ActivationCountPromise::createAndReject();
            return ActivationCountPromise::createAndResolve(*result);
        });
}

void RemoteAudioSession::setSceneIdentifier(const String& sceneIdentifier)
{
    configuration().sceneIdentifier = sceneIdentifier;
    ensureConnection()->send(Messages::RemoteAudioSessionProxy::SetSceneIdentifier(sceneIdentifier), { });
}

}

#endif
