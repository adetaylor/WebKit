/*
 * Copyright (C) 2021-2026 Apple Inc. All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
 * AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
 * THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
 * BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
 * CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
 * SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
 * INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
 * CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
 * THE POSSIBILITY OF SUCH DAMAGE.
 */

#pragma once

#include <WebCore/AlphaPremultiplication.h>
#include <WebCore/ColorSpace.h>
#include <WebCore/IntPoint.h>
#include <WebCore/IntRect.h>
#include <WebCore/IntSize.h>
#include <WebCore/PixelBuffer.h>
#include <WebCore/PixelBufferFormat.h>
#include <WebCore/PixelFormat.h>
#include <array>
#include <span>
#include <utility>
#include <wtf/Assertions.h>
#include <wtf/Compiler.h>
#include <wtf/Ref.h>
#include <wtf/StdLibExtras.h>
#include <wtf/SwiftBridging.h>

namespace WebCore {

// Pixel bytes C++ lends to Swift for one call. Swift reads them with no `unsafe`, as long as it spells
// the type: `let bytes: Span<UInt8> = view.span()`.
class SWIFT_VIEW SWIFT_NONSENDABLE PixelBytes {
public:
    PixelBytes() = delete;
    SWIFT_UNAVAILABLE_IN_SWIFT explicit PixelBytes(std::span<const uint8_t> bytes LIFETIME_BOUND)
        : m_bytes(bytes)
    {
    }

    std::span<const uint8_t> span() const LIFETIME_BOUND { return m_bytes; }

private:
    std::span<const uint8_t> m_bytes;
};

// Writable pixel bytes C++ lends to Swift for one call, as an `inout` parameter:
// `var bytes: MutableSpan<UInt8> = view.mutableSpan()`. Non-copyable and non-Sendable so safe Swift
// cannot mint two live aliasing MutableSpan<UInt8>s over the same backing buffer.
class SWIFT_VIEW SWIFT_NONCOPYABLE SWIFT_NONSENDABLE MutablePixelBytes {
public:
    MutablePixelBytes() = delete;
    SWIFT_UNAVAILABLE_IN_SWIFT explicit MutablePixelBytes(std::span<uint8_t> bytes LIFETIME_BOUND)
        : m_bytes(bytes)
    {
    }
    MutablePixelBytes(const MutablePixelBytes&) = delete;
    MutablePixelBytes& operator=(const MutablePixelBytes&) = delete;
    MutablePixelBytes(MutablePixelBytes&&) = default;
    ~MutablePixelBytes() { }

    std::span<uint8_t> mutableSpan() LIFETIME_BOUND { return m_bytes; }

private:
    std::span<uint8_t> m_bytes;
};
static_assert(!std::is_trivially_destructible_v<MutablePixelBytes>);

// Whether two byte ranges share a byte. Swift assumes that the bytes it reads don't overlap the bytes it writes, so
// a caller that is not sure of it copies the source first.
inline bool pixelBytesOverlap(std::span<const uint8_t> source, std::span<const uint8_t> destination)
{
    return !source.empty() && !destination.empty() && spansOverlap(source, destination);
}

// The bytes of a PixelBuffer that Swift holds. The Ref keeps them alive while any span from it is in use.
// Non-copyable and non-Sendable, with per-thread active borrow tracking so two PixelBufferAccess values
// cannot alias a MutableSpan with any other live Span/MutableSpan on the same PixelBuffer.
class SWIFT_SELF_CONTAINED SWIFT_NONCOPYABLE SWIFT_NONSENDABLE PixelBufferAccess {
public:
    explicit PixelBufferAccess(PixelBuffer& buffer)
        : m_buffer(buffer)
    {
    }

    PixelBufferAccess(const PixelBufferAccess&) = delete;
    PixelBufferAccess& operator=(const PixelBufferAccess&) = delete;

    PixelBufferAccess(PixelBufferAccess&& other) noexcept
        : m_buffer(WTF::move(other.m_buffer))
        , m_borrowKind(std::exchange(other.m_borrowKind, BorrowKind::None))
    {
    }

    PixelBufferAccess& operator=(PixelBufferAccess&&) = delete;

    ~PixelBufferAccess()
    {
        if (m_borrowKind != BorrowKind::None) [[likely]]
            releaseBorrow();
    }

    std::span<const uint8_t> span() const LIFETIME_BOUND
    {
        acquireBorrow(BorrowKind::Shared);
        return m_buffer->bytes();
    }

    std::span<uint8_t> mutableSpan() LIFETIME_BOUND
    {
        acquireBorrow(BorrowKind::Mutable);
        return m_buffer->bytes();
    }

    // The buffer as a source of pixels for one call, with no unsafe constructor call in Swift.
    PixelBufferSourceView sourceView() const LIFETIME_BOUND { acquireBorrow(BorrowKind::Shared); return PixelBufferSourceView(m_buffer.get()); }
    PixelFormat pixelFormat() const { return m_buffer->format().pixelFormat; }
    AlphaPremultiplication alphaFormat() const { return m_buffer->format().alphaFormat; }

private:
    enum class BorrowKind : uint8_t {
        None,
        Shared,
        Mutable,
    };

    struct ActiveBorrow {
        const void* buffer { nullptr };
        bool isMutable { false };
    };

    struct ActiveBorrowTable {
        std::array<ActiveBorrow, 32> entries { };
        size_t count { 0 };
    };

    static ActiveBorrowTable& activeBorrows()
    {
        static thread_local ActiveBorrowTable borrows;
        return borrows;
    }

    void acquireBorrow(BorrowKind requestedKind) const
    {
        auto& borrows = activeBorrows();
        const void* target = static_cast<const void*>(m_buffer.ptr());

        if (m_borrowKind == BorrowKind::Mutable)
            return;

        if (m_borrowKind == BorrowKind::Shared) {
            if (requestedKind == BorrowKind::Shared)
                return;
            // Upgrading this access's Shared borrow to Mutable: reject if any other active borrow aliases target.
            size_t ownIndex = borrows.count;
            for (size_t i = 0; i < borrows.count; ++i) {
                if (borrows.entries[i].buffer == target) {
                    if (ownIndex == borrows.count && !borrows.entries[i].isMutable)
                        ownIndex = i;
                    else [[unlikely]]
                        RELEASE_ASSERT_NOT_REACHED();
                }
            }
            RELEASE_ASSERT(ownIndex < borrows.count);
            borrows.entries[ownIndex].isMutable = true;
            m_borrowKind = BorrowKind::Mutable;
            return;
        }

        bool requestMutable = requestedKind == BorrowKind::Mutable;
        for (size_t i = 0; i < borrows.count; ++i) {
            if (borrows.entries[i].buffer == target && (requestMutable || borrows.entries[i].isMutable)) [[unlikely]]
                RELEASE_ASSERT_NOT_REACHED();
        }
        RELEASE_ASSERT(borrows.count < borrows.entries.size());
        borrows.entries[borrows.count++] = ActiveBorrow { target, requestMutable };
        m_borrowKind = requestedKind;
    }

    void releaseBorrow() const
    {
        auto& borrows = activeBorrows();
        const void* target = static_cast<const void*>(m_buffer.ptr());
        bool wasMutable = m_borrowKind == BorrowKind::Mutable;
        m_borrowKind = BorrowKind::None;
        for (size_t i = borrows.count; i > 0; --i) {
            auto& entry = borrows.entries[i - 1];
            if (entry.buffer == target && entry.isMutable == wasMutable) {
                entry = borrows.entries[--borrows.count];
                return;
            }
        }
        RELEASE_ASSERT_NOT_REACHED();
    }

    Ref<PixelBuffer> m_buffer;
    mutable BorrowKind m_borrowKind { BorrowKind::None };
};

#if USE(CG)
// ColorSpace::platformColorSpace() isn't available in Swift: it returns a pointer that the ColorSpace owns. Swift
// retains the result when it receives it.
CF_RETURNS_NOT_RETAINED inline CGColorSpaceRef platformColorSpace(const ColorSpace& colorSpace)
{
    return colorSpace.platformColorSpace();
}
#endif

// The parts of a PixelBufferFormat that pixel loops need, without the color space.
struct PixelConversionFormat {
    PixelFormat pixelFormat;
    AlphaPremultiplication alphaFormat;
};

// An ImageBufferBackend pixel transfer (PixelTransfer.swift) before any clipping: the requested source rect, the
// backend's size and stride, and for a put, the pixel buffer's size and where the source rect goes in the backend.
// Plain integers, because Swift can only read an IntRect through out-of-line calls.
struct PixelTransferGeometry {
    int sourceX;
    int sourceY;
    int sourceWidth;
    int sourceHeight;
    int destinationX;
    int destinationY;
    int pixelBufferWidth;
    int pixelBufferHeight;
    int backendWidth;
    int backendHeight;
    unsigned backendBytesPerRow;
};
PixelTransferGeometry pixelTransferGeometry(IntRect sourceRect, IntPoint destinationPoint, IntSize pixelBufferSize, IntSize backendSize, unsigned backendBytesPerRow);

// The color space a freeform gradient is drawn in when the context's one cannot be used. It is returned by value,
// because Swift would read a reference to the shared one through an unsafe pointer.
inline ColorSpace freeformGradientFallbackColorSpace()
{
#if ENABLE(PIXEL_FORMAT_RGBA16F) && ENABLE(DESTINATION_COLOR_SPACE_EXTENDED_SRGB)
    return ColorSpace::ExtendedSRGB();
#else
    return ColorSpace::SRGB();
#endif
}

// FreeformGradientRenderer::renderedImage() draws a gradient in the color space, and renders it in the format, which
// is the 8-bit one unless the color space has an extended range.
ColorSpace freeformGradientImageColorSpace(ColorSpace contextColorSpace);
PixelBufferFormat freeformGradientRenderingFormat(ColorSpace);
PixelFormat freeformGradientImageBufferPixelFormat(ColorSpace);

} // namespace WebCore
