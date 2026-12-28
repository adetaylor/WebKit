/*
 * Copyright (C) 2010 Apple Inc. All rights reserved.
 * Copyright (C) 2012 Samsung Electronics. All rights reserved.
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
#include "APIOpenPanelParameters.h"

#include "APIArray.h"
#include "APIString.h"
#include <WebCore/MIMETypeRegistry.h>
#include <wtf/Vector.h>

namespace API {
using namespace WebCore;

// FIXME: (rdar://193738475) Swift never uses a C++ class's operator new, so this factory is made here.
Ref<OpenPanelParameters> OpenPanelParameters::create(const FileChooserSettings& settings)
{
    return adoptRef(*new OpenPanelParameters(settings));
}

// FIXME: (rdar://192229333) Swift cannot implement a C++ constructor.
OpenPanelParameters::OpenPanelParameters(const FileChooserSettings& settings)
    : m_settings(settings)
{
}

// FIXME: (rdar://192229333) Swift cannot implement a C++ destructor.
OpenPanelParameters::~OpenPanelParameters() = default;

} // namespace WebCore
