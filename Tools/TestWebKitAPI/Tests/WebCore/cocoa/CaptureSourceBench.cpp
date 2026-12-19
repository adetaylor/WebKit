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

#if ENABLE(MEDIA_STREAM) && PLATFORM(COCOA)

#include "Helpers/Test.h"
#include <CoreFoundation/CoreFoundation.h>
#include <WebCore/AudioStreamDescription.h>
#include <WebCore/CaptureDevice.h>
#include <WebCore/CoreAudioCaptureUnit.h>
#include <WebCore/DisplayCaptureManager.h>
#include <WebCore/MediaConstraints.h>
#include <WebCore/MediaStreamRequest.h>
#include <WebCore/MockMediaDevice.h>
#include <WebCore/MockRealtimeMediaSourceCenter.h>
#include <WebCore/PlatformAudioData.h>
#include <WebCore/RealtimeMediaSource.h>
#include <WebCore/RealtimeMediaSourceCapabilities.h>
#include <WebCore/RealtimeMediaSourceCenter.h>
#include <WebCore/RealtimeMediaSourceSettings.h>
#include <WebCore/VideoFrame.h>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <mutex>
#include <optional>
#include <sys/resource.h>
#include <wtf/CheckedPtr.h>
#include <wtf/Lock.h>
#include <wtf/MonotonicTime.h>
#include <wtf/RunLoop.h>
#include <wtf/StdLibExtras.h>
#include <wtf/Vector.h>
#include <wtf/text/ASCIILiteral.h>
#include <wtf/text/StringView.h>
#include <wtf/text/WTFString.h>

// The cost of capture through the production entry points, with the mock devices: the RealtimeMediaSourceCenter's
// factories create the sources, and the RealtimeMediaSource API drives them, so the same file measures whichever
// RealtimeMediaSource subclasses the factories return. It names no facade class.
//
// Each test runs one pass over its input and compares a digest of what the pass produced (settings, capabilities,
// errors, the first frame's or audio quantum's format, the devices a request validates to) with the value recorded from
// the C++ facades. With WEBKIT_RUN_BENCHMARKS=1 it then runs a second pass of a fixed amount of work and prints
// "<Shape>: <ms> ms 0.0 MB/s checksum=<digest>": no shape has a byte rate, so the ms is the figure. The
// checksum is the first pass's. A shape whose recorded value is still zero prints the checksum and asserts only that it
// is not zero.
//
// The mock generators run on their own clocks (a RunLoop timer per mock camera or display, a timer per audio unit), and
// the base has no hook to step them, so the wall time of a delivery shape is the source's rate and nothing else. The
// three delivery shapes therefore print the process's CPU time (getrusage, user plus system, every thread) between the
// first delivered frame or sample and the one that completes deliverySeconds of the source's own rate, scaled to that
// fixed amount of delivery. After the timed pass each prints "<Shape>Control": the CPU time of the same source started
// with no observer over the same wall window, which is the share of the figure that the observers' delivery path does
// not account for. The shapes wait, on the main run loop, in coarse steps. Their digests hold what does not depend on
// timing (settings, the first frame's size, rotation, mirroring and pixel format, the audio format), never counts,
// timestamps or pixels.

namespace TestWebKitAPI {

using namespace WebCore;

// Recorded from the C++ mock and capture sources; a shape whose value is still zero prints its checksum.
// MicrophoneQuantumDelivery's stays zero until it is recorded on a machine where the mock microphone delivers: on one
// where it renders nothing, the source fails capture after the unit's one-second check, and the shape fails.
static constexpr uint64_t expectedMockCameraFrameDelivery = 0x8a746fc64e928926;
static constexpr uint64_t expectedDisplayFrameDelivery = 0xb7f34fd05bd63e15;
static constexpr uint64_t expectedMicrophoneQuantumDelivery = 0;
static constexpr uint64_t expectedApplyConstraintsCamera = 0x72b3bb8fa5b70057;
static constexpr uint64_t expectedSettingsCapabilities = 0x203a7d92358c5a20;
static constexpr uint64_t expectedValidateRequestConstraints = 0x5f708b350c5ed6c8;
static constexpr uint64_t expectedCreateStartStop = 0xb3b65d5c5a4ef129;
static constexpr uint64_t expectedTakePhotoCamera = 0x4d58206da03a80b9;
static constexpr uint64_t expectedMuteInterrupt = 0x2db6c38203e24b03;

// Work of the timed pass, fixed so that every build does the same work; the delivery shapes take their length from the
// source's rate (below).
static constexpr double deliverySeconds = 3;
static constexpr double controlWarmUpSeconds = 0.25;
static constexpr double deliveryWaitStep = 0.05;
static constexpr unsigned takePhotoRounds = 40; // Each round reads the capabilities and settings and takes three photos.
static constexpr unsigned muteInterruptRounds = 150; // Each round mutes, unmutes, interrupts and resumes both sources.
static constexpr unsigned digestFrames = 6; // Frames (or sample frames per 1024) the checksummed pass waits for.
static constexpr unsigned digestAudioFrames = 4096;
static constexpr unsigned applyConstraintsRounds = 400; // Each round applies all of the constraint sets.
static constexpr unsigned settingsReadsPerSource = 1500000; // Each read is one settings() and one capabilities().
static constexpr unsigned validateRounds = 300; // Each round validates all of the requests.
static constexpr unsigned createStartStopRounds = 150; // Each round creates, starts and stops each of the three kinds.

static constexpr Seconds waitLimit = 20_s;

namespace {

class Digest {
public:
    uint64_t value() const { return m_value; }

    void add(uint64_t word)
    {
        for (unsigned i = 0; i < 8; ++i)
            addByte((word >> (8 * i)) & 0xff);
    }

    void addDouble(double value)
    {
        add(static_cast<uint64_t>(std::llround(value * 1000)));
    }

    void add(StringView string)
    {
        if (string.isNull()) {
            add(~0ull);
            return;
        }
        add(string.length());
        for (unsigned i = 0; i < string.length(); ++i) {
            char16_t character = string[i];
            addByte(character & 0xff);
            addByte(character >> 8);
        }
    }

private:
    void addByte(uint8_t byte)
    {
        m_value ^= byte;
        m_value *= 1099511628211ull;
    }

    uint64_t m_value { 1469598103934665603ull };
};

// Blocks on the main run loop in short steps until the predicate holds; false after the limit.
template<typename Predicate>
bool waitUntil(Predicate&& done, double step = 0.002)
{
    auto deadline = MonotonicTime::now() + waitLimit;
    while (!done()) {
        if (MonotonicTime::now() > deadline)
            return false;
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, step, true);
    }
    return true;
}

// Runs the main run loop for the whole of the time.
void runFor(double seconds)
{
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, seconds, false);
}

// Handles what is already queued on the main run loop, without waiting.
void drain()
{
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0, true);
}

// The process's CPU time, user plus system, of every thread.
double processCPUMilliseconds()
{
    struct rusage usage { };
    getrusage(RUSAGE_SELF, &usage);
    return (usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) * 1000.0 + (usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1000.0;
}

// The process's CPU time between a delivery thread's first delivery and the one that reaches the target amount, in
// whatever unit the delivery counts (frames, sample frames). One thread delivers, and the main thread reads it once
// done() is true.
class CPUWindow {
public:
    void setTarget(uint64_t target) { m_target = target; }

    void delivered(uint64_t before, uint64_t after)
    {
        if (!m_target)
            return;
        if (!before) {
            m_startCPU = processCPUMilliseconds();
            m_firstUnits = after;
        }
        if (after >= m_target && !m_done.load(std::memory_order_relaxed)) {
            m_endCPU = processCPUMilliseconds();
            m_endUnits = after;
            m_done.store(true, std::memory_order_release);
        }
    }

    bool done() const { return m_done.load(std::memory_order_acquire); }

    // The window's CPU time, scaled to the target amount of delivery.
    double scaledMilliseconds() const
    {
        uint64_t units = m_endUnits - m_firstUnits;
        if (!units)
            return 0;
        return (m_endCPU - m_startCPU) * static_cast<double>(m_target) / units;
    }

private:
    uint64_t m_target { 0 };
    double m_startCPU { 0 };
    double m_endCPU { 0 };
    uint64_t m_firstUnits { 0 };
    uint64_t m_endUnits { 0 };
    std::atomic<bool> m_done { false };
};

// Waits for a native promise on the main run loop.
template<typename Promise>
typename Promise::Result settle(Ref<Promise>&& promise)
{
    std::optional<typename Promise::Result> result;
    promise->whenSettled(RunLoop::mainSingleton(), [&](auto&& value) {
        result = WTF::move(value);
    });
    bool settled = waitUntil([&] {
        return result.has_value();
    });
    RELEASE_ASSERT(settled);
    return WTF::move(*result);
}

// The mock centre on, with its default devices, for the life of a test.
class MockCentreScope {
public:
    MockCentreScope()
    {
#if ASSERT_ENABLED
        // The GPU process allows the audio unit to start (GPUProcess::GPUProcess); a test process is not one, and the
        // unit asserts that it was allowed before a microphone source starts.
        static std::once_flag allowStartingOnce;
        std::call_once(allowStartingOnce, [] {
            CoreAudioCaptureUnit::allowStarting();
        });
#endif
        MockRealtimeMediaSourceCenter::setMockRealtimeMediaSourceCenterEnabled(true);
        MockRealtimeMediaSourceCenter::resetDevices();
    }

    ~MockCentreScope()
    {
        MockRealtimeMediaSourceCenter::setMockRealtimeMediaSourceCenterEnabled(false);
    }
};

MediaDeviceHashSalts benchSalts()
{
    return { "capture-source-bench-persistent"_s, "capture-source-bench-ephemeral"_s };
}

// The devices the centre enumerates, as the UI process gets them, with the displays. getMediaStreamDevices() lists the
// displays only when their manager asks to be enumerated, which the mock's does not; getDisplayMedia() reads them from
// that manager, as this does.
Vector<CaptureDevice> enumerateDevices()
{
    auto& center = RealtimeMediaSourceCenter::singleton();
    Vector<CaptureDevice> devices;
    bool done = false;
    center.getMediaStreamDevices([&](Vector<CaptureDevice>&& result) {
        devices = WTF::move(result);
        done = true;
    });
    EXPECT_TRUE(waitUntil([&] {
        return done;
    }));
    auto& displayManager = center.displayCaptureFactory().displayCaptureDeviceManager();
    if (!displayManager.requiresCaptureDevicesEnumeration())
        devices.appendVector(displayManager.captureDevices());
    return devices;
}

CaptureDevice deviceNamed(const Vector<CaptureDevice>& devices, ASCIILiteral label)
{
    for (auto& device : devices) {
        if (device.label() == label)
            return device;
    }
    ADD_FAILURE() << "no mock device " << label.characters();
    return { };
}

// Creates a source through the centre's factory for the device's kind.
Ref<RealtimeMediaSource> createSource(const CaptureDevice& device, const MediaConstraints* constraints = nullptr)
{
    auto& center = RealtimeMediaSourceCenter::singleton();
    CaptureSourceOrError result;
    switch (device.type()) {
    case CaptureDevice::DeviceType::Camera:
        result = center.videoCaptureFactory().createVideoCaptureSource(device, benchSalts(), constraints, std::nullopt);
        break;
    case CaptureDevice::DeviceType::Microphone:
        result = center.audioCaptureFactory().createAudioCaptureSource(device, benchSalts(), constraints, std::nullopt);
        break;
    default:
        result = center.displayCaptureFactory().createDisplayCaptureSource(device, benchSalts(), constraints, std::nullopt);
        break;
    }
    RELEASE_ASSERT(result);
    return result.source();
}

bool waitUntilReady(RealtimeMediaSource& source)
{
    bool done = false;
    bool failed = false;
    source.whenReady([&](CaptureSourceError&& error) {
        failed = !!error;
        done = true;
    });
    EXPECT_TRUE(waitUntil([&] {
        return done;
    }));
    return !failed;
}

void addSettings(Digest& digest, const RealtimeMediaSourceSettings& settings)
{
    digest.add(settings.width());
    digest.add(settings.height());
    digest.addDouble(settings.frameRate());
    digest.add(static_cast<uint64_t>(settings.facingMode()));
    digest.addDouble(settings.volume());
    digest.add(settings.sampleRate());
    digest.add(settings.sampleSize());
    digest.add(settings.echoCancellation());
    digest.add(settings.deviceId());
    digest.add(settings.groupId());
    digest.add(settings.label());
    digest.add(static_cast<uint64_t>(settings.displaySurface()));
    digest.add(settings.logicalSurface());
    digest.add(static_cast<uint64_t>(settings.whiteBalanceMode()));
    digest.addDouble(settings.zoom());
    digest.add(settings.torch());
    digest.add(settings.backgroundBlur());
    digest.add(settings.powerEfficient());
}

void addCapabilities(Digest& digest, const RealtimeMediaSourceCapabilities& capabilities)
{
    digest.add(capabilities.width().min());
    digest.add(capabilities.width().max());
    digest.add(capabilities.height().min());
    digest.add(capabilities.height().max());
    digest.addDouble(capabilities.aspectRatio().min());
    digest.addDouble(capabilities.aspectRatio().max());
    digest.addDouble(capabilities.frameRate().min());
    digest.addDouble(capabilities.frameRate().max());
    digest.add(capabilities.facingMode().size());
    for (auto mode : capabilities.facingMode())
        digest.add(static_cast<uint64_t>(mode));
    digest.addDouble(capabilities.volume().min());
    digest.addDouble(capabilities.volume().max());
    digest.add(capabilities.sampleRate().min());
    digest.add(capabilities.sampleRate().max());
    digest.add(capabilities.sampleSize().min());
    digest.add(capabilities.sampleSize().max());
    digest.add(static_cast<uint64_t>(capabilities.echoCancellation()));
    digest.add(capabilities.deviceId());
    digest.add(capabilities.groupId());
    digest.add(capabilities.whiteBalanceModes().size());
    for (auto mode : capabilities.whiteBalanceModes())
        digest.add(static_cast<uint64_t>(mode));
    digest.addDouble(capabilities.zoom().min());
    digest.addDouble(capabilities.zoom().max());
    digest.add(capabilities.torch());
    digest.add(capabilities.backgroundBlur() == RealtimeMediaSourceCapabilities::BackgroundBlur::On);
    digest.add(capabilities.powerEfficient());
}

// Counts the video frames a source delivers (on its capture thread) and keeps what is the same on every run: the
// first frame's format, and whether every later frame has it too.
class FrameCounter final : public RealtimeMediaSource::VideoFrameObserver {
public:
    void videoFrameAvailable(VideoFrame& frame, VideoFrameTimeMetadata) final
    {
        auto size = frame.presentationSize();
        {
            Locker locker { m_lock };
            Format format { size.width(), size.height(), static_cast<uint16_t>(frame.rotation()), frame.isMirrored(), frame.pixelFormat() };
            if (!m_first)
                m_first = format;
            else if (!(*m_first == format))
                m_uniform = false;
        }
        uint64_t before = m_frames.load(std::memory_order_relaxed);
        m_window.delivered(before, before + 1);
        m_frames.fetch_add(1, std::memory_order_release);
    }

    uint64_t frames() const { return m_frames.load(std::memory_order_acquire); }
    CPUWindow& window() { return m_window; }

    void addFormatTo(Digest& digest)
    {
        Locker locker { m_lock };
        digest.add(m_first.has_value());
        if (m_first) {
            digest.add(m_first->width);
            digest.add(m_first->height);
            digest.add(m_first->rotation);
            digest.add(m_first->mirrored);
            digest.add(m_first->pixelFormat);
        }
        digest.add(m_uniform);
    }

private:
    struct Format {
        int width;
        int height;
        uint16_t rotation;
        bool mirrored;
        uint32_t pixelFormat;
        bool operator==(const Format&) const = default;
    };

    std::atomic<uint64_t> m_frames { 0 };
    CPUWindow m_window;
    Lock m_lock;
    std::optional<Format> m_first WTF_GUARDED_BY_LOCK(m_lock);
    bool m_uniform WTF_GUARDED_BY_LOCK(m_lock) { true };
};

// Counts the sample frames a source delivers (on its IO or render thread) and keeps the first quantum's format.
class AudioCounter final : public RealtimeMediaSource::AudioSampleObserver, public CanMakeCheckedPtr<AudioCounter> {
    WTF_DEPRECATED_MAKE_FAST_ALLOCATED(AudioCounter);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(AudioCounter);
public:
    OVERRIDE_ABSTRACT_CAN_MAKE_CHECKEDPTR(CanMakeCheckedPtr<AudioCounter>);
    void audioSamplesAvailable(const WTF::MediaTime&, const PlatformAudioData&, const AudioStreamDescription& description, size_t numberOfFrames) final
    {
        {
            Locker locker { m_lock };
            Format format { static_cast<uint32_t>(description.format()), description.sampleRate(), description.numberOfChannels(), description.sampleWordSize(), description.isInterleaved(), description.isFloat(), description.isSignedInteger() };
            if (!m_first)
                m_first = format;
            else if (!(*m_first == format))
                m_uniform = false;
        }
        uint64_t before = m_frames.load(std::memory_order_relaxed);
        m_window.delivered(before, before + numberOfFrames);
        m_frames.fetch_add(numberOfFrames, std::memory_order_release);
    }

    uint64_t frames() const { return m_frames.load(std::memory_order_acquire); }
    CPUWindow& window() { return m_window; }

    // Whether the first quantum had this sample rate and channel count.
    bool firstFormatIs(double sampleRate, uint32_t channels)
    {
        Locker locker { m_lock };
        return m_first && m_first->sampleRate == sampleRate && m_first->channels == channels;
    }

    void addFormatTo(Digest& digest)
    {
        Locker locker { m_lock };
        digest.add(m_first.has_value());
        if (m_first) {
            digest.add(m_first->format);
            digest.addDouble(m_first->sampleRate);
            digest.add(m_first->channels);
            digest.add(m_first->wordSize);
            digest.add(m_first->interleaved);
            digest.add(m_first->isFloat);
            digest.add(m_first->isSigned);
        }
        digest.add(m_uniform);
    }

private:
    struct Format {
        uint32_t format;
        double sampleRate;
        uint32_t channels;
        uint32_t wordSize;
        bool interleaved;
        bool isFloat;
        bool isSigned;
        bool operator==(const Format&) const = default;
    };

    std::atomic<uint64_t> m_frames { 0 };
    CPUWindow m_window;
    Lock m_lock;
    std::optional<Format> m_first WTF_GUARDED_BY_LOCK(m_lock);
    bool m_uniform WTF_GUARDED_BY_LOCK(m_lock) { true };
};

// Counts the events a source reports on the main thread.
class EventCounter final : public RealtimeMediaSourceObserver, public CanMakeCheckedPtr<EventCounter> {
    WTF_DEPRECATED_MAKE_FAST_ALLOCATED(EventCounter);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(EventCounter);
public:
    OVERRIDE_ABSTRACT_CAN_MAKE_CHECKEDPTR(CanMakeCheckedPtr<EventCounter>);
    uint64_t events() const { return m_events; }

private:
    void sourceStarted() final { ++m_events; }
    void sourceStopped() final { ++m_events; }
    void sourceMutedChanged() final { ++m_events; }
    void sourceSettingsChanged() final { ++m_events; }
    void sourceConfigurationChanged() final { ++m_events; }

    uint64_t m_events { 0 };
};

// What a shape does once: with the digest wanted, returns the digest of its outputs; without, a cheap sum, so that the
// pass that is timed does not pay for the digest. A delivery shape also returns the CPU time it measured, which the
// timed pass prints in place of the wall time.
struct PassResult {
    uint64_t value { 0 };
    std::optional<double> cpuMilliseconds;
};

// control, for a delivery shape, returns the CPU time of the same source with no observer over the same wall window.
template<typename Pass, typename Control>
void runShape(ASCIILiteral name, uint64_t expected, Pass&& pass, Control&& control)
{
    auto checksummed = pass(true);
    if (expected)
        EXPECT_EQ(checksummed.value, expected) << name.characters();
    else {
        EXPECT_NE(checksummed.value, 0u) << name.characters();
        SAFE_PRINTF("%s: checksum=%016llx (not yet recorded)\n", name, static_cast<unsigned long long>(checksummed.value));
    }
    if (!getenv("WEBKIT_RUN_BENCHMARKS"))
        return;

    // One timed pass of a fixed amount of work, so that builds are compared by what they take for the same work.
    auto start = MonotonicTime::now();
    auto timed = pass(false);
    Seconds elapsed = MonotonicTime::now() - start;
    double milliseconds = timed.cpuMilliseconds.value_or(elapsed.milliseconds());
    SAFE_PRINTF("%s: %.1f ms 0.0 MB/s checksum=%016llx\n", name, milliseconds, static_cast<unsigned long long>(checksummed.value));

    if (auto controlMilliseconds = control())
        SAFE_PRINTF("%sControl: %.1f ms 0.0 MB/s checksum=%016llx\n", name, *controlMilliseconds, static_cast<unsigned long long>(checksummed.value));
}

template<typename Pass>
void runShape(ASCIILiteral name, uint64_t expected, Pass&& pass)
{
    runShape(name, expected, pass, [] {
        return std::optional<double> { };
    });
}

// The source started with no observer, for the same wall window the delivery shapes measure: what the mock's own
// generation costs, which every build shares.
std::optional<double> observerFreeControl(RealtimeMediaSource& source)
{
    source.start();
    runFor(controlWarmUpSeconds);
    double before = processCPUMilliseconds();
    runFor(deliverySeconds);
    double cpu = processCPUMilliseconds() - before;
    source.stop();
    return cpu;
}

// Starts the source, waits for the frames, stops it. Used by the two video delivery shapes.
PassResult deliverVideo(RealtimeMediaSource& source, bool withDigest)
{
    Digest digest;
    FrameCounter counter;
    EXPECT_TRUE(waitUntilReady(source));

    // The checksummed pass waits for a few frames; the timed pass for deliverySeconds at the source's own rate.
    double rate = source.settings().frameRate();
    uint64_t target = digestFrames;
    if (!withDigest) {
        target = std::max<uint64_t>(digestFrames, std::llround((rate > 0 ? rate : 30) * deliverySeconds));
        counter.window().setTarget(target);
    }
    source.addVideoFrameObserver(counter);
    source.start();

    bool arrived;
    if (withDigest) {
        arrived = waitUntil([&] {
            return counter.frames() >= target;
        }, deliveryWaitStep);
    } else {
        arrived = waitUntil([&] {
            return counter.window().done();
        }, deliveryWaitStep);
    }
    EXPECT_TRUE(arrived);

    source.stop();
    source.removeVideoFrameObserver(counter);

    if (withDigest) {
        digest.add(arrived);
        addSettings(digest, source.settings());
        counter.addFormatTo(digest);
        return { digest.value(), std::nullopt };
    }
    return { counter.frames(), counter.window().scaledMilliseconds() };
}

// A constraints set of the given mandatory and ideal values; 0 leaves one out.
MediaConstraints videoConstraints(int exactWidth, int exactHeight, int idealWidth, int idealHeight, double idealFrameRate)
{
    MediaConstraints constraints;
    constraints.isValid = true;
    auto setInt = [&](MediaConstraintType type, int exact, int ideal) {
        if (!exact && !ideal)
            return;
        IntConstraint constraint;
        if (exact)
            constraint.setExact(exact);
        if (ideal)
            constraint.setIdeal(ideal);
        constraints.mandatoryConstraints.set(type, WTF::move(constraint));
    };
    setInt(MediaConstraintType::Width, exactWidth, idealWidth);
    setInt(MediaConstraintType::Height, exactHeight, idealHeight);
    if (idealFrameRate > 0) {
        DoubleConstraint frameRate;
        frameRate.setIdeal(idealFrameRate);
        constraints.mandatoryConstraints.set(MediaConstraintType::FrameRate, WTF::move(frameRate));
    }
    return constraints;
}

MediaConstraints facingModeConstraints(const String& exact)
{
    MediaConstraints constraints;
    constraints.isValid = true;
    StringConstraint facingMode;
    facingMode.setExact(exact);
    constraints.mandatoryConstraints.set(MediaConstraintType::FacingMode, WTF::move(facingMode));
    return constraints;
}

MediaConstraints audioConstraints(int idealSampleRate, std::optional<bool> exactEchoCancellation)
{
    MediaConstraints constraints;
    constraints.isValid = true;
    if (idealSampleRate) {
        IntConstraint sampleRate;
        sampleRate.setIdeal(idealSampleRate);
        constraints.mandatoryConstraints.set(MediaConstraintType::SampleRate, WTF::move(sampleRate));
    }
    if (exactEchoCancellation) {
        BooleanConstraint echoCancellation;
        echoCancellation.setExact(*exactEchoCancellation);
        constraints.mandatoryConstraints.set(MediaConstraintType::EchoCancellation, WTF::move(echoCancellation));
    }
    return constraints;
}

} // namespace

// Not a shape: the start-up process whose cost a comparison of builds subtracts.
TEST(CaptureSourceBench, StartUp)
{
}

// Mock camera 2 (the one with a 120 fps preset), asked for 1280x720 at 120: frames from the generator's thread to the
// observer, through the source's frame delivery.
TEST(CaptureSourceBench, MockCameraFrameDelivery)
{
    MockCentreScope scope;
    auto camera = deviceNamed(enumerateDevices(), "Mock video device 2"_s);
    auto constraints = videoConstraints(0, 0, 1280, 720, 120);
    Ref source = createSource(camera, &constraints);
    runShape("MockCameraFrameDelivery"_s, expectedMockCameraFrameDelivery, [&](bool withDigest) {
        return deliverVideo(source.get(), withDigest);
    }, [&] {
        return observerFreeControl(source.get());
    });
}

// Mock screen 1 (1920x1080), asked for 1280x720 so that frames are scaled and cropped on the way, with the plain
// observer. (An observer with a size and rate, addVideoFrameObserver(observer, size, rate), adds the frame adaptor;
// not used here so that the frame count does not depend on the adaptor's rate limiting.)
TEST(CaptureSourceBench, DisplayFrameDelivery)
{
    MockCentreScope scope;
    auto screen = deviceNamed(enumerateDevices(), "Mock screen device 1"_s);
    auto constraints = videoConstraints(0, 0, 1280, 720, 0);
    Ref source = createSource(screen, &constraints);
    runShape("DisplayFrameDelivery"_s, expectedDisplayFrameDelivery, [&](bool withDigest) {
        return deliverVideo(source.get(), withDigest);
    }, [&] {
        return observerFreeControl(source.get());
    });
}

// Mock microphone 1 (44.1 kHz, mono) with two sample observers, so that the unit's fan-out is exercised: the audio
// unit's quanta to the observers.
TEST(CaptureSourceBench, MicrophoneQuantumDelivery)
{
    MockCentreScope scope;
    auto microphone = deviceNamed(enumerateDevices(), "Mock audio device 1"_s);
    Ref source = createSource(microphone);
    runShape("MicrophoneQuantumDelivery"_s, expectedMicrophoneQuantumDelivery, [&](bool withDigest) {
        Digest digest;
        // CanMakeCheckedPtr objects are heap-allocated: a Debug build asserts when one is destroyed other than by delete.
        auto counterOwner = makeUnique<AudioCounter>();
        auto secondCounterOwner = makeUnique<AudioCounter>();
        AudioCounter& counter = *counterOwner;
        AudioCounter& secondCounter = *secondCounterOwner;
        EXPECT_TRUE(waitUntilReady(source.get()));

        uint64_t target = digestAudioFrames;
        if (!withDigest) {
            double sampleRate = source->settings().sampleRate() ? source->settings().sampleRate() : 44100;
            target = std::max<uint64_t>(digestAudioFrames, std::llround(sampleRate * deliverySeconds));
            counter.window().setTarget(target);
        }
        source->addAudioSampleObserver(counter);
        source->addAudioSampleObserver(secondCounter);
        source->start();

        // A unit that renders nothing fails capture after its check interval; the wait stops there.
        auto hasArrived = [&] {
            if (withDigest)
                return counter.frames() >= target && secondCounter.frames() >= target;
            return counter.window().done();
        };
        waitUntil([&] {
            return hasArrived() || source->captureDidFail();
        }, deliveryWaitStep);
        bool arrived = hasArrived();
        EXPECT_TRUE(arrived);
        // The microphone's format is what the quanta have: outgoing audio reads it from the source (RealtimeOutgoingAudioSourceCocoa).
        if (arrived) {
            auto* description = source->audioStreamDescription();
            EXPECT_TRUE(description);
            if (description)
                EXPECT_TRUE(counter.firstFormatIs(description->sampleRate(), description->numberOfChannels()));
        }

        source->stop();
        source->removeAudioSampleObserver(counter);
        source->removeAudioSampleObserver(secondCounter);

        if (withDigest) {
            digest.add(arrived);
            addSettings(digest, source->settings());
            counter.addFormatTo(digest);
            secondCounter.addFormatTo(digest);
            return PassResult { digest.value(), std::nullopt };
        }
        return PassResult { counter.frames(), counter.window().scaledMilliseconds() };
    }, [&] {
        return observerFreeControl(source.get());
    });
}

// Mock camera 1 (presets 2560x1440, 1280x720, 640x480, 112x112), not started: constraints sets that move the size and
// rate, ones that clamp, and ones that fail (a size no preset has, a facing mode the camera does not have). The
// checksum covers each outcome and the settings after it.
TEST(CaptureSourceBench, ApplyConstraintsCamera)
{
    MockCentreScope scope;
    auto camera = deviceNamed(enumerateDevices(), "Mock video device 1"_s);
    Ref source = createSource(camera);
    EXPECT_TRUE(waitUntilReady(source.get()));

    Vector<MediaConstraints> sets;
    sets.append(videoConstraints(1280, 720, 0, 0, 0));
    sets.append(videoConstraints(640, 480, 0, 0, 15));
    sets.append(videoConstraints(0, 0, 2560, 1440, 30));
    sets.append(videoConstraints(0, 0, 112, 112, 5));
    sets.append(videoConstraints(0, 0, 1920, 1080, 25));
    sets.append(videoConstraints(99999, 99999, 0, 0, 0));
    sets.append(facingModeConstraints("environment"_s));
    sets.append(facingModeConstraints("user"_s));
    sets.append(videoConstraints(0, 0, 1280, 720, 30));

    runShape("ApplyConstraintsCamera"_s, expectedApplyConstraintsCamera, [&](bool withDigest) {
        Digest digest;
        uint64_t sum = 0;
        unsigned rounds = withDigest ? 1 : applyConstraintsRounds;
        for (unsigned round = 0; round < rounds; ++round) {
            for (auto& constraints : sets) {
                bool done = false;
                std::optional<RealtimeMediaSource::ApplyConstraintsError> failure;
                source->applyConstraints(constraints, [&](std::optional<RealtimeMediaSource::ApplyConstraintsError>&& error) {
                    failure = WTF::move(error);
                    done = true;
                });
                if (!done) {
                    EXPECT_TRUE(waitUntil([&] {
                        return done;
                    }));
                }
                auto& settings = source->settings();
                sum += settings.width() + settings.height() + (failure ? 1 : 0);
                if (withDigest) {
                    digest.add(failure.has_value());
                    if (failure) {
                        digest.add(static_cast<uint64_t>(failure->invalidConstraint));
                        digest.add(failure->message);
                    }
                    addSettings(digest, settings);
                }
            }
        }
        return PassResult { withDigest ? digest.value() : sum, std::nullopt };
    });
}

// settings() and capabilities() on a mock camera, microphone and screen, read in a tight loop: the getters the
// observers and the UI process's constraint evaluation call for every request.
TEST(CaptureSourceBench, SettingsCapabilities)
{
    MockCentreScope scope;
    auto devices = enumerateDevices();
    Vector<Ref<RealtimeMediaSource>> sources;
    for (auto label : { "Mock video device 1"_s, "Mock audio device 1"_s, "Mock screen device 1"_s }) {
        Ref source = createSource(deviceNamed(devices, label));
        EXPECT_TRUE(waitUntilReady(source.get()));
        sources.append(WTF::move(source));
    }

    runShape("SettingsCapabilities"_s, expectedSettingsCapabilities, [&](bool withDigest) {
        Digest digest;
        uint64_t sum = 0;
        unsigned reads = withDigest ? 1 : settingsReadsPerSource;
        for (auto& source : sources) {
            for (unsigned read = 0; read < reads; ++read) {
                auto& settings = source->settings();
                auto& capabilities = source->capabilities();
                sum += settings.width() + settings.sampleRate() + capabilities.width().max() + capabilities.sampleRate().max();
            }
            if (withDigest) {
                addSettings(digest, source->settings());
                addCapabilities(digest, source->capabilities());
            }
        }
        return PassResult { withDigest ? digest.value() : sum, std::nullopt };
    });
}

// The UI process's path: the centre enumerates the mock devices, creates a source for each to evaluate the request's
// constraints against it, and returns the devices that match, best first. Requests that match a few devices, one, and
// none; user media and display media.
TEST(CaptureSourceBench, ValidateRequestConstraints)
{
    MockCentreScope scope;
    auto devices = enumerateDevices();
    auto camera2 = deviceNamed(devices, "Mock video device 2"_s);

    Vector<MediaStreamRequest> requests;
    {
        MediaStreamRequest request;
        request.videoConstraints = videoConstraints(0, 0, 1280, 720, 30);
        requests.append(WTF::move(request));
    }
    {
        MediaStreamRequest request;
        request.videoConstraints = facingModeConstraints("environment"_s);
        requests.append(WTF::move(request));
    }
    {
        MediaStreamRequest request;
        request.audioConstraints = audioConstraints(48000, std::nullopt);
        request.videoConstraints = videoConstraints(0, 0, 640, 480, 15);
        requests.append(WTF::move(request));
    }
    {
        MediaStreamRequest request;
        request.audioConstraints = audioConstraints(0, true);
        requests.append(WTF::move(request));
    }
    {
        // No camera has this size: the request fails with the width constraint.
        MediaStreamRequest request;
        request.videoConstraints = videoConstraints(99999, 0, 0, 0, 0);
        requests.append(WTF::move(request));
    }
    {
        MediaStreamRequest request;
        request.type = MediaStreamRequest::Type::DisplayMedia;
        request.videoConstraints = videoConstraints(0, 0, 1280, 720, 0);
        requests.append(WTF::move(request));
    }
    UNUSED_VARIABLE(camera2);

    runShape("ValidateRequestConstraints"_s, expectedValidateRequestConstraints, [&](bool withDigest) {
        Digest digest;
        uint64_t sum = 0;
        unsigned rounds = withDigest ? 1 : validateRounds;
        for (unsigned round = 0; round < rounds; ++round) {
            for (auto& request : requests) {
                bool done = false;
                RealtimeMediaSourceCenter::singleton().validateRequestConstraints([&](std::expected<RealtimeMediaSourceCenter::ValidDevices, MediaConstraintType>&& result) {
                    if (result) {
                        sum += result->audioDevices.size() + result->videoDevices.size();
                        if (withDigest) {
                            digest.add(1);
                            digest.add(result->bestMatchingAudioDeviceCount);
                            digest.add(result->bestMatchingVideoDeviceCount);
                            digest.add(result->audioDevices.size());
                            for (auto& device : result->audioDevices)
                                digest.add(StringView { device.persistentId() });
                            digest.add(result->videoDevices.size());
                            for (auto& device : result->videoDevices)
                                digest.add(StringView { device.persistentId() });
                        }
                    } else {
                        sum += 1;
                        if (withDigest) {
                            digest.add(0);
                            digest.add(static_cast<uint64_t>(result.error()));
                        }
                    }
                    done = true;
                }, request, benchSalts());
                if (!done) {
                    EXPECT_TRUE(waitUntil([&] {
                        return done;
                    }));
                }
            }
        }
        return PassResult { withDigest ? digest.value() : sum, std::nullopt };
    });
}

// The factory to a started source and back, for a camera, a microphone and a screen: create, wait until ready, start,
// stop, destroy. The checksum covers each source's state at each step and its settings once ready.
TEST(CaptureSourceBench, CreateStartStop)
{
    MockCentreScope scope;
    auto devices = enumerateDevices();
    Vector<CaptureDevice> kinds;
    for (auto label : { "Mock video device 1"_s, "Mock audio device 1"_s, "Mock screen device 1"_s })
        kinds.append(deviceNamed(devices, label));

    runShape("CreateStartStop"_s, expectedCreateStartStop, [&](bool withDigest) {
        Digest digest;
        uint64_t sum = 0;
        unsigned rounds = withDigest ? 1 : createStartStopRounds;
        for (unsigned round = 0; round < rounds; ++round) {
            for (auto& device : kinds) {
                Ref source = createSource(device);
                bool ready = waitUntilReady(source.get());
                bool producingBefore = source->isProducingData();
                source->start();
                bool producingStarted = source->isProducingData();
                source->stop();
                bool producingStopped = source->isProducingData();
                sum += ready + producingStarted;
                if (withDigest) {
                    digest.add(ready);
                    digest.add(producingBefore);
                    digest.add(producingStarted);
                    digest.add(producingStopped);
                    digest.add(static_cast<uint64_t>(source->type()));
                    digest.add(source->persistentID());
                    addSettings(digest, source->settings());
                }
            }
        }
        return PassResult { withDigest ? digest.value() : sum, std::nullopt };
    });
}

namespace {

struct ExpectedFailure {
    ASCIILiteral message;
    MediaAccessDenialReason denialReason;
    MediaConstraintType invalidConstraint { MediaConstraintType::Unknown };
};

// The result of a creation that must fail: no source, the message that reaches the page byte for byte, and the denial
// reason.
void expectFailure(CaptureSourceOrError&& result, const ExpectedFailure& expected, const char* what)
{
    SCOPED_TRACE(what);
    EXPECT_FALSE(!!result);
    EXPECT_STREQ(makeUTF8CString(result.error.errorMessage).legacyCStringPointer(), expected.message.characters());
    EXPECT_EQ(static_cast<int>(result.error.denialReason), static_cast<int>(expected.denialReason));
    EXPECT_EQ(static_cast<int>(result.error.invalidConstraint), static_cast<int>(expected.invalidConstraint));
}

// The result that is neither a source nor an error: no message, no denial reason.
void expectEmptyResult(CaptureSourceOrError&& result, const char* what)
{
    SCOPED_TRACE(what);
    EXPECT_FALSE(!!result);
    EXPECT_TRUE(result.error.errorMessage.isEmpty());
    EXPECT_FALSE(!!result.error);
}

CaptureSourceOrError createWithFactory(const CaptureDevice& device, const MediaConstraints* constraints = nullptr)
{
    auto& center = RealtimeMediaSourceCenter::singleton();
    switch (device.type()) {
    case CaptureDevice::DeviceType::Camera:
        return center.videoCaptureFactory().createVideoCaptureSource(device, benchSalts(), constraints, std::nullopt);
    case CaptureDevice::DeviceType::Microphone:
        return center.audioCaptureFactory().createAudioCaptureSource(device, benchSalts(), constraints, std::nullopt);
    default:
        return center.displayCaptureFactory().createDisplayCaptureSource(device, benchSalts(), constraints, std::nullopt);
    }
}

template<typename Properties>
MockMediaDevice invalidMockDevice(const String& persistentID, Properties&& properties)
{
    MockMediaDevice device;
    device.persistentId = persistentID;
    device.label = persistentID;
    device.flags = { MockMediaDevice::Flag::Invalid };
    device.isDefault = false;
    device.properties = WTF::move(properties);
    return device;
}

} // namespace

// What a creation that fails answers, for each failure the machine can reach, compared with the strings and reasons the
// C++ sources answer: the message reaches the page (UserMediaRequest), so it is part of the behaviour. The mock centre's
// own checks answer for the mocks; the real factories answer for a device AVFoundation, CoreAudio or ScreenCaptureKit
// has no record of.
TEST(CaptureSourceBench, CreationFailures)
{
    {
        MockCentreScope scope;
        auto devices = enumerateDevices();
        auto camera = deviceNamed(devices, "Mock video device 1"_s);
        auto microphone = deviceNamed(devices, "Mock audio device 1"_s);
        auto screen = deviceNamed(devices, "Mock screen device 1"_s);

        CaptureDevice unknownCamera { "no-such-mock-camera"_s, CaptureDevice::DeviceType::Camera, "No such camera"_s, emptyString(), true, false, true };
        expectFailure(createWithFactory(unknownCamera), { "Unable to find mock camera device with given persistentID"_s, MediaAccessDenialReason::PermissionDenied }, "unknown mock camera");
        CaptureDevice unknownMicrophone { "no-such-mock-microphone"_s, CaptureDevice::DeviceType::Microphone, "No such microphone"_s, emptyString(), true, false, true };
        expectFailure(createWithFactory(unknownMicrophone), { "Unable to find mock microphone device with given persistentID"_s, MediaAccessDenialReason::PermissionDenied }, "unknown mock microphone");
        CaptureDevice unknownScreen { "no-such-mock-screen"_s, CaptureDevice::DeviceType::Screen, "No such screen"_s, emptyString(), true, false, true };
        expectFailure(createWithFactory(unknownScreen), { "Unable to find mock display device with given persistentID"_s, MediaAccessDenialReason::PermissionDenied }, "unknown mock screen");

        MockRealtimeMediaSourceCenter::addDevice(invalidMockDevice("invalid-mock-camera"_s, MockCameraProperties { }));
        MockRealtimeMediaSourceCenter::addDevice(invalidMockDevice("invalid-mock-microphone"_s, MockMicrophoneProperties { }));
        CaptureDevice invalidCamera { "invalid-mock-camera"_s, CaptureDevice::DeviceType::Camera, "invalid-mock-camera"_s, emptyString(), true, false, true };
        expectFailure(createWithFactory(invalidCamera), { "Invalid mock camera device"_s, MediaAccessDenialReason::PermissionDenied }, "invalid mock camera");
        CaptureDevice invalidMicrophone { "invalid-mock-microphone"_s, CaptureDevice::DeviceType::Microphone, "invalid-mock-microphone"_s, emptyString(), true, false, true };
        expectFailure(createWithFactory(invalidMicrophone), { "Invalid mock microphone device"_s, MediaAccessDenialReason::PermissionDenied }, "invalid mock microphone");

        // A constraint no device satisfies: no message, the constraint's own reason, and the constraint.
        auto impossible = videoConstraints(100000, 0, 0, 0, 0);
        expectFailure(createWithFactory(camera, &impossible), { ""_s, MediaAccessDenialReason::InvalidConstraint, MediaConstraintType::Width }, "mock camera constraint");
        expectFailure(createWithFactory(screen, &impossible), { ""_s, MediaAccessDenialReason::InvalidConstraint, MediaConstraintType::Width }, "mock screen constraint");
        auto impossibleSampleRate = audioConstraints(0, std::nullopt);
        IntConstraint sampleRate;
        sampleRate.setExact(1);
        impossibleSampleRate.mandatoryConstraints.set(MediaConstraintType::SampleRate, WTF::move(sampleRate));
        expectFailure(createWithFactory(microphone, &impossibleSampleRate), { ""_s, MediaAccessDenialReason::InvalidConstraint, MediaConstraintType::SampleRate }, "mock microphone constraint");
    }

    // The real factories, with the mock centre off.
    CaptureDevice unknownCamera { "no-such-camera"_s, CaptureDevice::DeviceType::Camera, "No such camera"_s, emptyString(), true };
#if HAVE(AVCAPTUREDEVICE)
    expectFailure(createWithFactory(unknownCamera), { "No AVVideoCaptureSource device"_s, MediaAccessDenialReason::PermissionDenied }, "unknown camera");
#else
    expectFailure(createWithFactory(unknownCamera), { "AVVideoCaptureSource not available"_s, MediaAccessDenialReason::PermissionDenied }, "unknown camera");
#endif

#if PLATFORM(MAC)
    CaptureDevice unknownMicrophone { "no-such-microphone"_s, CaptureDevice::DeviceType::Microphone, "No such microphone"_s, emptyString(), true };
    expectFailure(createWithFactory(unknownMicrophone), { "No CoreAudioCaptureSource device"_s, MediaAccessDenialReason::PermissionDenied }, "unknown microphone");
#endif

    // A display ID that is not a number picks nothing, and neither does a number no selection holds. Without
    // ScreenCaptureKit the creator answers the empty result.
    for (auto type : { CaptureDevice::DeviceType::Screen, CaptureDevice::DeviceType::Window, CaptureDevice::DeviceType::BrowserTab }) {
        for (auto id : { "no-such-display"_s, "4294967295"_s, "4294967296"_s, ""_s }) {
            CaptureDevice device { id, type, "No such display"_s, emptyString(), true };
            auto result = createWithFactory(device);
            if (!result && result.error.errorMessage.isEmpty() && !result.error) {
                expectEmptyResult(WTF::move(result), "display without ScreenCaptureKit");
                continue;
            }
            expectFailure(WTF::move(result), { "Unknown display device"_s, MediaAccessDenialReason::PermissionDenied }, "unknown display");
        }
    }
}

namespace {

void addOptional(Digest& digest, const std::optional<double>& value)
{
    digest.add(value.has_value());
    if (value)
        digest.addDouble(*value);
}

void addRange(Digest& digest, const std::optional<MediaSettingsRange>& range)
{
    digest.add(range.has_value());
    if (range) {
        addOptional(digest, range->max);
        addOptional(digest, range->min);
        addOptional(digest, range->step);
    }
}

void addPhotoCapabilities(Digest& digest, const RealtimeMediaSource::PhotoCapabilitiesNativePromise::Result& result)
{
    digest.add(result.has_value());
    if (!result) {
        digest.add(StringView { result.error() });
        return;
    }
    digest.add(result->redEyeReduction.has_value());
    addRange(digest, result->imageHeight);
    addRange(digest, result->imageWidth);
    digest.add(result->fillLightMode.has_value());
    if (result->fillLightMode)
        digest.add(result->fillLightMode->size());
}

void addPhotoSettings(Digest& digest, const RealtimeMediaSource::PhotoSettingsNativePromise::Result& result)
{
    digest.add(result.has_value());
    if (!result) {
        digest.add(StringView { result.error() });
        return;
    }
    digest.add(result->fillLightMode.has_value());
    addOptional(digest, result->imageHeight);
    addOptional(digest, result->imageWidth);
    digest.add(result->redEyeReduction.has_value());
}

// The photo's pixels are not part of the checksum: whether it resolved, its type and whether it has data are.
void addPhoto(Digest& digest, const RealtimeMediaSource::TakePhotoNativePromise::Result& result)
{
    digest.add(result.has_value());
    if (!result) {
        digest.add(StringView { result.error() });
        return;
    }
    digest.add(result->first.isEmpty());
    digest.add(StringView { result->second });
}

} // namespace

// Mock camera 1, started: its photo capabilities and settings, a photo, and two photos asked for back to back, so the
// second is asked for while the first is pending. The checksum covers each outcome.
TEST(CaptureSourceBench, TakePhotoCamera)
{
    MockCentreScope scope;
    auto camera = deviceNamed(enumerateDevices(), "Mock video device 1"_s);
    Ref source = createSource(camera);
    EXPECT_TRUE(waitUntilReady(source.get()));
    source->start();

    runShape("TakePhotoCamera"_s, expectedTakePhotoCamera, [&](bool withDigest) {
        Digest digest;
        uint64_t sum = 0;
        unsigned rounds = withDigest ? 1 : takePhotoRounds;
        for (unsigned round = 0; round < rounds; ++round) {
            auto capabilities = settle(source->getPhotoCapabilities());
            auto settings = settle(source->getPhotoSettings());
            auto photo = settle(source->takePhoto({ }));
            auto firstOfTwo = source->takePhoto({ });
            auto secondOfTwo = source->takePhoto({ });
            auto first = settle(WTF::move(firstOfTwo));
            auto second = settle(WTF::move(secondOfTwo));
            sum += capabilities.has_value() + settings.has_value() + photo.has_value() + first.has_value() + second.has_value();
            if (withDigest) {
                addPhotoCapabilities(digest, capabilities);
                addPhotoSettings(digest, settings);
                addPhoto(digest, photo);
                addPhoto(digest, first);
                addPhoto(digest, second);
            }
        }
        return PassResult { withDigest ? digest.value() : sum, std::nullopt };
    });
    source->stop();
}

// Mock camera 1 and mock microphone 1, each producing: mute, unmute (which stops and starts it again), interrupt and
// resume, with an observer on the source. The checksum covers the muted, interrupted and producing flags after each step.
TEST(CaptureSourceBench, MuteInterrupt)
{
    MockCentreScope scope;
    auto devices = enumerateDevices();
    Vector<Ref<RealtimeMediaSource>> sources;
    for (auto label : { "Mock video device 1"_s, "Mock audio device 1"_s }) {
        Ref source = createSource(deviceNamed(devices, label));
        EXPECT_TRUE(waitUntilReady(source.get()));
        source->start();
        sources.append(WTF::move(source));
    }

    runShape("MuteInterrupt"_s, expectedMuteInterrupt, [&](bool withDigest) {
        Digest digest;
        // On the heap: an object that can make CheckedPtrs asserts, when destroyed, that it was deleted.
        auto observerStorage = makeUnique<EventCounter>();
        EventCounter& observer = *observerStorage;
        for (auto& source : sources)
            source->addObserver(observer);
        auto addState = [&](RealtimeMediaSource& source) {
            drain();
            digest.add(source.muted());
            digest.add(source.interrupted());
            digest.add(source.isProducingData());
        };
        unsigned rounds = withDigest ? 1 : muteInterruptRounds;
        for (unsigned round = 0; round < rounds; ++round) {
            for (auto& source : sources) {
                source->setMuted(true);
                addState(source.get());
                source->setMuted(false);
                addState(source.get());
                source->setInterruptedForTesting(true);
                addState(source.get());
                source->setInterruptedForTesting(false);
                addState(source.get());
            }
        }
        for (auto& source : sources)
            source->removeObserver(observer);
        return PassResult { withDigest ? digest.value() : observer.events(), std::nullopt };
    });
    for (auto& source : sources)
        source->stop();
}

} // namespace TestWebKitAPI

#endif // ENABLE(MEDIA_STREAM) && PLATFORM(COCOA)
