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

internal import AVKit
internal import Dispatch
internal import Foundation
internal import Synchronization

/// A block from C++ that runs the picker's own code, through a weak pointer to the picker.
///
/// Only the helper's main-thread hop calls it.
typealias PickerAction = @convention(block) () -> Void

/// Receives the route picker view's delegate call and the output-device notifications.
///
/// Each callback hops to the main thread first and only there runs a block, which keeps the helper alive across the hop
/// as the C++ helper's lambdas did and never holds the picker. The mutex holds each block, so no Swift code reaches one
/// off the hop, and the picker's destructor empties it first.
@objc(WebAVRoutePickerViewHelper)
final class WebAVRoutePickerViewHelper: NSObject, AVRoutePickerViewDelegate, Sendable {
    private let dismissed: Mutex<PickerAction?>
    private let currentDeviceChanged: Mutex<PickerAction?>
    private let availableDevicesChanged: Mutex<PickerAction?>
    private let outputDevicesChangedName: Swift.String
    private let multipleRoutesChangedName: Swift.String

    @objc
    init(
        outputDevicesChangedName: Swift.String,
        multipleRoutesChangedName: Swift.String,
        dismissed: sending @escaping PickerAction,
        currentDeviceChanged: sending @escaping PickerAction,
        availableDevicesChanged: sending @escaping PickerAction
    ) {
        self.outputDevicesChangedName = outputDevicesChangedName
        self.multipleRoutesChangedName = multipleRoutesChangedName
        self.dismissed = Mutex(dismissed)
        self.currentDeviceChanged = Mutex(currentDeviceChanged)
        self.availableDevicesChanged = Mutex(availableDevicesChanged)
        super.init()
    }

    /// Drops the blocks: the picker's destructor calls it first, so no later callback reaches the picker.
    @objc
    func clearCallback() {
        dismissed.withLock { $0 = nil }
        currentDeviceChanged.withLock { $0 = nil }
        availableDevicesChanged.withLock { $0 = nil }
    }

    func routePickerViewDidEndPresentingRoutes(_ routePickerView: AVRoutePickerView) {
        DispatchQueue.main.async { self.dismissed.withLock { $0?() } }
    }

    @objc
    func notificationHandler(_ notification: Notification) {
        let name = notification.name.rawValue
        DispatchQueue.main.async { self.handle(name) }
    }

    private func handle(_ name: Swift.String) {
        if name == outputDevicesChangedName {
            currentDeviceChanged.withLock { $0?() }
        } else if name == multipleRoutesChangedName {
            availableDevicesChanged.withLock { $0?() }
        }
    }
}
