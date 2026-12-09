// Copyright (C) 2021 Apple Inc. All rights reserved.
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

import Darwin
import WebKit_Platform_IPC

/// A deadline on the approximate uptime clock (WTF::ApproximateTime), or none: UInt64.max for an infinite one.
struct WaitDeadline: Sendable {
    private let uptimeNanoseconds: UInt64

    init(uptimeNanoseconds: UInt64) {
        self.uptimeNanoseconds = uptimeNanoseconds
    }

    var isInfinite: Bool { uptimeNanoseconds == .max }

    var remainingNanoseconds: UInt64 {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW_APPROX)
        return uptimeNanoseconds > now ? uptimeNanoseconds - now : 0
    }
}

/// A Mach semaphore that any thread may signal or wait on.
struct MachSemaphore: ~Copyable, Sendable {
    private let semaphore: semaphore_t

    init() {
        semaphore = Self.create()
    }

    deinit {
        Self.destroy(semaphore)
    }

    // The out-parameter is a local.
    private static func create() -> semaphore_t {
        var created = semaphore_t()
        // Safety: created is a live local, which the kernel writes.
        let result = unsafe semaphore_create(machTaskSelf, &created, SYNC_POLICY_FIFO, 0)
        precondition(result == KERN_SUCCESS)
        return created
    }

    private static func destroy(_ semaphore: semaphore_t) {
        _ = semaphore_destroy(machTaskSelf, semaphore)
    }

    func signal() {
        _ = semaphore_signal(semaphore)
    }

    /// Takes one count without blocking; false if there is none.
    func tryWait() -> Bool {
        Self.waitRetryingAborted {
            semaphore_timedwait(semaphore, mach_timespec_t(tv_sec: 0, tv_nsec: 0))
        }
    }

    /// False if the deadline passed first.
    func wait(until deadline: WaitDeadline) -> Bool {
        Self.waitRetryingAborted {
            if deadline.isInfinite {
                return semaphore_wait(semaphore)
            }
            let remaining = deadline.remainingNanoseconds
            guard remaining > 0 else {
                return KERN_OPERATION_TIMED_OUT
            }
            let seconds = UInt32(min(remaining / 1_000_000_000, UInt64(UInt32.max)))
            let time = mach_timespec_t(tv_sec: seconds, tv_nsec: clock_res_t(remaining % 1_000_000_000))
            return semaphore_timedwait(semaphore, time)
        }
    }

    // Repeats a wait that the kernel aborted; whether it took a count.
    private static func waitRetryingAborted(_ wait: () -> kern_return_t) -> Bool {
        while true {
            let result = wait()
            if result != KERN_ABORTED {
                return result == KERN_SUCCESS
            }
        }
    }
}

/// A Mach semaphore that a waiting thread shares with the threads that wake it.
final class SharedMachSemaphore: Sendable {
    private let semaphore = MachSemaphore()

    func signal() {
        semaphore.signal()
    }

    func tryWait() -> Bool {
        semaphore.tryWait()
    }

    func wait(until deadline: WaitDeadline) -> Bool {
        semaphore.wait(until: deadline)
    }
}

// IPC::Semaphore's operations, for its C++ members.
extension IPC {
    @cxx
    @implementation
    static func signalMachSemaphore(_ semaphore: semaphore_t) {
        let result = semaphore_signal(semaphore)
        assert(result == KERN_SUCCESS || result == KERN_TERMINATED)
    }

    @cxx
    @implementation
    static func waitMachSemaphore(_ semaphore: semaphore_t) -> Bool {
        let result = semaphore_wait(semaphore)
        assert(result == KERN_SUCCESS || result == KERN_TERMINATED)
        return result == KERN_SUCCESS
    }

    @cxx
    @implementation
    static func waitForMachSemaphore(_ semaphore: semaphore_t, _ timeout: IPC.Timeout) -> Bool {
        let waitTime = timeout.secondsUntilDeadline()
        let seconds = clampedToAccepting64(waitTime.seconds(), as: UInt32.self)
        let nanoseconds = clampedToAccepting64(waitTime.nanoseconds(), as: UInt64.self)
        let fraction = clock_res_t(truncatingIfNeeded: nanoseconds &- UInt64(seconds) &* NSEC_PER_SEC)
        let result = semaphore_timedwait(semaphore, mach_timespec_t(tv_sec: seconds, tv_nsec: fraction))
        assert(result == KERN_SUCCESS || result == KERN_OPERATION_TIMED_OUT || result == KERN_TERMINATED || result == KERN_ABORTED)
        return result == KERN_SUCCESS
    }
}

// Clamps to T's range, with NaN as 0.
private func clampedToAccepting64<T: FixedWidthInteger & UnsignedInteger>(_ value: Double, as type: T.Type) -> T {
    guard value > 0 else {
        return 0
    }
    if value >= Double(T.max) {
        return .max
    }
    return T(value)
}
