/*
 * Copyright (C) 2004-2020 Apple Inc. All rights reserved.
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
#include "TextCodecUTF16.h"

#include "PALSwiftBoundaryTypes.h"
#include <wtf/TZoneMallocInlines.h>
#include <wtf/text/WTFString.h>

namespace PAL {

WTF_MAKE_TZONE_ALLOCATED_IMPL(TextCodecUTF16);

inline TextCodecUTF16::TextCodecUTF16(bool littleEndian)
    : m_kind(littleEndian ? TextCodecKind::UTF16LE : TextCodecKind::UTF16BE)
{
}

void TextCodecUTF16::registerEncodingNames(EncodingNameRegistrar registrar)
{
    registrar("UTF-16LE"_s, "UTF-16LE"_s);
    registrar("UTF-16BE"_s, "UTF-16BE"_s);

    registrar("ISO-10646-UCS-2"_s, "UTF-16LE"_s);
    registrar("UCS-2"_s, "UTF-16LE"_s);
    registrar("UTF-16"_s, "UTF-16LE"_s);
    registrar("Unicode"_s, "UTF-16LE"_s);
    registrar("csUnicode"_s, "UTF-16LE"_s);
    registrar("unicodeFEFF"_s, "UTF-16LE"_s);

    registrar("unicodeFFFE"_s, "UTF-16BE"_s);
}

void TextCodecUTF16::registerCodecs(TextCodecRegistrar registrar)
{
    registrar("UTF-16LE"_s, [] {
        return makeUnique<TextCodecUTF16>(true);
    });
    registrar("UTF-16BE"_s, [] {
        return makeUnique<TextCodecUTF16>(false);
    });
}

String TextCodecUTF16::decode(std::span<const uint8_t> bytes, bool flush, bool stopOnError, bool& sawError)
{
    // Crashes where StringBuilder::reserveCapacity(bytes.size() / 2) does.
    RELEASE_ASSERT(bytes.size() / 2 <= String::MaxLength);
    // Each code unit gives at most one character, except that the first one gives two when a lead
    // surrogate is held; flushing a held byte, or anything held without a code unit, gives U+FFFD.
    // Without a code unit that U+FFFD is all the call writes, so no 8-bit string is made.
    size_t byteCount = bytes.size() + m_state.leadByte.has_value();
    size_t codeUnits = byteCount / 2;
    size_t capacity = codeUnits ? codeUnits + m_state.leadSurrogate.has_value() + (flush && byteCount % 2) : flush && (byteCount || m_state.leadSurrogate.has_value());
    return decodeWithState({ m_kind, { }, { } }, m_state, bytes, flush, stopOnError, sawError, std::min<size_t>(capacity, String::MaxLength), codeUnits ? WritesOnlyReplacementCharacters::No : WritesOnlyReplacementCharacters::Yes, bytes.size() / 2);
}

Vector<uint8_t> TextCodecUTF16::encode(StringView string, UnencodableHandling) const
{
    Vector<uint8_t> result(WTF::checkedProduct<size_t>(string.length(), 2));
    bool isLittleEndian = m_kind == TextCodecKind::UTF16LE;
    if (string.is8Bit())
        pal::textCodecFillUTF16FromLatin1(isLittleEndian, byteCast<uint8_t>(string.span8()), result.mutableSpan());
    else
        pal::textCodecFillUTF16FromUTF16(isLittleEndian, string.span16(), result.mutableSpan());
    return result;
}

} // namespace PAL
