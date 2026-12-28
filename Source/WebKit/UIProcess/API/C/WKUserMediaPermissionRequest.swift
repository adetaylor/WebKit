// Copyright (C) 2014 Igalia S.L
// Copyright (C) 2016 Apple Inc. All rights reserved.
// Copyright (C) 2026 Apple Inc. All rights reserved.
//
//  This library is free software; you can redistribute it and/or
//  modify it under the terms of the GNU Lesser General Public
//  License as published by the Free Software Foundation; either
//  version 2 of the License, or (at your option) any later version.
//
//  This library is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
//  Lesser General Public License for more details.
//
//  You should have received a copy of the GNU Lesser General Public
//  License along with this library; if not, write to the Free Software
//  Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA  02110-1301  USA

import WebKit_Internal
import wtf

// FIXME: (rdar://TBD) Move WKUserMediaPermissionRequestVideoDeviceUIDs and WKUserMediaPermissionRequestAudioDeviceUIDs here
// once Swift can build a mutable array of strings from a Vector<String>.

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKUserMediaPermissionRequestGetTypeID() -> WKTypeID {
    WebKit.toAPI(WebKit.UserMediaPermissionRequestProxy.APIType)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKUserMediaPermissionRequestAllow(
    _ userMediaPermissionRequestRef: WKUserMediaPermissionRequestRef?,
    _ audioDeviceUID: WKStringRef?,
    _ videoDeviceUID: WKStringRef?
) {
    WebKit.toImplCheckedUserMediaPermissionRequest(userMediaPermissionRequestRef!)
        .allow(
            WebKit.toWTFString(audioDeviceUID!),
            WebKit.toWTFString(videoDeviceUID!)
        )
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKUserMediaPermissionRequestDeny(
    _ userMediaPermissionRequestRef: WKUserMediaPermissionRequestRef?,
    _ reason: UserMediaPermissionRequestDenialReason
) {
    let request = WebKit.toImplCheckedUserMediaPermissionRequest(userMediaPermissionRequestRef!)
    switch reason {
    case UInt32(kWKNoConstraints): request.deny(.NoConstraints)
    case UInt32(kWKUserMediaDisabled): request.deny(.UserMediaDisabled)
    case UInt32(kWKNoCaptureDevices): request.deny(.NoCaptureDevices)
    case UInt32(kWKInvalidConstraint): request.deny(.InvalidConstraint)
    case UInt32(kWKHardwareError): request.deny(.HardwareError)
    case UInt32(kWKPermissionDenied): request.deny(.PermissionDenied)
    case UInt32(kWKOtherFailure): request.deny(.OtherFailure)
    default: request.deny(.OtherFailure)
    }
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKUserMediaPermissionRequestRequiresCameraCapture(_ userMediaPermissionRequestRef: WKUserMediaPermissionRequestRef?) -> Bool {
    WebKit.toImplCheckedUserMediaPermissionRequest(userMediaPermissionRequestRef!).requiresVideoCapture()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKUserMediaPermissionRequestRequiresDisplayCapture(_ userMediaPermissionRequestRef: WKUserMediaPermissionRequestRef?) -> Bool {
    WebKit.toImplCheckedUserMediaPermissionRequest(userMediaPermissionRequestRef!).requiresDisplayCapture()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKUserMediaPermissionRequestRequiresMicrophoneCapture(_ userMediaPermissionRequestRef: WKUserMediaPermissionRequestRef?) -> Bool
{
    WebKit.toImplCheckedUserMediaPermissionRequest(userMediaPermissionRequestRef!).requiresAudioCapture()
}
