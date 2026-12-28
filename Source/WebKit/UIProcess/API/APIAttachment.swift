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
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
// THE POSSIBILITY OF SUCH DAMAGE.

internal import Foundation
internal import UniformTypeIdentifiers
internal import WebKit_Internal

#if ENABLE_ATTACHMENT_ELEMENT
extension API.Attachment {
    @cxx
    @implementation
    func owningProcess() -> API.WebProcessProxyRefPtr {
        guard let process = m_owningProcess.get() else {
            return API.WebProcessProxyRefPtr()
        }
        return API.WebProcessProxyRefPtr(process)
    }

    @cxx
    @implementation
    func setOwningProcess(_ process: WebKit.WebProcessProxy) {
        m_owningProcess = API.WebProcessProxyWeakPtr(process)
    }

    @cxx
    @implementation
    func updateAttributes(_ completion: API.UpdateAttributesCompletion) {
        var callback = completion.take()
        guard let webPage = m_webPage.get() else {
            callback()
            return
        }
        if webPage.willUpdateAttachmentAttributes(self) == .No {
            callback()
            return
        }
        webPage.updateAttachmentAttributes(self, consuming: callback)
    }

    @cxx
    @implementation
    func mimeType() -> WTF.String {
        let contentType = contentTypeOrInferredFromFileExtension()
        if contentType.isEmpty {
            return WTF.String()
        }
        if let type = UTType(contentType), type.isDeclared || type.isDynamic {
            return WTF.String(nullableNSString: type.preferredMIMEType)
        }
        return WTF.String(contentType)
    }

    @cxx
    @implementation
    func utiType() -> WTF.String {
        let contentType = contentTypeOrInferredFromFileExtension()
        if contentType.isEmpty {
            return WTF.String()
        }
        if let type = UTType(contentType), type.isDeclared || type.isDynamic {
            return WTF.String(contentType)
        }
        return WTF.String(nullableNSString: UTType(mimeType: contentType)?.identifier)
    }

    private func contentTypeOrInferredFromFileExtension() -> Swift.String {
        if !m_contentType.isEmpty() {
            return m_contentType.description
        }
        return mimeTypeInferredFromFileExtension().description
    }
}
#endif
