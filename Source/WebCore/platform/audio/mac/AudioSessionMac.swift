// Copyright (C) 2013-2023 Apple Inc. All rights reserved.
// Copyright (C) 2021 Apple Inc. All rights reserved.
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

#if USE_AUDIO_SESSION && WTF_PLATFORM_MAC

internal import CoreAudio
internal import CoreAudioTypes
internal import Synchronization
internal import os
internal import WebCore_Private.Core.AudioHardwareListenerMac
internal import WebCore_Private.Core.AudioSession
internal import WebCore_Private.Core.AudioSessionCocoa
internal import WebCore_Private.Core.AudioSessionMac
internal import WebCore_Private.Core.Logging
internal import WebCore_Private.Core.PlatformMediaSessionTypes
internal import wtf

#if canImport(JavaScriptCore_Private) // Not a module outside Apple platforms, where the headers are textual.
internal import JavaScriptCore_Private.Cxx.DOMJITCallDOMGetterSnippet
internal import JavaScriptCore_Private.Cxx.Snippet
internal import JavaScriptCore_Private.Cxx.WasmCalleeGroup
internal import JavaScriptCore_Private.Cxx.WasmInstanceAnchor
internal import JavaScriptCore_Private.Cxx.WasmModule
internal import JavaScriptCore_Private.Cxx.WasmModuleDebugInfo
#endif

/// LOG(Media, message).
private func logMedia(_ message: @autoclosure () -> Swift.String) {
    #if !LOG_DISABLED
    guard WebCore.LogChannel.Media().state != .Off else {
        return
    }
    WTF.logPreformatted(WebCore.LogChannel.Media(), wtfStringFromSwift(message()))
    #endif
}

private let mediaLogger = Logger(subsystem: "com.apple.WebKit", category: "Media")

#if ENABLE_ROUTING_ARBITRATION
private let isPlayingToBluetoothOverride = Mutex<Bool?>(nil)
#endif

private let defaultOutputDevicePropertyAddress = AudioObjectPropertyAddress(
    mSelector: kAudioHardwarePropertyDefaultOutputDevice,
    mScope: kAudioObjectPropertyScopeGlobal,
    mElement: kAudioObjectPropertyElementMain
)

private let nominalSampleRatePropertyAddress = AudioObjectPropertyAddress(
    mSelector: kAudioDevicePropertyNominalSampleRate,
    mScope: kAudioObjectPropertyScopeGlobal,
    mElement: kAudioObjectPropertyElementMain
)

private let bufferFrameSizePropertyAddress = AudioObjectPropertyAddress(
    mSelector: kAudioDevicePropertyBufferFrameSize,
    mScope: kAudioObjectPropertyScopeGlobal,
    mElement: kAudioObjectPropertyElementMain
)

private let bufferFrameSizeRangePropertyAddress = AudioObjectPropertyAddress(
    mSelector: kAudioDevicePropertyBufferFrameSizeRange,
    mScope: kAudioObjectPropertyScopeGlobal,
    mElement: kAudioObjectPropertyElementMain
)

/// A type whose every bit pattern of its size is a valid value.
///
/// CoreAudio reads and writes it as bytes. It does not refine BitwiseCopyable, which only AudioValueRange's own module
/// can conform it to, so the helpers require both.
private protocol CoreAudioPlainValue {}

extension UInt32: CoreAudioPlainValue {}
extension Float64: CoreAudioPlainValue {}
extension AudioValueRange: CoreAudioPlainValue {}

/// Reads a fixed-size property of a CoreAudio object into value.
private func audioObjectProperty<T: CoreAudioPlainValue & BitwiseCopyable>(
    _ object: AudioObjectID,
    _ address: AudioObjectPropertyAddress,
    into value: inout T
) -> OSStatus {
    var address = address
    var size = UInt32(MemoryLayout<T>.size)
    // CoreAudio writes at most size bytes, the size of value, which this call holds.
    return unsafe AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value)
}

/// Writes a fixed-size property of a CoreAudio object from value.
private func setAudioObjectProperty<T: CoreAudioPlainValue & BitwiseCopyable>(
    _ object: AudioObjectID,
    _ address: AudioObjectPropertyAddress,
    _ value: T
) -> OSStatus {
    var address = address
    var value = value
    // CoreAudio reads the size of value, which this call holds.
    return unsafe AudioObjectSetPropertyData(object, &address, 0, nil, UInt32(MemoryLayout<T>.size), &value)
}

/// The number of output channels of a device's stream configuration, an AudioBufferList read as bytes.
private func streamConfigurationChannelCount(_ device: AudioDeviceID) -> Int {
    var sizeAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyStreamConfiguration,
        mScope: kAudioObjectPropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain
    )

    var size: UInt32 = 0
    // CoreAudio writes one UInt32, size, which this call holds.
    var result = unsafe AudioObjectGetPropertyDataSize(device, &sizeAddress, 0, nil, &size)
    if result != noErr || size == 0 {
        return 0
    }

    var listBytes = [UInt8](repeating: 0, count: Int(size))
    // CoreAudio writes at most size bytes, the length of listBytes, which this call holds.
    result = unsafe AudioObjectGetPropertyData(device, &sizeAddress, 0, nil, &size, &listBytes)
    if result != noErr {
        return 0
    }

    let bytes = listBytes.prefix(Int(size))
    func uint32(at offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= bytes.count else {
            return nil
        }
        return UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8 | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24
    }

    guard let numberBuffersOffset = MemoryLayout<AudioBufferList>.offset(of: \.mNumberBuffers),
        let numberBuffers = uint32(at: numberBuffersOffset)
    else {
        return 0
    }
    // AudioBuffer holds a pointer, which makes its layout unsafe to name; these read no memory.
    let (firstBufferOffset, bufferStride, channelsOffset) = unsafe (
        MemoryLayout<AudioBufferList>.offset(of: \.mBuffers),
        MemoryLayout<AudioBuffer>.stride,
        MemoryLayout<AudioBuffer>.offset(of: \.mNumberChannels)
    )
    guard let firstBufferOffset, let channelsOffset else {
        return 0
    }
    var channels = 0
    for index in 0..<Int(numberBuffers) {
        guard let bufferChannels = uint32(at: firstBufferOffset + index * bufferStride + channelsOffset) else {
            break
        }
        channels += Int(bufferChannels)
    }
    return channels
}

extension WebCore {
    /// The default output device's buffer frame size range, zero when CoreAudio does not report it.
    ///
    /// AudioHardwareListenerMac's; here, since it reads CoreAudio through this file's private helpers.
    @cxx
    @implementation
    public static func defaultOutputDeviceBufferFrameSizeRange() -> AudioValueRange {
        var deviceID = AudioDeviceID(kAudioDeviceUnknown)
        if audioObjectProperty(AudioObjectID(kAudioObjectSystemObject), defaultOutputDevicePropertyAddress, into: &deviceID) != noErr {
            return AudioValueRange(mMinimum: 0, mMaximum: 0)
        }

        var bufferSizes = AudioValueRange(mMinimum: 0, mMaximum: 0)
        if audioObjectProperty(deviceID, bufferFrameSizeRangePropertyAddress, into: &bufferSizes) != noErr {
            return AudioValueRange(mMinimum: 0, mMaximum: 0)
        }
        return bufferSizes
    }
}

extension WebCore.AudioSessionMac {
    #if ENABLE_ROUTING_ARBITRATION
    private static func defaultDeviceTransportIsBluetooth() -> Bool {
        if let playingToBluetooth = isPlayingToBluetoothOverride.withLock({ $0 }) {
            return playingToBluetooth
        }

        let audioDeviceTransportTypeProperty = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var transportType: UInt32 = kAudioDeviceTransportTypeUnknown
        if audioObjectProperty(defaultDeviceWithoutCaching(), audioDeviceTransportTypeProperty, into: &transportType) != noErr {
            return false
        }

        return transportType == kAudioDeviceTransportTypeBluetooth || transportType == kAudioDeviceTransportTypeBluetoothLE
    }
    #endif

    /// ALWAYS_LOG(LOGIDENTIFIER, message), where function is the C++ member's name.
    private func logAlways(_ function: Swift.String, _ message: @autoclosure () -> Swift.String = "") {
        #if !RELEASE_LOG_DISABLED
        guard shouldLogFromSwift(.Always) else {
            return
        }
        logFromSwift(.Always, wtfStringFromSwift(function), logIdentifier(), wtfStringFromSwift(message()))
        #endif
    }

    @cxx
    @implementation
    static func defaultDeviceWithoutCaching() -> AudioDeviceID {
        var deviceID = AudioDeviceID(kAudioDeviceUnknown)
        let result = audioObjectProperty(AudioObjectID(kAudioObjectSystemObject), defaultOutputDevicePropertyAddress, into: &deviceID)
        if result != noErr {
            return 0 // error
        }
        return deviceID
    }

    @cxx
    @implementation
    func audioOutputDeviceChanged() {
        #if ENABLE_ROUTING_ARBITRATION
        guard let playingToBluetooth = Optional(fromCxx: m_playingToBluetooth),
            playingToBluetooth != WebCore.AudioSessionMac.defaultDeviceTransportIsBluetooth()
        else {
            return
        }

        logAlways("audioOutputDeviceChanged")
        m_playingToBluetooth = WebCore.AudioSessionMac.OptionalBool()
        #endif
    }

    @cxx
    @implementation
    func setIsPlayingToBluetoothOverride(_ value: WebCore.AudioSessionMac.OptionalBool) {
        let playingToBluetooth = Optional(fromCxx: value)
        logAlways("setIsPlayingToBluetoothOverride", playingToBluetooth.map { $0 ? "true" : "false" } ?? "null")
        #if ENABLE_ROUTING_ARBITRATION
        isPlayingToBluetoothOverride.withLock { $0 = playingToBluetooth }
        #endif
    }

    @cxx
    @implementation
    func setCategory(_ category: WebCore.AudioSession.CategoryType, _ mode: WebCore.AudioSession.Mode, _ policy: WebCore.RouteSharingPolicy)
    {
        // FIXME: Call AudioSessionCocoa::setCategory when Swift can call the base member this overrides.
        setEligibleForSmartRouting(isActive() && category != WebCore.AudioSessionCategory.None, .No)

        #if ENABLE_ROUTING_ARBITRATION
        logAlways("setCategory", "\(category.logName) mode = \(mode.logName) policy = \(policy.logName)")

        let playingToBluetooth = WebCore.AudioSessionMac.defaultDeviceTransportIsBluetooth()
        if category == m_category, let wasPlayingToBluetooth = Optional(fromCxx: m_playingToBluetooth),
            wasPlayingToBluetooth == playingToBluetooth
        {
            return
        }

        m_category = category
        m_policy = policy

        if m_setupArbitrationOngoing {
            mediaLogger.error("AudioSessionMac::setCategory() - a beginArbitrationWithCategory is still ongoing")
            return
        }

        if !hasRoutingArbitrationClient() {
            return
        }

        if m_inRoutingArbitration {
            m_inRoutingArbitration = false
            leaveRoutingArbitrationThroughClient()
        }

        if category == .AmbientSound || category == .SoloAmbientSound || category == .AudioProcessing || category == .None {
            return
        }

        m_playingToBluetooth = WebCore.AudioSessionMac.OptionalBool(playingToBluetooth)
        m_setupArbitrationOngoing = true
        beginRoutingArbitrationThroughClient(
            m_category,
            consuming: WebCore.AudioSessionMac.ArbitrationFunction { session, error, defaultRouteChanged in
                session.m_setupArbitrationOngoing = false
                if error != .None {
                    mediaLogger.error(
                        "AudioSessionMac::setCategory() - beginArbitrationWithCategory:\(session.m_category.logName, privacy: .private) failed with error \(error.logName, privacy: .private)"
                    )
                    return
                }

                session.m_inRoutingArbitration = true

                // FIXME: Do we need to reset sample rate and buffer size for the new default device?
                if defaultRouteChanged == .Yes {
                    logMedia("AudioSessionMac::setCategory() - defaultRouteChanged!")
                }
            }
        )
        #else
        m_category = category
        m_policy = policy
        #endif
    }

    @cxx
    @implementation
    func sampleRateWithoutCaching() -> Float {
        var nominalSampleRate: Float64 = 0
        let result = audioObjectProperty(defaultDevice(), nominalSampleRatePropertyAddress, into: &nominalSampleRate)
        if result != noErr {
            mediaLogger.error("AudioSessionMac::sampleRate() - AudioObjectGetPropertyData() failed with error \(result)")
            return 44100
        }

        let sampleRate = Float(nominalSampleRate)
        if sampleRate == 0 {
            mediaLogger.error("AudioSessionMac::sampleRate() - AudioObjectGetPropertyData() return an invalid sample rate")
            return 44100
        }
        return sampleRate
    }

    @cxx
    @implementation
    func setPreferredBufferSize(_ bufferSize: Int) {
        // size_t arrives as Int; its bit pattern is the C++ value, which the optional holds as UInt.
        let requestedSize = UInt(bitPattern: bufferSize)
        if Optional(fromCxx: m_bufferSize) == requestedSize {
            return
        }

        logAlways("setPreferredBufferSize", "\(requestedSize)")

        var bufferSizeRange = AudioValueRange(mMinimum: 0, mMaximum: 0)
        if audioObjectProperty(defaultDevice(), bufferFrameSizeRangePropertyAddress, into: &bufferSizeRange) != noErr {
            return
        }

        let minBufferSize = UInt(bufferSizeRange.mMinimum)
        let maxBufferSize = UInt(bufferSizeRange.mMaximum)
        let bufferSizeOut = UInt32(truncatingIfNeeded: Swift.min(maxBufferSize, Swift.max(minBufferSize, requestedSize)))

        let result = setAudioObjectProperty(defaultDevice(), bufferFrameSizePropertyAddress, bufferSizeOut)

        if result == noErr {
            m_bufferSize = WebCore.AudioSessionMac.OptionalSize(UInt(bufferSizeOut))
            notifyBufferSizeDidChange()
            notifyAudioSessionObservers { $0.audioSessionConfigurationDidChange() }
            logMedia("AudioSessionMac::setPreferredBufferSize(\(requestedSize))")
        } else {
            logMedia("AudioSessionMac::setPreferredBufferSize(\(requestedSize)) - failed with error \(result)")
        }
    }

    @cxx
    @implementation
    func maximumNumberOfOutputChannels() -> Int {
        streamConfigurationChannelCount(defaultDevice())
    }

    @cxx
    @implementation
    func preferredBufferSize() -> Int {
        cachedBufferSize()
    }

    @cxx
    @implementation
    func isMuted() -> Bool {
        hardwareIsMuted()
    }

    // FIXME: Swift cannot call a C++ override that Swift implements, so Swift calls the override's body here.
    private func hardwareIsMuted() -> Bool {
        var mute: UInt32 = 0
        let muteAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        _ = audioObjectProperty(defaultDevice(), muteAddress, into: &mute)

        switch mute {
        case 0:
            return false
        case 1:
            return true
        default:
            assertionFailure()
            return false
        }
    }

    @cxx
    @implementation
    func outputLatency() -> Int {
        func outputAddress(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
            AudioObjectPropertyAddress(
                mSelector: selector,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
        }

        var deviceLatency: UInt32 = 0
        if audioObjectProperty(defaultDevice(), outputAddress(kAudioDevicePropertyLatency), into: &deviceLatency) != noErr {
            deviceLatency = 0
        }

        var streamLatency: UInt32 = 0
        var streamID: AudioStreamID = 0
        if audioObjectProperty(defaultDevice(), outputAddress(kAudioDevicePropertyStreams), into: &streamID) == noErr {
            _ = audioObjectProperty(streamID, outputAddress(kAudioStreamPropertyLatency), into: &streamLatency)
        }

        return Int(deviceLatency &+ streamLatency)
    }

    @cxx
    @implementation
    func handleSampleRateChange() {
        // The cached rate is a double, so the float rate widens first.
        let newSampleRate = Double(sampleRateWithoutCaching())
        if Optional(fromCxx: m_sampleRate) == newSampleRate {
            return
        }

        m_sampleRate = WebCore.AudioSessionMac.OptionalDouble(newSampleRate)
        notifySampleRateDidChange()
        notifyAudioSessionObservers { $0.audioSessionConfigurationDidChange() }
    }

    @cxx
    @implementation
    func handleBufferSizeChange() {
        guard let newBufferSize = Optional(fromCxx: bufferSizeWithoutCaching()) else {
            return
        }
        if Optional(fromCxx: m_bufferSize) == newBufferSize {
            return
        }

        m_bufferSize = WebCore.AudioSessionMac.OptionalSize(newBufferSize)
        notifyBufferSizeDidChange()
        notifyAudioSessionObservers { $0.audioSessionConfigurationDidChange() }
    }

    @cxx
    @implementation
    func sampleRate() -> Float {
        if Optional(fromCxx: m_sampleRate) == nil {
            addSampleRateObserverIfNeeded()
            handleSampleRateChange()
        }
        // handleSampleRateChange caches a rate whenever none is cached, so this holds one.
        guard let sampleRate = Optional(fromCxx: m_sampleRate) else {
            preconditionFailure()
        }
        return Float(sampleRate)
    }

    @cxx
    @implementation
    func bufferSize() -> Int {
        cachedBufferSize()
    }

    // FIXME: Swift cannot call a C++ override that Swift implements, so Swift calls the override's body here.
    private func cachedBufferSize() -> Int {
        if let bufferSize = Optional(fromCxx: m_bufferSize) {
            return Int(bitPattern: bufferSize)
        }

        addBufferSizeObserverIfNeeded()

        m_bufferSize = bufferSizeWithoutCaching()
        return Int(bitPattern: Optional(fromCxx: m_bufferSize) ?? 0)
    }

    @cxx
    @implementation
    func bufferSizeWithoutCaching() -> WebCore.AudioSessionMac.OptionalSize {
        var bufferSize: UInt32 = 0
        if audioObjectProperty(defaultDevice(), bufferFrameSizePropertyAddress, into: &bufferSize) != noErr {
            return WebCore.AudioSessionMac.OptionalSize()
        }

        return WebCore.AudioSessionMac.OptionalSize(UInt(bufferSize))
    }

    @cxx
    @implementation
    func defaultDevice() -> AudioDeviceID {
        if Optional(fromCxx: m_defaultDevice) == nil {
            m_defaultDevice = WebCore.AudioSessionMac.OptionalDeviceID(WebCore.AudioSessionMac.defaultDeviceWithoutCaching())
            addDefaultDeviceObserverIfNeeded()
        }
        // Set just above when none was cached; adding the observer leaves it.
        guard let device = Optional(fromCxx: m_defaultDevice) else {
            preconditionFailure()
        }
        return device
    }

    @cxx
    @implementation
    func handleMutedStateChange() {
        let isCurrentlyMuted = hardwareIsMuted()
        if Optional(fromCxx: m_lastMutedState) == isCurrentlyMuted {
            return
        }

        m_lastMutedState = WebCore.AudioSessionMac.OptionalBool(isCurrentlyMuted)
        notifyHardwareMutedStateDidChange()
        notifyAudioSessionObservers { $0.audioSessionConfigurationDidChange() }
    }

    @cxx
    @implementation
    func swiftConfigurationChangeObserverWasAdded() {
        // The count includes the observer just added, so the first one starts the mute listener, as a C++ observer does.
        if configurationChangeObserverCount() > 1 {
            return
        }
        addMuteChangeObserverIfNeeded()
    }

    @cxx
    @implementation
    func swiftConfigurationChangeObserverWillBeRemoved() {
        // The count still includes the observer being removed, so the last one stops the mute listener.
        if configurationChangeObserverCount() == 1 {
            removeMuteChangeObserverIfNeeded()
        }
    }

    @cxx
    @implementation
    static func swiftConfigurationChangeObserverCount() -> Int {
        audioSessionObserverCount()
    }
}

#endif // USE_AUDIO_SESSION && WTF_PLATFORM_MAC
