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
public import WebCore_Private.Core.DisplayRefreshMonitor
public import WebCore_Private.Core.DisplayRefreshMonitorClient
public import WebCore_Private.Core.DisplayUpdate
internal import WebCore_Private.Core.Logging
internal import os
internal import wtf
internal import wtf.Core.MainThread

private let logger = Logger(subsystem: "com.apple.WebKit", category: "DisplayLink")

// LOG_WITH_STREAM(DisplayLink, ...): writeMessage runs only while the channel is on.
private func logDisplayLink(_ writeMessage: (inout WTF.TextStream) -> Void) {
    #if !LOG_DISABLED
    guard WebCore.LogChannel.DisplayLink().state != .Off else {
        return
    }
    var stream = WTF.TextStream(.SingleLine)
    writeMessage(&stream)
    WTF.logPreformatted(WebCore.LogChannel.DisplayLink(), stream.release())
    #endif
}

extension WebCore.DisplayRefreshMonitor {
    // Swift cannot import WTF::Lock, so the monitor's lock is taken through its two Swift-facing members, which this pairs.
    // They are protected, which Swift gives only the class's own members.
    private func withMonitorLock<R>(_ body: () -> R) -> R {
        unsafe lockForSwift() // U7: taken here and released by the defer below, the only two uses
        defer { unsafe unlockForSwift() } // U7: releases the lock this body took
        return body()
    }

    /// Stops the notification mechanism and marks the monitor as not scheduled.
    @cxx
    @implementation
    public func stop() {
        stopNotificationMechanism()
        withMonitorLock {
            unsafe setIsScheduled(false) // U5(m_lock): held by withMonitorLock in this body
        }
    }

    /// Unregisters `client`, also from a notification in progress, and returns whether it was registered.
    @cxx
    @implementation
    public func removeClient(_ client: WebCore.DisplayRefreshMonitorClient) -> Bool {
        let removed = eraseClient(client)
        if removed {
            computeMaxPreferredFramesPerSecond()
        }
        return removed
    }

    /// Recomputes the highest rate the clients ask for and passes a change on to the platform.
    @cxx
    @implementation
    public func computeMaxPreferredFramesPerSecond() {
        let maxFramesPerSecond = maximumClientPreferredFramesPerSecond()
        logDisplayLink { stream in
            stream.appendUTF8("[Web] DisplayRefreshMonitor ".utf8.span)
            writeAddress(&stream)
            stream.appendUTF8(" computeMaxPreferredFramesPerSecond - displayID ".utf8.span)
            stream.append(displayID())
            stream.appendUTF8(" adjusting max fps to ".utf8.span)
            stream.append(maxFramesPerSecond)
        }
        if Optional(fromCxx: maxFramesPerSecond) != Optional(fromCxx: m_maxClientPreferredFramesPerSecond) {
            m_maxClientPreferredFramesPerSecond = maxFramesPerSecond
            if let framesPerSecond = Optional(fromCxx: maxFramesPerSecond) {
                adjustPreferredFramesPerSecond(framesPerSecond)
            }
        }
    }

    /// Called when a client changed the rate it asks for.
    @cxx
    @implementation
    public func clientPreferredFramesPerSecondChanged(_ client: WebCore.DisplayRefreshMonitorClient) {
        computeMaxPreferredFramesPerSecond()
    }

    /// Handles a tick of the display link, possibly off the main thread, and dispatches the refresh to the clients.
    @cxx
    @implementation
    public func displayLinkFired(_ displayUpdate: WebCore.DisplayUpdate) {
        let proceed = withMonitorLock {
            // This may be off the main thread.
            if unsafe !isPreviousFrameDone() { // U5(m_lock): held by withMonitorLock in this body
                logger.log("[Web] DisplayRefreshMonitor::displayLinkFired for display \(self.displayID()) - previous frame is not complete")
                return false
            }
            logDisplayLink { stream in
                stream.appendUTF8("[Web] DisplayRefreshMonitor::displayLinkFired for display ".utf8.span)
                stream.append(self.displayID())
                stream.appendUTF8(" - scheduled ".utf8.span)
                stream.append(unsafe self.isScheduled()) // U5(m_lock): held by withMonitorLock in this body
                stream.appendUTF8(" unscheduledFireCount ".utf8.span)
                stream.append(self.m_unscheduledFireCount)
                stream.appendUTF8(" of ".utf8.span)
                stream.append(self.m_maxUnscheduledFireCount)
            }
            if unsafe firedAndReachedMaxUnscheduledFireCount() { // U5(m_lock): held by withMonitorLock in this body
                stopNotificationMechanism()
                return false
            }
            unsafe setIsScheduled(false) // U5(m_lock): held by withMonitorLock in this body
            unsafe setIsPreviousFrameDone(false) // U5(m_lock): held by withMonitorLock in this body
            return true
        }
        if proceed {
            self.dispatchDisplayDidRefresh(displayUpdate)
        }
    }

    /// Runs the refresh on the main thread.
    @cxx
    @implementation
    public func dispatchDisplayDidRefresh(_ displayUpdate: WebCore.DisplayUpdate) {
        precondition(WTF.isMainThread())
        displayDidRefresh(displayUpdate)
    }
}
