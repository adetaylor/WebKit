/*
 * This file is part of the XSL implementation.
 *
 * Copyright (C) 2004-2017 Apple Inc. All rights reserved.
 *
 * This library is free software; you can redistribute it and/or
 * modify it under the terms of the GNU Library General Public
 * License as published by the Free Software Foundation; either
 * version 2 of the License, or (at your option) any later version.
 *
 * This library is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
 * Library General Public License for more details.
 *
 * You should have received a copy of the GNU Library General Public License
 * along with this library; see the file COPYING.LIB.  If not, write to
 * the Free Software Foundation, Inc., 51 Franklin Street, Fifth Floor,
 * Boston, MA 02110-1301, USA.
 */

#include "config.h"
#include "XSLImportRule.h"

#if ENABLE(XSLT)

#include "CachedXSLStyleSheet.h"
#include "CachedResourceLoader.h"
#include "CachedResourceRequest.h"
#include "Document.h"
#include <wtf/TZoneMallocInlines.h>

namespace WebCore {

WTF_MAKE_TZONE_ALLOCATED_IMPL(XSLImportRule);

Ref<XSLImportRule> XSLImportRule::create(XSLStyleSheet& parentSheet, const String& href)
{
    return adoptRef(*new XSLImportRule(parentSheet, href));
}

XSLImportRule::XSLImportRule(XSLStyleSheet& parent, const String& href)
    : m_parentStyleSheet(parent)
    , m_strHref(href)
{
}

XSLImportRule::~XSLImportRule()
{
    if (m_styleSheet)
        styleSheet()->setParentStyleSheet(nullptr);

    if (m_cachedSheet)
        protect(m_cachedSheet)->removeClient(*this);
}

void XSLImportRule::setXSLStyleSheet(const String& href, const URL& baseURL, const String& sheet)
{
    // FIXME: parentStyleSheet() should never be null here.
    RefPtr parent = parentStyleSheet();
    applyStyleSheet(href, baseURL, sheet, parent.get());

    if (parent)
        parent->checkLoaded();
}

String XSLImportRule::absoluteHref() const
{
    return URL(protect(parentStyleSheet())->baseURL(), m_strHref).string();
}

void XSLImportRule::requestSheet(CachedResourceLoader& cachedResourceLoader, String absHref)
{
    if (m_cachedSheet)
        protect(m_cachedSheet)->removeClient(*this);

    auto options = CachedResourceLoader::defaultCachedResourceOptions();
    options.mode = FetchOptions::Mode::SameOrigin;
    if (auto result = cachedResourceLoader.requestXSLStyleSheet({ ResourceRequest(protect(cachedResourceLoader.document())->encodingParseURL(absHref)), options }))
        m_cachedSheet = WTF::move(result.value());
    else
        m_cachedSheet = nullptr;

    if (m_cachedSheet) {
        protect(m_cachedSheet)->addClient(*this);

        // If the imported sheet is in the cache, then setXSLStyleSheet gets called,
        // and the sheet even gets parsed (via parseString).  In this case we have
        // loaded (even if our subresources haven't), so if we have a stylesheet after
        // checking the cache, then we've clearly loaded.
        if (!m_styleSheet)
            m_loading = true;
    }
}

} // namespace WebCore

#endif // ENABLE(XSLT)
