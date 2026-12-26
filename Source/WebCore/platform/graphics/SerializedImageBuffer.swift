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

#if ENABLE_WEBCORE_SWIFT

import WebCore_Private.Core.ImageBuffer

#if !USE_SKIA
extension WebCore.DefaultSerializedImageBuffer {
    @cxx
    @implementation
    public override func sinkIntoImageBuffer() -> WebCore.RefPtrImageBuffer {
        buffer()
    }

    @cxx
    @implementation
    public override func memoryCost() -> Int {
        buffer().get()?.memoryCost() ?? 0
    }
}
#endif

extension WebCore.SerializedImageBuffer {
    /// Spends the serialized buffer in `argument` for its transfer handle, none if it is null or cannot cross a
    /// process boundary.
    @cxx
    @implementation
    public static func sinkIntoTransferHandleOrNone(
        _ argument: WebCore.SerializedImageBufferUniquePtrArgument
    ) -> WebCore.ImageBufferTransferHandleOrNone {
        let buffer = argument.take()
        guard let serialized = buffer.get() else {
            return WebCore.ImageBufferTransferHandleOrNone.none()
        }
        return WebCore.SerializedImageBuffer.sinkSerializedIntoTransferHandle(serialized)
    }
}

#endif // ENABLE_WEBCORE_SWIFT
