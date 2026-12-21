// The Cocoa FFT's C++ entry with a RELEASE_ASSERT on log2Size at both entries.
#pragma once

#include <Accelerate/Accelerate.h>
#include <bit>
#include <span>
#include <wtf/Compiler.h>
#include <wtf/StdLibExtras.h>

namespace WebCore {

// FFTFrameCocoa.cpp takes these from here.
constexpr unsigned kMinFFTPow2Size = 2;
constexpr unsigned kMaxFFTPow2Size = 24;

// FFTFrameCocoa.cpp's locked, shared setup table, indexed with fftSetups().at(log2Size); fftSetupForSize calls it.
FFTSetup fftSetupForLog2Size(unsigned log2Size);

inline void cocoaFFTForward(std::span<const float> data NOESCAPE, std::span<float> real NOESCAPE, std::span<float> imag NOESCAPE, unsigned log2Size)
{
    RELEASE_ASSERT(log2Size >= 1 && log2Size < kMaxFFTPow2Size);
    unsigned halfSize = (1u << log2Size) / 2;
    RELEASE_ASSERT(real.size() >= halfSize && imag.size() >= halfSize && data.size() >= halfSize * 2);
    DSPSplitComplex frame { real.data(), imag.data() };
    vDSP_ctoz(&reinterpretCastSpanStartTo<const DSPComplex>(data), 2, &frame, 1, halfSize);
    vDSP_fft_zrip(fftSetupForLog2Size(log2Size), &frame, 1, log2Size, FFT_FORWARD);
}

inline void cocoaFFTInverse(std::span<float> real NOESCAPE, std::span<float> imag NOESCAPE, std::span<float> data NOESCAPE, unsigned log2Size)
{
    RELEASE_ASSERT(log2Size >= 1 && log2Size < kMaxFFTPow2Size);
    unsigned halfSize = (1u << log2Size) / 2;
    RELEASE_ASSERT(real.size() >= halfSize && imag.size() >= halfSize && data.size() >= halfSize * 2);
    DSPSplitComplex frame { real.data(), imag.data() };
    vDSP_fft_zrip(fftSetupForLog2Size(log2Size), &frame, 1, log2Size, FFT_INVERSE);
    vDSP_ztoc(&frame, 1, &reinterpretCastSpanStartTo<DSPComplex>(data), 2, halfSize);
}

} // namespace WebCore
