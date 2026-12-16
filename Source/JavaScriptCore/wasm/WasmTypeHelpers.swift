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
    isConcreteSubRTT: (UInt64, UInt64) -> Bool
) -> Bool {
    // Before the typed funcref proposal there is no non-trivial subtyping.
    if sub.isNullable && !parent.isNullable {
        return false
    }

    if sub.isRefWithTypeIndex {
        if parent.isRefWithTypeIndex {
            return sub.index == parent.index || isConcreteSubRTT(sub.index, parent.index)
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
    isSubtypeSlow(sub, parent) { _, _ in isStrictSubRTT }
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

private func hashRTTMember(_ view: borrowing JSC.Wasm.WasmRecGroupView, memberIndex: UInt32) -> UInt32 {
    let header = view.rttHeader(memberIndex)
    if header.cachedHash != 0 {
        return header.cachedHash
    }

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
        let total = header.countA &+ header.countB
        var i: UInt32 = 0
        while i < total {
            let b = view.rttSlotBatch(memberIndex, i, true)
            if b.count > 0 { h = wtfPairIntHash(h, hashSlotType(b.f0)) }
            if b.count > 1 { h = wtfPairIntHash(h, hashSlotType(b.f1)) }
            if b.count > 2 { h = wtfPairIntHash(h, hashSlotType(b.f2)) }
            if b.count > 3 { h = wtfPairIntHash(h, hashSlotType(b.f3)) }
            if b.count > 4 { h = wtfPairIntHash(h, hashSlotType(b.f4)) }
            if b.count > 5 { h = wtfPairIntHash(h, hashSlotType(b.f5)) }
            if b.count > 6 { h = wtfPairIntHash(h, hashSlotType(b.f6)) }
            if b.count > 7 { h = wtfPairIntHash(h, hashSlotType(b.f7)) }
            i &+= 8
        }
    case .Struct:
        h = wtfPairIntHash(h, header.countA)
        var i: UInt32 = 0
        while i < header.countA {
            let b = view.rttSlotBatch(memberIndex, i, true)
            if b.count > 0 { h = wtfPairIntHash(h, hashField(b.f0)) }
            if b.count > 1 { h = wtfPairIntHash(h, hashField(b.f1)) }
            if b.count > 2 { h = wtfPairIntHash(h, hashField(b.f2)) }
            if b.count > 3 { h = wtfPairIntHash(h, hashField(b.f3)) }
            if b.count > 4 { h = wtfPairIntHash(h, hashField(b.f4)) }
            if b.count > 5 { h = wtfPairIntHash(h, hashField(b.f5)) }
            if b.count > 6 { h = wtfPairIntHash(h, hashField(b.f6)) }
            if b.count > 7 { h = wtfPairIntHash(h, hashField(b.f7)) }
            i &+= 8
        }
    case .Array:
        h = wtfPairIntHash(h, hashField(view.rttSlotBatch(memberIndex, 0, true).f0))
    @unknown default:
        fatalError("Invalid WasmRTTKind")
    }

    view.setRTTHash(memberIndex, h)
    return h
}

private func equalRTTMembers(
    _ viewA: borrowing JSC.Wasm.WasmRecGroupView,
    _ viewB: borrowing JSC.Wasm.WasmRecGroupView,
    memberIndex: UInt32
) -> Bool {
    let ha = viewA.rttHeader(memberIndex)
    let hb = viewB.rttHeader(memberIndex)

    // Cheap rejects first: kind / is_final / display depth / per-kind arity.
    if ha.kind != hb.kind || ha.isFinal != hb.isFinal || ha.displayDepth != hb.displayDepth {
        return false
    }

    switch ha.kind {
    case .Function:
        if ha.countA != hb.countA || ha.countB != hb.countB || ha.flags != hb.flags {
            return false
        }
    case .Struct:
        if ha.countA != hb.countA {
            return false
        }
    case .Array:
        break
    @unknown default:
        fatalError("Invalid WasmRTTKind")
    }

    if ha.hasSupertype {
        if ha.superIsIntraGroup != hb.superIsIntraGroup || ha.superRef != hb.superRef {
            return false
        }
    }

    switch ha.kind {
    case .Function:
        let total = ha.countA &+ ha.countB
        var i: UInt32 = 0
        while i < total {
            let a = viewA.rttSlotBatch(memberIndex, i, true)
            let b = viewB.rttSlotBatch(memberIndex, i, true)
            if a.count > 0 && !equalSlotTypes(a.f0, b.f0) { return false }
            if a.count > 1 && !equalSlotTypes(a.f1, b.f1) { return false }
            if a.count > 2 && !equalSlotTypes(a.f2, b.f2) { return false }
            if a.count > 3 && !equalSlotTypes(a.f3, b.f3) { return false }
            if a.count > 4 && !equalSlotTypes(a.f4, b.f4) { return false }
            if a.count > 5 && !equalSlotTypes(a.f5, b.f5) { return false }
            if a.count > 6 && !equalSlotTypes(a.f6, b.f6) { return false }
            if a.count > 7 && !equalSlotTypes(a.f7, b.f7) { return false }
            i &+= 8
        }
        return true
    case .Struct:
        var i: UInt32 = 0
        while i < ha.countA {
            let a = viewA.rttSlotBatch(memberIndex, i, true)
            let b = viewB.rttSlotBatch(memberIndex, i, true)
            if a.count > 0 && !equalFields(a.f0, b.f0) { return false }
            if a.count > 1 && !equalFields(a.f1, b.f1) { return false }
            if a.count > 2 && !equalFields(a.f2, b.f2) { return false }
            if a.count > 3 && !equalFields(a.f3, b.f3) { return false }
            if a.count > 4 && !equalFields(a.f4, b.f4) { return false }
            if a.count > 5 && !equalFields(a.f5, b.f5) { return false }
            if a.count > 6 && !equalFields(a.f6, b.f6) { return false }
            if a.count > 7 && !equalFields(a.f7, b.f7) { return false }
            i &+= 8
        }
        return true
    case .Array:
        return equalFields(viewA.rttSlotBatch(memberIndex, 0, true).f0, viewB.rttSlotBatch(memberIndex, 0, true).f0)
    @unknown default:
        fatalError("Invalid WasmRTTKind")
    }
}

@_expose(Cxx)
func wasmHashRTT(_ view: borrowing JSC.Wasm.WasmRecGroupView, _ isSingleton: Bool) -> UInt32 {
    if isSingleton {
        return hashRTTMember(view, memberIndex: 0)
    }
    let count = view.groupSize()
    var h = count
    for i in 0..<count {
        h = wtfPairIntHash(h, hashRTTMember(view, memberIndex: i))
    }
    return h
}

private enum RTTComparisonOp: UInt8 {
    case recGroupEqual = 0
    case singletonEqual = 1
    case structuralSubtype = 2
}

@_expose(Cxx)
func wasmCompareRTTViews(
    _ viewA: borrowing JSC.Wasm.WasmRecGroupView,
    _ viewB: borrowing JSC.Wasm.WasmRecGroupView,
    _ op: UInt8
) -> Bool {
    guard let comparison = RTTComparisonOp(rawValue: op) else {
        fatalError("Invalid RTTComparisonOp")
    }
    switch comparison {
    case .recGroupEqual:
        let countA = viewA.groupSize()
        if countA != viewB.groupSize() {
            return false
        }
        for i in 0..<countA where !equalRTTMembers(viewA, viewB, memberIndex: i) {
            return false
        }
        return true
    case .singletonEqual:
        return equalRTTMembers(viewA, viewB, memberIndex: 0)
    case .structuralSubtype:
        return rttIsStructuralSubtypeOf(viewA, viewB)
    }
}

private func rttIsStructuralSubtypeOf(
    _ subView: borrowing JSC.Wasm.WasmRecGroupView,
    _ superView: borrowing JSC.Wasm.WasmRecGroupView
) -> Bool {
    let subHeader = subView.rttHeader(0)
    let superHeader = superView.rttHeader(0)
    if subHeader.kind != superHeader.kind {
        return false
    }

    func checkTypeSubtype(_ sub: JSC.Wasm.WasmTypeDesc, _ parent: JSC.Wasm.WasmTypeDesc) -> Bool {
        if sub.isEqual(to: parent) {
            return true
        }
        return isSubtypeSlow(sub, parent) { subIdx, parentIdx in
            subView.isConcreteSubRTT(subIdx, parentIdx)
        }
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
        return checkTypeSubtype(subField.typeDesc, superField.typeDesc)
    }

    switch subHeader.kind {
    case .Function:
        if subHeader.countA != superHeader.countA || subHeader.countB != superHeader.countB {
            return false
        }
        var i: UInt32 = 0
        while i < subHeader.countA {
            let sup = superView.rttSlotBatch(0, i, false)
            let sub = subView.rttSlotBatch(0, i, false)
            let n = min(8, subHeader.countA &- i)
            if n > 0 && !checkTypeSubtype(sup.f0.typeDesc, sub.f0.typeDesc) { return false }
            if n > 1 && !checkTypeSubtype(sup.f1.typeDesc, sub.f1.typeDesc) { return false }
            if n > 2 && !checkTypeSubtype(sup.f2.typeDesc, sub.f2.typeDesc) { return false }
            if n > 3 && !checkTypeSubtype(sup.f3.typeDesc, sub.f3.typeDesc) { return false }
            if n > 4 && !checkTypeSubtype(sup.f4.typeDesc, sub.f4.typeDesc) { return false }
            if n > 5 && !checkTypeSubtype(sup.f5.typeDesc, sub.f5.typeDesc) { return false }
            if n > 6 && !checkTypeSubtype(sup.f6.typeDesc, sub.f6.typeDesc) { return false }
            if n > 7 && !checkTypeSubtype(sup.f7.typeDesc, sub.f7.typeDesc) { return false }
            i &+= 8
        }
        i = 0
        while i < subHeader.countB {
            let slotIndex = subHeader.countA &+ i
            let sub = subView.rttSlotBatch(0, slotIndex, false)
            let sup = superView.rttSlotBatch(0, slotIndex, false)
            let n = min(8, subHeader.countB &- i)
            if n > 0 && !checkTypeSubtype(sub.f0.typeDesc, sup.f0.typeDesc) { return false }
            if n > 1 && !checkTypeSubtype(sub.f1.typeDesc, sup.f1.typeDesc) { return false }
            if n > 2 && !checkTypeSubtype(sub.f2.typeDesc, sup.f2.typeDesc) { return false }
            if n > 3 && !checkTypeSubtype(sub.f3.typeDesc, sup.f3.typeDesc) { return false }
            if n > 4 && !checkTypeSubtype(sub.f4.typeDesc, sup.f4.typeDesc) { return false }
            if n > 5 && !checkTypeSubtype(sub.f5.typeDesc, sup.f5.typeDesc) { return false }
            if n > 6 && !checkTypeSubtype(sub.f6.typeDesc, sup.f6.typeDesc) { return false }
            if n > 7 && !checkTypeSubtype(sub.f7.typeDesc, sup.f7.typeDesc) { return false }
            i &+= 8
        }
        return true
    case .Struct:
        if subHeader.countA < superHeader.countA {
            return false
        }
        var i: UInt32 = 0
        while i < superHeader.countA {
            let sub = subView.rttSlotBatch(0, i, false)
            let sup = superView.rttSlotBatch(0, i, false)
            let n = min(8, superHeader.countA &- i)
            if n > 0 && !checkFieldSubtype(sub.f0, sup.f0) { return false }
            if n > 1 && !checkFieldSubtype(sub.f1, sup.f1) { return false }
            if n > 2 && !checkFieldSubtype(sub.f2, sup.f2) { return false }
            if n > 3 && !checkFieldSubtype(sub.f3, sup.f3) { return false }
            if n > 4 && !checkFieldSubtype(sub.f4, sup.f4) { return false }
            if n > 5 && !checkFieldSubtype(sub.f5, sup.f5) { return false }
            if n > 6 && !checkFieldSubtype(sub.f6, sup.f6) { return false }
            if n > 7 && !checkFieldSubtype(sub.f7, sup.f7) { return false }
            i &+= 8
        }
        return true
    case .Array:
        return checkFieldSubtype(subView.rttSlotBatch(0, 0, false).f0, superView.rttSlotBatch(0, 0, false).f0)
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

@_expose(Cxx)
func wasmFormatRTT(_ view: borrowing JSC.Wasm.WasmRecGroupView) -> WTF.String {
    let header = view.rttHeader(0)
    switch header.kind {
    case .Function:
        var result = "("
        for i in 0..<header.countA {
            if i > 0 {
                result += ", "
            }
            result += WasmTypeKind.requiredName(view.rttSlotBatch(0, i, false).f0.kind)
        }
        result += ") -> ["
        for i in 0..<header.countB {
            if i > 0 {
                result += ", "
            }
            result += WasmTypeKind.requiredName(view.rttSlotBatch(0, header.countA + i, false).f0.kind)
        }
        result += "]"
        return makeWTFString(result)
    case .Struct:
        var result = "("
        for i in 0..<header.countA {
            if i > 0 {
                result += ", "
            }
            let slot = view.rttSlotBatch(0, i, false).f0
            result += slot.mutability != 0 ? "immutable " : "mutable "
            result += slot.isPacked ? WasmPackedType.requiredName(slot.abstractOrPackedKind) : WasmTypeKind.requiredName(slot.kind)
        }
        result += ")"
        return makeWTFString(result)
    case .Array:
        let slot = view.rttSlotBatch(0, 0, false).f0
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
