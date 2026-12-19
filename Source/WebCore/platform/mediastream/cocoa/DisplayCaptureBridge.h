/*
 * Copyright (C) 2017-2022 Apple Inc. All rights reserved.
 * Copyright (C) 2021-2026 Apple Inc. All rights reserved.
 * Copyright (C) 2022-2023 Apple Inc. All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. ``AS IS'' AND ANY
 * EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
 * CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
 * EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
 * PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
 * PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
 * OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
 * OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

#pragma once

#include <wtf/Platform.h>
#if ENABLE(MEDIA_STREAM) && PLATFORM(COCOA)

#include <WebCore/DisplayCapturePromptType.h>
#include <WebCore/MockVideoSourceHandle.h>
#include <cstdint>
#include <wtf/SwiftBridging.h>
#include <wtf/text/WTFString.h>

OBJC_CLASS NSString;

// What the C++ and DisplayCaptureSource.swift's display captures share: the plain values of a display, the mock
// displays that MockRealtimeMediaSourceCenter.cpp describes, and ScreenCaptureKit's prompt.

namespace WebCore {

// What a display capture captures, with the values of DisplaySurfaceType.
enum class DisplayCaptureSurface : uint8_t {
    Monitor = 0,
    Window = 1,
    Browser = 3,
};

struct DisplayCaptureSize {
    int32_t width { 0 };
    int32_t height { 0 };
};

struct DisplayCaptureFloatSize {
    float width { 0 };
    float height { 0 };
};

struct DisplayCaptureFloatRect {
    float x { 0 };
    float y { 0 };
    float width { 0 };
    float height { 0 };
};

// A mock display: what it draws, what it captures and its size.
struct MockDisplayDescription {
    MockVideoSourceDescription video;
    DisplayCaptureSurface surface { DisplayCaptureSurface::Monitor };
    int32_t width { 0 };
    int32_t height { 0 };
};

// The mock display of a handle from mockDeviceHandle() (MockVideoSourceHandle.h), if it is one (implemented by
// MockRealtimeMediaSourceCenter.cpp).
struct MockDisplayLookup {
    MockDisplayDescription display;
    bool found { false };
};
SWIFT_MAIN_ACTOR MockDisplayLookup mockDisplay(uint64_t deviceHandle);

enum class DisplayCaptureSourceEvent : uint8_t {
    CaptureFailed,
    ConfigurationChanged,
    // The capturer is ready, after whenReady(): it has its first frame.
    Ready,
};

class SWIFT_PRIVATE_FILEID("WebCore/DisplayCaptureSource.swift") MockDisplayCapture {
public:
    // The latest mock display source changes to the screen or window description, of its kind.
    static void triggerConfigurationChange(MockDisplayDescription screen, MockDisplayDescription window);
};

#if HAVE(SCREEN_CAPTURE_KIT)
// The getDisplayMedia prompt, through ScreenCaptureKit's content sharing picker. ScreenCaptureKitSharingSessionManager
// holds the prompt's completion handler and gets the result through screenCaptureKitPromptDidComplete().
class ScreenCaptureKitSharingSession {
public:
    // Whether ScreenCaptureKit loads.
    static bool isFrameworkAvailable();
    // Whether ScreenCaptureKit has the content sharing picker.
    static bool isPickerAvailable();
    static void prompt(DisplayCapturePromptType);
    // Selects the window with this ID, without the picker. The result comes through screenCaptureKitPromptDidComplete()
    // asynchronously, after a pending prompt completes with nothing.
    static void selectWindowForCapture(uint32_t windowID);
    static void cancelPrompt();
};

// Implemented by ScreenCaptureKitSharingSessionManager.mm. The prompt picked nothing (!hasDevice), or a browser tab or
// a window with this ID and title, or a display with this ID.
void screenCaptureKitPromptDidComplete(bool hasDevice, DisplayCaptureSurface, uint32_t deviceID, NSString * WTF_NULLABLE title);
#endif

} // namespace WebCore

#endif // ENABLE(MEDIA_STREAM) && PLATFORM(COCOA)
