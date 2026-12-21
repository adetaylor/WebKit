// Copyright (C) 2011 Google Inc. All rights reserved.
// Copyright (C) 2020 Apple Inc. All rights reserved.
// Copyright (C) 2012 Google Inc. All rights reserved.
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
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
// POSSIBILITY OF SUCH DAMAGE.

internal import Synchronization
internal import WebCore_Private.Core.AudioBus
internal import WebCore_Private.Core.MediaElementSourceIO
internal import WebCore_Private.Core.MediaStreamSourceIO

#if canImport(JavaScriptCore_Private) // Not a module outside Apple platforms, where the headers are textual.
internal import JavaScriptCore_Private.Cxx.DOMJITCallDOMGetterSnippet
// These imports make the operators JavaScriptCore declares visible before WebCore's C++ operators are
// (rdar://192229293).
internal import JavaScriptCore_Private.Cxx.Snippet
internal import JavaScriptCore_Private.Cxx.WasmCalleeGroup
internal import JavaScriptCore_Private.Cxx.WasmInstanceAnchor
internal import JavaScriptCore_Private.Cxx.WasmModule
internal import JavaScriptCore_Private.Cxx.WasmModuleDebugInfo
#endif

// These are somewhat arbitrary limits, but we need to do some kind of sanity-checking.
private let minMediaElementSampleRate: Float = 8000
private let maxMediaElementSampleRate: Float = 192000

/// The source format MediaElementAudioSourceNode's setFormat() last accepted.
///
/// It also holds whether the element taints the context's origin. A channel count or sample rate of 0 makes process()
/// output silence.
private struct MediaElementSourceFormat {
    var numberOfChannels: UInt32 = 0
    var sampleRate: Double = 0
    var muted = false
}

/// What MediaElementAudioSourceNode's main thread and audio thread share: the source format, under the Mutex that also
/// guards the node's resampler, which the facade reaches.
final class MediaElementAudioSourceState {
    fileprivate let format = Mutex(MediaElementSourceFormat())
    fileprivate let io: WebCore.MediaElementSourceIO

    fileprivate init(_ io: WebCore.MediaElementSourceIO) {
        self.io = io
    }
}

// Reflection would read the format without the lock.
extension MediaElementAudioSourceState: CustomReflectable {
    var customMirror: Mirror { Mirror(self, children: [:]) }
}

/// MediaElementAudioSourceNode's source format and the lock that synchronizes changes to it with process().
@_expose(Cxx)
public struct MediaElementAudioSourceKernel {
    fileprivate let state: MediaElementAudioSourceState
}

/// The node's kernel, over the facade only the node makes.
@_expose(Cxx)
public func makeMediaElementAudioSourceKernel(_ io: WebCore.MediaElementSourceIO) -> MediaElementAudioSourceKernel {
    MediaElementAudioSourceKernel(state: MediaElementAudioSourceState(io))
}

/// MediaElementAudioSourceNode::setFormat, on the main thread.
///
/// True when the format changed to one the node does not handle, which the node logs.
@_expose(Cxx)
public func mediaElementAudioSourceSetFormat(
    _ kernel: borrowing MediaElementAudioSourceKernel,
    _ numberOfChannels: UInt,
    _ sourceSampleRate: Float,
    _ wouldTaintOrigin: Bool
) -> Bool {
    // Synchronize with process().
    kernel.state.format.withLock { source -> Bool in
        source.muted = wouldTaintOrigin
        if numberOfChannels == UInt(source.numberOfChannels) && Double(sourceSampleRate) == source.sampleRate {
            return false
        }
        if numberOfChannels == 0 || numberOfChannels > maxNumberOfChannels
            || sourceSampleRate < minMediaElementSampleRate || sourceSampleRate > maxMediaElementSampleRate
        {
            // process() will generate silence for these uninitialized values.
            source.numberOfChannels = 0
            source.sampleRate = 0
            return true
        }
        source.numberOfChannels = UInt32(numberOfChannels)
        source.sampleRate = Double(sourceSampleRate)
        let channels = source.numberOfChannels
        let sampleRate = source.sampleRate
        unsafe kernel.state.io.applySourceFormat(channels, sampleRate) // U5(format Mutex): held here, main thread
        return false
    }
}

/// MediaElementAudioSourceNode::process, on the audio thread.
@_expose(Cxx)
public func mediaElementAudioSourceProcess(
    _ kernel: borrowing MediaElementAudioSourceKernel,
    _ outputBus: WebCore.AudioBus,
    _ numberOfFrames: UInt
) {
    let rendered = kernel.state.format.withLockIfAvailable { source -> Bool in
        if source.muted || source.numberOfChannels == 0 || source.sampleRate == 0
            || source.numberOfChannels != outputBus.numberOfChannels()
        {
            return false
        }
        unsafe kernel.state.io.render(outputBus, Int(numberOfFrames)) // U5(format Mutex): held here, audio thread
        return true
    }
    if !(rendered ?? false) {
        outputBus.zero()
    }
}

/// The source format MediaStreamAudioSourceNode's setFormat() last accepted.
///
/// A channel count or sample rate of 0 makes process() output silence.
private struct MediaStreamSourceFormat {
    var numberOfChannels: UInt32 = 0
    var sampleRate: Double = 0
}

/// What MediaStreamAudioSourceNode's main thread and audio thread share: the source format, under the Mutex that also
/// guards the node's resampler, which the facade reaches.
final class MediaStreamAudioSourceState {
    fileprivate let format = Mutex(MediaStreamSourceFormat())
    fileprivate let io: WebCore.MediaStreamSourceIO

    fileprivate init(_ io: WebCore.MediaStreamSourceIO) {
        self.io = io
    }
}

// Reflection would read the format without the lock.
extension MediaStreamAudioSourceState: CustomReflectable {
    var customMirror: Mirror { Mirror(self, children: [:]) }
}

/// MediaStreamAudioSourceNode's source format and the lock that synchronizes changes to it with process().
@_expose(Cxx)
public struct MediaStreamAudioSourceKernel {
    fileprivate let state: MediaStreamAudioSourceState
}

/// The node's kernel, over the facade only the node makes.
@_expose(Cxx)
public func makeMediaStreamAudioSourceKernel(_ io: WebCore.MediaStreamSourceIO) -> MediaStreamAudioSourceKernel {
    MediaStreamAudioSourceKernel(state: MediaStreamAudioSourceState(io))
}

/// MediaStreamAudioSourceNode::setFormat, on the main thread.
///
/// True when the format changed to one the node does not handle, which the node logs.
@_expose(Cxx)
public func mediaStreamAudioSourceSetFormat(
    _ kernel: borrowing MediaStreamAudioSourceKernel,
    _ numberOfChannels: UInt,
    _ sourceSampleRate: Float
) -> Bool {
    // Synchronize with process().
    kernel.state.format.withLock { source -> Bool in
        if numberOfChannels == UInt(source.numberOfChannels) && Double(sourceSampleRate) == source.sampleRate {
            return false
        }
        // The sample-rate must be equal to the context's sample-rate.
        if numberOfChannels == 0 || numberOfChannels > maxNumberOfChannels {
            // process() will generate silence for these uninitialized values.
            source.numberOfChannels = 0
            return true
        }
        source.numberOfChannels = UInt32(numberOfChannels)
        source.sampleRate = Double(sourceSampleRate)
        let channels = source.numberOfChannels
        unsafe kernel.state.io.applySourceFormat(channels, sourceSampleRate) // U5(format Mutex): held here, main thread
        return false
    }
}

/// MediaStreamAudioSourceNode::process, on the audio thread.
@_expose(Cxx)
public func mediaStreamAudioSourceProcess(
    _ kernel: borrowing MediaStreamAudioSourceKernel,
    _ outputBus: WebCore.AudioBus,
    _ numberOfFrames: UInt
) {
    // Use withLockIfAvailable() to avoid contention in the real-time audio thread.
    // If we fail to acquire the lock then the MediaStream must be in the middle of
    // a format change, so we output silence in this case.
    let rendered = kernel.state.format.withLockIfAvailable { source -> Bool in
        if source.numberOfChannels == 0 || source.sampleRate == 0
            || source.numberOfChannels != outputBus.numberOfChannels()
        {
            return false
        }
        let frames = min(Int(numberOfFrames), outputBus.length())
        unsafe kernel.state.io.render(outputBus, frames, Float(source.sampleRate)) // U5(format Mutex): held here, audio thread
        return true
    }
    if !(rendered ?? false) {
        outputBus.zero()
    }
}
