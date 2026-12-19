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

#include "config.h"
#include "CaptureSourceFacade.h"

#if ENABLE(MEDIA_STREAM) && PLATFORM(COCOA)

#include "AudioSampleBufferList.h"
#include "CAAudioStreamDescription.h"
#include "CARingBufferSwiftBridge.h"
#include "MediaConstraintsEvaluation.h"
#include "RealtimeVideoCaptureSource.h"
#include "VideoFrame.h"
#include "WebAudioBufferList.h"
#include <limits>
#include <wtf/FastMalloc.h>
#include <wtf/MainThread.h>
#include <wtf/RefCounted.h>
#include <wtf/StdLibExtras.h>
#include <wtf/TZoneMallocInlines.h>

namespace WebCore {

// The IO thread may hold the last reference to either, and they must be destroyed on the main thread.
static_assert(std::is_base_of_v<ThreadSafeRefCountedAndCanMakeThreadSafeWeakPtr<CaptureSourceFacade, WTF::DestructionThread::MainRunLoop>, CaptureSourceFacade>);
static_assert(std::is_base_of_v<ThreadSafeRefCounted<CaptureSourceSink, WTF::DestructionThread::MainRunLoop>, CaptureSourceSink>);

Ref<CaptureSourceSink> CaptureSourceSink::create(CaptureSourceFacade& facade)
{
    return adoptRef(*new CaptureSourceSink(facade));
}

CaptureSourceSink::CaptureSourceSink(CaptureSourceFacade& facade)
    : m_facade(facade)
{
}

CaptureSourceSink::~CaptureSourceSink()
{
}

RefPtr<CaptureSourceFacade> CaptureSourceSink::facade() const
{
    return m_facade.get();
}

template<typename Function>
void CaptureSourceSink::callOnMainThread(Function&& function) const
{
    if (isMainThread()) {
        if (RefPtr facade = m_facade)
            function(*facade);
        return;
    }
    ensureOnMainThread([weakFacade = m_facade, function = std::forward<Function>(function)] mutable {
        if (auto facade = weakFacade.get())
            function(*facade);
    });
}

// The bytes CaptureSource.swift sends, as the enumerations they name; an unknown one is the generic failure.
static MediaAccessDenialReason denialReasonFromByte(uint8_t value)
{
    if (value > static_cast<uint8_t>(MediaAccessDenialReason::OtherFailure))
        return MediaAccessDenialReason::OtherFailure;
    return static_cast<MediaAccessDenialReason>(value);
}

static MediaConstraintType constraintTypeFromByte(uint8_t value)
{
    if (value > static_cast<uint8_t>(MediaConstraintType::PowerEfficient))
        return MediaConstraintType::Unknown;
    return static_cast<MediaConstraintType>(value);
}

void CaptureSourceSink::notify(uint8_t byte) const
{
    // Checked against the last event before the cast, and before anything is sent to the main thread.
    if (byte > static_cast<uint8_t>(CaptureSourceSinkEvent::AudioUnitWillStart)) {
        ASSERT_NOT_REACHED();
        return;
    }
    callOnMainThread([event = static_cast<CaptureSourceSinkEvent>(byte)](CaptureSourceFacade& facade) {
        switch (event) {
        case CaptureSourceSinkEvent::SetMuted:
        case CaptureSourceSinkEvent::SetUnmuted:
            facade.setMuted(event == CaptureSourceSinkEvent::SetMuted);
            break;
        case CaptureSourceSinkEvent::Muted:
        case CaptureSourceSinkEvent::Unmuted:
            facade.notifyMutedChange(event == CaptureSourceSinkEvent::Muted);
            break;
        case CaptureSourceSinkEvent::CaptureFailed:
            facade.captureFailed();
            break;
        case CaptureSourceSinkEvent::Ended:
            facade.end();
            break;
        case CaptureSourceSinkEvent::AudioUnitWillStart:
            facade.forEachObserver([](auto& observer) {
                observer.audioUnitWillStart();
            });
            break;
        }
    });
}

void CaptureSourceSink::readyCompleted(uint8_t denialReason, bool didFail) const
{
    callOnMainThread([denialReason, didFail](CaptureSourceFacade& facade) {
        auto callback = std::exchange(facade.m_whenReadyCallback, { });
        if (!callback)
            return;
        if (didFail)
            callback({ "Unable to start capture"_s, denialReasonFromByte(denialReason) });
        else
            callback({ });
    });
}

void CaptureSourceSink::stateChanged(const CaptureSourceState& state) const
{
    callOnMainThread([state](CaptureSourceFacade& facade) {
        facade.applyState(state);
    });
}

void CaptureSourceSink::configurationChanged(CFStringRef name, CFStringRef persistentID) const
{
    callOnMainThread([name = String { name }, persistentID = String { persistentID }](CaptureSourceFacade& facade) {
        facade.setName(name);
        facade.setPersistentId(persistentID);
        // The persistent id changed, so the Swift source is given the hashes computed here.
        facade.swiftSeedIds(facade.hashedIdForConstraints(), facade.hashedGroupId());
        facade.m_currentSettings = std::nullopt;
        facade.m_capabilities = std::nullopt;
        facade.forEachObserver([](auto& observer) {
            observer.sourceConfigurationChanged();
        });
    });
}

void CaptureSourceSink::constraintsApplied(uint8_t invalidConstraint, bool didFail, CFStringRef message) const
{
    callOnMainThread([invalidConstraint, didFail, message = String { message }](CaptureSourceFacade& facade) mutable {
        if (facade.m_applyConstraintsCallbacks.isEmpty())
            return;
        auto completion = facade.m_applyConstraintsCallbacks.takeFirst();
        if (didFail)
            completion(RealtimeMediaSource::ApplyConstraintsError { constraintTypeFromByte(invalidConstraint), WTF::move(message) });
        else
            completion(std::nullopt);
    });
}

void CaptureSourceSink::constraintsAppliedWithoutFailure() const
{
    callOnMainThread([](CaptureSourceFacade& facade) {
        if (facade.m_applyConstraintsCallbacks.isEmpty())
            return;
        auto completion = facade.m_applyConstraintsCallbacks.takeFirst();
        completion(std::nullopt);
    });
}

void CaptureSourceSink::photoTaken(NOESCAPE std::span<const uint8_t> data, CFStringRef mimeType) const
{
    callOnMainThread([data = Vector<uint8_t> { data }, mimeType = String { mimeType }](CaptureSourceFacade& facade) mutable {
        if (!facade.m_photoProducers.isEmpty())
            facade.m_photoProducers.takeFirst().resolve(std::make_pair(WTF::move(data), WTF::move(mimeType)));
        facade.photoSettled();
    });
}

void CaptureSourceSink::photoFailed(CFStringRef message) const
{
    callOnMainThread([message = String { message }](CaptureSourceFacade& facade) mutable {
        if (!facade.m_photoProducers.isEmpty())
            facade.m_photoProducers.takeFirst().reject(WTF::move(message));
        facade.photoSettled();
    });
}

void CaptureSourceSink::videoFrameAvailable(VideoFrame& frame, double captureTime) const
{
    RefPtr facade = this->facade();
    if (!facade)
        return;
    VideoFrameTimeMetadata metadata;
    metadata.captureTime = Seconds { captureTime };
    facade->videoFrameAvailable(frame, metadata);
}

void CaptureSourceSink::setMicrophoneFormat(AudioStreamBasicDescription description, uint32_t maximumFrameCount) const
{
    if (RefPtr facade = this->facade())
        facade->setMicrophoneFormat(description, maximumFrameCount);
}

void CaptureSourceSink::clearMicrophoneFormat() const
{
    if (RefPtr facade = this->facade())
        facade->clearMicrophoneFormat();
}

WTF_MAKE_TZONE_ALLOCATED_IMPL(CaptureSourceFacade);

CaptureSourceOrError CaptureSourceFacade::create(const CaptureDevice& device, MediaDeviceHashSalts&& hashSalts, const MediaConstraints* constraints, std::optional<PageIdentifier> pageIdentifier)
{
    auto creation = createSwiftSource(static_cast<uint16_t>(device.type()), device.persistentId().createCFString().get(), device.label().createCFString().get(), device.groupId().createCFString().get(), device.isDefault(), device.isEphemeral(), hashSalts.persistentDeviceSalt.createCFString().get(), hashSalts.ephemeralDeviceSalt.createCFString().get(), pageIdentifier ? pageIdentifier->toUInt64() : 0);
    if (!creation.key) {
        // The empty result, as DisplayCaptureSourceCocoa::create() answers without ScreenCaptureKit or for a device
        // type it does not create, where it asserts as well.
        if (!creation.denialReason && creation.errorMessage.isEmpty()) {
            ASSERT_NOT_REACHED();
            return { };
        }
        return CaptureSourceOrError { CaptureSourceError { WTF::move(creation.errorMessage), denialReasonFromByte(creation.denialReason) } };
    }

    Ref source = adoptRef(*new CaptureSourceFacade(creation.key, device, WTF::move(hashSalts), pageIdentifier));
    source->m_sink = CaptureSourceSink::create(source.get());
    source->attachSwiftSource(*source->m_sink, source->hashedIdForConstraints(), source->hashedGroupId());
    if (constraints) {
        // Applied by the Swift source, which holds the values the constraints are evaluated against. A source that has
        // nothing in flight, as this one, completes in the call, so the completion reads and writes locals of this
        // function; one that did not would be completed here, before they go. The Swift source runs on the main thread:
        // from another, a completion could run after the locals have gone.
        RELEASE_ASSERT(isMainThread());
        std::optional<ApplyConstraintsError> error;
        bool completed { false };
        source->applyConstraints(*constraints, [&error, &completed](std::optional<ApplyConstraintsError>&& result) {
            error = WTF::move(result);
            completed = true;
        });
        ASSERT(completed);
        if (!source->m_applyConstraintsCallbacks.isEmpty())
            source->m_applyConstraintsCallbacks.takeFirst()(ApplyConstraintsError { MediaConstraintType::Unknown, "Source no longer needed"_s });
        if (error)
            return CaptureSourceOrError(CaptureSourceError { error->invalidConstraint });
    }
    return CaptureSourceOrError(WTF::move(source));
}

CaptureSourceFacade::CaptureSourceFacade(uint64_t swiftKey, const CaptureDevice& device, MediaDeviceHashSalts&& hashSalts, std::optional<PageIdentifier> pageIdentifier)
    : RealtimeMediaSource(device, WTF::move(hashSalts), pageIdentifier)
    , m_swiftKey(swiftKey)
    , m_deviceType(device.type())
{
}

CaptureSourceFacade::~CaptureSourceFacade()
{
    destroySwiftSource(m_swiftKey);
    if (auto callback = std::exchange(m_whenReadyCallback, { })) {
        callOnMainRunLoop([callback = WTF::move(callback)] mutable {
            callback({ "Source no longer needed"_s, MediaAccessDenialReason::InvalidAccess });
        });
    }
    while (!m_applyConstraintsCallbacks.isEmpty())
        m_applyConstraintsCallbacks.takeFirst()(ApplyConstraintsError { MediaConstraintType::Unknown, "Source no longer needed"_s });
    while (!m_photoProducers.isEmpty())
        m_photoProducers.takeFirst().reject("Source no longer needed"_s);
}

void CaptureSourceFacade::whenReady(CompletionHandler<void(CaptureSourceError&&)>&& callback)
{
    m_whenReadyCallback = WTF::move(callback);
    swiftWhenReady();
}

void CaptureSourceFacade::applyConstraints(const MediaConstraints& constraints, ApplyConstraintsHandler&& completion)
{
    m_applyConstraintsCallbacks.append(WTF::move(completion));
    Ref copy = adoptRef(*CaptureConstraints::create(MediaConstraints { constraints }));
    swiftApplyConstraints(copy.ptr());
}

// A display source reports no group, as DisplayCaptureSourceCocoa's settings and capabilities do.
String CaptureSourceFacade::groupIdForSettings() const
{
    if (CaptureDevice::isVideoScreenShare(m_deviceType))
        return { };
    return hashedGroupId();
}

// The id the constraints are evaluated against, read as RealtimeMediaSource::evaluateConstraints() reads it: as stored,
// where hashedId() asserts that both hashes are set, which a request without salts leaves empty. Only settings() and
// capabilities() ask for hashedId(), when their callers do, as the sources they replace did.
String CaptureSourceFacade::hashedIdForConstraints() const
{
    return isEphemeral() ? m_ephemeralHashedID : m_hashedID;
}

const RealtimeMediaSourceSettings& CaptureSourceFacade::settings()
{
    if (!m_currentSettings)
        m_currentSettings = captureSettings(swiftSettings(), name(), hashedId(), groupIdForSettings());
    return *m_currentSettings;
}

const RealtimeMediaSourceCapabilities& CaptureSourceFacade::capabilities()
{
    if (!m_capabilities)
        m_capabilities = captureCapabilities(swiftCapabilities(), hashedId(), groupIdForSettings());
    return *m_capabilities;
}

void CaptureSourceFacade::settingsDidChange(OptionSet<RealtimeMediaSourceSettings::Flag>)
{
    m_currentSettings = std::nullopt;
}

void CaptureSourceFacade::applyState(const CaptureSourceState& state)
{
    // RealtimeMediaSource's own fields, which its callers read without asking for settings(), as the source's setters of
    // them assigned. Their notifications are the flags'.
    m_size = { state.width, state.height };
    m_intrinsicSize = { state.intrinsicWidth, state.intrinsicHeight };
    m_frameRate = state.frameRate;
    m_zoom = state.zoom;
    m_volume = state.volume;
    m_sampleRate = state.sampleRate;
    m_sampleSize = state.sampleSize;
    m_facingMode = static_cast<VideoFacingMode>(state.facingMode);
    m_whiteBalanceMode = static_cast<MeteringMode>(state.whiteBalanceMode);
    m_torch = state.torch;
    m_echoCancellation = state.echoCancellation;
    m_presetsVersion = state.presetsVersion;

    auto flags = OptionSet<RealtimeMediaSourceSettings::Flag>::fromRaw(state.flags);
    if (!flags.isEmpty()) {
        notifySettingsDidChangeObservers(flags);
        for (uint32_t i = 0; i < state.extraNotifications; ++i)
            notifySettingsDidChangeObservers(flags);
    }

    if (state.deferredFlags) {
        scheduleDeferredTask([this, protectedThis = Ref { *this }, deferredFlags = state.deferredFlags] {
            swiftNotifySettingsDidChange(deferredFlags);
        });
    }
}

void CaptureSourceFacade::startProducingData()
{
    swiftStartProducingData();
    // CoreAudioCaptureSource::startProducingData() does, for the format the unit started with.
    if (m_deviceType == CaptureDevice::DeviceType::Microphone)
        m_currentSettings = std::nullopt;
}

// RealtimeMediaSource::endProducingData() stops the source, which clears its producing flag, as a camera's does; a
// microphone's and a display's do not, so one that ends while it produces keeps saying so. The Swift source then ends.
// Swift does not import RealtimeMediaSource, so it cannot call stop().
void CaptureSourceFacade::endProducingData()
{
    if (m_deviceType == CaptureDevice::DeviceType::Camera)
        stop();
    swiftEndProducingData();
}

void CaptureSourceFacade::setMuted(bool muted)
{
    // As RealtimeMediaSource::setMuted(): a source that is muted for an interruption stops before it is told it is not,
    // and the source's flag is assigned after that stop and before the start or stop that follows.
    if (this->muted() != muted && !muted && isProducingData())
        stop();
    swiftSetMuted(muted);
    RealtimeMediaSource::setMuted(muted);
}

std::optional<Vector<int>> CaptureSourceFacade::discreteSampleRates() const
{
    if (m_deviceType != CaptureDevice::DeviceType::Microphone)
        return std::nullopt;
    return microphoneDiscreteSampleRates();
}

// The format of the quanta this source delivers; null when it is not producing. Both callers copy it before returning to the
// run loop. It is replaced and freed only on the main thread (setMicrophoneFormat(), clearMicrophoneFormat(), the destructor,
// which is MainRunLoop), and the IO thread only reads it under the lock.
const AudioStreamDescription* CaptureSourceFacade::audioStreamDescription() const
{
    if (m_deviceType != CaptureDevice::DeviceType::Microphone)
        return nullptr;
    ASSERT(isMainThread());
    Locker locker { m_microphoneLock };
    return m_microphoneFormat.get();
}

std::optional<MediaVideoPresetTable> CaptureSourceFacade::videoPresetTable()
{
    // Only a camera has presets, as RealtimeVideoCaptureSource's.
    if (m_deviceType != CaptureDevice::DeviceType::Camera)
        return std::nullopt;
    if (m_loadedPresetsVersion != m_presetsVersion) {
        m_presets = swiftLoadPresets();
        m_loadedPresetsVersion = m_presetsVersion;
    }
    return MediaVideoPresetTable { m_presets.presets.span(), m_presets.frameRateRanges.span(), RealtimeVideoCaptureSource::standardVideoSizes(), m_presets.canResizeVideoFrames };
}

// The Swift source runs the operations queued behind a photo when it reports the photo, so the source is let go after that.
void CaptureSourceFacade::photoSettled()
{
    if (!m_photoProducers.isEmpty() || !m_photoKeepAlive)
        return;
    callOnMainRunLoop([protectedThis = std::exchange(m_photoKeepAlive, nullptr)] { });
}

auto CaptureSourceFacade::takePhoto(PhotoSettings&& settings) -> Ref<TakePhotoNativePromise>
{
    // Only a camera takes photos, as RealtimeVideoCaptureSource's.
    if (m_deviceType != CaptureDevice::DeviceType::Camera)
        return RealtimeMediaSource::takePhoto(WTF::move(settings));
    TakePhotoNativePromise::Producer producer;
    Ref promise = producer.promise();
    m_photoProducers.append(WTF::move(producer));
    if (!m_photoKeepAlive)
        m_photoKeepAlive = this;
    swiftTakePhoto(WTF::move(settings));
    return promise;
}

auto CaptureSourceFacade::getPhotoCapabilities() -> Ref<PhotoCapabilitiesNativePromise>
{
    if (m_deviceType != CaptureDevice::DeviceType::Camera)
        return RealtimeMediaSource::getPhotoCapabilities();
    // Once, as the camera's own.
    if (!m_photoCapabilities)
        m_photoCapabilities = swiftPhotoCapabilities();
    return PhotoCapabilitiesNativePromise::createAndResolve(*m_photoCapabilities);
}

auto CaptureSourceFacade::getPhotoSettings() -> Ref<PhotoSettingsNativePromise>
{
    if (m_deviceType != CaptureDevice::DeviceType::Camera)
        return RealtimeMediaSource::getPhotoSettings();
    return PhotoSettingsNativePromise::createAndResolve(swiftPhotoSettings());
}

void CaptureSourceFacade::setMicrophoneFormat(AudioStreamBasicDescription description, uint32_t maximumFrameCount)
{
    auto format = makeUnique<CAAudioStreamDescription>(description);
    // Checked once here, so that the IO thread copies only into a buffer built for a linear PCM format with channels.
    if (description.mFormatID != kAudioFormatLinearPCM || !format->numberOfChannelStreams() || !format->bytesPerFrame() || !WebAudioBufferList::isSupportedDescription(*format, maximumFrameCount)) {
        clearMicrophoneFormat();
        return;
    }
    RefPtr<AudioSampleBufferList> sampleBuffer = AudioSampleBufferList::create(*format, maximumFrameCount);
    {
        Locker locker { m_microphoneLock };
        std::swap(sampleBuffer, m_microphoneSampleBuffer);
        std::swap(format, m_microphoneFormat);
    }
    // The old buffer and format are freed here, outside the lock the IO thread takes.
}

void CaptureSourceFacade::clearMicrophoneFormat()
{
    RefPtr<AudioSampleBufferList> sampleBuffer;
    std::unique_ptr<CAAudioStreamDescription> format;
    {
        Locker locker { m_microphoneLock };
        std::swap(sampleBuffer, m_microphoneSampleBuffer);
        std::swap(format, m_microphoneFormat);
    }
}

void CaptureSourceFacade::deliverMicrophoneSamplesTo(const CaptureSourceSink& sink, const AudioBufferList* list, const AudioCaptureTimes& times)
{
    if (!list)
        return;
    auto buffers = span(*list);

    // Declared before the lock, so that the last reference, if this is one, goes after it.
    RefPtr facade = sink.facade();
    if (!facade)
        return;

    Locker locker { facade->m_microphoneLock };
    ForbidMallocUseForCurrentThreadScope forbidMallocUse;

    auto* sampleBuffer = facade->m_microphoneSampleBuffer.get();
    auto* format = facade->m_microphoneFormat.get();
    if (!sampleBuffer || !format || !format->bytesPerFrame())
        return;

    sampleBuffer->reset();
    auto destinationBuffers = span(*sampleBuffer->bufferList().list());
    auto bufferCount = std::min(destinationBuffers.size(), buffers.size());
    if (!bufferCount)
        return;

    size_t frameCount = std::numeric_limits<size_t>::max();
    for (size_t index = 0; index < bufferCount; ++index) {
        auto& source = buffers[index];
        auto& destination = destinationBuffers[index];
        auto byteCount = std::min(source.mDataByteSize, destination.mDataByteSize);
        if (byteCount)
            memcpySpan(mutableSpan<uint8_t>(destination).first(byteCount), span<uint8_t>(source).first(byteCount));
        destination.mDataByteSize = byteCount;
        frameCount = std::min<size_t>(frameCount, byteCount / format->bytesPerFrame());
    }

    sampleBuffer->setTimes(times.bufferTimestamp, times.bufferHostTime);
    MediaTime time(times.mediaTimeValue, times.mediaTimeScale);
    if (facade->isProducingData())
        facade->audioSamplesAvailable(time, sampleBuffer->bufferList(), *format, frameCount);
}

} // namespace WebCore

#endif // ENABLE(MEDIA_STREAM) && PLATFORM(COCOA)
