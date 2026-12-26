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

// The members of RemoteResourceCacheProxy that are Swift. The class's SWIFT_PRIVATE_FILEID names this file.

#if ENABLE_GPU_PROCESS

import WebKit_Internal

extension WebKit.RemoteResourceCacheProxy {
    @cxx
    @implementation
    func prepareForNextRenderingUpdate() {
        m_numberOfFontsUsedInCurrentRenderingUpdate = 0
        m_numberOfFontCustomPlatformDatasUsedInCurrentRenderingUpdate = 0
    }

    @cxx
    @implementation
    func releaseFonts() {
        m_fonts.clear()
        m_numberOfFontsUsedInCurrentRenderingUpdate = 0
    }

    @cxx
    @implementation
    func releaseFontCustomPlatformDatas() {
        m_fontCustomPlatformDatas.clear()
        m_numberOfFontCustomPlatformDatasUsedInCurrentRenderingUpdate = 0
    }

    @cxx
    @implementation
    func willDestroyFilter(_ identifier: WebCore.RenderingResourceIdentifier) {
        let removed = m_filters.remove(identifier)
        precondition(removed)
        m_remoteRenderingBackendProxy.get().releaseFilter(identifier)
    }

    @cxx
    @implementation
    func willDestroyRemoteNativeImageProxy(_ image: borrowing WebKit.RemoteNativeImageProxy) {
        willDestroyNativeImage(image)
    }

    /// Releases the fonts and custom platform data that none of the last few rendering updates used.
    @cxx
    @implementation
    func finalizeRenderingUpdateForFonts() {
        var totalFontCount = m_fonts.size()
        precondition(UInt(m_numberOfFontsUsedInCurrentRenderingUpdate) <= totalFontCount)
        if totalFontCount != UInt(m_numberOfFontsUsedInCurrentRenderingUpdate) {
            releaseUnusedFonts()
        }

        totalFontCount = m_fontCustomPlatformDatas.size()
        precondition(UInt(m_numberOfFontCustomPlatformDatasUsedInCurrentRenderingUpdate) <= totalFontCount)
        if totalFontCount != UInt(m_numberOfFontCustomPlatformDatasUsedInCurrentRenderingUpdate) {
            releaseUnusedFontCustomPlatformDatas()
        }
    }

    /// Ends a rendering update: finalizes the fonts, resets the counts and advances the update id.
    @cxx
    @implementation
    public func didPaintLayers() {
        finalizeRenderingUpdateForFonts()
        prepareForNextRenderingUpdate()
        m_renderingUpdateID &+= 1
    }
}

#endif // ENABLE_GPU_PROCESS
