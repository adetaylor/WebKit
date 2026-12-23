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
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
 * THE POSSIBILITY OF SUCH DAMAGE.
 */

#pragma once

#include <algorithm>
#include <cstdint>
#include <optional>
#include <span>
#include <wtf/Noncopyable.h>
#include <wtf/StdLibExtras.h>
#include <wtf/SwiftBridging.h>
#include <wtf/Vector.h>
#include <wtf/text/MakeString.h>
#include <wtf/text/StringView.h>
#include <wtf/text/WTFString.h>

namespace WebCore {

// Swift traps when it passes C++ an empty Span with a null base, which is what empty StringViews,
// Vectors and SharedBuffers give. The views lend empty spans of these instead.
inline constexpr uint8_t mediaParserEmptyBytes[1] { };
inline constexpr char16_t mediaParserEmptyUTF16[1] { };
inline uint8_t mediaParserEmptyMutableBytes[1] { };

// Borrowed for one call from C++ into Swift; Swift reads span() as a lifetime-checked Span. The accessors and helpers
// are ALWAYS_INLINE because Swift's optimizer leaves imported C++ functions out of line otherwise (Release builds).
struct SWIFT_VIEW SWIFT_NONSENDABLE MediaParserBytes {
    MediaParserBytes() = delete;
    SWIFT_UNAVAILABLE_IN_SWIFT MediaParserBytes(std::span<const uint8_t> bytes LIFETIME_BOUND)
        : m_bytes(bytes)
    {
    }
    ALWAYS_INLINE std::span<const uint8_t> span() const LIFETIME_BOUND { return m_bytes.empty() ? std::span { mediaParserEmptyBytes }.first<0>() : m_bytes; }

private:
    std::span<const uint8_t> m_bytes;
};

struct SWIFT_VIEW SWIFT_NONSENDABLE MediaParserLatin1 {
    MediaParserLatin1() = delete;
    SWIFT_UNAVAILABLE_IN_SWIFT MediaParserLatin1(std::span<const Latin1Character> characters LIFETIME_BOUND)
        : m_characters(characters)
    {
    }
    ALWAYS_INLINE std::span<const uint8_t> span() const LIFETIME_BOUND { return m_characters.empty() ? std::span { mediaParserEmptyBytes }.first<0>() : byteCast<uint8_t>(m_characters); }

private:
    std::span<const Latin1Character> m_characters;
};

struct SWIFT_VIEW SWIFT_NONSENDABLE MediaParserUTF16 {
    MediaParserUTF16() = delete;
    SWIFT_UNAVAILABLE_IN_SWIFT MediaParserUTF16(std::span<const char16_t> characters LIFETIME_BOUND)
        : m_characters(characters)
    {
    }
    ALWAYS_INLINE std::span<const char16_t> span() const LIFETIME_BOUND { return m_characters.empty() ? std::span { mediaParserEmptyUTF16 }.first<0>() : m_characters; }

private:
    std::span<const char16_t> m_characters;
};

// A string of either width, borrowed for one call from C++ into Swift, which reads span8() if is8Bit and span16()
// otherwise.
struct SWIFT_VIEW SWIFT_NONSENDABLE MediaParserText {
    MediaParserText() = delete;
    SWIFT_UNAVAILABLE_IN_SWIFT MediaParserText(std::span<const Latin1Character> characters8 LIFETIME_BOUND, std::span<const char16_t> characters16 LIFETIME_BOUND, bool is8BitValue)
        : is8Bit(is8BitValue)
        , m_characters8(characters8)
        , m_characters16(characters16)
    {
    }
    bool is8Bit { true };
    ALWAYS_INLINE std::span<const uint8_t> span8() const LIFETIME_BOUND { return m_characters8.empty() ? std::span { mediaParserEmptyBytes }.first<0>() : byteCast<uint8_t>(m_characters8); }
    ALWAYS_INLINE std::span<const char16_t> span16() const LIFETIME_BOUND { return m_characters16.empty() ? std::span { mediaParserEmptyUTF16 }.first<0>() : m_characters16; }

private:
    std::span<const Latin1Character> m_characters8;
    std::span<const char16_t> m_characters16;
};

inline MediaParserText mediaParserText(const StringView& string LIFETIME_BOUND)
{
    if (string.is8Bit())
        return { string.span8(), { }, true };
    return { { }, string.span16(), false };
}

// The same for a String, which a @cxx @implementation takes by value; Swift reads its characters as Spans, lifetime-checked.
// Not an overload of mediaParserText(), whose callers pass a StringView.
// FIXME: Take a const String& when @implementation can borrow a C++ value type, and read its characters without this call.
inline MediaParserText mediaParserStringText(const String& string LIFETIME_BOUND)
{
    if (string.is8Bit())
        return { string.span8(), { }, true };
    return { { }, string.span16(), false };
}

// Up to 48 Latin-1 characters by value, in memory order in its words: a codec string that Swift builds.
struct MediaParserShortString {
    static constexpr size_t capacity = 48;
    uint64_t words[6] { };
    uint8_t length { 0 };
};

// A name of up to 16 Latin-1 characters by value, in memory order in its words, for Swift to compare with the ones it
// knows, such as init data types, key systems and key types.
struct MediaParserShortName {
    static constexpr size_t capacity = 16;
    uint64_t words[2] { };
    uint8_t length { 0 };
};

// A name too long to be one that Swift knows is empty, which matches none. Characters beyond Latin-1 become 0xFF, which
// no such name has, even lowercased.
inline MediaParserShortName mediaParserShortName(StringView string)
{
    MediaParserShortName result;
    if (string.length() > MediaParserShortName::capacity)
        return result;
    auto bytes = asWritableBytes(std::span { result.words });
    if (string.is8Bit())
        memcpySpan(bytes, asBytes(string.span8()));
    else {
        auto characters = string.span16();
        for (size_t i = 0; i < characters.size(); ++i)
            bytes[i] = characters[i] <= 0xFF ? characters[i] : 0xFF;
    }
    result.length = static_cast<uint8_t>(string.length());
    return result;
}

inline String makeStringFromShortString(const MediaParserShortString& string)
{
    std::span<Latin1Character> characters;
    auto result = String::createUninitialized(std::min<size_t>(string.length, MediaParserShortString::capacity), characters);
    memcpySpan(asWritableBytes(characters), asBytes(std::span { string.words }).first(characters.size()));
    return result;
}

// A new Latin-1 String of a known length for Swift to fill in place (makeLatin1String() in WTFCompatParsing.swift):
// mutableSpan() lends its characters, zeroed, and takeString() hands it over.
// The span always points into m_string's own buffer, and is empty once the String has been taken or moved out. It is
// noncopyable, so no other buffer lends the same characters.
class SWIFT_SELF_CONTAINED SWIFT_NONCOPYABLE SWIFT_NONSENDABLE MediaParserLatin1StringBuffer {
    WTF_MAKE_NONCOPYABLE(MediaParserLatin1StringBuffer);
public:
    explicit MediaParserLatin1StringBuffer(unsigned length)
    {
        if (!length) {
            m_string = emptyString();
            return;
        }
        std::span<Latin1Character> characters;
        m_string = String::createUninitialized(length, characters);
        zeroSpan(characters);
        m_characters = byteCast<uint8_t>(characters);
    }

    MediaParserLatin1StringBuffer(MediaParserLatin1StringBuffer&& other)
        : m_string(std::exchange(other.m_string, { }))
        , m_characters(std::exchange(other.m_characters, std::span { mediaParserEmptyMutableBytes }.first<0>()))
    {
    }

    MediaParserLatin1StringBuffer& operator=(MediaParserLatin1StringBuffer&&) = delete;

    ALWAYS_INLINE std::span<uint8_t> mutableSpan() LIFETIME_BOUND { return m_characters; }

    String takeString()
    {
        m_characters = std::span { mediaParserEmptyMutableBytes }.first<0>();
        return std::exchange(m_string, { });
    }

private:
    String m_string;
    std::span<uint8_t> m_characters { std::span { mediaParserEmptyMutableBytes }.first<0>() };
};

using MediaParserByteVector = Vector<uint8_t>;
using MediaParserUInt32Vector = Vector<uint32_t>;

inline String makeStringFromLatin1(std::span<const uint8_t> latin1 NOESCAPE) { return byteCast<Latin1Character>(latin1); }

// A record's codec name and the rest of its codec string, which Swift builds.
// FIXME: Concatenate in Swift when Swift can call makeString, a variadic template.
inline String mediaParserConcatenate(const String& first, const String& second) { return makeString(first, second); }

// Swift only gets the Span overload of appendBytes() while the vector is spelled with its typedef. The shells lend Swift
// a vector of their own, which no view Swift reads points into, so an append that reallocates it invalidates nothing.
ALWAYS_INLINE void appendBytes(MediaParserByteVector& vector, std::span<const uint8_t> bytes NOESCAPE) { vector.append(bytes); }

// A track's empty edit as parseMoovBody() finds it, which the C++ caller makes a TrackEditInfo of.
// FIXME: Return a Vector<TrackEditInfo> from parseMoovBody() and delete the edit vector below.
struct MediaParserTrackEdit {
    uint64_t trackID { 0 };
    int64_t timeValue { 0 };
    uint32_t timeScale { 0 };
};

using MediaParserTrackEditVector = Vector<MediaParserTrackEdit>;

static_assert(sizeof(MediaParserTrackEdit) == 24 && alignof(MediaParserTrackEdit) == 8);

ALWAYS_INLINE void appendTrackEdit(MediaParserTrackEditVector& vector, MediaParserTrackEdit edit) { vector.append(edit); }

// The kinds of MIME type that MIMESniffer.swift finds, which MIMESniffer.cpp names a string for. None is no type.
// FIXME: Return the String from Swift when a @cxx @implementation can return a literal as fast as these kind codes do: Swift
// could build the String from an ASCIILiteral, but the kind code was measured faster.
enum class SWIFT_CLOSED_ENUM MIMESnifferAudioVideoType : uint8_t {
    None,
    Aiff,
    Mpeg,
    Ogg,
    Midi,
    Avi,
    Wave,
    Flac,
    Mp4,
    Webm,
};

enum class SWIFT_CLOSED_ENUM MIMESnifferModelType : uint8_t {
    None,
    Usd,
    Usdz,
    GltfBinary,
    GltfJson,
    Stl,
};

}
