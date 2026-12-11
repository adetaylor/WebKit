/*
 * Copyright (C) 2017 Apple Inc. All rights reserved.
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

#include <pal/text/TextCodec.h>
#include <pal/text/TextEncoding.h>
#include <pal/text/TextEncodingRegistry.h>
#include <wtf/text/StringBuilder.h>

namespace TestWebKitAPI {

// Expects hex bytes with optional spaces between them.
// Returns an empty vector if it encounters non-hex-digit characters.
static Vector<uint8_t> decodeHexTestBytes(const char* input)
{
    Vector<uint8_t> result;
    for (size_t i = 0; input[i]; ) {
        if (!isASCIIHexDigit(input[i]))
            return { };
        if (!isASCIIHexDigit(input[i + 1]))
            return { };
        result.append(toASCIIHexValue(input[i], input[i + 1]));
        i += 2;
        if (input[i] == ' ')
            ++i;
    }
    return result;
}

// The word "escape" here just means a format easy to read in test results.
// It doesn't have to be a format suitable for other users or even one
// that is completely unambiguous.
static const char* escapeNonASCIIPrintableCharacters(StringView string)
{
    static std::array<char, 100> resultBuffer;
    size_t i = 0;
    auto append = [&i] (char character) {
        if (i < resultBuffer.size())
            resultBuffer[i++] = character;
    };
    for (auto character : string.codePoints()) {
        if (isASCIIPrintable(character))
            append(character);
        else {
            append('{');
            // Leading zeros are left out, the zeros after the first digit are not.
            unsigned shift = 32 - 4;
            while (shift && !(character >> shift))
                shift -= 4;
            for (; shift; shift -= 4)
                append(lowerNibbleToASCIIHexDigit(character >> shift));
            append(lowerNibbleToASCIIHexDigit(character));
            append('}');
        }
    }
    if (i == sizeof(resultBuffer))
        return "";
    resultBuffer[i] = '\0';
    return resultBuffer.data();
}

static const char* testDecode(ASCIILiteral encodingName, std::initializer_list<const char*> inputs, bool stripByteOrderMark = false)
{
    StringBuilder resultBuilder;
    auto codec = newTextCodec(PAL::TextEncoding { encodingName });
    if (stripByteOrderMark)
        codec->stripByteOrderMark();
    size_t size = inputs.size();
    for (size_t i = 0; i < size; ++i) {
        auto vector = decodeHexTestBytes(inputs.begin()[i]);
        bool last = i == size - 1;
        bool sawError = false;
        resultBuilder.append(unsafeSpan(escapeNonASCIIPrintableCharacters(codec->decode(vector.span(), last, false, sawError))));
        if (sawError)
            resultBuilder.append(" ERROR"_s);
    }
    return escapeNonASCIIPrintableCharacters(resultBuilder.toString());
}

TEST(TextCodec, UTF8)
{
    EXPECT_STREQ("", testDecode("UTF-8"_s, { "" }));

    EXPECT_STREQ("{0}", testDecode("UTF-8"_s, { "00" }));

    EXPECT_STREQ("a", testDecode("UTF-8"_s, { "61" }));
    EXPECT_STREQ("a", testDecode("UTF-8"_s, { "", "61" }));
    EXPECT_STREQ("a", testDecode("UTF-8"_s, { "61", "" }));
    EXPECT_STREQ("a", testDecode("UTF-8"_s, { "", "61", "" }));

    EXPECT_STREQ("{B6}", testDecode("UTF-8"_s, { "C2 B6" }));
    EXPECT_STREQ("{B6}", testDecode("UTF-8"_s, { "C2", "B6" }));
    EXPECT_STREQ("{B6}", testDecode("UTF-8"_s, { "", "C2", "", "B6", "" }));
    EXPECT_STREQ("x{B6}", testDecode("UTF-8"_s, { "78 C2 B6" }));
    EXPECT_STREQ("{B6}x", testDecode("UTF-8"_s, { "C2 B6 78" }));

    EXPECT_STREQ("{2603}", testDecode("UTF-8"_s, { "E2 98 83" }));
    EXPECT_STREQ("{2603}", testDecode("UTF-8"_s, { "E2", "98", "83" }));
    EXPECT_STREQ("{2603}", testDecode("UTF-8"_s, { "", "E2", "", "98", "83" }));
    EXPECT_STREQ("{2603}", testDecode("UTF-8"_s, { "E2 98", "83" }));
    EXPECT_STREQ("{2603}", testDecode("UTF-8"_s, { "", "E2 98", "", "83", "" }));
    EXPECT_STREQ("{2603}", testDecode("UTF-8"_s, { "E2", "9883" }));
    EXPECT_STREQ("{2603}", testDecode("UTF-8"_s, { "", "E2", "", "9883", "" }));
    EXPECT_STREQ("x{2603}", testDecode("UTF-8"_s, { "78 E2 98 83" }));
    EXPECT_STREQ("{2603}x", testDecode("UTF-8"_s, { "E2 98 83 78" }));

    EXPECT_STREQ("{1F4A9}", testDecode("UTF-8"_s, { "F0 9F 92 A9" }));
    EXPECT_STREQ("{1F4A9}", testDecode("UTF-8"_s, { "F0", "9F", "92", "A9" }));
    EXPECT_STREQ("{1F4A9}", testDecode("UTF-8"_s, { "", "F0", "", "9F", "", "92", "" , "A9", "" }));
    EXPECT_STREQ("{1F4A9}", testDecode("UTF-8"_s, { "F09F92", "A9" }));
    EXPECT_STREQ("x{1F4A9}", testDecode("UTF-8"_s, { "78 F0 9F 92 A9" }));
    EXPECT_STREQ("{1F4A9}x", testDecode("UTF-8"_s, { "F0 9F 92 A9 78" }));
}

TEST(TextCodec, UTF8InvalidSequences)
{
    EXPECT_STREQ("{FFFD}? ERROR", testDecode("UTF-8"_s, { "E0 A5 3F" }));
    EXPECT_STREQ("{FFFD}? ERROR", testDecode("UTF-8"_s, { "E0 A5", "3F" }));
    EXPECT_STREQ("{FFFD}? ERROR", testDecode("UTF-8"_s, { "E0", "A5 3F" }));
    EXPECT_STREQ("{FFFD}? ERROR", testDecode("UTF-8"_s, { "E0", "A5", "3F" }));
    EXPECT_STREQ("{FFFD}? ERROR", testDecode("UTF-8"_s, { "E0", "", "A5", "", "3F" }));
    EXPECT_STREQ("{FFFD}? ERROR", testDecode("UTF-8"_s, { "E0", "", "A5", "", "3F", "" }));
    EXPECT_STREQ("{FFFD}? ERROR", testDecode("UTF-8"_s, { "", "E0", "", "A5", "", "3F", "" }));

    EXPECT_STREQ("a{FFFD}? ERROR", testDecode("UTF-8"_s, { "61 E0 A5 3F" }));
    EXPECT_STREQ("a{FFFD}? ERROR", testDecode("UTF-8"_s, { "61 E0 A5", "3F" }));
    EXPECT_STREQ("a{FFFD}? ERROR", testDecode("UTF-8"_s, { "61 E0", "A5 3F" }));
    EXPECT_STREQ("a{FFFD}? ERROR", testDecode("UTF-8"_s, { "61 E0", "A5", "3F" }));

    EXPECT_STREQ("{B6}{FFFD}? ERROR", testDecode("UTF-8"_s, { "C2 B6 E0 A5 3F" }));
    EXPECT_STREQ("{B6}{FFFD}? ERROR", testDecode("UTF-8"_s, { "C2 B6 E0 A5", "3F" }));
    EXPECT_STREQ("{B6}{FFFD}? ERROR", testDecode("UTF-8"_s, { "C2 B6 E0", "A5 3F" }));
    EXPECT_STREQ("{B6}{FFFD}? ERROR", testDecode("UTF-8"_s, { "C2 B6 E0", "A5", "3F" }));

    EXPECT_STREQ("{FFFD} ERROR", testDecode("UTF-8"_s, { "C2" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("UTF-8"_s, { "E2" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("UTF-8"_s, { "E2 98" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("UTF-8"_s, { "F0" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("UTF-8"_s, { "F0 9F" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("UTF-8"_s, { "F0 9F 92" }));

    EXPECT_STREQ("{FFFD} ERROR", testDecode("UTF-8"_s, { "E2", "98" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("UTF-8"_s, { "F0", "9F" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("UTF-8"_s, { "F0 9F", "92" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("UTF-8"_s, { "F0", "9F92" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("UTF-8"_s, { "F0", "9F", "92" }));

    EXPECT_STREQ("{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "C0 80" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "E0 80 80" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "F0 80 80 80" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "F8 80 80 80 80" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "FC 80 80 80 80 80" }));

    EXPECT_STREQ("{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "C1 BF" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "E0 81 BF" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "F0 80 81 BF" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "F8 80 80 81 BF" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "FC 80 80 80 81 BF" }));

    EXPECT_STREQ("{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "E0 82 80" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "F0 80 82 80" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "F8 80 80 82 80" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "FC 80 80 80 82 80" }));

    EXPECT_STREQ("{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "E0 9F BF" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "F0 80 9F BF" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "F8 80 80 9F BF" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "FC 80 80 80 9F BF" }));

    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "F0 80 A0 80" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "F8 80 80 A0 80" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "FC 80 80 80 A0 80" }));

    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "F0 8F BF BF" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "F8 80 8F BF BF" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "FC 80 80 8F BF BF" }));

    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "F8 80 90 80 80" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "FC 80 80 90 80 80" }));

    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "F8 84 8F BF BF" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "FC 80 84 8F BF BF" }));

    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "F4 90 80 80" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "FB BF BF BF BF" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "FD BF BF BF BF BF" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "ED A0 80" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "ED BF BF" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "ED A0 BD ED B2 A9" }));

    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "F8 84 90 80 80" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "FC 80 84 90 80 80" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "F0 8D A0 80" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "F0 8D BF BF" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD}{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "F0 8D A0 BD F0 8D B2 A9" }));

    EXPECT_STREQ("{FFFD} ERROR", testDecode("UTF-8"_s, { "80" }));
    EXPECT_STREQ("{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "80 80" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "80 80 80" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "80 80 80 80" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "80 80 80 80 80" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "80 80 80 80 80 80" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "80 80 80 80 80 80 80" }));
    EXPECT_STREQ("{B6}{FFFD} ERROR", testDecode("UTF-8"_s, { "C2 B6 80" }));
    EXPECT_STREQ("{2603}{FFFD} ERROR", testDecode("UTF-8"_s, { "E2 98 83 80" }));
    EXPECT_STREQ("{1F4A9}{FFFD} ERROR", testDecode("UTF-8"_s, { "F0 9F 92 A9 80" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "FB BF BF BF BF 80" }));
    EXPECT_STREQ("{FFFD}{FFFD}{FFFD}{FFFD}{FFFD}{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "FD BF BF BF BF BF 80" }));

    EXPECT_STREQ("{FFFD} ERROR", testDecode("UTF-8"_s, { "FE" }));
    EXPECT_STREQ("{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "FE 80" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("UTF-8"_s, { "FF" }));
    EXPECT_STREQ("{FFFD}{FFFD} ERROR", testDecode("UTF-8"_s, { "FF 80" }));
}

TEST(TextCodec, UTF16)
{
    EXPECT_STREQ("", testDecode("UTF-16LE"_s, { "" }));
    EXPECT_STREQ("a", testDecode("UTF-16LE"_s, { "61 00" }));
    EXPECT_STREQ("a", testDecode("UTF-16LE"_s, { "", "61 00", "" }));

    // A held byte.
    EXPECT_STREQ("a", testDecode("UTF-16LE"_s, { "61", "00" }));
    EXPECT_STREQ("a", testDecode("UTF-16LE"_s, { "61", "", "00" }));
    EXPECT_STREQ("a", testDecode("UTF-16BE"_s, { "00", "61" }));

    // A held lead surrogate.
    EXPECT_STREQ("{1F600}", testDecode("UTF-16LE"_s, { "3D D8 00 DE" }));
    EXPECT_STREQ("{1F600}", testDecode("UTF-16LE"_s, { "3D D8", "00 DE" }));
    EXPECT_STREQ("{1F600}", testDecode("UTF-16LE"_s, { "3D D8", "", "00 DE" }));
    EXPECT_STREQ("{1F600}", testDecode("UTF-16LE"_s, { "3D", "D8 00", "DE" }));
    EXPECT_STREQ("{1F600}", testDecode("UTF-16BE"_s, { "D8 3D", "DE 00" }));
    EXPECT_STREQ("a{1F600}", testDecode("UTF-16LE"_s, { "61 00 3D D8", "00 DE" }));
    EXPECT_STREQ("{FFFD}a ERROR", testDecode("UTF-16LE"_s, { "3D D8", "61 00" }));
    EXPECT_STREQ("{FFFD}a{FFFD} ERROR", testDecode("UTF-16LE"_s, { "3D D8", "61 00 62" }));
    EXPECT_STREQ("{FFFD}{FFFD} ERROR", testDecode("UTF-16LE"_s, { "3D D8", "3D D8" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("UTF-16LE"_s, { "00 DC" }));

    // Flushing a held byte or lead surrogate, with 0- and 1-byte chunks.
    EXPECT_STREQ("{FFFD} ERROR", testDecode("UTF-16LE"_s, { "61" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("UTF-16LE"_s, { "61", "" }));
    EXPECT_STREQ("a{FFFD} ERROR", testDecode("UTF-16LE"_s, { "61 00 62" }));
    EXPECT_STREQ("a{FFFD} ERROR", testDecode("UTF-16LE"_s, { "61 00", "62" }));
    EXPECT_STREQ("a{FFFD} ERROR", testDecode("UTF-16BE"_s, { "00 61 00" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("UTF-16LE"_s, { "3D D8" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("UTF-16LE"_s, { "3D D8", "" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("UTF-16LE"_s, { "3D D8", "61" }));

    // The byte order mark is kept unless the codec is told to strip it, and only a leading one is stripped.
    EXPECT_STREQ("{FEFF}a", testDecode("UTF-16LE"_s, { "FF FE 61 00" }));
    EXPECT_STREQ("a", testDecode("UTF-16LE"_s, { "FF FE 61 00" }, true));
    EXPECT_STREQ("a", testDecode("UTF-16LE"_s, { "FF", "FE 61 00" }, true));
    EXPECT_STREQ("a", testDecode("UTF-16LE"_s, { "", "FF FE 61 00" }, true));
    EXPECT_STREQ("", testDecode("UTF-16LE"_s, { "FF FE" }, true));
    EXPECT_STREQ("{FEFF}", testDecode("UTF-16LE"_s, { "FF FE FF FE" }, true));
    EXPECT_STREQ("a{FEFF}", testDecode("UTF-16LE"_s, { "61 00 FF FE" }, true));
    EXPECT_STREQ("a", testDecode("UTF-16BE"_s, { "FE FF 00 61" }, true));
}

static Vector<uint8_t> testEncode(StringView string)
{
    auto bytes = PAL::TextEncoding { "UTF-8"_s }.encode(string, PAL::UnencodableHandling::Entities, PAL::NFCNormalize::No);
    EXPECT_EQ(bytes.capacity(), bytes.size()) << escapeNonASCIIPrintableCharacters(string);
    return bytes;
}

static Vector<uint8_t> testEncodeLatin1(std::initializer_list<Latin1Character> characters)
{
    return testEncode(std::span<const Latin1Character> { characters });
}

static Vector<uint8_t> testEncodeUTF16(std::initializer_list<char16_t> characters)
{
    return testEncode(std::span<const char16_t> { characters });
}

TEST(TextCodec, UTF8Encode)
{
    EXPECT_EQ(decodeHexTestBytes("61 62 63"), testEncode("abc"_s));
    EXPECT_EQ(decodeHexTestBytes("78 C2 B6 C3 BF"), testEncodeLatin1({ 'x', 0xB6, 0xFF }));

    EXPECT_EQ(decodeHexTestBytes("61 62 63"), testEncodeUTF16({ 'a', 'b', 'c' }));
    EXPECT_EQ(decodeHexTestBytes("C2 B6 E2 98 83 E4 B8 AD"), testEncodeUTF16({ 0xB6, 0x2603, 0x4E2D }));
    EXPECT_EQ(decodeHexTestBytes("78 F0 9F 92 A9"), testEncodeUTF16({ 'x', 0xD83D, 0xDCA9 }));

    EXPECT_EQ(decodeHexTestBytes("61 EF BF BD 62"), testEncodeUTF16({ 'a', 0xD800, 'b' }));
    EXPECT_EQ(decodeHexTestBytes("EF BF BD"), testEncodeUTF16({ 0xDC00 }));
    EXPECT_EQ(decodeHexTestBytes("E2 98 83 EF BF BD"), testEncodeUTF16({ 0x2603, 0xD83D }));
    EXPECT_EQ(decodeHexTestBytes("EF BF BD EF BF BD"), testEncodeUTF16({ 0xDCA9, 0xD83D }));
    EXPECT_EQ(decodeHexTestBytes("F0 9F 92 A9 EF BF BD"), testEncodeUTF16({ 0xD83D, 0xDCA9, 0xD800 }));
}

static String testEncodeUnencodable(ASCIILiteral encodingName, std::initializer_list<char16_t> characters, PAL::UnencodableHandling handling)
{
    auto bytes = PAL::TextEncoding { encodingName }.encode(std::span<const char16_t> { characters }, handling, PAL::NFCNormalize::No);
    return byteCast<Latin1Character>(bytes.span());
}

// The single-byte encoders write a lone surrogate as its own code point in an entity, and Latin-1 writes
// U+FFFD.
TEST(TextCodec, SingleByteEncodeLoneSurrogate)
{
    for (auto name : { "windows-1253"_s, "ISO-8859-3"_s }) {
        EXPECT_STREQ("a&#55296;b", testEncodeUnencodable(name, { 'a', 0xD800, 'b' }, PAL::UnencodableHandling::Entities).ascii().data());
        EXPECT_STREQ("a%26%2355296%3Bb", testEncodeUnencodable(name, { 'a', 0xD800, 'b' }, PAL::UnencodableHandling::URLEncodedEntities).ascii().data());
        EXPECT_STREQ("&#56320;", testEncodeUnencodable(name, { 0xDC00 }, PAL::UnencodableHandling::Entities).ascii().data());
        EXPECT_STREQ("%26%2356320%3B", testEncodeUnencodable(name, { 0xDC00 }, PAL::UnencodableHandling::URLEncodedEntities).ascii().data());
    }

    EXPECT_STREQ("a&#65533;b", testEncodeUnencodable("windows-1252"_s, { 'a', 0xD800, 'b' }, PAL::UnencodableHandling::Entities).ascii().data());
    EXPECT_STREQ("a%26%2365533%3Bb", testEncodeUnencodable("windows-1252"_s, { 'a', 0xD800, 'b' }, PAL::UnencodableHandling::URLEncodedEntities).ascii().data());
    EXPECT_STREQ("&#65533;", testEncodeUnencodable("windows-1252"_s, { 0xDC00 }, PAL::UnencodableHandling::Entities).ascii().data());
    EXPECT_STREQ("%26%2365533%3B", testEncodeUnencodable("windows-1252"_s, { 0xDC00 }, PAL::UnencodableHandling::URLEncodedEntities).ascii().data());
}

static String testDecodeWhole(ASCIILiteral encodingName, std::span<const uint8_t> bytes)
{
    auto codec = newTextCodec(PAL::TextEncoding { encodingName });
    bool sawError = false;
    String decoded = codec->decode(bytes, true, false, sawError);
    EXPECT_FALSE(sawError);
    return decoded;
}

// windows-1252 input whose bytes that decode to themselves end on a 32-byte block, in the 8-bit
// decoder and, after a byte that is not Latin-1, in the 16-bit decoder.
TEST(TextCodec, Windows1252DecodeEndingOnBlock)
{
    for (size_t length : { 32u, 64u, 96u }) {
        Vector<uint8_t> bytes(FillWith { }, length - 1, 'q');
        bytes.append(0xA0);
        String decoded = testDecodeWhole("windows-1252"_s, bytes.span());
        EXPECT_TRUE(decoded.is8Bit());
        EXPECT_TRUE(decoded == String { byteCast<Latin1Character>(bytes.span()) }) << length;

        Vector<uint8_t> afterEuro { 0x80 };
        afterEuro.appendVector(bytes);
        StringBuilder expected;
        expected.append(static_cast<char16_t>(0x20AC));
        expected.append(byteCast<Latin1Character>(bytes.span()));
        decoded = testDecodeWhole("windows-1252"_s, afterEuro.span());
        EXPECT_FALSE(decoded.is8Bit());
        EXPECT_TRUE(decoded == expected.toString()) << length;
    }
}

static Vector<uint8_t> testEncodeBytes(ASCIILiteral encodingName, std::initializer_list<char16_t> characters)
{
    return PAL::TextEncoding { encodingName }.encode(std::span<const char16_t> { characters }, PAL::UnencodableHandling::Entities, PAL::NFCNormalize::No);
}

// A code point with several pointers in an index encodes as the first, the encoders' maps for EUC-JP, Shift_JIS, EUC-KR and
// gb18030 being built from the pointers in ascending order.
TEST(TextCodec, CJKEncodeFirstPointer)
{
    EXPECT_EQ(decodeHexTestBytes("A2 E2"), testEncodeBytes("EUC-JP"_s, { 0x2252 }));
    EXPECT_EQ(decodeHexTestBytes("A2 E8"), testEncodeBytes("EUC-JP"_s, { 0x2235 }));
    EXPECT_EQ(decodeHexTestBytes("A2 CC"), testEncodeBytes("EUC-JP"_s, { 0xFFE2 }));
    EXPECT_EQ(decodeHexTestBytes("AD E2"), testEncodeBytes("EUC-JP"_s, { 0x2116 }));
    EXPECT_EQ(decodeHexTestBytes("A1 A1"), testEncodeBytes("gb18030"_s, { 0x3000 }));
    EXPECT_EQ(decodeHexTestBytes("A1 A1"), testEncodeBytes("GBK"_s, { 0x3000 }));
}

// Shift_JIS leaves out the pointers 8272 to 8835 of the JIS X 0208 index, so a code point that has one there encodes as its
// other, where EUC-JP encodes it as the first.
TEST(TextCodec, ShiftJISEncodeExcludedPointers)
{
    EXPECT_EQ(decodeHexTestBytes("81 E0"), testEncodeBytes("Shift_JIS"_s, { 0x2252 }));
    EXPECT_EQ(decodeHexTestBytes("81 CA"), testEncodeBytes("Shift_JIS"_s, { 0xFFE2 }));
    EXPECT_EQ(decodeHexTestBytes("87 82"), testEncodeBytes("Shift_JIS"_s, { 0x2116 }));
    EXPECT_EQ(decodeHexTestBytes("FA 68"), testEncodeBytes("Shift_JIS"_s, { 0x4E28 }));
    EXPECT_EQ(decodeHexTestBytes("FA 5C"), testEncodeBytes("Shift_JIS"_s, { 0x7E8A }));
    EXPECT_EQ(decodeHexTestBytes("F9 AD"), testEncodeBytes("EUC-JP"_s, { 0x4E28 }));
    EXPECT_EQ(decodeHexTestBytes("F9 A1"), testEncodeBytes("EUC-JP"_s, { 0x7E8A }));
}

// Big5 encodes from pointer 5024, as the first pointer of a code point, but as the last for six of them; it has code points
// above U+FFFF.
TEST(TextCodec, Big5EncodePointers)
{
    EXPECT_EQ(decodeHexTestBytes("F9 F9"), testEncodeBytes("Big5"_s, { 0x2550 }));
    EXPECT_EQ(decodeHexTestBytes("F9 E9"), testEncodeBytes("Big5"_s, { 0x255E }));
    EXPECT_EQ(decodeHexTestBytes("F9 EB"), testEncodeBytes("Big5"_s, { 0x2561 }));
    EXPECT_EQ(decodeHexTestBytes("F9 EA"), testEncodeBytes("Big5"_s, { 0x256A }));
    EXPECT_EQ(decodeHexTestBytes("A4 51"), testEncodeBytes("Big5"_s, { 0x5341 }));
    EXPECT_EQ(decodeHexTestBytes("A4 CA"), testEncodeBytes("Big5"_s, { 0x5345 }));
    EXPECT_EQ(decodeHexTestBytes("A1 B2"), testEncodeBytes("Big5"_s, { 0x3003 }));
    EXPECT_EQ(decodeHexTestBytes("A2 CD"), testEncodeBytes("Big5"_s, { 0x5344 }));
    EXPECT_EQ(decodeHexTestBytes("A2 7E"), testEncodeBytes("Big5"_s, { 0x256D }));
    EXPECT_EQ(decodeHexTestBytes("C8 7A"), testEncodeBytes("Big5"_s, { 0xD840, 0xDCCC }));
    EXPECT_EQ(decodeHexTestBytes("FE FD"), testEncodeBytes("Big5"_s, { 0xD864, 0xDD0D }));
}

// EUC-JP and Shift_JIS decode and encode.

static Vector<uint8_t> testASCIIBytes(ASCIILiteral string)
{
    Vector<uint8_t> result;
    for (auto character : unsafeSpan(string.characters()))
        result.append(static_cast<uint8_t>(character));
    return result;
}

static Vector<uint8_t> testEncodeJapanese(ASCIILiteral encodingName, std::initializer_list<char16_t> characters, PAL::UnencodableHandling handling = PAL::UnencodableHandling::Entities)
{
    auto bytes = PAL::TextEncoding { encodingName }.encode(std::span<const char16_t> { characters }, handling, PAL::NFCNormalize::No);
    EXPECT_EQ(bytes.capacity(), bytes.size()) << encodingName.characters();
    return bytes;
}

TEST(TextCodec, EUCJPDecode)
{
    EXPECT_STREQ("abc", testDecode("EUC-JP"_s, { "61 62 63" }));
    EXPECT_STREQ("{3042}", testDecode("EUC-JP"_s, { "A4 A2" }));
    EXPECT_STREQ("a{4E9C}b", testDecode("EUC-JP"_s, { "61 B0 A1 62" }));
    EXPECT_STREQ("{3042}", testDecode("EUC-JP"_s, { "A4", "A2" }));
    // Half-width katakana after 0x8E.
    EXPECT_STREQ("{FF61}{FF9F}", testDecode("EUC-JP"_s, { "8E A1 8E DF" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("EUC-JP"_s, { "8E E0" }));
    // JIS X 0212 after 0x8F, JIS X 0208 without it, and the Latin-1 characters of JIS X 0208.
    EXPECT_STREQ("{4E02}", testDecode("EUC-JP"_s, { "8F B0 A1" }));
    EXPECT_STREQ("{4E9C}", testDecode("EUC-JP"_s, { "B0 A1" }));
    EXPECT_STREQ("a{B0}{F7}{3042}", testDecode("EUC-JP"_s, { "61 A1 EB A1 E0 A4 A2" }));
    // An error, and an ASCII byte after it that is parsed again.
    EXPECT_STREQ("{FFFD}A ERROR", testDecode("EUC-JP"_s, { "A4 41" }));
    EXPECT_STREQ("{FFFD}{FFFD} ERROR", testDecode("EUC-JP"_s, { "FF 80" }));
    EXPECT_STREQ("{FFFD}A ERROR", testDecode("EUC-JP"_s, { "8F 41" }));
    // A lead at the end of the input is an error when it flushes.
    EXPECT_STREQ("{FFFD} ERROR", testDecode("EUC-JP"_s, { "A4" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("EUC-JP"_s, { "8F" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("EUC-JP"_s, { "8F B0" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("EUC-JP"_s, { "8F B0", "" }));
    // The flush clears the JIS X 0212 flag with the lead.
    auto codec = newTextCodec(PAL::TextEncoding { "EUC-JP"_s });
    bool sawError = false;
    auto first = decodeHexTestBytes("8F B0");
    EXPECT_STREQ("{FFFD}", escapeNonASCIIPrintableCharacters(codec->decode(first.span(), true, false, sawError)));
    EXPECT_TRUE(sawError);
    sawError = false;
    auto second = decodeHexTestBytes("B0 A1");
    EXPECT_STREQ("{4E9C}", escapeNonASCIIPrintableCharacters(codec->decode(second.span(), true, false, sawError)));
    EXPECT_FALSE(sawError);
}

TEST(TextCodec, ShiftJISDecode)
{
    EXPECT_STREQ("abc", testDecode("Shift_JIS"_s, { "61 62 63" }));
    // 0x80 is U+0080, and 0xA1 to 0xDF are half-width katakana.
    EXPECT_STREQ("a{80}b", testDecode("Shift_JIS"_s, { "61 80 62" }));
    EXPECT_STREQ("{FF61}{FF9F}", testDecode("Shift_JIS"_s, { "A1 DF" }));
    EXPECT_STREQ("{3000}{3042}{4E9C}", testDecode("Shift_JIS"_s, { "81 40 82 A0 88 9F" }));
    EXPECT_STREQ("{3042}", testDecode("Shift_JIS"_s, { "82", "A0" }));
    EXPECT_STREQ("a{B0}{F7}", testDecode("Shift_JIS"_s, { "61 81 8B 81 80" }));
    // The end-user-defined area, pointers 8836 to 10715, is U+E000 up, and pointers 8272 to 8835 decode.
    EXPECT_STREQ("{E000}{E757}", testDecode("Shift_JIS"_s, { "F0 40 F9 FC" }));
    EXPECT_STREQ("{7E8A}{2460}", testDecode("Shift_JIS"_s, { "ED 40 87 40" }));
    // Errors: a trail byte out of range, an ASCII byte that is parsed again, a byte that is no lead.
    EXPECT_STREQ("{FFFD}{7F} ERROR", testDecode("Shift_JIS"_s, { "81 7F" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("Shift_JIS"_s, { "81 FD" }));
    EXPECT_STREQ("{FFFD}{FFFD} ERROR", testDecode("Shift_JIS"_s, { "A0 FD" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("Shift_JIS"_s, { "81" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("Shift_JIS"_s, { "FC" }));
}

TEST(TextCodec, EUCJPEncode)
{
    EXPECT_EQ(testASCIIBytes("abc"_s), testEncodeJapanese("EUC-JP"_s, { 'a', 'b', 'c' }));
    EXPECT_EQ(decodeHexTestBytes("A4 A2 B0 A1"), testEncodeJapanese("EUC-JP"_s, { 0x3042, 0x4E9C }));
    // The yen sign and overline are ASCII, half-width katakana take 0x8E, and the minus sign is U+FF0D.
    EXPECT_EQ(decodeHexTestBytes("5C 7E"), testEncodeJapanese("EUC-JP"_s, { 0xA5, 0x203E }));
    EXPECT_EQ(decodeHexTestBytes("8E A1 8E DF"), testEncodeJapanese("EUC-JP"_s, { 0xFF61, 0xFF9F }));
    EXPECT_EQ(decodeHexTestBytes("A1 DD"), testEncodeJapanese("EUC-JP"_s, { 0x2212 }));
    EXPECT_EQ(decodeHexTestBytes("A1 DD"), testEncodeJapanese("EUC-JP"_s, { 0xFF0D }));
    // The first pointer of a code point, even in 8272 to 8835.
    EXPECT_EQ(decodeHexTestBytes("F9 A1"), testEncodeJapanese("EUC-JP"_s, { 0x7E8A }));
    EXPECT_EQ(decodeHexTestBytes("61 62 63 64 65 66 67 68 69 6A 6B 6C 6D 6E 6F 70 A4 A2"), testEncodeJapanese("EUC-JP"_s, { 'a', 'b', 'c', 'd', 'e', 'f', 'g', 'h', 'i', 'j', 'k', 'l', 'm', 'n', 'o', 'p', 0x3042 }));
    // Unencodable code points, a lone surrogate among them, and U+0080 (not encodable, unlike Shift_JIS).
    EXPECT_EQ(testASCIIBytes("a&#55296;b"_s), testEncodeJapanese("EUC-JP"_s, { 'a', 0xD800, 'b' }));
    EXPECT_EQ(testASCIIBytes("a%26%2355296%3Bb"_s), testEncodeJapanese("EUC-JP"_s, { 'a', 0xD800, 'b' }, PAL::UnencodableHandling::URLEncodedEntities));
    EXPECT_EQ(testASCIIBytes("&#56320;"_s), testEncodeJapanese("EUC-JP"_s, { 0xDC00 }));
    EXPECT_EQ(testASCIIBytes("&#128512;"_s), testEncodeJapanese("EUC-JP"_s, { 0xD83D, 0xDE00 }));
    EXPECT_EQ(testASCIIBytes("%26%23128512%3B"_s), testEncodeJapanese("EUC-JP"_s, { 0xD83D, 0xDE00 }, PAL::UnencodableHandling::URLEncodedEntities));
    EXPECT_EQ(testASCIIBytes("&#128;"_s), testEncodeJapanese("EUC-JP"_s, { 0x80 }));
}

TEST(TextCodec, ShiftJISEncode)
{
    EXPECT_EQ(testASCIIBytes("abc"_s), testEncodeJapanese("Shift_JIS"_s, { 'a', 'b', 'c' }));
    EXPECT_EQ(decodeHexTestBytes("82 A0 88 9F"), testEncodeJapanese("Shift_JIS"_s, { 0x3042, 0x4E9C }));
    // U+0080 is its own byte, the yen sign and overline are ASCII, half-width katakana are one byte, and
    // the minus sign is U+FF0D.
    EXPECT_EQ(decodeHexTestBytes("80"), testEncodeJapanese("Shift_JIS"_s, { 0x80 }));
    EXPECT_EQ(decodeHexTestBytes("5C 7E"), testEncodeJapanese("Shift_JIS"_s, { 0xA5, 0x203E }));
    EXPECT_EQ(decodeHexTestBytes("A1 DF"), testEncodeJapanese("Shift_JIS"_s, { 0xFF61, 0xFF9F }));
    EXPECT_EQ(decodeHexTestBytes("81 7C"), testEncodeJapanese("Shift_JIS"_s, { 0x2212 }));
    // A code point whose first pointer is in 8272 to 8835 takes its next one, and one with several takes the first.
    EXPECT_EQ(decodeHexTestBytes("FA 5C"), testEncodeJapanese("Shift_JIS"_s, { 0x7E8A }));
    EXPECT_EQ(decodeHexTestBytes("81 E6"), testEncodeJapanese("Shift_JIS"_s, { 0x2235 }));
    EXPECT_EQ(decodeHexTestBytes("81 8B 81 80"), testEncodeJapanese("Shift_JIS"_s, { 0xB0, 0xF7 }));
    EXPECT_EQ(testASCIIBytes("a&#55296;b"_s), testEncodeJapanese("Shift_JIS"_s, { 'a', 0xD800, 'b' }));
    EXPECT_EQ(testASCIIBytes("a%26%2355296%3Bb"_s), testEncodeJapanese("Shift_JIS"_s, { 'a', 0xD800, 'b' }, PAL::UnencodableHandling::URLEncodedEntities));
    EXPECT_EQ(testASCIIBytes("&#56320;"_s), testEncodeJapanese("Shift_JIS"_s, { 0xDC00 }));
    EXPECT_EQ(testASCIIBytes("&#128512;"_s), testEncodeJapanese("Shift_JIS"_s, { 0xD83D, 0xDE00 }));
    EXPECT_EQ(testASCIIBytes("%26%23128512%3B"_s), testEncodeJapanese("Shift_JIS"_s, { 0xD83D, 0xDE00 }, PAL::UnencodableHandling::URLEncodedEntities));
}

// Decodes the first input stopping on an error, then the second with a flush, and joins the two results with '|'.
static const char* testDecodeStoppingOnError(ASCIILiteral encodingName, const char* first, const char* second)
{
    StringBuilder resultBuilder;
    auto codec = newTextCodec(PAL::TextEncoding { encodingName });
    auto firstBytes = decodeHexTestBytes(first);
    bool sawError = false;
    resultBuilder.append(codec->decode(firstBytes.span(), false, true, sawError));
    resultBuilder.append('|');
    auto secondBytes = decodeHexTestBytes(second);
    sawError = false;
    resultBuilder.append(codec->decode(secondBytes.span(), true, false, sawError));
    return escapeNonASCIIPrintableCharacters(resultBuilder.toString());
}

// An escape sequence chooses the state; two escape sequences with nothing decoded between them are an error, and an
// escape sequence that is not one gives back its bytes.
TEST(TextCodec, ISO2022JPDecode)
{
    EXPECT_STREQ("{4E9C}a", testDecode("ISO-2022-JP"_s, { "1B 24 42 30 21 1B 28 42 61" }));
    EXPECT_STREQ("{FFFD}a ERROR", testDecode("ISO-2022-JP"_s, { "1B 28 4A 1B 28 42 61" }));
    EXPECT_STREQ("{A5}{203E}a", testDecode("ISO-2022-JP"_s, { "1B 28 4A 5C 7E 61" }));
    EXPECT_STREQ("{FF61}{FF9F}", testDecode("ISO-2022-JP"_s, { "1B 28 49 21 5F" }));
    EXPECT_STREQ("{FFFD}a ERROR", testDecode("ISO-2022-JP"_s, { "1B 24 42 30 1B 28 42 61" }));
    EXPECT_STREQ("{FFFD}(Ab ERROR", testDecode("ISO-2022-JP"_s, { "1B 28 41 62" }));
    EXPECT_STREQ("{FFFD}a ERROR", testDecode("ISO-2022-JP"_s, { "1B 61" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("ISO-2022-JP"_s, { "0E" }));
    EXPECT_STREQ("{4E9C}", testDecode("ISO-2022-JP"_s, { "1B 24", "42 30 21" }));
    EXPECT_STREQ("aaaaaaaa{A5}aaaaaaaa", testDecode("ISO-2022-JP"_s, { "61 61 61 61 61 61 61 61 1B 28 4A 5C 61 61 61 61 61 61 61 61" }));
    EXPECT_STREQ("aaaaaaaa{FFFD}aaaaaaaa ERROR", testDecode("ISO-2022-JP"_s, { "61 61 61 61 61 61 61 61 0E 61 61 61 61 61 61 61 61" }));
    EXPECT_STREQ("aaaaaaaa{A5}aaaaaaaa", testDecode("ISO-2022-JP"_s, { "1B 28 4A 61 61 61 61 61 61 61 61 5C 61 61 61 61 61 61 61 61" }));
    EXPECT_STREQ("aaaaaaaaaaaaaaaaab", testDecode("ISO-2022-JP"_s, { "1B 28 42 61 61 61 61 61 61 61 61 61 61 61 61 61 61 61 61 61 1B 28 42 62" }));
}

// At the end, an unfinished character or escape sequence is an error, and the lead byte of an unfinished escape sequence is
// decoded again in the state before it.
TEST(TextCodec, ISO2022JPDecodeFlush)
{
    EXPECT_STREQ("{FFFD} ERROR", testDecode("ISO-2022-JP"_s, { "1B" }));
    EXPECT_STREQ("{FFFD}$ ERROR", testDecode("ISO-2022-JP"_s, { "1B 24" }));
    EXPECT_STREQ("{FFFD}{FFFD} ERROR", testDecode("ISO-2022-JP"_s, { "1B 24 42 1B 24" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("ISO-2022-JP"_s, { "1B 24 42 30" }));
    EXPECT_STREQ("{FFFD}|a", testDecodeStoppingOnError("ISO-2022-JP"_s, "1B 61", ""));
}

// Four pointers decode to two code points each, an ASCII byte after a lead byte is decoded again, and some pointers decode
// above U+FFFF.
TEST(TextCodec, Big5Decode)
{
    EXPECT_STREQ("{CA}{304}{CA}{30C}{EA}{304}{EA}{30C}", testDecode("Big5"_s, { "88 62 88 64 88 A3 88 A5" }));
    EXPECT_STREQ("{4E00}", testDecode("Big5"_s, { "A4 40" }));
    EXPECT_STREQ("{4E00}", testDecode("Big5"_s, { "A4", "40" }));
    EXPECT_STREQ("{FFFD}a ERROR", testDecode("Big5"_s, { "81 61" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("Big5"_s, { "81 FF" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("Big5"_s, { "A4" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("Big5"_s, { "80" }));
    EXPECT_STREQ("{FFFD}|", testDecodeStoppingOnError("Big5"_s, "81 61", ""));

    auto bytes = decodeHexTestBytes("C8 7A");
    bool sawError = false;
    auto decoded = newTextCodec(PAL::TextEncoding { "Big5"_s })->decode(bytes.span(), true, false, sawError);
    EXPECT_FALSE(sawError);
    ASSERT_EQ(2u, decoded.length());
    EXPECT_EQ(0xD840, decoded[0]);
    EXPECT_EQ(0xDCCC, decoded[1]);
}

// The encoder writes an escape sequence before each change of character set and ends in ASCII; it writes the
// escape bytes 0E, 0F and 1B as unencodable U+FFFD, and returns to ASCII before an unencodable character only from JIS X 0208.
TEST(TextCodec, ISO2022JPEncode)
{
    auto entities = PAL::UnencodableHandling::Entities;
    auto urlEncodedEntities = PAL::UnencodableHandling::URLEncodedEntities;
    EXPECT_STREQ("a\x1B$B0!\x1B(Bb", makeUTF8CString(testEncodeUnencodable("ISO-2022-JP"_s, { 'a', 0x4E9C, 'b' }, entities)).legacyCStringPointer());
    EXPECT_STREQ("\x1B(J\\\x1B(B", makeUTF8CString(testEncodeUnencodable("ISO-2022-JP"_s, { 0xA5 }, entities)).legacyCStringPointer());
    EXPECT_STREQ("\x1B(J\\\x1B(B\\", makeUTF8CString(testEncodeUnencodable("ISO-2022-JP"_s, { 0xA5, '\\' }, entities)).legacyCStringPointer());
    EXPECT_STREQ("\x1B(J~\x1B(B", makeUTF8CString(testEncodeUnencodable("ISO-2022-JP"_s, { 0x203E }, entities)).legacyCStringPointer());
    EXPECT_STREQ("\x1B$B!#\x1B(B", makeUTF8CString(testEncodeUnencodable("ISO-2022-JP"_s, { 0xFF61 }, entities)).legacyCStringPointer());
    EXPECT_STREQ("\x1B$B!,\x1B(B", makeUTF8CString(testEncodeUnencodable("ISO-2022-JP"_s, { 0xFF9F }, entities)).legacyCStringPointer());
    EXPECT_STREQ("\x1B$B!]\x1B(B", makeUTF8CString(testEncodeUnencodable("ISO-2022-JP"_s, { 0x2212 }, entities)).legacyCStringPointer());
    EXPECT_STREQ("&#65533;", makeUTF8CString(testEncodeUnencodable("ISO-2022-JP"_s, { 0x0E }, entities)).legacyCStringPointer());
    EXPECT_STREQ("%26%2365533%3B", makeUTF8CString(testEncodeUnencodable("ISO-2022-JP"_s, { 0x0E }, urlEncodedEntities)).legacyCStringPointer());
    EXPECT_STREQ("\x1B$B0!\x1B(B&#65533;", makeUTF8CString(testEncodeUnencodable("ISO-2022-JP"_s, { 0x4E9C, 0x1B }, entities)).legacyCStringPointer());
    EXPECT_STREQ("\x1B$B0!\x1B(B&#256;", makeUTF8CString(testEncodeUnencodable("ISO-2022-JP"_s, { 0x4E9C, 0x0100 }, entities)).legacyCStringPointer());
    EXPECT_STREQ("\x1B(J\\&#256;\x1B(B", makeUTF8CString(testEncodeUnencodable("ISO-2022-JP"_s, { 0xA5, 0x0100 }, entities)).legacyCStringPointer());
    EXPECT_STREQ("&#55296;", makeUTF8CString(testEncodeUnencodable("ISO-2022-JP"_s, { 0xD800 }, entities)).legacyCStringPointer());
    EXPECT_STREQ("%26%2355296%3B", makeUTF8CString(testEncodeUnencodable("ISO-2022-JP"_s, { 0xD800 }, urlEncodedEntities)).legacyCStringPointer());
    EXPECT_STREQ("\x1B$B0!\x1B(B&#56320;", makeUTF8CString(testEncodeUnencodable("ISO-2022-JP"_s, { 0x4E9C, 0xDC00 }, entities)).legacyCStringPointer());
    EXPECT_STREQ("aaaaaaaa&#65533;bbbbbbbb", makeUTF8CString(testEncodeUnencodable("ISO-2022-JP"_s, { 'a', 'a', 'a', 'a', 'a', 'a', 'a', 'a', 0x1B, 'b', 'b', 'b', 'b', 'b', 'b', 'b', 'b' }, entities)).legacyCStringPointer());
}

// The encoder writes its bytes in chunks, so a run of escape sequences and URL encoded entities that is longer than
// one chunk, from each offset within the first 40 bytes, comes out whole.
TEST(TextCodec, ISO2022JPEncodeLongRunsOfEscapesAndEntities)
{
    for (unsigned leading = 0; leading < 40; ++leading) {
        Vector<char16_t> characters;
        StringBuilder expected;
        for (unsigned i = 0; i < leading; ++i) {
            characters.append('a');
            expected.append('a');
        }
        for (unsigned i = 0; i < 40; ++i) {
            characters.append(0x4E9C);
            characters.append(0xD83D);
            characters.append(0xDE00);
            expected.append("\x1B$B0!\x1B(B%26%23128512%3B"_s);
        }
        auto bytes = PAL::TextEncoding { "ISO-2022-JP"_s }.encode(characters.span(), PAL::UnencodableHandling::URLEncodedEntities, PAL::NFCNormalize::No);
        EXPECT_EQ(expected.toString(), String(byteCast<Latin1Character>(bytes.span()))) << "leading " << leading;
    }
}

// A code point whose only Big5 pointers are below 5024 is unencodable, as is a lone surrogate.
TEST(TextCodec, Big5EncodeUnencodable)
{
    EXPECT_EQ(decodeHexTestBytes("A4 40"), testEncodeBytes("Big5"_s, { 0x4E00 }));
    EXPECT_STREQ("&#202;", testEncodeUnencodable("Big5"_s, { 0xCA }, PAL::UnencodableHandling::Entities).ascii().data());
    EXPECT_STREQ("&#160359;", testEncodeUnencodable("Big5"_s, { 0xD85C, 0xDE67 }, PAL::UnencodableHandling::Entities).ascii().data());
    EXPECT_STREQ("&#55296;", testEncodeUnencodable("Big5"_s, { 0xD800 }, PAL::UnencodableHandling::Entities).ascii().data());
    EXPECT_STREQ("%26%2355296%3B", testEncodeUnencodable("Big5"_s, { 0xD800 }, PAL::UnencodableHandling::URLEncodedEntities).ascii().data());
}

// Decodes the input in one call that flushes and stops on an error, and expects the error.
static const char* testDecodeStoppingOnErrorWithFlush(ASCIILiteral encodingName, const char* input)
{
    auto codec = newTextCodec(PAL::TextEncoding { encodingName });
    auto vector = decodeHexTestBytes(input);
    bool sawError = false;
    auto result = codec->decode(vector.span(), true, true, sawError);
    EXPECT_TRUE(sawError);
    return escapeNonASCIIPrintableCharacters(result);
}

TEST(TextCodec, GB18030Decode)
{
    EXPECT_STREQ("a{20AC}{3000}{3000}", testDecode("gb18030"_s, { "61 80 A1 A1 A3 A0" }));
    EXPECT_STREQ("a{20AC}{3000}", testDecode("GBK"_s, { "61 80 A1 A1" }));
    EXPECT_STREQ("{3000}", testDecode("gb18030"_s, { "A1", "A1" }));

    // Four-byte sequences, by the ranges.
    EXPECT_STREQ("{80}", testDecode("gb18030"_s, { "81 30 81 30" }));
    EXPECT_STREQ("{80}", testDecode("gb18030"_s, { "81", "30", "", "81", "30" }));
    EXPECT_STREQ("{80}", testDecode("GBK"_s, { "81 30", "81 30" }));
    EXPECT_STREQ("{FFFF}", testDecode("gb18030"_s, { "84 31 A4 39" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("gb18030"_s, { "84 31 A5 30" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("gb18030"_s, { "8F 39 FE 39" }));
    EXPECT_STREQ("{10000}", testDecode("gb18030"_s, { "90 30 81 30" }));
    EXPECT_STREQ("{10FFFF}", testDecode("gb18030"_s, { "E3 32 9A 35" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("gb18030"_s, { "E3 32 9A 36" }));
    EXPECT_STREQ("{E7C7}", testDecode("gb18030"_s, { "81 35 F4 37" }));

    // A sequence that fails after its second or third byte, whose held bytes are parsed again.
    EXPECT_STREQ("{FFFD}0{4E04} ERROR", testDecode("gb18030"_s, { "81 30 81 41" }));
    EXPECT_STREQ("{FFFD}0{4E04} ERROR", testDecode("gb18030"_s, { "81 30 81", "41" }));
    EXPECT_STREQ("{FFFD}0{FFFD}! ERROR", testDecode("gb18030"_s, { "81 30 81 21" }));
    EXPECT_STREQ("{FFFD}0! ERROR", testDecode("gb18030"_s, { "81 30 21" }));
    EXPECT_STREQ("{FFFD}0{3000} ERROR", testDecode("gb18030"_s, { "81 30", "A1 A1" }));
    EXPECT_STREQ("{FFFD}: ERROR", testDecode("gb18030"_s, { "81 3A" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("gb18030"_s, { "FF" }));

    // Held bytes at a flush give one U+FFFD.
    EXPECT_STREQ("{FFFD} ERROR", testDecode("gb18030"_s, { "81" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("gb18030"_s, { "81 30" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("gb18030"_s, { "81 30 81" }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("gb18030"_s, { "81 30 81", "" }));
    EXPECT_STREQ("a{FFFD} ERROR", testDecode("GBK"_s, { "61 81 30" }));

    // The errors of a re-parse do not stop the decoder; the next error does, dropping a byte given back.
    EXPECT_STREQ("{FFFD}0{4E04}{FFFD}", testDecodeStoppingOnErrorWithFlush("gb18030"_s, "81 30 81 41 FF 61"));
    EXPECT_STREQ("a{FFFD}", testDecodeStoppingOnErrorWithFlush("gb18030"_s, "61 FF 62"));
    EXPECT_STREQ("{FFFD}", testDecodeStoppingOnErrorWithFlush("gb18030"_s, "81 3A 62"));
    EXPECT_STREQ("{FFFD}", testDecodeStoppingOnErrorWithFlush("gb18030"_s, "84 31 A5 30 61"));
}

TEST(TextCodec, GB18030Encode)
{
    EXPECT_EQ(decodeHexTestBytes("61 A2 E3 A1 A1 81 40"), testEncodeBytes("gb18030"_s, { 'a', 0x20AC, 0x3000, 0x4E02 }));
    EXPECT_EQ(decodeHexTestBytes("61 80 A1 A1 81 40"), testEncodeBytes("GBK"_s, { 'a', 0x20AC, 0x3000, 0x4E02 }));
    std::array<Latin1Character, 2> latin1 { 0x80, 0xA4 };
    EXPECT_EQ(decodeHexTestBytes("81 30 81 30 A1 E8"), PAL::TextEncoding { "gb18030"_s }.encode(std::span<const Latin1Character> { latin1 }, PAL::UnencodableHandling::Entities, PAL::NFCNormalize::No));

    // The asymmetric code points take their two bytes from the low 16 bits of the code point.
    for (auto name : { "gb18030"_s, "GBK"_s }) {
        EXPECT_EQ(decodeHexTestBytes("A6 D9 FE 59"), testEncodeBytes(name, { 0xE78D, 0xE81E }));
        EXPECT_EQ(decodeHexTestBytes("A6 D9"), testEncodeBytes(name, { 0xD839, 0xDF8D }));
    }

    // Four-byte sequences, by the ranges, a lone surrogate among them.
    EXPECT_EQ(decodeHexTestBytes("81 30 81 30"), testEncodeBytes("gb18030"_s, { 0x80 }));
    EXPECT_EQ(decodeHexTestBytes("81 35 F4 37"), testEncodeBytes("gb18030"_s, { 0xE7C7 }));
    EXPECT_EQ(decodeHexTestBytes("83 36 C7 39"), testEncodeBytes("gb18030"_s, { 0xD800 }));
    EXPECT_EQ(decodeHexTestBytes("90 30 81 30"), testEncodeBytes("gb18030"_s, { 0xD800, 0xDC00 }));
    EXPECT_EQ(decodeHexTestBytes("94 36 DA 33"), testEncodeBytes("gb18030"_s, { 0xD839, 0xDDE5 }));
    EXPECT_EQ(decodeHexTestBytes("E3 32 9A 35"), testEncodeBytes("gb18030"_s, { 0xDBFF, 0xDFFF }));

    // U+E5E5 is unencodable, and GBK has no four-byte sequences.
    for (auto name : { "gb18030"_s, "GBK"_s }) {
        EXPECT_STREQ("a&#58853;b", testEncodeUnencodable(name, { 'a', 0xE5E5, 'b' }, PAL::UnencodableHandling::Entities).ascii().data());
        EXPECT_STREQ("%26%2358853%3B", testEncodeUnencodable(name, { 0xE5E5 }, PAL::UnencodableHandling::URLEncodedEntities).ascii().data());
    }
    EXPECT_STREQ("&#128;&#59335;&#55296;", testEncodeUnencodable("GBK"_s, { 0x80, 0xE7C7, 0xD800 }, PAL::UnencodableHandling::Entities).ascii().data());
    EXPECT_STREQ("&#124389;", testEncodeUnencodable("GBK"_s, { 0xD839, 0xDDE5 }, PAL::UnencodableHandling::Entities).ascii().data());
    EXPECT_STREQ("%26%231114111%3B", testEncodeUnencodable("GBK"_s, { 0xDBFF, 0xDFFF }, PAL::UnencodableHandling::URLEncodedEntities).ascii().data());
}

// The replacement codec decodes to one U+FFFD on its first call, then to the empty string, which is
// not null; each call reports an error.
TEST(TextCodec, ReplacementDecodeOverSeveralCalls)
{
    auto codec = newTextCodec(PAL::TextEncoding { "replacement"_s });
    Vector<uint8_t> bytes { 'a', 'b', 'c' };
    for (unsigned call = 0; call < 4; ++call) {
        bool sawError = false;
        String decoded = codec->decode(bytes.span(), call == 3, false, sawError);
        EXPECT_TRUE(sawError) << call;
        EXPECT_FALSE(decoded.isNull()) << call;
        if (!call) {
            EXPECT_FALSE(decoded.is8Bit());
            EXPECT_EQ(1u, decoded.length());
            EXPECT_EQ(0xFFFDu, decoded[0]);
        } else
            EXPECT_TRUE(decoded.isEmpty()) << call;
    }
}

// windows-1252 gives each of 0x80-0x9F a character of its own, five of them the C1 control with the byte's value.
TEST(TextCodec, Windows1252C1Range)
{
    static constexpr std::array<char16_t, 32> characters {
        0x20AC, 0x0081, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008D, 0x017D, 0x008F,
        0x0090, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x009D, 0x017E, 0x0178
    };
    for (size_t i = 0; i < characters.size(); ++i) {
        uint8_t byte = 0x80 + i;
        String decoded = testDecodeWhole("windows-1252"_s, std::span<const uint8_t> { &byte, 1 });
        ASSERT_EQ(1u, decoded.length()) << i;
        EXPECT_EQ(characters[i], decoded[0]) << i;
        Vector<uint8_t> encoded = PAL::TextEncoding { "windows-1252"_s }.encode(decoded, PAL::UnencodableHandling::Entities, PAL::NFCNormalize::No);
        ASSERT_EQ(1u, encoded.size()) << i;
        EXPECT_EQ(byte, encoded[0]) << i;
    }
}

// x-user-defined decodes 0x80-0xFF to U+F780-U+F7FF and encodes only those and ASCII.
TEST(TextCodec, UserDefinedDecodeAndEncode)
{
    Vector<uint8_t> bytes;
    for (unsigned byte = 0; byte < 256; ++byte)
        bytes.append(byte);
    String decoded = testDecodeWhole("x-user-defined"_s, bytes.span());
    ASSERT_EQ(256u, decoded.length());
    for (unsigned byte = 0; byte < 256; ++byte)
        EXPECT_EQ(byte < 0x80 ? byte : 0xF700 + byte, decoded[byte]) << byte;

    EXPECT_EQ(bytes, PAL::TextEncoding { "x-user-defined"_s }.encode(decoded, PAL::UnencodableHandling::Entities, PAL::NFCNormalize::No));
    EXPECT_EQ((Vector<uint8_t> { 'a', '&', '#', '1', '2', '8', ';' }), testEncodeBytes("x-user-defined"_s, { 'a', 0x80 }));
}

// The single-byte encodings encode the character of each byte they decode to as that byte or, where several bytes have it, an earlier one.
TEST(TextCodec, SingleByteDecodeAndEncodeBack)
{
    for (auto name : { "ISO-8859-3"_s, "ISO-8859-6"_s, "ISO-8859-7"_s, "ISO-8859-8"_s, "windows-874"_s, "windows-1253"_s, "windows-1255"_s, "windows-1257"_s, "IBM866"_s, "KOI8-U"_s }) {
        for (unsigned byte = 0x80; byte < 0x100; ++byte) {
            auto codec = newTextCodec(PAL::TextEncoding { name });
            uint8_t value = byte;
            bool sawError = false;
            String decoded = codec->decode(std::span<const uint8_t> { &value, 1 }, true, false, sawError);
            if (sawError)
                continue;
            ASSERT_EQ(1u, decoded.length()) << name.characters() << " " << byte;
            Vector<uint8_t> encoded = PAL::TextEncoding { name }.encode(decoded, PAL::UnencodableHandling::Entities, PAL::NFCNormalize::No);
            ASSERT_EQ(1u, encoded.size()) << name.characters() << " " << byte;
            String again = testDecodeWhole(name, encoded.span());
            EXPECT_TRUE(again == decoded) << name.characters() << " " << byte;
        }
    }
}

TEST(TextCodec, UTF16Encode)
{
    static constexpr std::array<Latin1Character, 2> latin1 { 'a', 0xE9 };
    EXPECT_EQ((Vector<uint8_t> { 'a', 0, 0xE9, 0 }), PAL::TextEncoding { "UTF-16LE"_s }.encode(StringView { std::span<const Latin1Character> { latin1 } }, PAL::UnencodableHandling::Entities, PAL::NFCNormalize::No));
    EXPECT_EQ((Vector<uint8_t> { 0, 'a', 0, 0xE9 }), PAL::TextEncoding { "UTF-16BE"_s }.encode(StringView { std::span<const Latin1Character> { latin1 } }, PAL::UnencodableHandling::Entities, PAL::NFCNormalize::No));
    EXPECT_EQ((Vector<uint8_t> { 0xAC, 0x20, 0x00, 0xD8 }), testEncodeBytes("UTF-16LE"_s, { 0x20AC, 0xD800 }));
    EXPECT_EQ((Vector<uint8_t> { 0x20, 0xAC, 0xD8, 0x00 }), testEncodeBytes("UTF-16BE"_s, { 0x20AC, 0xD800 }));
}

TEST(TextCodec, EUCKRDecodeAndEncode)
{
    EXPECT_STREQ("{AC00}a", testDecode("EUC-KR"_s, { "b0a1 61" }));
    EXPECT_EQ((Vector<uint8_t> { 0xB0, 0xA1, 'a' }), testEncodeBytes("EUC-KR"_s, { 0xAC00, 'a' }));
    EXPECT_STREQ("{FFFD} ERROR", testDecode("EUC-KR"_s, { "ff" }));
}

// An ASCII run of 15, 16 or 17 units, then a character the encoding has, in 8-bit and 16-bit strings, at an even and an odd offset from the start of
// the buffer, encodes and decodes back to itself.
TEST(TextCodec, EncodeASCIIRunThenNonASCII)
{
    struct Encoding {
        ASCIILiteral name;
        char16_t wideCharacter;
    };
    static constexpr std::array encodings { Encoding { "windows-1253"_s, 0x03B1 }, Encoding { "EUC-JP"_s, 0x3042 }, Encoding { "Shift_JIS"_s, 0x3042 }, Encoding { "ISO-2022-JP"_s, 0x3042 }, Encoding { "EUC-KR"_s, 0xAC00 }, Encoding { "Big5"_s, 0x4E00 }, Encoding { "GBK"_s, 0x4E00 }, Encoding { "gb18030"_s, 0x4E00 } };
    for (auto [name, wideCharacter] : encodings) {
        for (size_t run : { 15u, 16u, 17u }) {
            for (bool wide : { false, true }) {
                // The first unit is skipped by the substring, so the encoder reads at an offset it cannot align.
                Vector<char16_t> units;
                units.append('z');
                for (size_t i = 0; i < run; ++i)
                    units.append(static_cast<char16_t>('a' + i % 26));
                units.append(wide ? wideCharacter : static_cast<char16_t>(0xA7));
                if (!wide) {
                    Vector<Latin1Character> latin1;
                    for (auto unit : units)
                        latin1.append(static_cast<Latin1Character>(unit));
                    StringView whole { latin1.span() };
                    ASSERT_TRUE(whole.is8Bit());
                    for (auto view : { whole, whole.substring(1) }) {
                        Vector<uint8_t> encoded = PAL::TextEncoding { name }.encode(view, PAL::UnencodableHandling::Entities, PAL::NFCNormalize::No);
                        EXPECT_TRUE(testDecodeWhole(name, encoded.span()) == view.toString()) << name.characters() << " " << run << " 8-bit";
                    }
                } else {
                    StringView whole { units.span() };
                    ASSERT_FALSE(whole.is8Bit());
                    for (auto view : { whole, whole.substring(1) }) {
                        Vector<uint8_t> encoded = PAL::TextEncoding { name }.encode(view, PAL::UnencodableHandling::Entities, PAL::NFCNormalize::No);
                        EXPECT_TRUE(testDecodeWhole(name, encoded.span()) == view.toString()) << name.characters() << " " << run << " 16-bit";
                    }
                }
            }
        }
    }
}

// Bytes that decode to themselves, 32 and more of them, read from an odd address.
TEST(TextCodec, Windows1252DecodeFromOddOffset)
{
    Vector<uint8_t> bytes { '!' };
    for (size_t i = 0; i < 70; ++i)
        bytes.append(static_cast<uint8_t>(i % 5 ? 'a' + i % 26 : 0xA0 + i));
    bytes.append(0x80);
    for (size_t i = 0; i < 40; ++i)
        bytes.append('q');
    String decoded = testDecodeWhole("windows-1252"_s, bytes.span().subspan(1));
    ASSERT_EQ(bytes.size() - 1, decoded.length());
    for (size_t i = 1; i < bytes.size(); ++i)
        EXPECT_EQ(bytes[i] == 0x80 ? 0x20AC : bytes[i], decoded[i - 1]) << i;
}

}
