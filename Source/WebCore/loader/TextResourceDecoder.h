/*
    Copyright (C) 1999 Lars Knoll (knoll@mpi-hd.mpg.de)
    Copyright (C) 2006 Alexey Proskuryakov (ap@nypop.com)
    Copyright (C) 2006-2017 Apple Inc. All rights reserved.

    This library is free software; you can redistribute it and/or
    modify it under the terms of the GNU Library General Public
    License as published by the Free Software Foundation; either
    version 2 of the License, or (at your option) any later version.

    This library is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
    Library General Public License for more details.

    You should have received a copy of the GNU Library General Public License
    along with this library; see the file COPYING.LIB.  If not, write to
    the Free Software Foundation, Inc., 51 Franklin Street, Fifth Floor,
    Boston, MA 02110-1301, USA.
*/

#pragma once

#include <pal/text/TextCodec.h>
#include <pal/text/TextEncoding.h>
#include <pal/text/TextEncodingRegistry.h>
#include <wtf/Borrow.h>
#include <wtf/RefCounted.h>

namespace WebCore {

class HTMLMetaCharsetParser;
class TextResourceDecoderBufferBorrow;

class SWIFT_PRIVATE_FILEID("WebCore/TextResourceDecoder.swift") TextResourceDecoder : public RefCounted<TextResourceDecoder> {
public:
    enum class EncodingSource : uint8_t {
        Default,
        AutoDetected,
        XMLHeader,
        MetaTag,
        CSSCharset,
        HTTPHeader,
        UserChosen,
        ParentFrame
    };

    enum class ContentType : uint8_t { PlainText, HTML, XML, CSS }; // PlainText only checks for a BOM.

    WEBCORE_EXPORT static ContentType contentTypeForMIMEType(const String&);

    WEBCORE_EXPORT static Ref<TextResourceDecoder> create(ContentType, const PAL::TextEncoding& defaultEncoding = { }, bool usesEncodingDetector = false);
    // https://encoding.spec.whatwg.org/#utf-8-decode
    WEBCORE_EXPORT static Ref<TextResourceDecoder> createUTF8();
    WEBCORE_EXPORT ~TextResourceDecoder();

    WEBCORE_EXPORT static String textFromUTF8(std::span<const uint8_t>);

    // FIXME: Swift implements a member taking a const reference only as @unsafe, so setEncoding and
    // charsetWouldChangeEncoding take values.
    WEBCORE_EXPORT void setEncoding(PAL::TextEncoding, EncodingSource);
    const PAL::TextEncoding& encoding() const LIFETIME_BOUND { return m_encoding; }
    ContentType contentType() const { return m_contentType; }
    WEBCORE_EXPORT const PAL::TextEncoding* encodingForURLParsing();

    WEBCORE_EXPORT bool charsetWouldChangeEncoding(String charset) const;

    WEBCORE_EXPORT String decode(std::span<const uint8_t>);
    WEBCORE_EXPORT String flush();
    WEBCORE_EXPORT String decodeAndFlush(std::span<const uint8_t>);

    // FIXME: (rdar://192678485) Swift cannot reach a uniquely owned object, so these members reach the charset parser and ICU's codec for it.
    String decodeWithICUCodec(std::span<const uint8_t> data NOESCAPE, bool shouldFlush, bool stopOnError)
    {
        if (!m_codec)
            m_codec = PAL::newTextCodec(m_encoding);
        return m_codec->decode(data, shouldFlush, stopOnError, m_sawError);
    }
    void clearICUCodec() { m_codec = nullptr; }
    bool checkForMetaCharset(std::span<const uint8_t> data NOESCAPE);
    // FIXME: PAL::detectTextEncoding writes the encoding through a pointer; move detectEncoding to Swift once it returns the encoding.
    PAL::TextEncoding detectEncoding(std::span<const uint8_t> data NOESCAPE) const;

    void setHintEncoding(const TextResourceDecoder* parentFrameDecoder);
   
    void useLenientXMLDecoding() { m_useLenientXMLDecoding = true; }
    bool sawError() const { return m_sawError; }

    bool usesEncodingDetector() const { return m_usesEncodingDetector; }
    void appendToBuffer(std::span<const uint8_t> bytes NOESCAPE) { m_buffer.append(bytes); }

private:
    TextResourceDecoder(ContentType, const PAL::TextEncoding&, bool usesEncodingDetector);
    TextResourceDecoder();

    // create() takes the default encoding here; Swift's charsetWouldChangeEncoding applies the same rule to a name.
    static PAL::TextEncoding defaultEncoding(ContentType, const PAL::TextEncoding& defaultEncoding);

    bool isCheckingForMetaCharset() const { return !!m_charsetParser; }

    // FIXME: Swift cannot pass a span of a C++ field safely and checks exclusive access on each call on one, so these read/mutate m_buffer for it.
    bool isBufferEmpty() const { return m_buffer.isEmpty(); }
    void clearBuffer() { m_buffer.clear(); }
    TextResourceDecoderBufferBorrow borrowBuffer() const;
    // Decodes the bytes m_buffer holds from `offset` where they lie, with the codec the caller has made (m_hasCodecID is set).
    String decodeBufferedBytes(size_t offset, bool shouldFlush, bool stopOnError)
    {
        RELEASE_ASSERT(m_hasCodecID);
        RELEASE_ASSERT(offset <= m_buffer.size());
        // Each borrow holds m_buffer's storage in place until its call returns.
        if (m_codecID.kind == PAL::TextCodecKind::ICU)
            return decodeWithICUCodec(borrow(m_buffer)->subspan(offset), shouldFlush, stopOnError);
        return PAL::decodeWithState(m_codecID, m_codecState, borrow(m_buffer)->subspan(offset), shouldFlush, stopOnError, m_sawError);
    }

    ContentType m_contentType;
    PAL::TextEncoding m_encoding;
    // The codec: its ID, which is set when m_hasCodecID is, and its state, which Swift decodes with, and ICU's codec object,
    // which only ICU's kind holds. The ID is not a std::optional, which Swift cannot make.
    PAL::TextCodecID m_codecID { };
    bool m_hasCodecID { false };
    PAL::TextCodecDecoderState m_codecState { };
    std::unique_ptr<PAL::TextCodec> m_codec;
    std::unique_ptr<HTMLMetaCharsetParser> m_charsetParser;
    EncodingSource m_source { EncodingSource::Default };
    ASCIILiteral m_parentFrameAutoDetectedEncoding;
    Vector<uint8_t> m_buffer SWIFT_UNAVAILABLE_IN_SWIFT;
    bool m_checkedForBOM { false };
    bool m_checkedForCSSCharset { false };
    bool m_checkedForHeadCharset { false };
    bool m_useLenientXMLDecoding { false }; // Don't stop on XML decoding errors.
    bool m_sawError { false };
    bool m_usesEncodingDetector { false };
    friend class TextResourceDecoderBufferBorrow;
    mutable bool m_isBufferBorrowed { false };
    bool m_alwaysUseUTF8 { false };
};

inline void TextResourceDecoder::setHintEncoding(const TextResourceDecoder* parentFrameDecoder)
{
    if (parentFrameDecoder && parentFrameDecoder->m_source == EncodingSource::AutoDetected)
        m_parentFrameAutoDetectedEncoding = parentFrameDecoder->encoding().name();
}

// Non-copyable, non-sendable borrow guard over TextResourceDecoder::m_buffer: retains the decoder
// and holds a WTF::Borrow<const Vector<uint8_t>> so any concurrent mutation of m_buffer (such as
// flush() or appendToBuffer()) traps deterministically via CanBorrow.
class SWIFT_NONCOPYABLE SWIFT_NONSENDABLE SWIFT_SAFE TextResourceDecoderBufferBorrow {
    WTF_MAKE_NONCOPYABLE(TextResourceDecoderBufferBorrow);
public:
    TextResourceDecoderBufferBorrow(TextResourceDecoderBufferBorrow&& other)
        : m_decoder(WTF::move(other.m_decoder))
    {
        if (other.m_borrow) {
            other.m_borrow.reset();
            m_borrow.emplace(m_decoder->m_buffer);
        }
    }

    ~TextResourceDecoderBufferBorrow()
    {
        if (m_borrow) {
            m_borrow.reset();
            m_decoder->m_isBufferBorrowed = false;
        }
    }

    std::span<const uint8_t> span() const LIFETIME_BOUND
    {
        static constexpr uint8_t emptyBufferByte[1] { };
        RELEASE_ASSERT(m_borrow);
        auto s = (*m_borrow)->span();
        return s.empty() ? std::span { emptyBufferByte }.first<0>() : s;
    }

private:
    friend class TextResourceDecoder;
    explicit TextResourceDecoderBufferBorrow(const TextResourceDecoder& decoder)
        : m_decoder(&decoder)
    {
        RELEASE_ASSERT(!decoder.m_isBufferBorrowed);
        decoder.m_isBufferBorrowed = true;
        m_borrow.emplace(decoder.m_buffer);
    }

    RefPtr<const TextResourceDecoder> m_decoder;
    std::optional<Borrow<const Vector<uint8_t>>> m_borrow;
};

inline TextResourceDecoderBufferBorrow TextResourceDecoder::borrowBuffer() const
{
    return TextResourceDecoderBufferBorrow(*this);
}

} // namespace WebCore
