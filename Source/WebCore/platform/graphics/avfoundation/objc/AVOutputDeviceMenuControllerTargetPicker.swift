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

internal import Dispatch
internal import Foundation
internal import Synchronization
internal import pal.spi.cocoa.AVKitSPI

/// A block from C++ that runs the picker's own code, through a weak pointer to the picker.
///
/// Only the helper's main-thread hop calls it.
typealias MenuControllerAction = @convention(block) () -> Void

/// Observes the menu controller's two availability properties with block KVO.
///
/// Each change hops to the main thread first and only there runs a block, which keeps the helper alive across the hop
/// as the C++ helper's lambda did and never holds the picker. The mutex holds each block, so no Swift code reaches one
/// off the hop, and the picker's destructor empties it first.
@objc(WebAVOutputDeviceMenuControllerHelper)
final class WebAVOutputDeviceMenuControllerHelper: NSObject, Sendable {
    private let availableDevicesChanged: Mutex<MenuControllerAction?>
    private let currentDeviceChanged: Mutex<MenuControllerAction?>
    private let observations = Mutex<[NSKeyValueObservation]>([])

    @objc
    init(
        availableDevicesChanged: sending @escaping MenuControllerAction,
        currentDeviceChanged: sending @escaping MenuControllerAction
    ) {
        self.availableDevicesChanged = Mutex(availableDevicesChanged)
        self.currentDeviceChanged = Mutex(currentDeviceChanged)
        super.init()
    }

    /// Drops the blocks: the picker's destructor calls it first, so no later change reaches the picker.
    @objc
    func clearCallback() {
        availableDevicesChanged.withLock { $0 = nil }
        currentDeviceChanged.withLock { $0 = nil }
    }

    @objc
    func stopObserving() {
        observations.withLock { observations in
            for observation in observations {
                observation.invalidate()
            }
            observations = []
        }
    }

    @objc
    func observe(_ controller: AVOutputDeviceMenuController) {
        let available = controller.observe(\.isExternalOutputDeviceAvailable, options: [.new]) { [weak self] _, _ in
            guard let self else {
                return
            }
            DispatchQueue.main.async { self.availableDevicesChanged.withLock { $0?() } }
        }
        let picked = controller.observe(\.isExternalOutputDevicePicked, options: [.new]) { [weak self] _, _ in
            guard let self else {
                return
            }
            DispatchQueue.main.async { self.currentDeviceChanged.withLock { $0?() } }
        }
        observations.withLock { $0 = [available, picked] }
    }
}
