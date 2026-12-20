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

/*
 * Copyright (C) 2006-2026 Apple Inc. All rights reserved.
 * Copyright (C) 2013-2014 Google Inc. All rights reserved.
 * Copyright (C) 2019 Adobe. All rights reserved.
 * Copyright (c) 2020, 2021, 2022, 2026 Igalia S.L.
 *
 * Portions are Copyright (C) 1998 Netscape Communications Corporation.
 *
 * Other contributors:
 *   Robert O'Callahan <roc+@cs.cmu.edu>
 *   David Baron <dbaron@fas.harvard.edu>
 *   Christian Biesinger <cbiesinger@web.de>
 *   Randall Jesup <rjesup@wgate.com>
 *   Roland Mainz <roland.mainz@informatik.med.uni-giessen.de>
 *   Josh Soref <timeless@mac.com>
 *   Boris Zbarsky <bzbarsky@mit.edu>
 *
 * This library is free software; you can redistribute it and/or
 * modify it under the terms of the GNU Lesser General Public
 * License as published by the Free Software Foundation; either
 * version 2.1 of the License, or (at your option) any later version.
 *
 * This library is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
 * Lesser General Public License for more details.
 *
 * You should have received a copy of the GNU Lesser General Public
 * License along with this library; if not, write to the Free Software
 * Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA  02110-1301  USA
 *
 * Alternatively, the contents of this file may be used under the terms
 * of either the Mozilla Public License Version 1.1, found at
 * http://www.mozilla.org/MPL/ (the "MPL") or the GNU General Public
 * License Version 2.0, found at http://www.fsf.org/copyleft/gpl.html
 * (the "GPL"), in which case the provisions of the MPL or the GPL are
 * applicable instead of those above.  If you wish to allow use of your
 * version of this file only under the terms of one of those two
 * licenses (the MPL or the GPL) and not to allow others to use your
 * version of this file under the LGPL, indicate your decision by
 * deletingthe provisions above and replace them with the notice and
 * other provisions required by the MPL or the GPL, as the case may be.
 * If you do not delete the provisions above, a recipient may use your
 * version of this file under any of the LGPL, the MPL or the GPL.
 */

/*
 * Copyright (C) 2003-2024 Apple Inc. All rights reserved.
 * Copyright (c) 2020 Igalia S.L.
 *
 * Portions are Copyright (C) 1998 Netscape Communications Corporation.
 *
 * Other contributors:
 *   Robert O'Callahan <roc+@cs.cmu.edu>
 *   David Baron <dbaron@fas.harvard.edu>
 *   Christian Biesinger <cbiesinger@web.de>
 *   Randall Jesup <rjesup@wgate.com>
 *   Roland Mainz <roland.mainz@informatik.med.uni-giessen.de>
 *   Josh Soref <timeless@mac.com>
 *   Boris Zbarsky <bzbarsky@mit.edu>
 *
 * This library is free software; you can redistribute it and/or
 * modify it under the terms of the GNU Lesser General Public
 * License as published by the Free Software Foundation; either
 * version 2.1 of the License, or (at your option) any later version.
 *
 * This library is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
 * Lesser General Public License for more details.
 *
 * You should have received a copy of the GNU Lesser General Public
 * License along with this library; if not, write to the Free Software
 * Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA  02110-1301  USA
 *
 * Alternatively, the contents of this file may be used under the terms
 * of either the Mozilla Public License Version 1.1, found at
 * http://www.mozilla.org/MPL/ (the "MPL") or the GNU General Public
 * License Version 2.0, found at http://www.fsf.org/copyleft/gpl.html
 * (the "GPL"), in which case the provisions of the MPL or the GPL are
 * applicable instead of those above.  If you wish to allow use of your
 * version of this file only under the terms of one of those two
 * licenses (the MPL or the GPL) and not to allow others to use your
 * version of this file under the LGPL, indicate your decision by
 * deletingthe provisions above and replace them with the notice and
 * other provisions required by the MPL or the GPL, as the case may be.
 * If you do not delete the provisions above, a recipient may use your
 * version of this file under any of the LGPL, the MPL or the GPL.
 */

// The builders of the paint-order lists, for RenderLayerTree.swift. WebCore.RenderLayerPaintOrderListWriter names this
// file in SWIFT_PRIVATE_FILEID: only this file can write a list. A list holds weak pointers, so a builder takes only the
// layers whose removal dirties the list: a layer's normal-flow children for its normal-flow list, and for a stacking
// context's z-order lists the layers below it that are not normal-flow-only, short of another stacking context. The
// writers trap if the layer's list mutation is not allowed, or if a layer can be freed during an append.

internal import WebCore_Private

/// Zero-allocation in-place sort over packed UInt64 `(biasedZIndex << 32) | collectionOrder` keys.
///
/// Because the low 32 bits hold unique ascending collection indices `0..<count`, `<` is a strict total order
/// that preserves exact DOM tree/paint order for equal `zIndex` (matching C++ `std::stable_sort`).
/// Uses O(n) insertion sort up to 64 elements (fast on nearly-sorted runs) and introsort above 64.
private func sortPackedZOrderKeys(_ span: inout MutableSpan<UInt64>) {
    let count = span.count
    if count <= 1 {
        return
    }
    @inline(always)
    func insertionSort(_ span: inout MutableSpan<UInt64>, _ lo: Int, _ hi: Int) {
        var i = lo + 1
        while i <= hi {
            let key = span[i]
            var j = i
            while j > lo && key < span[j - 1] {
                span[j] = span[j - 1]
                j -= 1
            }
            span[j] = key
            i += 1
        }
    }
    if count <= 64 {
        insertionSort(&span, 0, count - 1)
        return
    }
    func heapSortRange(_ span: inout MutableSpan<UInt64>, _ lo: Int, _ hi: Int) {
        let n = hi - lo + 1
        func siftDown(_ span: inout MutableSpan<UInt64>, _ root: Int, _ end: Int) {
            var r = root
            while true {
                var child = 2 * r + 1
                guard child <= end else { break }
                if child + 1 <= end && span[lo + child] < span[lo + child + 1] {
                    child += 1
                }
                guard span[lo + r] < span[lo + child] else { break }
                span.swapAt(lo + r, lo + child)
                r = child
            }
        }
        var start = (n - 2) / 2
        while start >= 0 {
            siftDown(&span, start, n - 1)
            if start == 0 { break }
            start -= 1
        }
        var end = n - 1
        while end > 0 {
            span.swapAt(lo + end, lo)
            end -= 1
            siftDown(&span, 0, end)
        }
    }
    func introSort(_ span: inout MutableSpan<UInt64>, _ lo: Int, _ hi: Int, _ depthLimit: Int) {
        var low = lo
        var high = hi
        var depth = depthLimit
        while high - low > 24 {
            if depth == 0 {
                heapSortRange(&span, low, high)
                return
            }
            depth -= 1
            let mid = low + (high - low) / 2
            if span[mid] < span[low] { span.swapAt(low, mid) }
            if span[high] < span[low] { span.swapAt(low, high) }
            if span[high] < span[mid] { span.swapAt(mid, high) }
            let pivot = span[mid]
            span.swapAt(mid, high - 1)
            var i = low
            var j = high - 1
            while true {
                repeat { i += 1 } while span[i] < pivot
                repeat { j -= 1 } while pivot < span[j]
                if i >= j { break }
                span.swapAt(i, j)
            }
            span.swapAt(i, high - 1)
            if i - low < high - i {
                introSort(&span, low, i - 1, depth)
                low = i + 1
            } else {
                introSort(&span, i + 1, high, depth)
                high = i - 1
            }
        }
        if low < high {
            insertionSort(&span, low, high)
        }
    }
    introSort(&span, 0, count - 1, 2 * (Int.bitWidth - count.leadingZeroBitCount))
}

// The writer's private members are reachable only from an extension in this file.
extension WebCore.RenderLayerPaintOrderListWriter {
    /// Empties the layer's normal-flow list.
    @inline(always)
    static func clearNormalFlowList(_ layer: WebCore.RenderLayer) {
        reset(layer, .NormalFlow, 0, false)
    }

    /// Empties the layer's z-order lists.
    @inline(always)
    static func clearZOrderLists(_ layer: WebCore.RenderLayer) {
        reset(layer, .Positive, 0, false)
        reset(layer, .Negative, 0, false)
    }

    /// Frees the layer's z-order lists.
    static func releaseZOrderLists(_ layer: WebCore.RenderLayer) {
        release(layer, .Positive)
        release(layer, .Negative)
    }

    /// Rebuilds the layer's normal-flow list directly from its children without handle round-trips or a global scratch Mutex.
    static func rebuildNormalFlowList(_ layer: WebCore.RenderLayer) {
        assert(WebCore.RenderLayer.layerFreeForbidden())
        // Read once: the walk only sets bits, so nothing in it can change the reflection.
        let reflection = layer.reflectionLayerSwift()
        var count = 0
        var nextChild = layer.firstChild()
        while let current = nextChild.take() {
            nextChild = current.nextSibling()
            // Ignore non-overflow layers and reflections.
            if current.isNormalFlowOnly() && !isSameRenderLayer(current, reflection) {
                if current.wasOmittedFromZOrderTree {
                    current.setWasIncludedInZOrderTree()
                }
                count += 1
            }
        }
        reset(layer, .NormalFlow, count, false)
        if count > 0 {
            nextChild = layer.firstChild()
            while let current = nextChild.take() {
                nextChild = current.nextSibling()
                if current.isNormalFlowOnly() && !isSameRenderLayer(current, reflection) {
                    appendLayer(layer, .NormalFlow, current)
                }
            }
        }
    }

    /// Rebuilds the layer's z-order lists if it is a stacking context, and returns whether the negative list has a layer
    /// and the compositing dirty bits of the layers added. Frees them and returns nil otherwise.
    static func updateZOrderLists(_ layer: WebCore.RenderLayer) -> (hasNegativeZOrderList: Bool, dirtyBits: UInt16)? {
        if !layer.isStackingContext() {
            releaseZOrderLists(layer)
            return nil
        }
        var dirtyBits: UInt16 = 0
        let hasNegativeZOrderList = rebuildZOrderLists(layer, &dirtyBits)
        return (hasNegativeZOrderList, dirtyBits)
    }

    /// Stably sorts the z-order list in-place by z-index.
    ///
    /// Preserves collection (DOM paint) order for equal `zIndex` using stack-allocated
    /// `withTemporaryAllocation(of: UInt64.self, capacity: count)` (stack `alloca` up to
    /// 128 entries = 1 KB, matching libc++ `std::stable_sort`'s buffer-free threshold) and cycle-following pointer swaps.
    private static func stableSortZOrderList(_ layer: WebCore.RenderLayer, _ which: WebCore.PaintOrderList) {
        let count = layer.paintOrderListCount(which)
        if count <= 1 {
            return
        }
        withTemporaryAllocation(of: UInt64.self, capacity: count) { outSpan in
            for i in 0..<count {
                let z = layer.paintOrderListLayer(which, i).zIndex()
                let biased = UInt32(bitPattern: z) ^ 0x8000_0000
                outSpan.append((UInt64(biased) << 32) | UInt64(UInt32(truncatingIfNeeded: i)))
            }
            var keys = outSpan.mutableSpan
            sortPackedZOrderKeys(&keys)
            for i in 0..<count {
                var cur = i
                var src = Int(truncatingIfNeeded: keys[i] & 0xFFFF_FFFF)
                keys[i] = UInt64(truncatingIfNeeded: i)
                if src == i {
                    continue
                }
                while src != i {
                    swapEntries(layer, which, cur, src)
                    cur = src
                    src = Int(truncatingIfNeeded: keys[cur] & 0xFFFF_FFFF)
                    keys[cur] = UInt64(truncatingIfNeeded: cur)
                }
            }
        }
    }

    /// Rebuilds the stacking context's per-layer `m_posZOrderList` and `m_negZOrderList` directly (matching C++
    /// `RenderLayer::rebuildZOrderLists` with zero shared global scratch / Mutex, zero owner-handle lookups, and zero
    /// per-layer FRT retain/release during tree collection).
    fileprivate static func rebuildZOrderLists(_ layer: WebCore.RenderLayer, _ dirtyBits: inout UInt16) -> Bool {
        precondition(layer.isStackingContext())
        assert(WebCore.RenderLayer.layerFreeForbidden())
        clearZOrderLists(layer)

        let collected = collectZOrderLists(layer)
        dirtyBits |= collected.dirtyBits

        if collected.needsPosSort {
            stableSortZOrderList(layer, .Positive)
        }
        shrinkToFit(layer, .Positive)

        if collected.needsNegSort {
            stableSortZOrderList(layer, .Negative)
        }
        shrinkToFit(layer, .Negative)

        return layer.paintOrderListCount(.Negative) > 0
    }
}
