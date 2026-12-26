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
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
 * POSSIBILITY OF SUCH DAMAGE.
 */

#pragma once

// C++ span aliases and value types for the CoreGraphics renderer's Swift boundary.
// Swift imports this module as WebCore_Private.Core.CGRendererBoundaryTypes.
// Each alias names a std::span instantiation Swift cannot spell directly; each struct is a value Swift returns to C++.

#include <CoreGraphics/CGBase.h>
#include <WebCore/ColorComponents.h>
#include <WebCore/ColorSpaceName.h>
#include <cstdint>
#include <optional>
#include <span>

// The dash lengths GraphicsContextCG::setLineDash() passes, a DashArray's elements.
using CGRendererDashes = std::span<const CGFloat>;

// The components of a color in a color space, which Swift can't spell as a template.
using CGRendererFloatColorComponents = WebCore::ColorComponents<float, 4>;

// A CGColor's components and the color space a Color is made in from them: what
// Color::createAndPreserveColorSpace() and Color::createAndLosslesslyConvertToSupportedColorSpace()
// read, computed in Swift. colorSpace is none when there is no CGColor.
struct CGRendererColorComponents {
    float components[4];
    std::optional<WebCore::ColorSpaceName> colorSpace;
};
