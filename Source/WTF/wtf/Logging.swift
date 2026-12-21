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

public import wtf.Assertions
public import wtf.Core.Logging
public import wtf.Core.text.TextStream
public import wtf.Core.text.WTFString

#if canImport(os)
public import os
#endif

/// Swift spellings of the WTF logging macros, which share their channels.
extension WTFLogChannel {
    #if !LOG_DISABLED
    /// The Swift spelling of LOG's logger for this channel.
    @_alwaysEmitIntoClient
    @inline(always)
    public var debugLog: PortableLogger {
        PortableLogger(channel: self, destination: state != .Off ? .log : .disabled)
    }

    /// The Swift spelling of LOG_WITH_STREAM, which writes `stream` only while the channel is on.
    @_alwaysEmitIntoClient
    @inline(always)
    public func debugLog(stream: (inout WTF.TextStream) -> Void) {
        guard state != .Off else {
            return
        }
        var textStream = WTF.TextStream.singleLine()
        stream(&textStream)
        WTF.logPreformatted(self, textStream.release())
    }
    #else
    /// The Swift spelling of LOG's logger, which does nothing where LOG is compiled out.
    @_alwaysEmitIntoClient
    @inline(always)
    public var debugLog: NullLogger {
        NullLogger()
    }

    /// The Swift spelling of LOG_WITH_STREAM, which does nothing where LOG is compiled out.
    @_alwaysEmitIntoClient
    @inline(always)
    public func debugLog(stream: (inout WTF.TextStream) -> Void) {}
    #endif

    #if RELEASE_LOG_DISABLED
    /// The Swift spelling of RELEASE_LOG's logger, which does nothing where RELEASE_LOG is compiled out.
    @_alwaysEmitIntoClient
    @inline(always)
    public var releaseLog: ReleaseLogDisabledLogger {
        ReleaseLogDisabledLogger()
    }

    /// `releaseLog`, which builds nothing where RELEASE_LOG is compiled out.
    @_alwaysEmitIntoClient
    @inline(always)
    public func releaseLog(ifEnabled type: WTF.ReleaseLogType) -> ReleaseLogDisabledLogger? {
        ReleaseLogDisabledLogger()
    }
    #elseif canImport(os)
    /// The Swift spelling of RELEASE_LOG's logger for this channel.
    @_alwaysEmitIntoClient
    public var releaseLog: os.Logger {
        os.Logger(WTF.osLog(self))
    }

    /// `releaseLog` if os_log takes lines of `type` on this channel, and nil otherwise, for the debug and info lines
    /// that are off by default: `channel.releaseLog(ifEnabled: .Debug)?.debug("...")` checks the type before it
    /// builds the os.Logger and the message, as RELEASE_LOG_DEBUG does, where `releaseLog.debug` builds both first.
    @_alwaysEmitIntoClient
    @inline(always)
    public func releaseLog(ifEnabled type: WTF.ReleaseLogType) -> os.Logger? {
        WTF.releaseLogEnabled(self, type) ? os.Logger(WTF.osLog(self)) : nil
    }
    #else
    /// The Swift spelling of RELEASE_LOG's logger for this channel.
    @_alwaysEmitIntoClient
    public var releaseLog: PortableLogger {
        PortableLogger(channel: self, destination: .releaseLog)
    }

    /// `releaseLog`, whose lines already check the channel before they build their message.
    @_alwaysEmitIntoClient
    @inline(always)
    public func releaseLog(ifEnabled type: WTF.ReleaseLogType) -> PortableLogger? {
        releaseLog
    }
    #endif

    #if RELEASE_LOG_DISABLED
    /// The logger type that `releaseLog` returns.
    public typealias ReleaseLogger = ReleaseLogDisabledLogger
    #elseif canImport(os)
    /// The logger type that `releaseLog` returns.
    public typealias ReleaseLogger = os.Logger
    #else
    /// The logger type that `releaseLog` returns.
    public typealias ReleaseLogger = PortableLogger
    #endif

    /// The Swift spelling of RELEASE_LOG_FAULT_WITH_PAYLOAD, which sends `payload` as the fault's payload.
    @_alwaysEmitIntoClient
    @inline(always)
    public func releaseLogFaultWithPayload(
        _ payload: @autoclosure () -> Swift.String,
        error: (ReleaseLogger) -> Void,
        file: Swift.String = #fileID,
        line: UInt32 = #line,
        function: Swift.String = #function
    ) {
        #if RELEASE_LOG_DISABLED
        releaseLog.fault("\(payload())", file: file, line: line, function: function)
        #elseif canImport(os)
        error(releaseLog)
        WTF.releaseLogFaultPayload(WTF.String(loggedText: payload()))
        #else
        releaseLog.fault("\(payload())")
        #endif
    }
}

extension WTF.String {
    @_alwaysEmitIntoClient
    @usableFromInline
    init(loggedText text: Swift.String) {
        if text.utf8.allSatisfy({ $0 < 0x80 }) {
            let characters = Array(text.utf8)
            self = WTF.makeStringFromLatin1Characters(characters.span)
        } else {
            let characters = Array(text.utf16)
            self = WTF.makeStringFromUTF16Characters(characters.span)
        }
    }
}

extension WTF {
    /// The Swift spelling of WTFLogAlways.
    @_alwaysEmitIntoClient
    @inline(always)
    public static func logAlways(_ message: PortableLogMessage) {
        WTF.logAlwaysPreformatted(WTF.String(loggedText: message.output))
    }

    /// The Swift spelling of WTFLogAlways("%s", message), which os_log redacts.
    @_alwaysEmitIntoClient
    @inline(always)
    public static func logAlwaysPrivately(_ message: PortableLogMessage) {
        WTF.logAlwaysPrivatelyPreformatted(WTF.String(loggedText: message.output))
    }

    /// The Swift spelling of LOG_ERROR.
    @_alwaysEmitIntoClient
    @inline(always)
    public static func logError(
        _ message: @autoclosure () -> PortableLogMessage,
        file: Swift.String = #fileID,
        line: UInt32 = #line,
        function: Swift.String = #function
    ) {
        #if ASSERT_ENABLED
        WTF.reportErrorPreformatted(
            WTF.String(loggedText: file),
            line,
            WTF.String(loggedText: function),
            WTF.String(loggedText: message().output)
        )
        #endif
    }
}

/// The subset of `os.OSLogPrivacy` available to portable code.
///
/// Ignored, since these backends do not redact.
@frozen
public struct PortableLogPrivacy {
    /// Creates a privacy setting.
    @_alwaysEmitIntoClient
    @inline(always)
    public init() {}

    /// Matches `os.OSLogPrivacy.public`.
    @_alwaysEmitIntoClient
    @inline(always)
    public static var `public`: Self { Self() }

    /// Matches `os.OSLogPrivacy.private`.
    @_alwaysEmitIntoClient
    @inline(always)
    public static var `private`: Self { Self() }

    /// Matches `os.OSLogPrivacy.sensitive`.
    @_alwaysEmitIntoClient
    @inline(always)
    public static var sensitive: Self { Self() }

    /// Matches `os.OSLogPrivacy.auto`.
    @_alwaysEmitIntoClient
    @inline(always)
    public static var auto: Self { Self() }
}

/// A log message that takes interpolations the way `os.OSLogMessage` does.
@frozen
public struct PortableLogMessage: ExpressibleByStringInterpolation {
    /// Collects the literal text and the interpolated values of a log message.
    @frozen
    public struct StringInterpolation: StringInterpolationProtocol {
        @usableFromInline
        var output = ""

        /// Creates an interpolation with room for the literal text.
        @_alwaysEmitIntoClient
        public init(literalCapacity: Int, interpolationCount: Int) {
            output.reserveCapacity(literalCapacity)
        }

        /// Appends literal text to the message.
        @_alwaysEmitIntoClient
        public mutating func appendLiteral(_ literal: Swift.String) {
            output += literal
        }

        #if hasFeature(Embedded)
        // Embedded Swift has no Swift.String(describing:) for an arbitrary value.
        /// Appends the description of a value to the message.
        @_alwaysEmitIntoClient
        public mutating func appendInterpolation<T: CustomStringConvertible>(
            _ value: @autoclosure () -> T,
            privacy: PortableLogPrivacy = .auto
        ) {
            output += value().description
        }
        #else
        /// Appends the description of a value to the message.
        @_alwaysEmitIntoClient
        public mutating func appendInterpolation<T>(_ value: @autoclosure () -> T, privacy: PortableLogPrivacy = .auto) {
            output += Swift.String(describing: value())
        }
        #endif
    }

    @usableFromInline
    let output: Swift.String

    /// Creates a message from a string literal.
    @_alwaysEmitIntoClient
    public init(stringLiteral value: Swift.String) {
        output = value
    }

    /// Creates a message from its interpolation.
    @_alwaysEmitIntoClient
    public init(stringInterpolation: StringInterpolation) {
        output = stringInterpolation.output
    }
}

/// What `debugLog` is where LOG is compiled out.
@frozen
public struct NullLogger {
    /// Creates a logger that does nothing.
    @_alwaysEmitIntoClient
    @inline(always)
    public init() {}

    /// Does nothing.
    @_alwaysEmitIntoClient
    @inline(always)
    public func log(_ message: @autoclosure () -> PortableLogMessage) {}

    /// Does nothing.
    @_alwaysEmitIntoClient
    @inline(always)
    public func notice(_ message: @autoclosure () -> PortableLogMessage) {}

    /// Does nothing.
    @_alwaysEmitIntoClient
    @inline(always)
    public func info(_ message: @autoclosure () -> PortableLogMessage) {}

    /// Does nothing.
    @_alwaysEmitIntoClient
    @inline(always)
    public func debug(_ message: @autoclosure () -> PortableLogMessage) {}

    /// Does nothing.
    @_alwaysEmitIntoClient
    @inline(always)
    public func error(_ message: @autoclosure () -> PortableLogMessage) {}

    /// Does nothing.
    @_alwaysEmitIntoClient
    @inline(always)
    public func fault(_ message: @autoclosure () -> PortableLogMessage) {}
}

#if RELEASE_LOG_DISABLED

/// What `releaseLog` is where RELEASE_LOG is compiled out.
@frozen
public struct ReleaseLogDisabledLogger {
    /// Creates a logger that does nothing.
    @_alwaysEmitIntoClient
    @inline(always)
    public init() {}

    /// Does nothing.
    @_alwaysEmitIntoClient
    @inline(always)
    public func log(_ message: @autoclosure () -> PortableLogMessage) {}

    /// Does nothing.
    @_alwaysEmitIntoClient
    @inline(always)
    public func notice(_ message: @autoclosure () -> PortableLogMessage) {}

    /// Does nothing.
    @_alwaysEmitIntoClient
    @inline(always)
    public func info(_ message: @autoclosure () -> PortableLogMessage) {}

    /// Does nothing.
    @_alwaysEmitIntoClient
    @inline(always)
    public func debug(_ message: @autoclosure () -> PortableLogMessage) {}

    /// Reports the message as an error where assertions are enabled.
    @_alwaysEmitIntoClient
    @inline(always)
    public func error(
        _ message: @autoclosure () -> PortableLogMessage,
        file: Swift.String = #fileID,
        line: UInt32 = #line,
        function: Swift.String = #function
    ) {
        #if ASSERT_ENABLED
        WTF.reportErrorPreformatted(
            WTF.String(loggedText: file),
            line,
            WTF.String(loggedText: function),
            WTF.String(loggedText: message().output)
        )
        #endif
    }

    /// Reports the message as an error where assertions are enabled.
    @_alwaysEmitIntoClient
    @inline(always)
    public func fault(
        _ message: @autoclosure () -> PortableLogMessage,
        file: Swift.String = #fileID,
        line: UInt32 = #line,
        function: Swift.String = #function
    ) {
        error(message(), file: file, line: line, function: function)
    }
}

#endif // RELEASE_LOG_DISABLED

#if !LOG_DISABLED || (!canImport(os) && !RELEASE_LOG_DISABLED)

/// Stands in for `os.Logger` where os_log is not available.
@frozen
public struct PortableLogger {
    @frozen
    @usableFromInline
    enum Destination {
        case disabled
        case log
        #if !canImport(os) && !RELEASE_LOG_DISABLED
        case releaseLog
        #endif
    }

    @usableFromInline
    let channel: WTFLogChannel
    @usableFromInline
    let destination: Destination

    @_alwaysEmitIntoClient
    @usableFromInline
    init(channel: WTFLogChannel, destination: Destination) {
        self.channel = channel
        self.destination = destination
    }

    /// Logs the message at the default level.
    @_alwaysEmitIntoClient
    @inline(always)
    public func log(
        _ message: @autoclosure () -> PortableLogMessage,
        file: Swift.String = #fileID,
        line: UInt32 = #line,
        function: Swift.String = #function
    ) {
        send(.Default, message, file, line, function)
    }

    /// Logs the message at the default level.
    @_alwaysEmitIntoClient
    @inline(always)
    public func notice(
        _ message: @autoclosure () -> PortableLogMessage,
        file: Swift.String = #fileID,
        line: UInt32 = #line,
        function: Swift.String = #function
    ) {
        send(.Default, message, file, line, function)
    }

    /// Logs the message at the info level.
    @_alwaysEmitIntoClient
    @inline(always)
    public func info(
        _ message: @autoclosure () -> PortableLogMessage,
        file: Swift.String = #fileID,
        line: UInt32 = #line,
        function: Swift.String = #function
    ) {
        send(.Info, message, file, line, function)
    }

    /// Logs the message at the debug level.
    @_alwaysEmitIntoClient
    @inline(always)
    public func debug(
        _ message: @autoclosure () -> PortableLogMessage,
        file: Swift.String = #fileID,
        line: UInt32 = #line,
        function: Swift.String = #function
    ) {
        send(.Debug, message, file, line, function)
    }

    /// Logs the message at the error level.
    @_alwaysEmitIntoClient
    @inline(always)
    public func error(
        _ message: @autoclosure () -> PortableLogMessage,
        file: Swift.String = #fileID,
        line: UInt32 = #line,
        function: Swift.String = #function
    ) {
        send(.Error, message, file, line, function)
    }

    /// Logs the message at the fault level.
    @_alwaysEmitIntoClient
    @inline(always)
    public func fault(
        _ message: @autoclosure () -> PortableLogMessage,
        file: Swift.String = #fileID,
        line: UInt32 = #line,
        function: Swift.String = #function
    ) {
        send(.Fault, message, file, line, function)
    }

    @_alwaysEmitIntoClient
    @usableFromInline
    func send(
        _ type: WTF.ReleaseLogType,
        _ message: () -> PortableLogMessage,
        _ file: Swift.String,
        _ line: UInt32,
        _ function: Swift.String
    ) {
        guard channel.state != .Off else {
            return
        }
        switch destination {
        case .disabled:
            return
        case .log:
            WTF.logPreformatted(channel, WTF.String(loggedText: message().output))
        #if !canImport(os) && !RELEASE_LOG_DISABLED
        case .releaseLog:
            WTF.releaseLogPreformatted(
                channel,
                type,
                WTF.String(loggedText: file),
                line,
                WTF.String(loggedText: function),
                WTF.String(loggedText: message().output)
            )
        #endif
        }
    }
}

#endif // !LOG_DISABLED || (!canImport(os) && !RELEASE_LOG_DISABLED)
