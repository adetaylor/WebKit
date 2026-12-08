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

#pragma once

#if ENABLE(LEGACY_ENCRYPTED_MEDIA) && HAVE(AVCONTENTKEYSESSION)

#include "LegacyCDMPrivate.h"
#include <wtf/TZoneMalloc.h>
#include <wtf/Vector.h>
#include <wtf/WeakPtr.h>

namespace WebCore {

class LegacyCDM;
class CDMSessionAVContentKeySession;

class LegacyCDMPrivateAVFObjC final : public CDMPrivateInterface, public CanMakeWeakPtr<LegacyCDMPrivateAVFObjC> {
    WTF_MAKE_TZONE_ALLOCATED(LegacyCDMPrivateAVFObjC);
public:
    explicit LegacyCDMPrivateAVFObjC(LegacyCDM& cdm)
        : m_cdm(cdm)
    { }
    ~LegacyCDMPrivateAVFObjC();

    // FIXME: Move these two to Swift when LegacyCDM's factory table is ported to Swift, and take const String& again then, as Swift cannot implement a const String& parameter without @unsafe (no radar: not yet filed).
    static bool supportsKeySystem(String);
    static bool supportsKeySystemAndMimeType(String keySystem, String mimeType);

    bool supportsMIMEType(const String& mimeType) const override;
    RefPtr<LegacyCDMSession> createSession(LegacyCDMSessionClient&) override;

    NODELETE LegacyCDM& cdm() const;

    void invalidateSession(CDMSessionAVContentKeySession*);

    SWIFT_UNSAFE void ref() const final;
    SWIFT_UNSAFE void deref() const final;

    // FIXME: Make KeySystemParameters private when Swift can serialize a module that names a private nested C++ type (no radar: not yet filed).
    struct KeySystemParameters {
        int version;
        Vector<int> protocols;
    };
    // FIXME: (rdar://170854276) Goes when Swift can spell a class template specialization.
    using OptionalKeySystemParameters = std::optional<KeySystemParameters>;

private:
    // FIXME: Take a const String& again when @implementation can borrow a C++ value type (no radar: not yet filed).
    static OptionalKeySystemParameters parseKeySystem(String);
    // FIXME: Move queryDecoderAvailability to Swift when VideoToolbox's soft-linked VTGetGVADecoderAvailability is imported into Swift.
    static bool queryDecoderAvailability();
    // FIXME: Move contentKeySessionIsAvailable to Swift when CDMSessionAVContentKeySession is ported to Swift.
    static bool contentKeySessionIsAvailable();
    // FIXME: Move mediaSupportsMIMEType to Swift when MediaPlayerPrivateMediaSourceAVFObjC is ported to Swift.
    static bool mediaSupportsMIMEType(const String& keySystem, const String& mimeType);
    // FIXME: Remove supportsMIMETypeForKeySystem when supportsMIMEType is implemented in Swift.
    static bool supportsMIMETypeForKeySystem(String keySystem, String mimeType);

    WeakRef<LegacyCDM> m_cdm;
    Vector<CDMSessionAVContentKeySession*> m_sessions;
} SWIFT_SHARED_REFERENCE(.ref, .deref) SWIFT_RETURNED_AS_UNRETAINED_BY_DEFAULT SWIFT_PRIVATE_FILEID("WebCore/LegacyCDMPrivateAVFObjC.swift");

}

#endif // ENABLE(LEGACY_ENCRYPTED_MEDIA) && HAVE(AVCONTENTKEYSESSION)
