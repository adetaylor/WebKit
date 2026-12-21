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

public import WebCore_Private.Core.DisplayRefreshMonitor
public import WebCore_Private.Core.DisplayRefreshMonitorClient
public import WebCore_Private.Core.DisplayRefreshMonitorManager
public import WebCore_Private.Core.DisplayUpdate
internal import wtf

extension WebCore.DisplayRefreshMonitorManager {
    /// Removes `client` from the monitor of its display.
    @cxx
    @implementation
    public func unregisterClient(_ client: WebCore.DisplayRefreshMonitorClient) {
        if !client.hasDisplayID() {
            return
        }

        let monitor = monitorForDisplayID(client.displayID())
        withExtendedLifetime(monitor) {
            if let monitor = monitor.get() {
                _ = monitor.removeClient(client)
            }
        }
    }

    /// Tells the monitor of `client` that the client's preferred rate changed.
    @cxx
    @implementation
    public func clientPreferredFramesPerSecondChanged(_ client: WebCore.DisplayRefreshMonitorClient) {
        let monitor = monitorForClient(client)
        withExtendedLifetime(monitor) {
            monitor.get()?.clientPreferredFramesPerSecondChanged(client)
        }
    }

    /// Called when `monitor` has finished a refresh.
    @cxx
    @implementation
    public func displayMonitorDisplayDidRefresh(_ monitor: WebCore.DisplayRefreshMonitor) {
        // Maybe we should remove monitors that haven't been active for some time.
    }

    /// Moves `client` to the monitor of `displayID`, scheduling it again if it was scheduled.
    @cxx
    @implementation
    public func windowScreenDidChange(_ displayID: WebCore.PlatformDisplayID, _ client: WebCore.DisplayRefreshMonitorClient) {
        if client.hasDisplayID() && client.displayID() == displayID {
            return
        }

        unregisterClient(client)
        client.setDisplayID(displayID)
        if client.isScheduled() {
            _ = scheduleAnimation(client)
        }
    }

    /// Passes a tick of the display link to the monitor of `displayID`.
    @cxx
    @implementation
    public func displayDidRefresh(_ displayID: WebCore.PlatformDisplayID, _ displayUpdate: WebCore.DisplayUpdate) {
        let monitor = monitorForDisplayID(displayID)
        withExtendedLifetime(monitor) {
            monitor.get()?.displayLinkFired(displayUpdate)
        }
    }
}
