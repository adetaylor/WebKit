// Copyright (C) 2026 Apple Inc. All rights reserved.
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

#if hasFeature(Embedded)
// Embedded Swift has no Glibc overlay; the C library is its Clang module.
internal import SwiftGlibc
#else
internal import Glibc
#endif

// The semaphores the IPC core's Swift waits on, off Darwin: darwin/IPCSemaphoreDarwin.swift's interface over POSIX
// semaphores, by the names ConnectionState.swift and SyncMessageState.swift use.

/// A deadline in nanoseconds on CLOCK_MONOTONIC, which MonotonicTime reads off Darwin.
///
/// The C++ passes an IPC::Timeout's. UInt64.max is none.
struct WaitDeadline: Sendable {
    private let uptimeNanoseconds: UInt64

    init(uptimeNanoseconds: UInt64) {
        self.uptimeNanoseconds = uptimeNanoseconds
    }

    var isInfinite: Bool { uptimeNanoseconds == .max }

    /// Whether CLOCK_MONOTONIC has reached the deadline.
    fileprivate var hasPassed: Bool {
        var now = timespec()
        // The out-parameter is a local.
        _ = unsafe clock_gettime(CLOCK_MONOTONIC, &now)
        return UInt64(now.tv_sec) * 1_000_000_000 + UInt64(now.tv_nsec) >= uptimeNanoseconds
    }

    /// The deadline as the absolute time sem_clockwait takes.
    fileprivate var absoluteTime: timespec {
        timespec(tv_sec: Int(uptimeNanoseconds / 1_000_000_000), tv_nsec: Int(uptimeNanoseconds % 1_000_000_000))
    }
}

/// A counting POSIX semaphore, on the heap so that its address stays put when the value moves.
@safe
struct POSIXSemaphore: ~Copyable, @unchecked Sendable {
    // sem_post and the waits are safe from any thread; the pointer is the semaphore's, from init to deinit.
    private let semaphore: UnsafeMutablePointer<sem_t>

    init() {
        unsafe semaphore = UnsafeMutablePointer<sem_t>.allocate(capacity: 1)
        let result = unsafe sem_init(semaphore, 0, 0)
        precondition(result == 0)
    }

    deinit {
        _ = unsafe sem_destroy(semaphore)
        unsafe semaphore.deallocate()
    }

    func signal() {
        _ = unsafe sem_post(semaphore)
    }

    /// Takes a count if there is one, without waiting.
    func tryWait() -> Bool {
        unsafe sem_trywait(semaphore) == 0
    }

    /// Takes a count, waiting for one until the deadline; false if it passed first.
    ///
    /// A wait an interrupt ends early is repeated.
    func wait(until deadline: WaitDeadline) -> Bool {
        if deadline.isInfinite {
            while unsafe sem_wait(semaphore) != 0 {
            }
            return true
        }
        var absoluteTime = deadline.absoluteTime
        while true {
            // The time is a local.
            if unsafe sem_clockwait(semaphore, CLOCK_MONOTONIC, &absoluteTime) == 0 {
                return true
            }
            if deadline.hasPassed {
                return tryWait()
            }
        }
    }
}

/// The name SyncMessageState.swift's binary semaphore uses, on Darwin a Mach semaphore.
typealias MachSemaphore = POSIXSemaphore

/// A semaphore that a waiting thread shares with the threads that wake it.
final class SharedPOSIXSemaphore: Sendable {
    private let semaphore = POSIXSemaphore()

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

/// The name ConnectionState.swift uses, on Darwin a Mach semaphore's.
typealias SharedMachSemaphore = SharedPOSIXSemaphore
