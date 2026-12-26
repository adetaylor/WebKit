// Copyright (C) 2025-2026 Apple Inc. All rights reserved.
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

import WebCore_Private.Core.PlatformDynamicRangeLimit

private let standardValue = WebCore.PlatformDynamicRangeLimit.standard().value()
private let constrainedValue = WebCore.PlatformDynamicRangeLimit.constrained().value()
private let noLimitValue = WebCore.PlatformDynamicRangeLimit.noLimit().value()

// WTF::safeFPDivision: u / v, where an overflow gives the largest float and an underflow gives 0.
private func safeFPDivision(_ u: Float, _ v: Float) -> Float {
    if v < 1 && u > v * Float.greatestFiniteMagnitude {
        return Float.greatestFiniteMagnitude
    }
    if v > 1 && u < v * Float.leastNormalMagnitude {
        return 0
    }
    return u / v
}

// std::clamp(value, 0, 1), which passes a NaN on.
private func clampedToUnit(_ value: Float) -> Float {
    if value < 0 {
        return 0
    }
    return 1 < value ? 1 : value
}

private func isValidPercent(_ percent: Float) -> Bool {
    percent.isFinite && percent >= 0 && percent <= 100
}

/// The weighted average of the three limits' values by their percentages.
private func normalizedAverageOf(
    _ standardPercent: Float,
    _ constrainedPercent: Float,
    _ noLimitPercent: Float
) -> Float {
    if !isValidPercent(standardPercent) || !isValidPercent(constrainedPercent) || !isValidPercent(noLimitPercent) {
        assertionFailure("A percentage is not in 0...100")
        // Unexpected value -> Clamp HDR down to prevent misuses.
        return standardValue
    }

    let sum = standardPercent + constrainedPercent + noLimitPercent
    if sum == 0 {
        assertionFailure("The percentages sum to 0")
        return standardValue
    }

    let weightedSum = standardPercent * standardValue + constrainedPercent * constrainedValue + noLimitPercent * noLimitValue
    return clampedToUnit(safeFPDivision(weightedSum, sum))
}

// SWIFT_PRIVATE_FILEID opens the private normalizedAverage() to an extension in this file.
extension WebCore.PlatformDynamicRangeLimit {
    /// PlatformDynamicRangeLimit::normalizedAverage(), which the constructor from percentages takes.
    @cxx
    @implementation
    public static func normalizedAverage(
        _ standardPercent: Swift.Float,
        _ constrainedPercent: Swift.Float,
        _ noLimitPercent: Swift.Float
    ) -> Swift.Float {
        normalizedAverageOf(standardPercent, constrainedPercent, noLimitPercent)
    }
}

/// effectiveDynamicRangeLimit(): the lesser of the limit and the one that applies while the EDR is suppressed.
extension WebCore {
    /// The lesser of the limit and the one that applies while the EDR is suppressed.
    @cxx
    @implementation
    public static func effectiveDynamicRangeLimit(
        _ limit: WebCore.PlatformDynamicRangeLimit,
        _ suppressEDR: Bool,
        _ limitWhenSuppressing: WebCore.PlatformDynamicRangeLimit
    ) -> WebCore.PlatformDynamicRangeLimit {
        guard suppressEDR else {
            return limit
        }
        // std::min(a, b) is b only when b < a.
        return limitWhenSuppressing.value() < limit.value() ? limitWhenSuppressing : limit
    }
}

// std::lerp(low, high, t) for the headrooms, which are at least 1: C++ on arm64 fuses the multiply and add of low + t * (high -
// low), and the result is checked to be monotonic.
private func lerp(_ low: Float, _ high: Float, _ t: Float) -> Float {
    if (low <= 0 && high >= 0) || (low >= 0 && high <= 0) {
        return t * high + (1 - t) * low
    }
    if t == 1 {
        return high
    }
    #if arch(arm64)
    let x = low.addingProduct(t, high - low)
    #else
    let x = low + t * (high - low)
    #endif
    if (t > 1) == (high > low) {
        return high < x ? x : high
    }
    return x < high ? x : high
}

private func interpolateHeadroom(
    _ headroomForLow: Float,
    _ headroomForHigh: Float,
    _ limit: Float,
    _ limitLow: Float,
    _ limitHigh: Float
) -> Float {
    if headroomForHigh <= headroomForLow || limitHigh <= limitLow {
        return headroomForHigh
    }
    return lerp(headroomForLow, headroomForHigh, (limit - limitLow) / (limitHigh - limitLow))
}

/// headroomForDynamicRangeLimit(): the EDR headroom the limit allows of the current one.
extension WebCore {
    /// The EDR headroom the limit allows of the current one.
    @cxx
    @implementation
    public static func headroomForDynamicRangeLimit(
        _ dynamicRangeLimit: WebCore.PlatformDynamicRangeLimit,
        _ currentEDRHeadroom: Swift.Float,
        _ suppressEDR: Bool
    ) -> Swift.Float {
        if currentEDRHeadroom <= 1 {
            return currentEDRHeadroom
        }

        let limitValue = dynamicRangeLimit.value()
        if limitValue == noLimitValue {
            return currentEDRHeadroom
        }

        // Not exactly 1, so that callers comparing against a content headroom of 1 still see a request
        // to lower it and act on it.
        let forcedStandardHeadroom: Swift.Float = 1.0000001

        if limitValue == standardValue {
            return forcedStandardHeadroom
        }

        if suppressEDR {
            if limitValue >= constrainedValue {
                return currentEDRHeadroom
            }
            return interpolateHeadroom(forcedStandardHeadroom, currentEDRHeadroom, limitValue, standardValue, constrainedValue)
        }

        let maxConstrainedHeadroom: Swift.Float = 1.6
        // std::min(a, b) is b only when b < a.
        let suppressedHeadroom = currentEDRHeadroom < maxConstrainedHeadroom ? currentEDRHeadroom : maxConstrainedHeadroom
        if limitValue <= constrainedValue {
            return interpolateHeadroom(forcedStandardHeadroom, suppressedHeadroom, limitValue, standardValue, constrainedValue)
        }
        return interpolateHeadroom(suppressedHeadroom, currentEDRHeadroom, limitValue, constrainedValue, noLimitValue)
    }
}

#endif // ENABLE_WEBCORE_SWIFT
