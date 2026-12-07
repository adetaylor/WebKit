// Copyright (C) 2015 Apple Inc. All rights reserved.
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

internal import WebKit_Internal

// The result type is spelled `UInt32`, not `WKTypeID`: the function must be public to be exported from WebKit as the
// C header declares it, and a public signature cannot use a type from an internal import.
#if ENABLE_CONTENT_EXTENSIONS
// swift-format-ignore: AlwaysUseLowerCamelCase
/// The C API's type ID of the content rule list store.
@c
@implementation
public func WKUserContentExtensionStoreGetTypeID() -> UInt32 {
    UInt32(API.ContentRuleListStore.APIType.rawValue)
}

/// The C API's result for the value of a store operation's error code, 0 for no error.
///
/// Only the value's low byte is read (`API::ContentRuleListStore::Error` is a `uint8_t` enumeration), so a compile's
/// `ContentExtensionError::JSONInvalid` (1) is `kWKUserContentExtensionStoreLookupFailed`.
@cxx
@implementation
func toUserContentExtensionStoreResult(_ errorValue: Int32) -> UInt32 {
    if errorValue == 0 {
        return UInt32(kWKUserContentExtensionStoreSuccess)
    }
    switch API.ContentRuleListStore.Error(rawValue: UInt8(truncatingIfNeeded: errorValue)) {
    case .LookupFailed:
        return UInt32(kWKUserContentExtensionStoreLookupFailed)
    case .VersionMismatch:
        return UInt32(kWKUserContentExtensionStoreVersionMismatch)
    case .CompileFailed:
        return UInt32(kWKUserContentExtensionStoreCompileFailed)
    case .RemoveFailed:
        return UInt32(kWKUserContentExtensionStoreRemoveFailed)
    default:
        fatalError("Not a content rule list store error")
    }
}
#else
// swift-format-ignore: AlwaysUseLowerCamelCase
/// The C API's type ID of the content rule list store, 0 as content extensions are disabled.
@c
@implementation
public func WKUserContentExtensionStoreGetTypeID() -> UInt32 {
    0
}
#endif
