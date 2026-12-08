/*
 * Copyright (C) 2013-2025 Apple Inc. All rights reserved.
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

#import "config.h"
#import "AVTrackPrivateAVFObjCImpl.h"

#if ENABLE(VIDEO)

#import "FormatDescriptionUtilities.h"
#import "MediaSelectionGroupAVFObjC.h"
#import "PlatformAudioTrackConfiguration.h"
#import "PlatformVideoTrackConfiguration.h"
#import "FourCC.h"
#import "WebCore-Swift.h"
#import <AVFoundation/AVAssetTrack.h>
#import <AVFoundation/AVMediaSelectionGroup.h>
#import <AVFoundation/AVPlayerItemTrack.h>
#import <wtf/MainThread.h>
#import <wtf/NeverDestroyed.h>
#import <wtf/TZoneMallocInlines.h>

#import <pal/cf/CoreMediaSoftLink.h>
#import <pal/cocoa/AVFoundationSoftLink.h>

namespace WebCore {

WTF_MAKE_TZONE_ALLOCATED_IMPL(AVTrackPrivateAVFObjCImpl);

AVTrackPrivateAVFObjCImpl::AVTrackPrivateAVFObjCImpl(AVPlayerItemTrack* track)
    : m_playerItemTrack(track)
    , m_assetTrack([track assetTrack])
{
    initializeAssetTrack();
}

AVTrackPrivateAVFObjCImpl::AVTrackPrivateAVFObjCImpl(AVAssetTrack* track)
    : m_assetTrack(track)
{
    initializeAssetTrack();
}

AVTrackPrivateAVFObjCImpl::AVTrackPrivateAVFObjCImpl(MediaSelectionOptionAVFObjC& option)
    : m_mediaSelectionOption(&option)
    , m_avMediaSelectionOption(option.avMediaSelectionOption())
    , m_assetTrack(option.assetTrack())
{
    initializeAssetTrack();
}

AVTrackPrivateAVFObjCImpl::~AVTrackPrivateAVFObjCImpl() = default;

void AVTrackPrivateAVFObjCImpl::initializeAssetTrack()
{
    if (!m_assetTrack)
        return;

    // FIXME: Move initializeAssetTrack to Swift when Swift can hold a ThreadSafeWeakPtr for callOnMainThread's lambda (no radar: not yet filed).
    RetainPtr keys = adoptNS(WebCore::assetTrackConfigurationKeyNames());
    [m_assetTrack loadValuesAsynchronouslyForKeys:keys.get() completionHandler:[weakThis = ThreadSafeWeakPtr { *this }] mutable {
        callOnMainThread([weakThis = WTF::move(weakThis)] {
            if (RefPtr protectedThis = weakThis.get())
                protectedThis->initializationCompleted();
        });
    }];
}

void AVTrackPrivateAVFObjCImpl::initializationCompleted()
{
    assertIsMainThread();

    if (RefPtr observer = m_audioTrackConfigurationObserver)
        (*observer)();
    if (RefPtr observer = m_videoTrackConfigurationObserver)
        (*observer)();
}

AVTrackProperties AVTrackPrivateAVFObjCImpl::properties() const
{
    AVTrackProperties properties { readProperties(), { } };
    properties.formatDescription = adoptCF(reinterpret_cast<CMFormatDescriptionRef>(std::exchange(properties.retainedFormatDescription, 0)));

    return properties;
}

// FIXME: Move videoTrackConfiguration to Swift when AVTrackProperties is a Swift type.
PlatformVideoTrackConfiguration AVTrackProperties::videoTrackConfiguration() const
{
    return AVTrackPrivateAVFObjCImpl::videoTrackConfiguration(formatDescription.get(), width, height, framerate, bitrate);
}

// FIXME: Move audioTrackConfiguration to Swift when AVTrackProperties is a Swift type.
PlatformAudioTrackConfiguration AVTrackProperties::audioTrackConfiguration() const
{
    return AVTrackPrivateAVFObjCImpl::audioTrackConfiguration(formatDescription.get(), bitrate);
}

void AVTrackPrivateAVFObjCImpl::setVideoTrackConfigurationObserver(VideoTrackConfigurationObserver& observer)
{
    assertIsMainThread();

    m_videoTrackConfigurationObserver = observer;
}

void AVTrackPrivateAVFObjCImpl::setAudioTrackConfigurationObserver(AudioTrackConfigurationObserver& observer)
{
    assertIsMainThread();

    m_audioTrackConfigurationObserver = observer;
}

}

#endif // ENABLE(VIDEO)
