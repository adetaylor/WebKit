/*
 * Copyright (C) 2015-2021 Apple Inc. All rights reserved.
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
#include "ContentExtension.h"

#include "CSSParserContext.h"
#include "CompiledContentExtension.h"
#include "ContentExtensionParser.h"
#include "ContentExtensionsBackend.h"
#include "ProcessWarming.h"
#include "StyleSheetContents.h"
#include <wtf/text/MakeString.h>

#if ENABLE(CONTENT_EXTENSIONS)

namespace WebCore::ContentExtensions {

Ref<ContentExtension> ContentExtension::create(const String& identifier, Ref<CompiledContentExtension>&& compiledExtension, URL&& extensionBaseURL, ShouldCompileCSS shouldCompileCSS)
{
    Ref contentExtension = adoptRef(*new ContentExtension(identifier, WTF::move(compiledExtension), WTF::move(extensionBaseURL)));
    contentExtension->m_universalActions = contentExtension->actionsMatchingEverything();
    if (shouldCompileCSS == ShouldCompileCSS::Yes)
        contentExtension->compileGlobalDisplayNoneStyleSheet();
    contentExtension->m_universalActions.shrinkToFit();
    return contentExtension;
}

ContentExtension::ContentExtension(const String& identifier, Ref<CompiledContentExtension>&& compiledExtension, URL&& extensionBaseURL)
    : m_identifier(identifier)
    , m_compiledExtension(WTF::move(compiledExtension))
    , m_extensionBaseURL(WTF::move(extensionBaseURL))
{
}

std::span<const uint8_t> ContentExtensionMatchingData::urlFiltersBytecode() const
{
    return m_contentExtension->compiledExtension().urlFiltersBytecode();
}

std::span<const uint8_t> ContentExtensionMatchingData::topURLFiltersBytecode() const
{
    return m_contentExtension->compiledExtension().topURLFiltersBytecode();
}

std::span<const uint8_t> ContentExtensionMatchingData::frameURLFiltersBytecode() const
{
    return m_contentExtension->compiledExtension().frameURLFiltersBytecode();
}

std::span<const uint8_t> ContentExtensionMatchingData::serializedActions() const
{
    return m_contentExtension->compiledExtension().serializedActions();
}

StyleSheetContents* ContentExtension::globalDisplayNoneStyleSheet()
{
    return m_globalDisplayNoneStyleSheet.get();
}

void ContentExtension::compileGlobalDisplayNoneStyleSheet()
{
    ProcessWarming::initializeNames();

    auto selectors = globalDisplayNoneSelectors();
    if (selectors.selectors.isEmpty())
        return;

    Ref styleSheet = StyleSheetContents::create(contentExtensionCSSParserContext());
    styleSheet->setIsUserStyleSheet(true);
    if (styleSheet->parseString(makeString(selectors.selectors, '{', ContentExtensionsBackend::displayNoneCSSRule(), '}')))
        lazyInitialize(m_globalDisplayNoneStyleSheet, WTF::move(styleSheet));

    // These actions don't need to be applied individually any more. They will all be applied to every page as a precompiled style sheet.
    m_universalActions = WTF::move(selectors.remainingUniversalActions);
}

} // namespace WebCore::ContentExtensions

#endif // ENABLE(CONTENT_EXTENSIONS)
