/*
 * Copyright (C) 2017-2023 Apple Inc. All rights reserved.
 * Copyright (C) 2019 Apple Inc. All rights reserved.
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
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. ``AS IS'' AND ANY
 * EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
 * CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
 * EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
 * PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
 * PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
 * OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
 * OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */


#include "config.h"
#include "CoreAudioCaptureUnit.h"

#if ENABLE(MEDIA_STREAM)

#include "AudioOutputUnit.h"
#include "Logging.h"
#include "MockAudioCaptureUnit.h"
#include "MockRealtimeMediaSourceCenter.h"
#include <algorithm>
#include <wtf/NeverDestroyed.h>

#if PLATFORM(IOS_FAMILY)
#include "AVAudioSessionCaptureDeviceManager.h"
#include "MediaCaptureStatusBarManager.h"
#endif

#if PLATFORM(MAC)
#include "CoreAudioCaptureDeviceManager.h"
#endif

namespace WebCore {

std::optional<double> MockAudioCaptureUnit::defaultSampleRateForDevice(uint32_t deviceID)
{
    auto device = MockRealtimeMediaSourceCenter::mockMicrophoneFromDeviceID(deviceID);
    if (!device)
        return std::nullopt;
    return std::get<MockMicrophoneProperties>(device->properties).defaultSampleRate;
}

CoreAudioCaptureUnit& CoreAudioCaptureUnit::defaultSingleton()
{
    static NeverDestroyed<Ref<CoreAudioCaptureUnit>> singleton(adoptRef(*new CoreAudioCaptureUnit));
    return singleton.get();
}

void CoreAudioCaptureUnit::ensureDefaultSingleton()
{
    defaultSingleton();
}

CoreAudioCaptureUnit::CoreAudioCaptureUnit()
{
    createDefaultController();
    RealtimeMediaSourceCenter::singleton().addDevicesChangedObserver(*this);
}

void CoreAudioCaptureUnit::devicesChanged()
{
    devicesChangedForAll();
}

bool CoreAudioCaptureUnit::hasCaptureDevice(const String& persistentID)
{
    auto devices = RealtimeMediaSourceCenter::singleton().audioCaptureFactory().audioCaptureDeviceManager().captureDevices();
    return std::ranges::any_of(devices, [&persistentID](auto& device) {
        return persistentID == device.persistentId();
    });
}

#if PLATFORM(MAC)
bool CoreAudioCaptureUnit::migrateToNewDefaultDevice(uint64_t controller)
{
    auto devices = RealtimeMediaSourceCenter::singleton().audioCaptureFactory().audioCaptureDeviceManager().captureDevices();
    if (!devices.size())
        return false;
    auto& captureDevice = devices[0];
    auto newDefaultDevicePersistentId = captureDevice.persistentId();
    auto deviceID = CoreAudioCaptureDeviceManager::singleton().coreAudioDeviceWithUID(newDefaultDevicePersistentId);
    if (!deviceID)
        return false;

    // We were capturing with the default device which disappeared, let's move capture to the new default device.
    didMigrateToNewDefaultDevice(controller, newDefaultDevicePersistentId.createCFString().get(), captureDevice.label().createCFString().get(), *deviceID);
    return true;
}

void CoreAudioCaptureUnit::captureDevicesDidChange()
{
    CoreAudioCaptureDeviceManager::singleton().devicesDidChange();
}
#endif

void CoreAudioCaptureUnit::voiceActivityDetected()
{
    if (auto& callback = defaultSingleton().m_voiceActivityCallback)
        callback();
}

void CoreAudioCaptureUnit::enableMutedSpeechActivityEventListener(Function<void()>&& callback)
{
    m_voiceActivityCallback = WTF::move(callback);
    setHasVoiceActivityListener(!!m_voiceActivityCallback);
}

void CoreAudioCaptureUnit::disableMutedSpeechActivityEventListener()
{
    m_voiceActivityCallback = { };
    setHasVoiceActivityListener(false);
}

#if PLATFORM(IOS_FAMILY)
bool CoreAudioCaptureUnit::hasMicrophone(const String& persistentID, bool isDefault)
{
    if (AVAudioSessionCaptureDeviceManager::singleton().audioSessionDeviceWithUID(persistentID) || isDefault)
        return true;
    AVAudioSessionCaptureDeviceManager::singleton().scheduleUpdateCaptureDevices();
    return false;
}

void CoreAudioCaptureUnit::setPreferredMicrophoneID(const String& persistentID, bool isDefault)
{
    AVAudioSessionCaptureDeviceManager::singleton().setPreferredMicrophoneID(isDefault ? String { } : persistentID);
}

void CoreAudioCaptureUnit::setIsInBackground(bool isInBackground)
{
    defaultSingleton().updateStatusBar(isInBackground);
}

void CoreAudioCaptureUnit::updateStatusBar(bool isInBackground)
{
    if (!MediaCaptureStatusBarManager::hasSupport())
        return;

    if (!isInBackground) {
        if (m_statusBarManager) {
            protect(m_statusBarManager)->stop();
            m_statusBarManager = nullptr;
        }
        return;
    }

    if (m_statusBarManager)
        return;

    m_statusBarManager = MediaCaptureStatusBarManager::create([weakThis = WeakPtr { *this }](CompletionHandler<void()>&& completionHandler) {
        RefPtr protectedThis { weakThis };
        if (protectedThis && protectedThis->m_statusBarWasTappedCallback)
            protectedThis->m_statusBarWasTappedCallback(WTF::move(completionHandler));
    }, [weakThis = WeakPtr { *this }] {
        RELEASE_LOG_ERROR(WebRTC, "CoreAudioCaptureUnit status bar failed");
        RefPtr protectedThis { weakThis };
        if (!protectedThis)
            return;
        auto statusBarManager = std::exchange(protectedThis->m_statusBarManager, { });
        statusBarManager->stop();
        statusBarFailed();
    });
    protect(m_statusBarManager)->start();
}
#endif

} // namespace WebCore

#endif // ENABLE(MEDIA_STREAM)
