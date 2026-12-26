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

#if ENABLE_WEBCORE_SWIFT && USE_CG

import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import IOSurface
import os
import WebCore_Private.Core.CGRendererSPI
import WebCore_Private.Core.CGRendererSwiftBridge
import WebCore_Private.Core.ShareableGainMap

private let imagesLogger = Logger(subsystem: "com.apple.WebKit", category: "Images")

private let defaultTargetPixelFormat = OSType(kCVPixelFormatType_64RGBAHalf)

// Safety: CGImageCreateFromIOSurface follows the Create rule, so takeRetainedValue takes its one reference, and the
// surface is held by the caller for the call.
private func createImage(of surface: IOSurface) -> CGImage? {
    unsafe CGImageCreateFromIOSurface(surface, nil)?.takeRetainedValue()
}

// ShareableGainMap::applyGainMapToBaseImage(): the base image's pixel buffer and the gain map's, with the gain map's XMP
// metadata and color space, give the HDR image. Nil, with the reason logged, if a step fails.
// swift-format-ignore: AlwaysUseLowerCamelCase
@cxx
@implementation
func ShareableGainMapApply(
    _ baseImage: CGImage?,
    _ baseImagePixelBuffer: CVPixelBuffer?,
    _ gainMapPixelBuffer: CVPixelBuffer?,
    _ xmpMetadata: CFData,
    _ gainMapColorSpace: CGColorSpace?
) -> CGImage? {
    guard let baseImage else {
        return nil
    }
    guard let baseImagePixelBuffer else {
        imagesLogger.error("ShareableGainMap::applyGainMapToBaseImage: Failed to create baseImagePixelBuffer")
        return nil
    }
    guard let gainMapPixelBuffer else {
        imagesLogger.error("ShareableGainMap::applyGainMapToBaseImage: Failed to create gainMapPixelBuffer")
        return nil
    }
    guard let metadata = CGImageMetadataCreateFromXMPData(xmpMetadata) else {
        imagesLogger.error("ShareableGainMap::applyGainMapToBaseImage: CGImageMetadataCreateFromXMPData() failed")
        return nil
    }

    guard let targetColorSpace = CGColorSpace(name: CGColorSpace.displayP3_PQ) else {
        return nil
    }
    let targetHeadroom = Float(CGImageGetHDRGainMapHeadroom(metadata, nil))

    let width = UInt32(truncatingIfNeeded: CVPixelBufferGetWidth(baseImagePixelBuffer))
    let height = UInt32(truncatingIfNeeded: CVPixelBufferGetHeight(baseImagePixelBuffer))

    // The target CVPixelBuffer's attributes.
    var inputAttributes: [CFString: Any] = [
        kCVPixelBufferWidthKey: width,
        kCVPixelBufferHeightKey: height,
        kCVPixelBufferPixelFormatTypeKey: UInt32(CVPixelBufferGetPixelFormatType(baseImagePixelBuffer)),
    ]
    inputAttributes[kCVImageBufferCGColorSpaceKey] = baseImage.colorSpace

    let attributesOptions: [CFString: Any] = [
        kCGTargetPixelFormat: UInt32(defaultTargetPixelFormat),
        kCGTargetHeadroom: targetHeadroom,
        kCGFlexRangeAlternateColorSpace: targetColorSpace,
        kCGTargetColorSpace: CGColorSpace.displayP3_PQ,
    ]

    guard
        let outputAttributes = ShareableGainMapCreateHDRTargetAttributes(
            inputAttributes as CFDictionary,
            attributesOptions as CFDictionary
        )
    else {
        imagesLogger.error(
            "ShareableGainMap::applyGainMapToBaseImage: CGImageCreatePixelBufferAttributesForHDRTarget() failed"
        )
        return nil
    }

    var targetAttributes = outputAttributes as? [CFString: Any] ?? [:]
    targetAttributes[kCVPixelBufferIOSurfacePropertiesKey] = [CFString: Any]()
    targetAttributes[kCVPixelBufferMetalCompatibilityKey] = true

    let targetPixelFormat =
        (targetAttributes[kCVPixelBufferPixelFormatTypeKey] as? NSNumber)?.uint32Value ?? defaultTargetPixelFormat

    // The target CVPixelBuffer.
    guard
        let targetImagePixelBuffer = ShareableGainMapCreateScratchPixelBuffer(
            width,
            height,
            targetPixelFormat,
            targetAttributes as CFDictionary,
            targetColorSpace,
            targetHeadroom
        )
    else {
        imagesLogger.error("ShareableGainMap::applyGainMapToBaseImage: Failed to create targetImagePixelBuffer")
        return nil
    }

    var applyGainMapOptions: [CFString: Any] = [kCGImageAuxiliaryDataInfoMetadata: metadata]
    applyGainMapOptions[kCGImageAuxiliaryDataInfoColorSpace] = gainMapColorSpace

    let status = CGImageApplyHDRGainMap(
        baseImagePixelBuffer,
        gainMapPixelBuffer,
        targetImagePixelBuffer,
        applyGainMapOptions as CFDictionary
    )
    guard status == kCVReturnSuccess else {
        imagesLogger.error(
            "ShareableGainMap::applyGainMapToBaseImage: CGImageApplyHDRGainMap() failed with status=\(status)"
        )
        return nil
    }

    #if ENABLE_DUMP_GAIN_MAP_IMAGES
    ShareableGainMapDumpPixelBuffers(baseImagePixelBuffer, gainMapPixelBuffer, targetImagePixelBuffer)
    #endif

    // A CGImage from the target CVPixelBuffer.
    guard let surface = ioSurface(of: targetImagePixelBuffer) else {
        imagesLogger.error("ShareableGainMap::applyGainMapToBaseImage: CVPixelBufferGetIOSurface() failed")
        return nil
    }

    guard let image = createImage(of: surface) else {
        imagesLogger.error("ShareableGainMap::applyGainMapToBaseImage: CGImageCreateFromIOSurface() failed")
        return nil
    }
    return image
}

#endif // ENABLE_WEBCORE_SWIFT && USE_CG
