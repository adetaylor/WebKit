// Copyright (C) 2011-2026 Apple Inc. All rights reserved.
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

// The AVFoundation player's resource loader delegate: hands the asset's loading requests to the C++ player, through
// MediaPlayerAVFoundationHost. AVFoundation calls it on loaderDelegateQueue.

internal import AVFoundation
import WebCore_Private.Core.MediaPlayerAVFoundationHost

private let loaderDelegateQueue = DispatchQueue(label: "WebCoreAVFLoaderDelegate queue", autoreleaseFrequency: .workItem)

// What the request's URL scheme asks for: the "skd" or "clearkey" key delivery.
enum LoadingRequestKeyScheme {
    case skd
    case clearKey
}

extension NSString {
    // Whether this string has the code units of `literal`, which must be ASCII.
    fileprivate func equals(ascii literal: Swift.String) -> Bool {
        let units = literal.utf8.span
        guard length == units.count else {
            return false
        }
        for index in 0..<units.count where character(at: index) != UInt16(units[index]) {
            return false
        }
        return true
    }
}

// Selectors for AnyObject's dynamic lookup: the imported request property is a URLRequest, which copies the request,
// and the imported scheme, absoluteString and resourceSpecifier are Swift Strings, which copy the URL's.
@objc
private protocol LoadingRequestSelectors {
    @objc(request)
    var loadingRequest: NSURLRequest? { get }
    @objc(URL)
    var loadingURL: NSURL? { get }
    @objc(scheme)
    var loadingScheme: NSString? { get }
    @objc(absoluteString)
    var loadingAbsoluteString: NSString? { get }
    @objc(resourceSpecifier)
    var loadingResourceSpecifier: NSString? { get }
}

extension AVAssetResourceLoadingRequest {
    private var requestURL: NSURL? {
        guard let request = (self as AnyObject).loadingRequest ?? nil else {
            return nil
        }
        return (request as AnyObject).loadingURL ?? nil
    }

    private var requestURLScheme: NSString? {
        requestURL.flatMap { ($0 as AnyObject).loadingScheme ?? nil }
    }

    var requestURLAbsoluteString: NSString? {
        requestURL.flatMap { ($0 as AnyObject).loadingAbsoluteString ?? nil }
    }

    var requestURLResourceSpecifier: NSString? {
        requestURL.flatMap { ($0 as AnyObject).loadingResourceSpecifier ?? nil }
    }

    var keyScheme: LoadingRequestKeyScheme? {
        guard let scheme = requestURLScheme else {
            return nil
        }
        if scheme.equals(ascii: "skd") {
            return .skd
        }
        return scheme.equals(ascii: "clearkey") ? .clearKey : nil
    }
}

@objc(WebCoreAVFLoaderDelegate)
private final class WebCoreAVFLoaderDelegate: NSObject, AVAssetResourceLoaderDelegate {
    private let host: WebCore.MediaPlayerAVFoundationHost

    init(_ host: WebCore.MediaPlayerAVFoundationHost) {
        self.host = host
    }

    @objc(resourceLoader:shouldWaitForLoadingOfRequestedResource:)
    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        if loadingRequest.keyScheme != nil {
            return host.scheduleShouldWaitForLoadingOfResource(loadingRequest)
        }
        return host.ensureAVFResourceLoader(loadingRequest)
    }

    @objc(resourceLoader:shouldWaitForResponseToAuthenticationChallenge:)
    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForResponseTo authenticationChallenge: URLAuthenticationChallenge
    ) -> Bool {
        assertionFailure()
        return false
    }

    @objc(resourceLoader:didCancelLoadingRequest:)
    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel loadingRequest: AVAssetResourceLoadingRequest) {
        host.scheduleDidCancelLoadingRequest(loadingRequest)
    }
}

func makeLoaderDelegate(_ host: WebCore.MediaPlayerAVFoundationHost) -> any AVAssetResourceLoaderDelegate {
    WebCoreAVFLoaderDelegate(host)
}

func setLoaderDelegate(_ delegate: any AVAssetResourceLoaderDelegate, of resourceLoader: AVAssetResourceLoader?) {
    resourceLoader?.setDelegate(delegate, queue: loaderDelegateQueue)
}
