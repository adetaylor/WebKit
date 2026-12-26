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

#if ENABLE_WEBCORE_SWIFT && USE_CG

import CoreGraphics
import CoreFoundation
import Synchronization
import WebCore_Private.Core.CGRendererSwiftBridge
import WebCore_Private.Core.CGSubimageCacheWithTimer

// The cache of subimages of non-transient images, pruned by a timer on the main run loop.
final class CGSubimageCache: Sendable {
    private static let cachePruneDelay: Double = 0.5
    private static let cacheEntryLifetime: Double = 0.5
    private static let maxCacheSize = 300

    private struct Key: Hashable {
        let image: ObjectIdentifier
        let x: Float
        let y: Float
        let width: Float
        let height: Float
    }

    private struct Entry {
        let image: CGImage
        let subimage: CGImage?
        var lastAccessTime: Double
    }

    private struct State: ~Copyable {
        var entries: [Key: Entry] = [:]
        // The number of entries per image, as m_imageCounts did.
        var imageCounts: [ObjectIdentifier: Int] = [:]
        var timer: CFRunLoopTimer?
    }

    private let state = Mutex(State())

    private static let storage = Mutex<CGSubimageCache?>(nil)

    static func singleton() -> CGSubimageCache {
        storage.withLock { cache in
            if let cache {
                return cache
            }
            let created = CGSubimageCache()
            cache = created
            return created
        }
    }

    static func existingSingleton() -> CGSubimageCache? {
        storage.withLock { $0 }
    }

    private static func identity(_ image: CGImage) -> ObjectIdentifier {
        ObjectIdentifier(image)
    }

    private static func now() -> Double {
        // MonotonicTime::now()
        Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1_000_000_000
    }

    func subimage(_ image: CGImage, _ rect: CGRect) -> CGImage? {
        // The request's rect is a FloatRect.
        let x = Float(rect.origin.x)
        let y = Float(rect.origin.y)
        let width = Float(rect.size.width)
        let height = Float(rect.size.height)
        let imageID = Self.identity(image)
        let key = Key(image: imageID, x: x, y: y, width: width, height: height)
        return state.withLock { state in
            if state.timer == nil {
                state.timer = makeTimer()
            }

            if state.entries.count == Self.maxCacheSize {
                // As the C++ did, with a hit as well: the first entry in iteration order, which has no order to keep.
                if let victim = state.entries.first?.key {
                    removeEntry(&state, victim)
                }
            }

            if let found = state.entries.index(forKey: key) {
                state.entries.values[found].lastAccessTime = Self.now()
                return state.entries.values[found].subimage
            }

            let created = image.cropping(
                to: CGRect(x: CGFloat(x), y: CGFloat(y), width: CGFloat(width), height: CGFloat(height))
            )
            state.entries[key] = Entry(image: image, subimage: created, lastAccessTime: Self.now())
            state.imageCounts[imageID, default: 0] += 1
            return created
        }
    }

    // Under the lock.
    private func removeEntry(_ state: inout State, _ key: Key) {
        guard state.entries.removeValue(forKey: key) != nil else {
            return
        }
        if let count = state.imageCounts[key.image] {
            if count <= 1 {
                state.imageCounts.removeValue(forKey: key.image)
            } else {
                state.imageCounts[key.image] = count - 1
            }
        }
    }

    private func makeTimer() -> CFRunLoopTimer? {
        let timer = CFRunLoopTimerCreateWithHandler(
            kCFAllocatorDefault,
            CFAbsoluteTimeGetCurrent() + Self.cachePruneDelay,
            Self.cachePruneDelay,
            0,
            0
        ) { _ in
            // The singleton is never destroyed, so the handler finds it without holding a reference.
            CGSubimageCache.existingSingleton()?.pruneCacheTimerFired()
        }
        if let timer {
            CFRunLoopAddTimer(CFRunLoopGetMain(), timer, CFRunLoopMode.commonModes)
        }
        return timer
    }

    private func pruneCacheTimerFired() {
        state.withLock { state in
            let now = Self.now()
            let expired = state.entries.filter { now - $0.value.lastAccessTime > Self.cacheEntryLifetime }
            for key in expired.keys {
                removeEntry(&state, key)
            }
            if state.entries.isEmpty {
                #if ASSERT_ENABLED
                precondition(state.imageCounts.isEmpty)
                #endif
                if let timer = state.timer {
                    CFRunLoopTimerInvalidate(timer)
                }
                state.timer = nil
            }
        }
    }

    func clearImageAndSubimages(_ image: CGImage) {
        let imageID = Self.identity(image)
        state.withLock { state in
            if state.imageCounts[imageID] != nil {
                state.entries = state.entries.filter { $0.key.image != imageID }
                state.imageCounts.removeValue(forKey: imageID)
            }
        }
    }

    func clearAll() {
        state.withLock { state in
            state.imageCounts.removeAll()
            state.entries.removeAll()
        }
    }
}

extension WebCore.CGSubimageCacheWithTimer {
    @cxx
    @implementation
    static func clearImage(_ image: CGImage?) {
        if let image {
            CGSubimageCache.existingSingleton()?.clearImageAndSubimages(image)
        }
    }

    @cxx
    @implementation
    static func clear() {
        CGSubimageCache.existingSingleton()?.clearAll()
    }
}

// CACHE_SUBIMAGES is 1.
// swift-format-ignore: AlwaysUseLowerCamelCase
@cxx
@implementation
func CGRendererCopySubimage(_ image: CGImage, _ rect: CGRect) -> CGImage? {
    if CGImageGetCachingFlags(image) & CGImageCachingFlags(kCGImageCachingTransient) == 0 {
        return CGSubimageCache.singleton().subimage(image, rect)
    }
    return image.cropping(to: rect)
}

#endif // ENABLE_WEBCORE_SWIFT && USE_CG
