// Copyright (C) 2012-2022 Apple Inc. All rights reserved.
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

// The members of AuxiliaryProcessProxy that are Swift. The class's SWIFT_PRIVATE_FILEID names this file, so its protected
// and private members are visible here and nowhere else in Swift.

#if WTF_PLATFORM_COCOA
import Foundation
#endif
import WebKit_Internal

extension WebKit.AuxiliaryProcessProxy {
    @cxx
    @implementation
    func stateString() -> WTF.String {
        switch state() {
        case .Launching:
            WTF.String(fromUTF8: "Launching")
        case .Running:
            WTF.String(fromUTF8: "Running")
        case .Terminated:
            WTF.String(fromUTF8: "Terminated")
        @unknown default:
            fatalError()
        }
    }

    @cxx
    @implementation
    func wasTerminated() -> Bool {
        switch state() {
        case .Launching:
            return false
        case .Terminated:
            return true
        case .Running:
            break
        @unknown default:
            fatalError()
        }

        let pid = processID()
        if pid == 0 {
            return true
        }

        #if WTF_PLATFORM_COCOA
        // Use kill() with a signal of 0 to make sure there is indeed still a process with the given PID.
        // This is needed because it sometimes takes a little bit of time for us to get notified that a process
        // was terminated.
        return kill(pid, 0) != 0 && errno == ESRCH
        #else
        return false
        #endif
    }

    @cxx
    @implementation
    func stopResponsivenessTimer() {
        // Safety: the timer is the proxy's own member, live while the proxy is.
        unsafe responsivenessTimer().stop()
    }

    @cxx
    @implementation
    func mayBecomeUnresponsive() -> Bool {
        // Safety: the debug check and the throttler are the proxy's own members, live while the proxy is.
        unsafe !(platformIsBeingDebugged() || throttler().isSuspended())
    }

    @cxx
    @implementation
    func requestRemoteProcessTermination() {
        // No invalid message name. Swift does not import the std::nullopt default argument.
        terminate(.init())
    }

    @cxx
    @implementation
    func connectionWillOpen(_ connection: IPC.Connection) {
    }
}
