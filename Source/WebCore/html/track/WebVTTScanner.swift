// Copyright (c) 2013, Opera Software ASA. All rights reserved.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions
// are met:
// 1. Redistributions of source code must retain the above copyright
//    notice, this list of conditions and the following disclaimer.
// 2. Redistributions in binary form must reproduce the above copyright
//    notice, this list of conditions and the following disclaimer in the
//    documentation and/or other materials provided with the distribution.
// 3. Neither the name of Opera Software ASA nor the names of its
//    contributors may be used to endorse or promote products derived
//    from this software without specific prior written permission.
//
// THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
// "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
// LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS
// FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE
// COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT,
// INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
// (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR
// SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
// HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT,
// STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED
// OF THE POSSIBILITY OF SUCH DAMAGE.

internal import wtf.Core.StdLibExtras
internal import wtf.Core.Stopwatch

// WebCore_Private.Core's headers use types defined in these JavaScriptCore_Private.Cxx submodules and in
// wtf.Core.Stopwatch.
#if canImport(JavaScriptCore_Private) // Not a module outside Apple platforms, where the headers are textual.
internal import JavaScriptCore_Private.Cxx.Snippet
internal import JavaScriptCore_Private.Cxx.DOMJITCallDOMGetterSnippet
internal import JavaScriptCore_Private.Cxx.WasmInstanceAnchor
internal import JavaScriptCore_Private.Cxx.WasmCalleeGroup
internal import JavaScriptCore_Private.Cxx.WasmModule
internal import JavaScriptCore_Private.Cxx.WasmModuleDebugInfo
#endif

// Helper class for "scanning" an input string and performing parsing of
// "micro-syntax"-like constructs.
//
// There's two primary operations: match and scan.
//
// The 'match' operation matches an explicitly or implicitly specified sequence
// against the characters ahead of the current input pointer, and returns true
// if the sequence can be matched.
//
// The 'scan' operation performs a 'match', and if the match is successful it
// advance the input pointer past the matched sequence.
//
// A run is the range of indices of the characters it covers.
struct WebVTTScanner<Unit: HTMLMicrosyntaxCodeUnit>: ~Escapable {
    private let characters: Span<Unit>
    private(set) var position = 0

    @_lifetime(copy characters)
    init(_ characters: Span<Unit>) {
        self.characters = characters
    }

    // Check if the input pointer points at the specified position.
    @inline(always)
    func isAt(_ index: Int) -> Bool {
        position == index
    }

    // Check if the input pointer points at the end of the input.
    @inline(always)
    var isAtEnd: Bool {
        position >= characters.count
    }

    // Match the character against the character at the input pointer (~lookahead).
    @inline(always)
    func match(_ character: Unicode.Scalar) -> Bool {
        position < characters.count && characters[position].htmlMicrosyntaxMatches(character)
    }

    // Scan the character.
    @inline(always)
    mutating func scan(_ character: Unicode.Scalar) -> Bool {
        guard match(character) else {
            return false
        }
        position += 1
        return true
    }

    // Whether the characters from `start` begin with `prefix`, an ASCII string.
    @inline(always)
    private func hasPrefix(_ prefix: Swift.String, at start: Int) -> Bool {
        var index = start
        for byte in prefix.utf8 {
            guard index < characters.count, characters[index].htmlMicrosyntaxCodeUnit == UInt16(byte) else {
                return false
            }
            index += 1
        }
        return true
    }

    // Scan the ASCII string |prefix|.
    @inline(always)
    mutating func scanPrefix(_ prefix: Swift.String) -> Bool {
        guard hasPrefix(prefix, at: position) else {
            return false
        }
        position += prefix.utf8.count
        return true
    }

    // Skip (advance the input pointer) as long as the specified
    // |characterPredicate| returns true, and the input pointer is not passed
    // the end of the input.
    @inline(always)
    mutating func skipWhile(_ characterPredicate: (Unit) -> Bool) {
        while position < characters.count, characterPredicate(characters[position]) {
            position += 1
        }
    }

    // Return the run of characters for which the specified
    // |characterPredicate| returns true. The start of the run will be the
    // current input pointer.
    @inline(always)
    func collectWhile(_ characterPredicate: (Unit) -> Bool) -> Range<Int> {
        var end = position
        while end < characters.count, characterPredicate(characters[end]) {
            end += 1
        }
        return position..<end
    }

    // Like collectWhile, but using a negated predicate.
    @inline(always)
    func collectUntil(_ characterPredicate: (Unit) -> Bool) -> Range<Int> {
        collectWhile { !characterPredicate($0) }
    }

    // Scan the string |toMatch|, using the specified |run| as the sequence to
    // match against.
    @inline(always)
    mutating func scanRun(_ run: Range<Int>, _ toMatch: Swift.String) -> Bool {
        guard run.count == toMatch.utf8.count, hasPrefix(toMatch, at: run.lowerBound) else {
            return false
        }
        assert(run.lowerBound == position)
        position = run.upperBound
        return true
    }

    // Skip to the end of the specified |run|.
    @inline(always)
    mutating func skipRun(_ run: Range<Int>) {
        position = run.upperBound
    }

    // Scan a set of ASCII digits from the input. Return the number of digits
    // scanned and their value, which is UInt32.max if they make up a number
    // that does not fit.
    // Note: Does not handle sign.
    @inline(always)
    mutating func scanDigits() -> (count: Int, value: UInt32) {
        let runOfDigits = collectWhile { $0.htmlMicrosyntaxIsASCIIDigit }
        if runOfDigits.isEmpty {
            return (0, 0)
        }

        // Since these are ASCII digits, the only failure mode is overflow, so use the maximum unsigned value.
        var value: UInt32 = 0
        var overflowed = false
        for index in runOfDigits {
            let digit = UInt32(truncatingIfNeeded: characters[index].htmlMicrosyntaxCodeUnit &- 0x30)
            let (product, productOverflowed) = value.multipliedReportingOverflow(by: 10)
            let (sum, sumOverflowed) = product.addingReportingOverflow(digit)
            if productOverflowed || sumOverflowed {
                overflowed = true
                break
            }
            value = sum
        }

        // Consume the digits.
        position = runOfDigits.upperBound
        return (runOfDigits.count, overflowed ? UInt32.max : value)
    }

    // Scan a double of the form: \d+\.\d+ or \d+
    // Fails, leaving the input pointer after any '-', unless the number is finite. A negative zero is zero.
    @inline(always)
    mutating func scanDouble() -> (number: Double, isNegative: Bool)? {
        let negative = scan("-")
        let integerRun = collectWhile { $0.htmlMicrosyntaxIsASCIIDigit }

        position += integerRun.count
        var decimalRun = position..<position
        let hasDot = scan(".")
        if hasDot {
            decimalRun = collectWhile { $0.htmlMicrosyntaxIsASCIIDigit }
            position += decimalRun.count
        }

        // At least one digit required, and if there is a dot it must have
        // digits on both sides.
        if integerRun.isEmpty || (hasDot && decimalRun.isEmpty) {
            // Restore to starting position.
            position = integerRun.lowerBound
            return nil
        }

        let floatRun = integerRun.lowerBound..<position
        let parsed = characters.htmlMicrosyntaxParseDouble(floatRun)
        guard parsed.length == floatRun.count, parsed.number.isFinite else {
            position = integerRun.lowerBound
            return nil
        }

        var number = parsed.number
        if negative && number != 0 {
            number = -number
        }
        return (number, negative)
    }
}
