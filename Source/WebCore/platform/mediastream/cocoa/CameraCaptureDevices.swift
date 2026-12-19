// Copyright (C) 2013-2022 Apple Inc. All rights reserved.
// Copyright (C) 2013-2026 Apple Inc. All rights reserved.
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

#if ENABLE_WEBCORE_SWIFT && ENABLE_MEDIA_STREAM && HAVE_AVCAPTUREDEVICE

import AVFoundation
import Dispatch
import Foundation
import Synchronization
import WebCore_Private.Core.CaptureDevice
import WebCore_Private.Core.CaptureSourceSupport

// The cameras (AVCaptureDeviceManager): their list, which AVFoundation's discovery sessions and notifications refresh, and
// which AVCaptureDeviceManager reads by index. The discovery runs on a queue of its own, as AVFoundation may take long to
// answer, and the list is used on the main thread.

private struct CameraCaptureDeviceRecord: Sendable {
    let persistentID: Swift.String
    let label: Swift.String
    let isEnabled: Bool
    let isDefault: Bool
    let isEphemeral: Bool
}

private func isVideoDevice(_ device: AVCaptureDevice) -> Bool {
    device.hasMediaType(AVFoundationSoftLink.AVMediaTypeVideo) || device.hasMediaType(AVFoundationSoftLink.AVMediaTypeMuxed)
}

private func isAvailable(_ device: AVCaptureDevice) -> Bool {
    if !device.isConnected {
        return false
    }
    #if WTF_PLATFORM_MAC
    if device.isSuspended {
        return false
    }
    #endif
    return true
}

private func record(for device: AVCaptureDevice, isDefault: Bool = false) -> CameraCaptureDeviceRecord {
    var isEphemeral = false
    #if HAVE_CONTINUITY_CAMERA
    isEphemeral = device.isContinuityCamera && !(AVFoundationClass.AVCaptureDevice.systemPreferredCamera?.isEqual(device) ?? false)
    #endif
    return CameraCaptureDeviceRecord(
        persistentID: device.uniqueID,
        label: device.localizedName,
        isEnabled: isAvailable(device),
        isDefault: isDefault,
        isEphemeral: isEphemeral
    )
}

// The cameras that discovery finds, as objects: the SDK types them [AVCaptureDevice], and an array of that type needs the
// class object of a framework that is soft-linked.
private func currentCameras() -> [NSObject] {
    let session = AVFoundationClass.AVCaptureDeviceDiscoverySession.init(
        deviceTypes: cameraCaptureDeviceTypeList,
        mediaType: AVFoundationSoftLink.AVMediaTypeVideo,
        position: .unspecified
    )
    guard let devices = AVFoundationMember.devices(of: session)?.devices else {
        return []
    }
    return devices.compactMap { $0 as? NSObject }
}

private func cameraDevice(_ object: NSObject) -> AVCaptureDevice? {
    AVFoundationClass.cast(object, to: AVFoundationClass.AVCaptureDevice)
}

private func frontVideoCamera(in objects: [NSObject]) -> AVCaptureDevice? {
    for object in objects {
        if let device = cameraDevice(object), isVideoDevice(device), device.position == .front {
            return device
        }
    }
    return nil
}

private func defaultVideoDevice(in currentDevices: [NSObject]) -> AVCaptureDevice? {
    #if HAVE_CONTINUITY_CAMERA && !targetEnvironment(simulator)
    let defaultDevice = AVFoundationClass.AVCaptureDevice.systemPreferredCamera
    #else
    let defaultDevice = AVFoundationClass.AVCaptureDevice.default(for: AVFoundationSoftLink.AVMediaTypeVideo)
    #endif

    #if WTF_PLATFORM_IOS || WTF_PLATFORM_VISION
    #if HAVE_CONTINUITY_CAMERA && !targetEnvironment(simulator)
    if defaultDevice != nil {
        return defaultDevice
    }
    #endif
    if defaultDevice?.position == .front {
        return defaultDevice
    }
    return frontVideoCamera(in: currentDevices)
    #else
    return defaultDevice
    #endif
}

private func haveDeviceChanges(_ oldDevices: [CameraCaptureDeviceRecord], _ newDevices: [CameraCaptureDeviceRecord]) -> Bool {
    if oldDevices.count != newDevices.count {
        return true
    }
    for (oldDevice, newDevice) in zip(oldDevices, newDevices)
    where oldDevice.persistentID != newDevice.persistentID || oldDevice.isEnabled != newDevice.isEnabled {
        return true
    }
    return false
}

// A class object is an NSObject, which key-value observing takes: the root metaclass inherits from NSObject.
private func classObject(_ type: AnyClass) -> NSObject {
    guard let object = (type as AnyObject) as? NSObject else {
        preconditionFailure("A class object is an NSObject")
    }
    return object
}

// The string-key KVO registration, with no context: Swift's typed KVO would name the observed class.
private func addKeyValueObserver(_ observer: NSObject, to object: NSObject, keyPath: Swift.String) {
    // Safety: the context is nil, and observeValue(forKeyPath:) reads none.
    unsafe object.addObserver(observer, forKeyPath: keyPath, options: .new, context: nil)
}

private func removeKeyValueObserver(_ observer: NSObject, from object: NSObject, keyPath: Swift.String) {
    object.removeObserver(observer, forKeyPath: keyPath)
}

private struct CameraCaptureDeviceState {
    var wasInitializationStarted = false
    var isInitialized = false
    var devices: [CameraCaptureDeviceRecord] = []
    var generation: UInt64 = 0
}

private final class CameraCaptureDeviceObserver: NSObject, Sendable {
    @objc
    func deviceConnectedDidChange(_ notification: Notification) {
        cameraCaptureDevices.refreshOnMainThread()
    }

    override func observeValue(
        forKeyPath keyPath: Swift.String?,
        of object: Any?,
        change: [NSKeyValueChangeKey: Any]?,
        context: UnsafeMutableRawPointer?
    ) {
        if keyPath == "suspended" || keyPath == "systemPreferredCamera" || keyPath == "devices" {
            cameraCaptureDevices.refreshOnMainThread()
        }
    }
}

private final class CameraCaptureDevices: Sendable {
    private let state = Mutex(CameraCaptureDeviceState())
    // The cameras that are observed for their suspension, used on the queue only.
    private let observedDevices = Mutex<[NSObject]>([])
    private let observer = CameraCaptureDeviceObserver()
    private let queue = DispatchQueue(label: "com.apple.WebKit.AVCaptureDeviceManager")

    func initializeIfNeeded() {
        let wasStarted = state.withLock { state in
            let wasStarted = state.wasInitializationStarted
            state.wasInitializationStarted = true
            return wasStarted
        }
        if wasStarted {
            return
        }
        registerForDeviceNotifications()
        setUserPreferredCamera {
            self.refresh(isInitialization: true)
        }
    }

    private func registerForDeviceNotifications() {
        for name in [
            AVFoundationSoftLink.AVCaptureDeviceWasConnectedNotification, AVFoundationSoftLink.AVCaptureDeviceWasDisconnectedNotification,
        ] {
            NotificationCenter.default.addObserver(
                observer,
                selector: #selector(CameraCaptureDeviceObserver.deviceConnectedDidChange(_:)),
                name: name,
                object: nil
            )
        }
        addKeyValueObserver(observer, to: classObject(AVFoundationClass.AVCaptureDevice), keyPath: "systemPreferredCamera")
        addKeyValueObserver(observer, to: classObject(AVFoundationClass.AVCaptureDeviceDiscoverySession), keyPath: "devices")
    }

    // Makes the front camera the one that the system prefers, on iOS, then runs the completion on the main thread.
    private func setUserPreferredCamera(completion: @escaping @Sendable () -> Void) {
        #if WTF_PLATFORM_IOS_FAMILY
        if classObject(AVFoundationClass.AVCaptureDevice).responds(to: NSSelectorFromString("setUserPreferredCamera:")) {
            queue.async {
                if let frontCamera = frontVideoCamera(in: currentCameras()) {
                    AVFoundationClass.AVCaptureDevice.userPreferredCamera = frontCamera
                }
                DispatchQueue.main.async(execute: completion)
            }
            return
        }
        #endif
        completion()
    }

    func refreshOnMainThread() {
        DispatchQueue.main.async {
            self.refresh(isInitialization: false)
        }
    }

    private func refresh(isInitialization: Bool) {
        queue.async {
            let devices = self.retrieveDevices()
            DispatchQueue.main.async {
                self.processRefreshed(devices, isInitialization: isInitialization)
            }
        }
    }

    // Runs on the queue. The devices are found inside the lock, since the observed devices take them in.
    private func retrieveDevices() -> [CameraCaptureDeviceRecord] {
        observedDevices.withLock { observed in
            let currentDevices = currentCameras()

            let defaultDevice = defaultVideoDevice(in: currentDevices)
            var devices: [CameraCaptureDeviceRecord] = []
            if let defaultDevice {
                devices.append(record(for: defaultDevice, isDefault: true))
            }
            for object in currentDevices {
                if let device = cameraDevice(object), isVideoDevice(device), device.uniqueID != defaultDevice?.uniqueID {
                    devices.append(record(for: device))
                }
            }

            let removedDevices = observed.filter { !currentDevices.contains($0) }
            for object in removedDevices {
                removeKeyValueObserver(observer, from: object, keyPath: "suspended")
            }
            observed.removeAll { removedDevices.contains($0) }

            for object in currentDevices {
                if let device = cameraDevice(object), isVideoDevice(device), !observed.contains(object) {
                    addKeyValueObserver(observer, to: object, keyPath: "suspended")
                    observed.append(object)
                }
            }
            return devices
        }
    }

    private func processRefreshed(_ devices: [CameraCaptureDeviceRecord], isInitialization: Bool) {
        precondition(WTF.isMainThread())
        let (didChange, wasInitialized) = state.withLock { state in
            let didChange = haveDeviceChanges(state.devices, devices)
            if didChange {
                state.devices = devices
                state.generation &+= 1
            }
            let wasInitialized = state.isInitialized
            state.isInitialized = wasInitialized || isInitialization
            return (didChange, wasInitialized)
        }
        if isInitialization {
            WebCore.captureDevicesDidInitialize()
        } else if didChange && wasInitialized {
            WebCore.captureDevicesDidChange()
        }
    }

    func currentGeneration() -> UInt64 {
        state.withLock { $0.generation }
    }

    func list() -> [CameraCaptureDeviceRecord] {
        state.withLock { $0.devices }
    }
}

private let cameraCaptureDevices = CameraCaptureDevices()

// MARK: The C++ API

// Starts the list, once: AVCaptureDeviceManager calls captureDevicesDidInitialize() when it is there.
@_expose(Cxx)
func cameraCaptureDevicesInitialize() {
    cameraCaptureDevices.initializeIfNeeded()
}

// The list's version, which changes when the list does.
@_expose(Cxx)
func cameraCaptureDevicesGeneration() -> UInt64 {
    cameraCaptureDevices.currentGeneration()
}

@_expose(Cxx)
func cameraCaptureDeviceCount() -> UInt32 {
    UInt32(cameraCaptureDevices.list().count)
}

// The camera at index, as a CaptureDevice.
@_expose(Cxx)
func cameraCaptureDevice(_ index: UInt32) -> WebCore.CaptureDevice {
    let list = cameraCaptureDevices.list()
    precondition(Int(index) < list.count)
    let device = list[Int(index)]
    return WebCore.CaptureDevice(
        WTF.String(device.persistentID as CFString),
        .Camera,
        WTF.String(device.label as CFString),
        WTF.String(),
        device.isEnabled,
        device.isDefault,
        false,
        device.isEphemeral
    )
}

#endif // ENABLE_WEBCORE_SWIFT && ENABLE_MEDIA_STREAM && HAVE_AVCAPTUREDEVICE
