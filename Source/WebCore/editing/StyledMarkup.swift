// Copyright (C) 2026 Apple Inc. All rights reserved.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions
// are met:
// 1. Redistributions of source code must retain the above copyright
//    notice, this list of conditions and the following disclaimer.
// 2. Redistributions in binary form must reproduce the above copyright
//    notice, this list of conditions and the following disclaimer in the
//    documentation and/or other materials provided with the distribution.
//
// THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
// AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
// THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
// BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
// CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
// SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
// INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
// CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
// POSSIBILITY OF SUCH DAMAGE.

internal import WebCore_Private.Core.CSSOMSwiftInterop
internal import WebCore_Private.Core.ComposedTreeIterator
internal import WebCore_Private.Core.Document
internal import WebCore_Private.Core.Editing
internal import WebCore_Private.Core.EditingStyle
internal import WebCore_Private.Core.Element
internal import WebCore_Private.Core.MarkupSerializationReads
internal import WebCore_Private.Core.MarkupSerializationTypes
internal import WebCore_Private.Core.MarkupStyledReads
internal import WebCore_Private.Core.Node
internal import WebCore_Private.Core.NodeName
internal import WebCore_Private.Core.Position
internal import WebCore_Private.Core.VisiblePosition
internal import WebCore_Private.Core.VisibleSelection
internal import WebCore_Private.Core.VisibleUnits
internal import WebCore_Private.Core.markup
internal import wtf.Core.Stopwatch
internal import wtf.Core.text.AtomString
internal import wtf.Core.text.WTFString

// Defines the types the operators in WebCore's headers use.
#if canImport(JavaScriptCore_Private) // Not a module outside Apple platforms, where the headers are textual.
internal import JavaScriptCore_Private.Cxx.Snippet
internal import JavaScriptCore_Private.Cxx.DOMJITCallDOMGetterSnippet
internal import JavaScriptCore_Private.Cxx.WasmInstanceAnchor
internal import JavaScriptCore_Private.Cxx.WasmCalleeGroup
internal import JavaScriptCore_Private.Cxx.WasmModule
internal import JavaScriptCore_Private.Cxx.WasmModuleDebugInfo
#endif

// The styled serializer: the markup of a range that keeps how it looks (copy, drag, the pasteboard and the sanitizer).
// It is a policy over the one tree walk (MarkupPolicy.swift), with a walk of its own over a range, which stops at the end
// of the range, skips what is not rendered and wraps the content in the ancestors that keep its structure. The editing,
// CSS and rendering code stays C++; where a member does not import safely it is called through MarkupStyledReads.h.

// MARK: Strings

// FIXME: Call String::startsWith, String::find and String::reverseFind, and drop hasASCII, find and reverseFind, when
// Swift can make the StringView they take from a String without `unsafe`. Making it is unsafe today, and these read the
// characters of the text through safe subscripts instead.

/// Whether the code units of `text` from `position` are the ASCII `needle`.
private func hasASCII(_ text: WTF.String, _ needle: Swift.String, at position: Int) -> Bool {
    let bytes = needle.utf8
    if position < 0 || position + bytes.count > Int(text.length()) {
        return false
    }
    var offset = position
    for byte in bytes {
        if text[UInt32(offset)] != UInt16(byte) {
            return false
        }
        offset += 1
    }
    return true
}

/// The index of the first occurrence of the ASCII `needle` at or after `from`.
private func find(_ text: WTF.String, _ needle: Swift.String, from: Int = 0) -> Int? {
    let last = Int(text.length()) - needle.utf8.count
    if needle.isEmpty || from > last {
        return nil
    }
    return (from...last).first { hasASCII(text, needle, at: $0) }
}

/// The index of the last occurrence of the ASCII `needle`.
private func reverseFind(_ text: WTF.String, _ needle: Swift.String) -> Int? {
    let last = Int(text.length()) - needle.utf8.count
    if needle.isEmpty || last < 0 {
        return nil
    }
    return (0...last).reversed().first { hasASCII(text, needle, at: $0) }
}

private func removingNULs(_ text: WTF.String) -> WTF.String {
    // The common case has none, and WTF's search of the whole string is vectorized.
    if !text.contains(UInt16(0)) {
        return text
    }
    let length = text.length()
    var builder = WTF.StringBuilder()
    var segmentStart: UInt32 = 0
    var index: UInt32 = 0
    while index < length {
        if text[index] == 0 {
            if index > segmentStart {
                builder.append(text.substring(segmentStart, index - segmentStart))
            }
            segmentStart = index + 1
        }
        index += 1
    }
    if length > segmentStart {
        builder.append(text.substring(segmentStart, length - segmentStart))
    }
    return WebCore.cssomStringOf(&builder)
}

/// Used to identify <img> elements that represent emoji and can be replaced with their Unicode alt text.
private func containsOnlyEmoji(_ text: WTF.String) -> Bool {
    let length = text.length()
    if length == 0 {
        return false
    }

    var hasEmoji = false
    var index: UInt32 = 0
    while index < length {
        var codePoint = UInt32(text[index])
        index += 1
        if codePoint >= 0xD800 && codePoint <= 0xDBFF && index < length {
            let trail = UInt32(text[index])
            if trail >= 0xDC00 && trail <= 0xDFFF {
                codePoint = 0x10000 + ((codePoint - 0xD800) << 10) + (trail - 0xDC00)
                index += 1
            }
        }

        // A lone surrogate is none of what the tests below accept.
        guard let scalar = Unicode.Scalar(codePoint) else {
            return false
        }

        if WebCore.styledIsEmojiWithPresentationByDefault(scalar) {
            hasEmoji = true
            continue
        }

        if WebCore.styledIsEmojiRegionalIndicator(scalar) {
            hasEmoji = true
            continue
        }

        // Non-Latin1 emoji characters (e.g., those needing VS16 for emoji presentation).
        if codePoint > 0xFF && WebCore.styledIsEmojiProperty(scalar) {
            hasEmoji = true
            continue
        }

        // Emoji sequence components: ZWJ, VS16, skin tone modifiers, keycap bases, tag characters.
        if WebCore.styledIsEmojiComponent(scalar) {
            continue
        }

        // Combining Enclosing Keycap completes a keycap emoji sequence.
        if codePoint == 0x20E3 {
            hasEmoji = true
            continue
        }

        return false
    }
    return hasEmoji
}

private func endsWithSVGExtension(_ text: WTF.String) -> Bool {
    let length = text.length()
    if length < 4 {
        return false
    }
    func folded(_ unit: UInt16) -> UInt16 {
        unit >= 0x41 && unit <= 0x5A ? unit | 0x20 : unit
    }
    let suffix = Array(".svg".utf16)
    var offset: UInt32 = 0
    while offset < 4 {
        if folded(text[length - 4 + offset]) != suffix[Int(offset)] {
            return false
        }
        offset += 1
    }
    return true
}

// MARK: Nodes

/// Pointer identity, which two null nodes share.
private func sameNode(_ a: WebCore.Node?, _ b: WebCore.Node?) -> Bool {
    switch (a, b) {
    case (nil, nil):
        return true
    case (let x?, let y?):
        return x.isSameNode(y)
    default:
        return false
    }
}

// The composed-tree or the tree steps of the walk.
private func firstChildOf(_ node: WebCore.Node, _ composed: Bool) -> WebCore.Node? {
    composed ? WebCore.firstChildInComposedTreeIgnoringUserAgentShadow(node) : node.firstChild()
}

private func nextSiblingOf(_ node: WebCore.Node, _ composed: Bool) -> WebCore.Node? {
    composed ? WebCore.nextSiblingInComposedTreeIgnoringUserAgentShadow(node) : node.nextSibling()
}

private func parentOf(_ node: WebCore.Node, _ composed: Bool) -> WebCore.Node? {
    composed ? WebCore.parentInComposedTreeIgnoringUserAgentShadow(node) : node.parentOrShadowHostNode()
}

/// Finds the node that follows the one the walk is on, past its subtree.
///
/// Sets `next` to the sibling of the node or, past the last of them, of the nearest ancestor that has one, and returns how
/// many ancestors it passed (the one with the sibling included); they are the node's parent and the parents above it. When
/// there is none, `next` is left as it was (the first child of a node that was not entered).
private func advanceToAncestorSibling(
    _ node: WebCore.Node,
    _ composed: Bool,
    _ next: inout WebCore.Node?
) -> Int {
    if let sibling = nextSiblingOf(node, composed) {
        next = sibling
        return 0
    }
    var exited = 0
    var ancestor = parentOf(node, composed)
    while let candidate = ancestor {
        exited += 1
        if let sibling = nextSiblingOf(candidate, composed) {
            next = sibling
            return exited
        }
        ancestor = parentOf(candidate, composed)
    }
    return exited
}

private func nextSkippingChildrenOf(_ node: WebCore.Node, _ composed: Bool) -> WebCore.Node? {
    if composed {
        return WebCore.nextSkippingChildrenInComposedTreeIgnoringUserAgentShadow(node)
    }
    if let sibling = node.nextSibling() {
        return sibling
    }
    var ancestor: WebCore.Node? = node.parentNode()
    while let current = ancestor {
        if let sibling = current.nextSibling() {
            return sibling
        }
        ancestor = current.parentNode()
    }
    return nil
}

private func hasChildNodesIn(_ node: WebCore.Node, _ composed: Bool) -> Bool {
    composed ? WebCore.firstChildInComposedTreeIgnoringUserAgentShadow(node) != nil : node.hasChildNodes()
}

private func isDescendant(_ node: WebCore.Node, of possibleAncestor: WebCore.Node, _ composed: Bool) -> Bool {
    composed ? node.isShadowIncludingDescendantOf(possibleAncestor) : node.isDescendantOf(possibleAncestor)
}

// MARK: Style helpers

private func propertyMissingOrEqualToNone(_ style: WebCore.StyleProperties?, _ property: WebCore.CSSPropertyID) -> Bool {
    guard let style else {
        return false
    }
    return WebCore.styledPropertyValueID(style, property) == .None
}

private func directionAttributeAndValue(_ direction: WebCore.TextDirection) -> Swift.String {
    "dir=\"" + (direction == .LTR ? "ltr" : "rtl") + "\""
}

private func styleFromMatchedRulesAndInlineDecl(_ node: WebCore.Node) -> WebCore.EditingStyle? {
    guard WebCore.styledHTMLElement(node).get() != nil, let styled = WebCore.styledStyledElement(node).get(),
        let style = WebCore.styledEditingStyleFromInlineStyle(node).get()
    else {
        return nil
    }
    style.mergeStyleFromRules(styled)
    return style
}

// MARK: The ancestor to wrap the markup in

private func ancestorToRetainStructureAndAppearanceForBlock(_ commonAncestorBlock: WebCore.Node?) -> WebCore.Node? {
    guard let block = commonAncestorBlock else {
        return nil
    }

    let name = WebCore.styledHTMLElementName(block)
    if name == .HTML_tbody || name == .HTML_tr {
        return enclosingTable(block)
    }

    if WebCore.styledIsNonTableCellHTMLBlockElement(block) {
        return block
    }

    return nil
}

/// The `<table>` ancestor of a node, or nil.
private func enclosingTable(_ node: WebCore.Node) -> WebCore.Node? {
    var ancestor: WebCore.Node? = node.parentNode()
    while let current = ancestor {
        if WebCore.styledHTMLElementName(current) == .HTML_table {
            return current
        }
        ancestor = current.parentNode()
    }
    return nil
}

private func ancestorToRetainStructureAndAppearance(_ commonAncestor: WebCore.Node) -> WebCore.Node? {
    ancestorToRetainStructureAndAppearanceForBlock(WebCore.styledEnclosingBlock(commonAncestor).get())
}

private func highestAncestorToWrapMarkup(
    _ start: WebCore.Position,
    _ end: WebCore.Position,
    _ commonAncestor: WebCore.Node,
    annotate: Bool
) -> WebCore.Node? {
    var specialCommonAncestor: WebCore.Node?
    if annotate {
        // Include ancestors that aren't completely inside the range but are required to retain
        // the structure and appearance of the copied markup.
        specialCommonAncestor = ancestorToRetainStructureAndAppearance(commonAncestor)

        if let parentListNode = WebCore.styledEnclosingListItem(start).get() {
            if !WebCore.editingIgnoresContent(parentListNode)
                && WebCore.styledSelectionFromContentsOfNode(parentListNode) == WebCore.VisibleSelection(start, end)
            {
                specialCommonAncestor = parentListNode.parentNode()
                while let candidate = specialCommonAncestor, !WebCore.styledIsListHTMLElement(candidate) {
                    specialCommonAncestor = candidate.parentNode()
                }
            }
        }

        // Retain the Mail quote level by including all ancestor mail block quotes.
        if let highestMailBlockquote = WebCore.styledHighestEnclosingMailBlockquote(start).get() {
            specialCommonAncestor = highestMailBlockquote
        }
    }

    let checkAncestor = specialCommonAncestor ?? commonAncestor
    if WebCore.styledHasContainingBlock(checkAncestor) {
        let newSpecialCommonAncestor =
            WebCore.styledHighestEnclosingPresentationalNode(
                WebCore.firstPositionInNode(checkAncestor),
                WebCore.styledContainingBlockElement(checkAncestor).get()
            )
            .get()
        if let newSpecialCommonAncestor {
            specialCommonAncestor = newSpecialCommonAncestor
        }
    }

    // If a single tab is selected, commonAncestor will be a text node inside a tab span.
    // If two or more tabs are selected, commonAncestor will be the tab span.
    // In either case, if there is a specialCommonAncestor already, it will necessarily be above
    // any tab span that needs to be included.
    if specialCommonAncestor == nil && WebCore.styledHasTabSpanParent(commonAncestor) {
        specialCommonAncestor = commonAncestor.parentNode()
    }
    if specialCommonAncestor == nil && WebCore.styledIsTabSpan(commonAncestor) {
        specialCommonAncestor = commonAncestor
    }

    if let enclosingAnchor =
        WebCore.styledEnclosingAnchor(
            WebCore.firstPositionInNode(specialCommonAncestor ?? commonAncestor)
        )
        .get()
    {
        specialCommonAncestor = enclosingAnchor
    }

    if let enclosingPicture =
        WebCore.styledEnclosingPicture(
            WebCore.firstPositionInNode(specialCommonAncestor ?? commonAncestor)
        )
        .get()
    {
        specialCommonAncestor = enclosingPicture
    }

    return specialCommonAncestor
}

private func needInterchangeNewlineAfter(_ v: WebCore.VisiblePosition) -> Bool {
    let next = WebCore.styledNextPosition(v)
    let upstreamNode = next.deepEquivalent().upstream(.CannotCross).deprecatedNode()
    let downstreamNode = v.deepEquivalent().downstream(.CannotCross).deprecatedNode()
    // Add an interchange newline if a paragraph break is selected and a br won't already be added to the markup to represent it.
    guard WebCore.isEndOfParagraph(v) && WebCore.isStartOfParagraph(next) else {
        return false
    }
    if let upstreamNode, WebCore.styledHTMLElementName(upstreamNode) == .HTML_br, sameNode(upstreamNode, downstreamNode) {
        return false
    }
    return true
}

// MARK: The policy

/// The state the styled markup needs on top of the core's, and the hooks it overrides.
struct StyledMarkupPolicy: MarkupPolicy, ~Copyable {
    let start: WebCore.Position
    let end: WebCore.Position
    var reversedPrecedingMarkup: [WTF.String] = []
    let annotate: Bool
    var highestNodeToBeSerialized: WebCore.Node?
    var wrappingStyle: WebCore.EditingStyle?
    let useComposedTree: Bool
    let ignoresUserSelectNone: Bool
    let needsPositionStyleConversion: Bool
    let standardFontFamilySerializationMode: WebCore.StandardFontFamilySerializationMode
    let shouldPreserveMSOList: Bool
    var needRelativeStyleWrapper = false
    var needClearingDiv = false
    var inMSOList = false
    let preserveDirectionForInlineText: Bool
    var hasAppendedAnyText = false

    init(
        start: WebCore.Position,
        end: WebCore.Position,
        annotate: Bool,
        highestNodeToBeSerialized: WebCore.Node?,
        useComposedTree: Bool,
        ignoresUserSelectNone: Bool,
        needsPositionStyleConversion: Bool,
        standardFontFamilySerializationMode: WebCore.StandardFontFamilySerializationMode,
        shouldPreserveMSOList: Bool,
        preserveDirectionForInlineText: Bool
    ) {
        self.start = start
        self.end = end
        self.annotate = annotate
        self.highestNodeToBeSerialized = highestNodeToBeSerialized
        self.useComposedTree = useComposedTree
        self.ignoresUserSelectNone = ignoresUserSelectNone
        self.needsPositionStyleConversion = needsPositionStyleConversion
        self.standardFontFamilySerializationMode = standardFontFamilySerializationMode
        self.shouldPreserveMSOList = shouldPreserveMSOList
        self.preserveDirectionForInlineText = preserveDirectionForInlineText
    }

    func shouldApplyWrappingStyle(_ node: borrowing WebCore.Node) -> Bool {
        guard let highest = highestNodeToBeSerialized, let wrappingStyle else {
            return false
        }
        return sameNode(highest.parentNode(), node.parentNode()) && wrappingStyle.style() != nil
    }

    // MARK: Start and end tags

    mutating func appendStartTag(
        _ core: inout MarkupCore,
        _ out: inout WTF.StringBuilder,
        _ element: borrowing WebCore.Node,
        _ namespaces: inout MarkupNamespaces
    ) {
        appendStyledStartTag(&core, &out, element, addDisplayInline: false, rangeFullySelectsNode: true, &namespaces)
    }

    mutating func appendEndTag(
        _ core: inout MarkupCore,
        _ out: inout WTF.StringBuilder,
        _ element: borrowing WebCore.Node
    ) {
        if replacesWithSpan(element) {
            core.appendRaw(&out, "</span>")
        } else {
            core.appendEndTag(&out, element)
        }
    }

    /// An element the markup has as a <span> in its place: a slot, or a data detector's.
    func replacesWithSpan(_ element: borrowing WebCore.Node) -> Bool {
        WebCore.styledIsSlotElement(element) || WebCore.styledIsDataDetectorElement(element)
    }

    mutating func appendCustomAttributes(
        _ core: inout MarkupCore,
        _ out: inout WTF.StringBuilder,
        _ element: borrowing WebCore.Node,
        _ namespaces: inout MarkupNamespaces
    ) {
        if !WebCore.styledAttachmentElementsEnabled() {
            return
        }

        if WebCore.styledIsAttachmentElement(element) {
            core.appendAttribute(
                &out,
                element,
                localName: "webkitattachmentid",
                value: WebCore.styledAttachmentIdentifier(element),
                isURLAttribute: false,
                &namespaces
            )
            if WebCore.styledAttachmentHasFile(element) {
                // These attributes are only intended for File deserialization, and are removed from the generated attachment
                // element after we've deserialized and set its backing File, in restoreAttachmentElementsInFragment.
                core.appendAttribute(
                    &out,
                    element,
                    localName: "webkitattachmentpath",
                    value: WebCore.styledAttachmentFilePath(element),
                    isURLAttribute: false,
                    &namespaces
                )
                core.appendAttribute(
                    &out,
                    element,
                    localName: "webkitattachmentbloburl",
                    value: WebCore.styledAttachmentFileURL(element),
                    isURLAttribute: false,
                    &namespaces
                )
            }
        } else if WebCore.styledHasAssociatedAttachment(element) {
            core.appendAttribute(
                &out,
                element,
                localName: "webkitattachmentid",
                value: WebCore.styledAttachmentIdentifier(element),
                isURLAttribute: false,
                &namespaces
            )
        }
    }

    private func shouldPreserveMSOListStyleForElement(_ element: borrowing WebCore.Node) -> Bool {
        if inMSOList {
            return true
        }
        if shouldPreserveMSOList {
            let style = WebCore.styledStyleAttributeValue(element)
            return hasASCII(style, "mso-list:", at: 0) || find(style, ";mso-list:") != nil || find(style, "\nmso-list:") != nil
        }
        return false
    }

    /// The start tag of an element, which the styled markup writes with the element's own style merged with what the
    /// range, the wrapping style and the annotation add. `addDisplayInline` and `rangeFullySelectsNode` are what the
    /// wrapping of an ancestor sets.
    mutating func appendStyledStartTag(
        _ core: inout MarkupCore,
        _ out: inout WTF.StringBuilder,
        _ element: borrowing WebCore.Node,
        addDisplayInline: Bool,
        rangeFullySelectsNode: Bool,
        _ namespaces: inout MarkupNamespaces
    ) {
        let isSlot = WebCore.styledIsSlotElement(element)
        let isDataDetector = WebCore.styledIsDataDetectorElement(element)
        let isReplaced = isSlot || isDataDetector
        if isReplaced {
            core.appendRaw(&out, "<span")
        } else {
            core.appendOpenTag(&out, element, &namespaces)
        }

        appendCustomAttributes(&core, &out, element, &namespaces)

        let shouldAnnotateOrForceInline = element.isHTMLElement() && (annotate || addDisplayInline)
        let shouldOverrideStyleAttr =
            (shouldAnnotateOrForceInline || shouldApplyWrappingStyle(element) || isReplaced)
            && !shouldPreserveMSOListStyleForElement(element)
        for index in 0..<WebCore.markupAttributeCount(element) {
            // We'll handle the style attribute separately, below.
            if shouldOverrideStyleAttr && WebCore.styledIsStyleAttribute(element, index) {
                continue
            }
            if WebCore.styledIsEventHandlerAttribute(element, index) || WebCore.styledAttributeContainsJavaScriptURL(element, index) {
                continue
            }
            if isDataDetector && WebCore.styledIsDataDetectorAttribute(element, index) {
                continue
            }
            core.appendAttribute(&out, element, index: index, &namespaces)
        }

        if shouldOverrideStyleAttr {
            let newInlineStyle: WebCore.EditingStyle
            if shouldApplyWrappingStyle(element), let wrappingStyle, let styledElement = WebCore.styledElement(element).get(),
                let copied = WebCore.styledCopyEditingStyle(wrappingStyle).get()
            {
                newInlineStyle = copied
                newInlineStyle.removePropertiesInElementDefaultStyle(styledElement)
                newInlineStyle.removeStyleConflictingWithStyleOfNode(styledElement)
            } else {
                guard let created = WebCore.styledNewEditingStyle().get() else {
                    preconditionFailure("EditingStyle::create answers a style")
                }
                newInlineStyle = created
            }

            if isSlot {
                newInlineStyle.addDisplayContents()
            }

            if let styledElement = WebCore.styledStyledElement(element).get(), let inlineStyle = styledElement.inlineStyle() {
                newInlineStyle.overrideWithStyle(inlineStyle)
            }

            if isDataDetector, let style = newInlineStyle.style() {
                WebCore.styledRemoveProperty(style, .TextDecorationColor)
            }

            if shouldAnnotateOrForceInline {
                if annotate, let styledElement = WebCore.styledStyledElement(element).get() {
                    newInlineStyle.mergeStyleFromRulesForSerialization(styledElement, standardFontFamilySerializationMode)
                }

                if addDisplayInline {
                    newInlineStyle.forceDisplayInline()
                }

                if needsPositionStyleConversion {
                    needRelativeStyleWrapper = newInlineStyle.convertPositionStyle() || needRelativeStyleWrapper
                    needClearingDiv = newInlineStyle.isFloating() || needClearingDiv
                }

                // If the node is not fully selected by the range, then we don't want to keep styles that affect its relationship to the nodes around it
                // only the ones that affect it and the nodes within it.
                if !rangeFullySelectsNode, let style = newInlineStyle.style() {
                    WebCore.styledRemoveProperty(style, .Float)
                }
            }

            if !newInlineStyle.isEmpty(), let style = newInlineStyle.style() {
                core.appendRaw(&out, " style=\"")
                core.appendAttributeValue(&out, WebCore.styledStyleText(style))
                core.appendRaw(&out, "\"")
            }
        }

        core.appendCloseTag(&out, element)
    }

    // MARK: Style wrappers

    /// `<span style="...">` or `<div style="...">`, with a direction when the text needs one.
    func appendStyleNodeOpenTag(
        _ core: inout MarkupCore,
        _ out: inout WTF.StringBuilder,
        _ style: WebCore.StyleProperties,
        isBlock: Bool,
        direction: WebCore.TextDirection?
    ) {
        // With annotate, wrappingStyleForSerialization should have removed -webkit-text-decorations-in-effect
        assert(!annotate || propertyMissingOrEqualToNone(style, .WebkitTextDecorationsInEffect))
        core.appendRaw(&out, isBlock ? "<div " : "<span ")
        if let direction {
            core.appendRaw(&out, markupASCIIString(directionAttributeAndValue(direction)))
            core.appendRaw(&out, " ")
        }
        core.appendRaw(&out, "style=\"")
        core.appendAttributeValue(&out, WebCore.styledStyleText(style))
        core.appendRaw(&out, "\">")
    }

    // MARK: Text

    private func textContentRespectingRange(_ text: borrowing WebCore.Node) -> WTF.String {
        let data = WebCore.markupCharacterData(text)
        if start.isNull() && end.isNull() {
            return data
        }

        var startOffset: UInt32 = 0
        var endOffset = UInt32.max
        let textNode: WebCore.Node = copy text
        if sameNode(textNode, start.containerNode()) {
            startOffset = UInt32(truncatingIfNeeded: start.offsetInContainerNode())
        }
        if sameNode(textNode, end.containerNode()) {
            endOffset = UInt32(truncatingIfNeeded: end.offsetInContainerNode())
        }
        assert(startOffset <= endOffset)
        return data.substring(startOffset, endOffset &- startOffset)
    }

    private func renderedTextRespectingRange(_ text: WebCore.Node) -> WTF.String {
        let rangeStart = sameNode(text, start.containerNode()) ? start : WebCore.firstPositionInNode(text)
        let rangeEnd: WebCore.Position
        var behavesAsIfNodesFollowing = false
        if sameNode(text, end.containerNode()) {
            rangeEnd = end
        } else {
            rangeEnd = WebCore.lastPositionInNode(text)
            behavesAsIfNodesFollowing = !end.isNull()
        }
        return WebCore.styledPlainText(rangeStart, rangeEnd, behavesAsIfNodesFollowing, ignoresUserSelectNone)
    }

    mutating func appendText(
        _ core: inout MarkupCore,
        _ out: inout WTF.StringBuilder,
        _ text: borrowing WebCore.Node
    ) {
        let parentIsTextarea = WebCore.styledParentIsTextArea(text)
        let wrappingSpan = shouldApplyWrappingStyle(text) && !parentIsTextarea
        if wrappingSpan, let wrappingStyle, let style = WebCore.styledCopyEditingStyle(wrappingStyle).get() {
            // FIXME: <rdar://problem/5371536> Style rules that match pasted content can change it's appearance
            // Make sure spans are inline style in paste side e.g. span { display: block }.
            style.forceDisplayInline()
            // FIXME: Should this be included in forceDisplayInline?
            if let mutableStyle = style.style() {
                WebCore.styledSetPropertyValueID(mutableStyle, .Float, .None)

                var direction: WebCore.TextDirection?
                if !hasAppendedAnyText && preserveDirectionForInlineText,
                    let directionFromText = Optional(fromCxx: WebCore.styledBaseTextDirection(WebCore.styledWholeText(text)))
                {
                    let enclosingBlockDirection = WebCore.styledDirectionOfEnclosingBlock(text)
                    if enclosingBlockDirection != directionFromText {
                        direction = enclosingBlockDirection
                    }
                }
                appendStyleNodeOpenTag(&core, &out, mutableStyle, isBlock: false, direction: direction)
            }
        }

        if !annotate || parentIsTextarea {
            let content = textContentRespectingRange(text)
            appendCharactersReplacingEntities(&out, content, core.entityMaskForText(text))
        } else {
            let useRenderedText = WebCore.styledEnclosingSelect(WebCore.firstPositionInNode(text)).get() == nil
            let content = useRenderedText ? renderedTextRespectingRange(text) : textContentRespectingRange(text)
            var buffer = WTF.StringBuilder()
            appendCharactersReplacingEntities(&buffer, content, EntityMask.pcdata)
            out.append(WebCore.styledConvertToInterchangeFormat(WebCore.cssomStringOf(&buffer), text))
        }

        if wrappingSpan {
            core.appendRaw(&out, "</span>")
        }

        hasAppendedAnyText = true
    }

    // MARK: Microsoft Office lists

    /// What the walk does with a node when it preserves Microsoft Office lists: `notHandled` leaves it to the ordinary
    /// walk, `writeAsNode` writes it as the walk writes any node (a comment that starts or ends a list), and `written`
    /// means the list definitions of a style element were written already.
    enum MSOListOutcome {
        case notHandled
        case writeAsNode
        case written
    }

    mutating func appendNodeToPreserveMSOList(
        _ core: inout MarkupCore,
        _ out: inout WTF.StringBuilder,
        _ node: borrowing WebCore.Node,
        _ nodeType: WebCore.NodeType
    ) -> MSOListOutcome {
        if nodeType == .Comment {
            let data = WebCore.markupCharacterData(node)
            if !inMSOList && equalsASCII(data, "[if !supportLists]") {
                inMSOList = true
            } else if inMSOList && equalsASCII(data, "[endif]") {
                inMSOList = false
            } else {
                return .notHandled
            }
            return .writeAsNode
        }
        if WebCore.styledHTMLElementName(node) == .HTML_style {
            guard let textChild = node.firstChild(), WebCore.styledIsText(textChild) else {
                return .notHandled
            }

            let styleData = WebCore.markupCharacterData(textChild)

            let msoStyleDefinitionsStart = find(styleData, "/* Style Definitions */")
            let msoListDefinitionsStart = find(styleData, "/* List Definitions */")
            let lastListItem = reverseFind(styleData, "\n@list")
            guard let msoListDefinitionsStart, let lastListItem else {
                return .notHandled
            }
            let startIndex: Int
            if let styleDefinitions = msoStyleDefinitionsStart, styleDefinitions < msoListDefinitionsStart {
                startIndex = styleDefinitions
            } else {
                startIndex = msoListDefinitionsStart
            }

            guard let msoListDefinitionsEnd = find(styleData, ";}\n", from: lastListItem),
                startIndex < msoListDefinitionsEnd
            else {
                return .notHandled
            }

            core.appendRaw(&out, WebCore.styledMSOListQuirksHeadOpen())
            core.appendRaw(&out, styleData.substring(UInt32(startIndex), UInt32(msoListDefinitionsEnd - startIndex + 3)))
            core.appendRaw(&out, "\n-->\n</style></head>")
            return .written
        }
        return .notHandled
    }
}

// MARK: The walk over a range

extension MarkupSerializer where Policy == StyledMarkupPolicy {
    /// An ancestor of the range written around what the range holds: its start tag goes before everything written so
    /// far and its end tag after.
    mutating func wrapWithNode(
        _ node: WebCore.Node,
        convertBlocksToInlines: Bool,
        rangeFullySelectsNode: Bool,
        _ namespaces: inout MarkupNamespaces
    ) {
        var markup = WTF.StringBuilder()
        let type = node.nodeType()
        if type == .Element {
            policy.appendStyledStartTag(
                &core,
                &markup,
                node,
                addDisplayInline: convertBlocksToInlines && WebCore.isBlock(node),
                rangeFullySelectsNode: rangeFullySelectsNode,
                &namespaces
            )
        } else {
            core.appendNonElementNode(&markup, node, type, policy: &policy)
        }
        policy.reversedPrecedingMarkup.append(WebCore.cssomStringOf(&markup))
        endAppendingNode(node, type)
        if core.collectNodes {
            core.result.appendNode(node)
        }
    }

    mutating func wrapWithStyleNode(_ style: WebCore.StyleProperties, isBlock: Bool) {
        var openTag = WTF.StringBuilder()
        policy.appendStyleNodeOpenTag(&core, &openTag, style, isBlock: isBlock, direction: nil)
        policy.reversedPrecedingMarkup.append(WebCore.cssomStringOf(&openTag))
        core.appendRaw(&out, isBlock ? "</div>" : "</span>")
    }

    func parentNode(_ node: WebCore.Node) -> WebCore.Node? {
        parentOf(node, policy.useComposedTree)
    }

    /// The range's walk, which writes the nodes between `start` and `end` and answers the last node it closed.
    mutating func serializeNodes(
        _ start: WebCore.Position,
        _ end: WebCore.Position,
        _ namespaces: inout MarkupNamespaces
    ) -> WebCore.Node? {
        assert(!WebCore.styledPositionIsLess(end, start))
        guard let startNode = start.firstNode().get() else {
            return nil
        }
        let composed = policy.useComposedTree
        var pastEnd = end.computeNodeAfterPosition()
        if pastEnd == nil, let container = end.containerNode() {
            pastEnd = nextSkippingChildrenOf(container, composed)
        }

        if policy.highestNodeToBeSerialized == nil {
            policy.highestNodeToBeSerialized = traverseNodesForSerialization(startNode, pastEnd, emit: false, &namespaces)
        }

        if let highest = policy.highestNodeToBeSerialized, let parent = highest.parentNode() {
            policy.wrappingStyle =
                WebCore.styledWrappingStyle(
                    parent,
                    policy.annotate,
                    policy.standardFontFamilySerializationMode
                )
                .get()
        }

        return traverseNodesForSerialization(startNode, pastEnd, emit: true, &namespaces)
    }

    private mutating func enterNode(
        _ node: WebCore.Node,
        emit: Bool,
        depth: inout Int,
        _ cache: inout WebCore.UserSelectNoneStateCache,
        _ namespaces: inout MarkupNamespaces
    ) -> Bool {
        let type = node.nodeType()
        if policy.shouldPreserveMSOList && emit {
            switch policy.appendNodeToPreserveMSOList(&core, &out, node, type) {
            case .writeAsNode:
                startAppendingNode(node, type, &namespaces)
                return false
            case .written:
                return false
            case .notHandled:
                break
            }
        }

        let isDisplayContents = WebCore.styledHasDisplayContents(node)
        if !WebCore.styledHasRenderer(node) && !isDisplayContents
            && WebCore.styledEnclosingSelect(WebCore.styledFirstPositionInOrBeforeNode(node)).get() == nil
        {
            return false
        }

        if WebCore.styledRendererIsSkippedContent(node) {
            return false
        }

        if policy.ignoresUserSelectNone && cache.nodeOnlyContainsUserSelectNone(node) {
            return false
        }

        if emit {
            let alt = WebCore.styledImageAlt(node)
            if !alt.isEmpty() && endsWithSVGExtension(WebCore.styledImageSrc(node)) && containsOnlyEmoji(alt) {
                core.appendRaw(&out, alt)
                return false
            }
        }

        depth += 1
        if emit {
            startAppendingNode(node, type, &namespaces)
        }

        return true
    }

    private mutating func exitNode(
        _ node: WebCore.Node,
        emit: Bool,
        depth: inout Int,
        lastClosed: inout WebCore.Node?,
        _ namespaces: inout MarkupNamespaces
    ) {
        let closing = depth > 0
        if depth > 0 {
            depth -= 1
        }
        if emit {
            if closing {
                endAppendingNode(node, node.nodeType())
            } else {
                wrapWithNode(node, convertBlocksToInlines: false, rangeFullySelectsNode: true, &namespaces)
            }
        }
        lastClosed = node
    }

    private mutating func traverseNodesForSerialization(
        _ startNode: WebCore.Node,
        _ pastEnd: WebCore.Node?,
        emit: Bool,
        _ namespaces: inout MarkupNamespaces
    ) -> WebCore.Node? {
        let composed = policy.useComposedTree
        var cache = WebCore.UserSelectNoneStateCache(composed ? WebCore.ComposedTree : WebCore.Tree)

        policy.inMSOList = false

        var depth = 0
        var lastClosed: WebCore.Node?
        var lastNode: WebCore.Node?
        var current: WebCore.Node? = startNode
        while !sameNode(current, pastEnd), let node = current {
            // How many ancestors the step to `next` passes, which are found again by their parents when they are exited.
            var exitedCount = 0
            var next: WebCore.Node?

            if let child = firstChildOf(node, composed) {
                next = child
            } else {
                exitedCount = advanceToAncestorSibling(node, composed, &next)
            }
            assert(next != nil || pastEnd.map { sameNode(node, $0) || $0.isShadowIncludingDescendantOf(node) } ?? true)

            // Don't write out empty block containers that aren't fully selected.
            if !(WebCore.isBlock(node) && WebCore.canHaveChildrenForEditing(node) && sameNode(next, pastEnd)) {
                var didEnterNode = false
                if !enterNode(node, emit: emit, depth: &depth, &cache, &namespaces) {
                    exitedCount = advanceToAncestorSibling(node, composed, &next)
                } else if !hasChildNodesIn(node, composed) {
                    exitNode(node, emit: emit, depth: &depth, lastClosed: &lastClosed, &namespaces)
                } else {
                    didEnterNode = true
                }

                if let pastEnd, !didEnterNode, next == nil || isDescendant(pastEnd, of: node, composed) {
                    next = pastEnd
                }

                if exitedCount > 0 {
                    var ancestor = parentOf(node, composed)
                    while exitedCount > 0, let exited = ancestor {
                        if depth == 0 && sameNode(next, pastEnd) {
                            break
                        }
                        exitNode(exited, emit: emit, depth: &depth, lastClosed: &lastClosed, &namespaces)
                        exitedCount -= 1
                        ancestor = parentOf(exited, composed)
                    }
                }
            }

            lastNode = node
            current = next
        }

        assert(lastNode != nil || depth == 0)
        if depth > 0, let from = pastEnd ?? lastNode {
            var ancestor = parentOf(from, composed)
            while let candidate = ancestor, depth > 0 {
                exitNode(candidate, emit: emit, depth: &depth, lastClosed: &lastClosed, &namespaces)
                ancestor = parentOf(candidate, composed)
            }
        }

        return lastClosed
    }

    // MARK: What goes around the markup

    func containsOnlyASCII() -> Bool {
        for preceding in policy.reversedPrecedingMarkup where !preceding.containsOnlyASCII() {
            return false
        }
        return out.containsOnlyASCII()
    }

    mutating func prependHeadIfNecessary(_ baseElement: WebCore.Node?, _ namespaces: inout MarkupNamespaces) {
        // On Cocoa platforms, this markup is eventually persisted to the pasteboard and read back as UTF-8 data,
        // so this meta tag is needed for clients that read this data in the future from the pasteboard and load it.
        let shouldAppendMetaCharset = WebCore.styledAppendsMetaCharset() && !containsOnlyASCII()
        if !shouldAppendMetaCharset && baseElement == nil {
            return
        }

        policy.reversedPrecedingMarkup.append(markupASCIIString("</head>"))
        if let baseElement {
            var markupForBase = WTF.StringBuilder()
            policy.appendStyledStartTag(
                &core,
                &markupForBase,
                baseElement,
                addDisplayInline: false,
                rangeFullySelectsNode: false,
                &namespaces
            )
            policy.reversedPrecedingMarkup.append(WebCore.cssomStringOf(&markupForBase))
        }
        if shouldAppendMetaCharset {
            policy.reversedPrecedingMarkup.append(markupASCIIString("<meta charset=\"UTF-8\">"))
        }
        policy.reversedPrecedingMarkup.append(markupASCIIString("<head>"))
    }

    mutating func wrapInBodyTagWithDirectionAttributeIfNecessary(
        _ start: WebCore.VisiblePosition,
        _ end: WebCore.VisiblePosition
    ) {
        if !WebCore.inSameParagraph(start, end) {
            return
        }

        if let highest = policy.highestNodeToBeSerialized, WebCore.styledHTMLElementName(highest) == .HTML_body {
            return
        }

        guard let block = WebCore.styledEnclosingBlock(start.deepEquivalent().containerNode()).get(),
            sameNode(block, WebCore.styledEnclosingBlock(end.deepEquivalent().containerNode()).get()),
            WebCore.styledHasRenderer(block)
        else {
            return
        }

        policy.reversedPrecedingMarkup.append(
            markupASCIIString("<body " + directionAttributeAndValue(WebCore.styledBlockBidiDirection(block)) + ">")
        )
        core.appendRaw(&out, "</body>")
    }

    /// The finished result.
    ///
    /// The markup is what came before the walk, what it wrote, and then the nodes. A NUL is dropped because it is
    /// not visibly rendered to the user.
    consuming func finishStyled() -> WebCore.MarkupSerializationResult {
        var full = WTF.StringBuilder()
        for preceding in policy.reversedPrecedingMarkup.reversed() {
            full.append(preceding)
        }
        full.append(WebCore.cssomStringOf(&out))
        var result = WebCore.MarkupSerializationResult()
        swap(&result, &core.result)
        result.markup = removingNULs(WebCore.cssomStringOf(&full))
        return result
    }
}

// MARK: Entry

private func markupResult(_ markup: WTF.String) -> WebCore.MarkupSerializationResult {
    var result = WebCore.MarkupSerializationResult()
    result.markup = markup
    return result
}

/// serializePreservingVisualAppearance's body: the markup of the range between `start` and `end` that keeps how it looks.
@cxx
@implementation
func serializeStyledMarkup(
    _ start: WebCore.Position,
    _ end: WebCore.Position,
    _ collectNodes: Bool,
    _ resolveURLs: WebCore.ResolveURLs,
    _ serializeComposedTree: Bool,
    _ ignoreUserSelectNone: Bool,
    _ annotate: Bool,
    _ convertBlocksToInlines: Bool,
    _ stripStandardFontFamily: Bool,
    _ preserveMSOList: Bool,
    _ preserveBaseElement: Bool,
    _ preserveDirectionForInlineText: Bool
) -> WebCore.MarkupSerializationResult {
    let interchangeNewline = WebCore.styledInterchangeNewlineMarkup()

    if !WebCore.styledPositionIsLess(start, end) {
        return markupResult(markupASCIIString(""))
    }

    guard let commonAncestor = WebCore.commonInclusiveAncestor(start, end), let document = start.document() else {
        return markupResult(markupASCIIString(""))
    }

    WebCore.styledUpdateLayout(document)

    let visibleStart = WebCore.VisiblePosition(start)
    let visibleEnd = WebCore.VisiblePosition(end)

    let body = WebCore.styledEnclosingBody(WebCore.firstPositionInNode(commonAncestor)).get()
    var fullySelectedRoot: WebCore.Node?
    // FIXME: Do this for all fully selected blocks, not just the body.
    if let body,
        WebCore.VisiblePosition(WebCore.firstPositionInNode(body)) == visibleStart
            && WebCore.VisiblePosition(WebCore.lastPositionInNode(body)) == visibleEnd
    {
        fullySelectedRoot = body
    }
    let needsPositionStyleConversion = body != nil && fullySelectedRoot != nil && WebCore.styledShouldConvertPositionStyleOnCopy(document)

    let specialCommonAncestor = highestAncestorToWrapMarkup(start, end, commonAncestor, annotate: annotate)

    let syntax: WebCore.SerializationSyntax = document.isHTMLDocument() ? .HTML : .XML
    var core = MarkupCore(
        resolveURLs: resolveURLs,
        syntax: syntax,
        serializeShadowRoots: .Explicit,
        input: WebCore.MarkupSerializationInput(),
        result: WebCore.MarkupSerializationResult(),
        collectNodes: collectNodes
    )
    // Styled markup passes no namespaces: qualified names are written as they are, nothing is declared.
    core.usesNamespaces = false
    var namespaces = MarkupNamespaces()
    if syntax == .XML {
        core.xmlAtom = asciiAtom("xml")
        core.xmlnsAtom = asciiAtom("xmlns")
    }

    let policy = StyledMarkupPolicy(
        start: start,
        end: end,
        annotate: annotate,
        highestNodeToBeSerialized: specialCommonAncestor,
        useComposedTree: serializeComposedTree,
        ignoresUserSelectNone: ignoreUserSelectNone && !WebCore.styledNeedsToCopyUserSelectNoneQuirk(document),
        needsPositionStyleConversion: needsPositionStyleConversion,
        standardFontFamilySerializationMode: stripStandardFontFamily ? .Strip : .Keep,
        shouldPreserveMSOList: preserveMSOList,
        preserveDirectionForInlineText: preserveDirectionForInlineText
    )
    var serializer = MarkupSerializer(core: core, policy: policy)

    var adjustedStart = start

    if let pictureElement = WebCore.styledEnclosingPicture(adjustedStart).get() {
        adjustedStart = WebCore.firstPositionInNode(pictureElement)
    }

    if annotate && needInterchangeNewlineAfter(visibleStart) {
        if visibleStart == WebCore.styledPreviousPosition(visibleEnd) {
            return markupResult(interchangeNewline)
        }

        serializer.core.appendRaw(&serializer.out, interchangeNewline)
        adjustedStart = WebCore.styledNextPosition(visibleStart).deepEquivalent()

        if !WebCore.styledPositionIsLess(adjustedStart, end) {
            return markupResult(interchangeNewline)
        }
    }

    let lastClosed = serializer.serializeNodes(adjustedStart, end, &namespaces)

    if let specialCommonAncestor, let lastClosed {
        // Also include all of the ancestors of lastClosed up to this special ancestor.
        var ancestor = serializer.parentNode(lastClosed)
        while let current = ancestor {
            if let root = fullySelectedRoot, sameNode(current, root), !convertBlocksToInlines {
                let fullySelectedRootStyle = styleFromMatchedRulesAndInlineDecl(root)

                // Bring the background attribute over, but not as an attribute because a background attribute on a div
                // appears to have no effect.
                if let fullySelectedRootStyle, let style = fullySelectedRootStyle.style() {
                    if !WebCore.styledHasPropertyValue(style, .BackgroundImage) && WebCore.styledHasBackgroundAttribute(root) {
                        var builder = WTF.StringBuilder()
                        appendASCII(&builder, "url('")
                        builder.append(WebCore.styledBackgroundAttribute(root))
                        appendASCII(&builder, "')")
                        WebCore.styledSetPropertyString(style, .BackgroundImage, WebCore.cssomStringOf(&builder))
                    }

                    // Reset the CSS properties to avoid an assertion error in addStyleMarkup().
                    // This assertion is caused at least when we select all text of a <body> element whose
                    // 'text-decoration' property is "inherit", and copy it.
                    if !propertyMissingOrEqualToNone(style, .TextDecorationLine) {
                        WebCore.styledSetPropertyValueID(style, .TextDecorationLine, .None)
                        WebCore.styledSetPropertyValueID(style, .TextDecorationThickness, .Auto)
                        WebCore.styledSetPropertyValueID(style, .TextDecorationStyle, .Solid)
                        WebCore.styledSetPropertyValueID(style, .TextDecorationColor, .Currentcolor)
                    }
                    if !propertyMissingOrEqualToNone(style, .WebkitTextDecorationsInEffect) {
                        WebCore.styledSetPropertyValueID(style, .WebkitTextDecorationsInEffect, .None)
                    }
                    serializer.wrapWithStyleNode(style, isBlock: true)
                }
            } else {
                // Since this node and all the other ancestors are not in the selection we want to set rangeFullySelectsNode to false
                // so that styles that affect the exterior of the node are not included.
                serializer.wrapWithNode(
                    current,
                    convertBlocksToInlines: convertBlocksToInlines,
                    rangeFullySelectsNode: false,
                    &namespaces
                )
            }
            if collectNodes {
                serializer.core.result.appendNode(current)
            }

            if sameNode(current, specialCommonAncestor) {
                break
            }
            ancestor = serializer.parentNode(current)
        }
    }

    if serializer.policy.needRelativeStyleWrapper && needsPositionStyleConversion {
        if serializer.policy.needClearingDiv {
            serializer.core.appendRaw(&serializer.out, "<div style=\"clear: both;\"></div>")
        }
        if let body, let positionRelativeStyle = styleFromMatchedRulesAndInlineDecl(body),
            let positionStyle = positionRelativeStyle.style()
        {
            WebCore.styledSetPropertyValueID(positionStyle, .Position, .Relative)
            serializer.wrapWithStyleNode(positionStyle, isBlock: true)
        }
    }

    // FIXME: The interchange newline should be placed in the block that it's in, not after all of the content, unconditionally.
    if annotate && needInterchangeNewlineAfter(WebCore.styledPreviousPosition(visibleEnd)) {
        serializer.core.appendRaw(&serializer.out, interchangeNewline)
    }

    if preserveDirectionForInlineText {
        serializer.wrapInBodyTagWithDirectionAttributeIfNecessary(visibleStart, visibleEnd)
    }

    let baseElement = preserveBaseElement ? WebCore.styledFirstBaseElement(document).get() : nil
    serializer.prependHeadIfNecessary(baseElement, &namespaces)

    return serializer.finishStyled()
}
