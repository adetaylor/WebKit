// Copyright (C) 2012-2025 Apple Inc. All rights reserved.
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

// What WebCoreAVFResourceLoader reads of and tells the AVAssetResourceLoadingRequest it answers: the requested range,
// the content information, the data, the end of the load, and the timeout. objc/WebCoreAVFResourceLoader.mm keeps the
// C++ class that the AVFoundation player creates for each request, the loads through WebCore's media resource loader and
// the data URL decoder, and the logging.
//
// Threads: the media resource loader's target dispatcher.

internal import AVFoundation
import WebCore_Private.Core.ParsedContentRange
import WebCore_Private.Core.UTIUtilities
import WebCore_Private.Core.WebCoreAVFResourceLoader
import WebCore_Private.Core.WebCoreObjCExceptionCatching

extension WebCore.WebCoreAVFResourceLoader {
    @cxx
    @implementation
    func startLoading() {
        if isLoadingDataURL() {
            return
        }

        let request = m_avRequest.get()
        let dataRequest = request?.dataRequest
        let requestedOffset = dataRequest?.requestedOffset ?? -1
        let requestedLength = Int64(dataRequest?.requestedLength ?? -1)
        m_currentOffset = requestedOffset
        m_requestedOffset = requestedOffset
        m_requestedLength = requestedLength

        var requestsRange = false
        if let _ = dataRequest {
            requestsRange = requestedLength > 0
        }
        switch startResourceLoad(requestsRange, dataRequest?.requestsAllDataToEndOfResource ?? false) {
        case .Loading:
            startLoadingTimer()
        case .LoadingDataURL:
            return
        case .Failed:
            request?.finishLoading(with: nil)
        @unknown default:
            return
        }
    }

    @cxx
    @implementation
    private func startResourceLoad(_ requestsRange: Bool, _ requestsAllDataToEndOfResource: Bool) -> LoadStart {
        assert(m_targetDispatcher.get().isCurrent())

        let nsRequest = m_avRequest.get()?.request
        var request = WebCore.ResourceRequest(nsRequest)
        request.setInternalPriority(.Low)

        m_loadStartTime = .init(WTF.MonotonicTime.now())

        let url = WTF.URL(nsRequest?.url as NSURL?)
        let failedYet = false
        logStartResourceLoad(url, failedYet)

        if requestsRange && !request.hasHTTPHeaderField(.Range) {
            let rangeEnd =
                requestsAllDataToEndOfResource ? "" : Swift.String(m_requestedOffset &+ m_requestedLength &- 1)
            request.addHTTPHeaderField(.Range, WTF.String("bytes=\(m_requestedOffset)-\(rangeEnd)"))
        }

        if url.protocolIsData() {
            m_dataURLMediaLoader = WebCore.DataURLResourceMediaLoader.create(self, consuming: request)
            return .LoadingDataURL
        }

        m_resourceMediaLoader = WebCore.PlatformResourceMediaLoader.create(self, consuming: request)
        if m_resourceMediaLoader.get() == nil {
            let failed = true
            logStartResourceLoad(url, failed)
            return .Failed
        }
        return .Loading
    }

    @cxx
    @implementation
    func isLoadingDataURL() -> Bool {
        assert(m_targetDispatcher.get().isCurrent())

        return m_dataURLMediaLoader.get() != nil
    }

    @cxx
    @implementation
    func finishRequestLoading() {
        if let exception = WebCoreCatchingObjCException({ m_avRequest.get()?.finishLoading() }) {
            ReportBlockedObjCException(exception)
        }
    }

    @cxx
    @implementation
    func didReceiveResponse(_ status: Int32, _ responseOffset: UInt64, _ contentLength: Int64, _ contentType: CFString!, _ isLoadingDataURL: Bool) -> Bool {
        let request = m_avRequest.get()

        if status != 0 && !(200..<300).contains(status) {
            request?.finishLoading(with: nil)
            return true
        }

        m_responseOffset = Int(truncatingIfNeeded: responseOffset)

        guard let request, let contentInformation = request.contentInformationRequest else {
            return false
        }

        contentInformation.contentType = contentType.map { $0 as Swift.String }
        contentInformation.contentLength = contentLength
        contentInformation.isByteRangeAccessSupported = true

        // Do not set "EntireLengthAvailableOnDemand" to YES when the loader is DataURLResourceMediaLoader.
        // When the property is YES, AVAssetResourceLoader will request small data ranges over and over again
        // during the playback. For DataURLResourceMediaLoader, that means it needs to decode the URL repeatedly,
        // which is very inefficient for long URLs.
        // FIXME: don't have blob exception once rdar://132719739 is fixed.
        if !isLoadingDataURL {
            contentInformation.isEntireLengthAvailableOnDemand = true
        }

        if let _ = request.dataRequest {
            return false
        }
        finishRequestLoading()
        stopLoading()
        return true
    }

    @cxx
    @implementation
    func respondWithData(_ segments: CFArray!) -> Bool {
        guard let dataRequest = m_avRequest.get()?.dataRequest else {
            return true
        }

        // Check for possible unsigned overflow.
        assert(m_currentOffset >= m_requestedOffset)
        assert(m_requestedLength >= m_currentOffset &- m_requestedOffset)

        var remainingLength = UInt64(bitPattern: m_requestedLength &- (m_currentOffset &- m_requestedOffset))
        var bytesToSkip = UInt64(bitPattern: m_currentOffset) &- UInt64(truncatingIfNeeded: m_responseOffset)

        let segments = segments.map { $0 as NSArray } ?? NSArray()
        for case let segment as NSData in segments {
            if remainingLength == 0 {
                break
            }
            let length = UInt64(segment.length)
            var usableBytes = length
            var bytesOffset: UInt64 = 0
            if bytesToSkip != 0 {
                if bytesToSkip > length {
                    bytesToSkip -= length
                    continue
                }
                usableBytes = length - bytesToSkip
                bytesOffset = bytesToSkip
                bytesToSkip = 0
            }
            m_currentOffset = m_currentOffset &+ Int64(usableBytes)
            if bytesOffset == 0 && usableBytes <= remainingLength {
                dataRequest.respond(with: segment as Data)
            } else {
                usableBytes = min(usableBytes, remainingLength)
                dataRequest.respond(with: segment.subdata(with: NSRange(location: Int(bytesOffset), length: Int(usableBytes))))
            }
            remainingLength -= usableBytes
        }

        // There was not enough data in the buffer to satisfy the data request.
        if remainingLength != 0 {
            return false
        }

        assert(m_currentOffset >= m_requestedOffset &+ m_requestedLength)

        finishRequestLoading()
        stopLoading()
        return true
    }

    @cxx
    @implementation
    func failLoading(_ error: CFError!) {
        let request = m_avRequest.get()

        // <rdar://problem/13987417> Set the contentType of the contentInformationRequest to an empty
        // string to trigger AVAsset's playable value to complete loading.
        if let contentInformation = request?.contentInformationRequest, contentInformation.contentType == nil {
            contentInformation.contentType = ""
        }

        request?.finishLoading(with: error.map { $0 as any Error })
        stopLoading()
    }

    @cxx
    @implementation
    func responseReceived(
        _ mimeType: WTF.String,
        _ status: Int32,
        _ contentRange: WebCore.ParsedContentRange,
        _ expectedContentLength: Int
    ) -> Bool {
        assert(m_targetDispatcher.get().isCurrent())

        logResponseReceived(status, contentRange, expectedContentLength)

        let responseOffset: UInt64 = contentRange.isValid() ? UInt64(bitPattern: contentRange.firstBytePosition()) : 0
        let contentLength: Int64 = contentRange.isValid() ? contentRange.instanceLength() : Int64(expectedContentLength)
        let contentType = WebCore.UTIFromMIMEType(mimeType).createNSString().get().map { $0 as CFString }
        return didReceiveResponse(status, responseOffset, contentLength, contentType, isLoadingDataURL())
    }

    @cxx
    @implementation
    func loadFailed(_ error: WebCore.ResourceError) {
        assert(m_targetDispatcher.get().isCurrent())

        logLoadFailed(error)

        failLoading(error.nsError().map { $0 as CFError })
    }

    @cxx
    @implementation
    func loadFinished() {
        assert(m_targetDispatcher.get().isCurrent())

        logLoadFinished()

        finishRequestLoading()
        stopLoading()
    }

    @cxx
    @implementation
    func stopLoadingTimer() {
        assert(m_targetDispatcher.get().isCurrent())

        if var group = m_loadingTimerCancellationGroup.value {
            group.cancel()
        }
    }

    @cxx
    @implementation
    func loadTimedOut() {
        assert(m_targetDispatcher.get().isCurrent())

        logLoadTimedOut()

        let error = NSError(
            domain: NSURLErrorDomain,
            code: NSURLErrorTimedOut,
            userInfo: [
                NSLocalizedDescriptionKey: "The media resource loading request was not answered in time."
            ]
        )
        loadFailed(WebCore.ResourceError(error))
    }

    @cxx
    @implementation
    func newDataStoredInSharedBuffer(_ data: borrowing WebCore.FragmentedSharedBuffer) -> Bool {
        assert(m_targetDispatcher.get().isCurrent())

        return respondWithData(data.createNSDataArray().get() as CFArray)
    }

    private static let defaultResourceLoadTimeout = WTF.Seconds(10)

    @cxx
    @implementation
    static func resourceLoadTimeout() -> WTF.Seconds {
        let milliseconds = WebCore.DeprecatedGlobalSettings.mediaResourceLoadTimeoutForTesting()
        if milliseconds != 0 {
            return WTF.Seconds.fromMilliseconds(Double(milliseconds))
        }
        return defaultResourceLoadTimeout
    }
}

// FIXME: Call loadFailed and loadFinished directly when Swift can reach them from a friend (no radar: not yet filed).
extension WebCore.WebCoreAVFResourceLoader {
    fileprivate func resourceLoadFailed(_ error: WebCore.ResourceError) {
        loadFailed(error)
    }

    fileprivate func resourceLoadFinished() {
        loadFinished()
    }
}

extension WebCore.PlatformResourceMediaLoader {
    @cxx
    @implementation
    func loadFailed(_ error: WebCore.ResourceError) {
        assert(m_targetDispatcher.get().isCurrent())

        guard let parent = m_parent.get().get() else {
            assertionFailure()
            return
        }
        parent.resourceLoadFailed(error)
    }

    @cxx
    @implementation
    func loadFinished() {
        assert(m_targetDispatcher.get().isCurrent())

        guard let parent = m_parent.get().get() else {
            assertionFailure()
            return
        }
        parent.resourceLoadFinished()
    }
}
