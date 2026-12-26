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

// The front buffer of an image buffer set, as another process reads it. A free function, so it has no class to name this file
// with a SWIFT_PRIVATE_FILEID.

#if ENABLE_GPU_PROCESS && ENABLE_GPU_PROCESS_IMAGE_BUFFER_SET_SWIFT && HAVE_IOSURFACE

@_spi(WebKitGPU) internal import WebCore
import WebCore_Private
import WebKit_Internal

extension WebKit {
    /// The surface that another process reads of a front buffer that is not being prepared for display.
    ///
    /// Makes the buffer non-volatile and flushes its drawing, so what it shows is complete. The result has no surface where
    /// the buffer is already mapped there (its identifier is among the buffers the reader has mapped), and an empty result
    /// where the buffer is empty or its surface can't be shared.
    @cxx
    @implementation
    static func frontBufferSurfaceForExternalRead(
        _ frontBuffer: WebCore.ImageBuffer,
        _ alreadyMappedBuffers: WebKit.MappedBufferIdentifierList
    ) -> WebKit.ImageBufferSetExternalReadResult {
        var result = WebKit.ImageBufferSetExternalReadResult()
        if frontBuffer.setNonVolatile() == .Empty {
            return result
        }
        let bufferIdentifier = frontBuffer.renderingResourceIdentifier().toUInt64()
        frontBuffer.flushDrawingContext()
        if alreadyMappedBuffers.contains(bufferIdentifier) {
            result.bufferIdentifier = bufferIdentifier
            return result
        }
        let surface = WebKit.surfaceOfFrontBufferForExternalRead(frontBuffer)
        guard Bool(fromCxx: surface) else {
            return result
        }
        result.surface = surface
        result.bufferIdentifier = bufferIdentifier
        return result
    }
}

#endif // ENABLE_GPU_PROCESS && ENABLE_GPU_PROCESS_IMAGE_BUFFER_SET_SWIFT && HAVE_IOSURFACE
