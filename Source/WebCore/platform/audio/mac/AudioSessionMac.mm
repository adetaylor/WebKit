/*
 * Copyright (C) 2013-2023 Apple Inc. All rights reserved.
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

#import "config.h"
#import "AudioSessionMac.h"

#if USE(AUDIO_SESSION) && PLATFORM(MAC)

#import "Logging.h"
#import "NotImplemented.h"
#import <CoreAudio/AudioHardware.h>
#import <pal/cf/CoreAudioExtras.h>
#import <wtf/LoggerHelper.h>
#import <wtf/MainThread.h>
#import <wtf/TZoneMallocInlines.h>
#import <wtf/darwin/DispatchExtras.h>
#import <wtf/text/WTFString.h>

#import <pal/cocoa/AVFoundationSoftLink.h>

namespace WebCore {

WTF_MAKE_TZONE_ALLOCATED_IMPL(AudioSessionMac);

Ref<AudioSessionMac> AudioSessionMac::create()
{
    return adoptRef(*new AudioSessionMac);
}

AudioSessionMac::AudioSessionMac() = default;

AudioSessionMac::~AudioSessionMac() = default;

void AudioSessionMac::removePropertyListenersForDefaultDevice() const
{
    if (hasBufferSizeObserver()) {
        AudioObjectRemovePropertyListenerBlock(defaultDevice(), &bufferSizeAddress(), mainDispatchQueueSingleton(), m_handleBufferSizeChangeBlock.get());
        m_handleBufferSizeChangeBlock = nullptr;
    }
    if (hasSampleRateObserver()) {
        AudioObjectRemovePropertyListenerBlock(defaultDevice(), &nominalSampleRateAddress(), mainDispatchQueueSingleton(), m_handleSampleRateChangeBlock.get());
        m_handleSampleRateChangeBlock = nullptr;
    }
    if (hasMuteChangeObserver())
        removeMuteChangeObserverIfNeeded();
}

void AudioSessionMac::handleDefaultDeviceChange()
{
    bool hadBufferSizeObserver = hasBufferSizeObserver();
    bool hadSampleRateObserver = hasSampleRateObserver();
    bool hadMuteObserver = hasMuteChangeObserver();

    removePropertyListenersForDefaultDevice();
    m_defaultDevice = defaultDeviceWithoutCaching();

    if (hadBufferSizeObserver)
        addBufferSizeObserverIfNeeded();
    if (hadSampleRateObserver)
        addSampleRateObserverIfNeeded();
    if (hadMuteObserver)
        addMuteChangeObserverIfNeeded();

    if (m_bufferSize)
        handleBufferSizeChange();
    if (m_sampleRate)
        handleSampleRateChange();
    if (m_lastMutedState)
        handleMutedStateChange();
}

const AudioObjectPropertyAddress& AudioSessionMac::defaultOutputDeviceAddress()
{
    static const AudioObjectPropertyAddress defaultOutputDeviceAddress = {
        kAudioHardwarePropertyDefaultOutputDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    return defaultOutputDeviceAddress;
}

void AudioSessionMac::addDefaultDeviceObserverIfNeeded() const
{
    if (hasDefaultDeviceObserver())
        return;

    m_handleDefaultDeviceChangeBlock = makeBlockPtr([weakSession = ThreadSafeWeakPtr { *this }](UInt32, const AudioObjectPropertyAddress[]) mutable {
        if (auto session = weakSession.get())
            session->handleDefaultDeviceChange();
    });
    AudioObjectAddPropertyListenerBlock(kAudioObjectSystemObject, &defaultOutputDeviceAddress(), mainDispatchQueueSingleton(), m_handleDefaultDeviceChangeBlock.get());
}

const AudioObjectPropertyAddress& AudioSessionMac::nominalSampleRateAddress()
{
    static const AudioObjectPropertyAddress nominalSampleRateAddress = {
        kAudioDevicePropertyNominalSampleRate,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    return nominalSampleRateAddress;
}

void AudioSessionMac::addSampleRateObserverIfNeeded() const
{
    if (hasSampleRateObserver())
        return;

    m_handleSampleRateChangeBlock = makeBlockPtr([weakSession = ThreadSafeWeakPtr { *this }](UInt32, const AudioObjectPropertyAddress[]) {
        if (RefPtr session = weakSession.get())
            session->handleSampleRateChange();
    });
    AudioObjectAddPropertyListenerBlock(defaultDevice(), &nominalSampleRateAddress(), mainDispatchQueueSingleton(), m_handleSampleRateChangeBlock.get());
}

const AudioObjectPropertyAddress& AudioSessionMac::bufferSizeAddress()
{
    static const AudioObjectPropertyAddress bufferSizeAddress = {
        kAudioDevicePropertyBufferFrameSize,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    return bufferSizeAddress;
}

void AudioSessionMac::addBufferSizeObserverIfNeeded() const
{
    if (hasBufferSizeObserver())
        return;

    m_handleBufferSizeChangeBlock = makeBlockPtr([weakSession = ThreadSafeWeakPtr { *this }](UInt32, const AudioObjectPropertyAddress[]) {
        if (RefPtr session = weakSession.get())
            session->handleBufferSizeChange();
    });
    AudioObjectAddPropertyListenerBlock(defaultDevice(), &bufferSizeAddress(), mainDispatchQueueSingleton(), m_handleBufferSizeChangeBlock.get());
}

size_t AudioSessionMac::numberOfOutputChannels() const
{
    notImplemented();
    return 0;
}

void AudioSessionMac::notifyBufferSizeDidChange() const
{
    m_configurationChangeObservers.forEach([this](auto& observer) {
        observer.bufferSizeDidChange(*this);
    });
}

const AudioObjectPropertyAddress& AudioSessionMac::muteAddress()
{
    static const AudioObjectPropertyAddress muteAddress = {
        kAudioDevicePropertyMute,
        kAudioDevicePropertyScopeOutput,
        kAudioObjectPropertyElementMain
    };
    return muteAddress;
}

void AudioSessionMac::addConfigurationChangeObserver(AudioSessionConfigurationChangeObserver& observer)
{
    m_configurationChangeObservers.add(observer);

    if (configurationChangeObserverCount() > 1)
        return;

    addMuteChangeObserverIfNeeded();
}

void AudioSessionMac::removeConfigurationChangeObserver(AudioSessionConfigurationChangeObserver& observer)
{
    if (configurationChangeObserverCount() == 1)
        removeMuteChangeObserverIfNeeded();

    m_configurationChangeObservers.remove(observer);
}

void AudioSessionMac::addMuteChangeObserverIfNeeded() const
{
    if (hasMuteChangeObserver())
        return;

    m_handleMutedStateChangeBlock = makeBlockPtr([weakSession = ThreadSafeWeakPtr { *this }](UInt32, const AudioObjectPropertyAddress[]) {
        if (RefPtr session = weakSession.get())
            session->handleMutedStateChange();
    });
    AudioObjectAddPropertyListenerBlock(defaultDevice(), &muteAddress(), mainDispatchQueueSingleton(), m_handleMutedStateChangeBlock.get());
}

void AudioSessionMac::removeMuteChangeObserverIfNeeded() const
{
    if (!hasMuteChangeObserver())
        return;

    AudioObjectRemovePropertyListenerBlock(defaultDevice(), &muteAddress(), mainDispatchQueueSingleton(), m_handleMutedStateChangeBlock.get());
    m_handleMutedStateChangeBlock = nullptr;
}

WTFLogChannel& AudioSessionMac::logChannel() const
{
    return LogMedia;
}

uint64_t AudioSessionMac::logIdentifier() const
{
#if ENABLE(ROUTING_ARBITRATION)
    if (RefPtr client = m_routingArbitrationClient.get())
        return client->logIdentifier();
#endif

    return 0;
}

}

#endif // USE(AUDIO_SESSION) && PLATFORM(MAC)
