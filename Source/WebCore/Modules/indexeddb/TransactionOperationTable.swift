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

internal import Synchronization
internal import WebCore_Private.Core.IDBResultData
internal import WebCore_Private.Core.TransactionOperation

/// The Swift closures of one transaction operation, owned through its token in `TransactionOperationTable`.
private final class TransactionOperationClosures {
    let perform: (WebCore.IDBClient.TransactionOperation) -> Void
    let complete: ((WebCore.IDBResultData) -> Void)?

    init(
        perform: @escaping (WebCore.IDBClient.TransactionOperation) -> Void,
        complete: ((WebCore.IDBResultData) -> Void)?
    ) {
        self.perform = perform
        self.complete = complete
    }
}

/// Synchronized table mapping live transaction-operation tokens to their Swift closures.
///
/// `makeOperation` adds the entry on the origin thread and `destroy` removes it when the operation's last
/// reference is released on any thread. Every region under `lock` performs map operations only: closures are
/// invoked and released strictly outside the lock and never escape this file.
// Safety: Mutable dictionary state (`entries` and `nextToken`) is accessed exclusively inside `lock.withLock`,
// and `TransactionOperationClosures` instances never escape this file.
final class TransactionOperationTable: @unchecked Sendable {
    private let lock = Mutex<Void>(())
    private var entries: [UInt64: TransactionOperationClosures] = [:]
    private var nextToken: UInt64 = 1

    func add(
        perform: @escaping (WebCore.IDBClient.TransactionOperation) -> Void,
        complete: ((WebCore.IDBResultData) -> Void)?
    ) -> UInt64 {
        let closures = TransactionOperationClosures(perform: perform, complete: complete)
        return lock.withLock { _ in
            let token = nextToken
            nextToken += 1
            entries[token] = closures
            return token
        }
    }

    func perform(_ token: UInt64, _ operation: WebCore.IDBClient.TransactionOperation) {
        let closures = lock.withLock { _ in entries[token] }
        guard let closures else {
            fatalError("TransactionOperation has no closures")
        }
        closures.perform(operation)
    }

    func complete(_ token: UInt64, _ result: WebCore.IDBResultData) {
        let closures = lock.withLock { _ in entries[token] }
        guard let closures else {
            fatalError("TransactionOperation has no closures")
        }
        closures.complete?(result)
    }

    func destroy(_ token: UInt64) {
        let closures = lock.withLock { _ in entries.removeValue(forKey: token) }
        assert(closures != nil)
    }
}

extension TransactionOperationTable: CustomReflectable {
    var customMirror: Mirror {
        Mirror(self, children: EmptyCollection())
    }
}
