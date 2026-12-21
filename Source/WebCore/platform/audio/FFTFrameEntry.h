/*
 * Copyright (C) 2010 Google Inc. All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 *
 * 1.  Redistributions of source code must retain the above copyright
 *     notice, this list of conditions and the following disclaimer.
 * 2.  Redistributions in binary form must reproduce the above copyright
 *     notice, this list of conditions and the following disclaimer in the
 *     documentation and/or other materials provided with the distribution.
 * 3.  Neither the name of Apple Inc. ("Apple") nor the names of
 *     its contributors may be used to endorse or promote products derived
 *     from this software without specific prior written permission.
 *
 * THIS SOFTWARE IS PROVIDED BY APPLE AND ITS CONTRIBUTORS "AS IS" AND ANY
 * EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
 * WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
 * DISCLAIMED. IN NO EVENT SHALL APPLE OR ITS CONTRIBUTORS BE LIABLE FOR ANY
 * DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
 * (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
 * LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND
 * ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF
 * THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

/*
 *  Copyright (C) 2012 Igalia S.L
 *
 *  This library is free software; you can redistribute it and/or
 *  modify it under the terms of the GNU Lesser General Public
 *  License as published by the Free Software Foundation; either
 *  version 2 of the License, or (at your option) any later version.
 *
 *  This library is distributed in the hope that it will be useful,
 *  but WITHOUT ANY WARRANTY; without even the implied warranty of
 *  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
 *  Lesser General Public License for more details.
 *
 *  You should have received a copy of the GNU Lesser General Public
 *  License along with this library; if not, write to the Free Software
 *  Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA  02110-1301  USA
 */

#pragma once

#include <wtf/Platform.h>

#if USE(ACCELERATE)
#include <Accelerate/Accelerate.h>
#elif USE(GSTREAMER)
#include "GUniquePtrGStreamer.h"
#include <array>
#endif
#include <bit>
#include <memory>
#include <span>
#include <wtf/Assertions.h>
#include <wtf/Compiler.h>
#include <wtf/StdLibExtras.h>

namespace WebCore {

// The platform FFT's forward and inverse transforms; each traps on a log2Size out of range.

// FIXME: It is unclear what the limits are for gst_fft so we use the same ones as on macOS for now.
constexpr unsigned kMinFFTPow2Size = 2;
constexpr unsigned kMaxFFTPow2Size = 24;

#if USE(ACCELERATE)

// The shared FFT setup for 2^log2Size points.
FFTSetup fftSetupForLog2Size(unsigned log2Size);

// The index in storage of the first float on a 64-byte boundary with count floats after it, or storage's size if none: vDSP's 512-point and larger FFTs give different bits for unaligned parts.
inline size_t alignedFloatOffset(std::span<float> storage NOESCAPE, size_t count)
{
    void* pointer = storage.data();
    size_t space = storage.size_bytes();
    if (!std::align(64, count * sizeof(float), pointer, space))
        return storage.size();
    return (storage.size_bytes() - space) / sizeof(float);
}

inline void accelerateFFTForward(std::span<const float> data NOESCAPE, std::span<float> real NOESCAPE, std::span<float> imag NOESCAPE, unsigned log2Size)
{
    RELEASE_ASSERT(log2Size >= 1 && log2Size < kMaxFFTPow2Size);
    unsigned halfSize = (1u << log2Size) / 2;
    RELEASE_ASSERT(real.size() >= halfSize && imag.size() >= halfSize && data.size() >= halfSize * 2);
    DSPSplitComplex frame { real.data(), imag.data() };
    vDSP_ctoz(&reinterpretCastSpanStartTo<const DSPComplex>(data), 2, &frame, 1, halfSize);
    vDSP_fft_zrip(fftSetupForLog2Size(log2Size), &frame, 1, log2Size, FFT_FORWARD);
}

inline void accelerateFFTInverse(std::span<float> real NOESCAPE, std::span<float> imag NOESCAPE, std::span<float> data NOESCAPE, unsigned log2Size)
{
    RELEASE_ASSERT(log2Size >= 1 && log2Size < kMaxFFTPow2Size);
    unsigned halfSize = (1u << log2Size) / 2;
    RELEASE_ASSERT(real.size() >= halfSize && imag.size() >= halfSize && data.size() >= halfSize * 2);
    DSPSplitComplex frame { real.data(), imag.data() };
    vDSP_fft_zrip(fftSetupForLog2Size(log2Size), &frame, 1, log2Size, FFT_INVERSE);
    vDSP_ztoc(&frame, 1, &reinterpretCastSpanStartTo<DSPComplex>(data), 2, halfSize);
}

#else

#if USE(GSTREAMER)
// A gst_fft keeps scratch state, so each thread has its own.
inline GstFFTF32* gstreamerFFTForLog2Size(unsigned log2Size, bool inverse)
{
    RELEASE_ASSERT(log2Size >= 1 && log2Size < kMaxFFTPow2Size);
    static thread_local std::array<std::array<GUniquePtr<GstFFTF32>, kMaxFFTPow2Size>, 2> ffts;
    auto& fft = ffts[inverse][log2Size];
    if (!fft)
        fft.reset(gst_fft_f32_new(gst_fft_next_fast_length(1u << log2Size), inverse));
    return fft.get();
}
#endif

// The real and imaginary parts hold fftSize / 2 + 1 components; complex is the interleaved scratch of both.
inline void gstreamerFFTForward(std::span<const float> data NOESCAPE, std::span<float> real NOESCAPE, std::span<float> imag NOESCAPE, std::span<float> complex NOESCAPE, unsigned log2Size)
{
#if USE(GSTREAMER)
    size_t size = (1u << log2Size) / 2 + 1;
    auto fft = gstreamerFFTForLog2Size(log2Size, false);
    RELEASE_ASSERT(real.size() >= size && imag.size() >= size && complex.size() >= size * 2 && data.size() >= (1u << log2Size));
    auto complexData = spanReinterpretCast<GstFFTF32Complex>(complex.first(size * 2));
    gst_fft_f32_fft(fft, data.data(), complexData.data());
    for (size_t i = 0; i < size; ++i) {
        imag[i] = complexData[i].i;
        real[i] = complexData[i].r;
    }
#else
    UNUSED_PARAM(data);
    UNUSED_PARAM(real);
    UNUSED_PARAM(imag);
    UNUSED_PARAM(complex);
    UNUSED_PARAM(log2Size);
    ASSERT_NOT_REACHED();
#endif
}

inline void gstreamerFFTInverse(std::span<const float> real NOESCAPE, std::span<const float> imag NOESCAPE, std::span<float> complex NOESCAPE, std::span<float> data NOESCAPE, unsigned log2Size)
{
#if USE(GSTREAMER)
    size_t size = (1u << log2Size) / 2 + 1;
    auto fft = gstreamerFFTForLog2Size(log2Size, true);
    RELEASE_ASSERT(real.size() >= size && imag.size() >= size && complex.size() >= size * 2 && data.size() >= (1u << log2Size));
    auto complexData = spanReinterpretCast<GstFFTF32Complex>(complex.first(size * 2));
    //  Merge the real and imaginary vectors to complex vector.
    for (size_t i = 0; i < size; ++i) {
        complexData[i].i = imag[i];
        complexData[i].r = real[i];
    }
    gst_fft_f32_inverse_fft(fft, complexData.data(), data.data());
#else
    UNUSED_PARAM(real);
    UNUSED_PARAM(imag);
    UNUSED_PARAM(complex);
    UNUSED_PARAM(data);
    UNUSED_PARAM(log2Size);
    ASSERT_NOT_REACHED();
#endif
}

#endif // USE(ACCELERATE)

} // namespace WebCore
