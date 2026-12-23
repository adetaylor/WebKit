/*
 * Copyright (C) 2017-2022 Apple Inc. All rights reserved.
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


#pragma once

#include <wtf/Platform.h>
#if ENABLE(MEDIA_STREAM)

#include <CoreFoundation/CFString.h>
#include <WebCore/CAAudioStreamDescription.h>
#include <WebCore/RealtimeMediaSourceCapabilities.h>
#include <WebCore/RealtimeMediaSourceCenter.h>
#include <wtf/CompletionHandler.h>
#include <wtf/Function.h>
#include <wtf/HashSet.h>
#include <wtf/Lock.h>
#include <wtf/SwiftBridging.h>
#include <wtf/ThreadSafeWeakHashSet.h>
#include <wtf/text/WTFString.h>

namespace WebCore {

#if PLATFORM(IOS_FAMILY)
class MediaCaptureStatusBarManager;
#endif

// The microphone capture units, which AudioCaptureController.swift makes and holds. This is the default unit's C++ face:
// it holds the callbacks of C++ callers, and does for the units what needs C++. Main thread only.
class SWIFT_PRIVATE_FILEID("WebCore/AudioCaptureController.swift") CoreAudioCaptureUnit final : public RefCounted<CoreAudioCaptureUnit>, public RealtimeMediaSourceCenterObserver {
public:
    // The default unit - the only one that may render audio when capturing
    WEBCORE_EXPORT static CoreAudioCaptureUnit& defaultSingleton();

    SWIFT_UNSAFE void ref() const final { RefCounted::ref(); }
    SWIFT_UNSAFE void deref() const final { RefCounted::deref(); }

#if PLATFORM(IOS_FAMILY)
    void setStatusBarWasTappedCallback(Function<void(CompletionHandler<void()>&&)>&& callback) { m_statusBarWasTappedCallback = WTF::move(callback); }
#endif

    WEBCORE_EXPORT void enableMutedSpeechActivityEventListener(Function<void()>&&);
    WEBCORE_EXPORT void disableMutedSpeechActivityEventListener();

    // The GPU process's Swift (GPUProcess.swift) calls these; AudioCaptureController.swift implements them.
    WEBCORE_EXPORT static void allowStarting();
    WEBCORE_EXPORT static void setMuteStatusChangedCallback(void (* WTF_NULLABLE)(bool));
#if PLATFORM(MAC)
    WEBCORE_EXPORT static void prewarmDefaultAudioUnitCreation();
#endif

    // Every unit (AudioCaptureController.swift).
    static void suspendAll();
    static void resumeAll();
    static void reconfigureAll();
    static void newCurrentMicrophoneDevice(CFStringRef WTF_NONNULL persistentID, CFStringRef WTF_NONNULL label);

    // What the units ask of C++.
    static void ensureDefaultSingleton();
    static void voiceActivityDetected();
    static bool hasCaptureDevice(const String& persistentID);
#if PLATFORM(MAC)
    static bool migrateToNewDefaultDevice(uint64_t controller);
    // AudioCaptureDevices.swift's list of HAL devices changed.
    static void captureDevicesDidChange();
#endif
#if PLATFORM(IOS_FAMILY)
    static void setIsInBackground(bool);
    static void setPreferredMicrophoneID(const String& persistentID, bool isDefault);
    static bool hasMicrophone(const String& persistentID, bool isDefault);
#endif

    // For C++ only (AudioCaptureController.swift implements them).
    static void createDefaultController();
    static void devicesChangedForAll();
    static void setHasVoiceActivityListener(bool);
#if PLATFORM(MAC)
    static void didMigrateToNewDefaultDevice(uint64_t controller, CFStringRef WTF_NONNULL persistentID, CFStringRef WTF_NONNULL label, uint32_t deviceID);
#endif
#if PLATFORM(IOS_FAMILY)
    static void statusBarFailed();
#endif

private:
    CoreAudioCaptureUnit();

    // RealtimeMediaSourceCenterObserver
    void devicesChanged() final;
    void deviceWillBeRemoved(const String&) final { }

    Function<void()> m_voiceActivityCallback;
#if PLATFORM(IOS_FAMILY)
    void updateStatusBar(bool isInBackground);
    RefPtr<MediaCaptureStatusBarManager> m_statusBarManager;
    Function<void(CompletionHandler<void()>&&)> m_statusBarWasTappedCallback;
#endif
};

} // namespace WebCore

#endif // ENABLE(MEDIA_STREAM)
