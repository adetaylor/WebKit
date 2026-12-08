// Copyright (C) 2011-2026 Apple Inc. All rights reserved.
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

#if ENABLE_LEGACY_ENCRYPTED_MEDIA

internal import AVFoundation
internal import wtf.Core.text.WTFString
import WebCore_Private.Core.CDMSessionAVFoundationObjC
import WebCore_Private.Core.MediaPlayerPrivateAVFoundation

extension JSC.ArrayBuffer {
    // Calls body with the buffer's bytes, without copying them.
    @inline(always)
    fileprivate func withSpan<Result>(_ body: (Span<UInt8>) -> Result) -> Result {
        // Safe: the buffer is borrowed for the whole call, nothing else writes it while `body` runs, and the view does not outlive `body`.
        let bytes = unsafe Span<UInt8>(_unsafeCxxSpan: self.span())
        return body(bytes)
    }
}

extension Span where Element == UInt8 {
    // The first `unitCount` little-endian UTF-16 code units, into `output`.
    @inline(always)
    fileprivate func decodeUTF16Units(_ unitCount: Int, into output: inout MutableSpan<UInt16>) {
        for index in 0..<unitCount {
            output[index] = UInt16(self[2 * index]) | UInt16(self[2 * index + 1]) << 8
        }
    }

    // The string of the little-endian UTF-16 code units, unpaired surrogates kept.
    fileprivate func makeStringFromUTF16Units() -> WTF.String {
        let unitCount = count / 2
        // A key URI or key ID is short: its units are gathered on the stack, and only a longer one takes an array.
        if unitCount <= 64 {
            var units = InlineArray<64, UInt16>(repeating: 0)
            var output = units.mutableSpan
            decodeUTF16Units(unitCount, into: &output)
            return WTF.makeStringFromUTF16Characters(units.span.extracting(first: unitCount))
        }
        var units = [UInt16](repeating: 0, count: unitCount)
        var output = units.mutableSpan
        decodeUTF16Units(unitCount, into: &output)
        return WTF.makeStringFromUTF16Characters(units.span)
    }

    // The little-endian uint32 at `offset`, or nil when it does not fit.
    fileprivate func littleEndianUInt32(at offset: UInt32) -> UInt32? {
        let start = Int(offset)
        guard start + 4 <= count else {
            return nil
        }
        var value: UInt32 = 0
        for index in 0..<4 {
            value |= UInt32(self[start + index]) << UInt32(8 * index)
        }
        return value
    }

    // The length at `offset`, with `offset` moved past it; nil when the length, or the bytes it counts, end past `limit`.
    @inline(always)
    fileprivate func readLength(at offset: inout UInt32, limit: Int) -> UInt32? {
        guard let length = littleEndianUInt32(at: offset) else {
            return nil
        }
        offset &+= 4
        if Int(offset &+ length) > limit {
            return nil
        }
        return length
    }
}

// The key URI, key ID and certificate in initData. The whole parse runs inside withSpan, so the view of the buffer's bytes
// never leaves this file: nothing in the closure runs script, and tryCreate only makes views, so the buffer is neither
// detached nor resized while the view is alive.
func keyURIKeyIDAndCertificate(of initData: JSC.Uint8Array) -> WebCore.MediaPlayerPrivateAVFoundation.KeyURIKeyIDAndCertificate {
    var result = WebCore.MediaPlayerPrivateAVFoundation.KeyURIKeyIDAndCertificate()
    guard initData.byteLength() >= 4 else {
        return result
    }

    // initData should have the following layout:
    // [4 bytes: keyURI length][N bytes: keyURI][4 bytes: contentID length], [N bytes: contentID],
    // [4 bytes: certificate length][N bytes: certificate]
    let initDataBuffer = initData.unsharedBuffer()
    // Read uint32 values a byte at a time from the whole buffer, as Uint32Array requires the reads be aligned on 4-byte boundaries.
    guard let buffer = initDataBuffer.get() else {
        return result
    }
    return buffer.withSpan { initDataBytes in
        var offset: UInt32 = 0

        guard let keyURILength = initDataBytes.readLength(at: &offset, limit: initData.length()) else {
            return result
        }

        guard JSC.Uint16Array.tryCreate(consuming: initDataBuffer, Int(offset), .init(CUnsignedLong(keyURILength))).get() != nil else {
            return result
        }

        // The first keyURILength bytes as UTF-16; an odd count traps.
        precondition(keyURILength.isMultiple(of: 2))
        result.keyURI = initDataBytes.extracting(Int(offset)..<Int(offset) + Int(keyURILength)).makeStringFromUTF16Units()
        offset &+= keyURILength

        guard let keyIDLength = initDataBytes.readLength(at: &offset, limit: initData.length()) else {
            return result
        }

        guard JSC.Uint8Array.tryCreate(consuming: initDataBuffer, Int(offset), .init(CUnsignedLong(keyIDLength))).get() != nil else {
            return result
        }

        precondition(keyIDLength.isMultiple(of: 2))
        result.keyID = initDataBytes.extracting(Int(offset)..<Int(offset) + Int(keyIDLength)).makeStringFromUTF16Units()
        offset &+= keyIDLength

        guard let certificateLength = initDataBytes.readLength(at: &offset, limit: initData.length()) else {
            return result
        }

        result.certificate = JSC.Uint8Array.tryCreate(consuming: initDataBuffer, Int(offset), .init(CUnsignedLong(certificateLength)))
        if result.certificate.get() == nil {
            return result
        }

        result.succeeded = true
        return result
    }
}

private func streamingContentKeyRequestData(
    _ request: AVAssetResourceLoadingRequest,
    _ appIdentifier: NSData,
    _ contentIdentifier: NSData?
) throws -> NSData? {
    guard let member = AVFoundationMember.streamingContentKeyRequestDataForApp(of: request) else {
        return nil
    }
    // Safe: the options are nil, so no object of another class reaches AVFoundation.
    return try unsafe member.streamingContentKeyRequestDataForApp(appIdentifier, contentIdentifier: contentIdentifier, options: nil)
}

// Returns the key request's data or the NSError that AVFoundation gave; nil without a certificate.
@_expose(Cxx)
func keyRequestDataOrError(_ request: AVAssetResourceLoadingRequest, _ certificate: NSData?, _ assetID: NSData?) -> NSObject? {
    guard let certificate else {
        return nil
    }
    do {
        return try streamingContentKeyRequestData(request, certificate, assetID)
    } catch {
        return error as NSError
    }
}

// Returns false when there is no key.
@_expose(Cxx)
func provideKeyToRequest(_ request: AVAssetResourceLoadingRequest?, _ key: NSData?) -> Bool {
    guard let key else {
        return false
    }
    request?.dataRequest?.respond(with: key as Data)
    request?.finishLoading()
    return true
}

#endif
