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

#if ENABLE_GPU_PROCESS && ENABLE_WEBGL

import WebKit_Internal

#if WTF_PLATFORM_COCOA
extension WebKit.RemoteGraphicsContextGLClient {
    /// The context's memory cost changed: has the owner run the receiver's work, once until the change is taken.
    @cxx
    @implementation
    func didChangeMemoryCost() {
        if m_memoryCostChanged {
            return
        }
        m_memoryCostChanged = true
        owner().scheduleWork()
    }
}

extension WebKit {
    /// Copies the surface buffer to a native image and adds it to the cache under the reference; false if there is no
    /// image or the cache refuses it.
    @cxx
    @implementation
    static func copyNativeImage(
        _ context: WebCore.GraphicsContextGLCocoa,
        _ cache: WebKit.RemoteSharedResourceCache,
        _ buffer: WebCore.GraphicsContextGLSurfaceBuffer,
        _ reference: WebKit.RemoteNativeImageReference
    ) -> Bool {
        // FIXME: Handle OOM.
        guard let image = context.copyNativeImage(buffer).get() else {
            return false
        }
        return cache.addNativeImage(reference, WebKit.RefNativeImage(image))
    }

    #if ENABLE_MEDIA_STREAM || ENABLE_WEB_CODECS
    /// Copies the surface buffer to a video frame and adds it to the heap under the reference, returning the frame's
    /// properties; none if there is no frame.
    @cxx
    @implementation
    static func surfaceBufferToVideoFrame(
        _ context: WebCore.GraphicsContextGLCocoa,
        _ heap: WebKit.RemoteVideoFrameObjectHeap,
        _ buffer: WebCore.GraphicsContextGLSurfaceBuffer,
        _ reference: WebKit.RemoteVideoFrameReference
    ) -> WebKit.OptionalRemoteVideoFrameProxyProperties {
        guard let videoFrame = context.surfaceBufferToVideoFrame(buffer).get() else {
            return WebKit.OptionalRemoteVideoFrameProxyProperties()
        }
        let properties = WebKit.RemoteVideoFrameProxy.properties(videoFrame)
        heap.add(reference, consuming: WebKit.RefVideoFrame(videoFrame))
        return WebKit.OptionalRemoteVideoFrameProxyProperties(properties)
    }
    #endif
}
#endif

#endif
