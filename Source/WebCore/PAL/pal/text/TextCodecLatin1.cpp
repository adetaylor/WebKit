/*
 * Copyright (C) 2004-2017 Apple Inc. All rights reserved.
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

#include "config.h"
#include "TextCodecLatin1.h"

#include "PALSwiftBoundaryTypes.h"
#include <wtf/text/WTFString.h>

namespace PAL {

static constexpr TextCodecID windowsLatin1Codec { TextCodecKind::Latin1, { }, { } };

void TextCodecLatin1::registerEncodingNames(EncodingNameRegistrar registrar)
{
    // From https://encoding.spec.whatwg.org.
    registrar("windows-1252"_s, "windows-1252"_s);
    registrar("ansi_x3.4-1968"_s, "windows-1252"_s);
    registrar("ascii"_s, "windows-1252"_s);
    registrar("cp1252"_s, "windows-1252"_s);
    registrar("cp819"_s, "windows-1252"_s);
    registrar("csisolatin1"_s, "windows-1252"_s);
    registrar("ibm819"_s, "windows-1252"_s);
    registrar("iso-8859-1"_s, "windows-1252"_s);
    registrar("iso-ir-100"_s, "windows-1252"_s);
    registrar("iso8859-1"_s, "windows-1252"_s);
    registrar("iso88591"_s, "windows-1252"_s);
    registrar("iso_8859-1"_s, "windows-1252"_s);
    registrar("iso_8859-1:1987"_s, "windows-1252"_s);
    registrar("l1"_s, "windows-1252"_s);
    registrar("latin1"_s, "windows-1252"_s);
    registrar("us-ascii"_s, "windows-1252"_s);
    registrar("x-cp1252"_s, "windows-1252"_s);
}

void TextCodecLatin1::registerCodecs(TextCodecRegistrar registrar)
{
    registrar("windows-1252"_s, [] {
        return makeUnique<TextCodecLatin1>();
    });
}

String TextCodecLatin1::decode(std::span<const uint8_t> bytes, bool flush, bool stopOnError, bool& sawError)
{
    if (bytes.size() > std::numeric_limits<unsigned>::max()) [[unlikely]] {
        ASSERT_NOT_REACHED();
        sawError = true;
        return emptyString();
    }
    TextCodecDecoderState state { };
    return decodeWithState(windowsLatin1Codec, state, bytes, flush, stopOnError, sawError, bytes.size());
}

Vector<uint8_t> TextCodecLatin1::encode(StringView string, UnencodableHandling handling) const
{
    return encodeWithCodec(windowsLatin1Codec, string, handling);
}

} // namespace PAL
