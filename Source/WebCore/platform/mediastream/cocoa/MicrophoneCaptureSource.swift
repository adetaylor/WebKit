// Copyright (C) 2016-2025 Apple Inc. All rights reserved.
// Copyright (C) 2017-2022 Apple Inc. All rights reserved.
// Copyright (C) 2017-2023 Apple Inc. All rights reserved.
// Copyright (C) 2019 Apple Inc. All rights reserved.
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

#if ENABLE_WEBCORE_SWIFT && ENABLE_MEDIA_STREAM

// A microphone source of the GPU process, over a capture unit's controller (AudioCaptureController.swift), of which it is
// a Swift client. CoreAudioCaptureUnit does for the units what needs C++: the capture devices, and iOS's status bar while in
// the background.

public import CoreAudio
import Dispatch
import WebCore_Private.Core.CaptureSourceDecisions
import WebCore_Private.Core.CoreAudioCaptureUnit
import WebCore_Private.Core.MockVideoSourceHandle

// MARK: Sinks

// A sink of a GPU-process microphone (WebCore::AudioCaptureSink, for Swift). A producer stores the microphone's quanta of
// its format into the ring that its owner attaches by identifier, until it is invalidated, which waits for the IO thread
// to finish with the ring; its owner keeps the ring until then. A peak keeps the largest sample magnitude. A facade's hands
// the quanta to a CaptureSourceFacade, which copies them into a sample buffer of the format it is given here.
@_spi(WebKitGPU) @MainActor public final class MicrophoneSink {
    public let identifier: UInt64
    public let format: AudioStreamBasicDescription
    // The first stored frame's time, once, as a time value and scale.
    public var startedHandler: (@MainActor (Int64, UInt32) -> Void)?
    // The microphone's quanta have another format, which needs another sink and ring.
    public var formatChangedHandler: (@MainActor () -> Void)?
    private var hasNotifiedStart = false
    private var isValid = true
    // A facade's sink, nil for the others; its identifier is 0.
    let facadeSink: WebCore.CaptureSourceSink?
    // The ring and semaphore that attach(ring:semaphore:frameChunkSize:) attached, which the producer may use until the sink
    // is invalidated.
    var ringOwners: (SharedAudioProducerRing, AudioSemaphoreRight)?

    private init(isProducer: Bool, format: AudioStreamBasicDescription) {
        self.format = format
        facadeSink = nil
        identifier = addCaptureSink(CaptureSink(isProducer: isProducer, format: format))
    }

    private init(facadeSink: WebCore.CaptureSourceSink) {
        format = AudioStreamBasicDescription()
        self.facadeSink = facadeSink
        // No capture sink: the controller hands the facade's sink to the unit's snapshot, and no table entry has identifier 0.
        identifier = 0
    }

    public convenience init(format: AudioStreamBasicDescription) {
        self.init(isProducer: true, format: format)
    }

    public static func peak() -> MicrophoneSink {
        MicrophoneSink(isProducer: false, format: AudioStreamBasicDescription())
    }

    static func facade(_ sink: WebCore.CaptureSourceSink) -> MicrophoneSink {
        MicrophoneSink(facadeSink: sink)
    }

    // A peak's largest sample magnitude since the last call.
    public func takePeak() -> Float {
        captureSink(identifier)?.takePeak() ?? 0
    }

    isolated deinit {
        invalidate()
    }

    public func invalidate() {
        guard isValid else {
            return
        }
        isValid = false
        removeCaptureSink(identifier)?.detachRing()
    }

    func setEnabled(_ value: Bool) {
        captureSink(identifier)?.setEnabled(value)
    }

    func notifyStartedIfNeeded() {
        guard !hasNotifiedStart, let status = captureSink(identifier)?.status(), status.hasStartTime else {
            return
        }
        hasNotifiedStart = true
        startedHandler?(status.startTimeValue, status.startTimeScale)
    }

    func notifyFormatChanged() {
        formatChangedHandler?()
    }

    // A facade's: the format and size of the quanta, before the first, or none, which drops them.
    func setFacadeFormat(_ format: AudioStreamBasicDescription?, maximumFrameCount: UInt32) {
        guard let facadeSink else {
            return
        }
        if let format {
            facadeSink.setMicrophoneFormat(format, maximumFrameCount)
        } else {
            facadeSink.clearMicrophoneFormat()
        }
    }
}

private func sameFormat(_ a: AudioStreamBasicDescription, _ b: AudioStreamBasicDescription) -> Bool {
    a.mSampleRate == b.mSampleRate && a.mFormatID == b.mFormatID && a.mFormatFlags == b.mFormatFlags
        && a.mBytesPerPacket == b.mBytesPerPacket && a.mFramesPerPacket == b.mFramesPerPacket
        && a.mBytesPerFrame == b.mBytesPerFrame && a.mChannelsPerFrame == b.mChannelsPerFrame
        && a.mBitsPerChannel == b.mBitsPerChannel
}

// MARK: Source

@MainActor
final class MicrophoneCaptureBackend: CaptureSourceBackend, AudioCaptureControllerClient {
    weak var source: CaptureSource?
    private var controllerIdentifier: UInt64
#if os(macOS)
    // A unit without echo cancellation, which this releases.
    private var ownsController = false
#endif
    private let captureDeviceID: UInt32
    // A mock's echo cancellation, which it can't change.
    private let echoCancellationCapability: Bool?
    private var canResumeAfterInterruption = true
    private var shouldInitializeAudioUnit = true
    private var isChangingEchoCancellation = false
    private var hasStartedProducingData = false
    private var sinks: [MicrophoneSink] = []

    init(captureDeviceID: UInt32, echoCancellationCapability: Bool?) {
        controllerIdentifier = audioCaptureDefaultController().identifier
        self.captureDeviceID = captureDeviceID
        self.echoCancellationCapability = echoCancellationCapability
    }

    isolated deinit {
        controller?.removeClient(self)
#if os(macOS)
        if ownsController {
            audioCaptureReleaseController(controllerIdentifier)
        }
#endif
    }

    private var controller: AudioCaptureController? {
        audioCaptureController(controllerIdentifier)
    }

    private var controllerState: AudioCaptureControllerState {
        controller?.state ?? AudioCaptureControllerState()
    }

    // The unit is reset for a new capture.
    func initialize(_ source: CaptureSource) {
        self.source = source
        controller?.prepareForNewCapture()
        let state = controllerState
        source.initialize(volume: state.volume, sampleRate: state.sampleRate, echoCancellation: echoCancellationCapability ?? state.enableEchoCancellation)
    }

#if os(macOS)
    private func useController(withEchoCancellation echoCancellation: Bool) {
        if ownsController {
            audioCaptureReleaseController(controllerIdentifier)
        }
        ownsController = !echoCancellation
        let controller = echoCancellation ? audioCaptureDefaultController() : audioCaptureCreateControllerWithoutEchoCancellation()
        controllerIdentifier = controller.identifier
    }
#endif

    // Once per capture, before the first start: the controller, the capture device and the unit's settings.
    private func initializeToStartProducingData() {
        guard shouldInitializeAudioUnit, let source else {
            return
        }
        shouldInitializeAudioUnit = false

#if os(macOS)
        if source.echoCancellation != controllerState.enableEchoCancellation {
            useController(withEchoCancellation: source.echoCancellation)
        }
#endif
        guard let controller else {
            return
        }
        // The client goes first, as changing the capture device can reconfigure the unit.
        controller.addClient(self)
        controller.setCaptureDevice(source.persistentID, captureDeviceID, isDefault: source.device.isDefault)

        let state = controller.state
        let shouldReconfigure = source.echoCancellation != state.enableEchoCancellation || source.sampleRate != state.sampleRate || source.volume != state.volume
#if !os(macOS)
        controller.setEnableEchoCancellation(source.echoCancellation)
#endif
        controller.setSampleRate(Int(source.sampleRate))
        controller.setVolume(source.volume)
        if shouldReconfigure {
            controller.reconfigure()
        }
    }

    // MARK: CaptureSourceBackend

    func startProducingData() {
        canResumeAfterInterruption = true
        initializeToStartProducingData()
        guard let controller else {
            return
        }
        controller.startProducingData()
        if let format = controller.microphoneFormat {
            setFacadeFormats(format)
        }
        controller.updateSwiftMicrophoneConfiguration()
    }

    func stopProducingData() {
        if let controller {
            controller.stopProducingData()
            controller.updateSwiftMicrophoneConfiguration()
        }
        setFacadeFormats(nil)
    }

    func endProducingData() {
        guard let controller else {
            return
        }
        controller.removeClient(self)
        if source?.isProducingData ?? false {
            controller.stopProducingData()
        }
    }

    func settings() -> CaptureSettings {
        guard let source else {
            return CaptureSettings()
        }
        let state = controllerState
        let sampleRate = state.isRenderingAudio ? state.actualSampleRate : source.sampleRate
        let values = microphoneSettings(source.volume, sampleRate, source.echoCancellation)
        return CaptureSettings(values, label: source.name, deviceId: source.settingsHashedID, groupId: source.settingsHashedGroupID)
    }

    func capabilities() -> CaptureCapabilities {
        guard let source else {
            return CaptureCapabilities()
        }
        let echoCancellation: CaptureEchoCancellationCapability = echoCancellationCapability.map { $0 ? .on : .off } ?? .onOrOff
        let sampleRates = controller?.sampleRateRange ?? (minimum: 0, maximum: 0)
        let supportedConstraints = microphoneSettings(0, 0, false).supportedConstraints
        let values = microphoneCapabilities(supportedConstraints, echoCancellation.rawValue, sampleRates.minimum, sampleRates.maximum)
        return CaptureCapabilities(values, deviceId: source.settingsHashedID, groupId: source.settingsHashedGroupID)
    }

    // While the unit is not being set up, a change of echo cancellation or sample rate reconfigures it.
    func settingsDidChange(_ flags: CaptureSettingsFlags) {
        if shouldInitializeAudioUnit || isChangingEchoCancellation {
            return
        }
        guard let source, let controller else {
            return
        }
        var shouldReconfigure = false
        if flags.contains(.echoCancellation) {
#if os(macOS)
            changeAudioUnit()
            return
#else
            controller.setEnableEchoCancellation(source.echoCancellation)
            shouldReconfigure = true
#endif
        }
        if flags.contains(.sampleRate) {
            controller.setSampleRate(Int(source.sampleRate))
            shouldReconfigure = true
        }
        if shouldReconfigure {
            controller.reconfigure()
        }
    }

#if os(macOS)
    // The unit with or without echo cancellation, as the source has.
    private func changeAudioUnit() {
        guard let source else {
            return
        }
        controller?.removeClient(self)
        if source.isProducingData {
            controller?.stopProducingData()
        }
        useController(withEchoCancellation: source.echoCancellation)
        shouldInitializeAudioUnit = true
        if source.isProducingData {
            startProducingData()
        }
    }
#endif

    var isInterrupted: Bool {
        controllerState.isSuspended
    }

    func setIsInBackground(_ isInBackground: Bool) {
#if !os(macOS)
        if source?.isProducingData ?? false {
            controller?.setIsInBackground(isInBackground)
        }
#endif
    }

    func delaySamples(_ seconds: Double) {
        controller?.delaySamples(seconds)
    }

    var microphoneFormat: AudioStreamBasicDescription? {
        controller?.microphoneFormat
    }

    func addMicrophoneSink(_ sink: MicrophoneSink) {
        sinks.append(sink)
        if isProducingMicrophoneData, let format = microphoneFormat {
            sink.setFacadeFormat(format, maximumFrameCount: controller?.microphoneMaximumFrameCount ?? 0)
        }
        controller?.updateSwiftMicrophoneConfiguration()
    }

    func removeMicrophoneSink(_ sink: MicrophoneSink) {
        sinks.removeAll { $0 === sink }
        controller?.updateSwiftMicrophoneConfiguration()
        sink.setFacadeFormat(nil, maximumFrameCount: 0)
    }

    // The facades' sinks get the format before their first quantum (MicrophoneFormatChanged, or a start in the current
    // format), and lose it when the source stops.
    private func setFacadeFormats(_ format: AudioStreamBasicDescription?) {
        let maximumFrameCount = controller?.microphoneMaximumFrameCount ?? 0
        for sink in sinks {
            sink.setFacadeFormat(format, maximumFrameCount: maximumFrameCount)
        }
    }

    // MARK: AudioCaptureControllerClient

    var isProducingMicrophoneData: Bool {
        source?.isProducingData ?? false
    }

    var needsFirstMicrophoneQuantum: Bool {
        isProducingMicrophoneData && !hasStartedProducingData
    }

    var microphoneSinks: [MicrophoneSink] {
        sinks
    }

    func audioCaptureControllerDidChange(_ event: AudioCaptureControllerEvent) {
        guard let source else {
            return
        }
        switch event {
        case .unitWillStart:
            source.audioUnitWillStart()
        case .captureFailed:
            source.captureFailed()
        case .suspended:
            canResumeAfterInterruption = source.isProducingData
            source.setMuted(true)
        case .resumed:
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, let source = self.source, !self.controllerState.isSuspended, self.canResumeAfterInterruption else {
                        return
                    }
                    source.setMuted(false)
                }
            }
        case .echoCancellationChanged:
            echoCancellationChanged()
        case .microphoneFormatChanged:
            guard let format = microphoneFormat else {
                return
            }
            setFacadeFormats(format)
            for sink in sinks where !sameFormat(sink.format, format) {
                sink.notifyFormatChanged()
            }
        case .firstMicrophoneQuantum:
            if source.isProducingData {
                hasStartedProducingData = true
            }
        case .sinkStarted:
            for sink in sinks {
                sink.notifyStartedIfNeeded()
            }
        default:
            break
        }
    }

    func audioCaptureDeviceDidChange(_ event: AudioCaptureDeviceEvent, persistentID: Swift.String, label: Swift.String) {
        guard let source, source.isProducingData, source.persistentID != persistentID else {
            return
        }
        switch event {
        case .vpioUnitWillChangeCaptureDevice:
#if os(macOS)
            // Capture moves to a unit without echo cancellation, so that only one voice processing unit runs.
            guard source.echoCancellation else {
                return
            }
            isChangingEchoCancellation = true
            source.setEchoCancellation(false)
            isChangingEchoCancellation = false
            changeAudioUnit()
            source.configurationChanged()
#endif
        case .newCurrentMicrophoneDevice:
            // The source takes the new default microphone's name and persistent ID.
            source.setName(label, persistentID: persistentID)
            source.configurationChanged()
        }
    }

    // A producing source takes the unit's echo cancellation.
    private func echoCancellationChanged() {
        guard let source, source.isProducingData else {
            return
        }
        let enableEchoCancellation = controllerState.enableEchoCancellation
        if source.echoCancellation == enableEchoCancellation {
            return
        }
        isChangingEchoCancellation = true
        source.setEchoCancellation(enableEchoCancellation)
        isChangingEchoCancellation = false
        source.configurationChanged()
    }
}

// MARK: Settings and capabilities

// A microphone source's settings.
private func microphoneSettings(_ volume: Double, _ sampleRate: Int32, _ echoCancellation: Bool) -> WebCore.CaptureSettingsValues {
    var settings = WebCore.CaptureSettingsValues()
    settings.volume = volume
    settings.sampleRate = UInt32(truncatingIfNeeded: sampleRate)
    settings.echoCancellation = echoCancellation
    // RealtimeMediaSourceSupportedConstraints's device ID, group ID, echo cancellation, volume and sample rate.
    settings.supportedConstraints = (1 << 9) | (1 << 10) | (1 << 8) | (1 << 5) | (1 << 6)
    return settings
}

// A microphone source's capabilities, with this echo cancellation (a RealtimeMediaSourceCapabilities::EchoCancellation)
// and sample rate range.
private func microphoneCapabilities(
    _ settingsSupportedConstraints: UInt32,
    _ echoCancellation: UInt8,
    _ sampleRateMin: Int32,
    _ sampleRateMax: Int32
) -> WebCore.CaptureCapabilityValues {
    var capabilities = WebCore.CaptureCapabilityValues()
    capabilities.supportedConstraints = settingsSupportedConstraints
    capabilities.echoCancellation = echoCancellation
    capabilities.volumeMin = 0
    capabilities.volumeMax = 1
    capabilities.sampleRateMin = sampleRateMin
    capabilities.sampleRateMax = sampleRateMax
    return capabilities
}

// MARK: Factory

extension MicrophoneCaptureBackend {
    // A microphone source for the device; a mock one while MockRealtimeMediaSourceCenter is enabled.
    static func create(_ device: CaptureDeviceDescription, usesMocks: Bool) -> Result<MicrophoneCaptureBackend, CaptureSourceFailure> {
        if usesMocks {
            let microphone = WebCore.mockMicrophone(WebCore.mockDeviceHandle(captureWTFString(device.persistentID)))
            guard microphone.found else {
                return .failure(CaptureSourceFailure(message: "No mock microphone device", denialReason: CaptureSourceFailure.permissionDenied))
            }
            return .success(MicrophoneCaptureBackend(captureDeviceID: microphone.deviceID, echoCancellationCapability: microphone.hasEchoCancellation ? microphone.echoCancellation : nil))
        }
#if os(macOS)
        guard let deviceID = audioCaptureMicrophoneDeviceID(device.persistentID) else {
            return .failure(CaptureSourceFailure(message: "No CoreAudioCaptureSource device", denialReason: CaptureSourceFailure.permissionDenied))
        }
        return .success(MicrophoneCaptureBackend(captureDeviceID: deviceID, echoCancellationCapability: nil))
#else
        guard WebCore.CoreAudioCaptureUnit.hasMicrophone(captureWTFString(device.persistentID), device.isDefault) else {
            return .failure(CaptureSourceFailure(message: "No AVAudioSessionCaptureDevice device", denialReason: CaptureSourceFailure.permissionDenied))
        }
        return .success(MicrophoneCaptureBackend(captureDeviceID: 0, echoCancellationCapability: nil))
#endif
    }
}

#endif // ENABLE_WEBCORE_SWIFT && ENABLE_MEDIA_STREAM
