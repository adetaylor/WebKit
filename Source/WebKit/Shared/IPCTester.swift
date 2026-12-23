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

#if WTF_PLATFORM_COCOA
import CoreGraphics
import CoreText
import Dispatch
import Foundation
#endif
#if ENABLE_IPC_TESTING_API || WTF_PLATFORM_COCOA
import WebCore_Private
import WebKit_Internal
import wtf
#endif

#if ENABLE_IPC_TESTING_API

// The IPCTester messages that Swift implements. The class's SWIFT_PRIVATE_FILEID names this file, so its private members
// are visible here and nowhere else in Swift. It compiles to nothing unless the IPC testing API is on (Debug and ASAN
// builds).
extension WebKit.IPCTester {
    @cxx
    @implementation
    func checkTestParameter(_ connection: IPC.Connection, _ param: WebKit.TestParameter) {
        if param.value >= 100 {
            // Equivalent of MESSAGE_CHECK_WITH_MESSAGE_BASE: the log has the message; the error string has the condition
            // and the quoted message.
            IPC.Connection.logFailedMessageCheck(
                WTF.String(fromUTF8: "Test parameter must be less than 100"),
                WTF.String(fromUTF8: #function),
                WTF.String(fromUTF8: #fileID),
                UInt32(truncatingIfNeeded: #line)
            )
            connection.markCurrentlyDispatchedMessageAsInvalid(
                WTF.String(fromUTF8: "Message check failed: param.value < 100 - \"Test parameter must be less than 100\"")
            )
            return
        }
    }

    @MainActor
    func stopMessageTesting(connection: IPC.Connection) {
        stopIfNeeded()
    }

    @MainActor
    func asyncPing(connection: IPC.Connection, value: UInt32) -> UInt32 {
        value &+ 1
    }

    @MainActor
    func syncPing(connection: IPC.Connection, value: UInt32) -> UInt32 {
        value &+ 1
    }

    @MainActor
    func syncPingEmptyReply(connection: IPC.Connection, value: UInt32) {
    }

    @MainActor
    func emptyMessageWithReply(connection: IPC.Connection) -> UInt64 {
        0x1
    }
}

#endif // ENABLE_IPC_TESTING_API

#if WTF_PLATFORM_COCOA

@used
@_expose(Cxx)
func ipcTestEmptyWTFStringIsNonNull() -> Bool {
    let empty = WTF.String("")
    return !empty.isNull() && empty.isEmpty()
}

#if ENABLE_SWIFT_IPC_RECEIVERS

@used
@_expose(Cxx)
func ipcTestDecodeAndCopyReadOnlySharedMemory(_ decoder: inout IPC.SwiftDecoder) -> Int {
    guard let handle = try? IPCTypes.SharedMemoryHandle.decode(from: &decoder),
        let mapped = handle.mapReadOnly()
    else {
        return -1
    }
    let snapshot = mapped.copyBytes()
    guard !snapshot.isEmpty, snapshot.allSatisfy({ $0 == 0xA5 }) else {
        return -2
    }
    return snapshot.count
}

@used
@_expose(Cxx)
func ipcTestValidatedWriteCommandParse() -> Bool {
    typealias Command = WebKit.FileSystemStorageHandle.ValidatedWriteCommand
    let overflowOffset = UInt64(Int64.max) + 1

    guard case .failure(.missingArgument) = Command.parse(type: .truncate, position: nil, size: nil, dataBytes: []) else {
        return false
    }
    guard case .failure(.missingArgument) = Command.parse(type: .seek, position: nil, size: nil, dataBytes: []) else {
        return false
    }
    guard case .failure(.unknown) = Command.parse(type: .write, position: overflowOffset, size: nil, dataBytes: [1, 2]) else {
        return false
    }
    guard case .failure(.unknown) = Command.parse(type: .seek, position: overflowOffset, size: nil, dataBytes: []) else {
        return false
    }
    guard case .failure(.unknown) = Command.parse(type: .truncate, position: nil, size: overflowOffset, dataBytes: []) else {
        return false
    }
    guard
        case .success(.write(let writeOffset, let bytes)) = Command.parse(
            type: .write,
            position: 16,
            size: nil,
            dataBytes: [0xAB, 0xCD]
        ),
        writeOffset?.signed == 16,
        bytes == [0xAB, 0xCD]
    else {
        return false
    }
    guard
        case .success(.write(let unpositionedOffset, let unpositionedBytes)) = Command.parse(
            type: .write,
            position: nil,
            size: nil,
            dataBytes: [0xEF]
        ),
        unpositionedOffset == nil,
        unpositionedBytes == [0xEF]
    else {
        return false
    }
    guard case .success(.seek(let seekOffset)) = Command.parse(type: .seek, position: 32, size: nil, dataBytes: []),
        seekOffset.signed == 32
    else {
        return false
    }
    guard case .success(.truncate(let truncateSize)) = Command.parse(type: .truncate, position: nil, size: 64, dataBytes: []),
        truncateSize.signed == 64
    else {
        return false
    }
    return true
}

@used
@_expose(Cxx)
func ipcTestWTFStringEncodeNullAndEmpty(_ encoder: IPC.SwiftReplyEncoder) {
    IPCCoding.WTFString.encode(nil, to: encoder)
    IPCCoding.WTFString.encode("", to: encoder)
    IPCCoding.WTFString.encode("hello", to: encoder)
}

@used
@_expose(Cxx)
func ipcTestWTFStringDecodeNullAndEmpty(_ decoder: inout IPC.SwiftDecoder) -> Bool {
    do {
        let first = try IPCCoding.WTFString.decode(from: &decoder)
        let second = try IPCCoding.WTFString.decode(from: &decoder)
        let third = try IPCCoding.WTFString.decode(from: &decoder)
        return first == nil && second == "" && third == "hello" && decoder.isValid()
    } catch {
        return false
    }
}

#if ENABLE_GPU_PROCESS_CG_RENDERER_SWIFT
@used
@_expose(Cxx)
func ipcTestGlyphRunDecodeAndFontSafety(
    _ shortDecoder: inout IPC.SwiftDecoder,
    _ validDecoder: inout IPC.SwiftDecoder
) -> Bool {
    if IPCRecordedGlyphRun.decode(count: Int.max / 32, from: &shortDecoder) != nil || shortDecoder.isValid() {
        return false
    }
    guard let run = IPCRecordedGlyphRun.decode(count: 2, from: &validDecoder), validDecoder.isValid(), run.count == 2 else {
        return false
    }
    let font = CTFontCreateWithName("Helvetica" as CFString, 12.0, nil)
    run.setRecordedFont(font, facts: CGRendererGlyphFontFacts())
    var observedCount = 0
    run.withFontGlyphsAndAdvances { _, glyphs, advances in
        if glyphs.count == 2 && advances.count == 2 {
            observedCount = 2
        }
    }
    return observedCount == 2
}

@used
@_expose(Cxx)
func ipcTestConsumingPendingRecordingRelease() -> Bool {
    WebKit.RemoteRenderingBackend.verifyConsumingPendingReleaseTransfersUniqueReferenceForTesting()
}
#endif

#if ENABLE_GPU_PROCESS && ENABLE_VIDEO
@used
@_expose(Cxx)
func ipcTestVideoFrameHeapCloseUnblocksAndRejectsWaiters() -> Bool {
    let heap = VideoFrameHeap()
    let startedWait = DispatchSemaphore(value: 0)
    let finishedWait = DispatchSemaphore(value: 0)
    DispatchQueue.global(qos: .userInitiated)
        .async {
            startedWait.signal()
            _ = heap.readPixelBuffer(identifier: 42, version: 0)
            finishedWait.signal()
        }
    startedWait.wait()
    Thread.sleep(forTimeInterval: 0.02)
    guard heap.beginClose() else {
        return false
    }
    heap.finishClose()
    guard finishedWait.wait(timeout: .now() + 2.0) == .success else {
        return false
    }
    let postCloseStart = DispatchTime.now()
    let postCloseFrame = heap.readPixelBuffer(identifier: 43, version: 0)
    let elapsedNs = DispatchTime.now().uptimeNanoseconds - postCloseStart.uptimeNanoseconds
    return postCloseFrame == nil && elapsedNs < 1_000_000_000
}
#endif

#if ENABLE_GPU_PROCESS_MODEL && ENABLE_GPU_PROCESS_WEBGPU_SWIFT
@used
@_expose(Cxx)
func ipcTestModelConverterRejectsMalformedDescriptors() -> Bool {
    var badMaterial = WebModel.UpdateMaterialDescriptor()
    badMaterial.identifier.path = WTF.String("/Material")
    badMaterial.identifier.value = WTF.String("00000000-0000-4000-8000-000000000001")
    var float4Node = WebModel.Node()
    float4Node.bridgeNodeType = .Constant
    float4Node.constant.constant = .float4
    float4Node.constant.name = WTF.String("c")
    badMaterial.materialGraph.nodes.append(consuming: float4Node)
    badMaterial.materialGraph.arguments.bridgeNodeType = .Arguments
    badMaterial.materialGraph.results.bridgeNodeType = .Results

    var rejectedShortConstant = false
    do {
        _ = try WKBridgeUpdateMaterial(validating: badMaterial)
    } catch {
        rejectedShortConstant = true
    }
    guard rejectedShortConstant else {
        return false
    }

    var badColorMaterial = WebModel.UpdateMaterialDescriptor()
    badColorMaterial.identifier.path = WTF.String("/ColorMaterial")
    badColorMaterial.identifier.value = WTF.String("00000000-0000-4000-8000-000000000002")
    var colorNode = WebModel.Node()
    colorNode.bridgeNodeType = .Constant
    colorNode.constant.constant = .color4f
    colorNode.constant.name = WTF.String("col")
    colorNode.constant.constantValues.append(consuming: WebModel.makeNumberOrString(1.0))
    badColorMaterial.materialGraph.nodes.append(consuming: colorNode)
    badColorMaterial.materialGraph.arguments.bridgeNodeType = .Arguments
    badColorMaterial.materialGraph.results.bridgeNodeType = .Results

    var rejectedShortColor = false
    do {
        _ = try WKBridgeUpdateMaterial(validating: badColorMaterial)
    } catch {
        rejectedShortColor = true
    }
    guard rejectedShortColor else {
        return false
    }

    var badMesh = WebModel.UpdateMeshDescriptor()
    badMesh.identifier.path = WTF.String("/Mesh")
    badMesh.identifier.value = WTF.String("00000000-0000-4000-8000-000000000003")
    let part = WebModel.MeshPart(
        indexOffset: 0,
        indexCount: 3,
        topology: .TriangleList,
        materialIndex: 2,
        boundsMin: WebModel.Float3(.zero),
        boundsMax: WebModel.Float3(.zero)
    )
    badMesh.parts.append(consuming: part)
    guard convert(badMesh) == nil else {
        return false
    }

    var cubeEnv = WebModel.UpdateTextureDescriptor()
    cubeEnv.identifier.path = WTF.String("/Env")
    cubeEnv.identifier.value = WTF.String("00000000-0000-4000-8000-000000000004")
    cubeEnv.imageAsset.width = 16
    cubeEnv.imageAsset.height = 16
    cubeEnv.imageAsset.depth = 1
    cubeEnv.imageAsset.mipmapLevelCount = 1
    cubeEnv.imageAsset.arrayLength = 1
    cubeEnv.imageAsset.textureType = .Cube
    cubeEnv.imageAsset.pixelFormat = .Rgba8unorm
    guard convert(cubeEnv) != nil, convertEnvironmentMap(cubeEnv) == nil else {
        return false
    }

    return true
}
#endif

#endif // ENABLE_SWIFT_IPC_RECEIVERS

#endif // WTF_PLATFORM_COCOA
