/*
 * Copyright (C) 2014 Apple Inc. All rights reserved.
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

#if ENABLE(VIDEO)

#include "Timer.h"
#include <wtf/HashMap.h>
#include <wtf/IteratorRange.h>
#include <wtf/Ref.h>
#include <wtf/RefPtr.h>
#include <wtf/RetainPtr.h>
#include <wtf/SwiftBridging.h>
#include <wtf/ThreadSafeRefCounted.h>
#include <wtf/text/WTFString.h>

OBJC_CLASS AVAssetTrack;
OBJC_CLASS AVPlayerItem;
OBJC_CLASS AVMediaSelectionGroup;
OBJC_CLASS AVMediaSelectionOption;

namespace WebCore {

class MediaSelectionGroupAVFObjC;

class SWIFT_PRIVATE_FILEID("WebCore/MediaSelectionGroupAVFObjC.swift") MediaSelectionOptionAVFObjC : public ThreadSafeRefCountedAndCanMakeThreadSafeWeakPtr<MediaSelectionOptionAVFObjC, WTF::DestructionThread::Main> {
public:
    NODELETE static Ref<MediaSelectionOptionAVFObjC> create(MediaSelectionGroupAVFObjC&, AVMediaSelectionOption *);

    bool selected() const;

    RetainPtr<AVMediaSelectionOption> avMediaSelectionOption() const { return m_mediaSelectionOption; }
    AVAssetTrack *assetTrack() const;
    AVPlayerItem *playerItem() const;

private:
    friend class MediaSelectionGroupAVFObjC;
    MediaSelectionOptionAVFObjC(MediaSelectionGroupAVFObjC&, AVMediaSelectionOption *);

    void clearGroup() { m_group = nullptr; }

    ThreadSafeWeakPtr<MediaSelectionGroupAVFObjC> m_group;
    SWIFT_UNSAFE const RetainPtr<AVMediaSelectionOption> m_mediaSelectionOption;
};

class SWIFT_PRIVATE_FILEID("WebCore/MediaSelectionGroupAVFObjC.swift") MediaSelectionGroupAVFObjC : public ThreadSafeRefCountedAndCanMakeThreadSafeWeakPtr<MediaSelectionGroupAVFObjC, WTF::DestructionThread::Main> {
public:
    static Ref<MediaSelectionGroupAVFObjC> create(AVPlayerItem*, AVMediaSelectionGroup*, const Vector<String>& characteristics);
    ~MediaSelectionGroupAVFObjC();

    void setSelectedOption(MediaSelectionOptionAVFObjC*);
    RefPtr<MediaSelectionOptionAVFObjC> selectedOption() const { return m_selectedOption.get(); }

    // FIXME: (rdar://170854276) Goes when Swift can spell a class template specialization.
    using StringVector = Vector<String>;
    void updateOptions(StringVector characteristics);

    // FIXME: Key by CFTypeRef again when Swift can build a CFTypeRef key without an unsafe pointer conversion (no radar: not yet filed).
    using OptionContainer = HashMap<uintptr_t, Ref<MediaSelectionOptionAVFObjC>>;
    typename OptionContainer::ValuesIteratorRange options() { return m_options.values(); }

    AVMediaSelectionGroup *avMediaSelectionGroup() const { return m_mediaSelectionGroup.get(); }
    AVPlayerItem *playerItem() const { return m_playerItem.get(); }

private:
    MediaSelectionGroupAVFObjC(AVPlayerItem*, AVMediaSelectionGroup*, const Vector<String>& characteristics);

    void selectionTimerFired();

    // FIXME: Move setSelectedOptionWithoutTimer to Swift when Swift can assign a ThreadSafeWeakPtr member on its immutable self (no radar: not yet filed).
    void setSelectedOptionWithoutTimer(MediaSelectionOptionAVFObjC* option) { m_selectedOption = option; }
    // FIXME: Move startSelectionTimer to Swift when Swift can call a non-const Timer member on its immutable self (no radar: not yet filed).
    void startSelectionTimer() { m_selectionTimer.startOneShot(0_s); }

    SWIFT_UNSAFE const RetainPtr<AVPlayerItem> m_playerItem;
    SWIFT_UNSAFE const RetainPtr<AVMediaSelectionGroup> m_mediaSelectionGroup;
    OptionContainer m_options;
    ThreadSafeWeakPtr<MediaSelectionOptionAVFObjC> m_selectedOption;
    Timer m_selectionTimer;
    bool m_shouldSelectOptionAutomatically { true };
};

// FIXME: (rdar://130765784) Compare the options with === when Swift can compare two foreign references for identity.
inline bool isSameMediaSelectionOption(const MediaSelectionOptionAVFObjC& a, const MediaSelectionOptionAVFObjC& b) { return &a == &b; }

}

#endif // ENABLE(VIDEO)
