/*
 * Copyright (C) 2023-2024 Apple Inc. All rights reserved.
 * Copyright (C) 2025 Apple Inc. All rights reserved.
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

#include <CoreMedia/CMSampleBuffer.h>
#include <CoreMedia/CMTime.h>
#include <CoreVideo/CVBuffer.h>
#include <dispatch/dispatch.h>
#include <wtf/EscapableByteSpan.h>
#include <wtf/Logger.h>
#include <wtf/SwiftBridging.h>
#include <wtf/ThreadSafeRefCounted.h>
#include <wtf/ThreadSafeWeakPtr.h>

typedef struct opaqueCMSampleBuffer *CMSampleBufferRef;
OBJC_CLASS AVSampleBufferRenderSynchronizer;
OBJC_CLASS NSObject;

namespace WebCore {

class AudioVideoRendererAVFObjC;

// What the Swift audio and video renderer cores (AudioVideoRendererAVFObjC.swift, VideoMediaSampleRenderer.swift) reach
// of the C++ AudioVideoRendererAVFObjC that owns them: the layer manager and video target, the clients' callbacks and
// promises, the shared timebase, the video renderer's queue, timebase timer and decompression session, the resource
// owner and the logger. Refers to the C++ renderer weakly. Each group says which thread calls it.

enum class AudioVideoRendererLogLevel : uint8_t {
    Always,
    Error,
    Debug,
    Performance,
};

// The renderers that the core makes.
enum class AudioVideoRendererObject : uint8_t {
    DisplayLayer,
    VideoRendererForTarget,
    AudioRenderer,
};

// Blocked samples that the C++ renderer holds until their keys are usable.
enum class AudioVideoRendererBlockedSamples : uint8_t {
    All,
    Video,
    Audio,
    Track,
};

// A sample's properties, as the C++ MediaSample has them.
struct AudioVideoRendererSampleInfo {
    CMTime presentationTime;
    CMTime presentationEndTime;
    CMTime minimumUpcomingTime;
    float presentationWidth;
    float presentationHeight;
    bool hasMinimumUpcomingTime;
    bool hasPresentationSize;
    bool isProtected;
    bool isNonDisplaying;
    bool isSync;
    // Whether the sample is already decoded.
    bool hasImageBuffer;
};

// VideoDecodeWindow's, which PacedMediaSamplesDecoder shares, and whether there is a shared timebase to publish to.
struct AudioVideoRendererConfiguration {
    CMTime lowWaterMark;
    CMTime highWaterMark;
    size_t sampleQueueHighWaterMark;
    size_t sampleQueueLowWaterMark;
    bool hasSharedTimebase;
};

struct AudioVideoRendererVideoMetrics {
    uint32_t totalVideoFrames;
    uint32_t droppedVideoFrames;
    uint32_t corruptedVideoFrames;
    uint32_t presentedVideoFrames;
    uint32_t droppedVideoFramesOffset;
    double totalFrameDelay;
    uint8_t rendererObject;
    bool hasVideoRenderer;
    bool hasRenderer;
    bool managesDecodedFrames;
    bool usingDecompressionSession;
    bool decompressionSessionBlocked;
};

// The image of a sample, its hero eye's or its first layer's if it is a tagged buffer group.
CF_RETURNS_RETAINED CVBufferRef imageBufferForSample(CMSampleBufferRef);

CF_RETURNS_RETAINED CVBufferRef copyDisplayedPixelBuffer(NSObject *rendererOrLayer);

class AudioVideoRendererHost final : public ThreadSafeRefCounted<AudioVideoRendererHost> {
public:
    static Ref<AudioVideoRendererHost> create(AudioVideoRendererAVFObjC&);
    ~AudioVideoRendererHost();

    // Any thread. Unsafe in Swift: see WorkQueueBase::dispatchQueue(); a Swift completion handler built in a block that
    // runs on this queue through dispatch_sync would pass its thread check from the calling thread.
    SWIFT_UNSAFE dispatch_queue_t dispatchQueue() const;
    bool willLog(AudioVideoRendererLogLevel) const;
    void log(AudioVideoRendererLogLevel, WTF::SpanUInt8 message NOESCAPE) const;
    ALWAYS_INLINE const Logger& loggerForSwift() const { return m_logger.get(); }
    ALWAYS_INLINE ASCIILiteral logClassName() const { return "AudioVideoRendererAVFObjC"_s; }
    ALWAYS_INLINE uint64_t logIdentifier() const { return m_logIdentifier; }
    void storeSharedTimebaseSnapshot(CMTime currentTime, double playbackRate) const;

    // The video renderer's queue.
    void decodeSample(CMSampleBufferRef, uint8_t decodingFlags, uint64_t rendererIdentifier, int32_t flushId) const;
    void invalidateDecompressionSession(uint64_t rendererIdentifier) const;
    bool isDecompressionSessionHardwareAccelerated() const;

    // The main thread: the renderers.
    // The core made, or is about to destroy, a display layer or a video renderer for the target.
    void renderingObjectChanged(AudioVideoRendererObject, NSObject *, bool created) const;
    void initializeDecompressionSession(uint64_t rendererIdentifier, uint8_t rendererObject) const;
    void flushDecompressionSession() const;
    void shutDownDecompressionSession() const;
    bool vp9HardwareDecoderAvailable() const;
    void expectMinimumUpcomingPresentationTime(AudioVideoRendererObject, CMTime) const;
    void updateSpatialTrackingLabel() const;
    void removeBlockedSamples(AudioVideoRendererBlockedSamples, uint64_t trackIdentifier) const;

    // The main thread: what the clients hear.
    void notifyError(uint8_t platformMediaError) const;
    void firstFrameAvailable() const;
    void hasAvailableVideoFrame(CMTime presentationTime, double displayTime) const;
    void requiresFlushToResume() const;
    void renderingModeChanged() const;
    void sizeChanged(CMTime, float width, float height) const;
    void effectiveRateChanged(double) const;
    void mediaDataRequestSettled(bool isVideo, uint64_t trackIdentifier, bool resolved) const;
    void seekSettled(bool resolved) const;
    void timeReached(CMTime boundary) const;
    void performTask(CMTime now) const;
    void timeObserverFired(CMTime) const;
    void audioRendererWasFlushed(uint64_t trackIdentifier, CMTime) const;
    void hdcpStatusChanged(bool obscured) const;
    void videoTargetSettled(bool resolved) const;

#ifdef __swift__
    // FIXME: rdar://165684636 means we have to define these at this level of the type hierarchy.
    SWIFT_UNSAFE void ref() const { ThreadSafeRefCounted<AudioVideoRendererHost>::ref(); }
    SWIFT_UNSAFE void deref() const { ThreadSafeRefCounted<AudioVideoRendererHost>::deref(); }
#endif

private:
    explicit AudioVideoRendererHost(AudioVideoRendererAVFObjC&);

    ThreadSafeWeakPtr<AudioVideoRendererAVFObjC> m_renderer;
    const Ref<const Logger> m_logger;
    const uint64_t m_logIdentifier;
} DERIVED_CLASS_SWIFT_SHARED_REFERENCE(.ref, .deref);

// The synchronizer's addRenderer: and removeRenderer:atTime:completionHandler:, which the SDK deprecates for Swift only.
void addRendererToSynchronizer(AVSampleBufferRenderSynchronizer *, NSObject *renderer);
void removeRendererFromSynchronizer(AVSampleBufferRenderSynchronizer *, NSObject *renderer, CMTime);

} // namespace WebCore
