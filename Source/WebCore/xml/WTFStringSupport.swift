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

internal import wtf.Core.text.AtomString
internal import wtf.Core.text.WTFString

// String helpers that the markup serializers and the XPath engine share.

/// The empty string, which is not null (WTF's `emptyString()`).
func makeEmptyString() -> WTF.String {
    WTF.makeStringFromLatin1Characters(ContiguousArray<UInt8>().span)
}

/// The string of an atom, which shares the atom's characters.
func atomStringValue(_ atom: WTF.AtomString) -> WTF.String {
    var copy = atom
    return copy.releaseString()
}

// A space, tab, line feed or carriage return, which is whitespace to XML and so to XPath. See
// https://www.w3.org/TR/1999/REC-xpath-19991116/#NT-ExprWhitespace .
@inline(always)
func isXMLWhitespace(_ unit: UInt16) -> Bool {
    unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x0D
}

// Whether count code units, which unit(index) reads, spell the ASCII text expected: a code unit of the source equals a
// byte of the text. The bytes are read from the string's own UTF-8 view, because making a span of them costs more than
// the comparison.
@inline(always)
func equalsASCII(_ expected: Swift.String, count: Int, unit: (Int) -> UInt16) -> Bool {
    let bytes = expected.utf8
    // Most texts differ in length, which costs nothing to read.
    guard count == bytes.count else {
        return false
    }
    var index = 0
    for byte in bytes {
        if unit(index) != UInt16(byte) {
            return false
        }
        index += 1
    }
    return true
}

@inline(always)
func equalsASCII(_ atom: WTF.AtomString, _ literal: Swift.String) -> Bool {
    equalsASCII(literal, count: Int(atom.length()), unit: { atom[UInt32($0)] })
}

@inline(always)
func equalsASCII(_ text: WTF.String, _ literal: Swift.String) -> Bool {
    equalsASCII(literal, count: Int(text.length()), unit: { text[UInt32($0)] })
}

@inline(always)
func isXMLNSNamespace(_ namespaceURI: WTF.AtomString) -> Bool {
    namespaceURI.length() == 29 && equalsASCII(namespaceURI, "http://www.w3.org/2000/xmlns/")
}
