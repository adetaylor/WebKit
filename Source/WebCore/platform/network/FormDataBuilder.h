/*
 * Copyright (C) 2008 Torch Mobile Inc. All rights reserved. (http://www.torchmobile.com/)
 * Copyright (C) 2017 Apple Inc. All rights reserved.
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
 *
 */

#pragma once

#include "FormData.h"
#include <pal/text/TextEncoding.h>
#include <wtf/Forward.h>

namespace WebCore::FormDataBuilder {

using Bytes = Vector<uint8_t>;

// Helper functions used by HTMLFormElement for multi-part form data.
WEBCORE_EXPORT Bytes generateUniqueBoundaryString();
WEBCORE_EXPORT Bytes beginMultiPartHeader(Bytes boundary, Bytes name);
WEBCORE_EXPORT Bytes addBoundaryToMultiPartHeader(Bytes boundary, bool isLastBoundary = false);
WEBCORE_EXPORT Bytes addFilenameToMultiPartHeader(PAL::TextEncoding, String filename);
WEBCORE_EXPORT Bytes addContentTypeToMultiPartHeader(ASCIICString mimeType);
WEBCORE_EXPORT Bytes finishMultiPartHeader();

// Helper functions used by HTMLFormElement for non-multi-part form data.
WEBCORE_EXPORT Bytes addKeyValuePairAsFormData(bool isFirstPair, Bytes key, Bytes value, FormData::EncodingType = FormData::EncodingType::FormURLEncoded);
WEBCORE_EXPORT Bytes encodeStringAsFormData(UTF8CString);

}
