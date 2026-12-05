// Copyright (C) 2015 Apple Inc. All rights reserved.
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

internal import WebCore_Private.Core.ContentExtensionsSwiftTypes

typealias DFABytecodeInstruction = WebCore.ContentExtensions.DFABytecodeInstruction
typealias DFABytecodeJumpSize = WebCore.ContentExtensions.DFABytecodeJumpSize
typealias DFABytecodeFlagsSize = WebCore.ContentExtensions.DFABytecodeFlagsSize
typealias DFABytecodeActionSize = WebCore.ContentExtensions.DFABytecodeActionSize

/// Writes a DFA's bytecode, as the interpreter reads it, after the bytecode already written.
struct DFABytecodeCompiler: ~Copyable {
    private struct CheckRange {
        var min: UInt8
        var max: UInt8
        var destination: UInt32
        var caseSensitive: Bool
    }

    private struct JumpTable {
        var min: UInt8 = 0
        var max: UInt8 = 0
        var caseSensitive = true
        // Where the table's destinations, one per character from min to max, start in the compiler's
        // jumpTableDestinations.
        var destinationsStart = 0

        var destinationIndices: Range<Int> {
            destinationsStart..<destinationsStart + Int(max - min) + 1
        }
    }

    private struct Transitions {
        var jumpTables: [JumpTable] = []
        var ranges: [CheckRange] = []
        var useFallbackTransition = false
        var fallbackTransitionTarget = UInt32.max

        mutating func removeAll() {
            jumpTables.removeAll(keepingCapacity: true)
            ranges.removeAll(keepingCapacity: true)
            useFallbackTransition = false
            fallbackTransitionTarget = .max
        }

        /// Moves the single-character ranges from `firstRange` to `lastRange` into a new jump table, whose
        /// destinations are appended to `jumpTableDestinations`.
        mutating func extractJumpTable(first firstRange: Int, last lastRange: Int, into jumpTableDestinations: inout UInt32Vector) {
            assert(lastRange > firstRange)
            assert(lastRange < ranges.count)

            var jumpTable = JumpTable()
            jumpTable.min = ranges[firstRange].min
            jumpTable.max = ranges[lastRange].max
            jumpTable.caseSensitive = ranges[lastRange].caseSensitive
            jumpTable.destinationsStart = jumpTableDestinations.count
            for range in ranges[firstRange...lastRange] {
                assert(range.caseSensitive == jumpTable.caseSensitive)
                assert(range.min == range.max)
                assert(range.min >= jumpTable.min)
                assert(range.min <= jumpTable.max)
                jumpTableDestinations.append(range.destination)
            }
            ranges.removeSubrange(firstRange...lastRange)
            assert(jumpTable.destinationIndices.upperBound == jumpTableDestinations.count)
            assert(jumpTable.min == jumpTable.max || jumpTable.destinationIndices.count > 1)
            jumpTables.append(jumpTable)
        }
    }

    // A jump to link once every node's start is known is five words in linkRecords: the jump's size in bytes, the
    // longest possible jump, the instruction's location, the jump's location and the destination node.
    private static let linkRecordWordCount = 5

    private static let actionFlagMask = WebCore.ContentExtensions.ActionFlagMask
    private static let uint24Max = UInt32(WebCore.ContentExtensions.UInt24Max)
    private static let int24Max = WebCore.ContentExtensions.Int24Max
    private static let int24Min = WebCore.ContentExtensions.Int24Min
    private static let noDestination = UInt32.max

    // The bytecode of the nodes already compiled, and then that of the node being compiled, appended to it when the
    // node is done.
    private var bytecode: ByteVector
    private var nodeBytecode: [UInt8]
    private let dfa: DFA
    private var maxNodeStartOffsets = UInt32Vector()
    private var nodeStartOffsets = UInt32Vector()
    private var linkRecords = UInt32Vector()
    private var destinations = UInt32Vector(repeating: noDestination, count: 128)
    // The destinations of every jump table of the node being compiled, in one array so that a jump table needs none of
    // its own. Kept out of Transitions, which stays copyable so that handing it between nodes moves no Vector.
    private var jumpTableDestinations = UInt32Vector()
    // The arrays of the last node's transitions, for the next node's to reuse.
    private var spareTransitions = Transitions()
    // DFANode.bestFallbackTarget's scratch space, kept for every node's call.
    private var fallbackTargetHistogram: [(target: UInt32, score: Int)] = []

    private init(dfa: consuming DFA, bytecode: consuming ByteVector, nodeBytecode: consuming [UInt8]) {
        self.dfa = dfa
        self.bytecode = bytecode
        self.nodeBytecode = consume nodeBytecode
    }

    /// Appends the bytecode of `dfa`, its header first, to `bytecode`.
    ///
    /// Each node's bytecode is built in `nodeBytecode`, which is empty before and after and keeps its storage for the
    /// next DFA's.
    static func compile(_ dfa: consuming DFA, into bytecode: inout ByteVector, nodeBytecode: inout [UInt8]) {
        assert(nodeBytecode.isEmpty)
        var spareNodeBytecode: [UInt8] = []
        swap(&spareNodeBytecode, &nodeBytecode)
        var compiler = DFABytecodeCompiler(dfa: dfa, bytecode: bytecode, nodeBytecode: consume spareNodeBytecode)
        compiler.compile()
        bytecode = compiler.takeBytecode(nodeBytecode: &nodeBytecode)
    }

    private consuming func takeBytecode(nodeBytecode spareNodeBytecode: inout [UInt8]) -> ByteVector {
        spareNodeBytecode = nodeBytecode
        return bytecode
    }

    // MARK: Emitting

    /// The size of the bytecode, the node being compiled's included.
    private var bytecodeSize: Int {
        bytecode.count + nodeBytecode.count
    }

    private mutating func appendNodeBytecode() {
        bytecode.append(contentsOf: nodeBytecode.span)
        nodeBytecode.removeAll(keepingCapacity: true)
    }

    private mutating func append<T: FixedWidthInteger>(_ value: T) {
        for byteIndex in 0..<MemoryLayout<T>.size {
            nodeBytecode.append(UInt8(truncatingIfNeeded: value >> (8 * byteIndex)))
        }
    }

    private mutating func append24BitUnsignedInteger(_ value: UInt32) {
        append(UInt16(truncatingIfNeeded: value))
        append(UInt8(truncatingIfNeeded: value >> 16))
    }

    private mutating func appendZeroes(_ jumpSize: DFABytecodeJumpSize) {
        // These values will be set when linking.
        nodeBytecode.append(contentsOf: repeatElement(0, count: Self.size(of: jumpSize)))
    }

    private static func size(of jumpSize: DFABytecodeJumpSize) -> Int {
        switch jumpSize {
        case .Int8:
            1
        case .Int16:
            2
        case .Int24:
            3
        case .Int32:
            4
        @unknown default:
            fatalError("A jump size the bytecode does not have")
        }
    }

    private static func setBits<T: FixedWidthInteger>(_ value: T, at index: UInt32, in bytecode: inout MutableSpan<UInt8>) {
        let index = Int(index)
        precondition(index + MemoryLayout<T>.size <= bytecode.count)
        for byteIndex in 0..<MemoryLayout<T>.size {
            assert(
                bytecode[index + byteIndex] == 0,
                "Right now we should only be using setBits to overwrite values that were zero as a placeholder."
            )
            bytecode[index + byteIndex] = UInt8(truncatingIfNeeded: value >> (8 * byteIndex))
        }
    }

    private static func flagsSize(_ flags: UInt32) -> DFABytecodeFlagsSize {
        switch byteCount(of: flags) {
        case 1: .UInt8
        case 2: .UInt16
        case 3: .UInt24
        default: .UInt32
        }
    }

    private static func actionSize(_ actionWithoutFlags: UInt32) -> DFABytecodeActionSize {
        switch byteCount(of: actionWithoutFlags) {
        case 1: .UInt8
        case 2: .UInt16
        case 3: .UInt24
        default: .UInt32
        }
    }

    /// The fewest bytes, 1 to 4, that hold `integer`.
    private static func byteCount(of integer: UInt32) -> UInt32 {
        if integer <= UInt8.max {
            return 1
        }
        if integer <= UInt16.max {
            return 2
        }
        if integer <= uint24Max {
            return 3
        }
        return 4
    }

    private static func flags(of action: UInt64) -> UInt32 {
        UInt32(truncatingIfNeeded: (action & actionFlagMask) >> 32)
    }

    private static func appendActionBytecodeSize(_ action: UInt64) -> UInt32 {
        let flags = flags(of: action)
        return 1 + (flags != 0 ? byteCount(of: flags) : 0) + byteCount(of: UInt32(truncatingIfNeeded: action))
    }

    private mutating func appendVariableLengthUnsignedInteger(_ integer: UInt32) {
        if integer <= UInt8.max {
            append(UInt8(integer))
        } else if integer <= UInt16.max {
            append(UInt16(integer))
        } else if integer <= Self.uint24Max {
            append24BitUnsignedInteger(integer)
        } else {
            append(integer)
        }
    }

    private mutating func emitAppendAction(_ action: UInt64) {
        let actionWithoutFlags = UInt32(truncatingIfNeeded: action)
        let actionSize = Self.actionSize(actionWithoutFlags)

        // High bits are used to store flags (ContentExtensionCompiler.compile).
        let flags = Self.flags(of: action)
        if flags != 0 {
            let flagsSize = Self.flagsSize(flags)
            append(DFABytecodeInstruction.TestFlagsAndAppendAction.rawValue | flagsSize.rawValue | actionSize.rawValue)
            appendVariableLengthUnsignedInteger(flags)
            appendVariableLengthUnsignedInteger(actionWithoutFlags)
            return
        }

        append(DFABytecodeInstruction.AppendAction.rawValue | actionSize.rawValue)
        appendVariableLengthUnsignedInteger(actionWithoutFlags)
    }

    private func longestPossibleJump(instructionLocation: UInt32, sourceNodeIndex: UInt32, destinationNodeIndex: UInt32) -> Int32 {
        let destinationStart = nodeStartOffsets[Int(destinationNodeIndex)]
        if destinationStart == Self.noDestination {
            // Jumping to a node that hasn't been compiled yet, we don't know exactly how far forward we will need to jump,
            // so make sure we have enough room for the worst possible case, the farthest possible jump
            // which would be the distance if there were no compacted branches between this jump and its destination.
            let sourceStart = nodeStartOffsets[Int(sourceNodeIndex)]
            assert(instructionLocation >= sourceStart)
            assert(maxNodeStartOffsets[Int(destinationNodeIndex)] > maxNodeStartOffsets[Int(sourceNodeIndex)])
            assert(sourceStart != Self.noDestination)
            return Int32(
                bitPattern: maxNodeStartOffsets[Int(destinationNodeIndex)] &- maxNodeStartOffsets[Int(sourceNodeIndex)]
                    &- (sourceStart &- instructionLocation)
            )
        }

        // Jumping to an already compiled node, we already know exactly where we will need to jump to.
        assert(destinationStart <= instructionLocation)
        return Int32(bitPattern: destinationStart &- instructionLocation)
    }

    private static func smallestPossibleJumpSize(_ longestPossibleJump: Int32) -> DFABytecodeJumpSize {
        if Int8(exactly: longestPossibleJump) != nil {
            return .Int8
        }
        if Int16(exactly: longestPossibleJump) != nil {
            return .Int16
        }
        if longestPossibleJump <= int24Max && longestPossibleJump >= int24Min {
            return .Int24
        }
        return .Int32
    }

    /// Emits an instruction whose jump distance follows its operands, the distance left zero until linking.
    private mutating func emitJumpingInstruction(
        _ instruction: DFABytecodeInstruction,
        firstOperand: UInt8? = nil,
        secondOperand: UInt8? = nil,
        sourceNodeIndex: UInt32,
        destinationNodeIndex: UInt32
    ) {
        let instructionLocation = UInt32(bytecodeSize)
        let jumpLocation = instructionLocation + 1 + (firstOperand != nil ? 1 : 0) + (secondOperand != nil ? 1 : 0)
        let longestPossibleJumpDistance = longestPossibleJump(
            instructionLocation: instructionLocation,
            sourceNodeIndex: sourceNodeIndex,
            destinationNodeIndex: destinationNodeIndex
        )
        let jumpSize = Self.smallestPossibleJumpSize(longestPossibleJumpDistance)
        append(instruction.rawValue | jumpSize.rawValue)
        if let firstOperand {
            append(firstOperand)
        }
        if let secondOperand {
            append(secondOperand)
        }
        appendLinkRecord(
            jumpSize: jumpSize,
            longestPossibleJump: longestPossibleJumpDistance,
            instructionLocation: instructionLocation,
            jumpLocation: jumpLocation,
            destinationNodeIndex: destinationNodeIndex
        )
        appendZeroes(jumpSize)
    }

    private mutating func emitJump(sourceNodeIndex: UInt32, destinationNodeIndex: UInt32) {
        emitJumpingInstruction(.Jump, sourceNodeIndex: sourceNodeIndex, destinationNodeIndex: destinationNodeIndex)
    }

    private mutating func emitCheckValue(_ value: UInt8, sourceNodeIndex: UInt32, destinationNodeIndex: UInt32, caseSensitive: Bool) {
        emitJumpingInstruction(
            caseSensitive ? .CheckValueCaseSensitive : .CheckValueCaseInsensitive,
            firstOperand: value,
            sourceNodeIndex: sourceNodeIndex,
            destinationNodeIndex: destinationNodeIndex
        )
    }

    private mutating func emitCheckValueRange(
        lowValue: UInt8,
        highValue: UInt8,
        sourceNodeIndex: UInt32,
        destinationNodeIndex: UInt32,
        caseSensitive: Bool
    ) {
        assert(lowValue < highValue, "The instruction semantic impose lowValue is strictly less than highValue.")
        emitJumpingInstruction(
            caseSensitive ? .CheckValueRangeCaseSensitive : .CheckValueRangeCaseInsensitive,
            firstOperand: lowValue,
            secondOperand: highValue,
            sourceNodeIndex: sourceNodeIndex,
            destinationNodeIndex: destinationNodeIndex
        )
    }

    private mutating func emitTerminate() {
        append(DFABytecodeInstruction.Terminate.rawValue)
    }

    // MARK: Compiling nodes

    private mutating func compileNode(_ index: UInt32, root: Bool) {
        let startSize = bytecodeSize
        let node = dfa.node(at: Int(index))
        if node.isKilled {
            assert(nodeStartOffsets[Int(index)] == Self.noDestination)
            return
        }

        // Record starting index for linking.
        if !root {
            nodeStartOffsets[Int(index)] = UInt32(bytecodeSize)
        }

        for actionIndex in node.actionIndices {
            let action = dfa.actions.span[actionIndex]
            emitAppendAction(action)
        }

        // If we jump to the root, we don't want to re-add its actions to a HashSet.
        // We know we have already added them because the root is always compiled first and we always start interpreting at the beginning.
        if root {
            nodeStartOffsets[Int(index)] = UInt32(bytecodeSize)
        }

        compileNodeTransitions(index)

        assert(bytecodeSize - startSize <= compiledNodeMaxBytecodeSize(index))
        appendNodeBytecode()
    }

    private mutating func compiledNodeMaxBytecodeSize(_ index: UInt32) -> UInt32 {
        let node = dfa.node(at: Int(index))
        if node.isKilled {
            return 0
        }
        var size: UInt32 = 0
        do {
            let actions = node.actions(in: dfa)
            for actionIndex in actions.indices {
                size &+= Self.appendActionBytecodeSize(actions[actionIndex])
            }
        }
        return size &+ nodeTransitionsMaxBytecodeSize(node)
    }

    /// Fills `transitions` with the node's, from a cleared table of one destination per character.
    private mutating func computeTransitions(_ node: DFANode, into transitions: inout Transitions) {
        transitions.removeAll()
        jumpTableDestinations.removeAll()
        fillDestinationTable(node, into: &transitions)
        appendCheckRanges(into: &transitions)
        extractJumpTables(&transitions)
    }

    /// Clears the table of one destination per character and fills it with the node's transitions, except those its
    /// fallback transition covers.
    private mutating func fillDestinationTable(_ node: DFANode, into transitions: inout Transitions) {
        var destinationTable = destinations.mutableSpan
        for index in destinationTable.indices {
            destinationTable[index] = Self.noDestination
        }

        transitions.useFallbackTransition = node.canUseFallbackTransition(in: dfa)
        if transitions.useFallbackTransition {
            transitions.fallbackTransitionTarget = node.bestFallbackTarget(in: dfa, histogram: &fallbackTargetHistogram)
        }

        for transitionIndex in node.transitionIndices {
            let range = dfa.transitionRange(at: transitionIndex)
            let targetNodeIndex = dfa.transitionDestination(at: transitionIndex)
            if transitions.useFallbackTransition && transitions.fallbackTransitionTarget == targetNodeIndex {
                continue
            }
            for character in range.first...range.last {
                destinationTable[Int(character)] = targetNodeIndex
            }
        }
    }

    /// Appends a range for each run of characters with one destination in the destination table, folding an
    /// upper-case run into a case-insensitive range when its lower-case characters have the same destination.
    private mutating func appendCheckRanges(into transitions: inout Transitions) {
        var destinationTable = destinations.mutableSpan
        var rangeMin = 0
        var hasRangeMin = false
        for i in 0..<128 {
            if hasRangeMin {
                if destinationTable[i] != destinationTable[rangeMin] {
                    // This is the end of a range. Check if it can be case insensitive.
                    let rangeMax = i - 1
                    var caseSensitive = true
                    if rangeMin >= Int(UInt8(ascii: "A")) && rangeMax <= Int(UInt8(ascii: "Z")) {
                        caseSensitive = false
                        for rangeIndex in rangeMin...rangeMax
                        where destinationTable[rangeMin] != destinationTable[Int(WTF.toASCIILower(UInt8(rangeIndex)))] {
                            caseSensitive = true
                            break
                        }
                    }

                    if !caseSensitive {
                        // If all the lower-case destinations are the same as the upper-case destinations,
                        // then they will be covered by a case-insensitive range and will not need their own range.
                        for rangeIndex in rangeMin...rangeMax {
                            let lower = Int(WTF.toASCIILower(UInt8(rangeIndex)))
                            assert(destinationTable[rangeMin] == destinationTable[lower])
                            destinationTable[lower] = Self.noDestination
                        }
                        transitions.ranges.append(
                            CheckRange(
                                min: WTF.toASCIILower(UInt8(rangeMin)),
                                max: WTF.toASCIILower(UInt8(rangeMax)),
                                destination: destinationTable[rangeMin],
                                caseSensitive: caseSensitive
                            )
                        )
                    } else {
                        transitions.ranges.append(
                            CheckRange(
                                min: UInt8(rangeMin),
                                max: UInt8(rangeMax),
                                destination: destinationTable[rangeMin],
                                caseSensitive: caseSensitive
                            )
                        )
                    }

                    if destinationTable[i] == Self.noDestination {
                        hasRangeMin = false
                    } else {
                        rangeMin = i
                    }
                }
            } else if destinationTable[i] != Self.noDestination {
                rangeMin = i
                hasRangeMin = true
            }
        }
        if hasRangeMin {
            // Ranges are appended after passing the end of them.
            // If a range goes to 127, we will have an uncommitted rangeMin because the loop does not check 128.
            // If a range goes to 127, there will never be values higher than it, so checking for case-insensitive ranges would always fail.
            transitions.ranges.append(
                CheckRange(min: UInt8(rangeMin), max: 127, destination: destinationTable[rangeMin], caseSensitive: true)
            )
        }
    }

    /// Replaces each run of two or more single-character ranges that follow one another, with one case sensitivity,
    /// by a jump table.
    private mutating func extractJumpTables(_ transitions: inout Transitions) {
        var rangePosition = 0
        var baseRangePosition: Int?
        while rangePosition < transitions.ranges.count {
            let range = transitions.ranges[rangePosition]
            if let base = baseRangePosition {
                if range.min != range.max
                    || transitions.ranges[base].caseSensitive != range.caseSensitive
                    || Int(transitions.ranges[rangePosition - 1].max) + 1 != Int(range.min)
                {
                    if rangePosition - base > 1 {
                        transitions.extractJumpTable(first: base, last: rangePosition - 1, into: &jumpTableDestinations)
                        rangePosition = base
                    }
                    baseRangePosition = nil
                }
            } else if range.min == range.max {
                baseRangePosition = rangePosition
            }
            rangePosition += 1
        }

        if let base = baseRangePosition, transitions.ranges.count - base > 1 {
            transitions.extractJumpTable(first: base, last: transitions.ranges.count - 1, into: &jumpTableDestinations)
        }
    }

    /// The node's transitions, in the arrays of the last node's; give them back with `reuseTransitions(_:)`.
    private mutating func transitions(_ node: DFANode) -> Transitions {
        var transitions = Transitions()
        swap(&transitions, &spareTransitions)
        computeTransitions(node, into: &transitions)
        return transitions
    }

    private mutating func reuseTransitions(_ transitions: consuming Transitions) {
        spareTransitions = transitions
    }

    private static func checkForJumpTableMaxBytecodeSize(_ jumpTable: JumpTable) -> UInt32 {
        let baselineSize: UInt32 = 1 + 2
        let targetsSize = UInt32(jumpTable.max - jumpTable.min + 1) * 4
        return baselineSize + targetsSize
    }

    private static func checkForRangeMaxBytecodeSize(_ range: CheckRange) -> UInt32 {
        if range.min == range.max {
            return 1 + 1 + 4
        }
        return 1 + 2 + 4
    }

    private mutating func compileJumpTable(nodeIndex: UInt32, _ jumpTable: JumpTable) {
        let startSize = bytecodeSize
        assert(jumpTable.max < 128, "The DFA engine only supports the ASCII alphabet.")
        assert(jumpTable.min <= jumpTable.max)

        let instructionLocation = UInt32(bytecodeSize)
        var jumpSize = DFABytecodeJumpSize.Int8
        for destinationIndex in jumpTable.destinationIndices {
            let destinationNodeIndex = jumpTableDestinations[destinationIndex]
            let longestPossibleJumpDistance = longestPossibleJump(
                instructionLocation: instructionLocation,
                sourceNodeIndex: nodeIndex,
                destinationNodeIndex: destinationNodeIndex
            )
            let localJumpSize = Self.smallestPossibleJumpSize(longestPossibleJumpDistance)
            if localJumpSize.rawValue > jumpSize.rawValue {
                jumpSize = localJumpSize
            }
        }

        let instruction: DFABytecodeInstruction = jumpTable.caseSensitive ? .JumpTableCaseSensitive : .JumpTableCaseInsensitive
        append(instruction.rawValue | jumpSize.rawValue)
        append(jumpTable.min)
        append(jumpTable.max)

        for destinationIndex in jumpTable.destinationIndices {
            let destinationNodeIndex = jumpTableDestinations[destinationIndex]
            let longestPossibleJumpDistance = longestPossibleJump(
                instructionLocation: instructionLocation,
                sourceNodeIndex: nodeIndex,
                destinationNodeIndex: destinationNodeIndex
            )
            appendLinkRecord(
                jumpSize: jumpSize,
                longestPossibleJump: longestPossibleJumpDistance,
                instructionLocation: instructionLocation,
                jumpLocation: UInt32(bytecodeSize),
                destinationNodeIndex: destinationNodeIndex
            )
            appendZeroes(jumpSize)
        }

        assert(bytecodeSize - startSize <= Self.checkForJumpTableMaxBytecodeSize(jumpTable))
    }

    private mutating func compileCheckForRange(nodeIndex: UInt32, _ range: CheckRange) {
        let startSize = bytecodeSize
        assert(range.max < 128, "The DFA engine only supports the ASCII alphabet.")
        assert(range.min <= range.max)

        if range.min == range.max {
            emitCheckValue(
                range.min,
                sourceNodeIndex: nodeIndex,
                destinationNodeIndex: range.destination,
                caseSensitive: range.caseSensitive
            )
        } else {
            emitCheckValueRange(
                lowValue: range.min,
                highValue: range.max,
                sourceNodeIndex: nodeIndex,
                destinationNodeIndex: range.destination,
                caseSensitive: range.caseSensitive
            )
        }

        assert(bytecodeSize - startSize <= Self.checkForRangeMaxBytecodeSize(range))
    }

    private mutating func nodeTransitionsMaxBytecodeSize(_ node: DFANode) -> UInt32 {
        var size: UInt32 = 0
        let nodeTransitions = transitions(node)
        for jumpTable in nodeTransitions.jumpTables {
            size &+= Self.checkForJumpTableMaxBytecodeSize(jumpTable)
        }
        for range in nodeTransitions.ranges {
            size &+= Self.checkForRangeMaxBytecodeSize(range)
        }
        // A jump with the largest distance, or a terminate.
        size &+= nodeTransitions.useFallbackTransition ? 1 + 4 : 1
        reuseTransitions(nodeTransitions)
        return size
    }

    private mutating func compileNodeTransitions(_ nodeIndex: UInt32) {
        let node = dfa.node(at: Int(nodeIndex))
        let startSize = bytecodeSize

        let nodeTransitions = transitions(node)
        for jumpTable in nodeTransitions.jumpTables {
            compileJumpTable(nodeIndex: nodeIndex, jumpTable)
        }
        for range in nodeTransitions.ranges {
            compileCheckForRange(nodeIndex: nodeIndex, range)
        }
        if nodeTransitions.useFallbackTransition {
            emitJump(sourceNodeIndex: nodeIndex, destinationNodeIndex: nodeTransitions.fallbackTransitionTarget)
        } else {
            emitTerminate()
        }
        reuseTransitions(nodeTransitions)

        assert(bytecodeSize - startSize <= nodeTransitionsMaxBytecodeSize(node))
    }

    // MARK: Compiling the DFA

    private mutating func compile() {
        let startLocation = UInt32(bytecodeSize)
        // The header (DFAHeader) is set when we are finished compiling this DFA.
        append(UInt32(0))

        let nodeCount = dfa.nodeCount
        let root = dfa.root
        nodeStartOffsets = UInt32Vector(repeating: Self.noDestination, count: nodeCount)

        // Populate maxNodeStartOffsets with a worst-case index of where the node would be with no branch compaction.
        // Compacting the branches using 1-4 byte signed jump distances should only make nodes closer together than this.
        // Like nodeStartOffsets, these are offsets in bytecode, which can hold earlier DFAs: they start at startLocation.
        assert(maxNodeStartOffsets.count == 0)
        maxNodeStartOffsets = UInt32Vector(repeating: 0, count: nodeCount)
        let headerSize = UInt32(MemoryLayout<UInt32>.size)
        var rootActionsSize: UInt32 = 0
        do {
            let rootActions = dfa.node(at: Int(root)).actions(in: dfa)
            for actionIndex in rootActions.indices {
                rootActionsSize &+= Self.appendActionBytecodeSize(rootActions[actionIndex])
            }
        }
        maxNodeStartOffsets[Int(root)] = startLocation &+ headerSize &+ rootActionsSize
        // The header goes into nodeBytecode with the root's bytecode, so the root's size includes it.
        var largestNodeBytecodeSize = headerSize &+ compiledNodeMaxBytecodeSize(root)
        var nextIndex = startLocation &+ largestNodeBytecodeSize
        for i in 0..<UInt32(nodeCount) where i != root {
            maxNodeStartOffsets[Int(i)] = nextIndex
            let nodeBytecodeSize = compiledNodeMaxBytecodeSize(i)
            nextIndex &+= nodeBytecodeSize
            largestNodeBytecodeSize = max(largestNodeBytecodeSize, nodeBytecodeSize)
        }
        nodeBytecode.reserveCapacity(Int(largestNodeBytecodeSize))

        // Make sure the root is always at the beginning of the bytecode.
        compileNode(root, root: true)
        for i in 0..<UInt32(nodeCount) where i != root {
            compileNode(i, root: false)
        }

        for i in 0..<nodeCount where nodeStartOffsets[i] != Self.noDestination {
            assert(maxNodeStartOffsets[i] >= nodeStartOffsets[i])
        }

        // The header, if no node appended it.
        appendNodeBytecode()

        var bytes = bytecode.mutableSpan
        let records: Span<UInt32> = linkRecords.span
        Self.link(records, nodeStartOffsets: nodeStartOffsets.span, in: &bytes)
        Self.setBits(UInt32(bytes.count) &- startLocation, at: startLocation, in: &bytes)
    }

    private mutating func appendLinkRecord(
        jumpSize: DFABytecodeJumpSize,
        longestPossibleJump: Int32,
        instructionLocation: UInt32,
        jumpLocation: UInt32,
        destinationNodeIndex: UInt32
    ) {
        linkRecords.append(UInt32(Self.size(of: jumpSize)))
        linkRecords.append(UInt32(bitPattern: longestPossibleJump))
        linkRecords.append(instructionLocation)
        linkRecords.append(jumpLocation)
        linkRecords.append(destinationNodeIndex)
    }

    private static func link(_ linkRecords: Span<UInt32>, nodeStartOffsets: Span<UInt32>, in bytecode: inout MutableSpan<UInt8>) {
        for record in stride(from: 0, to: linkRecords.count, by: linkRecordWordCount) {
            let jumpByteCount = linkRecords[record]
            let longestPossibleJump = Int32(bitPattern: linkRecords[record + 1])
            let instructionLocation = linkRecords[record + 2]
            let jumpLocation = linkRecords[record + 3]
            let destination = nodeStartOffsets[Int(linkRecords[record + 4])]
            precondition(destination < UInt32(Int32.max))
            let distance = Int32(bitPattern: destination &- instructionLocation)
            assert(distance.magnitude <= longestPossibleJump.magnitude)

            switch jumpByteCount {
            case 1:
                guard let distance = Int8(exactly: distance) else {
                    preconditionFailure()
                }
                Self.setBits(distance, at: jumpLocation, in: &bytecode)
            case 2:
                guard let distance = Int16(exactly: distance) else {
                    preconditionFailure()
                }
                Self.setBits(distance, at: jumpLocation, in: &bytecode)
            case 3:
                precondition(distance >= Self.int24Min && distance <= Self.int24Max)
                Self.setBits(UInt16(truncatingIfNeeded: distance), at: jumpLocation, in: &bytecode)
                Self.setBits(Int8(truncatingIfNeeded: distance >> 16), at: jumpLocation + 2, in: &bytecode)
            case 4:
                Self.setBits(distance, at: jumpLocation, in: &bytecode)
            default:
                preconditionFailure("A jump size the bytecode does not have")
            }
        }
    }
}
