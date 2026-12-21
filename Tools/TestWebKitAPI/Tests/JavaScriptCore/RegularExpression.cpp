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
#include <JavaScriptCore/InitializeThreading.h>
#include <JavaScriptCore/JSStringRefCPP.h>
#include <JavaScriptCore/JavaScript.h>
#include <JavaScriptCore/RegularExpression.h>
#include <JavaScriptCore/YarrErrorCode.h>
#include <JavaScriptCore/YarrFlags.h>

namespace TestWebKitAPI {

using JSC::Yarr::RegularExpression;

TEST(JavaScriptCore_RegularExpression, DuplicateNamedCaptureGroupSimple)
{
    JSC::initialize();

    RegularExpression re("(?<a>x)|(?<a>y)"_s, { JSC::Yarr::Flags::UnicodeSets });
    EXPECT_TRUE(re.isValid());

    int matchLength = 0;
    EXPECT_EQ(0, re.match("x"_s, 0, &matchLength));
    EXPECT_EQ(1, matchLength);

    EXPECT_EQ(0, re.match("y"_s, 0, &matchLength));
    EXPECT_EQ(1, matchLength);
}

TEST(JavaScriptCore_RegularExpression, DuplicateNamedCaptureGroupMultiple)
{
    JSC::initialize();

    RegularExpression re("(?<a>x)|(?<a>y)|(?<b>x)|(?<b>y)|(?<c>x)|(?<c>y)"_s, { JSC::Yarr::Flags::UnicodeSets });
    EXPECT_TRUE(re.isValid());

    int matchLength = 0;
    EXPECT_EQ(0, re.match("x"_s, 0, &matchLength));
    EXPECT_EQ(1, matchLength);

    EXPECT_EQ(0, re.match("y"_s, 0, &matchLength));
    EXPECT_EQ(1, matchLength);
}

TEST(JavaScriptCore_RegularExpression, DuplicateNamedCaptureGroupNoMatch)
{
    JSC::initialize();

    RegularExpression re("(?<a>x)|(?<a>y)"_s, { JSC::Yarr::Flags::UnicodeSets });
    EXPECT_TRUE(re.isValid());

    int matchLength = 0;
    EXPECT_EQ(-1, re.match("z"_s, 0, &matchLength));
}

TEST(JavaScriptCore_RegularExpression, DuplicateNamedCaptureGroupSearchRev)
{
    JSC::initialize();

    RegularExpression re("(?<a>x)|(?<a>y)"_s, { JSC::Yarr::Flags::UnicodeSets });
    EXPECT_TRUE(re.isValid());

    EXPECT_EQ(3, re.searchRev("abxyz"_s));
    EXPECT_EQ(1, re.matchedLength());
}

// What `input.match(new RegExp(pattern))` gives through the C API, as each element's characters, a null String for
// undefined; nullopt when the pattern is invalid or there is no match.
static std::optional<Vector<String>> javaScriptMatch(JSGlobalContextRef context, const String& pattern, const String& input)
{
    JSValueRef exception = nullptr;
    JSValueRef patternValue = JSValueMakeString(context, createJSString(pattern).get());
    JSObjectRef regexp = JSObjectMakeRegExp(context, 1, &patternValue, &exception);
    if (!regexp || exception)
        return std::nullopt;
    JSValueRef inputValue = JSValueMakeString(context, createJSString(input).get());
    JSObjectRef inputObject = JSValueToObject(context, inputValue, nullptr);
    JSObjectRef match = JSValueToObject(context, JSObjectGetProperty(context, inputObject, createJSString("match"_s).get(), nullptr), nullptr);
    JSValueRef regexpValue = regexp;
    JSValueRef result = JSObjectCallAsFunction(context, match, inputObject, 1, &regexpValue, nullptr);
    if (!result || !JSValueIsArray(context, result))
        return std::nullopt;
    JSObjectRef array = JSValueToObject(context, result, nullptr);
    size_t length = JSValueToNumber(context, JSObjectGetProperty(context, array, createJSString("length"_s).get(), nullptr), nullptr);
    Vector<String> elements;
    for (size_t i = 0; i < length; ++i) {
        JSValueRef element = JSObjectGetPropertyAtIndex(context, array, i, nullptr);
        if (JSValueIsUndefined(context, element)) {
            elements.constructAndAppend();
            continue;
        }
        RefPtr string = adoptRef(JSValueToStringCopy(context, element, nullptr));
        elements.append(string->string());
    }
    return elements;
}

TEST(JavaScriptCore_RegularExpression, MatchWithSubpatternsAgreesWithJavaScriptMatch)
{
    JSC::initialize();
    JSGlobalContextRef context = JSGlobalContextCreate(nullptr);

    const char16_t loneLead[] = { 'a', 0xD800, 'b' };
    const char16_t loneTrail[] = { 0xDC00, 'x' };
    const char16_t pair[] = { 'x', 0xD83D, 0xDE00, 'y' };
    Vector<String> inputs { String(), emptyString(), "a"_str, "ab"_str, "abc"_str, "http://example.com/path?query=1#fragment"_str,
        "abcdefghijklmnop"_str, String::fromUTF8("caf\xC3\xA9/\xE2\x82\xAC"), String(std::span<const char16_t> { loneLead }), String(std::span<const char16_t> { loneTrail }), String(std::span<const char16_t> { pair }) };
    Vector<String> patterns { emptyString(), "a"_str, "(a)|(b)"_str, "(x)?a"_str, "(a?)(z?)"_str, "^$"_str, ".*"_str,
        "(a)(b)(c)(d)(e)(f)(g)(h)(i)(j)(k)"_str, "^(https?)://([^/]+)(/[^?#]*)?(\\?[^#]*)?(#.*)?$"_str, "(?<name>b)"_str, "(?<=a)b"_str,
        "(a)\\1"_str, "[\\uD800-\\uDBFF]"_str, "([\\uD800-\\uDFFF])"_str, "(.)"_str, "\\u00e9|\\u20ac"_str, "\\k"_str, "]"_str, "{"_str, "null"_str,
        "("_str, "["_str, "a**"_str, "(?<a>x)(?<a>y)"_str, "\\"_str };

    for (auto& pattern : patterns) {
        auto regularExpression = RegularExpression::withPattern(pattern);
        for (auto& input : inputs) {
            auto expected = javaScriptMatch(context, pattern, input);
            auto actual = regularExpression.matchWithSubpatterns(input);
            if (!expected) {
                EXPECT_TRUE(actual.isEmpty()) << makeUTF8CString(pattern).toStdString();
                continue;
            }
            EXPECT_TRUE(regularExpression.isValid()) << makeUTF8CString(pattern).toStdString();
            ASSERT_EQ(actual.size(), expected->size()) << makeUTF8CString(pattern).toStdString();
            for (size_t i = 0; i < actual.size(); ++i) {
                EXPECT_EQ(actual[i].isNull(), (*expected)[i].isNull()) << makeUTF8CString(pattern).toStdString() << " " << i;
                EXPECT_EQ(actual[i], (*expected)[i]) << makeUTF8CString(pattern).toStdString() << " " << i;
            }
        }
        // An invalid pattern is one the JavaScript constructor refuses.
        JSValueRef exception = nullptr;
        JSValueRef patternValue = JSValueMakeString(context, createJSString(pattern).get());
        JSObjectMakeRegExp(context, 1, &patternValue, &exception);
        EXPECT_EQ(regularExpression.isValid(), !exception) << makeUTF8CString(pattern).toStdString();
    }

    JSGlobalContextRelease(context);
}


TEST(JSC_SwiftBoundarySafety, PurifyNaNAndEmptyValue)
{
    JSC::initialize();
    EXPECT_TRUE(JSC::verifyJSCSwiftBoundaryPurifyNaNAndEmptyForTesting());
    EXPECT_FALSE(JSC::Yarr::hasError(JSC::Yarr::ErrorCode::NoError));
    EXPECT_TRUE(JSC::Yarr::hasError(JSC::Yarr::ErrorCode::PatternTooLarge));
}

TEST(JSC_SwiftBoundarySafetyDeathTest, YarrErrorCodeAndBigIntBarrettBoundsTrap)
{
    ::testing::FLAGS_gtest_death_test_style = "threadsafe";
    EXPECT_DEATH_IF_SUPPORTED({
        JSC::initialize();
        UNUSED_PARAM(JSC::Yarr::errorMessage(static_cast<JSC::Yarr::ErrorCode>(255)));
    }, "");
    EXPECT_DEATH_IF_SUPPORTED({
        JSC::initialize();
        JSC::triggerJSBigIntCachedModOutOfRangeForTesting();
    }, "");
}

} // namespace TestWebKitAPI
