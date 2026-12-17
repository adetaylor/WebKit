// Copyright (C) 2015-2026 Apple Inc. All rights reserved.
// Copyright (C) 2022 the V8 project authors. All rights reserved.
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

#if _pointerBitWidth(_64)

internal import JSCSwiftBoundary

// MARK: - WebAssembly Type Constants

enum WasmTypeKind: Int8 {
    case i32 = -1
    case i64 = -2
    case f32 = -3
    case f64 = -4
    case v128 = -5
    case noexnref = -12
    case nofuncref = -13
    case noexternref = -14
    case noneref = -15
    case funcref = -16
    case externref = -17
    case anyref = -18
    case eqref = -19
    case i31ref = -20
    case structref = -21
    case arrayref = -22
    case exnref = -23
    case reference = -28
    case refNull = -29
    case void = -64

    var isHeapTypeKind: Bool {
        switch self {
        case .funcref, .externref, .exnref, .i31ref, .arrayref, .structref, .eqref, .anyref,
            .noexnref, .noneref, .nofuncref, .noexternref:
            true
        default:
            false
        }
    }

    var sizeInBytes: UInt32 {
        switch self {
        case .i32, .f32:
            4
        case .i64, .f64, .reference, .refNull,
            .funcref, .externref, .exnref, .i31ref, .arrayref, .structref, .eqref, .anyref,
            .noexnref, .noneref, .nofuncref, .noexternref:
            8
        case .v128:
            16
        case .void:
            0
        }
    }

    var displayName: Swift.String {
        switch self {
        case .i32: "I32"
        case .i64: "I64"
        case .f32: "F32"
        case .f64: "F64"
        case .v128: "V128"
        case .funcref: "Funcref"
        case .externref: "Externref"
        case .exnref: "Exnref"
        case .i31ref: "I31ref"
        case .arrayref: "Arrayref"
        case .structref: "Structref"
        case .eqref: "Eqref"
        case .anyref: "Anyref"
        case .noexnref: "Noexnref"
        case .noneref: "Noneref"
        case .nofuncref: "Nofuncref"
        case .noexternref: "Noexternref"
        case .reference: "Ref"
        case .refNull: "RefNull"
        case .void: "Void"
        }
    }

    var heapTypeName: Swift.String {
        switch self {
        case .funcref: "func"
        case .externref: "extern"
        case .i31ref: "i31"
        case .arrayref: "array"
        case .structref: "struct"
        case .eqref: "eq"
        case .anyref: "any"
        case .noneref: "none"
        case .nofuncref: "nofunc"
        case .noexternref: "noextern"
        case .exnref: "exnref"
        case .noexnref: "noexnref"
        default: ""
        }
    }

    @inline(always)
    static func isValidTypeKind(_ kind: Int8) -> Bool {
        WasmTypeKind(rawValue: kind) != nil
    }

    @inline(always)
    static func name(of kind: Int8) -> Swift.String {
        WasmTypeKind(rawValue: kind)?.displayName ?? "Unknown"
    }

    static func requiredName(_ kind: Int8) -> Swift.String {
        guard let value = WasmTypeKind(rawValue: kind) else {
            fatalError("Invalid Wasm TypeKind")
        }
        return value.displayName
    }
}

@inline(always)
func wasmIsValidHeapTypeKind(_ raw: Int32) -> Bool {
    guard let byte = Int8(exactly: raw), let kind = WasmTypeKind(rawValue: byte) else {
        return false
    }
    return kind.isHeapTypeKind
}

enum WasmPackedType: Int8 {
    case i8 = -8
    case i16 = -9

    var sizeInBytes: UInt32 {
        switch self {
        case .i8: 1
        case .i16: 2
        }
    }

    var displayName: Swift.String {
        switch self {
        case .i8: "I8"
        case .i16: "I16"
        }
    }

    static func requiredName(_ packed: Int8) -> Swift.String {
        guard let value = WasmPackedType(rawValue: packed) else {
            fatalError("Invalid Wasm PackedType")
        }
        return value.displayName
    }
}

private enum WasmRTTKindCode {
    static let function: UInt8 = 0
    static let array: UInt8 = 1
    static let structure: UInt8 = 2
}

private enum WasmB3TypeKindCode {
    static let int32: UInt32 = 1
    static let int64: UInt32 = 2
}

private enum WasmAddressTypeKindCode {
    static let i32: Int8 = 0
    static let i64: Int8 = 1
}

private enum WasmMutabilityCode {
    static let immutable: UInt8 = 0
    static let mutable: UInt8 = 1
}

// MARK: - String & Hash Primitives

// FIXME: Pass Span directly once empty Span bridges to std::span with a non-null pointer (rdar://191125558).
@inline(always)
func withNonNullCxxSpan<R, E: Error>(_ span: Span<UInt8>, _ body: (Span<UInt8>) throws(E) -> R) throws(E) -> R {
    if span.isEmpty {
        let empty: InlineArray<1, UInt8> = [0]
        return try body(empty.span.extracting(first: 0))
    }
    return try body(span)
}

func makeWTFString(_ text: Swift.String) -> WTF.String {
    withNonNullCxxSpan(text.utf8Span.span) { span in
        JSC.Wasm.wasmMakeString(span)
    }
}

private func wtfIntHash(_ key: UInt64) -> UInt32 {
    let secret1: UInt64 = 0x2d35_8dcc_aa6c_78a5
    let secret2: UInt64 = 0x8bb8_4b93_962e_acc9
    let (high, low) = (key ^ secret1).multipliedFullWidth(by: key ^ secret2)
    return UInt32(truncatingIfNeeded: low ^ high)
}

private func wtfPairIntHash(_ key1: UInt32, _ key2: UInt32) -> UInt32 {
    let shortRandom1: UInt32 = 277_951_225
    let shortRandom2: UInt32 = 95_187_966
    let longRandom: UInt64 = 19_248_658_165_952_622
    let combined = (shortRandom1 &* key1) &+ (shortRandom2 &* key2)
    let product = longRandom &* UInt64(combined)
    return UInt32(truncatingIfNeeded: product >> 32)
}

// MARK: - WasmTypeDesc Helpers

extension JSC.Wasm.WasmTypeDesc {
    fileprivate var isRef: Bool {
        kind == WasmTypeKind.reference.rawValue
    }

    fileprivate var isRefNull: Bool {
        kind == WasmTypeKind.refNull.rawValue
    }

    fileprivate var isRefType: Bool {
        isRef || isRefNull
    }

    fileprivate var isNullable: Bool {
        kind == WasmTypeKind.refNull.rawValue
            || kind == WasmTypeKind.externref.rawValue
            || kind == WasmTypeKind.funcref.rawValue
    }

    fileprivate var isRefWithTypeIndex: Bool {
        isRefType && isAbstract == 0
    }

    fileprivate func isAbstractHeap(_ heapKind: WasmTypeKind) -> Bool {
        isRefType && isAbstract != 0 && abstractHeapKind == heapKind.rawValue
    }

    fileprivate func isEqual(to other: JSC.Wasm.WasmTypeDesc) -> Bool {
        kind == other.kind && index == other.index
    }
}

// MARK: - Subtyping & Type Predicates

private func isInternalref(_ type: JSC.Wasm.WasmTypeDesc) -> Bool {
    guard type.isRefType else {
        return false
    }
    if type.isAbstract != 0 {
        switch type.abstractHeapKind {
        case WasmTypeKind.i31ref.rawValue,
            WasmTypeKind.arrayref.rawValue,
            WasmTypeKind.structref.rawValue,
            WasmTypeKind.eqref.rawValue,
            WasmTypeKind.anyref.rawValue,
            WasmTypeKind.noneref.rawValue:
            return true
        default:
            return false
        }
    }
    return type.concreteRTTKind != WasmRTTKindCode.function
}

private func isSubtypeSlow(
    _ sub: JSC.Wasm.WasmTypeDesc,
    _ parent: JSC.Wasm.WasmTypeDesc,
    isStrictSubRTT: Bool
) -> Bool {
    // Before the typed funcref proposal there is no non-trivial subtyping.
    if sub.isNullable && !parent.isNullable {
        return false
    }

    if sub.isRefWithTypeIndex {
        if parent.isRefWithTypeIndex {
            return sub.index == parent.index || isStrictSubRTT
        }

        if parent.isAbstractHeap(.anyref) || parent.isAbstractHeap(.eqref) {
            return sub.concreteRTTKind != WasmRTTKindCode.function
        }

        if parent.isAbstractHeap(.arrayref) {
            return sub.concreteRTTKind == WasmRTTKindCode.array
        }

        if parent.isAbstractHeap(.structref) {
            return sub.concreteRTTKind == WasmRTTKindCode.structure
        }

        if parent.isAbstractHeap(.funcref) {
            return sub.concreteRTTKind == WasmRTTKindCode.function
        }
    }

    if (sub.isAbstractHeap(.i31ref)
        || sub.isAbstractHeap(.structref)
        || sub.isAbstractHeap(.arrayref))
        && (parent.isAbstractHeap(.anyref) || parent.isAbstractHeap(.eqref))
    {
        return true
    }

    if sub.isAbstractHeap(.eqref) && parent.isAbstractHeap(.anyref) {
        return true
    }

    if sub.isAbstractHeap(.noneref) {
        return isInternalref(parent)
    }

    if sub.isAbstractHeap(.nofuncref) {
        if parent.isAbstractHeap(.funcref) && parent.isNullable {
            return true
        }
        return parent.isRefType
            && (parent.isAbstractHeap(.funcref)
                || parent.isAbstractHeap(.nofuncref)
                || (parent.isRefWithTypeIndex && parent.concreteRTTKind == WasmRTTKindCode.function))
    }

    if sub.isAbstractHeap(.noexternref) && parent.isAbstractHeap(.externref) {
        return true
    }

    if sub.isAbstractHeap(.noexnref) && parent.isAbstractHeap(.exnref) {
        return true
    }

    if sub.isRef && parent.isRefNull {
        return sub.index == parent.index
    }

    return false
}

@_expose(Cxx)
func wasmIsInternalref(_ type: JSC.Wasm.WasmTypeDesc) -> Bool {
    isInternalref(type)
}

@_expose(Cxx)
func wasmIsSubtypeSlow(
    _ sub: JSC.Wasm.WasmTypeDesc,
    _ parent: JSC.Wasm.WasmTypeDesc,
    _ isStrictSubRTT: Bool
) -> Bool {
    isSubtypeSlow(sub, parent, isStrictSubRTT: isStrictSubRTT)
}

@_expose(Cxx)
func wasmTypeDefinitelyIsCellOrNull(_ type: JSC.Wasm.WasmTypeDesc) -> Bool {
    guard type.isRefType else {
        return false
    }
    if type.isAbstract != 0 {
        switch type.abstractHeapKind {
        case WasmTypeKind.funcref.rawValue,
            WasmTypeKind.arrayref.rawValue,
            WasmTypeKind.structref.rawValue,
            WasmTypeKind.exnref.rawValue:
            return true
        default:
            return false
        }
    }
    return true
}

@_expose(Cxx)
func wasmTypeDefinitelyIsWasmGCObjectOrNull(_ type: JSC.Wasm.WasmTypeDesc) -> Bool {
    guard type.isRefType else {
        return false
    }
    if type.isAbstract != 0 {
        switch type.abstractHeapKind {
        case WasmTypeKind.arrayref.rawValue,
            WasmTypeKind.structref.rawValue:
            return true
        default:
            return false
        }
    }
    return type.concreteRTTKind == WasmRTTKindCode.structure || type.concreteRTTKind == WasmRTTKindCode.array
}

// Placing a field in WasmGC Struct, but tracking a gap happening due to alignment requirement.
// We keep one gap slot so far if exists, and attempt to reuse this gap when it is possible.
@_expose(Cxx)
func wasmPlaceStructField(
    _ fieldSize: UInt32,
    _ layout: inout JSC.Wasm.WasmStructFieldLayout
) -> UInt32 {
    func roundUp(_ value: UInt32, toMultipleOf multiple: UInt32) -> UInt32 {
        let remainder = value % multiple
        return remainder == 0 ? value : value + (multiple - remainder)
    }

    if fieldSize <= layout.gapSize {
        let alignedGap = roundUp(layout.gapPosition, toMultipleOf: fieldSize)
        let gapBefore = alignedGap - layout.gapPosition
        let alignedGapSize = layout.gapSize - gapBefore
        if fieldSize <= alignedGapSize {
            let gapAfter = alignedGapSize - fieldSize
            if gapBefore > gapAfter {
                layout.gapSize = gapBefore
            } else {
                layout.gapPosition = alignedGap + fieldSize
                layout.gapSize = gapAfter
            }
            return alignedGap
        }
    }

    let oldOffset = layout.currentOffset
    layout.currentOffset = roundUp(layout.currentOffset, toMultipleOf: fieldSize)
    let gap = layout.currentOffset - oldOffset
    if gap > layout.gapSize {
        layout.gapSize = gap
        layout.gapPosition = oldOffset
    }
    let offset = layout.currentOffset
    layout.currentOffset += fieldSize
    return offset
}

// MARK: - Recursion Group Canonical Hashing, Equality & Structural Subtyping

// High bit on the ProjectionIndex hash keeps the internal and external hash
// spaces disjoint; no canonical RTT* pointer hash will collide with an
// in-group projection index.
private func hashEncodedRef(isIntraGroup: Bool, refValue: UInt64) -> UInt32 {
    if isIntraGroup {
        return UInt32(truncatingIfNeeded: refValue) | 0x8000_0000
    }
    return wtfIntHash(refValue)
}

extension JSC.Wasm.WasmEncodedField {
    @inline(always)
    fileprivate var isAbstract: Bool { (flags & 1) != 0 }
    @inline(always)
    fileprivate var isProjection: Bool { (flags & 2) != 0 }
    @inline(always)
    fileprivate var isPacked: Bool { (flags & 4) != 0 }
    @inline(always)
    fileprivate var mutability: UInt8 { (flags & 8) != 0 ? 1 : 0 }
    @inline(always)
    fileprivate var isIntraGroup: Bool { (flags & 16) != 0 }
    @inline(always)
    fileprivate var isConcreteSubRTT: Bool { (flags & 32) != 0 }
    @inline(always)
    fileprivate var isRefWithTypeIndex: Bool {
        (kind == WasmTypeKind.reference.rawValue || kind == WasmTypeKind.refNull.rawValue)
            && !isAbstract && !isProjection && indexOrRef != 0
    }
    @inline(always)
    fileprivate var typeDesc: JSC.Wasm.WasmTypeDesc {
        JSC.Wasm.WasmTypeDesc(
            kind: kind,
            abstractHeapKind: isAbstract ? abstractOrPackedKind : 0,
            isAbstract: isAbstract ? 1 : 0,
            isProjection: isProjection ? 1 : 0,
            concreteRTTKind: concreteRTTKind,
            index: indexOrRef
        )
    }
}

private func hashSlotType(_ slot: JSC.Wasm.WasmEncodedField) -> UInt32 {
    var h = wtfIntHash(UInt64(UInt8(bitPattern: slot.kind)))
    if slot.isRefWithTypeIndex {
        h = wtfPairIntHash(h, hashEncodedRef(isIntraGroup: slot.isIntraGroup, refValue: slot.indexOrRef))
    } else if slot.indexOrRef != 0 {
        // Abstract indices put the tag only in high bits; low 32 bits are 0.
        if slot.isAbstract {
            h = wtfPairIntHash(h, UInt32(UInt8(bitPattern: slot.abstractOrPackedKind)))
        } else {
            h = wtfPairIntHash(h, UInt32(truncatingIfNeeded: slot.indexOrRef))
        }
    }
    return h
}

private func equalSlotTypes(_ a: JSC.Wasm.WasmEncodedField, _ b: JSC.Wasm.WasmEncodedField) -> Bool {
    if a.kind != b.kind {
        return false
    }
    if a.isRefWithTypeIndex {
        if !b.isRefWithTypeIndex {
            return false
        }
        return a.isIntraGroup == b.isIntraGroup && a.indexOrRef == b.indexOrRef
    }
    return a.indexOrRef == b.indexOrRef
}

private func hashField(_ slot: JSC.Wasm.WasmEncodedField) -> UInt32 {
    var h = UInt32(slot.mutability)
    if slot.isPacked {
        let packedSigned = UInt32(bitPattern: Int32(slot.abstractOrPackedKind))
        h = wtfPairIntHash(h, 0x4000_0000 | packedSigned)
    } else {
        h = wtfPairIntHash(h, hashSlotType(slot))
    }
    return h
}

private func equalFields(_ a: JSC.Wasm.WasmEncodedField, _ b: JSC.Wasm.WasmEncodedField) -> Bool {
    if a.mutability != b.mutability {
        return false
    }
    if a.isPacked != b.isPacked {
        return false
    }
    if a.isPacked {
        return a.abstractOrPackedKind == b.abstractOrPackedKind
    }
    return equalSlotTypes(a, b)
}

/// Hashes one RTT member from a pre-encoded header and flat field span.
///
/// The C++ caller owns `fields` for the duration of this synchronous call; `fields` is immutable
/// and `WasmEncodedField` is a POD struct of integers with no invalid bit patterns.
///
/// FIXME: Receive `fields` as a `Span` once a `std::span` parameter can become one safely (rdar://186723514).
@_expose(Cxx)
func wasmHashRTTFlat(
    _ header: JSC.Wasm.WasmRTTHeader,
    _ fields: JSC.Wasm.WasmEncodedFieldSpan
) -> UInt32 {
    // Safety: the field buffer stays allocated and unwritten for the call, as the comment above states.
    let fieldSpan = unsafe Span<JSC.Wasm.WasmEncodedField>(_unsafeCxxSpan: fields)
    var h = UInt32(header.kind.rawValue)
    h = wtfPairIntHash(h, header.isFinal ? 1 : 0)
    h = wtfPairIntHash(h, header.displayDepth)
    if header.hasSupertype {
        h = wtfPairIntHash(h, hashEncodedRef(isIntraGroup: header.superIsIntraGroup, refValue: header.superRef))
    }

    switch header.kind {
    case .Function:
        h = wtfPairIntHash(h, header.countA)
        h = wtfPairIntHash(h, header.countB)
        for i in fieldSpan.indices {
            h = wtfPairIntHash(h, hashSlotType(fieldSpan[i]))
        }
    case .Struct:
        h = wtfPairIntHash(h, header.countA)
        for i in fieldSpan.indices {
            h = wtfPairIntHash(h, hashField(fieldSpan[i]))
        }
    case .Array:
        h = wtfPairIntHash(h, hashField(fieldSpan[0]))
    @unknown default:
        fatalError("Invalid WasmRTTKind")
    }

    return h
}

/// Compares two RTT members for canonical equality from pre-encoded headers and flat field spans.
///
/// The C++ caller owns `fieldsA` and `fieldsB` for the duration of this synchronous call; both
/// buffers are immutable and `WasmEncodedField` is a POD struct of integers with no invalid bit patterns.
///
/// FIXME: Receive the fields as `Span` once a `std::span` parameter can become one safely (rdar://186723514).
@_expose(Cxx)
func wasmEqualRTTFlat(
    _ headerA: JSC.Wasm.WasmRTTHeader,
    _ fieldsA: JSC.Wasm.WasmEncodedFieldSpan,
    _ headerB: JSC.Wasm.WasmRTTHeader,
    _ fieldsB: JSC.Wasm.WasmEncodedFieldSpan
) -> Bool {
    // Cheap rejects first: kind / is_final / display depth / per-kind arity.
    if headerA.kind != headerB.kind || headerA.isFinal != headerB.isFinal || headerA.displayDepth != headerB.displayDepth {
        return false
    }

    switch headerA.kind {
    case .Function:
        if headerA.countA != headerB.countA || headerA.countB != headerB.countB || headerA.flags != headerB.flags {
            return false
        }
    case .Struct:
        if headerA.countA != headerB.countA {
            return false
        }
    case .Array:
        break
    @unknown default:
        fatalError("Invalid WasmRTTKind")
    }

    if headerA.hasSupertype {
        if headerA.superIsIntraGroup != headerB.superIsIntraGroup || headerA.superRef != headerB.superRef {
            return false
        }
    }

    // Safety: both field buffers stay allocated and unwritten for the call, as the comment above states.
    let spanA = unsafe Span<JSC.Wasm.WasmEncodedField>(_unsafeCxxSpan: fieldsA)
    // Safety: see above.
    let spanB = unsafe Span<JSC.Wasm.WasmEncodedField>(_unsafeCxxSpan: fieldsB)
    guard spanA.count == spanB.count else {
        return false
    }

    switch headerA.kind {
    case .Function:
        for i in spanA.indices where !equalSlotTypes(spanA[i], spanB[i]) {
            return false
        }
        return true
    case .Struct:
        for i in spanA.indices where !equalFields(spanA[i], spanB[i]) {
            return false
        }
        return true
    case .Array:
        return equalFields(spanA[0], spanB[0])
    @unknown default:
        fatalError("Invalid WasmRTTKind")
    }
}

/// Checks structural subtyping of `sub` against `super` from flat field spans with concrete-RTT
/// subtyping precomputed in `subFields[i].flags`.
///
/// The C++ caller owns `subFields` and `superFields` for the duration of this synchronous call; both
/// buffers are immutable and `WasmEncodedField` is a POD struct of integers with no invalid bit patterns.
///
/// FIXME: Receive the fields as `Span` once a `std::span` parameter can become one safely (rdar://186723514).
@_expose(Cxx)
func wasmIsStructuralSubtypeFlat(
    _ subHeader: JSC.Wasm.WasmRTTHeader,
    _ subFields: JSC.Wasm.WasmEncodedFieldSpan,
    _ superHeader: JSC.Wasm.WasmRTTHeader,
    _ superFields: JSC.Wasm.WasmEncodedFieldSpan
) -> Bool {
    if subHeader.kind != superHeader.kind {
        return false
    }

    // Safety: both field buffers stay allocated and unwritten for the call, as the comment above states.
    let subSpan = unsafe Span<JSC.Wasm.WasmEncodedField>(_unsafeCxxSpan: subFields)
    // Safety: see above.
    let superSpan = unsafe Span<JSC.Wasm.WasmEncodedField>(_unsafeCxxSpan: superFields)

    func checkTypeSubtype(
        _ sub: JSC.Wasm.WasmTypeDesc,
        _ parent: JSC.Wasm.WasmTypeDesc,
        concreteSubRTT: Bool
    ) -> Bool {
        if sub.isEqual(to: parent) {
            return true
        }
        return isSubtypeSlow(sub, parent, isStrictSubRTT: concreteSubRTT)
    }

    func checkFieldSubtype(_ subField: JSC.Wasm.WasmEncodedField, _ superField: JSC.Wasm.WasmEncodedField) -> Bool {
        if subField.mutability != superField.mutability {
            return false
        }
        if subField.mutability == WasmMutabilityCode.mutable {
            if subField.isPacked != superField.isPacked {
                return false
            }
            if subField.isPacked {
                return subField.abstractOrPackedKind == superField.abstractOrPackedKind
            }
            return subField.kind == superField.kind && subField.indexOrRef == superField.indexOrRef
        }
        if subField.isPacked || superField.isPacked {
            return subField.isPacked == superField.isPacked && subField.abstractOrPackedKind == superField.abstractOrPackedKind
        }
        return checkTypeSubtype(subField.typeDesc, superField.typeDesc, concreteSubRTT: subField.isConcreteSubRTT)
    }

    switch subHeader.kind {
    case .Function:
        if subHeader.countA != superHeader.countA || subHeader.countB != superHeader.countB {
            return false
        }
        let argCount = Int(subHeader.countA)
        let retCount = Int(subHeader.countB)
        guard subSpan.count == argCount + retCount, superSpan.count == argCount + retCount else {
            return false
        }
        for i in 0..<argCount
        where !checkTypeSubtype(superSpan[i].typeDesc, subSpan[i].typeDesc, concreteSubRTT: subSpan[i].isConcreteSubRTT) {
            return false
        }
        for i in 0..<retCount
        where !checkTypeSubtype(
            subSpan[argCount + i].typeDesc,
            superSpan[argCount + i].typeDesc,
            concreteSubRTT: subSpan[argCount + i].isConcreteSubRTT
        ) {
            return false
        }
        return true
    case .Struct:
        if subHeader.countA < superHeader.countA {
            return false
        }
        let superFieldCount = Int(superHeader.countA)
        guard subSpan.count >= superFieldCount, superSpan.count == superFieldCount else {
            return false
        }
        for i in 0..<superFieldCount where !checkFieldSubtype(subSpan[i], superSpan[i]) {
            return false
        }
        return true
    case .Array:
        guard !subSpan.isEmpty, !superSpan.isEmpty else {
            return false
        }
        return checkFieldSubtype(subSpan[0], superSpan[0])
    @unknown default:
        return false
    }
}

// MARK: - Debug Type & Signature Formatting

@_expose(Cxx)
func wasmFormatStorageType(_ isPacked: Bool, _ kindOrPackedRaw: Int8) -> WTF.String {
    if isPacked {
        return makeWTFString(WasmPackedType.requiredName(kindOrPackedRaw))
    }
    return makeWTFString(WasmTypeKind.requiredName(kindOrPackedRaw))
}

@_expose(Cxx)
func wasmFormatNonConcreteType(_ type: JSC.Wasm.WasmTypeDesc) -> WTF.String {
    if type.isProjection != 0 {
        let projectionIndex = (type.index >> 4) - 1
        return makeWTFString("rec.\(projectionIndex)")
    }
    let kindToPrint = type.isAbstract != 0 ? type.abstractHeapKind : type.kind
    return makeWTFString(WasmTypeKind.requiredName(kindToPrint))
}

/// Formats an RTT from a pre-encoded header and flat field span.
///
/// The C++ caller owns `fields` for the duration of this synchronous call; `fields` is immutable
/// and `WasmEncodedField` is a POD struct of integers with no invalid bit patterns.
///
/// FIXME: Receive `fields` as a `Span` once a `std::span` parameter can become one safely (rdar://186723514).
@_expose(Cxx)
func wasmFormatRTT(
    _ header: JSC.Wasm.WasmRTTHeader,
    _ fields: JSC.Wasm.WasmEncodedFieldSpan
) -> WTF.String {
    // Safety: the field buffer stays allocated and unwritten for the call, as the comment above states.
    let fieldSpan = unsafe Span<JSC.Wasm.WasmEncodedField>(_unsafeCxxSpan: fields)
    switch header.kind {
    case .Function:
        var result = "("
        let argCount = Int(header.countA)
        let retCount = Int(header.countB)
        for i in 0..<argCount {
            if i > 0 {
                result += ", "
            }
            result += WasmTypeKind.requiredName(fieldSpan[i].kind)
        }
        result += ") -> ["
        for i in 0..<retCount {
            if i > 0 {
                result += ", "
            }
            result += WasmTypeKind.requiredName(fieldSpan[argCount + i].kind)
        }
        result += "]"
        return makeWTFString(result)
    case .Struct:
        var result = "("
        for i in 0..<Int(header.countA) {
            if i > 0 {
                result += ", "
            }
            let slot = fieldSpan[i]
            result += slot.mutability != 0 ? "immutable " : "mutable "
            result += slot.isPacked ? WasmPackedType.requiredName(slot.abstractOrPackedKind) : WasmTypeKind.requiredName(slot.kind)
        }
        result += ")"
        return makeWTFString(result)
    case .Array:
        let slot = fieldSpan[0]
        let mutability = slot.mutability != 0 ? "immutable " : "mutable "
        let typeName = slot.isPacked ? WasmPackedType.requiredName(slot.abstractOrPackedKind) : WasmTypeKind.requiredName(slot.kind)
        return makeWTFString("(\(mutability)\(typeName))")
    @unknown default:
        fatalError("Invalid WasmRTTKind")
    }
}

@_expose(Cxx)
func wasmTableElementTypeName(_ rawKind: UInt8) -> WTF.String {
    switch rawKind {
    case 0:
        makeWTFString("Externref")
    case 1:
        makeWTFString("Funcref")
    default:
        fatalError("Invalid Wasm TableElementType")
    }
}

// MARK: - AddressType, MemoryInformation & IndexOrName Helpers

@_expose(Cxx)
func wasmAddressTypeFromWasmTypeKind(_ typeKindRaw: Int8) -> Int8 {
    switch typeKindRaw {
    case WasmTypeKind.i32.rawValue:
        WasmAddressTypeKindCode.i32
    case WasmTypeKind.i64.rawValue:
        WasmAddressTypeKindCode.i64
    default:
        fatalError("Invalid Wasm Type to AddressType conversion")
    }
}

@_expose(Cxx)
func wasmAddressTypeFromB3TypeKind(_ b3KindRaw: UInt32) -> Int8 {
    switch b3KindRaw {
    case WasmB3TypeKindCode.int32:
        WasmAddressTypeKindCode.i32
    case WasmB3TypeKindCode.int64:
        WasmAddressTypeKindCode.i64
    default:
        fatalError("Invalid Wasm Type to AddressType conversion")
    }
}

@_expose(Cxx)
func wasmAddressTypeAsWasmTypeKind(_ addrKindRaw: Int8) -> Int8 {
    switch addrKindRaw {
    case WasmAddressTypeKindCode.i32:
        WasmTypeKind.i32.rawValue
    case WasmAddressTypeKindCode.i64:
        WasmTypeKind.i64.rawValue
    default:
        fatalError("Invalid Wasm Type to AddressType conversion")
    }
}

@_expose(Cxx)
func wasmAddressTypeAsB3TypeKind(_ addrKindRaw: Int8) -> UInt32 {
    switch addrKindRaw {
    case WasmAddressTypeKindCode.i32:
        WasmB3TypeKindCode.int32
    case WasmAddressTypeKindCode.i64:
        WasmB3TypeKindCode.int64
    default:
        fatalError("Invalid Wasm Type to AddressType conversion")
    }
}

@_expose(Cxx)
func wasmMemoryAccessOverflows(_ isMemory64: Bool, _ first: UInt64, _ second: UInt64) -> Bool {
    if isMemory64 {
        return first.addingReportingOverflow(second).overflow
    }
    let max32 = UInt64(UInt32.max)
    if first > max32 || second > max32 {
        return true
    }
    return first + second > max32
}

@_expose(Cxx)
func wasmFormatIndexOrName(
    _ isEmptyOrNoSection: Bool,
    _ isIndex: Bool,
    _ index: UInt64,
    _ moduleName: borrowing WTF.String,
    _ funcName: borrowing WTF.String
) -> WTF.String {
    if isEmptyOrNoSection {
        if isIndex {
            return makeWTFString("wasm-stub[\(index)]")
        }
        return makeWTFString("wasm-stub")
    }
    var builder = WTF.StringBuilder()
    builder.append(moduleName)
    if isIndex {
        builder.append(makeWTFString(".wasm-function[\(index)]"))
    } else {
        builder.append(makeWTFString(".wasm-function["))
        builder.append(funcName)
        builder.append(makeWTFString("]"))
    }
    return JSC.temporalStringOf(&builder)
}

#endif // _pointerBitWidth(_64)
