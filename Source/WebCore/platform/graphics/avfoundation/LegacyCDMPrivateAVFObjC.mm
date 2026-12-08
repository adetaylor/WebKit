/*
 * Copyright (C) 2014-2025 Apple Inc. All rights reserved.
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
#import "LegacyCDMPrivateAVFObjC.h"

#if ENABLE(LEGACY_ENCRYPTED_MEDIA) && HAVE(AVCONTENTKEYSESSION)

#import "CDMSessionAVContentKeySession.h"
#import "ContentType.h"
#import "LegacyCDM.h"
#import "MediaPlayer.h"
#import "MediaPlayerPrivateMediaSourceAVFObjC.h"
#import <wtf/TZoneMallocInlines.h>
#import <wtf/text/StringView.h>

#import "VideoToolboxSoftLink.h"

namespace WebCore {

WTF_MAKE_TZONE_ALLOCATED_IMPL(LegacyCDMPrivateAVFObjC);

LegacyCDMPrivateAVFObjC::~LegacyCDMPrivateAVFObjC()
{
    for (auto& session : m_sessions)
        session->invalidateCDM();
}

bool LegacyCDMPrivateAVFObjC::queryDecoderAvailability()
{
    if (!canLoad_VideoToolbox_VTGetGVADecoderAvailability())
        return true;

    uint32_t totalInstanceCount = 0;
    OSStatus status = VTGetGVADecoderAvailability(&totalInstanceCount, nullptr);
    return status == noErr && totalInstanceCount;
}

bool LegacyCDMPrivateAVFObjC::contentKeySessionIsAvailable()
{
    return CDMSessionAVContentKeySession::isAvailable();
}

bool LegacyCDMPrivateAVFObjC::mediaSupportsMIMEType(const String& keySystem, const String& mimeType)
{
#if ENABLE(MEDIA_SOURCE)
    UNUSED_PARAM(keySystem);
    MediaEngineSupportParameters parameters {
        .platformType = PlatformMediaDecodingType::MediaSource,
        .type = ContentType(mimeType)
    };

    return MediaPlayerPrivateMediaSourceAVFObjC::supportsTypeAndCodecs(parameters) != MediaPlayer::SupportsType::IsNotSupported;
#else
    return MediaPlayer::supportsKeySystem(keySystem, mimeType);
#endif
}

bool LegacyCDMPrivateAVFObjC::supportsMIMEType(const String& mimeType) const
{
    return supportsMIMETypeForKeySystem(m_cdm->keySystem(), mimeType);
}

RefPtr<LegacyCDMSession> LegacyCDMPrivateAVFObjC::createSession(LegacyCDMSessionClient& client)
{
    ASSERT_WITH_SECURITY_IMPLICATION(isMainThread());
    String keySystem = m_cdm->keySystem(); // Local copy for StringView usage
    auto parameters = parseKeySystem(m_cdm->keySystem());
    ASSERT(parameters);
    if (!parameters)
        return nullptr;

    RefPtr session = CDMSessionAVContentKeySession::create(WTF::move(parameters.value().protocols), parameters.value().version, *this, client);

    m_sessions.append(session.get());
    return WTF::move(session);
}

void LegacyCDMPrivateAVFObjC::invalidateSession(CDMSessionAVContentKeySession* session)
{
    ASSERT_WITH_SECURITY_IMPLICATION(isMainThread());
    ASSERT(m_sessions.contains(session));
    m_sessions.removeAll(session);
}

void LegacyCDMPrivateAVFObjC::ref() const
{
    m_cdm->ref();
}

void LegacyCDMPrivateAVFObjC::deref() const
{
    m_cdm->deref();
}

LegacyCDM& LegacyCDMPrivateAVFObjC::cdm() const
{
    return m_cdm.get();
}

}

#endif // ENABLE(LEGACY_ENCRYPTED_MEDIA)
