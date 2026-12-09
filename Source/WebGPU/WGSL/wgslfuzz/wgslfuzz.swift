// Copyright (c) 2023-2026 Apple Inc. All rights reserved.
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

import WGSL

/// The libFuzzer entry point: staticCheck with the default configuration, then prepare "main" with a default layout.
///
/// libFuzzer's C ABI hands over a raw buffer; copying it out is the tools' only unsafe operation.
@_cdecl("LLVMFuzzerTestOneInput")
// Safety: unsafe because libFuzzer hands over a raw buffer, as the comment above says.
@unsafe
public func fuzzerTestOneInput(_ data: UnsafePointer<UInt8>?, _ size: Int) -> Int32 {
    let configuration = Configuration()
    // Safety: libFuzzer passes size valid bytes at data for the call, and they are copied at once.
    let source = SourceText(decodingUTF8WithLatin1Fallback: unsafe Array(UnsafeBufferPointer(start: data, count: size)))
    switch staticCheck(source, configuration: configuration) {
    case .success(let shaderModule):
        switch shaderModule.prepare(entryPoints: [Name("main")]) {
        case .prepared(let prepared):
            _ = prepared.abandon()
        case .failed:
            break
        }
    case .failure:
        break
    }

    return 0
}
