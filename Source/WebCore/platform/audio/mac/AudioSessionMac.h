/*
 * Copyright (C) 2021 Apple Inc. All rights reserved.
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

#if USE(AUDIO_SESSION) && PLATFORM(MAC)

#include "AudioSessionCocoa.h"
#include <pal/spi/cf/CoreAudioSPI.h>
#include <wtf/BlockPtr.h>
#include <wtf/TZoneMalloc.h>

typedef UInt32 AudioObjectID;
typedef struct AudioObjectPropertyAddress AudioObjectPropertyAddress;

namespace WebCore {

class SWIFT_PRIVATE_FILEID("WebCore/AudioSessionMac.swift") AudioSessionMac final : public AudioSessionCocoa {
    WTF_MAKE_TZONE_ALLOCATED(AudioSessionMac);
public:
    NODELETE static Ref<AudioSessionMac> create();
    ~AudioSessionMac();

    // FIXME: (rdar://170854276) Swift cannot spell a C++ class template instantiation, so it spells the parameters with these aliases.
    using OptionalBool = std::optional<bool>;
    using OptionalSize = std::optional<size_t>;
    using OptionalDouble = std::optional<double>;
    using OptionalDeviceID = std::optional<AudioDeviceID>;

private:
    AudioSessionMac();

    // Swift's function takes the session, which this holds weakly and passes only while it lives.
    using ArbitrationFunction = Function<void(AudioSessionMac&, AudioSessionRoutingArbitrationError, AudioSessionRoutingArbitrationClient::DefaultRouteChanged)>;
    bool hasRoutingArbitrationClient() const { return !!m_routingArbitrationClient.get(); }
    void leaveRoutingArbitrationThroughClient()
    {
        if (RefPtr client = m_routingArbitrationClient)
            client->leaveRoutingArbitration();
    }
    void beginRoutingArbitrationThroughClient(CategoryType category, ArbitrationFunction&& function)
    {
        RefPtr client = m_routingArbitrationClient;
        if (!client)
            return;
        client->beginRoutingArbitrationWithCategory(category, [weakThis = ThreadSafeWeakPtr { *this }, function = WTF::move(function)](AudioSessionRoutingArbitrationError error, AudioSessionRoutingArbitrationClient::DefaultRouteChanged changed) {
            if (RefPtr protectedThis = weakThis.get())
                function(*protectedThis, error, changed);
        });
    }

    void addSampleRateObserverIfNeeded() const;
    void addBufferSizeObserverIfNeeded() const;
    void addDefaultDeviceObserverIfNeeded() const;
    void addMuteChangeObserverIfNeeded() const;
    void removeMuteChangeObserverIfNeeded() const;

    float sampleRateWithoutCaching() const;
    OptionalSize bufferSizeWithoutCaching() const;
    void removePropertyListenersForDefaultDevice() const;

    void handleDefaultDeviceChange();
    void handleSampleRateChange() const;
    void handleBufferSizeChange() const;

    // These notify through WeakHashSet::forEach, which iterates a snapshot of the observers; a Swift loop over the set compiles but is not safe
    // while an observer removes itself.
    void notifySampleRateDidChange() const { m_configurationChangeObservers.forEach([this](auto& observer) { observer.sampleRateDidChange(*this); }); }
    void notifyBufferSizeDidChange() const;
    void notifyHardwareMutedStateDidChange() const { m_configurationChangeObservers.forEach([this](auto& observer) { observer.hardwareMutedStateDidChange(*this); }); }

    size_t configurationChangeObserverCount() const { return m_configurationChangeObservers.computeSize() + swiftConfigurationChangeObserverCount(); }
    static size_t swiftConfigurationChangeObserverCount();

    AudioDeviceID defaultDevice() const;
    static AudioDeviceID defaultDeviceWithoutCaching();
    NODELETE static const AudioObjectPropertyAddress& defaultOutputDeviceAddress();
    NODELETE static const AudioObjectPropertyAddress& nominalSampleRateAddress();
    NODELETE static const AudioObjectPropertyAddress& bufferSizeAddress();
    NODELETE static const AudioObjectPropertyAddress& muteAddress();

    bool hasSampleRateObserver() const { return !!m_handleSampleRateChangeBlock; };
    bool hasBufferSizeObserver() const { return !!m_handleBufferSizeChangeBlock; };
    bool hasDefaultDeviceObserver() const { return !!m_handleDefaultDeviceChangeBlock; };
    bool hasMuteChangeObserver() const { return !!m_handleMutedStateChangeBlock; };

    // AudioSession
    CategoryType category() const final { return m_category; }
    RouteSharingPolicy routeSharingPolicy() const { return m_policy; }
    void audioOutputDeviceChanged() final;
    void setIsPlayingToBluetoothOverride(std::optional<bool>) final;
    void setCategory(CategoryType, Mode, RouteSharingPolicy) final;
    float sampleRate() const final;
    size_t bufferSize() const final;
    size_t numberOfOutputChannels() const final;
    size_t maximumNumberOfOutputChannels() const final;
    size_t preferredBufferSize() const final;
    void setPreferredBufferSize(size_t) final;
    size_t outputLatency() const final;
    bool isMuted() const final;
    void handleMutedStateChange() final;
    void addConfigurationChangeObserver(AudioSessionConfigurationChangeObserver&) final;
    void removeConfigurationChangeObserver(AudioSessionConfigurationChangeObserver&) final;
    void swiftConfigurationChangeObserverWasAdded() final;
    void swiftConfigurationChangeObserverWillBeRemoved() final;

    NODELETE WTFLogChannel& logChannel() const;
    uint64_t logIdentifier() const;

    std::optional<bool> m_lastMutedState;
    mutable WeakHashSet<AudioSessionConfigurationChangeObserver> m_configurationChangeObservers;
    AudioSession::CategoryType m_category { AudioSession::CategoryType::None };
    RouteSharingPolicy m_policy { RouteSharingPolicy::Default };
#if ENABLE(ROUTING_ARBITRATION)
    bool m_setupArbitrationOngoing { false };
    bool m_inRoutingArbitration { false };
    std::optional<bool> m_playingToBluetooth;
#endif
    mutable std::optional<double> m_sampleRate;
    mutable std::optional<size_t> m_bufferSize;
    mutable std::optional<AudioDeviceID> m_defaultDevice;

    mutable BlockPtr<void(unsigned, const struct AudioObjectPropertyAddress*)> m_handleDefaultDeviceChangeBlock;
    mutable BlockPtr<void(unsigned, const struct AudioObjectPropertyAddress*)> m_handleSampleRateChangeBlock;
    mutable BlockPtr<void(unsigned, const struct AudioObjectPropertyAddress*)> m_handleBufferSizeChangeBlock;
    mutable BlockPtr<void(unsigned, const struct AudioObjectPropertyAddress*)> m_handleMutedStateChangeBlock;
} SWIFT_SHARED_REFERENCE(.ref, .deref) SWIFT_RETURNED_AS_UNRETAINED_BY_DEFAULT;

}

#endif
