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

#if ENABLE_WEBCORE_SWIFT

// The safe Span overloads Swift synthesizes for the views' span accessors call Cxx's Span(_unsafeCxxSpan:).
// Xcode builds don't find it unless this file imports Cxx.
private import Cxx
import WebCore_Private.Core.PixelBuffer
import WebCore_Private.Core.PixelBufferSwiftBridge
import WebCore_Private.Core.PixelFormat
import WebCore_Private.Core.ShareableBitmapSwiftBridge

extension WebCore.PixelBuffer {
    /// PixelBuffer::supportedPixelFormat(): the formats that ImageData and the pixel buffer APIs take.
    @cxx
    @implementation
    public static func supportedPixelFormat(_ pixelFormat: WebCore.PixelFormat) -> Bool {
        switch pixelFormat {
        case .RGBX8, .RGBA8, .BGRX8, .BGRA8:
            return true
        #if ENABLE_PIXEL_FORMAT_RGBA16F
        case .RGBA16F:
            return true
        #endif
        #if ENABLE_PIXEL_FORMAT_RGBA16
        case .RGBA16:
            return true
        #endif
        #if ENABLE_PIXEL_FORMAT_RGB10
        case .RGB10:
            return false
        #endif
        #if ENABLE_PIXEL_FORMAT_RGB10A8
        case .RGB10A8:
            return false
        #endif
        @unknown default:
            return false
        }
    }

    /// PixelBuffer::bytesPerPixelComponent(): 2 for the 16 bit formats, 1 for the rest.
    @cxx
    @implementation
    public static func bytesPerPixelComponent(_ pixelFormat: WebCore.PixelFormat) -> UInt32 {
        #if ENABLE_PIXEL_FORMAT_RGBA16F
        if pixelFormat == .RGBA16F {
            return 2
        }
        #endif
        #if ENABLE_PIXEL_FORMAT_RGBA16
        if pixelFormat == .RGBA16 {
            return 2
        }
        #endif
        return 1
    }

    /// PixelBuffer::componentsPerPixel(): every format has four.
    @cxx
    @implementation
    public static func componentsPerPixel(_ pixelFormat: WebCore.PixelFormat) -> UInt32 {
        4
    }
}

// The C++ computed these in CheckedUint32, which records an overflow and traps if it is read: nil is an overflowed one.

/// A product of two UInt32 that is nil, as a CheckedUint32's is overflowed, if it doesn't fit.
private func checkedProduct(_ left: UInt32, _ right: UInt32) -> UInt32? {
    let (product, overflowed) = left.multipliedReportingOverflow(by: right)
    return overflowed ? nil : product
}

/// mustFitInInt32(): a count above Int32.max is overflowed.
private func mustFitInInt32(_ count: UInt32?) -> WebCore.ShareableBitmapCheckedSize {
    guard let count, count <= UInt32(Int32.max) else {
        return WebCore.ShareableBitmapCheckedSize(value: 0, hasOverflowed: true)
    }
    return WebCore.ShareableBitmapCheckedSize(value: count, hasOverflowed: false)
}

/// PixelBuffer::computePixelCount(): the pixels of a size, overflowed if the count doesn't fit in an Int32.
@_expose(Cxx)
func pixelBufferComputePixelCount(_ width: Int32, _ height: Int32) -> WebCore.ShareableBitmapCheckedSize {
    mustFitInInt32(rawPixelCount(width, height))
}

/// PixelBuffer::computePixelComponentCount(): the components of a size, overflowed if the count doesn't fit in an Int32.
@_expose(Cxx)
func pixelBufferComputePixelComponentCount(
    _ pixelFormat: WebCore.PixelFormat,
    _ width: Int32,
    _ height: Int32
) -> WebCore.ShareableBitmapCheckedSize {
    mustFitInInt32(rawPixelComponentCount(pixelFormat, width, height))
}

/// PixelBuffer::computeBufferSize(): the bytes of a size, overflowed if the count doesn't fit in an Int32.
@_expose(Cxx)
func pixelBufferComputeBufferSize(
    _ pixelFormat: WebCore.PixelFormat,
    _ width: Int32,
    _ height: Int32
) -> WebCore.ShareableBitmapCheckedSize {
    let componentBytes = WebCore.PixelBuffer.bytesPerPixelComponent(pixelFormat)
    return mustFitInInt32(
        rawPixelComponentCount(pixelFormat, width, height).flatMap { checkedProduct($0, componentBytes) }
    )
}

/// computeRawPixelCount(): width times height, overflowed if either is negative or the product doesn't fit in a UInt32.
private func rawPixelCount(_ width: Int32, _ height: Int32) -> UInt32? {
    guard let width = UInt32(exactly: width), let height = UInt32(exactly: height) else {
        return nil
    }
    return checkedProduct(width, height)
}

/// computeRawPixelComponentCount(): the pixels times the components of each.
private func rawPixelComponentCount(_ pixelFormat: WebCore.PixelFormat, _ width: Int32, _ height: Int32) -> UInt32? {
    #if ASSERT_ENABLED
    precondition(WebCore.PixelBuffer.supportedPixelFormat(pixelFormat))
    #endif
    return rawPixelCount(width, height).flatMap { checkedProduct($0, WebCore.PixelBuffer.componentsPerPixel(pixelFormat)) }
}

// The bodies of PixelBuffer::setRange, zeroRange, item and set (PixelBuffer.cpp), which lend the buffer's bytes as a view:
// the view's span accessor is the safe way to receive them, so no `unsafe` is needed. PixelBuffer::bytes() itself has no
// safe Span overload for Swift to call on the buffer (it is a LIFETIME_BOUND member of a foreign reference), so the C++
// members pass m_bytes in a view.

/// Copies `data` into the buffer at `byteOffset`.
///
/// Returns false, with no change, if it does not fit. The caller passes a `data` that does not overlap the buffer.
@_expose(Cxx)
func pixelBufferSetRange(_ buffer: inout WebCore.MutablePixelBytes, _ data: borrowing WebCore.PixelBytes, _ byteOffset: Int) -> Bool {
    var bytes: MutableSpan<UInt8> = buffer.mutableSpan()
    let source: Span<UInt8> = data.span()
    let (end, overflowed) = byteOffset.addingReportingOverflow(source.count)
    if overflowed || end > bytes.count {
        return false
    }
    // The toolchain's MutableSpan has no safe bulk copy from a Span (only update(repeating:)), so this stays a loop.
    for index in 0..<source.count {
        bytes[byteOffset + index] = source[index]
    }
    return true
}

/// Zeroes `rangeByteLength` bytes from `byteOffset`, or returns false, with no change, if they do not fit.
@_expose(Cxx)
func pixelBufferZeroRange(_ buffer: inout WebCore.MutablePixelBytes, _ byteOffset: Int, _ rangeByteLength: Int) -> Bool {
    var bytes: MutableSpan<UInt8> = buffer.mutableSpan()
    let (end, overflowed) = byteOffset.addingReportingOverflow(rangeByteLength)
    if overflowed || end > bytes.count {
        return false
    }
    withMutableSubspan(of: &bytes, byteOffset..<end) { $0.update(repeating: 0) }
    return true
}

/// The byte at `index`; it traps past the end, as the C++ RELEASE_ASSERT did.
@_expose(Cxx)
func pixelBufferItem(_ buffer: borrowing WebCore.PixelBytes, _ index: Int) -> UInt8 {
    let bytes: Span<UInt8> = buffer.span()
    return bytes[index]
}

/// Stores `value` clamped to 0...255 and rounded to nearest, ties to even, with NaN as 0 (JSC's
/// Uint8ClampedAdaptor::toNativeFromDouble); it traps past the end, as the C++ RELEASE_ASSERT did.
@_expose(Cxx)
func pixelBufferSet(_ buffer: inout WebCore.MutablePixelBytes, _ index: Int, _ value: Double) {
    var bytes: MutableSpan<UInt8> = buffer.mutableSpan()
    if value.isNaN || value < 0 {
        bytes[index] = 0
    } else if value > 255 {
        bytes[index] = 255
    } else {
        bytes[index] = UInt8(value.rounded(.toNearestOrEven))
    }
}

#endif // ENABLE_WEBCORE_SWIFT
