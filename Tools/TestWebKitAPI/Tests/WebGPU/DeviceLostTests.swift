// swift-format-ignore-file: AlwaysUseLowerCamelCase
//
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

// Whether the device is lost, as the device-lost callback of DeviceImpl.resolveDeviceLostPromise() sees it.

// WebGPU has no adapter on the simulator.
#if !targetEnvironment(simulator)

import Testing
@_spi(WebKitGPU) import WebGPUSwift
import WebGPU_Private

/// What a device-lost callback saw: the reason, and whether the device was lost while it ran.
private struct DeviceLost {
    let reason: WebGPU.DeviceLostReason
    let isLost: Bool
}

/// The result a device-lost callback records into.
private final class DeviceLostRecord {
    var deviceLost: DeviceLost?

    func callback() -> (WebGPU.DeviceLostReason, Bool) -> Void {
        { [self] reason, isLost in
            deviceLost = DeviceLost(reason: reason, isLost: isLost)
        }
    }
}

@Suite(.serialized)
struct WebGPUDeviceLost {
    @Test
    func CallbackSeesDestroyedDeviceLost() throws {
        let gpu = try WebGPUTestInstance()
        defer {
            gpu.tearDown()
        }
        let device = try #require(gpu.device)

        let record = DeviceLostRecord()
        device.resolveDeviceLostPromise(record.callback())
        #expect(record.deviceLost == nil)
        #expect(!device.weakReference.isLost)

        device.destroy()
        let deviceLost = try #require(record.deviceLost)
        #expect(deviceLost.reason == .Destroyed)
        #expect(deviceLost.isLost)
        #expect(device.weakReference.isLost)
    }

    @Test
    func ReplacedCallbackSeesDeviceNotLost() throws {
        let gpu = try WebGPUTestInstance()
        defer {
            gpu.tearDown()
        }
        let device = try #require(gpu.device)

        let firstRecord = DeviceLostRecord()
        device.resolveDeviceLostPromise(firstRecord.callback())

        // Setting another callback completes the first one, without losing the device.
        let secondRecord = DeviceLostRecord()
        device.resolveDeviceLostPromise(secondRecord.callback())
        let firstDeviceLost = try #require(firstRecord.deviceLost)
        #expect(!firstDeviceLost.isLost)
        #expect(secondRecord.deviceLost == nil)
        #expect(!device.weakReference.isLost)

        device.destroy()
        let secondDeviceLost = try #require(secondRecord.deviceLost)
        #expect(secondDeviceLost.reason == .Destroyed)
        #expect(secondDeviceLost.isLost)
    }
}

#endif // !targetEnvironment(simulator)
