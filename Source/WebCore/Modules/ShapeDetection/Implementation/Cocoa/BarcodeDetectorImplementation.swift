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

#if ENABLE_WEBCORE_SWIFT && HAVE_SHAPE_DETECTION_API_IMPLEMENTATION && HAVE_VISION

public import WebCore_Private.Core.BarcodeDetectorImplementation
import WebCore_Private.Core.BarcodeFormatInterface
import wtf.Core.RuntimeApplicationChecks

// The format set of BarcodeDetectorImpl as a bit mask, and the formats the Vision detector supports. detect() stays in
// BarcodeDetectorImplementation.mm, since it hands a Vector<DetectedBarcode> to a CompletionHandler.
extension WebCore.ShapeDetection.BarcodeDetectorImpl {
    /// The formats as a bit mask, one bit per format value.
    @cxx
    @implementation
    public static func formatMask(_ formats: BarcodeFormats) -> UInt16 {
        var result: UInt16 = 0
        for format in Array(formats) {
            result |= 1 << UInt16(format.rawValue)
        }
        return result
    }

    /// The formats a bit mask names.
    @cxx
    @implementation
    public static func formats(_ formatMask: UInt16) -> BarcodeFormats {
        var result = BarcodeFormats()
        // The formats are the values 0 through Upc_e, one bit each.
        for value in 0...WebCore.ShapeDetection.BarcodeFormat.Upc_e.rawValue where formatMask & (1 << UInt16(value)) != 0 {
            if let format = WebCore.ShapeDetection.BarcodeFormat(rawValue: value) {
                result.append(consuming: format)
            }
        }
        return result
    }

    /// Replies with the formats the Vision detector supports.
    @cxx
    @implementation
    public static func getSupportedFormats(_ reply: SupportedFormatsReply) {
        assert(!WTF.isInGPUProcess())
        var handler = reply.take()
        handler(consuming: formats(ShapeDetectionVision.BarcodeDetector.supportedFormatMask()))
    }
}

#endif // ENABLE_WEBCORE_SWIFT && HAVE_SHAPE_DETECTION_API_IMPLEMENTATION && HAVE_VISION
