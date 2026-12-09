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

// The Swift WebGPU (WebGPU.framework's WebGPUSwift) as the GPU process drives it: an Instance whose API thread is the
// test's thread, an adapter, and a device. Each test makes one in its body, which is synchronous, so that the body runs
// on one thread from start to end: that thread is the Instance's API thread.

import Darwin
import Synchronization
import Testing
@_spi(WebKitGPU) import WebGPUSwift
import WebGPU_Private
import wtf

private func currentThreadID() -> UInt64 {
    var threadID: UInt64 = 0
    // Safety: a nil thread means the current one, and threadID is a live local.
    _ = unsafe pthread_threadid_np(nil, &threadID)
    return threadID
}

/// The work that the Instance schedules, from any thread, which runs when the test runs it, on the test's thread.
final class WebGPUScheduledWork: Sendable {
    private let work = Mutex<[@Sendable () -> Void]>([])
    private let apiThreadID = currentThreadID()

    func append(_ item: @escaping @Sendable () -> Void) {
        work.withLock { $0.append(item) }
    }

    var isAPIThread: Bool {
        currentThreadID() == apiThreadID
    }

    /// Runs the work scheduled so far, without waiting for more.
    ///
    /// Returns how much work ran.
    @discardableResult
    func runScheduledWork() -> Int {
        let items = work.withLock { work in
            let items = work
            work = []
            return items
        }
        for item in items {
            item()
        }
        return items.count
    }

    /// Runs the scheduled work until isDone() holds.
    ///
    /// Fails the test, rather than hangs it, when no work is scheduled for too long.
    func runWorkUntil(
        _ isDone: () -> Bool,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        var lastWork = ContinuousClock.now
        while !isDone() {
            if runScheduledWork() > 0 {
                lastWork = .now
                continue
            }
            if ContinuousClock.now - lastWork > .seconds(10) {
                Issue.record("No work was scheduled", sourceLocation: sourceLocation)
                return
            }
            usleep(1000)
        }
    }
}

/// An Instance, its adapter and a device of the adapter, made on the calling thread, which is the Instance's API thread.
final class WebGPUTestInstance {
    let scheduledWork = WebGPUScheduledWork()
    var instance: InstanceReference?
    var adapter: AdapterReference?
    var device: DeviceReference?

    init(sourceLocation: SourceLocation = #_sourceLocation) throws {
        let scheduledWork = self.scheduledWork
        // Safety: the API thread is the calling thread, which isAPIThread identifies, and which makes every call into the
        // Instance and its objects; the test runs the scheduled work there later, one item at a time.
        let instance = unsafe InstanceReference(
            scheduleWork: { work in
                scheduledWork.append(work)
            },
            isAPIThread: {
                scheduledWork.isAPIThread
            },
            webProcessResourceOwner: WTF.MachSendRight()
        )
        self.instance = instance

        let adapter = try #require(
            instance.requestAdapter(powerPreference: nil, forceFallbackAdapter: false, xrCompatible: false),
            sourceLocation: sourceLocation
        )
        self.adapter = adapter

        switch adapter.requestDevice(requiredFeatures: [], requiredLimits: nil, label: nil) {
        case .success(let device):
            self.device = device
        case .failure(let error):
            Issue.record("requestDevice failed: \(error.message)", sourceLocation: sourceLocation)
            throw error
        }
    }

    /// As the tests' teardown: lets go of the objects, and runs the work that is left.
    func tearDown() {
        device = nil
        adapter = nil
        instance = nil
        while scheduledWork.runScheduledWork() > 0 {
        }
    }
}
