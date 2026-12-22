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

private import TestWebKitAPILibrary.SwiftLoggingBenchSupport
internal import os
internal import wtf

private typealias Support = SwiftLoggingBenchSupport

/// The Swift arms of the SwiftLoggingBench tests: each logs `count` times and returns `count`.
public final class SwiftLoggingBench {
    private static func logContext() -> WTF.LogContext {
        WTF.LogContext(
            logger: Support.benchLogger(),
            channel: Support.benchChannel(),
            className: Support.benchClassName(),
            identifier: Support.benchIdentifier()
        )
    }

    /// RELEASE_LOG_DEBUG, in the spelling for debug and info lines, which checks the os_log type first as the macro does.
    public static func releaseLogNotRecorded(_ count: UInt64) -> UInt64 {
        for index in 0..<count {
            Support.benchChannel().releaseLog(ifEnabled: .Debug)?.debug("value \(index)")
            Support.clobberMemory()
        }
        return count
    }

    /// LOG.
    public static func debugLogChannelOff(_ count: UInt64) -> UInt64 {
        for index in 0..<count {
            Support.benchChannel().debugLog.log("value \(index)")
            Support.clobberMemory()
        }
        return count
    }

    /// ALWAYS_LOG.
    public static func alwaysLoggerDisabled(_ count: UInt64) -> UInt64 {
        let log = logContext()
        for index in 0..<count {
            log.always("value \(index)")
            Support.clobberMemory()
        }
        return count
    }

    /// INFO_LOG.
    public static func infoBelowChannelLevel(_ count: UInt64) -> UInt64 {
        let log = logContext()
        for index in 0..<count {
            log.info("value \(index)")
            Support.clobberMemory()
        }
        return count
    }

    /// ALWAYS_LOG.
    public static func alwaysNoObserver(_ count: UInt64) -> UInt64 {
        let log = logContext()
        for index in 0..<count {
            log.always("value \(index)")
            Support.clobberMemory()
        }
        return count
    }

    /// ALWAYS_LOG.
    public static func alwaysWithObserver(_ count: UInt64) -> UInt64 {
        let log = logContext()
        for index in 0..<count {
            log.always("value \(index)")
            Support.clobberMemory()
        }
        return count
    }

    /// The call site through its C++ logging shim.
    public static func convertedSiteThroughShim(_ count: UInt64) -> UInt64 {
        let site = Support.convertedSite()
        for index in 0..<count {
            site.setPageIsVisibleThroughShim(index & 1 == 1)
            Support.clobberMemory()
        }
        return count
    }

    /// The call site through WTF.LogContext.
    public static func convertedSiteThroughLogContext(_ count: UInt64) -> UInt64 {
        let site = Support.convertedSite()
        for index in 0..<count {
            site.setPageIsVisible(index & 1 == 1)
            Support.clobberMemory()
        }
        return count
    }
}

extension SwiftLoggingBenchSupport.ConvertedSite {
    private func logContext(_ level: WTFLogLevel) -> WTF.LogContext? {
        guard willLogFromSwift(level) else {
            return nil
        }
        return WTF.LogContext(logger: loggerForSwift(), channel: logChannel(), className: logClassName(), identifier: logIdentifier())
    }

    private func alwaysLog(_ function: StaticString, _ values: @autoclosure () -> Swift.String = "") {
        guard willLogAlways() else {
            return
        }
        let identifier = Swift.String(m_configuration.logIdentifier, radix: 16, uppercase: true)
        let suffix = values()
        let message = "RemoteMediaPlayerProxy::\(function)(\(identifier))" + (suffix.isEmpty ? "" : " \(suffix)")
        logAlways(WTF.makeStringFromLatin1Characters(message.utf8.span))
    }

    fileprivate func setPageIsVisibleThroughShim(_ visible: Bool) {
        alwaysLog("setPageIsVisible", "\(visible)")
    }

    fileprivate func setPageIsVisible(_ visible: Bool) {
        logContext(.Always)?.always("\(visible)", function: "setPageIsVisible")
    }
}
