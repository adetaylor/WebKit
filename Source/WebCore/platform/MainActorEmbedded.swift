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
public import _Concurrency
internal import wtf
internal import WebCore_Private.Core.SwiftEmbeddedMainExecutor

// FIXME: Embedded Swift has no MainActor, and UnownedSerialExecutor has no public initializer from the runtime's main
// executor. This stands in for it, in the lowest module whose Swift WebKit's imports, so that @MainActor code keeps the
// compiler's isolation checking; entering it from nonisolated code checks at run time that the caller is on the main
// thread.
@globalActor
public final actor MainActor: GlobalActor {
    public static let shared = MainActor()

    // The runtime's main executor, which the runtime takes as the current one on the main thread, so that a main-actor
    // Task.immediate starts there synchronously, as in the standard build. WebKit's installSwiftEmbeddedMainRunLoopHooks()
    // makes it a serial executor of its own that runs its jobs on the main run loop, apart from the global executor.
    public nonisolated var unownedExecutor: UnownedSerialExecutor {
        // Safety: SwiftEmbeddedSerialExecutorRef has the layout of UnownedSerialExecutor, as its header comment says.
        unsafe unsafeBitCast(WebCore.swiftEmbeddedMainExecutor(), to: UnownedSerialExecutor.self)
    }

    @_unavailableFromAsync
    public static func assumeIsolated<T: Sendable>(_ operation: @MainActor () throws -> T) rethrows -> T {
        precondition(WTF.isMainThread(), "MainActor.assumeIsolated called off the main thread")
        typealias Nonisolated = () throws -> T
        return try withoutActuallyEscaping(operation) { (operation: @escaping @MainActor () throws -> T) in
            // Safety: only the isolation of the same closure type changes, and the main-thread check above holds.
            try unsafe unsafeBitCast(operation, to: Nonisolated.self)()
        }
    }
}
#endif
