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

#pragma once

// Defines the interface for several vector math functions whose implementation will ideally be optimized.

#include <WebCore/PlatformExportMacros.h>

namespace WebCore::VectorMath {

// Multiples inputVector by scalar then adds the result to outputVector (simplified vsma).
// for (n = 0; n < numberOfElementsToProcess; ++n)
//     outputVector[n] += inputVector[n] * scalar;
WEBCORE_EXPORT void multiplyByScalarThenAddToOutput(std::span<const float> inputVector, float scalar, std::span<float> outputVector);

WEBCORE_EXPORT void multiplyByScalar(std::span<const float> inputVector, float scalar, std::span<float> outputVector);

WEBCORE_EXPORT void add(std::span<const float> inputVector1, std::span<const float> inputVector2, std::span<float> outputVector);
WEBCORE_EXPORT void add(std::span<const double> inputVector1, std::span<const double> inputVector2, std::span<double> outputVector);

// result = sum(inputVector1[n] * inputVector2[n], 0 <= n < inputVector1.size());
WEBCORE_EXPORT float dotProduct(std::span<const float> inputVector1, std::span<const float> inputVector2);

// For an element-by-element multiply of two float vectors.
WEBCORE_EXPORT void multiply(std::span<const float> inputVector1, std::span<const float> inputVector2, std::span<float> outputVector);

// Copies elements while clipping values to the threshold inputs.
WEBCORE_EXPORT void clamp(std::span<const float> inputVector, float mininum, float maximum, std::span<float> outputVector);

WEBCORE_EXPORT void linearToDecibels(std::span<const float> inputVector, std::span<float> outputVector);

} // namespace WebCore::VectorMath
