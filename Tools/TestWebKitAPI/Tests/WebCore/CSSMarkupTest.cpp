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

#include "config.h"

#include "TestPlatformStrategies.h"
#include <JavaScriptCore/InitializeThreading.h>
#include <WebCore/CSSMarkup.h>
#include <WebCore/DocumentInlines.h>
#include <WebCore/HTMLDocument.h>
#include <WebCore/HTMLDocumentParser.h>
#include <WebCore/ProcessWarming.h>
#include <WebCore/Settings.h>
#include <WebCore/WebCoreJITOperations.h>
#include <wtf/MainThread.h>
#include <wtf/URL.h>
#include <wtf/text/MakeString.h>
#include <wtf/text/StringBuilder.h>

#if PLATFORM(COCOA)
extern "C" bool testSwiftDelegateBoxLastUseLifetime();
#endif

namespace TestWebKitAPI {

TEST(CSSMarkup, SerializeIdentifierOverlappingShrunkStringBuilder)
{
    // Point a StringView into a StringBuilder's live buffer capacity after shrink().
    // Before eliminating the inout StringBuilder + Span aliasing across Swift, appending
    // escape backslashes overwrote the unread tail of the StringView in place.
    StringBuilder builder;
    builder.reserveCapacity(64);
    builder.append("prefix:a!b!c!d"_s);
    StringView overlapping = StringView { builder }.substring(7);
    builder.shrink(7);

    WebCore::serializeIdentifier(builder, overlapping);
    EXPECT_EQ(builder.toString(), "prefix:a\\!b\\!c\\!d"_s);
}

TEST(CSSMarkup, SerializeIdentifierOverlappingShrunkStringBuilderNoEscape)
{
    StringBuilder builder;
    builder.reserveCapacity(64);
    builder.append("prefix:ident123"_s);
    StringView overlapping = StringView { builder }.substring(7);
    builder.shrink(7);

    WebCore::serializeIdentifier(builder, overlapping);
    EXPECT_EQ(builder.toString(), "prefix:ident123"_s);
}

TEST(CSSMarkup, SerializeIdentifierOverlappingShrunkStringBuilderUTF16)
{
    StringBuilder builder;
    builder.reserveCapacity(64);
    builder.append("prefix:"_s);
    builder.append(char16_t { 0x00E9 });
    builder.append("!x"_s);
    StringView overlapping = StringView { builder }.substring(7);
    builder.shrink(7);

    WebCore::serializeIdentifier(builder, overlapping);
    String expected = makeString("prefix:"_s, char16_t { 0x00E9 }, "\\!x"_s);
    EXPECT_EQ(builder.toString(), expected);
}

TEST(HTMLDocumentParserDeathTest, CharacterTokenUnitAndSubstringOutOfBoundsTrap)
{
    WTF::initializeMainThread();
    JSC::initialize();
    WebCore::populateJITOperations();
    ensureTestPlatformStrategiesInstalled();
    WebCore::ProcessWarming::initializeNames();

    auto settings = WebCore::Settings::create(nullptr);
    auto document = WebCore::HTMLDocument::create(nullptr, settings, aboutBlankURL());
    auto openResult = document->open();
    EXPECT_FALSE(openResult.hasException());
    RefPtr parser = document->parser();
    ASSERT_TRUE(parser);
    auto* htmlParser = parser->asHTMLDocumentParser();
    ASSERT_TRUE(htmlParser);
    EXPECT_EQ(htmlParser->characterTokenLength(), 0u);
    EXPECT_DEATH_IF_SUPPORTED(htmlParser->characterTokenUnit(0), "");
    EXPECT_DEATH_IF_SUPPORTED(htmlParser->characterTokenSubstring(1, 1, true), "");
    document->close();
}

#if PLATFORM(COCOA)
TEST(SwiftDelegateBox, LoadDelegateExtendsOwnerLifetimeAcrossLastUse)
{
    WTF::initializeMainThread();
    ASSERT_TRUE(isMainThread());
    EXPECT_TRUE(testSwiftDelegateBoxLastUseLifetime());
}
#endif

} // namespace TestWebKitAPI
