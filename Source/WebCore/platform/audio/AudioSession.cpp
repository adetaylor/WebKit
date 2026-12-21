/*
 * Copyright (C) 2013-2019 Apple Inc. All rights reserved.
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
#include "AudioSession.h"

#if USE(AUDIO_SESSION)

#include "Logging.h"
#include "NotImplemented.h"
#include <wtf/LoggerHelper.h>
#include <wtf/NativePromise.h>
#include <wtf/NeverDestroyed.h>
#include <wtf/RunLoop.h>
#include <wtf/TZoneMallocInlines.h>

#if PLATFORM(MAC)
#include "AudioSessionMac.h"
#endif

#if PLATFORM(IOS_FAMILY)
#include "AudioSessionIOS.h"
#endif

namespace WebCore {

WTF_MAKE_TZONE_ALLOCATED_IMPL(AudioSession);

std::atomic<bool> s_shouldManageAudioSessionCategory { false };
static bool s_mediaPlaybackEnabled { false };

bool AudioSession::shouldManageAudioSessionCategory()
{
    return s_shouldManageAudioSessionCategory.load();
}

void AudioSession::setShouldManageAudioSessionCategory(bool flag)
{
    s_shouldManageAudioSessionCategory.store(flag);
}

NODELETE static RefPtr<AudioSession>& sharedAudioSession()
{
    static NeverDestroyed<RefPtr<AudioSession>> session;
    return session.get();
}

static Ref<AudioSession>& dummyAudioSession()
{
    static NeverDestroyed<Ref<AudioSession>> dummySession = AudioSession::create();
    return dummySession.get();
}

NODELETE static WeakHashSet<AudioSession::ChangedObserver>& audioSessionChangedObservers()
{
    static NeverDestroyed<WeakHashSet<AudioSession::ChangedObserver>> observers;
    return observers;
}

bool AudioSession::enableMediaPlayback()
{
    if (s_mediaPlaybackEnabled)
        return false;

    s_mediaPlaybackEnabled = true;
    return true;
}

Ref<AudioSession> AudioSession::create()
{
#if PLATFORM(MAC)
    return AudioSessionMac::create();
#elif PLATFORM(IOS_FAMILY)
    return AudioSessionIOS::create();
#else
    return AudioSession::create();
#endif
}

AudioSession::AudioSession() = default;
AudioSession::~AudioSession() = default;

AudioSession& AudioSession::singleton()
{
    if (!s_mediaPlaybackEnabled)
        return dummyAudioSession();

    if (!sharedAudioSession())
        setSharedSession(AudioSession::create());

    return *sharedAudioSession();
}

void AudioSession::setSharedSession(Ref<AudioSession>&& session)
{
    sharedAudioSession() = session.copyRef();

    audioSessionChangedObservers().forEach([session] (auto& observer) {
        observer(session);
    });
}

void AudioSession::addAudioSessionChangedObserver(const ChangedObserver& observer)
{
    ASSERT(!audioSessionChangedObservers().contains(observer));
    audioSessionChangedObservers().add(observer);

    if (sharedAudioSession())
        observer(Ref { *sharedAudioSession() });
}

Ref<AudioSession::SetActivePromise> AudioSession::tryToSetActive(bool active)
{
    bool previousIsActive = isActive();
    bool previousIsInterrupted = m_isInterrupted;
    auto logSiteIdentifier = LOGIDENTIFIER;
    return tryToSetActiveInternal(active)->whenSettled(RunLoop::mainSingleton(),
        [this, protectedThis = Ref { *this }, active, previousIsActive, previousIsInterrupted, logSiteIdentifier](auto&& result) mutable -> Ref<SetActivePromise> {
            if (!result)
                return SetActivePromise::createAndReject();
            ALWAYS_LOG(logSiteIdentifier, "is active = ", active, ", previousIsActive = ", previousIsActive);
            bool hasActiveChanged = previousIsActive != active;
            m_active = active;
            if (active && hasActiveChanged)
                ++m_activationCountForTesting;
            if (m_isInterrupted && m_active && previousIsInterrupted)
                endInterruption(MayResume::Yes);
            if (hasActiveChanged)
                activeStateChanged();
            return SetActivePromise::createAndResolve();
        });
}

Ref<AudioSession::ActivationCountPromise> AudioSession::systemActivationCountForTesting()
{
    return ActivationCountPromise::createAndResolve(activationCountForTesting());
}

NODELETE static WeakHashSet<AudioSessionInterruptionObserver>& audioSessionInterruptionObserversSingleton()
{
    static NeverDestroyed<WeakHashSet<AudioSessionInterruptionObserver>> audioSessionInterruptionObservers;
    return audioSessionInterruptionObservers.get();
}

void AudioSession::tryToSetActive(bool active, CompletionHandler<void(bool)>&& completionHandler)
{
    tryToSetActive(active)->whenSettled(RunLoop::mainSingleton(), [completionHandler = WTF::move(completionHandler)](auto&& result) mutable {
        completionHandler(!!result);
    });
}

AudioSessionRoutingArbitrationCallbacks* AudioSessionRoutingArbitrationCallbacks::create(BeginCallback&& begin, LeaveCallback&& leave, CanLogCallback&& canLog)
{
    return &adoptRef(*new AudioSessionRoutingArbitrationCallbacks(WTF::move(begin), WTF::move(leave), WTF::move(canLog))).leakRef();
}

AudioSessionRoutingArbitrationCallbacks::AudioSessionRoutingArbitrationCallbacks(BeginCallback&& begin, LeaveCallback&& leave, CanLogCallback&& canLog)
    : m_begin(WTF::move(begin))
    , m_leave(WTF::move(leave))
    , m_canLog(WTF::move(canLog))
    , m_logIdentifier(LoggerHelper::uniqueLogIdentifier())
{
}

void AudioSessionRoutingArbitrationCallbacks::beginRoutingArbitrationWithCategory(AudioSession::CategoryType category, ArbitrationCallback&& callback)
{
    m_begin(category, CallbackBox::create(WTF::move(callback)).ptr());
}

void AudioSession::addInterruptionObserver(AudioSessionInterruptionObserver& observer)
{
    audioSessionInterruptionObserversSingleton().add(observer);
}

void AudioSession::removeInterruptionObserver(AudioSessionInterruptionObserver& observer)
{
    audioSessionInterruptionObserversSingleton().remove(observer);
}

void AudioSession::notifyInterruptionObserversOfBegin()
{
    for (Ref observer : audioSessionInterruptionObserversSingleton())
        observer->beginAudioSessionInterruption();
}

void AudioSession::notifyInterruptionObserversOfEnd(MayResume mayResume)
{
    for (Ref observer : copyToVectorOf<Ref<AudioSessionInterruptionObserver>>(audioSessionInterruptionObserversSingleton()))
        observer->endAudioSessionInterruption(mayResume);
}

void AudioSession::activeStateChanged()
{
    for (Ref observer : audioSessionInterruptionObserversSingleton())
        observer->audioSessionActiveStateChanged();
}

void AudioSession::setCategory(CategoryType, Mode, RouteSharingPolicy)
{
    notImplemented();
}

AudioSession::CategoryType AudioSession::category() const
{
    notImplemented();
    return AudioSession::CategoryType::None;
}

AudioSession::Mode AudioSession::mode() const
{
    notImplemented();
    return AudioSession::Mode::Default;
}

float AudioSession::sampleRate() const
{
    notImplemented();
    return 0;
}

size_t AudioSession::bufferSize() const
{
    notImplemented();
    return 0;
}

size_t AudioSession::numberOfOutputChannels() const
{
    notImplemented();
    return 0;
}

size_t AudioSession::maximumNumberOfOutputChannels() const
{
    notImplemented();
    return 0;
}

Ref<AudioSession::SetActivePromise> AudioSession::tryToSetActiveInternal(bool)
{
    notImplemented();
    return SetActivePromise::createAndResolve();
}

size_t AudioSession::preferredBufferSize() const
{
    notImplemented();
    return 0;
}

void AudioSession::setPreferredBufferSize(size_t)
{
    notImplemented();
}

String AudioSession::routingContextUID() const
{
    return emptyString();
}

void AudioSession::audioOutputDeviceChanged()
{
    notImplemented();
}

void AudioSession::addConfigurationChangeObserver(AudioSessionConfigurationChangeObserver&)
{
    notImplemented();
}

void AudioSession::removeConfigurationChangeObserver(AudioSessionConfigurationChangeObserver&)
{
    notImplemented();
}

void AudioSession::setIsPlayingToBluetoothOverride(std::optional<bool>)
{
    notImplemented();
}

Logger& AudioSession::logger()
{
    if (!m_logger)
        lazyInitialize(m_logger, Logger::create(this));

    return *m_logger;
}

WTFLogChannel& AudioSession::logChannel() const
{
    return LogMedia;
}

#if !RELEASE_LOG_DISABLED
bool AudioSession::shouldLogFromSwift(WTFLogLevel level)
{
    return logger().willLog(logChannel(), level, std::nullopt);
}

void AudioSession::logFromSwift(WTFLogLevel level, const String& function, uint64_t identifier, const String& message)
{
    auto& channel = logChannel();
    auto functionUTF8 = function.ascii();
    auto site = Logger::LogSiteIdentifier(logClassName(), functionUTF8.data(), identifier);
    switch (level) {
    case WTFLogLevel::Always: logger().logAlways(channel, site, message); break;
    case WTFLogLevel::Error: logger().error(channel, site, message); break;
    case WTFLogLevel::Warning: logger().warning(channel, site, message); break;
    case WTFLogLevel::Info: logger().info(channel, site, message); break;
    case WTFLogLevel::Debug: logger().debug(channel, site, message); break;
    }
}
#endif

}

#endif // USE(AUDIO_SESSION)
