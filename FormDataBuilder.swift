// Copyright (C) 1999 Lars Knoll (knoll@kde.org)
//           (C) 1999 Antti Koivisto (koivisto@kde.org)
//           (C) 2001 Dirk Mueller (mueller@kde.org)
// Copyright (C) 2004-2026 Apple Inc. All rights reserved.
//           (C) 2006 Alexey Proskuryakov (ap@nypop.com)
// Copyright (C) 2008 Torch Mobile Inc. All rights reserved. (http://www.torchmobile.com/)
//
// This library is free software; you can redistribute it and/or
// modify it under the terms of the GNU Library General Public
// License as published by the Free Software Foundation; either
// version 2 of the License, or (at your option) any later version.
//
// This library is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
// Library General Public License for more details.
//
// You should have received a copy of the GNU Library General Public License
// along with this library; see the file COPYING.LIB.  If not, write to
// the Free Software Foundation, Inc., 51 Franklin Street, Fifth Floor,
// Boston, MA 02110-1301, USA.

// Swift equivalent of FormDataBuilder.h / FormDataBuilder.cpp.
//
// Buffers are Swift `[UInt8]` and byte inputs are `Span<UInt8>`, so a caller holding a
// `[UInt8]` passes `array.span`. ASCIICString's bytes arrive as `Span<CChar>` (C++ `char`)
// and go through `appendCCharacters`, which has its own name so it can never collide with
// the `Span<UInt8>` overload of `append`.
//
// PAL::TextEncoding is not reachable from here, so `addFilenameToMultiPartHeader` takes the
// filename already encoded by the caller, which must use
// `encoding.encode(filename, PAL::UnencodableHandling::Entities)` like the C++ version does.

#if compiler(>=6.4) || WTF_PLATFORM_MAC

/// Helpers used by HTMLFormElement to build multi-part and non-multi-part form data.
public enum FormDataBuilder {
    /// Mirrors `FormData::EncodingType`.
    public enum EncodingType: UInt8 {
        /// application/x-www-form-urlencoded
        case formURLEncoded
        /// text/plain
        case textPlain
        /// multipart/form-data
        case multipartFormData
    }

    // MARK: - Append helpers

    @inline(__always)
    private static func append(_ buffer: inout [UInt8], _ byte: UInt8) {
        buffer.append(byte)
    }

    @inline(__always)
    private static func append(_ buffer: inout [UInt8], _ bytes: Span<UInt8>) {
        for i in bytes.indices {
            buffer.append(bytes[i])
        }
    }

    // Stands in for the C++ ASCIILiteral overload. Every literal passed here is ASCII.
    @inline(__always)
    private static func append(_ buffer: inout [UInt8], _ literal: StaticString) {
        precondition(literal.isASCII)
        literal.withUTF8Buffer { buffer.append(contentsOf: $0) }
    }

    // ASCIICString bytes are C++ `char`, imported as CChar. CChar is Int8 on Apple platforms but
    // UInt8 on some other ports, where UInt8(bitPattern:) does not compile, so this converts with
    // UInt8(truncatingIfNeeded:), which compiles and keeps the bit pattern for either type. It is
    // named apart from append(_:_: Span<UInt8>) so that, where CChar is UInt8, the two cannot be
    // the same declaration.
    @inline(__always)
    private static func appendCCharacters(_ buffer: inout [UInt8], _ characters: Span<CChar>) {
        for i in characters.indices {
            buffer.append(UInt8(truncatingIfNeeded: characters[i]))
        }
    }

    // MARK: - Encoding helpers

    private static func appendQuoted(_ buffer: inout [UInt8], _ string: Span<UInt8>) {
        // Append a string as a quoted value, escaping quotes and line breaks.
        // FIXME: Is it correct to use percent escaping here? When this code was originally written,
        // other browsers were not encoding these characters, so someone should test servers or do
        // research to find out if there is an encoding form that works well.
        // FIXME: If we want to use percent escaping sensibly, we need to escape "%" characters too.
        for i in string.indices {
            let character = string[i]
            switch character {
            case 0x0A:
                append(&buffer, "%0A")
            case 0x0D:
                append(&buffer, "%0D")
            case UInt8(ascii: "\""):
                append(&buffer, "%22")
            default:
                append(&buffer, character)
            }
        }
    }

    @inline(__always)
    private static func isASCIIAlphanumeric(_ character: UInt8) -> Bool {
        switch character {
        case UInt8(ascii: "0")...UInt8(ascii: "9"),
            UInt8(ascii: "A")...UInt8(ascii: "Z"),
            UInt8(ascii: "a")...UInt8(ascii: "z"):
            return true
        default:
            return false
        }
    }

    @inline(__always)
    private static func upperHexDigit(_ nibble: UInt8) -> UInt8 {
        nibble < 10 ? UInt8(ascii: "0") + nibble : UInt8(ascii: "A") + (nibble - 10)
    }

    // https://url.spec.whatwg.org/#concept-urlencoded-byte-serializer
    private static func appendFormURLEncoded(_ buffer: inout [UInt8], _ string: Span<UInt8>) {
        // Reserve 3x the input. This is a capacity estimate, not a bound: a percent-escaped byte takes
        // 3 bytes, but a lone CR or LF each becomes "%0D%0A", 6 bytes, and the array just grows past
        // the estimate when that happens. Growing geometrically when the estimate exceeds the current
        // capacity keeps repeated calls on one buffer (one per key and value) from going quadratic,
        // since Array.reserveCapacity on its own allocates exactly what is asked for.
        let (estimate, overflow) = string.count.multipliedReportingOverflow(by: 3)
        if !overflow {
            let (needed, overflow) = buffer.count.addingReportingOverflow(estimate)
            if !overflow && needed > buffer.capacity {
                buffer.reserveCapacity(Swift.max(needed, buffer.capacity &* 2))
            }
        }

        for i in string.indices {
            let character = string[i]
            if isASCIIAlphanumeric(character)
                || character == UInt8(ascii: "-") || character == UInt8(ascii: ".")
                || character == UInt8(ascii: "_") || character == UInt8(ascii: "*")
            {
                append(&buffer, character)
            } else if character == UInt8(ascii: " ") {
                append(&buffer, UInt8(ascii: "+"))
            } else if character == 0x0A
                || (character == 0x0D && (i + 1 >= string.count || string[i + 1] != 0x0A))
            {
                // FIXME: Unclear exactly where this rule about normalizing line endings to CRLF comes from.
                append(&buffer, "%0D%0A")
            } else if character != 0x0D {
                append(&buffer, UInt8(ascii: "%"))
                append(&buffer, upperHexDigit(character >> 4))
                append(&buffer, upperHexDigit(character & 0x0F))
            }
        }
    }

    // Mirrors Blob::isNormalizedContentType(const ASCIICString&).
    private static func isNormalizedContentType(_ contentType: Span<CChar>) -> Bool {
        // FIXME: Do we really want to treat the empty string and null string as valid content types?
        for i in contentType.indices {
            let character = UInt8(truncatingIfNeeded: contentType[i])
            if character < 0x20 || character > 0x7E {
                return false
            }
            if character >= UInt8(ascii: "A") && character <= UInt8(ascii: "Z") {
                return false
            }
        }
        return true
    }

    // MARK: - Multi-part form data

    /// Returns a new random multipart boundary string.
    public static func generateUniqueBoundaryString() -> [UInt8] {
        // The RFC 2046 spec says the alphanumeric characters plus the
        // following characters are legal for boundaries:  '()+_,-./:=?
        // However the following characters, though legal, cause some sites
        // to fail: (),./:=+
        // Note that our algorithm makes it twice as much likely for 'A' or 'B'
        // to appear in the boundary string, because 0x41 and 0x42 are present in
        // the below array twice.
        let alphaNumericEncodingMap: [UInt8] = [
            0x41, 0x42, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48,
            0x49, 0x4A, 0x4B, 0x4C, 0x4D, 0x4E, 0x4F, 0x50,
            0x51, 0x52, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58,
            0x59, 0x5A, 0x61, 0x62, 0x63, 0x64, 0x65, 0x66,
            0x67, 0x68, 0x69, 0x6A, 0x6B, 0x6C, 0x6D, 0x6E,
            0x6F, 0x70, 0x71, 0x72, 0x73, 0x74, 0x75, 0x76,
            0x77, 0x78, 0x79, 0x7A, 0x30, 0x31, 0x32, 0x33,
            0x34, 0x35, 0x36, 0x37, 0x38, 0x39, 0x41, 0x42,
        ]

        var boundary: [UInt8] = []
        boundary.reserveCapacity(22 + 16)

        // Start with an informative prefix.
        append(&boundary, "----WebKitFormBoundary")

        // Append 16 random 7-bit ASCII alphanumeric characters.
        // SystemRandomNumberGenerator is cryptographically secure, matching cryptographicallyRandomNumber().
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<4 {
            let randomness = UInt32.random(in: .min ... .max, using: &generator)
            boundary.append(alphaNumericEncodingMap[Int((randomness >> 24) & 0x3F)])
            boundary.append(alphaNumericEncodingMap[Int((randomness >> 16) & 0x3F)])
            boundary.append(alphaNumericEncodingMap[Int((randomness >> 8) & 0x3F)])
            boundary.append(alphaNumericEncodingMap[Int(randomness & 0x3F)])
        }

        return boundary
    }

    /// Appends a boundary line and the start of a Content-Disposition header for `name`.
    public static func beginMultiPartHeader(_ buffer: inout [UInt8], boundary: Span<UInt8>, name: Span<UInt8>) {
        addBoundaryToMultiPartHeader(&buffer, boundary: boundary)

        // FIXME: This loses data irreversibly if the input name includes characters you can't encode
        // in the website's character set.
        append(&buffer, "Content-Disposition: form-data; name=\"")
        appendQuoted(&buffer, name)
        append(&buffer, UInt8(ascii: "\""))
    }

    /// Appends `--boundary` (or `--boundary--` if `isLastBoundary`) followed by CRLF.
    public static func addBoundaryToMultiPartHeader(
        _ buffer: inout [UInt8],
        boundary: Span<UInt8>,
        isLastBoundary: Bool = false
    ) {
        append(&buffer, "--")
        append(&buffer, boundary)

        if isLastBoundary {
            append(&buffer, "--")
        }

        append(&buffer, "\r\n")
    }

    /// Appends `; filename="..."`. `encodedFilename` must already be encoded with the form's
    /// TextEncoding using `PAL::UnencodableHandling::Entities`.
    public static func addFilenameToMultiPartHeader(_ buffer: inout [UInt8], encodedFilename: Span<UInt8>) {
        append(&buffer, "; filename=\"")
        appendQuoted(&buffer, encodedFilename)
        append(&buffer, UInt8(ascii: "\""))
    }

    /// Appends a Content-Type header line. `mimeType` is an ASCIICString's span, which must be normalized.
    public static func addContentTypeToMultiPartHeader(_ buffer: inout [UInt8], mimeType: Span<CChar>) {
        assert(isNormalizedContentType(mimeType))
        append(&buffer, "\r\nContent-Type: ")
        appendCCharacters(&buffer, mimeType)
    }

    /// Terminates a multi-part header with a blank line.
    public static func finishMultiPartHeader(_ buffer: inout [UInt8]) {
        append(&buffer, "\r\n\r\n")
    }

    // MARK: - Non-multi-part form data

    /// Appends a `key=value` pair, as text/plain lines or as application/x-www-form-urlencoded.
    public static func addKeyValuePairAsFormData(
        _ buffer: inout [UInt8],
        key: Span<UInt8>,
        value: Span<UInt8>,
        encodingType: EncodingType = .formURLEncoded
    ) {
        if encodingType == .textPlain {
            append(&buffer, key)
            append(&buffer, UInt8(ascii: "="))
            append(&buffer, value)
            append(&buffer, "\r\n")
        } else {
            if !buffer.isEmpty {
                append(&buffer, UInt8(ascii: "&"))
            }
            appendFormURLEncoded(&buffer, key)
            append(&buffer, UInt8(ascii: "="))
            appendFormURLEncoded(&buffer, value)
        }
    }

    /// URL-encodes the bytes of a UTF8CString (its `char8_t` span, imported as UInt8) into `buffer`.
    public static func encodeStringAsFormData(_ buffer: inout [UInt8], _ string: Span<UInt8>) {
        appendFormURLEncoded(&buffer, string)
    }
}

#endif // compiler(>=6.4) || WTF_PLATFORM_MAC
