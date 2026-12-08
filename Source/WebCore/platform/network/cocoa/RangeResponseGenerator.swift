// Copyright (C) 2021-2026 Apple Inc. All rights reserved.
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

internal import WebCore_Private.Core.HTTPHeaderNames
internal import WebCore_Private.Core.HTTPStatusCodes
internal import WebCore_Private.Core.ParsedContentRange
internal import WebCore_Private.Core.ResourceResponse
internal import WebCore_Private.Core.ResourceResponseBase
internal import WebCore_Private.Core.SecurityPoliciesSwiftTypes
internal import WebCore_Private.HTTPHeaderParsersTypes
internal import wtf.Core.StdLibExtras
internal import wtf.Core.Stopwatch
internal import wtf.Core.text.WTFString

// Swift operators import every visible C++ operator of the same name; these modules define reference types that some of
// them name (rdar://192229293).
#if canImport(JavaScriptCore_Private) // Not a module outside Apple platforms, where the headers are textual.
internal import JavaScriptCore_Private.Cxx.DOMJITCallDOMGetterSnippet
internal import JavaScriptCore_Private.Cxx.Snippet
internal import JavaScriptCore_Private.Cxx.WasmCalleeGroup
internal import JavaScriptCore_Private.Cxx.WasmInstanceAnchor
internal import JavaScriptCore_Private.Cxx.WasmModule
internal import JavaScriptCore_Private.Cxx.WasmModuleDebugInfo
#endif

// AVFoundation always sends closed ranges (e.g., "bytes=0-1"), so reject the others.
@_expose(Cxx)
func rangeResponseResolvedRange(_ rangeHeader: consuming WTF.String) -> WebCore.HTTPHeaderRangeResult {
    let bytes: Span<UInt8> = WebCore.securityPoliciesSpan8(rangeHeader)
    let range =
        !bytes.isEmpty
        ? httpRangeValue(bytes, allowWhitespace: false)
        : httpRangeValue(rangeHeader.checkedSpan16(), allowWhitespace: false)
    guard range.isValid, let start = range.start, let end = range.end else {
        return WebCore.HTTPHeaderRangeResult(start: 0, end: 0, isValid: false, hasStart: false, hasEnd: false)
    }
    return WebCore.HTTPHeaderRangeResult(start: start, end: end, isValid: true, hasStart: true, hasEnd: true)
}

@_expose(Cxx)
func rangeResponseSynthesizedResponse(
    _ originalResponse: consuming WebCore.ResourceResponse,
    _ begin: UInt64,
    _ end: UInt64,
    _ hasTotalContentLength: Bool,
    _ totalContentLength: UInt
) -> WebCore.ResourceResponse {
    let total = hasTotalContentLength ? "\(totalContentLength)" : "*"
    let contentRange = Array("bytes \(begin)-\(end)/\(total)".utf8)
    let contentLength = Array("\(end &- begin &+ 1)".utf8)
    originalResponse.setHTTPHeaderField(WebCore.HTTPHeaderName.ContentRange, WTF.makeStringFromLatin1Characters(contentRange.span))
    originalResponse.setHTTPHeaderField(WebCore.HTTPHeaderName.ContentLength, WTF.makeStringFromLatin1Characters(contentLength.span))
    originalResponse.setHTTPStatusCode(WebCore.httpStatus206PartialContent)
    // Values from setHTTPStatusCode and setHTTPHeaderField are not reflected in the newly generated response without this.
    originalResponse.initNSURLResponse()
    return originalResponse
}
