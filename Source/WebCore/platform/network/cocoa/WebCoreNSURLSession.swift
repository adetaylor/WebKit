// Copyright (C) 2016-2026 Apple Inc. All rights reserved.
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
// THIS SOFTWARE IS PROVIDED BY APPLE INC. ``AS IS'' AND ANY
// EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
// IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
// CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
// EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
// PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
// PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
// OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
// OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

// The session's and the data task's members that read no instance variable, and the load metrics classes. The state,
// the lock and the thread hops stay in WebCoreNSURLSession.mm.

internal import Foundation
internal import WebCore_Private.Core.NetworkLoadMetrics
import WebCore_Private.Core.WebCoreNSURLSession
internal import wtf.Core.MonotonicTime
internal import wtf.Core.Seconds
internal import wtf.Core.StdLibExtras
internal import wtf.Core.Stopwatch
internal import wtf.Core.WallTime
internal import wtf.Core.text.WTFString

// Swift operators import every visible C++ operator of the same name; these modules define reference types that some of
// them name (rdar://192229293).
#if canImport(JavaScriptCore_Private) // Not a module outside Apple platforms, where the headers are textual.
internal import JavaScriptCore_Private.Cxx.DOMJITCallDOMGetterSnippet
internal import JavaScriptCore_Private.Cxx.Snippet
internal import JavaScriptCore_Private.Cxx.WasmCalleeGroup
internal import JavaScriptCore_Private.Cxx.WasmInstanceAnchor
internal import JavaScriptCore_Private.Cxx.WasmModule
internal import JavaScriptCore_Private.Cxx.WasmModuleDebugInfo
#endif

@objc(WebCoreNSURLSessionSwift)
@implementation
extension WebCoreNSURLSession {
    var didPassCORSAccessChecks: Bool {
        corsResults == .Pass
    }

    @objc(copyWithZone:)
    func copy(with zone: NSZone?) -> Any {
        self
    }

    @objc(uploadTaskWithRequest:fromFile:)
    func uploadTask(with request: URLRequest?, fromFile fileURL: Foundation.URL?) -> URLSessionUploadTask? {
        nil
    }

    @objc(uploadTaskWithRequest:fromData:)
    func uploadTask(with request: URLRequest?, from bodyData: Data?) -> URLSessionUploadTask? {
        nil
    }

    func uploadTask(withStreamedRequest request: URLRequest?) -> URLSessionUploadTask? {
        nil
    }

    @objc(downloadTaskWithRequest:)
    func downloadTask(with request: URLRequest?) -> URLSessionDownloadTask? {
        nil
    }

    @objc(downloadTaskWithURL:)
    func downloadTask(with url: Foundation.URL?) -> URLSessionDownloadTask? {
        nil
    }

    func downloadTask(withResumeData resumeData: Data?) -> URLSessionDownloadTask? {
        nil
    }

    func streamTask(withHostName hostname: Swift.String?, port: Int) -> URLSessionStreamTask? {
        nil
    }

    @objc(dataTaskWithURL:)
    func dataTask(with url: Foundation.URL) -> URLSessionDataTask {
        dataTask(with: URLRequest(url: url))
    }

    @objc(streamTaskWithNetService:)
    func streamTask(with service: NetService) -> URLSessionStreamTask? {
        nil
    }

    @objc(isKindOfClass:)
    override func isKind(of aClass: AnyClass) -> Bool {
        if aClass == URLSession.self {
            return true
        }
        return super.isKind(of: aClass)
    }
}

@objc(WebCoreNSURLSessionDataTaskSwift)
@implementation
extension WebCoreNSURLSessionDataTask {
    @objc(copyWithZone:)
    func copy(with zone: NSZone?) -> Any {
        self
    }

    // FIXME: Make sure nobody is using this and remove this. It is replaced by WebCoreNSURLSessionTaskTransactionMetrics.
    // swift-format-ignore: NoLeadingUnderscores
    func _timingData() -> [AnyHashable: Any] {
        [:]
    }
}

// The date of a MonotonicTime, as MonotonicTime::approximate<WallTime>() works it out, or nil for a zero time or one
// at or before 1970.
// FIXME: Call approximate<WallTime>() when Swift can call a C++ function template with no deduced argument (no radar: not yet filed).
extension WTF.MonotonicTime {
    fileprivate var approximateDate: Date? {
        if secondsSinceEpoch().value() == 0 {
            return nil
        }
        let seconds =
            isInfinity()
            ? secondsSinceEpoch().value()
            : (secondsSinceEpoch().value() - WTF.MonotonicTime.now().secondsSinceEpoch().value())
                + WTF.WallTime.now().secondsSinceEpoch().value()
        if seconds <= 0 {
            return nil
        }
        return Date(timeIntervalSince1970: seconds)
    }
}

@objc(WebCoreNSURLSessionTaskTransactionMetrics)
final class WebCoreNSURLSessionTaskTransactionMetrics: NSObject, Sendable {
    private let fetchStart: WTF.MonotonicTime
    private let domainLookupStart: WTF.MonotonicTime
    private let domainLookupEnd: WTF.MonotonicTime
    private let connectStart: WTF.MonotonicTime
    private let secureConnectionStart: WTF.MonotonicTime
    private let connectEnd: WTF.MonotonicTime
    private let requestStart: WTF.MonotonicTime
    private let responseStart: WTF.MonotonicTime
    private let responseEnd: WTF.MonotonicTime
    // The NSString createNSString makes, bridged without a copy, so that unpaired surrogates survive to the getter.
    private let protocolName: Swift.String
    @objc(isReusedConnection)
    let reusedConnection: Bool
    @objc
    let cellular: Bool
    @objc
    let expensive: Bool
    @objc
    let constrained: Bool
    @objc
    let multipath: Bool
    @objc(_privacyStance)
    let privacyStance: UInt32

    @objc
    var networkProtocolName: NSString { protocolName as NSString }
    @objc
    var fetchStartDate: Date? { fetchStart.approximateDate }
    @objc
    var domainLookupStartDate: Date? { domainLookupStart.approximateDate }
    @objc
    var domainLookupEndDate: Date? { domainLookupEnd.approximateDate }
    @objc
    var connectStartDate: Date? { connectStart.approximateDate }
    @objc
    var secureConnectionStartDate: Date? {
        secureConnectionStart.secondsSinceEpoch().value() == WebCore.reusedTLSConnectionSentinel.secondsSinceEpoch().value()
            ? nil
            : secureConnectionStart.approximateDate
    }
    @objc
    var connectEndDate: Date? { connectEnd.approximateDate }
    @objc
    var requestStartDate: Date? { requestStart.approximateDate }
    @objc
    var responseStartDate: Date? { responseStart.approximateDate }
    @objc
    var responseEndDate: Date? { responseEnd.approximateDate }

    init(_ metrics: WebCore.NetworkLoadMetrics, privacyStance: UInt32) {
        fetchStart = metrics.fetchStart
        domainLookupStart = metrics.domainLookupStart
        domainLookupEnd = metrics.domainLookupEnd
        connectStart = metrics.connectStart
        secureConnectionStart = metrics.secureConnectionStart
        connectEnd = metrics.connectEnd
        requestStart = metrics.requestStart
        responseStart = metrics.responseStart
        responseEnd = metrics.responseEnd
        protocolName = metrics.`protocol`.createNSString().get() ?? ""
        reusedConnection = metrics.reusedConnection()
        cellular = metrics.isCellular()
        expensive = metrics.isExpensive()
        constrained = metrics.isConstrained()
        multipath = metrics.isMultipath()
        self.privacyStance = privacyStance
        super.init()
    }
}

@objc(WebCoreNSURLSessionTaskMetrics)
final class WebCoreNSURLSessionTaskMetrics: NSObject, Sendable {
    private let transaction: WebCoreNSURLSessionTaskTransactionMetrics

    init(_ metrics: WebCore.NetworkLoadMetrics, privacyStance: UInt32) {
        transaction = WebCoreNSURLSessionTaskTransactionMetrics(metrics, privacyStance: privacyStance)
        super.init()
    }

    @objc
    var transactionMetrics: NSArray {
        [transaction] as NSArray
    }
}

@_expose(Cxx)
func makeWebCoreNSURLSessionTaskMetrics(_ metrics: consuming WebCore.NetworkLoadMetrics, _ privacyStance: UInt32) -> NSObject {
    WebCoreNSURLSessionTaskMetrics(metrics, privacyStance: privacyStance)
}
