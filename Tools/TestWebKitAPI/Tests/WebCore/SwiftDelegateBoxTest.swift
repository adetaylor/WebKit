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

@_spi(WebKitGPU) internal import WebCore
internal import WebCore_Private

@MainActor
private final class TestMediaPlayerDelegate: MediaPlayerClientDelegate {
    let tag: Int

    init(tag: Int) {
        self.tag = tag
    }
}

@MainActor
@inline(never)
private func makeTransientAdapter(for delegate: TestMediaPlayerDelegate) -> WebCore.SwiftMediaPlayerClientAdapter {
    let box = makeSwiftMediaPlayerClientDelegateBox(delegate)
    // Safety: box was created by makeSwiftMediaPlayerClientDelegateBox and is owned by the returned adapter.
    return unsafe WebCore.SwiftMediaPlayerClientAdapter.create(WebCore.MediaPlayerClientIdentifier.generate(), box).get()
}

/// Exercises reading `mediaPlayerClientDelegate` on a sole-owner temporary adapter under `-O`.
///
/// Without `withExtendedLifetime(owner)` in `SwiftDelegateBox.loadDelegate(of:box:)`, OSSA lifetime
/// shrinking may destroy the temporary adapter (and release its box) after loading `m_delegateBox`
/// and before `loadDelegate` dereferences it.
@_cdecl("testSwiftDelegateBoxLastUseLifetime")
public func testSwiftDelegateBoxLastUseLifetime() -> Bool {
    // Safety: Called exclusively from CSSMarkupTest.cpp on the main thread after WTF::initializeMainThread().
    MainActor.assumeIsolated {
        for i in 0..<64 {
            let expected = TestMediaPlayerDelegate(tag: i)
            guard let loaded = makeTransientAdapter(for: expected).mediaPlayerClientDelegate as? TestMediaPlayerDelegate else {
                return false
            }
            if loaded !== expected || loaded.tag != i {
                return false
            }
        }
        return true
    }
}
