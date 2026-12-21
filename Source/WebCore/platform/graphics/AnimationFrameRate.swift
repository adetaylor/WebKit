// Copyright (C) 2026 Apple Inc. All rights reserved.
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

public import WebCore_Private.Core.AnimationFrameRate
public import WebCore_Private.Core.ScrollingCoordinatorTypes
internal import wtf.Core.OptionSet
internal import wtf.Core.Seconds

extension WebCore {
    /// The divisor of `nominalFramesPerSecond` nearest the full-speed rate.
    @cxx
    @implementation
    public static func framesPerSecondNearestFullSpeed(_ nominalFramesPerSecond: FramesPerSecond) -> FramesPerSecond {
        nearestFullSpeed(nominalFramesPerSecond)
    }

    // The body of framesPerSecondNearestFullSpeed, which the two functions below call directly: a call to an
    // `@implementation` member from Swift goes through its C++ entry.
    @inline(always)
    private static func nearestFullSpeed(_ nominalFramesPerSecond: FramesPerSecond) -> FramesPerSecond {
        if nominalFramesPerSecond <= FullSpeedFramesPerSecond {
            return nominalFramesPerSecond
        }
        // The C++ ratio is a whole number, so the floor and ceiling speeds are the one quotient of the nominal rate by it.
        let wholeRatio = nominalFramesPerSecond / FullSpeedFramesPerSecond
        // The C++ divides in single precision. Below 2^24 both operands are exact in it, and the division truncates to
        // the integer quotient, without the checked float-to-integer conversion that Swift would add.
        if nominalFramesPerSecond < 1 << 24 {
            return nominalFramesPerSecond / wholeRatio
        }
        // WebCore has a type named Float, so the single-precision type is named in full.
        return FramesPerSecond(Swift.Float(nominalFramesPerSecond) / Swift.Float(wholeRatio))
    }

    /// The frame rate to run at for the throttling `reasons` and the display's nominal rate.
    @cxx
    @implementation
    public static func preferredFramesPerSecond(
        _ reasons: ThrottlingReasons,
        _ nominalFramesPerSecond: OptionalFramesPerSecond,
        _ preferFrameRatesNear60FPS: Bool
    ) -> OptionalFramesPerSecond {
        if reasons.contains(.OutsideViewport) {
            return OptionalFramesPerSecond()
        }
        let throttled = isHalfSpeedThrottled(reasons)
        guard let nominal = Optional(fromCxx: nominalFramesPerSecond), nominal != FullSpeedFramesPerSecond else {
            // FIXME: handle ThrottlingReason::VisuallyIdle
            return OptionalFramesPerSecond(throttled ? HalfSpeedThrottlingFramesPerSecond : FullSpeedFramesPerSecond)
        }
        var framesPerSecond = preferFrameRatesNear60FPS ? nearestFullSpeed(nominal) : nominal
        if throttled {
            framesPerSecond /= FramesPerSecond(IntervalThrottlingFactor)
        }
        return OptionalFramesPerSecond(framesPerSecond)
    }

    /// The time between frames for the throttling `reasons` and the display's nominal rate.
    @cxx
    @implementation
    public static func preferredFrameInterval(
        _ reasons: ThrottlingReasons,
        _ nominalFramesPerSecond: OptionalFramesPerSecond,
        _ preferFrameRatesNear60FPS: Bool
    ) -> Seconds {
        if reasons.contains(.OutsideViewport) {
            return AggressiveThrottlingAnimationInterval
        }
        let throttled = isHalfSpeedThrottled(reasons)
        guard let nominal = Optional(fromCxx: nominalFramesPerSecond), nominal != FullSpeedFramesPerSecond else {
            // FIXME: handle ThrottlingReason::VisuallyIdle
            return throttled ? HalfSpeedThrottlingAnimationInterval : FullSpeedAnimationInterval
        }
        let framesPerSecond = preferFrameRatesNear60FPS ? nearestFullSpeed(nominal) : nominal
        let interval = 1.0 / Double(framesPerSecond)
        return Seconds(throttled ? interval * Double(IntervalThrottlingFactor) : interval)
    }

    private static let halfSpeedThrottlingReasons: ThrottlingReasons = {
        var reasons = ThrottlingReasons(.LowPowerMode)
        reasons.add(ThrottlingReasons(.NonInteractedCrossOriginFrame))
        reasons.add(ThrottlingReasons(.VisuallyIdle))
        reasons.add(ThrottlingReasons(.AggressiveThermalMitigation))
        return reasons
    }()

    private static func isHalfSpeedThrottled(_ reasons: ThrottlingReasons) -> Bool {
        reasons.containsAny(halfSpeedThrottlingReasons)
    }
}
