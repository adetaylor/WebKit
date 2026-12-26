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

// The members of RemoteNativeImageProxy that are Swift. The class's SWIFT_PRIVATE_FILEID names this file.

#if ENABLE_GPU_PROCESS

import WebCore_Private
import WebKit_Internal

extension WebKit.RemoteNativeImageProxy {
    @cxx
    @implementation
    public override func size() -> WebCore.IntSize {
        storedSize()
    }

    @cxx
    @implementation
    public override func hasAlpha() -> Bool {
        storedHasAlpha()
    }

    // FIXME: Images are not in destination color space, they are in any color space.
    @cxx
    @implementation
    public override func colorSpace() -> WebCore.ColorSpace {
        WebCore.ColorSpace(storedColorSpace())
    }

    @cxx
    @implementation
    func storeResourceCache(_ resourceCache: WebKit.RemoteResourceCacheProxyWeakPtr) {
        #if ASSERT_ENABLED
        precondition(isSharedNativeImage())
        precondition(!Bool(fromCxx: m_resourceCache))
        #endif
        m_resourceCache = resourceCache
    }

    /// The image cached here, else the one fetched.
    ///
    /// The first image stored stays.
    @cxx
    @implementation
    public override func platformImage() -> WebCore.PlatformImagePtr {
        let stored = storedPlatformImage()
        if Bool(fromCxx: stored) {
            return stored
        }
        return storePlatformImageIfEmpty(fetchPlatformImage())
    }

    /// The image the resource cache holds for this one, else the placeholder, since callers do not expect none.
    @cxx
    @implementation
    func fetchPlatformImage() -> WebCore.PlatformImagePtr {
        var image = WebCore.PlatformImagePtr()
        // Currently calls made here are always to a cache that is local to the thread.
        if let cache = m_resourceCache.get() {
            image = cache.platformImage(self)
        }
        if !Bool(fromCxx: image) {
            image = WebKit.RemoteNativeImageProxy.placeholderPlatformImage()
        }
        return image
    }

    /// A 1x1 black image.
    ///
    /// Currently it does not match the NativeImage's size, colorspace or hasAlpha.
    @cxx
    @implementation
    static func createPlaceholderPlatformImage() -> WebCore.PlatformImagePtr {
        let buffer = WebCore.ImageBuffer.create(
            WebCore.FloatSize(1, 1),
            .Unaccelerated,
            .Unspecified,
            1,
            WebCore.GraphicsContextSwiftBridge.sRGBColorSpace(),
            .BGRA8
        )
        guard let buffer = buffer.get() else {
            preconditionFailure("The placeholder image buffer could not be created")
        }
        WebCore.ImageBufferDrawing(buffer).context()
            .fillRect(
                WebCore.FloatRect(WebCore.FloatPoint(), WebCore.FloatSize(1, 1)),
                WebCore.GraphicsContextSwiftBridge.blackColor()
            )
        guard let nativeImage = buffer.copyNativeImage().get() else {
            preconditionFailure("The placeholder image buffer could not be made into an image")
        }
        return nativeImage.platformImage()
    }
}

#endif // ENABLE_GPU_PROCESS
