// Copyright (C) 2010 Google Inc. All rights reserved.
// Copyright (C) 2026 Apple Inc. All rights reserved.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions
// are met:
// 1.  Redistributions of source code must retain the above copyright
//    notice, this list of conditions and the following disclaimer.
// 2.  Redistributions in binary form must reproduce the above copyright
//    notice, this list of conditions and the following disclaimer in the
//    documentation and/or other materials provided with the distribution.
//
// THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS'' AND ANY
// EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
// WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
// DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS BE LIABLE FOR ANY
// DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
// (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
// LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON
// ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
// SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

internal import WebCore_Private.Core.AudioUtilities

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

// The values of one render quantum, AudioUtilities::renderQuantumSize frames, which SincResampler.cpp checks is 128 with
// a static_assert.
typealias RenderQuantumValues = InlineArray<128, Float>

// Clang and Swift -O turn pow(10, y) into __exp10; -Onone calls pow, which can differ in the last bit.
@inline(always)
func exp10(_ y: Double) -> Double {
    #if canImport(Darwin)
    __exp10(y)
    #else
    pow(10.0, y)
    #endif
}

// A frame count converted from double to size_t as arm64 converts it: NaN and negative values give 0, large values
// saturate.
func saturatingFrameCount(_ value: Double) -> Int {
    if !(value > 0) {
        return 0
    }
    return value >= Double(UInt.max) ? Int(bitPattern: UInt.max) : Int(bitPattern: UInt(value))
}

extension WebCore.AudioUtilities {
    @cxx
    @implementation
    static func discreteTimeConstantForSampleRate(_ timeConstant: Double, _ sampleRate: Double) -> Double {
        1 - exp(-1 / (sampleRate * timeConstant))
    }

    @cxx
    @implementation
    static func timeToSampleFrame(_ time: Double, _ sampleRate: Double, _ rounding: SampleFrameRounding) -> Int {
        // To compute the desired frame number, we pretend we're actually running the
        // context at a much higher sample rate (by a factor of |oversampleFactor|).
        // Round this to get the nearest frame number at the higher rate. Then
        // convert back to the original rate to get a new frame number that may not be
        // an integer. Then use the specified |rounding_mode| to round this to the
        // integer frame number that we need.
        //
        // Doing this partially solves the issue where Fs * (k / Fs) != k when doing
        // floating point arithmtic for integer k and Fs is the sample rate. By
        // oversampling and rounding, we'll get k back most of the time.
        //
        // The oversampling factor MUST be a power of two so as not to introduce
        // additional round-off in computing the oversample frame number.
        let oversampleFactor = 1024.0
        var frame = (time * sampleRate * oversampleFactor).rounded() / oversampleFactor

        switch rounding {
        case .Nearest:
            frame = frame.rounded()
        case .Down:
            frame = frame.rounded(.down)
        case .Up:
            frame = frame.rounded(.up)
        default:
            break
        }

        return saturatingFrameCount(frame)
    }
}
