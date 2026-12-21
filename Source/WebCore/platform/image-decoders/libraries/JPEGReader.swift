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

import CJPEGReader

/// A JPEG file being decoded by libjpeg, through WebCore's calls in ImageCodecJPEG.c (`WKJPEGReader`).
///
/// Each call that reads input is given the bytes received so far, which start with the bytes every earlier call was
/// given; libjpeg reads them only during the call (CLAIMS.md, G1). A call that fails leaves the reader failed, and every
/// later call fails too.
@safe
public final class JPEGReader {
    /// How a call ended, when it did not fail.
    public enum Stop: Error {
        /// The call needs bytes not received yet.
        case suspend
        /// libjpeg reported an error, or the reader had failed.
        case error
    }

    /// The color space of the encoded image (`jpeg_color_space`).
    public enum ColorSpace {
        case unknown, grayscale, rgb, yCbCr, cmyk, ycck
    }

    /// What `jpeg_consume_input` reached.
    public enum ConsumeStatus {
        case suspended, reachedSOS, reachedEOI, rowCompleted, scanCompleted
    }

    /// A saved APP1 or APP2 marker.
    public struct Marker {
        /// The marker code, `JPEG_APP0 + 1` or `JPEG_APP0 + 2`.
        public var marker: UInt8
        /// The marker's data, after its length.
        public var data: [UInt8]
    }

    private let reader: OpaquePointer

    /// A reader that keeps APP1 markers, and APP2 markers when `savesICCMarkers`; nil when libjpeg cannot make one.
    public init?(savesICCMarkers: Bool) {
        guard let reader = unsafe wkJPEGReaderCreate(savesICCMarkers) else {
            return nil
        }
        unsafe self.reader = reader
    }

    deinit {
        unsafe wkJPEGReaderDestroy(reader)
    }

    private static func check(_ result: WKJPEGResult) throws(Stop) {
        switch result {
        case .done:
            return
        case .suspended:
            throw .suspend
        case .error:
            throw .error
        }
    }

    @unsafe
    private func withReader<R>(_ body: (OpaquePointer) -> R) -> R {
        withExtendedLifetime(self) {
            unsafe body(self.reader)
        }
    }

    @unsafe
    private func call(
        _ data: Span<UInt8>,
        _ body: (OpaquePointer, UnsafePointer<UInt8>?, Int) -> WKJPEGResult
    ) throws(Stop) {
        let result = unsafe withReader { reader in
            data.withUnsafeBufferPointer { bytes in
                unsafe body(reader, bytes.baseAddress, bytes.count)
            }
        }
        try Self.check(result)
    }

    /// `jpeg_read_header`, then the output's settings: B, G, R, 0xFF rows, or inverted C, M, Y, K rows for CMYK and
    /// YCCK, and buffered-image mode for a file of several scans.
    public func readHeader(_ data: Span<UInt8>) throws(Stop) {
        try unsafe call(data) { unsafe wkJPEGReaderReadHeader($0, $1, $2) }
    }

    /// `jpeg_start_decompress`, with WebKit's settings.
    public func startDecompress(_ data: Span<UInt8>) throws(Stop) {
        try unsafe call(data) { unsafe wkJPEGReaderStartDecompress($0, $1, $2) }
    }

    /// `jpeg_read_scanlines` of one row into `row`, 4 bytes a pixel; false when the call suspends.
    public func readScanline(_ data: Span<UInt8>, into row: inout MutableSpan<UInt32>) throws(Stop) -> Bool {
        let result = unsafe withReader { reader in
            data.withUnsafeBufferPointer { bytes in
                row.withUnsafeMutableBytes { rowBytes in
                    guard let base = rowBytes.baseAddress else {
                        return WKJPEGResult.error
                    }
                    let rowStart = unsafe base.assumingMemoryBound(to: UInt8.self)
                    return unsafe wkJPEGReaderReadScanline(reader, bytes.baseAddress, bytes.count, rowStart, rowBytes.count)
                }
            }
        }
        do throws(Stop) {
            try Self.check(result)
            return true
        } catch .suspend {
            return false
        }
    }

    /// `jpeg_read_scanlines` of one row into `row`, 4 bytes a pixel; false when the call suspends.
    public func readScanline(_ data: Span<UInt8>, into row: inout [UInt8]) throws(Stop) -> Bool {
        let result = unsafe withReader { reader in
            data.withUnsafeBufferPointer { bytes in
                row.withUnsafeMutableBufferPointer { rowBytes in
                    guard let base = rowBytes.baseAddress else {
                        return WKJPEGResult.error
                    }
                    return unsafe wkJPEGReaderReadScanline(reader, bytes.baseAddress, bytes.count, base, rowBytes.count)
                }
            }
        }
        do throws(Stop) {
            try Self.check(result)
            return true
        } catch .suspend {
            return false
        }
    }

    /// `jpeg_consume_input`.
    public func consumeInput(_ data: Span<UInt8>) throws(Stop) -> ConsumeStatus {
        let status = unsafe withReader { reader in
            data.withUnsafeBufferPointer { bytes in
                unsafe wkJPEGReaderConsumeInput(reader, bytes.baseAddress, bytes.count)
            }
        }
        switch status {
        case .suspended:
            return .suspended
        case .reachedSOS:
            return .reachedSOS
        case .reachedEOI:
            return .reachedEOI
        case .rowCompleted:
            return .rowCompleted
        case .scanCompleted:
            return .scanCompleted
        case .error:
            throw .error
        }
    }

    /// `jpeg_start_output`.
    public func startOutput(_ data: Span<UInt8>, scan: Int) throws(Stop) {
        let scan = CInt(clamping: scan)
        try unsafe call(data) { unsafe wkJPEGReaderStartOutput($0, $1, $2, scan) }
    }

    /// `jpeg_finish_output`.
    public func finishOutput(_ data: Span<UInt8>) throws(Stop) {
        try unsafe call(data) { unsafe wkJPEGReaderFinishOutput($0, $1, $2) }
    }

    /// `jpeg_finish_decompress`.
    public func finishDecompress(_ data: Span<UInt8>) throws(Stop) {
        try unsafe call(data) { unsafe wkJPEGReaderFinishDecompress($0, $1, $2) }
    }

    /// Sets `output_scanline` to 0 for the next output pass of buffered-image mode, after `finishOutput`.
    /// No-op outside a completed buffered-image pass or after failure.
    public func resetOutputScanline() {
        unsafe withReader { unsafe wkJPEGReaderResetOutputScanline($0) }
    }

    /// `jpeg_color_space`, once the header is read.
    public var colorSpace: ColorSpace {
        switch unsafe withReader({ unsafe wkJPEGReaderColorSpace($0) }) {
        case .grayscale:
            return .grayscale
        case .RGB:
            return .rgb
        case .yCbCr:
            return .yCbCr
        case .CMYK:
            return .cmyk
        case .YCCK:
            return .ycck
        case .unknown:
            return .unknown
        }
    }

    /// Whether the rows are C, M, Y, K rather than B, G, R, 0xFF.
    public var outputsCMYK: Bool { unsafe withReader { unsafe wkJPEGReaderOutputsCMYK($0) } }
    /// `buffered_image`: whether the file has several scans, output pass by pass.
    public var bufferedImage: Bool { unsafe withReader { unsafe wkJPEGReaderBufferedImage($0) } }
    /// `image_width`.
    public var imageWidth: Int { unsafe withReader { Int(unsafe wkJPEGReaderImageWidth($0)) } }
    /// `image_height`.
    public var imageHeight: Int { unsafe withReader { Int(unsafe wkJPEGReaderImageHeight($0)) } }
    /// `output_width`.
    public var outputWidth: Int { unsafe withReader { Int(unsafe wkJPEGReaderOutputWidth($0)) } }
    /// `output_height`.
    public var outputHeight: Int { unsafe withReader { Int(unsafe wkJPEGReaderOutputHeight($0)) } }
    /// `output_scanline`: the next row the output gives.
    public var outputScanline: Int { unsafe withReader { Int(unsafe wkJPEGReaderOutputScanline($0)) } }
    /// `input_scan_number`.
    public var inputScanNumber: Int { unsafe withReader { Int(unsafe wkJPEGReaderInputScanNumber($0)) } }
    /// `output_scan_number`.
    public var outputScanNumber: Int { unsafe withReader { Int(unsafe wkJPEGReaderOutputScanNumber($0)) } }
    /// `jpeg_input_complete`.
    public var inputComplete: Bool { unsafe withReader { unsafe wkJPEGReaderInputComplete($0) } }

    /// The saved markers, in file order.
    public var savedMarkers: [Marker] {
        unsafe withReader { reader in
            let count = unsafe wkJPEGReaderMarkerCount(reader)
            var markers: [Marker] = []
            for index in 0..<count {
                let length = unsafe wkJPEGReaderMarkerLength(reader, index)
                var data = [UInt8](repeating: 0, count: length)
                let copied = data.withUnsafeMutableBufferPointer { buffer in
                    guard let base = buffer.baseAddress else {
                        return 0
                    }
                    return unsafe wkJPEGReaderMarkerData(reader, index, base, buffer.count)
                }
                if copied != length {
                    data = []
                }
                markers.append(Marker(marker: unsafe wkJPEGReaderMarkerCode(reader, index), data: data))
            }
            return markers
        }
    }
}
