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

// The members of RemoteSnapshotPrintDataBuilder that add a resource to the last recording, or a frame to the data.

import WebCore_Private
import WebKit_Internal

extension WebKit.RemoteSnapshotSink {
    // The sink's own snapshot succeeded when this is called, as drawRootFrame()'s.
    @cxx
    @implementation
    func createPrintData() -> WebKit.OptionalRemoteSnapshotPrintData {
        let builder = WebKit.RemoteSnapshotPrintDataBuilder.create(rootFrameKeyOfSucceededSnapshot())
        if !RemoteCGRendererSnapshotFrames.forSink(self).encode(to: builder.get()) {
            return .init()
        }
        return .init(builder.get().takeData())
    }
}

extension WebKit.RemoteSnapshotPrintDataBuilder {
    // The builder's data and images, as properties. Swift's exclusivity checks do not cover them: each yields through a raw
    // pointer, which the compiler does not track. What keeps the accesses apart is that nothing is lent to a closure, so
    // no body runs while one is open, and each member below does its one append in one expression.

    // Safety: data() is a reference to what the constructor made, never null and owned by the builder, so the pointee
    // read lasts as long as the access.
    private var printData: WebKit.RemoteSnapshotPrintData {
        _read { yield unsafe __dataUnsafe().pointee }
        _modify { yield unsafe &__dataUnsafe().pointee }
    }

    // Safety: images() is likewise a reference to what the constructor made, never null and owned by the builder.
    private var images: WebKit.DisplayListDataImages {
        _read {
            #if compiler(>=6.2) && hasFeature(ImportUnsafeCxxMethodsAsAlwaysUnsafe)
            yield unsafe images().pointee
            #else
            yield unsafe __imagesUnsafe().pointee
            #endif
        }
        _modify {
            #if compiler(>=6.2) && hasFeature(ImportUnsafeCxxMethodsAsAlwaysUnsafe)
            yield unsafe &images().pointee
            #else
            yield unsafe &__imagesUnsafe().pointee
            #endif
        }
    }

    // The index of the recording that the resources go with: the one added last.
    private var lastRecordingIndex: Int {
        Int(printData.recordings.size()) - 1
    }

    @cxx
    @implementation
    func addGradient(_ key: UInt64, _ gradient: WebCore.Gradient) {
        let identifier = WebKit.RemoteGradientIdentifier(key)
        let second = WebKit.RefGradient(gradient)
        printData.recordings[lastRecordingIndex].gradients.append(consuming: .init(identifier: identifier, gradient: second))
    }

    @cxx
    @implementation
    func addPath(_ key: UInt64, _ pathImpl: WebCore.PathImpl) {
        let identifier = WebKit.RemotePathImplIdentifier(key)
        let second = WebKit.RefPathImpl(pathImpl)
        printData.recordings[lastRecordingIndex].paths.append(consuming: .init(identifier: identifier, path: second))
    }

    @cxx
    @implementation
    func addFreeformGradient(_ key: UInt64, _ gradient: WebCore.FreeformGradient) {
        let identifier = WebKit.RemoteFreeformGradientIdentifier(key)
        let second = WebKit.RefFreeformGradient(gradient)
        printData.recordings[lastRecordingIndex].freeformGradients.append(consuming: .init(identifier: identifier, gradient: second))
    }

    @cxx
    @implementation
    func addMeshGradient(_ key: UInt64, _ gradient: WebCore.MeshGradient) {
        let identifier = WebKit.RemoteMeshGradientIdentifier(key)
        let second = WebKit.RefMeshGradient(gradient)
        printData.recordings[lastRecordingIndex].meshGradients.append(consuming: .init(identifier: identifier, gradient: second))
    }

    // The image's pixels are copied once, and each recording names them by key.
    @cxx
    @implementation
    func addNativeImage(_ key: UInt64, _ image: WebCore.NativeImage) -> Bool {
        if !images.add(image) {
            return false
        }
        let first = WebCore.RenderingResourceIdentifier(key)
        let second = image.renderingResourceIdentifier()
        printData.recordings[lastRecordingIndex].nativeImages.append(consuming: .init(first: first, second: second))
        return true
    }

    @cxx
    @implementation
    func addImageBuffer(_ key: UInt64, _ imageBuffer: WebCore.ImageBuffer) -> Bool {
        if !images.add(imageBuffer) {
            return false
        }
        let first = WebCore.RenderingResourceIdentifier(key)
        let second = imageBuffer.renderingResourceIdentifier()
        printData.recordings[lastRecordingIndex].imageBuffers.append(consuming: .init(first: first, second: second))
        return true
    }

    @cxx
    @implementation
    func addDisplayList(_ key: UInt64, _ index: UInt64) {
        printData.recordings[lastRecordingIndex].displayLists.append(consuming: .init(first: key, second: index))
    }

    @cxx
    @implementation
    func addPDFDocument(_ key: UInt64, _ buffer: WebCore.SharedBuffer) {
        let identifier = WebCore.RenderingResourceIdentifier(key)
        let data = WebKit.RefSharedBuffer(buffer)
        printData.recordings[lastRecordingIndex].pdfDocuments.append(consuming: .init(identifier: identifier, data: data))
    }

    @cxx
    @implementation
    func addFrame(_ key: UInt64, _ index: UInt64) {
        printData.frames.append(consuming: .init(first: key, second: .init(index)))
    }

    @cxx
    @implementation
    func addAbandonedFrame(_ key: UInt64) {
        printData.frames.append(consuming: .init(first: key, second: .init()))
    }
}

extension WebKit {
    @cxx
    @implementation
    static func createSharedFonts(
        _ customFontData: WebKit.VectorFontCustomPlatformSerializedData,
        _ fontData: WebKit.VectorDisplayListDataFont,
        _ shouldUseLockdownFontParser: Bool
    ) -> WebKit.OptionalVectorRefSharedFont {
        var customFonts: [WebCore.FontCustomPlatformData] = []
        for i in 0..<Int(customFontData.size()) {
            let data = customFontData[i]
            guard
                let customFont = Optional(
                    fromCxx: WebCore.FontCustomPlatformData.tryMakeFromSerializationData(
                        consuming: copy data,
                        shouldUseLockdownFontParser
                    )
                )
            else {
                return WebKit.OptionalVectorRefSharedFont()
            }
            customFonts.append(customFont.get())
        }
        var fonts = WebKit.VectorRefSharedFont()
        for i in 0..<Int(fontData.size()) {
            let data = fontData[i]
            var customFont: WebCore.FontCustomPlatformData?
            if let index = Optional(fromCxx: data.customFontIndex) {
                if index >= customFonts.count {
                    return WebKit.OptionalVectorRefSharedFont()
                }
                customFont = customFonts[Int(index)]
            }
            let platformData = WebCore.FontPlatformData.create(data.platformData, customFont)
            fonts.append(
                consuming: WebKit.SharedFont.create(
                    platformData,
                    data.attributes.origin,
                    data.attributes.isInterstitial,
                    data.attributes.visibility,
                    data.attributes.isTextOrientationFallback,
                    data.attributes.isSmallCapsFace,
                    data.attributes.renderingResourceIdentifier
                )
            )
        }
        return WebKit.OptionalVectorRefSharedFont(fonts)
    }
}
