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
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
 * POSSIBILITY OF SUCH DAMAGE.
 */

#pragma once

// How the Swift styled-markup walk (StyledMarkup.swift) calls the editing, CSS and rendering code that stays C++ where a
// member does not import safely: a Swift foreign reference cannot be downcast, a default pointer parameter
// (`bool* = nullptr`, `String* = nullptr`) makes a call unsafe even when it is not passed, a C function-pointer
// predicate and a template cannot be spelled, and `operator<=>` is not imported. Each function makes one call, takes
// the types Swift can pass and returns by value, so nothing it hands back refers into DOM or style storage. They are
// inline: the walk calls them once per node. Every decision is in Swift. Swift imports this header as
// WebCore_Private.Core.MarkupStyledReads.
// FIXME: Remove this header when Swift can downcast a node, call a member with a defaulted pointer parameter safely and
// compare two positions.

#include <WebCore/Attribute.h>
#include <WebCore/CSSPropertyNames.h>
#include <WebCore/CSSSerializationContext.h>
#include <WebCore/CSSValueKeywords.h>
#include <WebCore/DeprecatedGlobalSettings.h>
#include <WebCore/Document.h>
#include <WebCore/DocumentQuirks.h>
#include <WebCore/Editing.h>
#include <WebCore/EditingInlines.h>
#include <WebCore/EditingStyle.h>
#include <WebCore/Element.h>
#include <WebCore/ElementInlines.h>
#include <WebCore/HTMLAttachmentElement.h>
#include <WebCore/HTMLBaseElement.h>
#include <WebCore/HTMLElement.h>
#include <WebCore/HTMLImageElement.h>
#include <WebCore/HTMLInterchange.h>
#include <WebCore/HTMLSlotElement.h>
#include <WebCore/HTMLSourceElement.h>
#include <WebCore/HTMLTextAreaElement.h>
#include <WebCore/MarkupSerializationReads.h>
#include <WebCore/MutableStyleProperties.h>
#include <WebCore/NodeName.h>
#include <WebCore/Position.h>
#include <WebCore/PositionInlines.h>
#include <WebCore/RenderBlock.h>
#include <WebCore/RenderElementInlines.h>
#include <WebCore/RenderObject.h>
#include <WebCore/Settings.h>
#include <WebCore/SimpleRange.h>
#include <WebCore/StyleProperties.h>
#include <WebCore/StyledElement.h>
#include <WebCore/Text.h>
#include <WebCore/TextIterator.h>
#include <WebCore/UnicodeHelpers.h>
#include <WebCore/VisiblePosition.h>
#include <WebCore/VisibleSelection.h>
#include <WebCore/VisibleUnits.h>
#include <wtf/RefPtr.h>
#include <wtf/text/MakeString.h>
#include <wtf/text/WTFString.h>

#if ENABLE(DATA_DETECTION)
#include <WebCore/DataDetection.h>
#endif

namespace WebCore {

using OptionalTextDirection = std::optional<TextDirection>; // Swift cannot spell the instantiation.

// MARK: Downcasts

// The element's name when the node is an HTML element, NodeName::Unknown otherwise.
inline NodeName styledHTMLElementName(const Node& node)
{
    auto* element = dynamicDowncast<HTMLElement>(node);
    return element ? element->elementName() : NodeName::Unknown;
}

inline RefPtr<Element> styledElement(Node& node) { return dynamicDowncast<Element>(node); }
inline RefPtr<HTMLElement> styledHTMLElement(Node& node) { return dynamicDowncast<HTMLElement>(node); }
inline RefPtr<StyledElement> styledStyledElement(Node& node) { return dynamicDowncast<StyledElement>(node); }

// MARK: Elements and their attributes

inline bool styledHasDisplayContents(const Node& node)
{
    auto* element = dynamicDowncast<Element>(node);
    return element && element->hasDisplayContents();
}

inline bool styledIsSlotElement(const Node& node) { return is<HTMLSlotElement>(node); }

inline bool styledIsDataDetectorElement(const Node& node)
{
#if ENABLE(DATA_DETECTION)
    auto* element = dynamicDowncast<Element>(node);
    return element && DataDetection::isDataDetectorElement(*element);
#else
    UNUSED_PARAM(node);
    return false;
#endif
}

inline bool styledIsDataDetectorAttribute(const Node& node, unsigned index)
{
#if ENABLE(DATA_DETECTION)
    return DataDetection::isDataDetectorAttribute(markupAttributeAt(node, index).name());
#else
    UNUSED_PARAM(node);
    UNUSED_PARAM(index);
    return false;
#endif
}

inline bool styledIsStyleAttribute(const Node& node, unsigned index) { return markupAttributeAt(node, index).name() == HTMLNames::styleAttr; }
inline bool styledIsEventHandlerAttribute(const Node& node, unsigned index)
{
    auto& attribute = markupAttributeAt(node, index);
    return downcast<Element>(node).isEventHandlerAttribute(attribute);
}
inline bool styledAttributeContainsJavaScriptURL(const Node& node, unsigned index)
{
    auto& attribute = markupAttributeAt(node, index);
    return downcast<Element>(node).attributeContainsJavaScriptURL(attribute);
}

inline String styledStyleAttributeValue(const Node& node)
{
    auto* element = dynamicDowncast<Element>(node);
    return element ? String { element->getAttribute(HTMLNames::styleAttr) } : String();
}

// An <img> element's alt and src, a null string for another node.
inline String styledImageAlt(const Node& node)
{
    auto* image = dynamicDowncast<HTMLImageElement>(node);
    return image ? String { image->attributeWithoutSynchronization(HTMLNames::altAttr) } : String();
}

inline String styledImageSrc(const Node& node)
{
    auto* image = dynamicDowncast<HTMLImageElement>(node);
    return image ? String { image->attributeWithoutSynchronization(HTMLNames::srcAttr) } : String();
}

inline String styledBackgroundAttribute(const Node& node)
{
    auto* element = dynamicDowncast<Element>(node);
    return element ? String { element->getAttribute(HTMLNames::backgroundAttr) } : String();
}

inline bool styledHasBackgroundAttribute(const Node& node)
{
    auto* element = dynamicDowncast<Element>(node);
    return element && element->hasAttributeWithoutSynchronization(HTMLNames::backgroundAttr);
}

// MARK: The attachment element (ENABLE_ATTACHMENT_ELEMENT; each answers "none" when it is off)

inline bool styledAttachmentElementsEnabled()
{
#if ENABLE(ATTACHMENT_ELEMENT)
    return DeprecatedGlobalSettings::attachmentElementEnabled();
#else
    return false;
#endif
}

inline bool styledIsAttachmentElement(const Node& node)
{
#if ENABLE(ATTACHMENT_ELEMENT)
    return is<HTMLAttachmentElement>(node);
#else
    UNUSED_PARAM(node);
    return false;
#endif
}

// Whether an <img> or <source> element has an attachment element associated with it.
inline bool styledHasAssociatedAttachment(const Node& node)
{
#if ENABLE(ATTACHMENT_ELEMENT)
    if (auto* image = dynamicDowncast<HTMLImageElement>(node))
        return image->attachmentElement();
    if (auto* source = dynamicDowncast<HTMLSourceElement>(node))
        return source->attachmentElement();
#else
    UNUSED_PARAM(node);
#endif
    return false;
}

// The unique identifier of the attachment element: the node's own or the one associated with an <img> or <source>.
inline String styledAttachmentIdentifier(const Node& node)
{
#if ENABLE(ATTACHMENT_ELEMENT)
    if (auto* attachment = dynamicDowncast<HTMLAttachmentElement>(node))
        return attachment->uniqueIdentifier();
    if (auto* image = dynamicDowncast<HTMLImageElement>(node)) {
        if (auto* attachment = image->attachmentElement())
            return attachment->uniqueIdentifier();
    } else if (auto* source = dynamicDowncast<HTMLSourceElement>(node)) {
        if (auto* attachment = source->attachmentElement())
            return attachment->uniqueIdentifier();
    }
#else
    UNUSED_PARAM(node);
#endif
    return String();
}

inline bool styledAttachmentHasFile(const Node& node)
{
#if ENABLE(ATTACHMENT_ELEMENT)
    auto* attachment = dynamicDowncast<HTMLAttachmentElement>(node);
    return attachment && attachment->file();
#else
    UNUSED_PARAM(node);
    return false;
#endif
}

inline String styledAttachmentFilePath(const Node& node)
{
#if ENABLE(ATTACHMENT_ELEMENT)
    auto* attachment = dynamicDowncast<HTMLAttachmentElement>(node);
    return attachment && attachment->file() ? attachment->file()->path() : String();
#else
    UNUSED_PARAM(node);
    return String();
#endif
}

inline String styledAttachmentFileURL(const Node& node)
{
#if ENABLE(ATTACHMENT_ELEMENT)
    auto* attachment = dynamicDowncast<HTMLAttachmentElement>(node);
    return attachment && attachment->file() ? attachment->file()->url().string() : String();
#else
    UNUSED_PARAM(node);
    return String();
#endif
}

// MARK: Text

inline bool styledIsText(const Node& node) { return is<Text>(node); }

inline String styledWholeText(const Node& node)
{
    auto* text = dynamicDowncast<Text>(node);
    return text ? text->wholeText() : String();
}

inline bool styledParentIsTextArea(const Node& node) { return is<HTMLTextAreaElement>(node.parentElement()); }

inline String styledConvertToInterchangeFormat(const String& text, const Node& node)
{
    return convertHTMLTextToInterchangeFormat(text, dynamicDowncast<Text>(node));
}

inline OptionalTextDirection styledBaseTextDirection(const String& text) { return baseTextDirection(text); }

inline TextDirection styledDirectionOfEnclosingBlock(Node& text)
{
    return directionOfEnclosingBlock(Position { RefPtr<Text> { dynamicDowncast<Text>(text) }, 0 });
}

// MARK: Layout and rendering

inline bool styledHasRenderer(const Node& node) { return node.renderer(); }
inline bool styledRendererIsSkippedContent(const Node& node)
{
    CheckedPtr renderer = node.renderer();
    return renderer && renderer->isSkippedContent();
}

// Whether the node's renderer has a containing block (its element is null for an anonymous block).
inline bool styledHasContainingBlock(const Node& node)
{
    CheckedPtr renderer = node.renderer();
    return renderer && renderer->containingBlock();
}

// The element of the block that contains the node's renderer, which is null without a renderer or a containing block.
inline RefPtr<Element> styledContainingBlockElement(const Node& node)
{
    CheckedPtr renderer = node.renderer();
    if (!renderer)
        return nullptr;
    auto* block = renderer->containingBlock();
    return block ? block->element() : nullptr;
}

// The writing mode's direction of the renderer of a block that has one.
inline TextDirection styledBlockBidiDirection(const Node& block) { return CheckedPtr { block.renderer() }->writingMode().bidiDirection(); }

// The line break element that marks the newline an interchange format adds.
inline String styledInterchangeNewlineMarkup() { return makeString("<br class=\""_s, AppleInterchangeNewline, "\">"_s); }
// The start of the head that keeps the list definitions of a Microsoft Office paste.
inline String styledMSOListQuirksHeadOpen() { return makeString("<head><style class=\""_s, WebKitMSOListQuirksStyle, "\">\n<!--\n"_s); }

inline void styledUpdateLayout(Document& document) { document.updateLayoutIgnorePendingStylesheets(); }
inline bool styledShouldConvertPositionStyleOnCopy(Document& document) { return document.settings().shouldConvertPositionStyleOnCopy(); }
inline bool styledNeedsToCopyUserSelectNoneQuirk(Document& document) { return document.quirks().needsToCopyUserSelectNoneQuirk(); }
inline RefPtr<Element> styledFirstBaseElement(Document& document) { return document.firstBaseElement(); }

// Whether the markup of the platform is written to a pasteboard that is read back as UTF-8, which needs the charset.
inline bool styledAppendsMetaCharset()
{
#if PLATFORM(COCOA)
    return true;
#else
    return false;
#endif
}

// MARK: Editing

inline RefPtr<Element> styledEnclosingBlock(Node* node) { return enclosingBlock(node); }

inline RefPtr<Element> styledEnclosingSelect(const Position& position) { return enclosingElementWithTag(position, HTMLNames::selectTag); }
inline RefPtr<Element> styledEnclosingBody(const Position& position) { return enclosingElementWithTag(position, HTMLNames::bodyTag); }
inline RefPtr<Element> styledEnclosingPicture(const Position& position) { return enclosingElementWithTag(position, HTMLNames::pictureTag); }
inline RefPtr<Element> styledEnclosingAnchor(const Position& position) { return enclosingElementWithTag(position, HTMLNames::aTag); }

inline Position styledFirstPositionInOrBeforeNode(Node& node) { return firstPositionInOrBeforeNode(&node); }

inline RefPtr<Node> styledEnclosingListItem(const Position& position) { return enclosingNodeOfType(position, isListItem); }
inline RefPtr<Node> styledHighestEnclosingMailBlockquote(const Position& position) { return highestEnclosingNodeOfType(position, isMailBlockquote, EditingBoundaryCrossingRule::CanCross); }

inline bool styledIsElementPresentational(const Node& node)
{
    return node.hasTagName(HTMLNames::uTag) || node.hasTagName(HTMLNames::sTag) || node.hasTagName(HTMLNames::strikeTag)
        || node.hasTagName(HTMLNames::iTag) || node.hasTagName(HTMLNames::emTag) || node.hasTagName(HTMLNames::bTag) || node.hasTagName(HTMLNames::strongTag);
}

inline RefPtr<Node> styledHighestEnclosingPresentationalNode(const Position& position, Node* stayWithin)
{
    return highestEnclosingNodeOfType(position, styledIsElementPresentational, EditingBoundaryCrossingRule::CanCross, stayWithin);
}

inline bool styledHasTabSpanParent(Node& node) { return parentTabSpanNode(&node); }
inline bool styledIsTabSpan(Node& node) { return tabSpanNode(&node); }

inline bool styledIsNonTableCellHTMLBlockElement(const Node& node) { return isNonTableCellHTMLBlockElement(&node); }
inline bool styledIsListHTMLElement(Node& node) { return isListHTMLElement(&node); }

// MARK: Positions

inline VisiblePosition styledNextPosition(const VisiblePosition& position) { return position.next(); }
inline VisiblePosition styledPreviousPosition(const VisiblePosition& position) { return position.previous(); }
inline bool styledPositionIsLess(const Position& a, const Position& b) { return a < b; }

// The text of the range between two positions, or the empty string when it has none.
inline String styledPlainText(const Position& start, const Position& end, bool behavesAsIfNodesFollowing, bool ignoresUserSelectNone)
{
    TextIteratorBehaviors behaviors;
    if (behavesAsIfNodesFollowing)
        behaviors.add(TextIteratorBehavior::BehavesAsIfNodesFollowing);
    if (ignoresUserSelectNone)
        behaviors.add(TextIteratorBehavior::IgnoresUserSelectNone);
    auto range = makeSimpleRange(start, end);
    return range ? plainText(*range, behaviors) : emptyString();
}

inline VisibleSelection styledSelectionFromContentsOfNode(Node& node) { return VisibleSelection::selectionFromContentsOfNode(&node); }

// MARK: Style

inline String styledStyleText(const StyleProperties& style) { return style.asText(CSS::defaultSerializationContext()); }
inline void styledRemoveProperty(MutableStyleProperties& style, CSSPropertyID property) { style.removeProperty(property); }
inline void styledSetPropertyString(MutableStyleProperties& style, CSSPropertyID property, const String& value) { style.setProperty(property, value); }
inline void styledSetPropertyValueID(MutableStyleProperties& style, CSSPropertyID property, CSSValueID value) { style.setProperty(property, value); }
inline bool styledHasPropertyValue(const StyleProperties& style, CSSPropertyID property) { return !!style.getPropertyCSSValue(property); }
// The identifier of a property's value, CSSValueID::None when the property is missing or not an identifier.
inline CSSValueID styledPropertyValueID(const StyleProperties& style, CSSPropertyID property) { return style.propertyAsValueID(property).value_or(CSSValueID::None); }

// The editing styles the walk makes, as a RefPtr that Swift takes with get().
inline RefPtr<EditingStyle> styledEditingStyleFromInlineStyle(const Node& node)
{
    auto* element = dynamicDowncast<StyledElement>(node);
    return EditingStyle::create(element ? element->inlineStyle() : nullptr);
}

inline RefPtr<EditingStyle> styledNewEditingStyle() { return EditingStyle::create(); }
inline RefPtr<EditingStyle> styledCopyEditingStyle(const EditingStyle& style) { return style.copy(); }
inline RefPtr<EditingStyle> styledWrappingStyle(Node& context, bool shouldAnnotate, StandardFontFamilySerializationMode mode) { return EditingStyle::wrappingStyleForSerialization(context, shouldAnnotate, mode); }

// MARK: Emoji

// The code points of a string, one call per code point, which ICU answers where Swift has no import of it.
bool styledIsEmojiWithPresentationByDefault(char32_t codePoint);
inline bool styledIsEmojiRegionalIndicator(char32_t codePoint) { return isEmojiRegionalIndicator(codePoint); }
// Out of line, in markup.cpp: a Swift call of an inline function that calls ICU does not link, as ICU's names carry a
// version suffix the link does not resolve.
bool styledIsEmojiProperty(char32_t codePoint);
bool styledIsEmojiComponent(char32_t codePoint);

} // namespace WebCore
