/*
 * Copyright (C) 2021-2022 Apple Inc. All rights reserved.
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

#include "config.h"
#include "PixelBuffer.h"

#include "PixelBufferSwiftBridge.h"
#include <wtf/StdLibExtras.h>
#include <wtf/Vector.h>
#include <wtf/text/TextStream.h>

#if ENABLE(WEBCORE_SWIFT)
#include "WebCore-Swift.h"
#endif

namespace WebCore {

// The tests call this one, so it stays a C++ export of WebCore; bytesPerPixelComponent and componentsPerPixel are in PixelBuffer.swift.
uint32_t PixelBuffer::bytesPerPixel(PixelFormat pixelFormat)
{
    return bytesPerPixelComponent(pixelFormat) * componentsPerPixel(pixelFormat);
}

// The bodies are in PixelBuffer.swift, which reports the sum or product as plain data.
CheckedUint32 PixelBuffer::computePixelCount(const IntSize& size)
{
    return shareableBitmapCheckedSize(pixelBufferComputePixelCount(size.width(), size.height()));
}

CheckedUint32 PixelBuffer::computePixelComponentCount(PixelFormat pixelFormat, const IntSize& size)
{
    return shareableBitmapCheckedSize(pixelBufferComputePixelComponentCount(pixelFormat, size.width(), size.height()));
}

CheckedUint32 PixelBuffer::computeBufferSize(PixelFormat pixelFormat, const IntSize& size)
{
    return shareableBitmapCheckedSize(pixelBufferComputeBufferSize(pixelFormat, size.width(), size.height()));
}

PixelBuffer::PixelBuffer(const PixelBufferFormat& format, const IntSize& size, std::span<uint8_t> bytes)
    : m_format(format)
    , m_size(size)
    , m_bytes(bytes)
{
    RELEASE_ASSERT_WITH_SECURITY_IMPLICATION(computeBufferSize(format.pixelFormat, size).value() <= bytes.size());
}

// The bodies are in PixelBuffer.swift, which receives the buffer's bytes as a view.
bool PixelBuffer::setRange(std::span<const uint8_t> data, size_t byteOffset)
{
    MutablePixelBytes destination { m_bytes };
    // Swift assumes that the bytes it reads don't overlap the bytes it writes: a source that does is copied first.
    if (pixelBytesOverlap(data, m_bytes)) {
        Vector<uint8_t> sourceCopy(data);
        return pixelBufferSetRange(destination, PixelBytes { sourceCopy.span() }, byteOffset);
    }
    return pixelBufferSetRange(destination, PixelBytes { data }, byteOffset);
}

bool PixelBuffer::zeroRange(size_t byteOffset, size_t rangeByteLength)
{
    MutablePixelBytes destination { m_bytes };
    return pixelBufferZeroRange(destination, byteOffset, rangeByteLength);
}

uint8_t PixelBuffer::item(size_t index) const
{
    return pixelBufferItem(PixelBytes { m_bytes }, index);
}

void PixelBuffer::set(size_t index, double value)
{
    MutablePixelBytes destination { m_bytes };
    pixelBufferSet(destination, index, value);
}

} // namespace WebCore
