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

#include <WebCore/FormData.h>
#include <WebCore/FormDataBuilder.h>
#include <pal/text/TextEncoding.h>
#include <wtf/StdLibExtras.h>
#include <wtf/Vector.h>
#include <wtf/text/CString.h>
#include <wtf/text/StringView.h>
#include <wtf/text/WTFString.h>

// The deterministic inputs of FormDataBuilderBench.cpp, and the calls into WebCore::FormDataBuilder made the way
// FormData.cpp and FormSubmission.cpp make them. Every input is a function of fixed bytes or of a fixed seed, so a
// checksum over the outputs is the same on every run.

namespace TestWebKitAPI {

namespace FormDataBuilderBenchInputs {

using Bytes = WebCore::FormDataBuilder::Bytes;
using EncodingType = WebCore::FormData::EncodingType;

// FNV-1a over everything a test observes, in a fixed order.
class Hash {
public:
    void add(uint64_t value)
    {
        for (unsigned i = 0; i < 8; ++i) {
            m_state ^= (value >> (i * 8)) & 0xff;
            m_state *= 0x100000001b3ULL;
        }
    }

    void add(std::span<const uint8_t> bytes)
    {
        add(static_cast<uint64_t>(bytes.size()));
        for (uint8_t byte : bytes) {
            m_state ^= byte;
            m_state *= 0x100000001b3ULL;
        }
    }

    void addFlag(bool flag) { add(static_cast<uint64_t>(flag ? 1 : 0)); }

    uint64_t value() const { return m_state; }

private:
    uint64_t m_state { 0xcbf29ce484222325ULL };
};

class Random {
public:
    explicit Random(uint64_t seed)
        : m_state(seed)
    {
    }

    unsigned below(unsigned bound)
    {
        m_state = m_state * 6364136223846793005ULL + 1442695040888963407ULL;
        return static_cast<unsigned>(m_state >> 33) % bound;
    }

    uint8_t byte() { return static_cast<uint8_t>(below(256)); }
    size_t index(size_t size) { return below(static_cast<unsigned>(size)); }

private:
    uint64_t m_state;
};

// A u8 literal's bytes, without its terminator. A plain "..."_span8 literal asserts that it is ASCII.
template<size_t size>
inline std::span<const uint8_t> utf8Span(const char8_t (&literal)[size])
{
    return byteCast<uint8_t>(std::span<const char8_t> { literal }.first(size - 1));
}

template<size_t size>
inline String utf8Text(const char8_t (&literal)[size])
{
    return String::fromUTF8(std::span<const char8_t> { literal }.first(size - 1));
}

template<size_t size>
inline Bytes utf8Bytes(const char8_t (&literal)[size])
{
    return Bytes(utf8Span(literal));
}

inline Bytes asciiBytes(ASCIILiteral literal)
{
    return Bytes(byteCast<uint8_t>(literal.span()));
}

inline void append(Bytes& body, const Bytes& bytes)
{
    body.appendVector(bytes);
}

// ---- Entries: the production entry points, called as their callers call them ----

inline Bytes entryGenerateBoundary()
{
    return WebCore::FormDataBuilder::generateUniqueBoundaryString();
}

inline Bytes entryBeginPart(const Bytes& boundary, const Bytes& name)
{
    return WebCore::FormDataBuilder::beginMultiPartHeader(boundary, name);
}

inline Bytes entryBoundaryLine(const Bytes& boundary, bool isLastBoundary)
{
    return WebCore::FormDataBuilder::addBoundaryToMultiPartHeader(boundary, isLastBoundary);
}

// FormData::appendMultiPartFileValue encodes the filename with the form's encoding, Entities for what it cannot hold
// and the default NFC normalisation, and hands the builder the bytes.
inline Bytes entryAddFilename(const PAL::TextEncoding& encoding, const String& filename)
{
    return WebCore::FormDataBuilder::addEncodedFilenameToMultiPartHeader(encoding.encode(filename, PAL::UnencodableHandling::Entities));
}

inline Bytes entryContentType(const ASCIICString& mimeType)
{
    return WebCore::FormDataBuilder::addContentTypeToMultiPartHeader(mimeType);
}

inline Bytes entryFinishPart()
{
    return WebCore::FormDataBuilder::finishMultiPartHeader();
}

// isFirstPair is true while the body is still empty, as at FormData::appendNonMultiPartKeyValuePairItems.
inline Bytes entryAddKeyValuePair(const Bytes& body, const Bytes& key, const Bytes& value, EncodingType type)
{
    return WebCore::FormDataBuilder::addKeyValuePairAsFormData(body.isEmpty(), key, value, type);
}

inline Bytes entryEncodeString(const String& string)
{
    return WebCore::FormDataBuilder::encodeStringAsFormData(makeUTF8CString(string));
}

// ---- Inputs ----

struct Field {
    Bytes name;
    Bytes value;
};

using Form = Vector<Field>;

// Mostly letters and digits, with the bytes the encoders treat apart: space, & = +, CR, LF and the safe set.
inline Bytes shortASCIIValue(Random& random, unsigned maximumLength)
{
    static constexpr auto alphanumerics = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"_span;
    static constexpr auto specials = " &=+\r\n-._*%/?"_span;
    unsigned length = 1 + random.below(maximumLength);
    Bytes value;
    value.reserveInitialCapacity(length);
    for (unsigned i = 0; i < length; ++i) {
        if (random.below(8))
            value.append(static_cast<uint8_t>(alphanumerics[random.index(alphanumerics.size())]));
        else
            value.append(static_cast<uint8_t>(specials[random.index(specials.size())]));
    }
    return value;
}

// 64 forms of 20 short ASCII fields.
inline Vector<Form> shortForms()
{
    Random random(17);
    Vector<Form> forms;
    for (unsigned formIndex = 0; formIndex < 64; ++formIndex) {
        Form form;
        for (unsigned fieldIndex = 0; fieldIndex < 20; ++fieldIndex) {
            Bytes name = asciiBytes("field"_s);
            name.append(static_cast<uint8_t>('a' + fieldIndex));
            if (!random.below(4))
                name.appendVector(shortASCIIValue(random, 6));
            form.append({ WTF::move(name), shortASCIIValue(random, 24) });
        }
        forms.append(WTF::move(form));
    }
    return forms;
}

inline size_t formBytes(const Vector<Form>& forms)
{
    size_t bytes = 0;
    for (auto& form : forms) {
        for (auto& field : form)
            bytes += field.name.size() + field.value.size();
    }
    return bytes;
}

// One 64 KB value weighted to the bytes the URL encoder treats apart: CR, LF, quote, %, space, NUL and bytes over 0x7F.
inline Bytes longMixedValue()
{
    static constexpr uint8_t weighted[] = { '\r', '\n', '"', '%', ' ', 0, 0x80, 0xC3, 0xA9, 0xFF, '+', '~', '-', '.', '_', '*' };
    Random random(23);
    Bytes value;
    value.reserveInitialCapacity(64 * 1024);
    for (unsigned i = 0; i < 64 * 1024; ++i) {
        unsigned choice = random.below(4);
        if (!choice)
            value.append(weighted[random.index(std::size(weighted))]);
        else if (choice == 1)
            value.append(random.byte());
        else
            value.append(static_cast<uint8_t>('a' + random.below(26)));
    }
    return value;
}

// A boundary of the format generateUniqueBoundaryString makes, fixed so that the multipart bodies are deterministic.
inline Bytes fixedBoundary()
{
    return asciiBytes("----WebKitFormBoundaryAbCdEfGh01234567"_s);
}

struct Part {
    Bytes name;
    String filename;
    ASCIICString contentType;
};

// 100 parts: names with quotes, CR and LF; every other part a file whose name holds Latin-1, non-Latin-1, CR, LF and
// quotes; normalised content types.
inline Vector<Part> multipartParts()
{
    static constexpr ASCIILiteral contentTypes[] = { "text/plain"_s, "image/png"_s, "application/octet-stream"_s, "application/pdf"_s, "text/html; charset=utf-8"_s };
    String filenames[] = {
        "report.pdf"_s,
        utf8Text(u8"résumé final.docx"),
        utf8Text(u8"写真 日本.jpg"),
        utf8Text(u8"quote\"d\r\nname.txt"),
        utf8Text(u8"e\u0301 combining \U0001F600.png"),
        "plain name with spaces.tar.gz"_s,
    };
    Random random(31);
    Vector<Part> parts;
    for (unsigned i = 0; i < 100; ++i) {
        Bytes name = asciiBytes("part"_s);
        name.appendVector(shortASCIIValue(random, 12));
        if (!random.below(3))
            name.appendVector(asciiBytes("\"x\"\n"_s));
        Part part { WTF::move(name), { }, { } };
        if (i % 2) {
            part.filename = filenames[random.index(std::size(filenames))];
            part.contentType = ASCIICString { contentTypes[random.index(std::size(contentTypes))] };
        }
        parts.append(WTF::move(part));
    }
    return parts;
}

// ---- Passes: each returns a checksum of what the entries returned ----

inline uint64_t urlEncodedPairsPass(const Vector<Form>& forms, EncodingType type)
{
    Hash hash;
    for (auto& form : forms) {
        Bytes body;
        for (auto& field : form)
            append(body, entryAddKeyValuePair(body, field.name, field.value, type));
        hash.add(body.span());
    }
    return hash.value();
}

inline uint64_t urlEncodedLongPass(const Bytes& value)
{
    auto name = asciiBytes("comment"_s);
    Hash hash;
    Bytes body;
    append(body, entryAddKeyValuePair(body, name, value, EncodingType::FormURLEncoded));
    hash.add(body.span());
    return hash.value();
}

inline void appendPart(Bytes& body, const Bytes& boundary, const PAL::TextEncoding& encoding, const Part& part)
{
    append(body, entryBeginPart(boundary, part.name));
    if (!part.filename.isNull()) {
        append(body, entryAddFilename(encoding, part.filename));
        if (part.contentType.length())
            append(body, entryContentType(part.contentType));
    }
    append(body, entryFinishPart());
}

inline uint64_t multipartHeadersPass(const Vector<Part>& parts)
{
    auto boundary = fixedBoundary();
    Hash hash;
    for (auto* encoding : { &PAL::UTF8Encoding(), &PAL::WindowsLatin1Encoding() }) {
        Bytes body;
        for (auto& part : parts)
            appendPart(body, boundary, *encoding, part);
        append(body, entryBoundaryLine(boundary, true));
        hash.add(body.span());
    }
    return hash.value();
}

// Folds the prefix, the length and whether every random character is in the alphabet, never the characters.
inline uint64_t boundaryPass(unsigned count)
{
    static constexpr auto prefix = "----WebKitFormBoundary"_span;
    Hash hash;
    unsigned valid = 0;
    for (unsigned i = 0; i < count; ++i) {
        const auto boundary = entryGenerateBoundary();
        bool ok = boundary.size() == prefix.size() + 16 && equalSpans(boundary.span().first(prefix.size()), byteCast<uint8_t>(prefix));
        for (size_t j = prefix.size(); ok && j < boundary.size(); ++j)
            ok = isASCIIAlphanumeric(boundary[j]);
        if (ok)
            ++valid;
    }
    hash.add(static_cast<uint64_t>(count));
    hash.add(static_cast<uint64_t>(valid));
    return hash.value();
}

struct RealisticInputs {
    Form login;
    Form comment;
    Vector<Part> parts;
    String mailtoBody;
};

inline RealisticInputs realisticInputs()
{
    RealisticInputs inputs;
    inputs.login.append({ asciiBytes("username"_s), asciiBytes("jane.appleseed@example.com"_s) });
    inputs.login.append({ asciiBytes("password"_s), asciiBytes("c0rrect horse+battery&staple=%"_s) });
    inputs.login.append({ asciiBytes("remember"_s), asciiBytes("on"_s) });
    inputs.login.append({ asciiBytes("csrf_token"_s), asciiBytes("Zm9yLWEtc2Vzc2lvbi1vbmx5-_.*"_s) });
    inputs.login.append({ asciiBytes("redirect"_s), asciiBytes("https://example.com/account?tab=settings&lang=en"_s) });

    inputs.comment.append({ asciiBytes("author"_s), utf8Bytes(u8"Zoë Renée") });
    inputs.comment.append({ asciiBytes("email"_s), asciiBytes("zoe@example.org"_s) });
    inputs.comment.append({ asciiBytes("subject"_s), utf8Bytes(u8"Café — naïve question") });
    inputs.comment.append({ asciiBytes("body"_s), utf8Bytes(u8"First line, with \"quotes\".\r\nSecond line: 日本語 Русский \U0001F44D\nThird line\r\n\r\n-- \r\nZoë") });
    inputs.comment.append({ asciiBytes("notify"_s), asciiBytes("1"_s) });

    inputs.parts.append({ asciiBytes("title"_s), { }, { } });
    inputs.parts.append({ asciiBytes("attachment"_s), utf8Text(u8"résumé.pdf"), ASCIICString { "application/pdf"_s } });
    inputs.parts.append({ asciiBytes("photo"_s), utf8Text(u8"写真 \"1\".jpg"), ASCIICString { "image/jpeg"_s } });

    inputs.mailtoBody = utf8Text(u8"Hello,\r\nI would like to know more about the café's opening hours & prices.\nThanks — Zoë");
    return inputs;
}

inline size_t realisticBytes(const RealisticInputs& inputs)
{
    size_t bytes = 0;
    for (auto* form : { &inputs.login, &inputs.comment }) {
        for (auto& field : *form)
            bytes += field.name.size() + field.value.size();
    }
    return 2 * bytes + inputs.mailtoBody.length();
}

inline uint64_t realisticFormPass(const RealisticInputs& inputs)
{
    auto boundary = fixedBoundary();
    Hash hash;
    for (auto* form : { &inputs.login, &inputs.comment }) {
        for (auto type : { EncodingType::FormURLEncoded, EncodingType::TextPlain }) {
            Bytes body;
            for (auto& field : *form)
                append(body, entryAddKeyValuePair(body, field.name, field.value, type));
            hash.add(body.span());
        }

        Bytes multipart;
        for (auto& field : *form) {
            append(multipart, entryBeginPart(boundary, field.name));
            append(multipart, entryFinishPart());
            multipart.appendVector(field.value);
            multipart.appendVector(asciiBytes("\r\n"_s));
        }
        for (auto& part : inputs.parts)
            appendPart(multipart, boundary, PAL::UTF8Encoding(), part);
        append(multipart, entryBoundaryLine(boundary, true));
        hash.add(multipart.span());
    }
    hash.add(entryEncodeString(inputs.mailtoBody).span());
    return hash.value();
}

} // namespace FormDataBuilderBenchInputs

} // namespace TestWebKitAPI
