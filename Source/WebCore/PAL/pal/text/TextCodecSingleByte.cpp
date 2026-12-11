/*
 * Copyright (C) 2020 Apple Inc. All rights reserved.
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
#include "TextCodecSingleByte.h"

#include "PALSwiftBoundaryTypes.h"
#include <wtf/TZoneMallocInlines.h>
#include <wtf/text/WTFString.h>

namespace PAL {

WTF_MAKE_TZONE_ALLOCATED_IMPL(TextCodecSingleByte);

Vector<uint8_t> TextCodecSingleByte::encode(StringView string, UnencodableHandling handling) const
{
    return encodeWithCodec(m_codec, string, handling);
}

String TextCodecSingleByte::decode(std::span<const uint8_t> bytes, bool flush, bool stopOnError, bool& sawError)
{
    TextCodecDecoderState state { };
    return decodeWithState(m_codec, state, bytes, flush, stopOnError, sawError, bytes.size(), WritesOnlyReplacementCharacters::No, bytes.size());
}

TextCodecSingleByte::TextCodecSingleByte(Encoding encoding)
    : m_codec { TextCodecKind::SingleByte, encoding, { } }
{
}

void TextCodecSingleByte::registerEncodingNames(EncodingNameRegistrar registrar)
{
    // https://encoding.spec.whatwg.org/#names-and-labels
    auto registerAliases = [&] (std::initializer_list<ASCIILiteral> list) {
        for (auto& alias : list)
            registrar(alias, *list.begin());
    };
    registerAliases({
        "ISO-8859-3"_s,
        "csisolatin3"_s,
        "iso-ir-109"_s,
        "iso8859-3"_s,
        "iso88593"_s,
        "iso_8859-3"_s,
        "iso_8859-3:1988"_s,
        "l3"_s,
        "latin3"_s
    });

    registerAliases({
        "ISO-8859-6"_s,
        "arabic"_s,
        "asmo-708"_s,
        "csiso88596e"_s,
        "csiso88596i"_s,
        "csisolatinarabic"_s,
        "ecma-114"_s,
        "iso-8859-6-e"_s,
        "iso-8859-6-i"_s,
        "iso-ir-127"_s,
        "iso8859-6"_s,
        "iso88596"_s,
        "iso_8859-6"_s,
        "iso_8859-6:1987"_s
    });

    registerAliases({
        "ISO-8859-7"_s,
        "csisolatingreek"_s,
        "ecma-118"_s,
        "elot_928"_s,
        "greek"_s,
        "greek8"_s,
        "iso-ir-126"_s,
        "iso8859-7"_s,
        "iso88597"_s,
        "iso_8859-7"_s,
        "iso_8859-7:1987"_s,
        "sun_eu_greek"_s
    });

    registerAliases({
        "ISO-8859-8"_s,
        "csiso88598e"_s,
        "csisolatinhebrew"_s,
        "hebrew"_s,
        "iso-8859-8-e"_s,
        "iso-ir-138"_s,
        "iso8859-8"_s,
        "iso88598"_s,
        "iso_8859-8"_s,
        "iso_8859-8:1988"_s,
        "visual"_s
    });

    registerAliases({
        "ISO-8859-8-I"_s,
        "csiso88598i"_s,
        "logical"_s
    });

    registerAliases({
        "windows-874"_s,
        "dos-874"_s,
        "iso-8859-11"_s,
        "iso8859-11"_s,
        "iso885911"_s,
        "tis-620"_s
    });

    registerAliases({
        "windows-1253"_s,
        "cp1253"_s,
        "x-cp1253"_s
    });
    
    registerAliases({
        "windows-1255"_s,
        "cp1255"_s,
        "x-cp1255"_s
    });
    
    registerAliases({
        "windows-1257"_s,
        "cp1257"_s,
        "x-cp1257"_s
    });
    
    registerAliases({
        "KOI8-U"_s,
        "koi8-ru"_s
    });

    registerAliases({
        "IBM866"_s,
        "866"_s,
        "cp866"_s,
        "csibm866"_s
    });
}

void TextCodecSingleByte::registerCodecs(TextCodecRegistrar registrar)
{
    registrar("ISO-8859-3"_s, [] {
        return makeUnique<TextCodecSingleByte>(Encoding::ISO_8859_3);
    });
    registrar("ISO-8859-6"_s, [] {
        return makeUnique<TextCodecSingleByte>(Encoding::ISO_8859_6);
    });
    registrar("ISO-8859-7"_s, [] {
        return makeUnique<TextCodecSingleByte>(Encoding::ISO_8859_7);
    });
    registrar("ISO-8859-8"_s, [] {
        return makeUnique<TextCodecSingleByte>(Encoding::ISO_8859_8);
    });
    registrar("ISO-8859-8-I"_s, [] {
        return makeUnique<TextCodecSingleByte>(Encoding::ISO_8859_8);
    });
    registrar("windows-874"_s, [] {
        return makeUnique<TextCodecSingleByte>(Encoding::Windows_874);
    });
    registrar("windows-1253"_s, [] {
        return makeUnique<TextCodecSingleByte>(Encoding::Windows_1253);
    });
    registrar("windows-1255"_s, [] {
        return makeUnique<TextCodecSingleByte>(Encoding::Windows_1255);
    });
    registrar("windows-1257"_s, [] {
        return makeUnique<TextCodecSingleByte>(Encoding::Windows_1257);
    });
    registrar("KOI8-U"_s, [] {
        return makeUnique<TextCodecSingleByte>(Encoding::KOI8U);
    });
    registrar("IBM866"_s, [] {
        return makeUnique<TextCodecSingleByte>(Encoding::IBM866);
    });
}

}
