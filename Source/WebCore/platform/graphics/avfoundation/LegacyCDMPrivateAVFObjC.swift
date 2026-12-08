// Copyright (C) 2014-2026 Apple Inc. All rights reserved.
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

#if ENABLE_LEGACY_ENCRYPTED_MEDIA && HAVE_AVCONTENTKEYSESSION

import WebCore_Private.Core.LegacyCDMPrivateAVFObjC

// The version and protocols of com.apple.fps.[23]_N(,N)*, ignoring case; a number over Int32 aborts.
private func parseFairPlayKeySystem(_ keySystem: Swift.String) -> (version: Int32, protocols: [Int32])? {
    let prefix = Array("com.apple.fps.".utf8)
    let bytes = Array(keySystem.utf8)
    func lowercased(_ byte: UInt8) -> UInt8 {
        byte >= UInt8(ascii: "A") && byte <= UInt8(ascii: "Z") ? byte + (UInt8(ascii: "a") - UInt8(ascii: "A")) : byte
    }
    let digitZero = UInt8(ascii: "0")
    guard bytes.count > 16, zip(bytes, prefix).allSatisfy({ lowercased($0) == $1 }),
        bytes[14] == UInt8(ascii: "2") || bytes[14] == UInt8(ascii: "3"), bytes[15] == UInt8(ascii: "_")
    else {
        return nil
    }
    var protocols: [Int32] = []
    var current: Int32?
    var overflowed = false
    for byte in bytes[16...] {
        if byte >= digitZero && byte <= UInt8(ascii: "9") {
            let (product, overflow) = (current ?? 0).multipliedReportingOverflow(by: 10)
            let (sum, addOverflow) = product.addingReportingOverflow(Int32(byte - digitZero))
            overflowed = overflowed || overflow || addOverflow
            current = sum
        } else if byte == UInt8(ascii: ","), let number = current {
            protocols.append(number)
            current = nil
        } else {
            return nil
        }
    }
    guard let number = current else {
        return nil
    }
    protocols.append(number)
    // Aborts, not traps, on a number over Int32.
    if overflowed {
        abort()
    }
    return (Int32(bytes[14] - digitZero), protocols)
}

extension WebCore.LegacyCDMPrivateAVFObjC {
    @cxx
    @implementation
    static func parseKeySystem(_ keySystem: WTF.String) -> WebCore.LegacyCDMPrivateAVFObjC.OptionalKeySystemParameters {
        guard let parsed = parseFairPlayKeySystem(makeSwiftString(keySystem)) else {
            return WebCore.LegacyCDMPrivateAVFObjC.OptionalKeySystemParameters()
        }
        var parameters = WebCore.LegacyCDMPrivateAVFObjC.KeySystemParameters()
        parameters.version = parsed.version
        for number in parsed.protocols {
            parameters.protocols.append(consuming: number)
        }
        return WebCore.LegacyCDMPrivateAVFObjC.OptionalKeySystemParameters(parameters)
    }

    @cxx
    @implementation
    static func supportsKeySystem(_ keySystem: WTF.String) -> Bool {
        if !queryDecoderAvailability() {
            return false
        }

        guard let parameters = parseKeySystem(keySystem).value else {
            return false
        }

        if parameters.version == 3 && !contentKeySessionIsAvailable() {
            return false
        }

        return true
    }

    @cxx
    @implementation
    static func supportsKeySystemAndMimeType(_ keySystem: WTF.String, _ mimeType: WTF.String) -> Bool {
        if !supportsKeySystem(keySystem) {
            return false
        }

        if mimeType.isEmpty() {
            return true
        }

        #if ENABLE_MEDIA_SOURCE
        // FIXME: Why is this ignoring case since the check in supportsMIMEType is checking case?
        if equalLettersIgnoringASCIICase(mimeType, "keyrelease") {
            return true
        }
        #endif

        return mediaSupportsMIMEType(keySystem, mimeType)
    }

    @cxx
    @implementation
    static func supportsMIMETypeForKeySystem(_ keySystem: WTF.String, _ mimeType: WTF.String) -> Bool {
        #if ENABLE_MEDIA_SOURCE
        // FIXME: Why is this checking case since the check in supportsKeySystemAndMimeType is ignoring case?
        if mimeType == WTF.String("keyrelease") {
            return true
        }
        #endif

        return mediaSupportsMIMEType(keySystem, mimeType)
    }
}

#endif // ENABLE_LEGACY_ENCRYPTED_MEDIA && HAVE_AVCONTENTKEYSESSION
