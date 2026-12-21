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

// Run: feed a complete 5-component JCS_UNKNOWN SOF0 JPEG (with DQT, DHT, and SOS) to JPEGReader
// and verify readHeader reaches SOS while startDecompress rejects the unsupported 5-component output.
// Covers: wkJPEGReaderStartDecompress / wkJPEGReaderReadScanline rejecting >4-component JCS_UNKNOWN output.

import WebCoreImageCodecLibraries

private let fiveComponentJPEG: [UInt8] = [
    0xFF, 0xD8,
    0xFF, 0xDB, 0x00, 0x43, 0x00,
    0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x10,
    0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x10,
    0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x10,
    0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x10,
    0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x10,
    0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x10,
    0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x10,
    0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x10,
    0xFF, 0xC0, 0x00, 0x17,
    0x08, 0x00, 0x01, 0x00, 0x01, 0x05,
    0x01, 0x11, 0x00,
    0x02, 0x11, 0x00,
    0x03, 0x11, 0x00,
    0x04, 0x11, 0x00,
    0x05, 0x11, 0x00,
    0xFF, 0xC4, 0x00, 0x14, 0x00, 0x01,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0xFF, 0xC4, 0x00, 0x14, 0x10, 0x01,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0xFF, 0xDA, 0x00, 0x10, 0x05,
    0x01, 0x00, 0x02, 0x00, 0x03, 0x00, 0x04, 0x00, 0x05, 0x00,
    0x00, 0x3F, 0x00,
    0x00, 0x00,
    0xFF, 0xD9,
]

@inline(never)
private func run() {
    guard let reader = JPEGReader(savesICCMarkers: false) else {
        preconditionFailure("JPEGReader init failed")
    }
    do {
        try reader.readHeader(fiveComponentJPEG.span)
    } catch {
        preconditionFailure("Expected 5-component JPEG header to reach SOS, got \(error)")
    }
    precondition(reader.colorSpace == .unknown)

    do {
        _ = try reader.startDecompress(fiveComponentJPEG.span)
        preconditionFailure("Expected startDecompress to reject 5-component JCS_UNKNOWN JPEG")
    } catch JPEGReader.Stop.error {
        // Expected deterministic rejection before scanline decode.
    } catch {
        preconditionFailure("Expected JPEGReader.Stop.error, got \(error)")
    }
}

run()
