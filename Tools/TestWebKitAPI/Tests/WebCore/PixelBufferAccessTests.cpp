/*
 * Copyright (C) 2026 Apple Inc. All rights reserved.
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

#include <WebCore/ColorSpace.h>
#include <WebCore/ImageBufferAllocator.h>
#include <WebCore/IntSize.h>
#include <WebCore/PixelBuffer.h>
#include <WebCore/PixelBufferSwiftBridge.h>

namespace TestWebKitAPI {
using namespace WebCore;

static RefPtr<PixelBuffer> makePixelBuffer()
{
    return ImageBufferAllocator::defaultAllocator().createPixelBuffer({ AlphaPremultiplication::Premultiplied, PixelFormat::BGRA8, ColorSpace::SRGB() }, IntSize { 2, 2 });
}

// A second access's source view reads the bytes that the first access's MutableSpan is live over: it traps.
TEST(PixelBufferAccessDeathTest, SourceViewUnderLiveMutableSpanTraps)
{
    RefPtr buffer = makePixelBuffer();
    ASSERT_TRUE(buffer);
    PixelBufferAccess writer(*buffer);
    auto bytes = writer.mutableSpan();
    EXPECT_FALSE(bytes.empty());
    PixelBufferAccess reader(*buffer);
    ASSERT_DEATH_IF_SUPPORTED((void)reader.sourceView(), "");
}

// The control: the access that holds the MutableSpan takes the source view, as ImageBufferBackend does, and a source
// view with no writer, as NativeImage does, and one of a buffer whose writer has gone.
TEST(PixelBufferAccessTests, SourceViewOfTheSameAccessOrWithoutAWriterRuns)
{
    RefPtr buffer = makePixelBuffer();
    ASSERT_TRUE(buffer);
    {
        PixelBufferAccess access(*buffer);
        auto bytes = access.mutableSpan();
        EXPECT_FALSE(bytes.empty());
        EXPECT_EQ(access.sourceView().size(), (IntSize { 2, 2 }));
    }
    {
        PixelBufferAccess first(*buffer);
        PixelBufferAccess second(*buffer);
        EXPECT_EQ(first.sourceView().size(), (IntSize { 2, 2 }));
        EXPECT_EQ(second.sourceView().size(), (IntSize { 2, 2 }));
        EXPECT_EQ(second.span().size(), first.span().size());
    }
    PixelBufferAccess later(*buffer);
    EXPECT_EQ(later.mutableSpan().size(), 16u);
}

} // namespace TestWebKitAPI
