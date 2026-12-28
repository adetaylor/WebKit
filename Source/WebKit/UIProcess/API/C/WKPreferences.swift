// Copyright (C) 2010-2022 Apple Inc. All rights reserved.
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

private import CxxStdlib
import WebKit_Internal
import wtf

// The C++ entries return a double preference as uint32_t by implicit conversion, which truncates toward zero. Out of
// range, the C++ conversion is undefined and the arm64 instruction clang emits for it saturates, with NaN giving 0;
// UInt32(x) would trap, so this spells the saturating result. A NaN fails both comparisons and returns 0.
@inline(always)
private func fontSizeAsUInt32(_ size: Double) -> UInt32 {
    if size >= Double(UInt32.max) {
        return UInt32.max
    }
    if size > 0 {
        return UInt32(size)
    }
    return 0
}

// C API entries declared by WKPreferencesRef.h and WKPreferencesRefPrivate.h, implemented with @c @implementation.
// Each preference entry calls the WebPreferences getter or setter the C++ entry called.

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetTypeID() -> WKTypeID {
    WebKit.toAPI(WebKit.WebPreferences.APIType)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesCreate() -> WKPreferencesRef? {
    WebKit.toLeakedAPIHandle(
        consuming: WebKit.WebPreferences.createWithLegacyDefaults(
            WTF.String(),
            WTF.String(fromUTF8: "WebKit2."),
            WTF.String(fromUTF8: "WebKit2.")
        )
    )
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesCreateWithIdentifier(_ identifierRef: WKStringRef?) -> WKPreferencesRef? {
    WebKit.toLeakedAPIHandle(
        consuming: WebKit.WebPreferences.createWithLegacyDefaults(
            WebKit.toWTFString(identifierRef),
            WTF.String(fromUTF8: "WebKit2."),
            WTF.String(fromUTF8: "WebKit2.")
        )
    )
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesCreateCopy(_ preferencesRef: WKPreferencesRef?) -> WKPreferencesRef? {
    WebKit.toLeakedAPIHandle(consuming: WebKit.toImplCheckedPreferences(preferencesRef!).copy())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesStartBatchingUpdates(_ preferencesRef: WKPreferencesRef?) {
    WebKit.toImplCheckedPreferences(preferencesRef!).startBatchingUpdates()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesEndBatchingUpdates(_ preferencesRef: WKPreferencesRef?) {
    WebKit.toImplCheckedPreferences(preferencesRef!).endBatchingUpdates()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesCopyExperimentalFeatures(_ preferencesRef: WKPreferencesRef?) -> WKArrayRef? {
    // C++: WKPreferences.cpp:68
    // A null ref is allowed; a ref of another type traps.
    if let preferencesRef {
        _ = WebKit.toImplCheckedPreferences(preferencesRef)
    }
    return WebKit.toLeakedAPIHandle(consuming: API.Array.create(consuming: WebKit.WebPreferences.experimentalFeaturesForSwift()))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesEnableAllExperimentalFeatures(_ preferencesRef: WKPreferencesRef?) {
    WebKit.toImplCheckedPreferences(preferencesRef!).enableAllExperimentalFeatures()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetExperimentalFeatureForKey(
    _ preferencesRef: WKPreferencesRef?,
    _ value: Bool,
    _ experimentalFeatureKey: WKStringRef?
) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setFeatureEnabledForKey(WebKit.toWTFString(experimentalFeatureKey), value)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesCopyInternalDebugFeatures(_ preferencesRef: WKPreferencesRef?) -> WKArrayRef? {
    // C++: WKPreferences.cpp:84
    // A null ref is allowed; a ref of another type traps.
    if let preferencesRef {
        _ = WebKit.toImplCheckedPreferences(preferencesRef)
    }
    return WebKit.toLeakedAPIHandle(consuming: API.Array.create(consuming: WebKit.WebPreferences.internalDebugFeaturesForSwift()))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesResetAllInternalDebugFeatures(_ preferencesRef: WKPreferencesRef?) {
    WebKit.toImplCheckedPreferences(preferencesRef!).resetAllInternalDebugFeatures()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetInternalDebugFeatureForKey(
    _ preferencesRef: WKPreferencesRef?,
    _ value: Bool,
    _ internalDebugFeatureKey: WKStringRef?
) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setFeatureEnabledForKey(WebKit.toWTFString(internalDebugFeatureKey), value)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetBoolValueForKeyForTesting(_ preferencesRef: WKPreferencesRef?, _ value: Bool, _ key: WKStringRef?) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setBoolValueForKey(WebKit.toWTFString(key), value, true)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetDoubleValueForKeyForTesting(_ preferencesRef: WKPreferencesRef?, _ value: Double, _ key: WKStringRef?) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setDoubleValueForKey(WebKit.toWTFString(key), value, true)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetUInt32ValueForKeyForTesting(_ preferencesRef: WKPreferencesRef?, _ value: UInt32, _ key: WKStringRef?) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setUInt32ValueForKey(WebKit.toWTFString(key), value, true)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetStringValueForKeyForTesting(_ preferencesRef: WKPreferencesRef?, _ value: WKStringRef?, _ key: WKStringRef?) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setStringValueForKey(WebKit.toWTFString(key), WebKit.toWTFString(value), true)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesResetTestRunnerOverrides(_ preferencesRef: WKPreferencesRef?) {
    // Currently we reset the overrides on the web process when preferencesDidChange() is called. Since WTR preferences
    // are usually always the same (in the UI process), they are not sent to web process, not triggering the reset.
    WebKit.toImplCheckedPreferences(preferencesRef!).forceUpdate()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetJavaScriptEnabled(_ preferencesRef: WKPreferencesRef?, _ javaScriptEnabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setJavaScriptEnabled(javaScriptEnabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetJavaScriptEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).javaScriptEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetJavaScriptMarkupEnabled(_ preferencesRef: WKPreferencesRef?, _ javaScriptMarkupEnabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setJavaScriptMarkupEnabled(javaScriptMarkupEnabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetJavaScriptMarkupEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).javaScriptMarkupEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetLoadsImagesAutomatically(_ preferencesRef: WKPreferencesRef?, _ loadsImagesAutomatically: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setLoadsImagesAutomatically(loadsImagesAutomatically)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetLoadsImagesAutomatically(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).loadsImagesAutomatically()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetLocalStorageEnabled(_ preferencesRef: WKPreferencesRef?, _ localStorageEnabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setLocalStorageEnabled(localStorageEnabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetLocalStorageEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).localStorageEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetDatabasesEnabled(_ preferencesRef: WKPreferencesRef?, _ databasesEnabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setDatabasesEnabled(databasesEnabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetDatabasesEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).databasesEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetJavaScriptCanOpenWindowsAutomatically(
    _ preferencesRef: WKPreferencesRef?,
    _ javaScriptCanOpenWindowsAutomatically: Bool
) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setJavaScriptCanOpenWindowsAutomatically(javaScriptCanOpenWindowsAutomatically)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetJavaScriptCanOpenWindowsAutomatically(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).javaScriptCanOpenWindowsAutomatically()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetStandardFontFamily(_ preferencesRef: WKPreferencesRef?, _ family: WKStringRef?) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setStandardFontFamily(WebKit.toWTFString(family))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesCopyStandardFontFamily(_ preferencesRef: WKPreferencesRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedPreferences(preferencesRef!).standardFontFamily())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetFixedFontFamily(_ preferencesRef: WKPreferencesRef?, _ family: WKStringRef?) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setFixedFontFamily(WebKit.toWTFString(family))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesCopyFixedFontFamily(_ preferencesRef: WKPreferencesRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedPreferences(preferencesRef!).fixedFontFamily())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetSerifFontFamily(_ preferencesRef: WKPreferencesRef?, _ family: WKStringRef?) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setSerifFontFamily(WebKit.toWTFString(family))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesCopySerifFontFamily(_ preferencesRef: WKPreferencesRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedPreferences(preferencesRef!).serifFontFamily())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetSansSerifFontFamily(_ preferencesRef: WKPreferencesRef?, _ family: WKStringRef?) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setSansSerifFontFamily(WebKit.toWTFString(family))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesCopySansSerifFontFamily(_ preferencesRef: WKPreferencesRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedPreferences(preferencesRef!).sansSerifFontFamily())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetCursiveFontFamily(_ preferencesRef: WKPreferencesRef?, _ family: WKStringRef?) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setCursiveFontFamily(WebKit.toWTFString(family))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesCopyCursiveFontFamily(_ preferencesRef: WKPreferencesRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedPreferences(preferencesRef!).cursiveFontFamily())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetFantasyFontFamily(_ preferencesRef: WKPreferencesRef?, _ family: WKStringRef?) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setFantasyFontFamily(WebKit.toWTFString(family))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesCopyFantasyFontFamily(_ preferencesRef: WKPreferencesRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedPreferences(preferencesRef!).fantasyFontFamily())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetPictographFontFamily(_ preferencesRef: WKPreferencesRef?, _ family: WKStringRef?) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setPictographFontFamily(WebKit.toWTFString(family))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesCopyPictographFontFamily(_ preferencesRef: WKPreferencesRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedPreferences(preferencesRef!).pictographFontFamily())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetMathFontFamily(_ preferencesRef: WKPreferencesRef?, _ family: WKStringRef?) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setMathFontFamily(WebKit.toWTFString(family))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesCopyMathFontFamily(_ preferencesRef: WKPreferencesRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedPreferences(preferencesRef!).mathFontFamily())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetDefaultFontSize(_ preferencesRef: WKPreferencesRef?, _ size: UInt32) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setDefaultFontSize(Double(size))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetDefaultFontSize(_ preferencesRef: WKPreferencesRef?) -> UInt32 {
    fontSizeAsUInt32(WebKit.toImplCheckedPreferences(preferencesRef!).defaultFontSize())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetDefaultFixedFontSize(_ preferencesRef: WKPreferencesRef?, _ size: UInt32) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setDefaultFixedFontSize(Double(size))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetDefaultFixedFontSize(_ preferencesRef: WKPreferencesRef?) -> UInt32 {
    fontSizeAsUInt32(WebKit.toImplCheckedPreferences(preferencesRef!).defaultFixedFontSize())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetMinimumFontSize(_ preferencesRef: WKPreferencesRef?, _ size: UInt32) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setMinimumFontSize(Double(size))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetMinimumFontSize(_ preferencesRef: WKPreferencesRef?) -> UInt32 {
    fontSizeAsUInt32(WebKit.toImplCheckedPreferences(preferencesRef!).minimumFontSize())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetCookieEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setCookieEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetCookieEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).cookieEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetEditableLinkBehavior(_ preferencesRef: WKPreferencesRef?, _ wkBehavior: WKEditableLinkBehavior) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setEditableLinkBehavior(UInt32(WebKit.toEditableLinkBehavior(wkBehavior).rawValue))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetEditableLinkBehavior(_ preferencesRef: WKPreferencesRef?) -> WKEditableLinkBehavior {
    WebKit.toAPI(
        WebCore.EditableLinkBehavior(
            rawValue: UInt8(truncatingIfNeeded: WebKit.toImplCheckedPreferences(preferencesRef!).editableLinkBehavior())
        ) ?? .NeverLive
    )
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetDefaultTextEncodingName(_ preferencesRef: WKPreferencesRef?, _ name: WKStringRef?) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setDefaultTextEncodingName(WebKit.toWTFString(name))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesCopyDefaultTextEncodingName(_ preferencesRef: WKPreferencesRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedPreferences(preferencesRef!).defaultTextEncodingName())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetDeveloperExtrasEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setDeveloperExtrasEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetDeveloperExtrasEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).developerExtrasEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetJavaScriptRuntimeFlags(
    _ preferencesRef: WKPreferencesRef?,
    _ javaScriptRuntimeFlagSet: WKJavaScriptRuntimeFlagSet
) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setJavaScriptRuntimeFlags(javaScriptRuntimeFlagSet)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetJavaScriptRuntimeFlags(_ preferencesRef: WKPreferencesRef?) -> WKJavaScriptRuntimeFlagSet {
    WebKit.toImplCheckedPreferences(preferencesRef!).javaScriptRuntimeFlags()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetTextAreasAreResizable(_ preferencesRef: WKPreferencesRef?, _ resizable: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setTextAreasAreResizable(resizable)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetTextAreasAreResizable(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).textAreasAreResizable()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetAcceleratedDrawingEnabled(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setAcceleratedDrawingEnabled(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetAcceleratedDrawingEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).acceleratedDrawingEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetCanvasUsesAcceleratedDrawing(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setCanvasUsesAcceleratedDrawing(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetCanvasUsesAcceleratedDrawing(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).canvasUsesAcceleratedDrawing()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetAcceleratedCompositingEnabled(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setAcceleratedCompositingEnabled(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetAcceleratedCompositingEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).acceleratedCompositingEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetCompositingBordersVisible(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setCompositingBordersVisible(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetCompositingBordersVisible(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).compositingBordersVisible()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetCompositingRepaintCountersVisible(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setCompositingRepaintCountersVisible(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetCompositingRepaintCountersVisible(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).compositingRepaintCountersVisible()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetTiledScrollingIndicatorVisible(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setTiledScrollingIndicatorVisible(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetTiledScrollingIndicatorVisible(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).tiledScrollingIndicatorVisible()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetWebGLEnabled(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setWebGLEnabled(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetWebGLEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).webGLEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetNeedsSiteSpecificQuirks(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setNeedsSiteSpecificQuirks(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetNeedsSiteSpecificQuirks(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).needsSiteSpecificQuirks()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetTabsToLinks(_ preferencesRef: WKPreferencesRef?, _ tabsToLinks: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setTabsToLinks(tabsToLinks)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetTabsToLinks(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).tabsToLinks()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetAuthorAndUserStylesEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setAuthorAndUserStylesEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetAuthorAndUserStylesEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).authorAndUserStylesEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetShouldPrintBackgrounds(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setShouldPrintBackgrounds(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetShouldPrintBackgrounds(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).shouldPrintBackgrounds()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetDOMTimersThrottlingEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setDOMTimersThrottlingEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetDOMTimersThrottlingEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).domTimersThrottlingEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetWebArchiveDebugModeEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setWebArchiveDebugModeEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetWebArchiveDebugModeEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).webArchiveDebugModeEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetLocalFileContentSniffingEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setLocalFileContentSniffingEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetLocalFileContentSniffingEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).localFileContentSniffingEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetPageCacheEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setUsesBackForwardCache(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetPageCacheEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).usesBackForwardCache()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetDOMPasteAllowed(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setDOMPasteAllowed(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetDOMPasteAllowed(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).domPasteAllowed()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetJavaScriptCanAccessClipboard(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setJavaScriptCanAccessClipboard(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetJavaScriptCanAccessClipboard(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).javaScriptCanAccessClipboard()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetFullScreenEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setFullScreenEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetFullScreenEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).fullScreenEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetAsynchronousSpellCheckingEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setAsynchronousSpellCheckingEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetAsynchronousSpellCheckingEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).asynchronousSpellCheckingEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetAVFoundationEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setAVFoundationEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetAVFoundationEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).isAVFoundationEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetWebSecurityEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setWebSecurityEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetWebSecurityEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).webSecurityEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetUniversalAccessFromFileURLsAllowed(_ preferencesRef: WKPreferencesRef?, _ allowed: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setAllowUniversalAccessFromFileURLs(allowed)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetUniversalAccessFromFileURLsAllowed(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).allowUniversalAccessFromFileURLs()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetFileAccessFromFileURLsAllowed(_ preferencesRef: WKPreferencesRef?, _ allowed: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setAllowFileAccessFromFileURLs(allowed)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetFileAccessFromFileURLsAllowed(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).allowFileAccessFromFileURLs()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetTopNavigationToDataURLsAllowed(_ preferencesRef: WKPreferencesRef?, _ allowed: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setAllowTopNavigationToDataURLs(allowed)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetTopNavigationToDataURLsAllowed(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).allowTopNavigationToDataURLs()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetNeedsStorageAccessFromFileURLsQuirk(_ preferencesRef: WKPreferencesRef?, _ needsQuirk: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setNeedsStorageAccessFromFileURLsQuirk(needsQuirk)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetNeedsStorageAccessFromFileURLsQuirk(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).needsStorageAccessFromFileURLsQuirk()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetMediaPlaybackRequiresUserGesture(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setRequiresUserGestureForMediaPlayback(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetMediaPlaybackRequiresUserGesture(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).requiresUserGestureForMediaPlayback()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetVideoPlaybackRequiresUserGesture(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setRequiresUserGestureForVideoPlayback(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetVideoPlaybackRequiresUserGesture(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).requiresUserGestureForVideoPlayback()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetAudioPlaybackRequiresUserGesture(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setRequiresUserGestureForAudioPlayback(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetAudioPlaybackRequiresUserGesture(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).requiresUserGestureForAudioPlayback()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetMainContentUserGestureOverrideEnabled(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setMainContentUserGestureOverrideEnabled(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetMainContentUserGestureOverrideEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).mainContentUserGestureOverrideEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetVerifyUserGestureInUIProcessEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).verifyWindowOpenUserGestureFromUIProcess()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetManagedMediaSourceLowThreshold(_ preferencesRef: WKPreferencesRef?, _ threshold: Double) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setManagedMediaSourceLowThreshold(threshold)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetManagedMediaSourceLowThreshold(_ preferencesRef: WKPreferencesRef?) -> Double {
    WebKit.toImplCheckedPreferences(preferencesRef!).managedMediaSourceLowThreshold()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetManagedMediaSourceHighThreshold(_ preferencesRef: WKPreferencesRef?, _ threshold: Double) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setManagedMediaSourceHighThreshold(threshold)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetManagedMediaSourceHighThreshold(_ preferencesRef: WKPreferencesRef?) -> Double {
    WebKit.toImplCheckedPreferences(preferencesRef!).managedMediaSourceHighThreshold()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetMediaPlaybackAllowsInline(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setAllowsInlineMediaPlayback(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetMediaPlaybackAllowsInline(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).allowsInlineMediaPlayback()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetInlineMediaPlaybackRequiresPlaysInlineAttribute(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setInlineMediaPlaybackRequiresPlaysInlineAttribute(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetInlineMediaPlaybackRequiresPlaysInlineAttribute(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).inlineMediaPlaybackRequiresPlaysInlineAttribute()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetBeaconAPIEnabled(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setBeaconAPIEnabled(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetBeaconAPIEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).beaconAPIEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetDirectoryUploadEnabled(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setDirectoryUploadEnabled(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetDirectoryUploadEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).directoryUploadEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetMediaControlsScaleWithPageZoom(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setMediaControlsScaleWithPageZoom(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetMediaControlsScaleWithPageZoom(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).mediaControlsScaleWithPageZoom()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetWebAuthenticationEnabled(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setWebAuthenticationEnabled(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetWebAuthenticationEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).webAuthenticationEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetDigitalCredentialsEnabled(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setDigitalCredentialsEnabled(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetDigitalCredentialsEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).digitalCredentialsEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetInvisibleMediaAutoplayPermitted(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setInvisibleAutoplayNotPermitted(!flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetInvisibleMediaAutoplayPermitted(_ preferencesRef: WKPreferencesRef?) -> Bool {
    !WebKit.toImplCheckedPreferences(preferencesRef!).invisibleAutoplayNotPermitted()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetShowsToolTipOverTruncatedText(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setShowsToolTipOverTruncatedText(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetShowsToolTipOverTruncatedText(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).showsToolTipOverTruncatedText()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetMockScrollbarsEnabled(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setMockScrollbarsEnabled(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetMockScrollbarsEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).mockScrollbarsEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetAttachmentElementEnabled(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setAttachmentElementEnabled(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetAttachmentElementEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).attachmentElementEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetWebAudioEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setWebAudioEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetWebAudioEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).webAudioEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetSuppressesIncrementalRendering(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setSuppressesIncrementalRendering(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetSuppressesIncrementalRendering(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).suppressesIncrementalRendering()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetBackspaceKeyNavigationEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setBackspaceKeyNavigationEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetBackspaceKeyNavigationEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).backspaceKeyNavigationEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetCaretBrowsingEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setCaretBrowsingEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetCaretBrowsingEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).caretBrowsingEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetShouldDisplaySubtitles(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setShouldDisplaySubtitles(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetShouldDisplaySubtitles(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).shouldDisplaySubtitles()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetShouldDisplayCaptions(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setShouldDisplayCaptions(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetShouldDisplayCaptions(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).shouldDisplayCaptions()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetShouldDisplayTextDescriptions(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setShouldDisplayTextDescriptions(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetShouldDisplayTextDescriptions(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).shouldDisplayTextDescriptions()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetNotificationsEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setNotificationsEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetNotificationsEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).notificationsEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetShouldRespectImageOrientation(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setShouldRespectImageOrientation(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetShouldRespectImageOrientation(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).shouldRespectImageOrientation()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetStorageBlockingPolicy(_ preferencesRef: WKPreferencesRef?, _ policy: WKStorageBlockingPolicy) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setStorageBlockingPolicy(UInt32(WebKit.toStorageBlockingPolicy(policy).rawValue))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetStorageBlockingPolicy(_ preferencesRef: WKPreferencesRef?) -> WKStorageBlockingPolicy {
    WebKit.toAPI(
        WebCore.StorageBlockingPolicy(
            rawValue: UInt8(truncatingIfNeeded: WebKit.toImplCheckedPreferences(preferencesRef!).storageBlockingPolicy())
        ) ?? .AllowAll
    )
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetDiagnosticLoggingEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setDiagnosticLoggingEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetDiagnosticLoggingEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).diagnosticLoggingEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetInteractiveFormValidationEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setInteractiveFormValidationEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetInteractiveFormValidationEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).interactiveFormValidationEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetScrollingPerformanceLoggingEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setScrollingPerformanceTestingEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetScrollingPerformanceLoggingEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).scrollingPerformanceTestingEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetPDFPluginEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setPDFPluginEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetPDFPluginEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).pdfPluginEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetEncodingDetectorEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setUsesEncodingDetector(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetEncodingDetectorEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).usesEncodingDetector()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetTextAutosizingEnabled(_ preferencesRef: WKPreferencesRef?, _ textAutosizingEnabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setTextAutosizingEnabled(textAutosizingEnabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetTextAutosizingEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).textAutosizingEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetTextAutosizingUsesIdempotentMode(
    _ preferencesRef: WKPreferencesRef?,
    _ textAutosizingUsesIdempotentModeEnabled: Bool
) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setTextAutosizingUsesIdempotentMode(textAutosizingUsesIdempotentModeEnabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetTextAutosizingUsesIdempotentMode(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).textAutosizingUsesIdempotentMode()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetAggressiveTileRetentionEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setAggressiveTileRetentionEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetAggressiveTileRetentionEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).aggressiveTileRetentionEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetLogsPageMessagesToSystemConsoleEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setLogsPageMessagesToSystemConsoleEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetLogsPageMessagesToSystemConsoleEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).logsPageMessagesToSystemConsoleEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetPageVisibilityBasedProcessSuppressionEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setPageVisibilityBasedProcessSuppressionEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetPageVisibilityBasedProcessSuppressionEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).pageVisibilityBasedProcessSuppressionEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetSmartInsertDeleteEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setSmartInsertDeleteEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetSmartInsertDeleteEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).smartInsertDeleteEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetSelectTrailingWhitespaceEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setSelectTrailingWhitespaceEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetSelectTrailingWhitespaceEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).selectTrailingWhitespaceEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetShowsURLsInToolTipsEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setShowsURLsInToolTipsEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetShowsURLsInToolTipsEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).showsURLsInToolTipsEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetHiddenPageDOMTimerThrottlingEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setHiddenPageDOMTimerThrottlingEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetHiddenPageDOMTimerThrottlingAutoIncreases(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setHiddenPageDOMTimerThrottlingAutoIncreases(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetHiddenPageDOMTimerThrottlingEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).hiddenPageDOMTimerThrottlingEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetHiddenPageDOMTimerThrottlingAutoIncreases(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).hiddenPageDOMTimerThrottlingAutoIncreases()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetHiddenPageCSSAnimationSuspensionEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setHiddenPageCSSAnimationSuspensionEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetHiddenPageCSSAnimationSuspensionEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).hiddenPageCSSAnimationSuspensionEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetIncrementalRenderingSuppressionTimeout(_ preferencesRef: WKPreferencesRef?, _ timeout: Double) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setIncrementalRenderingSuppressionTimeout(timeout)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetIncrementalRenderingSuppressionTimeout(_ preferencesRef: WKPreferencesRef?) -> Double {
    WebKit.toImplCheckedPreferences(preferencesRef!).incrementalRenderingSuppressionTimeout()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetThreadedScrollingEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setThreadedScrollingEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetThreadedScrollingEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).threadedScrollingEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetLegacyLineLayoutVisualCoverageEnabled(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setLegacyLineLayoutVisualCoverageEnabled(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetLegacyLineLayoutVisualCoverageEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).legacyLineLayoutVisualCoverageEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetContentChangeObserverEnabled(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setContentChangeObserverEnabled(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetContentChangeObserverEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).contentChangeObserverEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetUseGiantTiles(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setUseGiantTiles(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetUseGiantTiles(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).useGiantTiles()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetMediaDevicesEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setMediaDevicesEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetMediaDevicesEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).mediaDevicesEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetPeerConnectionEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setPeerConnectionEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetPeerConnectionEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).peerConnectionEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetSpatialNavigationEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setSpatialNavigationEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetSpatialNavigationEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).spatialNavigationEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetMediaSourceEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setMediaSourceEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetMediaSourceEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).mediaSourceEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetSourceBufferChangeTypeEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setSourceBufferChangeTypeEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetSourceBufferChangeTypeEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).sourceBufferChangeTypeEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetViewGestureDebuggingEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setViewGestureDebuggingEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetViewGestureDebuggingEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).viewGestureDebuggingEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetShouldConvertPositionStyleOnCopy(_ preferencesRef: WKPreferencesRef?, _ convert: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setShouldConvertPositionStyleOnCopy(convert)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetShouldConvertPositionStyleOnCopy(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).shouldConvertPositionStyleOnCopy()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetTelephoneNumberParsingEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setTelephoneNumberParsingEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetTelephoneNumberParsingEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).telephoneNumberParsingEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetEnableInheritURIQueryComponent(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setEnableInheritURIQueryComponent(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetEnableInheritURIQueryComponent(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).enableInheritURIQueryComponent()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetServiceControlsEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setServiceControlsEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetServiceControlsEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).serviceControlsEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetImageControlsEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setImageControlsEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetImageControlsEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).imageControlsEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetGamepadsEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setGamepadsEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetGamepadsEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).gamepadsEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetMinimumZoomFontSize(_ preferencesRef: WKPreferencesRef?, _ size: Double) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setMinimumZoomFontSize(size)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetMinimumZoomFontSize(_ preferencesRef: WKPreferencesRef?) -> Double {
    WebKit.toImplCheckedPreferences(preferencesRef!).minimumZoomFontSize()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetVisibleDebugOverlayRegions(_ preferencesRef: WKPreferencesRef?, _ visibleRegions: WKDebugOverlayRegions) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setVisibleDebugOverlayRegions(visibleRegions)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetVisibleDebugOverlayRegions(_ preferencesRef: WKPreferencesRef?) -> WKDebugOverlayRegions {
    WebKit.toImplCheckedPreferences(preferencesRef!).visibleDebugOverlayRegions()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetMetaRefreshEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setHTTPEquivEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetMetaRefreshEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).httpEquivEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetHTTPEquivEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setHTTPEquivEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetHTTPEquivEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).httpEquivEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetAllowsAirPlayForMediaPlayback(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setAllowsAirPlayForMediaPlayback(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetAllowsAirPlayForMediaPlayback(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).allowsAirPlayForMediaPlayback()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetUserInterfaceDirectionPolicy(
    _ preferencesRef: WKPreferencesRef?,
    _ userInterfaceDirectionPolicy: _WKUserInterfaceDirectionPolicy
) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setUserInterfaceDirectionPolicy(UInt32(userInterfaceDirectionPolicy.rawValue))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetUserInterfaceDirectionPolicy(_ preferencesRef: WKPreferencesRef?) -> _WKUserInterfaceDirectionPolicy {
    _WKUserInterfaceDirectionPolicy(rawValue: WebKit.toImplCheckedPreferences(preferencesRef!).userInterfaceDirectionPolicy())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetResourceUsageOverlayVisible(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setResourceUsageOverlayVisible(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetResourceUsageOverlayVisible(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).resourceUsageOverlayVisible()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetMockCaptureDevicesEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setMockCaptureDevicesEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetMockCaptureDevicesEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).mockCaptureDevicesEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetGetUserMediaRequiresFocus(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setGetUserMediaRequiresFocus(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetGetUserMediaRequiresFocus(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).getUserMediaRequiresFocus()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetICECandidateFilteringEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setICECandidateFilteringEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetICECandidateFilteringEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).iceCandidateFilteringEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetEnumeratingAllNetworkInterfacesEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setEnumeratingAllNetworkInterfacesEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetEnumeratingAllNetworkInterfacesEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).enumeratingAllNetworkInterfacesEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetMediaCaptureRequiresSecureConnection(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setMediaCaptureRequiresSecureConnection(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetMediaCaptureRequiresSecureConnection(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).mediaCaptureRequiresSecureConnection()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetInactiveMediaCaptureStreamRepromptIntervalInMinutes(_ preferencesRef: WKPreferencesRef?, _ interval: Double) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setInactiveMediaCaptureStreamRepromptIntervalInMinutes(interval)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetInactiveMediaCaptureStreamRepromptIntervalInMinutes(_ preferencesRef: WKPreferencesRef?) -> Double {
    WebKit.toImplCheckedPreferences(preferencesRef!).inactiveMediaCaptureStreamRepromptIntervalInMinutes()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetDataTransferItemsEnabled(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setDataTransferItemsEnabled(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetDataTransferItemsEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).dataTransferItemsEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetCustomPasteboardDataEnabled(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setCustomPasteboardDataEnabled(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetCustomPasteboardDataEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).customPasteboardDataEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetWriteRichTextDataWhenCopyingOrDragging(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setWriteRichTextDataWhenCopyingOrDragging(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetWriteRichTextDataWhenCopyingOrDragging(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).writeRichTextDataWhenCopyingOrDragging()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetWebShareEnabled(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setWebShareEnabled(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetWebShareEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).webShareEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetDownloadAttributeEnabled(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setDownloadAttributeEnabled(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetDownloadAttributeEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).downloadAttributeEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetWebRTCPlatformCodecsInGPUProcessEnabled(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setWebRTCPlatformCodecsInGPUProcessEnabled(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetWebRTCPlatformCodecsInGPUProcessEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).webRTCPlatformCodecsInGPUProcessEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetIsAccessibilityIsolatedTreeEnabled(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setIsAccessibilityIsolatedTreeEnabled(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetIsAccessibilityIsolatedTreeEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).isAccessibilityIsolatedTreeEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetAllowsPictureInPictureMediaPlayback(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setAllowsPictureInPictureMediaPlayback(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetAllowsPictureInPictureMediaPlayback(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).allowsPictureInPictureMediaPlayback()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetApplePayEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).applePayEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetApplePayEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setApplePayEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetCSSTransformStyleSeparatedEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).cssTransformStyleSeparatedEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetCSSTransformStyleSeparatedEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setCSSTransformStyleSeparatedEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetApplePayCapabilityDisclosureAllowed(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).applePayCapabilityDisclosureAllowed()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetApplePayCapabilityDisclosureAllowed(_ preferencesRef: WKPreferencesRef?, _ allowed: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setApplePayCapabilityDisclosureAllowed(allowed)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetLinkPreloadEnabled(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setLinkPreloadEnabled(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetLinkPreloadEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).linkPreloadEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetMediaPreloadingEnabled(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setMediaPreloadingEnabled(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetMediaPreloadingEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).mediaPreloadingEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetExposeSpeakersEnabled(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setExposeSpeakersEnabled(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetExposeSpeakersEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).exposeSpeakersEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetLargeImageAsyncDecodingEnabled(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setLargeImageAsyncDecodingEnabled(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetLargeImageAsyncDecodingEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).largeImageAsyncDecodingEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetAnimatedImageAsyncDecodingEnabled(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setAnimatedImageAsyncDecodingEnabled(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetAnimatedImageAsyncDecodingEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).animatedImageAsyncDecodingEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetShouldSuppressKeyboardInputDuringProvisionalNavigation(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setShouldSuppressTextInputFromEditingDuringProvisionalNavigation(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetShouldSuppressKeyboardInputDuringProvisionalNavigation(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).shouldSuppressTextInputFromEditingDuringProvisionalNavigation()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetMediaUserGestureInheritsFromDocument(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setMediaUserGestureInheritsFromDocument(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetMediaUserGestureInheritsFromDocument(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).mediaUserGestureInheritsFromDocument()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetMediaContentTypesRequiringHardwareSupport(_ preferencesRef: WKPreferencesRef?, _ codecs: WKStringRef?) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setMediaContentTypesRequiringHardwareSupport(WebKit.toWTFString(codecs))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesCopyMediaContentTypesRequiringHardwareSupport(_ preferencesRef: WKPreferencesRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WebKit.toImplCheckedPreferences(preferencesRef!).mediaContentTypesRequiringHardwareSupport())
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetLegacyEncryptedMediaAPIEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).legacyEncryptedMediaAPIEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetLegacyEncryptedMediaAPIEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setLegacyEncryptedMediaAPIEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetAllowMediaContentTypesRequiringHardwareSupportAsFallback(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).allowMediaContentTypesRequiringHardwareSupportAsFallback()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetAllowMediaContentTypesRequiringHardwareSupportAsFallback(_ preferencesRef: WKPreferencesRef?, _ allow: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setAllowMediaContentTypesRequiringHardwareSupportAsFallback(allow)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetShouldAllowUserInstalledFonts(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setShouldAllowUserInstalledFonts(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetShouldAllowUserInstalledFonts(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).shouldAllowUserInstalledFonts()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetMediaCapabilitiesEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setMediaCapabilitiesEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetMediaCapabilitiesEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).mediaCapabilitiesEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetColorFilterEnabled(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setColorFilterEnabled(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetColorFilterEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).colorFilterEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetProcessSwapOnNavigationEnabled(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setProcessSwapOnCrossSiteNavigationEnabled(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetProcessSwapOnNavigationEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).processSwapOnCrossSiteNavigationEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetPunchOutWhiteBackgroundsInDarkMode(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setPunchOutWhiteBackgroundsInDarkMode(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetPunchOutWhiteBackgroundsInDarkMode(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).punchOutWhiteBackgroundsInDarkMode()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetBoolValueForKeyForTesting(_ preferencesRef: WKPreferencesRef?, _ key: WKStringRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).boolValueForKeyForSwift(WebKit.toWTFString(key))
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetCaptureAudioInUIProcessEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetCaptureAudioInUIProcessEnabled(_: WKPreferencesRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetCaptureAudioInGPUProcessEnabled(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setCaptureAudioInGPUProcessEnabled(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetCaptureAudioInGPUProcessEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).captureAudioInGPUProcessEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetCaptureVideoInUIProcessEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetCaptureVideoInUIProcessEnabled(_: WKPreferencesRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetCaptureVideoInGPUProcessEnabled(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setCaptureVideoInGPUProcessEnabled(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetCaptureVideoInGPUProcessEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).captureVideoInGPUProcessEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetVP9DecoderEnabled(_ preferencesRef: WKPreferencesRef?, _ flag: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setVP9DecoderEnabled(flag)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetVP9DecoderEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).vp9DecoderEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetRemotePlaybackEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).remotePlaybackEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetRemotePlaybackEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setRemotePlaybackEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetShouldUseServiceWorkerShortTimeout(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).shouldUseServiceWorkerShortTimeout()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetShouldUseServiceWorkerShortTimeout(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setShouldUseServiceWorkerShortTimeout(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetRequestVideoFrameCallbackEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
    WebKit.toImplCheckedPreferences(preferencesRef!).setRequestVideoFrameCallbackEnabled(enabled)
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetRequestVideoFrameCallbackEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    WebKit.toImplCheckedPreferences(preferencesRef!).requestVideoFrameCallbackEnabled()
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetCSSOMViewScrollingAPIEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetCSSOMViewScrollingAPIEnabled(_: WKPreferencesRef?) -> Bool {
    true
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetHyperlinkAuditingEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetHyperlinkAuditingEnabled(_: WKPreferencesRef?) -> Bool {
    true
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetDNSPrefetchingEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetDNSPrefetchingEnabled(_: WKPreferencesRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetRestrictedHTTPResponseAccess(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetRestrictedHTTPResponseAccess(_: WKPreferencesRef?) -> Bool {
    true
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetPluginsEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetPluginsEnabled(_: WKPreferencesRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetSubpixelAntialiasedLayerTextEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetSubpixelAntialiasedLayerTextEnabled(_: WKPreferencesRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetPageCacheSupportsPlugins(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetPageCacheSupportsPlugins(_: WKPreferencesRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetAsynchronousPluginInitializationEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetAsynchronousPluginInitializationEnabled(_: WKPreferencesRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetAsynchronousPluginInitializationEnabledForAllPlugins(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetAsynchronousPluginInitializationEnabledForAllPlugins(_: WKPreferencesRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetArtificialPluginInitializationDelayEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetArtificialPluginInitializationDelayEnabled(_: WKPreferencesRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetPlugInSnapshottingEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetPlugInSnapshottingEnabled(_: WKPreferencesRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetPluginSandboxProfilesEnabledForAllPlugins(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetPluginSandboxProfilesEnabledForAllPlugins(_: WKPreferencesRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetSnapshotAllPlugIns(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetSnapshotAllPlugIns(_: WKPreferencesRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetAutostartOriginPlugInSnapshottingEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetAutostartOriginPlugInSnapshottingEnabled(_: WKPreferencesRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetPrimaryPlugInSnapshotDetectionEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetPrimaryPlugInSnapshotDetectionEnabled(_: WKPreferencesRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetAllowCrossOriginSubresourcesToAskForCredentials(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetAllowCrossOriginSubresourcesToAskForCredentials(_: WKPreferencesRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetPaintTimingEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetPaintTimingEnabled(_: WKPreferencesRef?) -> Bool {
    true
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetRequestAnimationFrameEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetRequestAnimationFrameEnabled(_: WKPreferencesRef?) -> Bool {
    true
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetAVFoundationNSURLSessionEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetAVFoundationNSURLSessionEnabled(_: WKPreferencesRef?) -> Bool {
    true
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetStorageAccessAPIEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetStorageAccessAPIEnabled(_: WKPreferencesRef?) -> Bool {
    true
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetPrivateBrowsingEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetPrivateBrowsingEnabled(_: WKPreferencesRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetIgnoreViewportScalingConstraints(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetIgnoreViewportScalingConstraints(_: WKPreferencesRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetKeygenElementEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetKeygenElementEnabled(_: WKPreferencesRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetNewBlockInsideInlineModelEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetNewBlockInsideInlineModelEnabled(_: WKPreferencesRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetLongMousePressEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetLongMousePressEnabled(_: WKPreferencesRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetAntialiasedFontDilationEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetAntialiasedFontDilationEnabled(_: WKPreferencesRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetHixie76WebSocketProtocolEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetHixie76WebSocketProtocolEnabled(_: WKPreferencesRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetFetchAPIEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetFetchAPIEnabled(_: WKPreferencesRef?) -> Bool {
    true
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetFetchAPIKeepAliveEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetFetchAPIKeepAliveEnabled(_: WKPreferencesRef?) -> Bool {
    true
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetIntersectionObserverEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetIntersectionObserverEnabled(_: WKPreferencesRef?) -> Bool {
    true
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetIsSecureContextAttributeEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetIsSecureContextAttributeEnabled(_: WKPreferencesRef?) -> Bool {
    true
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetUserTimingEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetUserTimingEnabled(_: WKPreferencesRef?) -> Bool {
    true
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetResourceTimingEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetResourceTimingEnabled(_: WKPreferencesRef?) -> Bool {
    true
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetCrossOriginResourcePolicyEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetCrossOriginResourcePolicyEnabled(_: WKPreferencesRef?) -> Bool {
    true
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetSubpixelCSSOMElementMetricsEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetSubpixelCSSOMElementMetricsEnabled(_: WKPreferencesRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetHighlightAPIEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetHighlightAPIEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    true
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetWebSQLDisabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetWebSQLDisabled(_: WKPreferencesRef?) -> Bool {
    true
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetXSSAuditorEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetXSSAuditorEnabled(_: WKPreferencesRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetJavaEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetJavaEnabled(_: WKPreferencesRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetPaginateDuringLayoutEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetPaginateDuringLayoutEnabled(_: WKPreferencesRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetLoadsSiteIconsIgnoringImageLoadingPreference(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetLoadsSiteIconsIgnoringImageLoadingPreference(_: WKPreferencesRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetMenuItemElementEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetMenuItemElementEnabled(_: WKPreferencesRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetSyntheticEditingCommandsEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetSyntheticEditingCommandsEnabled(_: WKPreferencesRef?) -> Bool {
    true
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetReferrerPolicyAttributeEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetReferrerPolicyAttributeEnabled(_: WKPreferencesRef?) -> Bool {
    true
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetServerTimingEnabled(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetServerTimingEnabled(_: WKPreferencesRef?) -> Bool {
    true
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetMediaStreamEnabled(_ preferencesRef: WKPreferencesRef?, _ enabled: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetMediaStreamEnabled(_ preferencesRef: WKPreferencesRef?) -> Bool {
    true
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetForceFTPDirectoryListings(_: WKPreferencesRef?, _: Bool) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesGetForceFTPDirectoryListings(_: WKPreferencesRef?) -> Bool {
    false
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesSetFTPDirectoryTemplatePath(_: WKPreferencesRef?, _: WKStringRef?) {
}

// swift-format-ignore: AlwaysUseLowerCamelCase, AllPublicDeclarationsHaveDocumentation, NeverForceUnwrap
@c
@implementation
public func WKPreferencesCopyFTPDirectoryTemplatePath(_: WKPreferencesRef?) -> WKStringRef? {
    WebKit.toCopiedAPI(WTF.String())
}
