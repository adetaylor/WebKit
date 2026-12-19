/*
 * Copyright (C) 2026 Apple Inc. All rights reserved.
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

#include <wtf/Platform.h>
#if ENABLE(MEDIA_STREAM) && PLATFORM(COCOA)

#include <CoreAudio/CoreAudioTypes.h>
#include <CoreFoundation/CFString.h>
#include <WebCore/CaptureDevice.h>
#include <WebCore/CaptureSourceDecisions.h>
#include <WebCore/FillLightMode.h>
#include <WebCore/MediaConstraintsEvaluation.h>
#include <WebCore/PhotoCapabilities.h>
#include <WebCore/PhotoSettings.h>
#include <WebCore/RealtimeMediaSource.h>
#include <WebCore/RealtimeMediaSourceCapabilities.h>
#include <WebCore/RealtimeMediaSourceSettings.h>
#include <WebCore/RedEyeReduction.h>
#include <span>
#include <wtf/Deque.h>
#include <wtf/Lock.h>
#include <wtf/SwiftBridging.h>
#include <wtf/TZoneMalloc.h>
#include <wtf/ThreadSafeWeakPtr.h>
#include <wtf/Vector.h>
#include <wtf/text/WTFString.h>

IGNORE_CLANG_WARNINGS_BEGIN("nullability-completeness")

// A RealtimeMediaSource for callers in C++ over a capture source of CaptureSource.swift, the one the GPU process uses:
// camera, display, microphone and their mocks. CaptureSource.swift implements the members marked as such, and calls
// back through the facade's CaptureSourceSink.

namespace WebCore {

class AudioSampleBufferList;
class CAAudioStreamDescription;
class CaptureConstraints;
class CaptureSourceFacade;
class VideoFrame;
struct AudioCaptureTimes;

// CaptureSourceFactory.create()'s result: the key of the Swift source, or none and why. No key, no reason and no message
// is the empty result, as a creator that has no device kind to make answers it.
struct CaptureSourceFacadeCreation {
    uint64_t key { 0 };
    // A MediaAccessDenialReason and a MediaConstraintType.
    uint8_t denialReason { 0 };
    uint8_t invalidConstraint { 0 };
    // CaptureSourceError's errorMessage, which reaches the page.
    String errorMessage;
};

// The values of CaptureSource.swift's source that RealtimeMediaSource keeps in fields C++ reads without asking it. The facade
// assigns them after each change; flags are the RealtimeMediaSourceSettings::Flag bits its observers are told of, none for a
// change they are not told of.
struct CaptureSourceState {
    int32_t width { 0 };
    int32_t height { 0 };
    int32_t intrinsicWidth { 0 };
    int32_t intrinsicHeight { 0 };
    double frameRate { 30 };
    double zoom { 1 };
    double volume { 1 };
    int32_t sampleRate { 0 };
    int32_t sampleSize { 0 };
    uint32_t flags { 0 };
    // The flags of a notification the source defers, as RealtimeMediaSource::setIntrinsicSize() does: the facade defers it on
    // its own queue, so that it is ordered with its other deferred notifications.
    uint32_t deferredFlags { 0 };
    // The notifications of flags that follow the first, which the source made as one: the facade makes each as it made them.
    uint32_t extraNotifications { 0 };
    // Counts the changes of the camera's presets, which the facade loads again when it differs from its own.
    uint32_t presetsVersion { 0 };
    // A VideoFacingMode and a MeteringMode.
    uint8_t facingMode { 1 };
    uint8_t whiteBalanceMode { 0 };
    bool torch { false };
    bool echoCancellation { false };
};

// The camera's presets, as the constraint engine reads them.
struct CaptureSourcePresets {
    Vector<MediaVideoPresetValues> presets;
    Vector<MediaFrameRateRangeValues> frameRateRanges;
    bool canResizeVideoFrames { false };
};

// The events of a source that carry nothing. SetMuted and SetUnmuted are the source's own setMuted(), which also stops it or
// starts it again; Muted and Unmuted are an interruption, which notifyMutedChange() answers.
enum class CaptureSourceSinkEvent : uint8_t {
    Muted,
    Unmuted,
    SetMuted,
    SetUnmuted,
    CaptureFailed,
    Ended,
    AudioUnitWillStart,
};

// What CaptureSource.swift tells its facade, from any thread. The video frames and microphone samples go to the facade's
// observers on the calling thread; the rest goes to the facade on the main thread. Once the facade is gone, nothing does.
class SWIFT_UNCHECKED_SENDABLE CaptureSourceSink final : public ThreadSafeRefCounted<CaptureSourceSink, WTF::DestructionThread::MainRunLoop> {
public:
    ~CaptureSourceSink();

    // A CaptureSourceSinkEvent; a byte that is none does nothing.
    void notify(uint8_t event) const;
    void readyCompleted(uint8_t denialReason, bool didFail) const;
    // The state after each change of it, and the settings' change, in the order the observers hear of them.
    void stateChanged(const CaptureSourceState&) const;
    // The device's name and ID, which the source switched to, and the cached settings and capabilities that are no more.
    void configurationChanged(CFStringRef WTF_NONNULL name, CFStringRef WTF_NONNULL persistentID) const;
    void constraintsApplied(uint8_t invalidConstraint, bool didFail, CFStringRef WTF_NONNULL message) const;
    void constraintsAppliedWithoutFailure() const;
    void photoTaken(NOESCAPE std::span<const uint8_t> data, CFStringRef WTF_NONNULL mimeType) const;
    void photoFailed(CFStringRef WTF_NONNULL message) const;

    // On the thread the source delivers its frames on, which is not enforced: the capture queue for a camera, the
    // main thread for a display, the generator's queue for a mock camera.
    void videoFrameAvailable(VideoFrame&, double captureTime) const;

    // The format and size of the quanta the microphone delivers, before it delivers them. A format the facade cannot
    // copy into a sample buffer clears it, and the quanta are then dropped.
    SWIFT_MAIN_ACTOR void setMicrophoneFormat(AudioStreamBasicDescription, uint32_t maximumFrameCount) const;
    SWIFT_MAIN_ACTOR void clearMicrophoneFormat() const;

#ifdef __swift__
    // FIXME: rdar://165684636 means we have to define these at this level of the type hierarchy.
    SWIFT_UNSAFE void ref() const { ThreadSafeRefCounted<CaptureSourceSink, WTF::DestructionThread::MainRunLoop>::ref(); }
    SWIFT_UNSAFE void deref() const { ThreadSafeRefCounted<CaptureSourceSink, WTF::DestructionThread::MainRunLoop>::deref(); }
#endif

private:
    friend class CaptureSourceFacade;

    static Ref<CaptureSourceSink> create(CaptureSourceFacade&);
    explicit CaptureSourceSink(CaptureSourceFacade&);

    RefPtr<CaptureSourceFacade> facade() const;
    template<typename Function> void callOnMainThread(Function&&) const;

    ThreadSafeWeakPtr<CaptureSourceFacade> m_facade;
} DERIVED_CLASS_SWIFT_SHARED_REFERENCE(.ref, .deref);

class SWIFT_PRIVATE_FILEID("WebCore/CaptureSource.swift") CaptureSourceFacade final
    : public RealtimeMediaSource
    , public ThreadSafeRefCountedAndCanMakeThreadSafeWeakPtr<CaptureSourceFacade, WTF::DestructionThread::MainRunLoop> {
    WTF_MAKE_TZONE_ALLOCATED(CaptureSourceFacade);
public:
    static CaptureSourceOrError create(const CaptureDevice&, MediaDeviceHashSalts&&, const MediaConstraints*, std::optional<PageIdentifier>);

    WTF_ABSTRACT_THREAD_SAFE_REF_COUNTED_AND_CAN_MAKE_WEAK_PTR_IMPL;
    virtual ~CaptureSourceFacade();

    uint64_t swiftKey() const { return m_swiftKey; }

    // On the microphone's IO thread, or the mock microphone's queue: copies the list's buffers into the facade's sample
    // buffer and hands it to the audio sample observers. A null list delivers nothing; otherwise the list must hold
    // mNumberBuffers buffers, and each buffer's mData mDataByteSize bytes.
    SWIFT_UNSAFE static void deliverMicrophoneSamplesTo(const CaptureSourceSink&, const AudioBufferList*, const AudioCaptureTimes&);

private:
    friend class CaptureSourceSink;

    // CaptureSource.swift sees every private member (SWIFT_PRIVATE_FILEID), so the constructor and the fields are
    // SWIFT_UNSAFE, and the main-thread members SWIFT_MAIN_ACTOR.
    SWIFT_UNSAFE CaptureSourceFacade(uint64_t swiftKey, const CaptureDevice&, MediaDeviceHashSalts&&, std::optional<PageIdentifier>);

    SWIFT_MAIN_ACTOR void setMicrophoneFormat(AudioStreamBasicDescription, uint32_t maximumFrameCount);
    SWIFT_MAIN_ACTOR void clearMicrophoneFormat();

    // Implemented by CaptureSource.swift.
    SWIFT_MAIN_ACTOR static CaptureSourceFacadeCreation createSwiftSource(uint16_t deviceType, CFStringRef WTF_NONNULL persistentID, CFStringRef WTF_NONNULL label, CFStringRef WTF_NONNULL groupID, bool isDefault, bool isEphemeral, CFStringRef WTF_NONNULL persistentDeviceSalt, CFStringRef WTF_NONNULL ephemeralDeviceSalt, uint64_t pageIdentifier);
    SWIFT_MAIN_ACTOR static void destroySwiftSource(uint64_t swiftKey);
    SWIFT_MAIN_ACTOR void attachSwiftSource(CaptureSourceSink&, String hashedID, String hashedGroupID);
    SWIFT_MAIN_ACTOR void swiftSeedIds(String hashedID, String hashedGroupID);
    SWIFT_MAIN_ACTOR void swiftWhenReady();
    // A copy of the constraints that outlives the call: the facade holds it for the call, and Swift retains what it keeps.
    SWIFT_MAIN_ACTOR void swiftApplyConstraints(CaptureConstraints* WTF_NONNULL);
    SWIFT_MAIN_ACTOR CaptureSettingsValues swiftSettings();
    SWIFT_MAIN_ACTOR CaptureCapabilityValues swiftCapabilities();
    SWIFT_MAIN_ACTOR CaptureSourcePresets swiftLoadPresets();
    SWIFT_MAIN_ACTOR PhotoCapabilities swiftPhotoCapabilities();
    SWIFT_MAIN_ACTOR PhotoSettings swiftPhotoSettings();
    SWIFT_MAIN_ACTOR void swiftTakePhoto(PhotoSettings);
    // The source's muted() only: setMuted() stops or starts the source itself.
    SWIFT_MAIN_ACTOR void swiftSetMuted(bool);
    SWIFT_MAIN_ACTOR void swiftStartProducingData();
    SWIFT_MAIN_ACTOR void swiftEndProducingData();
    SWIFT_MAIN_ACTOR void swiftNotifySettingsDidChange(uint32_t);
    SWIFT_MAIN_ACTOR void startProducingData() final;
    SWIFT_MAIN_ACTOR void stopProducingData() final;
    SWIFT_MAIN_ACTOR void endProducingData() final;
    SWIFT_MAIN_ACTOR void setIsInBackground(bool) final;

    // RealtimeMediaSource
    SWIFT_MAIN_ACTOR void whenReady(CompletionHandler<void(CaptureSourceError&&)>&&) final;
    SWIFT_MAIN_ACTOR void applyConstraints(const MediaConstraints&, ApplyConstraintsHandler&&) final;
    SWIFT_MAIN_ACTOR const RealtimeMediaSourceSettings& settings() final;
    SWIFT_MAIN_ACTOR const RealtimeMediaSourceCapabilities& capabilities() final;
    SWIFT_MAIN_ACTOR Ref<TakePhotoNativePromise> takePhoto(PhotoSettings&&) final;
    SWIFT_MAIN_ACTOR Ref<PhotoCapabilitiesNativePromise> getPhotoCapabilities() final;
    SWIFT_MAIN_ACTOR Ref<PhotoSettingsNativePromise> getPhotoSettings() final;
    SWIFT_MAIN_ACTOR void setMuted(bool) final;
    SWIFT_MAIN_ACTOR void settingsDidChange(OptionSet<RealtimeMediaSourceSettings::Flag>) final;
    SWIFT_MAIN_ACTOR bool interrupted() const final;
    SWIFT_MAIN_ACTOR double facingModeFitnessScoreAdjustment() const final;
    SWIFT_MAIN_ACTOR std::optional<MediaVideoPresetTable> videoPresetTable() final;
    std::optional<Vector<int>> discreteSampleRates() const final;
    SWIFT_MAIN_ACTOR const AudioStreamDescription* audioStreamDescription() const final;
    bool isCaptureSource() const final { return true; }
    CaptureDevice::DeviceType deviceType() const final { return m_deviceType; }
    ASCIILiteral logClassName() const final { return "CaptureSourceFacade"_s; }

    // Assigns the fields of RealtimeMediaSource from the state, and tells the observers of its flags.
    SWIFT_MAIN_ACTOR void applyState(const CaptureSourceState&);
    SWIFT_MAIN_ACTOR String groupIdForSettings() const;
    SWIFT_MAIN_ACTOR String hashedIdForConstraints() const;
    SWIFT_MAIN_ACTOR void photoSettled();

    SWIFT_UNSAFE const uint64_t m_swiftKey;
    SWIFT_UNSAFE const CaptureDevice::DeviceType m_deviceType;
    // Set once, by create(), since the sink's weak pointer needs the adopted facade.
    SWIFT_UNSAFE RefPtr<CaptureSourceSink> m_sink;
    SWIFT_UNSAFE std::optional<RealtimeMediaSourceSettings> m_currentSettings;
    SWIFT_UNSAFE std::optional<RealtimeMediaSourceCapabilities> m_capabilities;
    SWIFT_UNSAFE std::optional<PhotoCapabilities> m_photoCapabilities;
    SWIFT_UNSAFE uint32_t m_presetsVersion { 0 };
    SWIFT_UNSAFE std::optional<uint32_t> m_loadedPresetsVersion;
    SWIFT_UNSAFE CaptureSourcePresets m_presets;
    // One, as DisplayCaptureSourceCocoa's is: another whenReady() replaces it, and the source that ends with it pending calls it.
    SWIFT_UNSAFE CompletionHandler<void(CaptureSourceError&&)> m_whenReadyCallback;
    SWIFT_UNSAFE Deque<ApplyConstraintsHandler> m_applyConstraintsCallbacks;
    SWIFT_UNSAFE Deque<TakePhotoNativePromise::Producer> m_photoProducers;
    // RealtimeVideoCaptureSource's photo task holds the source until the photo has settled and the operations queued behind it have run.
    SWIFT_UNSAFE RefPtr<CaptureSourceFacade> m_photoKeepAlive;

    // The IO thread's: the sample buffer it copies each quantum into, and its format.
    SWIFT_UNSAFE mutable Lock m_microphoneLock;
    SWIFT_UNSAFE RefPtr<AudioSampleBufferList> m_microphoneSampleBuffer WTF_GUARDED_BY_LOCK(m_microphoneLock);
    SWIFT_UNSAFE std::unique_ptr<CAAudioStreamDescription> m_microphoneFormat WTF_GUARDED_BY_LOCK(m_microphoneLock);
};

} // namespace WebCore

IGNORE_CLANG_WARNINGS_END

#endif // ENABLE(MEDIA_STREAM) && PLATFORM(COCOA)
