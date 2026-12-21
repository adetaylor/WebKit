/*
 * Copyright (C) 2010 Google Inc. All rights reserved.
 * Copyright (C) 2020 Apple Inc. All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1.  Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2.  Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS'' AND ANY
 * EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
 * WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
 * DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS BE LIABLE FOR ANY
 * DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
 * (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
 * LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON
 * ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
 * SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

#include "config.h"

#if ENABLE(WEB_AUDIO)


#include "AudioUtilities.h"
#include "VectorMath.h"

#include "WebCore-Swift.h"

#include <wtf/StdLibExtras.h>

namespace WebCore::VectorMath {

// Each port's arithmetic is in the Swift (AudioDSP.swift, VectorMathPlatform), which chooses the platform's.

void multiplyByScalar(std::span<const float> inputVector, float scalar, std::span<float> outputVector)
{
    vmMultiplyByScalar(inputUnlessOutput(inputVector, outputVector), inputVector.size(), scalar, outputVector);
}

void multiply(std::span<const float> inputVector1, std::span<const float> inputVector2, std::span<float> outputVector)
{
    vmMultiply(inputUnlessOutput(inputVector1, outputVector), inputUnlessOutput(inputVector2, outputVector), outputVector, inputVector1.size(), inputVector2.size());
}

void multiplyByScalarThenAddToOutput(std::span<const float> inputVector, float scalar, std::span<float> outputVector)
{
    vmMultiplyByScalarThenAddToOutput(inputUnlessOutput(inputVector, outputVector), inputVector.size(), scalar, outputVector);
}

void clamp(std::span<const float> inputVector, float minimum, float maximum, std::span<float> outputVector)
{
    vmClamp(inputUnlessOutput(inputVector, outputVector), inputVector.size(), minimum, maximum, outputVector);
}

void add(std::span<const float> inputVector1, std::span<const float> inputVector2, std::span<float> outputVector)
{
    vmAddFloat(inputUnlessOutput(inputVector1, outputVector), inputUnlessOutput(inputVector2, outputVector), outputVector, inputVector1.size(), inputVector2.size());
}

void add(std::span<const double> inputVector1, std::span<const double> inputVector2, std::span<double> outputVector)
{
    vmAddDouble(inputUnlessOutput(inputVector1, outputVector), inputUnlessOutput(inputVector2, outputVector), outputVector, inputVector1.size(), inputVector2.size());
}

void linearToDecibels(std::span<const float> inputVector, std::span<float> outputVector)
{
    vmLinearToDecibels(inputUnlessOutput(inputVector, outputVector), inputVector.size(), outputVector);
}

float dotProduct(std::span<const float> inputVector1, std::span<const float> inputVector2)
{
    return vmDotProduct(inputVector1, inputVector2);
}

} // namespace WebCore::VectorMath



#endif // ENABLE(WEB_AUDIO)
