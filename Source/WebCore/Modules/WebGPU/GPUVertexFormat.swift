// Copyright (C) 2021-2023 Apple Inc. All rights reserved.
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

internal import CxxStdlib
internal import WebCore_Private.Core.GPUVertexFormat
internal import WebCore_Private.Core.WebGPUCppAPI

extension WebCore {
    static func convertToBacking(_ vertexFormat: WebCore.GPUVertexFormat) -> WebGPU.VertexFormat {
        switch vertexFormat {
        case .Uint8: return .Uint8
        case .Uint8x2: return .Uint8x2
        case .Uint8x4: return .Uint8x4
        case .Sint8: return .Sint8
        case .Sint8x2: return .Sint8x2
        case .Sint8x4: return .Sint8x4
        case .Unorm8: return .Unorm8
        case .Unorm8x2: return .Unorm8x2
        case .Unorm8x4: return .Unorm8x4
        case .Snorm8: return .Snorm8
        case .Snorm8x2: return .Snorm8x2
        case .Snorm8x4: return .Snorm8x4
        case .Uint16: return .Uint16
        case .Uint16x2: return .Uint16x2
        case .Uint16x4: return .Uint16x4
        case .Sint16: return .Sint16
        case .Sint16x2: return .Sint16x2
        case .Sint16x4: return .Sint16x4
        case .Unorm16: return .Unorm16
        case .Unorm16x2: return .Unorm16x2
        case .Unorm16x4: return .Unorm16x4
        case .Snorm16: return .Snorm16
        case .Snorm16x2: return .Snorm16x2
        case .Snorm16x4: return .Snorm16x4
        case .Float16: return .Float16
        case .Float16x2: return .Float16x2
        case .Float16x4: return .Float16x4
        case .Float32: return .Float32
        case .Float32x2: return .Float32x2
        case .Float32x3: return .Float32x3
        case .Float32x4: return .Float32x4
        case .Uint32: return .Uint32
        case .Uint32x2: return .Uint32x2
        case .Uint32x3: return .Uint32x3
        case .Uint32x4: return .Uint32x4
        case .Sint32: return .Sint32
        case .Sint32x2: return .Sint32x2
        case .Sint32x3: return .Sint32x3
        case .Sint32x4: return .Sint32x4
        case .Snorm1010102: return .Snorm1010102
        case .Unorm1010102: return .Unorm1010102
        case .Unorm8x4Bgra: return .Unorm8x4Bgra
        @unknown default: fatalError()
        }
    }
}
