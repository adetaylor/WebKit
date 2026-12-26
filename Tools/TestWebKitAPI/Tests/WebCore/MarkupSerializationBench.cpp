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

#include "Helpers/Test.h"
#include "TestPageHarness.h"
#include "TestPlatformStrategies.h"
#include <JavaScriptCore/InitializeThreading.h>
#include <WebCore/Comment.h>
#include <WebCore/ContainerNode.h>
#include <WebCore/DocumentFragment.h>
#include <WebCore/DocumentInlines.h>
#include <WebCore/DocumentParser.h>
#include <WebCore/DocumentType.h>
#include <WebCore/Element.h>
#include <WebCore/ElementInlines.h>
#include <WebCore/HTMLBodyElement.h>
#include <WebCore/HTMLDocument.h>
#include <WebCore/HTMLNames.h>
#include <WebCore/NodeInlines.h>
#include <WebCore/ProcessWarming.h>
#include <WebCore/ScriptWrappableInlines.h>
#include <WebCore/Settings.h>
#include <WebCore/SimpleRange.h>
#include <WebCore/Text.h>
#include <WebCore/WebCoreJITOperations.h>
#include <WebCore/XMLDocument.h>
#include <WebCore/XPathExpression.h>
#include <WebCore/XPathNSResolver.h>
#include <WebCore/XPathResult.h>
#include <WebCore/XSLTProcessor.h>
#include <WebCore/markup.h>
#include <cstdio>
#include <cstdlib>
#include <functional>
#include <iomanip>
#include <mutex>
#include <wtf/MonotonicTime.h>
#include <wtf/NeverDestroyed.h>
#include <wtf/text/StringBuilder.h>
#include <wtf/text/WTFString.h>

// Speed of markup serialization, the XPath engine and the XML fragment parser, one TEST per shape, through their
// exported entry points: Element::innerHTML, outerHTML and setInnerHTML, serializeFragment (which XMLSerializer
// calls with SerializationSyntax::XML, and which the shapes of that name call so), createFragmentFromMarkup,
// serializePreservingVisualAppearance, Document::createExpression, XPathExpression::evaluate and
// DocumentFragment::parseXML. XMLSerializer and DOMParser are not exported at the base. XSLTProcessor is, through
// importStylesheet, setParameter, removeParameter, transformToFragment and transformToDocument, and the three XSLT
// shapes call those.
//
// By default each TEST runs its shape once and checks the checksum of the outputs. With WEBKIT_RUN_BENCHMARKS=1 in the
// environment it then repeats the shape's pass a fixed number of times and prints
// "<Name>: <ms> ms <MB/s> MB/s checksum=<hex>". With WEBKIT_BENCH_SETUP_ONLY=1 as well it returns before the timed
// passes and prints nothing. Nothing asserts on time.
//
// A recorded checksum of 0 means the value has not been recorded on the C++ arm yet: the TEST prints the value its pass
// produced and does not compare.

namespace TestWebKitAPI {

using namespace WebCore;

namespace {

class Generator {
public:
    explicit Generator(uint32_t seed)
        : m_state(seed)
    {
    }

    unsigned below(unsigned n)
    {
        m_state = m_state * 1664525u + 1013904223u;
        return (m_state >> 8) % n;
    }

private:
    uint32_t m_state;
};

struct Checksum {
    uint64_t value { 1469598103934665603ull };

    void add(uint64_t word)
    {
        for (unsigned i = 0; i < 8; ++i) {
            value ^= (word >> (8 * i)) & 0xff;
            value *= 1099511628211ull;
        }
    }

    void add(const String& string)
    {
        add(string.length());
        add(static_cast<uint64_t>(string.is8Bit()));
        for (unsigned i = 0; i < string.length(); ++i) {
            char16_t character = string[i];
            value ^= character & 0xff;
            value *= 1099511628211ull;
            value ^= character >> 8;
            value *= 1099511628211ull;
        }
    }
};

static volatile uint64_t sink;

static size_t byteLength(const String& string)
{
    return string.length() * (string.is8Bit() ? 1 : 2);
}

static bool environmentFlag(const char* name)
{
    auto* value = getenv(name);
    return value && *value && StringView::fromLatin1(value) != "0"_s;
}

static void initializeOnce()
{
    static std::once_flag once;
    std::call_once(once, [] {
        JSC::initialize();
        WebCore::populateJITOperations();
        ensureTestPlatformStrategiesInstalled();
        ProcessWarming::initializeNames();
    });
}

static Settings& sharedSettings()
{
    static NeverDestroyed<Ref<Settings>> settings = Settings::create(nullptr);
    return settings.get().get();
}

static Ref<HTMLDocument> parseHTMLDocument(const String& source)
{
    auto document = HTMLDocument::create(nullptr, sharedSettings(), aboutBlankURL());
    auto result = document->open();
    EXPECT_FALSE(result.hasException());
    if (RefPtr parser = document->parser())
        parser->appendSynchronously(RefPtr { source.impl() });
    document->close();
    return document;
}

// A shape: a pass that produces the shape's outputs into a checksum (run once, always), and a pass the timed loop
// repeats, which consumes its outputs into a sink and does as little else as it can. bytesPerPass is what MB/s counts.
struct Shape {
    ASCIILiteral name;
    size_t bytesPerPass { 0 };
    unsigned iterations { 0 };
    uint64_t expectedChecksum { 0 };
    std::function<void(Checksum&)> checksumPass;
    std::function<void()> timedPass;
};

static void runShape(const Shape& shape)
{
    Checksum checksum;
    shape.checksumPass(checksum);
    if (shape.expectedChecksum)
        EXPECT_EQ(checksum.value, shape.expectedChecksum) << shape.name.characters() << " checksum=" << std::hex << std::setfill('0') << std::setw(16) << checksum.value;
    else
        SAFE_PRINTF("%s: checksum not recorded, pass produced %016llx\n", shape.name, static_cast<unsigned long long>(checksum.value));

    if (!environmentFlag("WEBKIT_RUN_BENCHMARKS") || environmentFlag("WEBKIT_BENCH_SETUP_ONLY"))
        return;

    // One warm-up pass, so first-use caches are not charged to the timed loop.
    shape.timedPass();
    auto start = MonotonicTime::now();
    for (unsigned i = 0; i < shape.iterations; ++i)
        shape.timedPass();
    double seconds = (MonotonicTime::now() - start).seconds();
    SAFE_PRINTF("%s: %.1f ms %.1f MB/s checksum=%016llx\n", shape.name, seconds * 1000, static_cast<double>(shape.bytesPerPass) * shape.iterations / seconds / 1e6, static_cast<unsigned long long>(checksum.value));
    fflush(stdout);
}

// Inputs.

static const ASCIILiteral proseWords[] = { "the"_s, "parser"_s, "reads"_s, "characters"_s, "from"_s, "input"_s, "stream"_s, "and"_s,
    "builds"_s, "nodes"_s, "lorem"_s, "ipsum"_s, "dolor"_s, "sit"_s, "amet"_s, "consectetur"_s, "adipiscing"_s, "elit"_s };

static void appendWord(StringBuilder& builder, Generator& generator)
{
    builder.append(proseWords[generator.below(std::size(proseWords))]);
}

// Text with the characters the serializer escapes: &, <, > and U+00A0 in text, and quotes in attribute values.
static void appendEscapedText(StringBuilder& builder, Generator& generator, unsigned words)
{
    for (unsigned i = 0; i < words; ++i) {
        switch (generator.below(24)) {
        case 0:
            builder.append("&amp;"_s);
            break;
        case 1:
            builder.append("&lt;b&gt;"_s);
            break;
        case 2:
            builder.append("&nbsp;"_s);
            break;
        case 3:
            builder.append("caf"_s);
            builder.append(static_cast<Latin1Character>(0xE9));
            break;
        default:
            appendWord(builder, generator);
            break;
        }
        builder.append(' ');
    }
}

// A body of nested blocks of about targetBytes, 8-bit except for every eighth block, which has CJK text (16-bit
// strings in the DOM), with attributes of every kind and text that needs escaping. One element per roughly 40 bytes.
// Every block has the boolean attribute hidden, which is display: none and so has no renderers; the styled shape, which
// skips what is not rendered, passes false.
static String htmlBody(unsigned targetBytes, uint32_t seed, bool hiddenBlocks = true)
{
    Generator generator(seed);
    StringBuilder builder;
    unsigned counter = 0;
    while (builder.length() < targetBytes) {
        ++counter;
        builder.append("<div class=\"row item-"_s, counter % 97, "\" id=\"r"_s, counter, "\" data-k=\"v &amp; &quot;"_s, counter % 13, "&quot;\""_s, hiddenBlocks ? " hidden>"_s : ">"_s);
        builder.append("<p title='a \"quoted\" title'>"_s);
        appendEscapedText(builder, generator, 3 + generator.below(5));
        if (!(counter % 8)) {
            builder.append(std::span<const char16_t>(u"\u65E5\u672C\u8A9E\u306E\u30C6\u30AD\u30B9\u30C8", 7));
            builder.append(' ');
        }
        builder.append("<a href=\"/p/"_s, counter, "?a=1&amp;b=2\" rel=nofollow>link "_s, counter % 50, "</a>"_s);
        builder.append("<span lang=en>"_s);
        appendWord(builder, generator);
        builder.append("</span><br><img src=\"i"_s, counter % 20, ".png\" alt=\"\"></p>"_s);
        builder.append("<ul><li>"_s);
        appendWord(builder, generator);
        builder.append("</li><li class=x>"_s);
        appendEscapedText(builder, generator, 2);
        builder.append("</li></ul><!-- c"_s, counter, " --></div>\n"_s);
    }
    return builder.toString();
}

static String htmlPage(unsigned targetBytes, uint32_t seed, bool hiddenBlocks = true)
{
    StringBuilder builder;
    builder.append("<!DOCTYPE html><html lang=en><head><title>t</title><meta charset=utf-8></head><body class=page>"_s);
    builder.append(htmlBody(targetBytes, seed, hiddenBlocks));
    builder.append("</body></html>"_s);
    return builder.toString();
}

// Well-formed XML for DocumentFragment::parseXML: namespaces, attributes with entities, CDATA, comments, processing
// instructions and text with the escaped characters.
static String xmlSource(unsigned targetBytes, uint32_t seed)
{
    Generator generator(seed);
    StringBuilder builder;
    builder.append("<root xmlns:x=\"urn:x-bench\" xmlns=\"http://example.com/ns\">"_s);
    unsigned counter = 0;
    while (builder.length() < targetBytes) {
        ++counter;
        builder.append("<item id=\"n"_s, counter, "\" x:kind=\"k"_s, counter % 7, "\" name=\"a &amp; b &lt; &quot;c&quot;\">"_s);
        builder.append("<x:name>"_s);
        for (unsigned i = 0; i < 3 + generator.below(4); ++i) {
            appendWord(builder, generator);
            builder.append(generator.below(6) ? " "_s : " &amp; &lt;&gt; "_s);
        }
        builder.append("</x:name><value n=\""_s, counter, "\">"_s, counter * 7919u % 10007u, "</value>"_s);
        if (!(counter % 5))
            builder.append("<![CDATA[ raw <text> & more ]]>"_s);
        if (!(counter % 7))
            builder.append("<!-- note "_s, counter, " -->"_s);
        if (!(counter % 11))
            builder.append("<?pi data"_s, counter, "?>"_s);
        if (!(counter % 9))
            builder.append("<empty/>"_s);
        builder.append("</item>\n"_s);
    }
    builder.append("</root>"_s);
    return builder.toString();
}

// A page of 10,000 elements for the XPath shapes: 2,000 groups of div, p, span, b and a, with attributes the predicates
// read and numeric text.
static String xpathPage()
{
    StringBuilder builder;
    builder.append("<!DOCTYPE html><html><body>"_s);
    for (unsigned i = 0; i < 2000; ++i) {
        builder.append("<div class=\""_s, i % 3 ? "a"_s : "b"_s, "\" id=\"d"_s, i, "\" data-n=\""_s, i % 17, "\"><p>"_s, proseWords[i % std::size(proseWords)],
            "</p><span>"_s, i, "</span><b>"_s, i % 5, "</b><a href=\"/p/"_s, i, "\">l</a></div>\n"_s);
    }
    builder.append("</body></html>"_s);
    return builder.toString();
}

static void addTree(Checksum& checksum, const ContainerNode& parent)
{
    for (auto* child = parent.firstChild(); child; child = child->nextSibling()) {
        checksum.add(static_cast<uint64_t>(child->nodeType()));
        if (auto* element = dynamicDowncast<Element>(*child)) {
            checksum.add(element->namespaceURI());
            checksum.add(element->prefix());
            checksum.add(element->localName());
            unsigned count = element->hasAttributes() ? element->attributeCount() : 0;
            checksum.add(count);
            for (unsigned i = 0; i < count; ++i) {
                auto& attribute = element->attributeAt(i);
                checksum.add(attribute.name().localName());
                checksum.add(attribute.value());
            }
            addTree(checksum, *element);
            checksum.add('/');
        } else if (auto* text = dynamicDowncast<Text>(*child))
            checksum.add(text->data());
        else if (auto* comment = dynamicDowncast<WebCore::Comment>(*child))
            checksum.add(comment->data());
    }
}

static unsigned nodeCount(const ContainerNode& parent)
{
    unsigned count = 0;
    for (auto* child = parent.firstChild(); child; child = child->nextSibling()) {
        ++count;
        if (auto* container = dynamicDowncast<ContainerNode>(*child))
            count += nodeCount(*container);
    }
    return count;
}

// A document with a body of about targetBytes of markup, and the body's innerHTML length as bytes of output.
struct Page {
    Ref<HTMLDocument> document;
    String source;
    size_t innerHTMLBytes { 0 };
};

static Page makePage(unsigned targetBytes, uint32_t seed)
{
    initializeOnce();
    auto source = htmlPage(targetBytes, seed);
    Ref document = parseHTMLDocument(source);
    RefPtr body = document->body();
    EXPECT_TRUE(!!body);
    size_t bytes = body ? byteLength(body->innerHTML()) : 0;
    return { WTF::move(document), WTF::move(source), bytes };
}

// serializeFragment and the element accessors.

static void runInnerHTMLGetter(ASCIILiteral name, unsigned targetBytes, unsigned iterations, uint64_t expected)
{
    auto page = makePage(targetBytes, 1);
    Ref body = *page.document->body();
    runShape({ name, page.innerHTMLBytes, iterations, expected,
        [&](Checksum& checksum) { checksum.add(body->innerHTML()); },
        [&] {
            sink = sink + body->innerHTML().length();
        } });
}

static void runSerializeFragment(ASCIILiteral name, const Node& root, SerializedNodes nodes, SerializationSyntax syntax, unsigned iterations, uint64_t expected)
{
    size_t bytes = byteLength(serializeFragment(root, nodes, nullptr, ResolveURLs::NoExcludingURLsForPrivacy, syntax));
    runShape({ name, bytes, iterations, expected,
        [&](Checksum& checksum) { checksum.add(serializeFragment(root, nodes, nullptr, ResolveURLs::NoExcludingURLsForPrivacy, syntax)); },
        [&] {
            sink = sink + serializeFragment(root, nodes, nullptr, ResolveURLs::NoExcludingURLsForPrivacy, syntax).length();
        } });
}

// XML parsing through DocumentFragment::parseXML into a fragment of a fresh HTML document's context element.
static Ref<DocumentFragment> parseXMLFragment(Document& document, Element& context, const String& source)
{
    auto fragment = DocumentFragment::create(document);
    EXPECT_TRUE(fragment->parseXML(source, &context));
    return fragment;
}

static void runXMLParse(ASCIILiteral name, unsigned targetBytes, unsigned iterations, uint64_t expected)
{
    initializeOnce();
    auto source = xmlSource(targetBytes, 5);
    Ref document = parseHTMLDocument("<!DOCTYPE html><html><body></body></html>"_s);
    Ref context = document->createElement(HTMLNames::divTag, false);
    unsigned nodes = nodeCount(parseXMLFragment(document, context, source));
    runShape({ name, byteLength(source), iterations, expected,
        [&](Checksum& checksum) {
            auto fragment = parseXMLFragment(document, context, source);
            checksum.add(nodeCount(fragment));
            addTree(checksum, fragment);
            checksum.add(serializeFragment(fragment, SerializedNodes::SubtreesOfChildren, nullptr, ResolveURLs::NoExcludingURLsForPrivacy, SerializationSyntax::XML));
        },
        [&] {
            auto fragment = parseXMLFragment(document, context, source);
            sink = sink + (nodeCount(fragment) == nodes ? 1 : 0);
        } });
}

// XPath.

static Ref<XPathResult> evaluateExpression(Document& document, XPathExpression& expression, Node& context, unsigned short type)
{
    auto result = expression.evaluate(context, type, nullptr);
    EXPECT_FALSE(result.hasException());
    return result.releaseReturnValue();
}

static Ref<XPathExpression> createExpression(Document& document, const String& text)
{
    auto result = document.createExpression(text, nullptr);
    EXPECT_FALSE(result.hasException());
    return result.releaseReturnValue();
}

// Reads a result by its type: the node-set results, in order, with their names and ids (Full), or their count and
// the pointers' low bits (Summary).
static void consume(XPathResult& result, Checksum* checksum)
{
    checksum ? checksum->add(static_cast<uint64_t>(result.resultType())) : void();
    switch (result.resultType()) {
    case XPathResult::NUMBER_TYPE: {
        auto value = result.numberValue();
        double number = value.hasException() ? -1 : value.returnValue();
        checksum ? checksum->add(static_cast<uint64_t>(static_cast<int64_t>(number * 1000))) : void(sink = sink + static_cast<uint64_t>(static_cast<int64_t>(number)));
        break;
    }
    case XPathResult::STRING_TYPE: {
        auto value = result.stringValue();
        String string = value.hasException() ? String { } : value.returnValue();
        checksum ? checksum->add(string) : void(sink = sink + string.length());
        break;
    }
    case XPathResult::BOOLEAN_TYPE: {
        auto value = result.booleanValue();
        checksum ? checksum->add(static_cast<uint64_t>(!value.hasException() && value.returnValue())) : void();
        break;
    }
    case XPathResult::ORDERED_NODE_SNAPSHOT_TYPE:
    case XPathResult::UNORDERED_NODE_SNAPSHOT_TYPE: {
        auto length = result.snapshotLength();
        unsigned count = length.hasException() ? 0 : length.returnValue();
        checksum ? checksum->add(count) : void(sink = sink + count);
        for (unsigned i = 0; i < count; ++i) {
            auto item = result.snapshotItem(i);
            Node* node = item.hasException() ? nullptr : item.returnValue();
            if (!node)
                continue;
            if (checksum) {
                checksum->add(node->nodeName());
                if (auto* element = dynamicDowncast<Element>(*node))
                    checksum->add(element->getIdAttribute().string());
            } else
                sink = sink + static_cast<uint64_t>(node->nodeType());
        }
        break;
    }
    default:
        break;
    }
}

struct XPathCase {
    ASCIILiteral expression;
    unsigned short type;
};

static void runXPath(ASCIILiteral name, std::initializer_list<XPathCase> cases, unsigned iterations, uint64_t expected)
{
    initializeOnce();
    auto source = xpathPage();
    Ref document = parseHTMLDocument(source);
    Vector<Ref<XPathExpression>> expressions;
    for (auto& entry : cases)
        expressions.append(createExpression(document, String { entry.expression }));
    Vector<unsigned short> types;
    for (auto& entry : cases)
        types.append(entry.type);
    auto pass = [&](Checksum* checksum) {
        for (size_t i = 0; i < expressions.size(); ++i) {
            auto result = evaluateExpression(document, expressions[i], document, types[i]);
            consume(result, checksum);
        }
    };
    runShape({ name, byteLength(source), iterations, expected,
        [&](Checksum& checksum) { pass(&checksum); },
        [&] {
            pass(nullptr);
        } });
}

static void runXPathParse(unsigned iterations, uint64_t expected)
{
    initializeOnce();
    static const ASCIILiteral expressions[] = {
        "//div"_s, "/html/body/div[@class='a']/p"_s, "//div[@class='a' and position() mod 3 = 1]/p[1]"_s,
        "descendant-or-self::node()/child::span[. > 10 and . < 1000]"_s,
        "count(//p) + string-length(normalize-space(string(//div[last()])))"_s,
        "concat(substring(string(//span[5]), 1, 3), translate(name(//b[1]), 'b', 'B'), contains(string(//a[1]/@href), '/p'))"_s,
        "//div[b = 3][a/@href]/following-sibling::div[2]/preceding::span[1]"_s,
        "(//p | //span | //b)[position() <= 10 or position() = last()]"_s,
        "sum(//div/@data-n) div count(//div) * -2 + 1"_s, "//a[starts-with(@href, '/p/1') and not(contains(@href, '9'))]/ancestor::div"_s,
        "id('d5 d7 d9')/p/text()"_s, "//div[@id != 'x' and ((1 + 2) * 3 - 4 mod 5 >= 2 or false())]/@*"_s,
    };
    Ref document = parseHTMLDocument("<!DOCTYPE html><html><body></body></html>"_s);
    size_t bytes = 0;
    for (auto& text : expressions)
        bytes += text.length();
    runShape({ "XPathParse"_s, bytes, iterations, expected,
        [&](Checksum& checksum) {
            for (auto& text : expressions) {
                auto result = document->createExpression(String { text }, nullptr);
                checksum.add(static_cast<uint64_t>(!result.hasException()));
            }
            auto bad = document->createExpression("//div["_s, nullptr);
            checksum.add(bad.hasException() ? static_cast<uint64_t>(bad.exception().code()) : 0);
        },
        [&] {
            for (auto& text : expressions) {
                auto result = document->createExpression(String { text }, nullptr);
                sink = sink + (result.hasException() ? 0 : 1);
            }
        } });
}

} // namespace

TEST(MarkupSerializationBench, InnerHTMLGetterSmall)
{
    runInnerHTMLGetter("InnerHTMLGetterSmall"_s, 4 << 10, 126000, 0x8fafa42b26f261a1ull);
}

TEST(MarkupSerializationBench, InnerHTMLGetterMedium)
{
    runInnerHTMLGetter("InnerHTMLGetterMedium"_s, 100 << 10, 5800, 0x35fcbc52da526778ull);
}

TEST(MarkupSerializationBench, InnerHTMLGetterLarge)
{
    runInnerHTMLGetter("InnerHTMLGetterLarge"_s, 1 << 20, 550, 0x0b15f288483b34daull);
}

TEST(MarkupSerializationBench, OuterHTML)
{
    auto page = makePage(100 << 10, 2);
    Ref root = *page.document->documentElement();
    size_t bytes = byteLength(root->outerHTML());
    runShape({ "OuterHTML"_s, bytes, 6000, 0xa1679631a238e131ull,
        [&](Checksum& checksum) { checksum.add(root->outerHTML()); },
        [&] {
            sink = sink + root->outerHTML().length();
        } });
}

// The parse half is the HTML parser's: this shape is measured to show it is unchanged.
TEST(MarkupSerializationBench, InnerHTMLSetter)
{
    initializeOnce();
    auto source = htmlBody(100 << 10, 3);
    Ref document = parseHTMLDocument("<!DOCTYPE html><html><body></body></html>"_s);
    runShape({ "InnerHTMLSetter"_s, byteLength(source), 1140, 0x7defe34a32c52b69ull,
        [&](Checksum& checksum) {
            Ref context = document->createElement(HTMLNames::divTag, false);
            auto result = context->setInnerHTML(String { source });
            checksum.add(static_cast<uint64_t>(result.hasException()));
            addTree(checksum, context);
            checksum.add(context->innerHTML());
        },
        [&] {
            Ref context = document->createElement(HTMLNames::divTag, false);
            sink = sink + (context->setInnerHTML(String { source }).hasException() ? 0 : 1);
        } });
}

// XMLSerializer::serializeToString is serializeFragment of the node's subtree in XML syntax; the HTML document's DOM.
TEST(MarkupSerializationBench, XMLSerializer)
{
    auto page = makePage(100 << 10, 4);
    runSerializeFragment("XMLSerializer"_s, page.document, SerializedNodes::SubtreeIncludingNode, SerializationSyntax::XML, 2780, 0x106a75f638fb485cull);
}

// The same on a tree the XML parser made, with namespaces, CDATA, comments and processing instructions.
TEST(MarkupSerializationBench, XMLSerializerXML)
{
    initializeOnce();
    auto source = xmlSource(100 << 10, 6);
    Ref document = parseHTMLDocument("<!DOCTYPE html><html><body></body></html>"_s);
    Ref context = document->createElement(HTMLNames::divTag, false);
    auto fragment = parseXMLFragment(document, context, source);
    runSerializeFragment("XMLSerializerXML"_s, fragment, SerializedNodes::SubtreeIncludingNode, SerializationSyntax::XML, 3050, 0xc5dcbc7d5c9bf6f7ull);
}

TEST(MarkupSerializationBench, CreateFragmentFromMarkup)
{
    initializeOnce();
    auto markup = htmlBody(100 << 10, 7);
    Ref document = parseHTMLDocument("<!DOCTYPE html><html><body></body></html>"_s);
    runShape({ "CreateFragmentFromMarkup"_s, byteLength(markup), 1175, 0x0cc8aec3cc9f8080ull,
        [&](Checksum& checksum) {
            auto fragment = createFragmentFromMarkup(document, markup, "about:blank"_s);
            checksum.add(nodeCount(fragment));
            checksum.add(serializeFragment(fragment, SerializedNodes::SubtreesOfChildren));
        },
        [&] {
            auto fragment = createFragmentFromMarkup(document, markup, "about:blank"_s);
            sink = sink + nodeCount(fragment);
        } });
}

// serializePreservingVisualAppearance on the body's contents of a page with a frame and layout (TestPageHarness, as the
// other WebCore benches that need computed style) and rendered blocks: the styled accumulator skips a node with no
// renderer, so a frameless document, or blocks that are hidden, give empty output.
TEST(MarkupSerializationBench, SerializeStyled)
{
    initializeOnce();
    auto harness = TestPageHarness::create();
    harness.loadHTML(htmlPage(100 << 10, 8, false));
    Ref document = harness.document();
    document->updateLayout();
    RefPtr body = document->bodyOrFrameset();
    EXPECT_TRUE(!!body);
    if (!body)
        return;
    auto range = makeRangeSelectingNodeContents(*body);
    size_t bytes = byteLength(serializePreservingVisualAppearance(range));
    EXPECT_GT(bytes, 0u);
    runShape({ "SerializeStyled"_s, bytes, 400, 0x3ea14408554789adull,
        [&](Checksum& checksum) { checksum.add(serializePreservingVisualAppearance(range, nullptr, AnnotateForInterchange::Yes)); },
        [&] {
            sink = sink + serializePreservingVisualAppearance(range, nullptr, AnnotateForInterchange::Yes).length();
        } });
}

TEST(MarkupSerializationBench, XPathParse)
{
    runXPathParse(103000, 0x05125cfef658c88aull);
}

TEST(MarkupSerializationBench, XPathEvalDescendant)
{
    runXPath("XPathEvalDescendant"_s, { { "//div"_s, XPathResult::ORDERED_NODE_SNAPSHOT_TYPE } }, 15700, 0x376a6aacda9808f1ull);
}

TEST(MarkupSerializationBench, XPathEvalPredicate)
{
    runXPath("XPathEvalPredicate"_s, {
        { "//div[@class='a' and position() mod 3 = 1]/p[1]"_s, XPathResult::ORDERED_NODE_SNAPSHOT_TYPE },
        { "//a[starts-with(@href, '/p/1')]/ancestor::div[b = 3]"_s, XPathResult::ORDERED_NODE_SNAPSHOT_TYPE } }, 1220, 0xc77c70ec76717006ull);
}

TEST(MarkupSerializationBench, XPathEvalFunctions)
{
    runXPath("XPathEvalFunctions"_s, {
        { "count(//p) + string-length(normalize-space(string(//div[last()])))"_s, XPathResult::NUMBER_TYPE },
        { "sum(//div/@data-n) div count(//div)"_s, XPathResult::NUMBER_TYPE },
        { "concat(substring(string(//span[5]), 1, 3), translate(name(//b[1]), 'b', 'B'), string(contains(string(//a[1]/@href), '/p')))"_s, XPathResult::STRING_TYPE } }, 270, 0xd602a3164edf9f54ull);
}

// Every element of the page as a snapshot, each item read.
TEST(MarkupSerializationBench, XPathSnapshot)
{
    runXPath("XPathSnapshot"_s, { { "//*"_s, XPathResult::ORDERED_NODE_SNAPSHOT_TYPE } }, 8860, 0x611e08ce25e5861full);
}

TEST(MarkupSerializationBench, XMLParse100K)
{
    runXMLParse("XMLParse100K"_s, 100 << 10, 1320, 0xa819d2d7cefe4f8bull);
}

TEST(MarkupSerializationBench, XMLParse1M)
{
    runXMLParse("XMLParse1M"_s, 1 << 20, 130, 0xd880fc554156ad58ull);
}

// XSLT. The stylesheet and the source are XML documents; the processor recompiles the stylesheet on every transform
// (libxslt's compiled sheet is dropped after each one), so each pass costs the compile as well as the transform.
// Predicted floor against the C++ arm for all three shapes: about 1.00, since the time is in libxslt and libxml2 and
// the members an XSLT port moves (the parameter map, the glue around the result) are a few hundred nanoseconds.

static Ref<XMLDocument> parseXMLDocument(const String& source)
{
    auto document = XMLDocument::createXHTML(nullptr, sharedSettings(), aboutBlankURL());
    auto result = document->open();
    EXPECT_FALSE(result.hasException());
    if (RefPtr parser = document->parser())
        parser->append(RefPtr { source.impl() });
    document->close();
    return document;
}

// The identity transform, with the whitespace the generated sources carry kept.
static String identityStylesheet()
{
    return "<xsl:stylesheet version=\"1.0\" xmlns:xsl=\"http://www.w3.org/1999/XSL/Transform\">"
        "<xsl:template match=\"@*|node()\"><xsl:copy><xsl:apply-templates select=\"@*|node()\"/></xsl:copy></xsl:template>"
        "</xsl:stylesheet>"_s;
}

// Templates and a sort: every item of xmlSource, in the order of its value, as a row of an HTML-ish table.
static String sortingStylesheet()
{
    return "<xsl:stylesheet version=\"1.0\" xmlns:xsl=\"http://www.w3.org/1999/XSL/Transform\" xmlns:d=\"http://example.com/ns\" xmlns:x=\"urn:x-bench\">"
        "<xsl:output method=\"xml\" indent=\"no\"/>"
        "<xsl:template match=\"/\"><table><xsl:apply-templates select=\"d:root/d:item\"><xsl:sort select=\"d:value\" data-type=\"number\"/><xsl:sort select=\"@id\"/></xsl:apply-templates></table></xsl:template>"
        "<xsl:template match=\"d:item\"><tr id=\"{@id}\" kind=\"{@x:kind}\"><td><xsl:value-of select=\"x:name\"/></td><td><xsl:value-of select=\"d:value\"/></td></tr></xsl:template>"
        "</xsl:stylesheet>"_s;
}

// Twenty parameters the stylesheet reads, and a result that depends on every one.
static String parameterStylesheet()
{
    StringBuilder builder;
    builder.append("<xsl:stylesheet version=\"1.0\" xmlns:xsl=\"http://www.w3.org/1999/XSL/Transform\">"_s);
    for (unsigned i = 0; i < 20; ++i)
        builder.append("<xsl:param name=\"p"_s, i, "\" select=\"'default"_s, i, "'\"/>"_s);
    builder.append("<xsl:template match=\"/\"><out>"_s);
    for (unsigned i = 0; i < 20; ++i)
        builder.append("<v n=\""_s, i, "\"><xsl:value-of select=\"$p"_s, i, "\"/></v>"_s);
    builder.append("</out></xsl:template></xsl:stylesheet>"_s);
    return builder.toString();
}

struct XSLTInputs {
    Ref<HTMLDocument> caller;
    Ref<HTMLDocument> output;
    Ref<XMLDocument> stylesheet;
    Ref<XMLDocument> source;
};

static XSLTInputs makeXSLTInputs(const String& stylesheet, const String& source)
{
    initializeOnce();
    return { parseHTMLDocument("<!DOCTYPE html><html><body></body></html>"_s), parseHTMLDocument("<!DOCTYPE html><html><body></body></html>"_s), parseXMLDocument(stylesheet), parseXMLDocument(source) };
}

// What one transform produced, folded into a checksum: the fragment's tree.
static void addTransformResult(Checksum& checksum, RefPtr<DocumentFragment> fragment)
{
    EXPECT_TRUE(!!fragment);
    if (!fragment)
        return;
    checksum.add(nodeCount(*fragment));
    addTree(checksum, *fragment);
}

static void runXSLTTransform(ASCIILiteral name, const String& stylesheet, const String& source, unsigned iterations, uint64_t expected)
{
    auto inputs = makeXSLTInputs(stylesheet, source);
    auto processor = XSLTProcessor::create();
    processor->importStylesheet(inputs.stylesheet.copyRef());
    size_t bytes = byteLength(source);
    runShape({ name, bytes, iterations, expected,
        [&](Checksum& checksum) { addTransformResult(checksum, processor->transformToFragment(inputs.caller, inputs.source, inputs.output)); },
        [&] {
            RefPtr fragment = processor->transformToFragment(inputs.caller, inputs.source, inputs.output);
            sink = sink + (fragment ? nodeCount(*fragment) : 0);
        } });
}

// A 10 KB source through the identity transform.
TEST(MarkupSerializationBench, XSLTTransform)
{
    runXSLTTransform("XSLTTransform"_s, identityStylesheet(), xmlSource(10 << 10, 7), 3500, 0x7b7241dc5ed70cc8ull);
}

// A 1 MB source through templates and two sorts, into a fragment.
TEST(MarkupSerializationBench, XSLTTransformLarge)
{
    runXSLTTransform("XSLTTransformLarge"_s, sortingStylesheet(), xmlSource(1 << 20, 7), 45, 0x8643cec0be9addb6ull);
}

// Twenty setParameter calls and twenty removeParameter calls round a small transform: the parameter-map members dominate
// the C++ side of the work, so this is the shape most sensitive to an XSLTProcessor port.
TEST(MarkupSerializationBench, XSLTParams)
{
    auto inputs = makeXSLTInputs(parameterStylesheet(), "<doc/>"_s);
    auto processor = XSLTProcessor::create();
    processor->importStylesheet(inputs.stylesheet.copyRef());
    auto setAll = [&](unsigned round) {
        for (unsigned i = 0; i < 20; ++i)
            processor->setParameter(String(), makeString("p"_s, i), makeString("value"_s, round, "-"_s, i));
    };
    auto removeAll = [&] {
        for (unsigned i = 0; i < 20; ++i)
            processor->removeParameter(String(), makeString("p"_s, i));
    };
    runShape({ "XSLTParams"_s, 4096, 20000, 0x50ece4cf2b571696ull,
        [&](Checksum& checksum) {
            setAll(0);
            checksum.add(processor->getParameter(String(), "p3"_s));
            addTransformResult(checksum, processor->transformToFragment(inputs.caller, inputs.source, inputs.output));
            removeAll();
            checksum.add(processor->getParameter(String(), "p3"_s));
            addTransformResult(checksum, processor->transformToFragment(inputs.caller, inputs.source, inputs.output));
        },
        [&] {
            setAll(1);
            RefPtr fragment = processor->transformToFragment(inputs.caller, inputs.source, inputs.output);
            removeAll();
            sink = sink + (fragment ? nodeCount(*fragment) : 0);
        } });
}

} // namespace TestWebKitAPI
