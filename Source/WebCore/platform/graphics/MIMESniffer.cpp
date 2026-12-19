/*
 * Copyright (C) 2024 Apple Inc. All rights reserved.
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
#include "MIMESniffer.h"

#if ENABLE(WEBCORE_SWIFT)

#include "MediaParsersCxxBridging.h"
#include "WebCore-Swift.h"

namespace WebCore::MIMESniffer {

// The sniffing is in MIMESniffer.swift, which returns the kind of type it found.
String getMIMETypeFromContent(std::span<const uint8_t> sequence)
{
    switch (sniffMIMETypeImpl({ sequence })) {
    case MIMESnifferAudioVideoType::Aiff:
        return "audio/aiff"_s;
    case MIMESnifferAudioVideoType::Mpeg:
        return "audio/mpeg"_s;
    case MIMESnifferAudioVideoType::Ogg:
        return "application/ogg"_s;
    case MIMESnifferAudioVideoType::Midi:
        return "audio/midi"_s;
    case MIMESnifferAudioVideoType::Avi:
        return "video/avi"_s;
    case MIMESnifferAudioVideoType::Wave:
        return "audio/wave"_s;
    case MIMESnifferAudioVideoType::Flac:
        return "audio/flac"_s;
    case MIMESnifferAudioVideoType::Mp4:
        return "video/mp4"_s;
    case MIMESnifferAudioVideoType::Webm:
        return "video/webm"_s;
    case MIMESnifferAudioVideoType::None:
        return emptyString();
    }
    ASSERT_NOT_REACHED();
    return emptyString();
}

String getModelMIMETypeFromContent(std::span<const uint8_t> sequence)
{
    switch (sniffModelMIMETypeImpl({ sequence })) {
    case MIMESnifferModelType::Usd:
        return "model/vnd.pixar.usd"_s;
    case MIMESnifferModelType::Usdz:
        return "model/vnd.usdz+zip"_s;
    case MIMESnifferModelType::GltfBinary:
        return "model/gltf-binary"_s;
    case MIMESnifferModelType::GltfJson:
        return "model/gltf+json"_s;
    case MIMESnifferModelType::Stl:
        return "model/stl"_s;
    case MIMESnifferModelType::None:
        return { };
    }
    ASSERT_NOT_REACHED();
    return { };
}

} // namespace WebCore::MIMESniffer

#endif // ENABLE(WEBCORE_SWIFT)
