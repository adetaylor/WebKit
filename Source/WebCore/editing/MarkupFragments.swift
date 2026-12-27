// Copyright (C) 2004-2026 Apple Inc. All rights reserved.
// Copyright (C) 2008, 2009, 2010 Google Inc. All rights reserved.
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
// THIS SOFTWARE IS PROVIDED BY APPLE INC. ``AS IS'' AND ANY
// EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
// IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
// CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
// EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
// PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
// PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
// OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
// OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

internal import WebCore_Private.Core.ContainerNode
internal import WebCore_Private.Core.Document
internal import WebCore_Private.Core.DocumentFragment
internal import WebCore_Private.Core.Editing
internal import WebCore_Private.Core.Element
internal import WebCore_Private.Core.HTMLBRElement
internal import WebCore_Private.Core.HTMLBodyElement
internal import WebCore_Private.Core.HTMLImageElement
internal import WebCore_Private.Core.MarkupFragmentReads
internal import WebCore_Private.Core.MarkupSerializationReads
internal import WebCore_Private.Core.MarkupSerializationTypes
internal import WebCore_Private.Core.MarkupStyledReads
internal import WebCore_Private.Core.Node
internal import WebCore_Private.Core.PasteboardItemInfo
internal import WebCore_Private.Core.Text
internal import WebCore_Private.Core.markup
internal import wtf.Core.Stopwatch

// Defines the types the operators in WebCore's headers use.
#if canImport(JavaScriptCore_Private) // Not a module outside Apple platforms, where the headers are textual.
internal import JavaScriptCore_Private.Cxx.Snippet
internal import JavaScriptCore_Private.Cxx.DOMJITCallDOMGetterSnippet
internal import JavaScriptCore_Private.Cxx.WasmInstanceAnchor
internal import JavaScriptCore_Private.Cxx.WasmCalleeGroup
internal import JavaScriptCore_Private.Cxx.WasmModule
internal import JavaScriptCore_Private.Cxx.WasmModuleDebugInfo
#endif

// MARK: - String helpers

private let tabCharacter: UInt16 = 0x09
private let newlineCharacter: UInt16 = 0x0A

/// The UTF-16 code units of `string`.
private func utf16Units(_ string: WTF.String) -> [UInt16] {
    var units: [UInt16] = []
    if string.is8Bit() {
        let source: Span<WTF.Latin1Character> = string.span8()
        for index in source.indices { units.append(UInt16(source[index].value)) }
    } else {
        let source: Span<UInt16> = string.checkedSpan16()
        for index in source.indices { units.append(source[index]) }
    }
    return units
}

private func makeString(_ units: [UInt16]) -> WTF.String {
    WTF.makeStringFromUTF16Characters(units.span)
}

/// `String::splitAllowingEmptyEntries(separator)`: every entry, empty ones included; an empty string gives one entry.
private func splitAllowingEmptyEntries(_ units: [UInt16], separator: UInt16) -> [[UInt16]] {
    var entries: [[UInt16]] = []
    var current: [UInt16] = []
    for unit in units {
        if unit == separator {
            entries.append(current)
            current = []
        } else {
            current.append(unit)
        }
    }
    entries.append(current)
    return entries
}

// MARK: - Simple builders

/// urlToMarkup: an anchor to `url` titled `title`, whose text is escaped for PCDATA.
@cxx
@implementation
func urlToMarkupSwift(_ url: WTF.URL, _ title: WTF.String) -> WTF.String {
    anchorMarkup(WebCore.fragmentURLString(url), title)
}

/// documentTypeString: the serialized doctype of `document`, or the empty string without one.
@cxx
@implementation
func documentTypeStringSwift(_ document: borrowing WebCore.Document) -> WTF.String {
    guard let documentType = document.doctype() else { return makeEmptyString() }
    return serializeFragmentMarkup(
        documentType,
        .SubtreeIncludingNode,
        false,
        .NoExcludingURLsForPrivacy,
        WebCore.OptionalSerializationSyntax(),
        .Explicit,
        WebCore.MarkupSerializationInput()
    )
    .markup
}

/// isPlainTextMarkup: whether `node` is a div of the shape createFragmentFromText makes.
@cxx
@implementation
func isPlainTextMarkupSwift(_ node: WebCore.Node?) -> Bool {
    guard let node, WebCore.fragmentIsHTMLDivElement(node), !WebCore.fragmentHasAttributes(node) else { return false }
    guard let firstChild = node.firstChild() else { return false }
    guard let secondChild = firstChild.nextSibling() else { return WebCore.styledIsText(firstChild) || firstChild.firstChild() != nil }
    if secondChild.nextSibling() != nil { return false }
    return WebCore.fragmentHasTabSpanParent(firstChild.firstChild()) && WebCore.styledIsText(secondChild)
}

/// fillContainerFromString: `string` as text in `container`, tabs as tab spans and runs of spaces rebalanced.
private func fillContainerFromString(_ container: WebCore.ContainerNode, _ string: WTF.String) {
    let document = container.document()
    if string.isEmpty() {
        WebCore.fragmentAppendChild(container, WebCore.createBlockPlaceholderElement(document).get())
        return
    }
    let entries = splitAllowingEmptyEntries(utf16Units(string), separator: tabCharacter)
    var tabText: [UInt16] = []
    for (i, entry) in entries.enumerated() {
        let isFirst = i == 0
        let isLast = i + 1 == entries.count
        // The non-tab textual part.
        if !entry.isEmpty {
            if !tabText.isEmpty {
                WebCore.fragmentAppendChild(container, WebCore.createTabSpanElement(document, consuming: makeString(tabText)).get())
                tabText = []
            }
            let text = WebCore.stringWithRebalancedWhitespace(makeString(entry), isFirst, isLast)
            WebCore.fragmentAppendChild(container, WebCore.Text.create(document, consuming: text).get())
        }
        // There is a tab after every entry but the last; the last entry flushes the pending tabs.
        if !isLast {
            tabText.append(tabCharacter)
        } else if !tabText.isEmpty {
            WebCore.fragmentAppendChild(container, WebCore.createTabSpanElement(document, consuming: makeString(tabText)).get())
        }
    }
}

// MARK: - URL rewriting

/// One attribute change of the rewriting walks, applied after the walk so the tree does not change under it.
private struct AttributeChange {
    let element: WebCore.Node
    let prefix: WTF.AtomString
    let localName: WTF.AtomString
    let namespaceURI: WTF.AtomString
    let value: WTF.String
}

/// The nodes below `fragment` in tree order that `keep` accepts.
private func descendants(of fragment: WebCore.DocumentFragment, where keep: (WebCore.Node) -> Bool) -> [WebCore.Node] {
    var result: [WebCore.Node] = []
    var current = fragment.firstChild()
    while let node = current {
        if keep(node) { result.append(node) }
        if let child = node.firstChild() {
            current = child
            continue
        }
        var climbing: WebCore.Node? = node
        current = nil
        while let ascending = climbing {
            if ascending.isSameNode(fragment) { break }
            if let sibling = ascending.nextSibling() {
                current = sibling
                break
            }
            climbing = ascending.parentNode()
        }
    }
    return result
}

private func descendantElementsWithAttributes(of fragment: WebCore.DocumentFragment) -> [WebCore.Node] {
    descendants(of: fragment) { WebCore.markupAttributeCount($0) > 0 }
}

private func apply(_ changes: [AttributeChange]) {
    for change in changes {
        WebCore.fragmentSetAttribute(change.element, change.prefix, change.localName, change.namespaceURI, change.value)
    }
}

/// completeURLs: completes the URL attribute values of the elements of a fragment against a base URL.
private func completeURLs(_ fragment: WebCore.DocumentFragment, _ baseURL: WTF.String) {
    let parsedBaseURL = WebCore.fragmentParseBaseURL(baseURL)
    var changes: [AttributeChange] = []
    for element in descendantElementsWithAttributes(of: fragment) {
        for index in 0..<WebCore.markupAttributeCount(element) {
            if !WebCore.fragmentAttributeContainsURL(element, index) || WebCore.markupAttributeValue(element, index).isEmpty() { continue }
            changes.append(
                AttributeChange(
                    element: element,
                    prefix: WebCore.markupAttributePrefix(element, index),
                    localName: WebCore.markupAttributeLocalName(element, index),
                    namespaceURI: WebCore.markupAttributeNamespaceURI(element, index),
                    value: WebCore.fragmentCompletedURLAttributeValue(element, index, parsedBaseURL)
                )
            )
        }
    }
    apply(changes)
}

/// replaceSubresourceURLs: replaces the URL attribute values of a fragment that a map names.
@cxx
@implementation
func replaceSubresourceURLsInFragment(_ fragment: WebCore.RefDocumentFragment, _ replacements: WebCore.HashMapAtomStringAtomString) {
    var changes: [AttributeChange] = []
    for element in descendantElementsWithAttributes(of: fragment.get()) {
        for index in 0..<WebCore.markupAttributeCount(element) {
            if !WebCore.fragmentAttributeContainsURL(element, index) || WebCore.markupAttributeValue(element, index).isEmpty() { continue }
            let replacement = WebCore.fragmentReplacementURL(replacements, WebCore.markupAttributeValue(element, index))
            if replacement.isNull() { continue }
            changes.append(
                AttributeChange(
                    element: element,
                    prefix: WebCore.markupAttributePrefix(element, index),
                    localName: WebCore.markupAttributeLocalName(element, index),
                    namespaceURI: WebCore.markupAttributeNamespaceURI(element, index),
                    value: replacement
                )
            )
        }
    }
    apply(changes)
}

// MARK: - Fragments from markup

/// createFragmentFromMarkup: `markup` parsed as the children of a body, with URLs completed against `baseURL` when it
/// differs from the document's.
@cxx
@implementation
func createFragmentFromMarkupSwift(
    _ document: borrowing WebCore.Document,
    _ markup: WTF.String,
    _ baseURL: WTF.String,
    _ policy: WebCore.OptionSetParserContentPolicy
) -> WebCore.RefDocumentFragment {
    let fakeBody = WebCore.HTMLBodyElement.create(document)
    let fragment = WebCore.DocumentFragment.create(document)
    fragment.get().parseHTML(markup, fakeBody.get(), policy, nil)
    restoreAttachmentElementsInFragment(fragment.get())
    if !baseURL.isEmpty() && !WebCore.fragmentBaseURLIsAboutBlank(baseURL) && !WebCore.fragmentBaseURLIsDocumentBaseURL(document, baseURL) {
        completeURLs(fragment.get(), baseURL)
    }
    return fragment
}

/// restoreAttachmentElementsInFragment: attachment elements get their file back and the temporary attributes the styled
/// serialization wrote go; images and sources that name an attachment get the attachment element.
private func restoreAttachmentElementsInFragment(_ fragment: WebCore.DocumentFragment) {
    #if ENABLE_ATTACHMENT_ELEMENT
    if !WebCore.styledAttachmentElementsEnabled() { return }
    let document = fragment.document()

    for attachment in descendants(of: fragment, where: { WebCore.styledIsAttachmentElement($0) }) {
        WebCore.fragmentSetAttachmentUniqueIdentifier(attachment, WebCore.fragmentAttachmentIdentifier(attachment))
        let path = WebCore.fragmentAttachmentPath(attachment)
        let blobURL = WebCore.fragmentAttachmentBlobURL(attachment)
        if !path.isEmpty() {
            WebCore.fragmentSetAttachmentFileFromPath(attachment, document, path)
        } else if !blobURL.isEmpty() {
            WebCore.fragmentSetAttachmentFileFromBlobURL(attachment, document, blobURL)
        }
        WebCore.fragmentRemoveAttachmentTemporaryAttributes(attachment)
    }

    // The images, then the sources.
    let images = descendants(of: fragment, where: { WebCore.fragmentIsHTMLImageElement($0) })
    let sources = descendants(of: fragment, where: { WebCore.fragmentIsHTMLSourceElement($0) })
    for element in images + sources {
        let identifier = WebCore.fragmentAttachmentIdentifier(element)
        if identifier.isEmpty() { continue }
        WebCore.fragmentAssociateAttachmentElement(element, document, identifier)
    }
    #endif
}

// MARK: - Fragments from text

/// createFragmentFromText for the context whose start is (`container`, `offset`): `text` as inline text, or as
/// paragraphs the enclosing block's way.
@cxx
@implementation
func createFragmentFromTextInContext(
    _ container: borrowing WebCore.Node,
    _ offset: UInt32,
    _ text: WTF.String
) -> WebCore.RefDocumentFragment {
    let document = container.document()
    let fragmentRef = document.createDocumentFragment()
    let fragment = fragmentRef.get()
    if text.isEmpty() { return fragmentRef }

    let string = WTF.makeStringBySimplifyingNewLines(text)

    func appendInterchangeNewline() {
        let element = WebCore.HTMLBRElement.create(document)
        WebCore.fragmentMarkInterchangeNewline(element.get())
        WebCore.fragmentAppendChild(fragment, element.get())
    }

    let units = utf16Units(string)

    if WebCore.fragmentContextPreservesNewline(container, offset) {
        let endsWithNewline = units.last == newlineCharacter
        WebCore.fragmentAppendChild(fragment, WebCore.Text.create(document, consuming: string).get())
        if endsWithNewline { appendInterchangeNewline() }
        return fragmentRef
    }

    // A string with no newlines gets added inline, rather than being put into a paragraph.
    if !units.contains(newlineCharacter) {
        fillContainerFromString(fragment, string)
        return fragmentRef
    }

    if units.count == 1 {
        // This is a single newline char, thus just create one HTMLBRElement.
        appendInterchangeNewline()
        return fragmentRef
    }

    // Break string into paragraphs. Extra line breaks turn into empty paragraphs.
    let block = WebCore.fragmentEnclosingBlock(container, offset).get()
    var useClonesOfEnclosingBlock = false
    if let block {
        useClonesOfEnclosingBlock =
            !WebCore.fragmentIsBodyElement(block)
            && !WebCore.fragmentIsHTMLTagElement(block)
            // Avoid using table as paragraphs due to its special treatment in Position::upstream/downstream.
            && !WebCore.fragmentIsRenderedTable(block)
            && !WebCore.fragmentIsEditableRoot(block, container, offset)
    }
    let useLineBreak = WebCore.fragmentInTextFormControl(container, offset)

    let lines = splitAllowingEmptyEntries(units, separator: newlineCharacter)
    for (i, line) in lines.enumerated() {
        if line.isEmpty && i + 1 == lines.count {
            // For last line, use the "magic BR" rather than a P.
            appendInterchangeNewline()
        } else if useLineBreak {
            let element = WebCore.HTMLBRElement.create(document)
            fillContainerFromString(fragment, makeString(line))
            WebCore.fragmentAppendChild(fragment, element.get())
        } else {
            if useClonesOfEnclosingBlock, let block {
                let element = block.cloneElementWithoutChildren(document, nil)
                fillContainerFromString(element.get(), makeString(line))
                WebCore.fragmentAppendChild(fragment, element.get())
            } else {
                let element = WebCore.createDefaultParagraphElement(document)
                fillContainerFromString(element.get(), makeString(line))
                WebCore.fragmentAppendChild(fragment, element.get())
            }
        }
    }
    return fragmentRef
}

// MARK: - Fragments for other sources

/// `source` parsed into a fragment of `document` as HTML, plain text or XML according to `mimeType`; null when the XML
/// does not parse.
func createFragmentForTransformToFragment(
    _ document: borrowing WebCore.Document,
    _ source: WTF.String,
    _ mimeType: WTF.String
) -> WebCore.RefPtrDocumentFragment {
    let fragmentRef = document.createDocumentFragment()
    let fragment = fragmentRef.get()
    if WebCore.fragmentMIMETypeIsHTML(mimeType) {
        // As far as I can tell, there isn't a spec for how transformToFragment is supposed to work.
        // Based on the documentation I can find, it looks like we want to start parsing the fragment in the InBody insertion mode.
        // Unfortunately, that's an implementation detail of the parser.
        // We achieve that effect here by passing in a fake body element as context for the fragment.
        let fakeBody = WebCore.HTMLBodyElement.create(document)
        fragment.parseHTML(source, fakeBody.get(), WebCore.fragmentTransformToFragmentPolicy(), nil)
    } else if WebCore.fragmentMIMETypeIsPlainText(mimeType) {
        WebCore.fragmentParserAppendText(fragment, WebCore.Text.create(document, consuming: source).get())
    } else if !fragment.parseXML(source, nil, WebCore.fragmentTransformToFragmentPolicy()) {
        return WebCore.RefPtrDocumentFragment()
    }

    // FIXME: Do we need to mess with URLs here?

    return WebCore.RefPtrDocumentFragment(fragment)
}

/// createFragmentForImageAndURL: a fragment holding an image of `url`, at the preferred size where it has one.
@cxx
@implementation
func createFragmentForImageAndURLSwift(
    _ document: borrowing WebCore.Document,
    _ url: WTF.String,
    _ preferredSize: WebCore.PresentationSize
) -> WebCore.RefDocumentFragment {
    let image = WebCore.HTMLImageElement.create(document)
    WebCore.fragmentSetSrcAttribute(image.get(), url)
    if WebCore.fragmentHasPresentationWidth(preferredSize) {
        WebCore.fragmentSetWidthAttribute(image.get(), WebCore.fragmentPresentationWidth(preferredSize))
    }
    if WebCore.fragmentHasPresentationHeight(preferredSize) {
        WebCore.fragmentSetHeightAttribute(image.get(), WebCore.fragmentPresentationHeight(preferredSize))
    }
    let fragment = document.createDocumentFragment()
    WebCore.fragmentAppendChild(fragment.get(), image.get())
    return fragment
}

// MARK: - Fragments for innerHTML and contextual ranges

/// createFragmentForMarkup: `markup` parsed with `contextElement` as the context into a new fragment, or the
/// document's reusable one, or null when XML does not parse (a SyntaxError).
private func createFragmentForMarkup(
    _ contextElement: WebCore.Element,
    _ markup: WTF.String,
    reusingFragment: Bool,
    _ policy: WebCore.OptionSetParserContentPolicy,
    _ registry: WebCore.CustomElementRegistry?,
    usesNullRegistry: Bool
) -> WebCore.RefPtrDocumentFragment {
    let document =
        WebCore.markupIsTemplateElement(contextElement)
        ? contextElement.document().ensureTemplateDocument() : contextElement.document()
    let fragmentRef = reusingFragment ? document.documentFragmentForInnerOuterHTML() : WebCore.DocumentFragment.create(document)
    let fragment = fragmentRef.get()

    if usesNullRegistry {
        fragment.setUsesNullCustomElementRegistry()
    } else {
        fragment.resetCustomElementRegistryType()
    }

    if document.isHTMLDocument() || WebCore.fragmentPolicyAlwaysParsesAsHTML(policy) {
        fragment.parseHTML(markup, contextElement, policy, registry)
        return WebCore.RefPtrDocumentFragment(fragment)
    }
    if !fragment.parseXML(markup, contextElement, policy) { return WebCore.RefPtrDocumentFragment() }
    return WebCore.RefPtrDocumentFragment(fragment)
}

/// createFragmentForInnerOuterHTML: the fragment of the markup in a context element, or null for a SyntaxError.
@cxx
@implementation
func createFragmentForInnerOuterHTMLOrNull(
    _ contextElement: borrowing WebCore.Element,
    _ markup: WTF.String,
    _ policy: WebCore.OptionSetParserContentPolicy,
    _ registry: WebCore.CustomElementRegistry?,
    _ usesNullRegistry: Bool
) -> WebCore.RefPtrDocumentFragment {
    createFragmentForMarkup(contextElement, markup, reusingFragment: true, policy, registry, usesNullRegistry: usesNullRegistry)
}

/// The html, head and body elements below `container`, html first and then what it holds.
private func collectElementsToRemoveFromFragment(_ container: WebCore.ContainerNode) -> [WebCore.Node] {
    var toRemove: [WebCore.Node] = []
    var child = container.firstChild()
    while let node = child {
        child = node.nextSibling()
        guard WebCore.fragmentIsHTMLElement(node) else { continue }
        if WebCore.fragmentIsHTMLHtmlElement(node) {
            toRemove.append(node)
            toRemove.append(contentsOf: collectElementsToRemoveFromFragment(WebCore.fragmentAsContainer(node)))
            continue
        }
        if WebCore.fragmentIsHTMLHeadOrBodyElement(node) { toRemove.append(node) }
    }
    return toRemove
}

private func removeElementFromFragmentPreservingChildren(_ fragment: WebCore.DocumentFragment, _ element: WebCore.Node) {
    var child = element.firstChild()
    while let node = child {
        child = node.nextSibling()
        WebCore.fragmentRemoveChild(WebCore.fragmentAsContainer(element), node)
        WebCore.fragmentInsertBefore(fragment, node, element)
    }
    WebCore.fragmentRemoveChild(fragment, element)
}

/// createContextualFragment: the fragment of the markup in a context element, minus any html, head and body
/// elements, or null for a SyntaxError.
@cxx
@implementation
func createContextualFragmentOrNull(
    _ element: borrowing WebCore.Element,
    _ markup: WTF.String,
    _ policy: WebCore.OptionSetParserContentPolicy
) -> WebCore.RefPtrDocumentFragment {
    let usesNullRegistry = WebCore.fragmentContextUsesNullRegistry(element)
    let registry = WebCore.fragmentContextRegistry(element)
    let result = createFragmentForMarkup(
        element,
        markup,
        reusingFragment: false,
        policy,
        registry.get(),
        usesNullRegistry: usesNullRegistry
    )
    guard let fragment = result.get() else { return result }

    // Pop the html and body elements and remove the head, to accommodate a complete HTML document passed to make the
    // child of an element.
    for node in collectElementsToRemoveFromFragment(fragment) {
        removeElementFromFragmentPreservingChildren(fragment, node)
    }
    return result
}
