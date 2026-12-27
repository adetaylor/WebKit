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
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
 * POSSIBILITY OF SUCH DAMAGE.
 */

#pragma once

// The made-up URLs of the frames a PageSerializer finds with none. The PageSerializer owns one and shares it with
// the Swift markup serializer, so the URL a frame is given is the same wherever it is asked for.
// Swift imports this header as WebCore_Private.Core.BlankFrameURLs.
// FIXME: Remove this header when PageSerializer is Swift.

#include <wtf/HashMap.h>
#include <wtf/Ref.h>
#include <wtf/RefCounted.h>
#include <wtf/SwiftBridging.h>
#include <wtf/URL.h>
#include <wtf/URLHash.h>
#include <wtf/text/MakeString.h>

namespace WebCore {

class LocalFrame;

class SWIFT_NONSENDABLE BlankFrameURLs : public RefCounted<BlankFrameURLs> {
public:
    static Ref<BlankFrameURLs> create() { return adoptRef(*new BlankFrameURLs); }

    URL urlForBlankFrame(LocalFrame* frame)
    {
        auto iterator = m_blankFrameURLs.find(frame);
        if (iterator != m_blankFrameURLs.end())
            return iterator->value;
        URL fakeURL { makeString("wyciwyg://frame/"_s, m_blankFrameCounter++) };
        m_blankFrameURLs.add(frame, fakeURL);
        return fakeURL;
    }

private:
    BlankFrameURLs() = default;

    HashMap<LocalFrame*, URL> m_blankFrameURLs;
    unsigned m_blankFrameCounter { 0 };
};

} // namespace WebCore
