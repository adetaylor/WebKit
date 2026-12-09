// Copyright (C) 2006 Apple Inc. All rights reserved.
// Copyright (C) 2007-2009 Torch Mobile, Inc.
// Copyright (C) Research In Motion Limited 2009-2010. All rights reserved.
//
// Portions are Copyright (C) 2001 mozilla.org
//
// Other contributors:
//   Stuart Parmenter <stuart@mozilla.com>
//   Max Stepin <maxstepin@gmail.com>
//
// This library is free software; you can redistribute it and/or
// modify it under the terms of the GNU Lesser General Public
// License as published by the Free Software Foundation; either
// version 2.1 of the License, or (at your option) any later version.
//
// This library is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
// Lesser General Public License for more details.
//
// You should have received a copy of the GNU Lesser General Public
// License along with this library; if not, write to the Free Software
// Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA  02110-1301  USA
//
// Alternatively, the contents of this file may be used under the terms
// of either the Mozilla Public License Version 1.1, found at
// http://www.mozilla.org/MPL/ (the "MPL") or the GNU General Public
// License Version 2.0, found at http://www.fsf.org/copyleft/gpl.html
// (the "GPL"), in which case the provisions of the MPL or the GPL are
// applicable instead of those above.  If you wish to allow use of your
// version of this file only under the terms of one of those two
// licenses (the MPL or the GPL) and not to allow others to use your
// version of this file under the LGPL, indicate your decision by
// deletingthe provisions above and replace them with the notice and
// other provisions required by the MPL or the GPL, as the case may be.
// If you do not delete the provisions above, a recipient may use your
// version of this file under any of the LGPL, the MPL or the GPL.

// PNGImageReader: the PNGImageDecoder's view of libpng's progressive reader
// (PNGReader, in WebCoreImageCodecLibraries).

internal import WebCoreImageCodecLibraries

// MARK: - The header

/// The IHDR fields (png_get_IHDR).
struct PNGImageHeader {
    static let colorTypeGray = 0
    static let colorTypeRGB = 2
    static let colorTypePalette = 3
    static let colorTypeGrayAlpha = 4
    static let colorTypeRGBAlpha = 6

    let width: Int
    let height: Int
    let bitDepth: Int
    let colorType: Int
    let interlaced: Bool
}

// MARK: - Adam7

/// libpng's interlace tables (png_pass_start, png_pass_inc).
enum PNGAdam7 {
    static let start = [0, 4, 0, 2, 0, 1, 0]
    static let increment = [8, 8, 4, 4, 2, 2, 1]
}

// MARK: - The reader

/// What the reader reports while it processes the data.
enum PNGImageReaderEvent {
    /// The header chunks before the first IDAT have been read (the info callback).
    case header
    /// A row is ready for image row `index` (the row callback); the handler's span is the transformed row, empty for
    /// a row the pass leaves unchanged.
    case row(index: Int)
    /// An acTL, fcTL or fdAT chunk (the user chunk callback).
    case chunk(type: UInt32, data: [UInt8])
}

/// What the decoder answers to an event.
typealias PNGImageReaderReply = PNGReader.Reply

/// How a call to `process` ended.
typealias PNGImageReaderResult = PNGReader.Result

/// libpng's progressive reader, with what the decoder reads of its info struct kept at the header event.
final class PNGImageReader {
    static func type(_ name: String) -> UInt32 {
        var value: UInt32 = 0
        for byte in name.utf8 {
            value = value << 8 | UInt32(byte)
        }
        return value
    }

    static let typeacTL = type("acTL")
    static let typefcTL = type("fcTL")
    static let typefdAT = type("fdAT")

    /// Nil when libpng could not make a reader, which fails every call.
    private let reader: PNGReader?

    /// The IHDR as it was at the header event.
    private var headerAtInfo: PNGImageHeader?

    /// The IHDR, once libpng has read it (png_get_IHDR): an fcTL before the first IDAT is checked against it.
    var header: PNGImageHeader? {
        if let headerAtInfo {
            return headerAtInfo
        }
        guard let reader, reader.width > 0 else {
            return nil
        }
        return Self.header(reader)
    }

    private static func header(_ reader: PNGReader) -> PNGImageHeader {
        PNGImageHeader(
            width: reader.width,
            height: reader.height,
            bitDepth: reader.bitDepth,
            colorType: reader.colorType,
            interlaced: reader.interlaced
        )
    }
    private(set) var palette = [UInt8](repeating: 0, count: 3 * 256)
    private(set) var paletteCount = 0
    private(set) var hasTransparency = false
    private(set) var transparencyAlpha = [UInt8](repeating: 0xff, count: 256)
    private(set) var transparencyCount = 0
    private(set) var transparentGray: UInt16 = 0
    private(set) var transparentRed: UInt16 = 0
    private(set) var transparentGreen: UInt16 = 0
    private(set) var transparentBlue: UInt16 = 0
    /// png_get_gAMA_fixed.
    private(set) var fileGamma: Int?
    private(set) var iccProfile: [UInt8]?
    /// The bytes a pixel of the transformed rows has.
    private(set) var outputChannels = 3

    /// The image's reader; with `ignoresCRC`, an APNG frame's, which uses chunks whatever their CRC.
    init(ignoresCRC: Bool = false) {
        reader = PNGReader(isFrameStream: ignoresCRC)
    }

    /// The pass of the row being reported (png_ptr->pass, at the row callback).
    var transformedRowPass: Int { reader?.pass ?? 0 }

    /// During the header event: png_set_gamma's values, or nil when it stores nothing.
    func startRows(gamma: (screen: Int, file: Int)?) {
        if let gamma {
            reader?.setGamma(screen: gamma.screen, file: gamma.file)
        }
    }

    private func readHeader(_ reader: PNGReader) {
        headerAtInfo = Self.header(reader)
        let entries = reader.palette
        paletteCount = entries.count / 3
        for index in 0..<entries.count {
            palette[index] = entries[index]
        }
        if let transparency = reader.transparency {
            hasTransparency = true
            transparencyCount = transparency.alpha.count
            for index in 0..<transparency.alpha.count {
                transparencyAlpha[index] = transparency.alpha[index]
            }
            transparentGray = transparency.gray
            transparentRed = transparency.red
            transparentGreen = transparency.green
            transparentBlue = transparency.blue
        }
        fileGamma = reader.gamma
        iccProfile = reader.iccProfile
        outputChannels = reader.outputChannels
    }

    /// png_process_data over the bytes not given before.
    func process(
        _ data: Span<UInt8>,
        _ handle: (PNGImageReaderEvent, Span<UInt8>) -> PNGImageReaderReply
    ) -> PNGImageReaderResult {
        guard let reader else {
            return .failed
        }
        return reader.process(data) { event, bytes in
            switch event {
            case .header:
                readHeader(reader)
                return handle(.header, bytes.extracting(0..<0))
            case .row(let index):
                return handle(.row(index: index), bytes)
            case .chunk(let type):
                var chunk = [UInt8](repeating: 0, count: bytes.count)
                for index in 0..<bytes.count {
                    chunk[index] = bytes[index]
                }
                return handle(.chunk(type: type, data: chunk), bytes.extracting(0..<0))
            }
        }
    }
}
