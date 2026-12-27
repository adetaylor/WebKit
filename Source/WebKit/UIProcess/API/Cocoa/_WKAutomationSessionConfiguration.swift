// Copyright (C) 2017 Apple Inc. All rights reserved.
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

import Foundation
import WebKit_Internal
import WebKit_Private._WKAutomationSessionConfiguration

@objc
@implementation
extension _WKAutomationSessionConfiguration {
    var acceptInsecureCertificates: Bool {
        get { settings.acceptInsecureCertificates }
        set { settings.acceptInsecureCertificates = newValue }
    }

    var allowsInsecureMediaCapture: Bool {
        get { settings.allowsInsecureMediaCapture }
        set { settings.allowsInsecureMediaCapture = newValue }
    }

    var suppressesICECandidateFiltering: Bool {
        get { settings.suppressesICECandidateFiltering }
        set { settings.suppressesICECandidateFiltering = newValue }
    }

    var alwaysAllowAutoplay: Bool {
        get { settings.alwaysAllowAutoplay }
        set { settings.alwaysAllowAutoplay = newValue }
    }

    var siteIsolationEnabled: Bool {
        get { settings.siteIsolationEnabled }
        set { settings.siteIsolationEnabled = newValue }
    }

    var controlledByExternalAgent: Bool {
        get { settings.controlledByExternalAgent }
        set { settings.controlledByExternalAgent = newValue }
    }

    var navigatorWebDriverEnabled: Bool {
        get { settings.navigatorWebDriverEnabled }
        set { settings.navigatorWebDriverEnabled = newValue }
    }

    override init() {
        settings = Settings(
            acceptInsecureCertificates: false,
            allowsInsecureMediaCapture: true,
            suppressesICECandidateFiltering: false,
            alwaysAllowAutoplay: false,
            siteIsolationEnabled: false,
            controlledByExternalAgent: false,
            navigatorWebDriverEnabled: true
        )
        super.init()
    }

    @objc(copyWithZone:)
    func copy(with zone: NSZone?) -> Any {
        guard let result = (type(of: self) as NSObject.Type).init() as? _WKAutomationSessionConfiguration else {
            preconditionFailure("init() of a _WKAutomationSessionConfiguration subclass returned another class")
        }
        result.settings = settings
        return result
    }

    @nonobjc
    private var settings: Settings

    private struct Settings {
        var acceptInsecureCertificates: Bool
        var allowsInsecureMediaCapture: Bool
        var suppressesICECandidateFiltering: Bool
        var alwaysAllowAutoplay: Bool
        var siteIsolationEnabled: Bool
        var controlledByExternalAgent: Bool
        var navigatorWebDriverEnabled: Bool
    }
}
