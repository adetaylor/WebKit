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

#if compiler(>=6.4)

import CxxStdlib
import Testing
import wtf
import TestWTFLibrary
import TestWTFLibrary.SwiftLoggingTestbed

private typealias Cxx = SwiftLoggingTestbed

private final class LogSite {
    private let log: WTF.LogContext

    init(identifier: UInt64) {
        log = WTF.LogContext(logger: Cxx.testLogger(), channel: Cxx.testChannel(), className: "LogSite", identifier: identifier)
        log.always("created")
    }

    deinit {
        log.always("destroyed")
    }

    func logLevels() {
        log.always("always \(Int32(0))")
        log.error("error \(Int32(1))")
        log.warning("warning \(Int32(2))")
        log.info("info \(Int32(3))")
        log.debug("debug \(Int32(4))")
    }

    func logKinds() {
        log.always("bool \(true) \(false)")
        log.always("int \(Int32(-42)) unsigned \(UInt32(42)) short \(Int16(-7)) unsigned short \(UInt16.max)")
        log.always("long \(Int.min) unsigned long \(UInt.max)")
        log.always("long long \(Int64.min) unsigned long long \(UInt64.max)")
        log.always("enum \(WTFLogLevel.Info)")
        log.always("string \(Cxx.wtfStringArgument()) literal \("ascii" as Swift.StaticString)")
        log.always("media time \(Cxx.mediaTimeArgument())")
        log.always("optional \(Int32?(5)) \(Int32?.none) \(Bool?(true)) \(Double?(2.5))")
        log.always("optional string \(WTF.String?(Cxx.wtfStringArgument())) \(WTF.String?.none)")
        log.always("optional media time \(WTF.MediaTime?(Cxx.mediaTimeArgument())) \(WTF.MediaTime?.none)")
        log.always("\(Cxx.mediaTimeArgument())")
    }

    func logNumbers() {
        let doubles: [Double] = [
            0, -0.0, 1, -1, 0.5, 100, 123456.789, 0.1, 1.0 / 3.0, 9_007_199_254_740_992, 1e20, 1e21, 1.5e21, -1e21,
            123e25, 1e-6, 1.5e-6, 1e-7, 1.5e-7, -1e-7, 0.000123, .greatestFiniteMagnitude,
            .leastNormalMagnitude, .leastNonzeroMagnitude,
            .nan, .infinity, -.infinity,
        ]
        for value in doubles {
            log.always("double \(value)")
        }

        let floats: [Float] = [
            0, -0.0, 1, 0.1, 1.5, 16_777_216, 1e21, 1e-7, 3.4028235e38, .leastNonzeroMagnitude,
            .nan, -.infinity,
        ]
        for value in floats {
            log.always("float \(value)")
        }
    }

    func seek(to time: Double) {
        log.always("to \(time)")
    }

    func runLambda() {
        let lambda = {
            self.log.always("in lambda", function: "operator()")
        }
        lambda()
    }

    func logStrings() {
        log.always("null \(Cxx.nullStringArgument()) empty \(Cxx.emptyStringArgument())")
        log.always("optional null \(WTF.String?(Cxx.nullStringArgument()))")
        log.always("surrogates \(Cxx.loneSurrogateArgument())")
        log.always("embedded null \(Cxx.embeddedNullArgument()) after")
    }

    func logHuge() {
        log.always("huge \(Cxx.hugeStringArgument()) end")
    }

    func logModes() {
        log.always("mode \(Cxx.TestMode.Idle) \(Cxx.TestMode.Playing) \(Cxx.TestMode?(.Playing))")
    }

    subscript(index: Int32) -> Int32 {
        log.always("subscript \(index)")
        return index
    }

    static func += (site: LogSite, value: Int32) {
        site.log.always("plus \(value)")
    }
}

private final class NamedSite {
    private let log: WTF.LogContext

    init(identifier: UInt64, className: WTF.ASCIILiteral) {
        log = WTF.LogContext(
            logger: Cxx.testLogger(),
            channel: Cxx.testChannel(),
            className: className,
            typeName: "NamedSite",
            identifier: identifier
        )
        log.always("created")
    }

    deinit {
        log.always("destroyed")
    }

    func rename() {
        log.always("renamed")
    }
}

extension WTF.LogMessage.StringInterpolation {
    fileprivate mutating func appendInterpolation(_ mode: Cxx.TestMode) {
        appendInterpolation(Cxx.modeName(mode))
    }

    fileprivate mutating func appendInterpolation(_ mode: Cxx.TestMode?) {
        appendInterpolation(mode.map { WTF.LogMessage.Argument(Cxx.modeName($0)) })
    }
}

private func transcript(withMessageHandler: Bool, _ body: () -> Void) -> Swift.String {
    Cxx.startRecording(withMessageHandler)
    body()
    return Swift.String(Cxx.stopRecording())
}

private func transcripts(withMessageHandler: Bool, cxx: () -> Void, swift: () -> Void) -> (cxx: Swift.String, swift: Swift.String) {
    (transcript(withMessageHandler: withMessageHandler, cxx), transcript(withMessageHandler: withMessageHandler, swift))
}

private func resetLogging() {
    Cxx.setTestChannel(.On, .Debug)
    Cxx.setTestLoggerEnabled(true)
}

@Suite(.serialized)
struct SwiftLoggingTests {
    @Test
    func constructorAndDestructorNamesMatch() {
        resetLogging()
        for withMessageHandler in [false, true] {
            let result = transcripts(withMessageHandler: withMessageHandler) {
                Cxx.logLifetime(0x1A2B)
            } swift: {
                _ = LogSite(identifier: 0x1A2B)
            }
            #expect(result.cxx.contains("oslog 0 LogSite::LogSite(1A2B) created\n"))
            #expect(result.cxx.contains("oslog 0 LogSite::~LogSite(1A2B) destroyed\n"))
            #expect(result.swift == result.cxx)
        }
    }

    @Test
    func everyLevelMatchesAtEveryChannelLevel() {
        defer {
            resetLogging()
        }

        let channelLevels: [WTFLogLevel] = [.Always, .Error, .Warning, .Info, .Debug]
        for withMessageHandler in [false, true] {
            for state in [WTFLogChannelState.On, .Off] {
                for level in channelLevels {
                    Cxx.setTestChannel(state, level)
                    let result = transcripts(withMessageHandler: withMessageHandler) {
                        Cxx.logLevels(42)
                    } swift: {
                        LogSite(identifier: 42).logLevels()
                    }
                    #expect(result.cxx.contains("oslog 0 LogSite::logLevels(2A) always 0\n"))
                    #expect(result.cxx.contains("oslog 0 LogSite::logLevels(2A) error 1\n"))
                    #expect(result.swift == result.cxx, "state \(state) level \(level) message handler \(withMessageHandler)")
                }
            }
        }

        Cxx.setTestChannel(.On, .Info)
        let atInfo = transcript(withMessageHandler: false) {
            Cxx.logLevels(42)
        }
        #expect(atInfo.contains("LogSite::logLevels(2A) info 3\n"))
        #expect(!atInfo.contains("debug 4"))
    }

    @Test
    func disabledLoggerDropsTheSameLines() {
        defer {
            resetLogging()
        }

        Cxx.setTestLoggerEnabled(false)
        for withMessageHandler in [false, true] {
            let result = transcripts(withMessageHandler: withMessageHandler) {
                Cxx.logLevels(7)
            } swift: {
                LogSite(identifier: 7).logLevels()
            }
            #expect(!result.cxx.contains("oslog"))
            #expect(!result.cxx.contains("observer"))
            #expect(result.swift == result.cxx)
        }
        #expect(transcript(withMessageHandler: false) { Cxx.logLevels(7) }.isEmpty)
    }

    @Test
    func everyArgumentKindMatches() {
        resetLogging()
        for withMessageHandler in [false, true] {
            let result = transcripts(withMessageHandler: withMessageHandler) {
                Cxx.logKinds(0xBEEF)
            } swift: {
                LogSite(identifier: 0xBEEF).logKinds()
            }
            let identifier = "observer 0 [string:LogSite::logKinds(BEEF) ] "
            let mediaTime = "[json:{\"value\":0.3333333333333333,\"numerator\":1,\"denominator\":3,\"flags\":1}]\n"
            #expect(result.cxx.contains(identifier + "[string:bool ] [string:true] [string: ] [string:false]\n"))
            #expect(result.cxx.contains("[string:media time ] " + mediaTime))
            #expect(result.cxx.contains("[string:optional ] [string:5] [string: ] [string:nullopt]"))
            #expect(withMessageHandler == result.cxx.contains("handler 0 [string:LogSite::logKinds(BEEF) ] [string:bool ]"))
            #expect(result.swift == result.cxx)
        }
    }

    @Test
    func numbersMatchAtTheirEdges() {
        resetLogging()
        let result = transcripts(withMessageHandler: false) {
            Cxx.logNumbers(1)
        } swift: {
            LogSite(identifier: 1).logNumbers()
        }
        let edges = [
            "double 0\n", "double 1e+21\n", "double 1e-7\n", "double 100000000000000000000\n", "double NaN\n",
            "double -Infinity\n",
        ]
        for text in edges {
            #expect(result.cxx.contains("LogSite::logNumbers(1) \(text)"))
        }
        #expect(result.swift == result.cxx)
    }

    @Test
    func argumentLabelsAndClosuresNameTheirFunction() {
        resetLogging()
        let seek = transcripts(withMessageHandler: false) {
            Cxx.logSeek(3, 1.5)
        } swift: {
            LogSite(identifier: 3).seek(to: 1.5)
        }
        #expect(seek.cxx.contains("oslog 0 LogSite::seek(3) to 1.5\n"))
        #expect(seek.swift == seek.cxx)

        let lambda = transcripts(withMessageHandler: false) {
            Cxx.logLambda(4)
        } swift: {
            LogSite(identifier: 4).runLambda()
        }
        #expect(lambda.cxx.contains("oslog 0 LogSite::operator()(4) in lambda\n"))
        #expect(lambda.swift == lambda.cxx)
    }

    @Test
    func stringEdgesMatch() {
        resetLogging()
        for withMessageHandler in [false, true] {
            let result = transcripts(withMessageHandler: withMessageHandler) {
                Cxx.logStrings(8)
            } swift: {
                LogSite(identifier: 8).logStrings()
            }
            #expect(result.cxx.contains("[string:null ] [string null:] [string: empty ] [string:]\n"))
            #expect(result.cxx.contains("[string:optional null ] [string null:]\n"))
            #expect(result.cxx.contains("[string:surrogates ] [string:a\\uD800b\\uDC00c]\n"))
            #expect(result.cxx.contains("[string:embedded null ] [string:a\\u0000b] [string: after]\n"))
            #expect(result.swift == result.cxx)
        }
    }

    @Test
    func hugeMessagesMatch() {
        resetLogging()
        let huge = Swift.String(repeating: "0123456789", count: 1000)
        for withMessageHandler in [false, true] {
            let result = transcripts(withMessageHandler: withMessageHandler) {
                Cxx.logHuge(6)
            } swift: {
                LogSite(identifier: 6).logHuge()
            }
            #expect(result.cxx.contains("[string:huge ] [string:" + huge + "] [string: end]\n"))
            #expect(result.swift == result.cxx)
        }
    }

    @Test
    func enumNamesMatch() {
        resetLogging()
        for withMessageHandler in [false, true] {
            let result = transcripts(withMessageHandler: withMessageHandler) {
                Cxx.logModes(11)
            } swift: {
                LogSite(identifier: 11).logModes()
            }
            #expect(result.cxx.contains("oslog 0 LogSite::logModes(B) mode idle playing playing\n"))
            #expect(result.cxx.contains("[string:mode ] [string:idle] [string: ] [string:playing] [string: ] [string:playing]\n"))
            #expect(result.swift == result.cxx)
        }
    }

    @Test
    func operatorNamesMatch() {
        resetLogging()
        let result = transcripts(withMessageHandler: false) {
            Cxx.logOperators(9)
        } swift: {
            let site = LogSite(identifier: 9)
            _ = site[2]
            site += 3
        }
        #expect(result.cxx.contains("oslog 0 LogSite::operator[](9) subscript 2\n"))
        #expect(result.cxx.contains("oslog 0 LogSite::operator+=(9) plus 3\n"))
        #expect(result.swift == result.cxx)
    }

    @Test
    func classNamesMatchLogClassName() {
        resetLogging()
        let renamed = transcripts(withMessageHandler: false) {
            Cxx.logNamed(5, Cxx.renamedClassName())
        } swift: {
            NamedSite(identifier: 5, className: Cxx.renamedClassName()).rename()
        }
        #expect(renamed.cxx.contains("oslog 0 Renamed::NamedSite(5) created\n"))
        #expect(renamed.cxx.contains("oslog 0 Renamed::~NamedSite(5) destroyed\n"))
        #expect(renamed.cxx.contains("oslog 0 Renamed::rename(5) renamed\n"))
        #expect(renamed.swift == renamed.cxx)

        let unnamed = transcripts(withMessageHandler: false) {
            Cxx.logNamed(5, Cxx.nullClassName())
        } swift: {
            NamedSite(identifier: 5, className: Cxx.nullClassName()).rename()
        }
        #expect(unnamed.cxx.contains("oslog 0 NamedSite(5) created\n"))
        #expect(unnamed.cxx.contains("oslog 0 rename(5) renamed\n"))
        #expect(unnamed.swift == unnamed.cxx)
    }

    @Test
    func heldMessageHandlerLockDropsTheSameLines() {
        resetLogging()
        for withMessageHandler in [false, true] {
            let result = transcripts(withMessageHandler: withMessageHandler) {
                Cxx.setMessageHandlerLockHeld(true)
                Cxx.logLevels(10)
                Cxx.setMessageHandlerLockHeld(false)
            } swift: {
                Cxx.setMessageHandlerLockHeld(true)
                do {
                    LogSite(identifier: 10).logLevels()
                }
                Cxx.setMessageHandlerLockHeld(false)
            }
            #expect(withMessageHandler == result.cxx.isEmpty)
            #expect(result.swift == result.cxx)
        }
    }

    @Test
    func logAlwaysKeepsFormatSpecifiersInTheText() {
        resetLogging()
        let result = transcripts(withMessageHandler: false) {
            Cxx.logAlwaysPercentText()
        } swift: {
            WTF.logAlways("SwiftLoggingTests %s%d%% 100%")
        }
        #expect(result.cxx == "oslog 0 SwiftLoggingTests %s%d%% 100%\n")
        #expect(result.swift == result.cxx)

        let preformatted = transcript(withMessageHandler: false) {
            WTF.logAlwaysPreformatted(Cxx.percentTextArgument())
        }
        #expect(preformatted == result.cxx)
    }

    @Test
    func reservingANonEmptyLogValuesKeepsItsValues() {
        resetLogging()
        let result = transcript(withMessageHandler: false) {
            var values = WTF.LogValues()
            values.appendString(Cxx.wtfStringArgument())
            values.reserveCapacity(64)
            values.appendJSON(Cxx.percentTextArgument())
            values.reserveCapacity(1)
            values.appendString(Cxx.hugeStringArgument())
            WTF.Logger.sendPreformattedToObservers(Cxx.testChannel(), .Always, &values)
        }
        #expect(result.hasPrefix("observer 0 [string:WTF string caf\\u00E9] [json:SwiftLoggingTests %s%d%% 100%] [string:0123456789"))
        #expect(result.hasSuffix("]\n"))
    }
}

#endif // compiler(>=6.4)
