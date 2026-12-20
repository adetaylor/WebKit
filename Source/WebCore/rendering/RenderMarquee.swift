// Copyright (C) 2006, 2007, 2008 Apple Inc. All rights reserved.
// Copyright (C) 2009 Torch Mobile Inc. All rights reserved. (http://www.torchmobile.com/)
//
// Portions are Copyright (C) 1998 Netscape Communications Corporation.
//
// Other contributors:
//   Robert O'Callahan <roc+@cs.cmu.edu>
//   David Baron <dbaron@fas.harvard.edu>
//   Christian Biesinger <cbiesinger@web.de>
//   Randall Jesup <rjesup@wgate.com>
//   Roland Mainz <roland.mainz@informatik.med.uni-giessen.de>
//   Josh Soref <timeless@mac.com>
//   Boris Zbarsky <bzbarsky@mit.edu>
//
// This library is free software; you can redistribute it and/or
// modify it under the terms of the GNU Lesser General Public
// License as published by the Free Software Foundation; either
// version 2.1 of the License, or (at your option) any later version.
//
// This library is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
// Lesser General Public License for more details.
//
// You should have received a copy of the GNU Lesser General Public
// License along with this library; if not, write to the Free Software
// Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA  02110-1301  USA
//
// Alternatively, the contents of this file may be used under the terms
// of either the Mozilla Public License Version 1.1, found at
// http://www.mozilla.org/MPL/ (the "MPL") or the GNU General Public
// License Version 2.0, found at http://www.fsf.org/copyleft/gpl.html
// (the "GPL"), in which case the provisions of the MPL or the GPL are
// applicable instead of those above.  If you wish to allow use of your
// version of this file only under the terms of one of those two
// licenses (the MPL or the GPL) and not to allow others to use your
// version of this file under the LGPL, indicate your decision by
// deletingthe provisions above and replace them with the notice and
// other provisions required by the MPL or the GPL, as the case may be.
// If you do not delete the provisions above, a recipient may use your
// version of this file under any of the LGPL, the MPL or the GPL.

internal import WebCore_Private

private func reverseMarqueeDirection(_ direction: WebCore.MarqueeDirection) -> WebCore.MarqueeDirection {
    switch direction {
    case .Auto:
        return .Auto
    case .Left:
        return .Right
    case .Right:
        return .Left
    case .Up:
        return .Down
    case .Down:
        return .Up
    case .Backward:
        return .Forward
    case .Forward:
        return .Backward
    @unknown default:
        return .Auto
    }
}

extension WebCore.RenderMarquee {
    /// Returns the resolved scroll direction for this marquee.
    @cxx
    @implementation
    public func direction() -> WebCore.MarqueeDirection {
        // FIXME: Support the CSS3 "auto" value for determining the direction of the marquee.
        // For now just map MarqueeDirection::Auto to MarqueeDirection::Backward
        guard let layer = layerIfAlive() else {
            return .Auto
        }
        let renderer = layer.renderer()
        var result = styleMarqueeDirection()
        let writingMode = renderer.writingMode()
        if result == .Auto {
            result = .Backward
        }
        if result == .Forward {
            result = writingMode.isBidiLTR() ? .Right : .Left
        }
        if result == .Backward {
            result = writingMode.isBidiLTR() ? .Left : .Right
        }

        // Now we have the real direction.  Next we check to see if the increment is negative.
        // If so, then we reverse the direction.
        // FIXME: This will fail for `increment` that uses `calc()`, though this can currently never happen due to the property being internal
        if isMarqueeIncrementNegative() {
            result = reverseMarqueeDirection(result)
        }

        return result
    }

    /// Returns whether this marquee scrolls horizontally.
    @cxx
    @implementation
    public func isHorizontal() -> Bool {
        if didBeginCheckedPtrDeletion() {
            return false
        }
        let dir = direction()
        return dir == .Left || dir == .Right
    }

    /// Computes the start or end scroll offset for the given direction.
    @cxx
    @implementation
    public func computePosition(_ dir: WebCore.MarqueeDirection, _ stopAtContentEdge: Bool) -> Int32 {
        guard let layer = layerIfAlive(), let box = layer.renderBox() else {
            return 0
        }
        if isHorizontal() {
            let ltr = box.writingMode().deprecatedIsLeftToRightDirection()
            let paddingBoxWidth = box.paddingBoxWidth()
            var contentWidth =
                ltr
                ? box.maxContentLogicalWidthContribution()
                : box.minContentLogicalWidthContribution()
            if ltr {
                contentWidth = contentWidth + (box.paddingRight() - box.borderLeft())
            } else {
                contentWidth = box.borderBoxWidth() - contentWidth
                contentWidth = contentWidth + (box.paddingLeft() - box.borderRight())
            }
            if dir == .Right {
                if stopAtContentEdge {
                    let delta = ltr ? (contentWidth - paddingBoxWidth) : (paddingBoxWidth - contentWidth)
                    return delta.rawValue() > 0 ? delta.toInt() : 0
                }
                return (ltr ? contentWidth : paddingBoxWidth).toInt()
            }

            if stopAtContentEdge {
                let delta = ltr ? (contentWidth - paddingBoxWidth) : (paddingBoxWidth - contentWidth)
                return delta.rawValue() < 0 ? delta.toInt() : 0
            }
            return (WebCore.LayoutUnit() - (ltr ? paddingBoxWidth : contentWidth)).toInt()
        }

        // Vertical
        let contentHeight = Int((box.layoutOverflowRect().maxY() - box.borderTop() + box.paddingBottom()).toInt())
        let paddingBoxHeight = Int(WebCore.roundToInt(box.paddingBoxHeight()))
        if dir == .Up {
            if stopAtContentEdge {
                return Int32(clamping: min(contentHeight - paddingBoxHeight, 0))
            }
            return Int32(clamping: -paddingBoxHeight)
        }

        if stopAtContentEdge {
            return Int32(clamping: max(contentHeight - paddingBoxHeight, 0))
        }
        return Int32(clamping: contentHeight)
    }

    /// Starts or resumes the marquee scroll timer.
    @cxx
    @implementation
    public func start() {
        guard let layer = layerIfAlive() else {
            return
        }
        if isTimerActive() || isMarqueeIncrementZero() {
            return
        }

        guard let scrollableArea = layer.scrollableAreaForSwift() else {
            return
        }
        let details = WebCore.ScrollPositionChangeOptions.createProgrammaticUnclamped()
        if !suspendedForSwift() && !stoppedForSwift() {
            let startPos = startForSwift()
            if isHorizontal() {
                _ = scrollableArea.scrollToOffset(WebCore.ScrollOffset(startPos, 0), details)
            } else {
                _ = scrollableArea.scrollToOffset(WebCore.ScrollOffset(0, startPos), details)
            }
            if didBeginCheckedPtrDeletion() {
                return
            }
        } else {
            setSuspendedForSwift(false)
            setStoppedForSwift(false)
        }

        startTimerRepeatingMilliseconds(speed())
    }

    /// Suspends the marquee scroll timer.
    @cxx
    @implementation
    public func suspend() {
        if didBeginCheckedPtrDeletion() {
            return
        }
        stopTimer()
        setSuspendedForSwift(true)
    }

    /// Stops the marquee scroll timer.
    @cxx
    @implementation
    public func stop() {
        if didBeginCheckedPtrDeletion() {
            return
        }
        stopTimer()
        setStoppedForSwift(true)
    }

    /// Recomputes start and end scroll bounds and starts the marquee if active.
    @cxx
    @implementation
    public func updateMarqueePosition() {
        guard layerIfAlive() != nil else {
            return
        }
        let totalLoops = totalLoopsForSwift()
        let activate = totalLoops <= 0 || currentLoopForSwift() < totalLoops
        if activate {
            let behavior = styleMarqueeBehavior()
            setStartForSwift(computePosition(direction(), behavior == .Alternate))
            setEnd(
                computePosition(
                    reverseMarqueeDirection(direction()),
                    behavior == .Alternate || behavior == .Slide
                )
            )
            if !stoppedForSwift() {
                start()
            }
        }
    }

    /// Updates marquee parameters from the current renderer style.
    @cxx
    @implementation
    public func updateMarqueeStyle() {
        guard let layer = layerIfAlive() else {
            return
        }
        let renderer = layer.renderer()
        let newDirection = styleMarqueeDirection()
        let newTotalLoops = marqueeRepetitionLoops()

        let oldTotalLoops = totalLoopsForSwift()
        if directionFieldForSwift() != newDirection
            || (oldTotalLoops != newTotalLoops && currentLoopForSwift() >= oldTotalLoops)
        {
            // When direction changes or our loopCount is a smaller number than our current loop, reset our loop.
            setCurrentLoopForSwift(0)
        }

        setDirectionFieldForSwift(newDirection)
        setTotalLoopsForSwift(newTotalLoops)

        if renderer.isHTMLMarquee() {
            // Hack for WinIE.  In WinIE, a value of 0 or lower for the loop count for SLIDE means to only do
            // one loop.
            if totalLoopsForSwift() <= 0 && styleMarqueeBehavior() == .Slide {
                setTotalLoopsForSwift(1)
            }
        }

        let currentMarqueeSpeed = marqueeSpeed()
        if speed() != currentMarqueeSpeed {
            setSpeedForSwift(currentMarqueeSpeed)
            if isTimerActive() {
                startTimerRepeatingMilliseconds(speed())
            }
        }

        // Check the loop count to see if we should now stop.
        let totalLoops = totalLoopsForSwift()
        let activate = totalLoops <= 0 || currentLoopForSwift() < totalLoops
        if activate && !isTimerActive() {
            renderer.setNeedsLayout()
        } else if !activate && isTimerActive() {
            stopTimer()
        }
    }

    /// Advances the marquee scroll offset on each timer tick.
    @cxx
    @implementation
    public func timerFired() {
        guard let layer = layerIfAlive() else {
            return
        }
        let renderer = layer.renderer()
        if renderer.view().needsLayout() {
            return
        }

        guard let scrollableArea = layer.scrollableAreaForSwift() else {
            return
        }

        let startPos = startForSwift()
        if resetForSwift() {
            setResetForSwift(false)
            if isHorizontal() {
                scrollableArea.scrollToXOffset(startPos)
            } else {
                scrollableArea.scrollToYOffset(startPos)
            }
            return
        }

        let behavior = styleMarqueeBehavior()
        guard let renderBox = layer.renderBox() else {
            return
        }
        let horizontal = isHorizontal()

        let endPos = endForSwift()
        var endPoint = Int(endPos)
        var range = Int(endPos) - Int(startPos)
        let newPos: Int32
        if range == 0 {
            newPos = endPos
        } else {
            let dir = direction()
            var addIncrement = dir == .Up || dir == .Left
            let isReversed = behavior == .Alternate && currentLoopForSwift() % 2 != 0
            if isReversed {
                // We're going in the reverse direction.
                endPoint = Int(startPos)
                range = -range
                addIncrement = !addIncrement
            }
            let positive = range > 0
            let clientSize =
                horizontal
                ? WebCore.roundToInt(renderBox.paddingBoxWidth())
                : WebCore.roundToInt(renderBox.paddingBoxHeight())
            let increment = Int(evaluateMarqueeIncrement(clientSize))
            let currentPos = Int(horizontal ? scrollableArea.scrollOffset().x() : scrollableArea.scrollOffset().y())
            let stepped = currentPos + (addIncrement ? increment : -increment)
            let clamped = positive ? min(stepped, endPoint) : max(stepped, endPoint)
            newPos = Int32(clamping: clamped)
        }

        if Int(newPos) == endPoint {
            let nextLoop = Int32(clamping: Int(currentLoopForSwift()) + 1)
            setCurrentLoopForSwift(nextLoop)
            let totalLoops = totalLoopsForSwift()
            if totalLoops > 0 && nextLoop >= totalLoops {
                stopTimer()
            } else if behavior != .Alternate {
                setResetForSwift(true)
            }
        }

        if horizontal {
            scrollableArea.scrollToXOffset(newPos)
        } else {
            scrollableArea.scrollToYOffset(newPos)
        }
    }
}
