// Copyright (C) 2010 Google Inc. All rights reserved.
// Copyright (C) 2026 Apple Inc. All rights reserved.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions are
// met:
//
//     * Redistributions of source code must retain the above copyright
// notice, this list of conditions and the following disclaimer.
//     * Redistributions in binary form must reproduce the above
// copyright notice, this list of conditions and the following disclaimer
// in the documentation and/or other materials provided with the
// distribution.
//     * Neither the name of Google Inc. nor the names of its
// contributors may be used to endorse or promote products derived from
// this software without specific prior written permission.
//
// THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
// "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
// LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
// A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
// OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
// SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
// LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
// DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
// THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
// OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
//
// Copyright (C) 2010 Google Inc. All rights reserved.
// Copyright 2016 The Chromium Authors. All rights reserved.
// Copyright (C) 2020 Apple Inc. All rights reserved.
// Copyright (C) 2011 Google Inc. All rights reserved.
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

// The processors of AudioBasicProcessorNode: AudioProcessorState as the base class, and IIRProcessorState,
// WaveShaperProcessorState, BiquadProcessorState and DelayProcessorState as its final subclasses, each holding one kernel
// per channel. The node holds an AudioProcessorHandle, and each call through it is one class dispatch.
//
// FIXME: (rdar://186723514) Receiving a std::span safely.
// The @_expose(Cxx) functions that take a std::span view it through Span(_unsafeCxxSpan:). The C++ caller owns every
// buffer, allocated at its length for the call; nothing else writes one during it (the Swift calls no C++ that does);
// the elements have no invalid bit patterns; and no input overlaps an output. In Embedded Swift the box's functions take
// the std::span parameters instead, convert them the same way, and call internal functions taking Span and MutableSpan
// that the struct's functions call too.

internal import Synchronization
public import WebCore_Private.AudioDSPBoundaryTypes
internal import WebCore_Private.Core.AudioBus
internal import WebCore_Private.Core.AudioNode
internal import WebCore_Private.Core.AudioParam
internal import WebCore_Private.Core.AudioUtilities
internal import WebCore_Private.Core.BiquadFilterType
internal import WebCore_Private.Core.Exception
internal import WebCore_Private.Core.ExceptionCode
internal import WebCore_Private.Core.OverSampleType
internal import wtf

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

/// A processor of one input to one output of the same channel count.
///
/// One kernel per channel, which a subclass creates in initialize(), processes it. The node calls it on the rendering thread, and initialize, uninitialize
/// and setNumberOfChannels with the graph lock held.
class AudioProcessorState {
    let sampleRate: Float
    private(set) var numberOfChannels: Int
    private(set) var isInitialized = false

    // setNumberOfChannels() may later be called if the object is not yet in an "initialized" state.
    init(sampleRate: Float, numberOfChannels: Int) {
        self.sampleRate = sampleRate
        self.numberOfChannels = numberOfChannels
    }

    final func initialize() {
        guard !isInitialized else {
            return
        }
        // Create processing kernels, one per channel.
        createKernels(numberOfChannels)
        isInitialized = true
    }

    final func uninitialize() {
        guard isInitialized else {
            return
        }
        destroyKernels()
        isInitialized = false
    }

    final func setNumberOfChannels(_ numberOfChannels: Int) {
        guard numberOfChannels != self.numberOfChannels else {
            return
        }
        assert(!isInitialized)
        if !isInitialized {
            self.numberOfChannels = numberOfChannels
        }
    }

    /// Whether the kernels exist: initialize() makes one per channel and uninitialize() drops them.
    final var hasKernels: Bool {
        isInitialized && numberOfChannels > 0
    }

    func createKernels(_ count: Int) {}
    func destroyKernels() {}
    func process(_ source: WebCore.AudioBus, _ destination: WebCore.AudioBus, _ framesToProcess: Int) {}
    func processOnlyAudioParams(_ framesToProcess: Int) {}
    func resetKernels() {}
    var tailTime: Double { 0 }
    var latencyTime: Double { 0 }

    // Resets filter state
    final func reset() {
        guard isInitialized else {
            return
        }
        resetKernels()
    }
}

extension AudioProcessorState: CustomReflectable {
    var customMirror: Mirror { Mirror(self, children: []) }
}

/// IIRProcessor: the coefficients, scaled so that the first feedback coefficient is 1, in a kernel per channel and in
/// one more kernel for the frequency response, whose tail time the channel kernels take.
final class IIRProcessorState: AudioProcessorState {
    private let responseKernel: IIRKernel
    private var kernels = UniqueArray<IIRKernel>()

    init(sampleRate: Float, numberOfChannels: Int, feedforward: Span<Double>, feedback: Span<Double>, isFilterStable: Bool) {
        var scaledFeedforward = copyOf(feedforward)
        var scaledFeedback = copyOf(feedback)
        assert(!scaledFeedback.isEmpty && !scaledFeedforward.isEmpty && scaledFeedback[0] != 0)

        // Need to scale the feedback and feedforward coefficients appropriately.
        // (It's up to the caller to ensure feedbackCoef[0] is not 0.)
        if scaledFeedback[0] != 1 {
            // The provided filter is:
            //
            //   a[0]*y(n) + a[1]*y(n-1) + ... = b[0]*x(n) + b[1]*x(n-1) + ...
            //
            // We want the leading coefficient of y(n) to be 1:
            //
            //   y(n) + a[1]/a[0]*y(n-1) + ... = b[0]/a[0]*x(n) + b[1]/a[0]*x(n-1) + ...
            //
            // Thus, the feedback and feedforward coefficients need to be scaled by 1/a[0].
            let scale = scaledFeedback[0]
            for k in 1..<scaledFeedback.count {
                scaledFeedback[k] /= scale
            }
            for k in 0..<scaledFeedforward.count {
                scaledFeedforward[k] /= scale
            }
            // The IIRFilter checks to make sure this coefficient is 1, so make it so.
            scaledFeedback[0] = 1
        }

        responseKernel = IIRKernel(
            feedforward: scaledFeedforward.span,
            feedback: scaledFeedback.span,
            sampleRate: sampleRate,
            isFilterStable: isFilterStable,
            knownTailTime: .nan
        )
        super.init(sampleRate: sampleRate, numberOfChannels: numberOfChannels)
    }

    override func createKernels(_ count: Int) {
        var kernels = UniqueArray<IIRKernel>(capacity: count)
        for _ in 0..<count {
            kernels.append(responseKernel)
        }
        self.kernels = kernels
    }

    override func destroyKernels() {
        kernels = UniqueArray()
    }

    override func process(_ source: WebCore.AudioBus, _ destination: WebCore.AudioBus, _ framesToProcess: Int) {
        guard isInitialized else {
            destination.zero()
            return
        }

        Self.processKernels(&kernels, source, destination, framesToProcess)
    }

    private static func processKernels(
        _ kernels: inout UniqueArray<IIRKernel>,
        _ source: WebCore.AudioBus,
        _ destination: WebCore.AudioBus,
        _ framesToProcess: Int
    ) {
        // For each channel of our input, process using the corresponding IIRKernel
        // into the output channel.
        source.forEachChannel(kernels.count, frames: framesToProcess, processingInto: destination) { channel, input, output in
            if let input {
                // The filter works in place, so the input goes to the destination first.
                copySpan(from: input, at: 0, to: &output, at: 0, count: framesToProcess)
            }
            kernels[channel].process(&output, framesToProcess)
        }
    }

    override func resetKernels() {
        for i in kernels.indices {
            kernels[i].reset()
        }
    }

    override var tailTime: Double {
        hasKernels ? responseKernel.tailTime : 0
    }

    func frequencyResponse(_ frequencyHz: Span<Float>, _ magResponse: inout MutableSpan<Float>, _ phaseResponse: inout MutableSpan<Float>) {
        responseKernel.frequencyResponse(frequencyHz, &magResponse, &phaseResponse, 0.5 * Double(sampleRate))
    }
}

private struct WaveShaperGuarded {
    var curve: [Float] = []
    var oversample: WaveShaperOverSample = .none
}

/// WaveShaperProcessor: the curve, the oversampling mode and the kernels.
///
/// The main thread sets the curve and the mode. All three are behind the lock that stands for m_processLock. The
/// rendering thread only tries the lock, and renders silence when the main thread holds it.
final class WaveShaperProcessorState: AudioProcessorState {
    private let guarded = Mutex<WaveShaperGuarded>(WaveShaperGuarded())
    // Read and written only inside guarded's closures. The kernels are not Sendable, so the Mutex cannot hold them.
    private var kernels: [WaveShaperKernel] = []
    // The main thread's copies of the curve and the mode, which it alone writes and reads, so that its getters take no
    // lock and never make the rendering thread lose its try-lock.
    private var mainThreadCurve: [Float] = []
    private var mainThreadOversample: WaveShaperOverSample = .none

    override func createKernels(_ count: Int) {
        guarded.withLock { state in
            kernels = (0..<count).map { _ in WaveShaperKernel() }
            if state.oversample != .none {
                for i in kernels.indices {
                    kernels[i].enableOversampling()
                }
            }
        }
    }

    override func destroyKernels() {
        guarded.withLock { _ in kernels = [] }
    }

    override func process(_ source: WebCore.AudioBus, _ destination: WebCore.AudioBus, _ framesToProcess: Int) {
        guard isInitialized else {
            destination.zero()
            return
        }

        let channelCountMatches =
            source.numberOfChannels() == destination.numberOfChannels() && Int(source.numberOfChannels()) == numberOfChannels
        assert(channelCountMatches)
        guard channelCountMatches else {
            return
        }

        // The audio thread can't block on this lock, so we use withLockIfAvailable() instead.
        let processed: Void? = guarded.withLockIfAvailable { state in
            let oversample = state.oversample
            let curve = state.curve.span
            // For each channel of our input, process using the corresponding WaveShaperKernel into the output channel.
            Self.processKernels(&kernels, curve, oversample, source, destination, framesToProcess)
        }
        if processed == nil {
            // Too bad - withLockIfAvailable() failed. We must be in the middle of a setCurve() call.
            destination.zero()
        }
    }

    // The kernels are an inout parameter, so that the closure's accesses to them are checked at compile time, not once
    // per channel at run time.
    @inline(always)
    private static func processKernels(
        _ kernels: inout [WaveShaperKernel],
        _ curve: Span<Float>,
        _ oversample: WaveShaperOverSample,
        _ source: WebCore.AudioBus,
        _ destination: WebCore.AudioBus,
        _ framesToProcess: Int
    ) {
        source.forEachChannel(kernels.count, frames: framesToProcess, processingInto: destination) { channel, input, output in
            kernels[channel].processChannel(curve, oversample, input, &output, frames: framesToProcess)
        }
    }

    override func resetKernels() {
        guarded.withLock { _ in
            for i in kernels.indices {
                kernels[i].reset()
            }
        }
    }

    override var latencyTime: Double {
        guard hasKernels else {
            return 0
        }
        guard let oversample = guarded.withLockIfAvailable({ $0.oversample }) else {
            return .infinity
        }
        return Double(WaveShaperKernel.latencyFrames(oversample)) / Double(sampleRate)
    }

    fileprivate func setCurve(_ curve: consuming [Float]) {
        precondition(WTF.isMainThread())
        mainThreadCurve = curve
        // This synchronizes with process().
        guarded.withLock { $0.curve = mainThreadCurve }
    }

    fileprivate func setOversample(_ oversample: WaveShaperOverSample) {
        assert(WTF.isMainThread())
        mainThreadOversample = oversample
        // This synchronizes with process().
        guarded.withLock { state in
            state.oversample = oversample
            guard oversample != .none else {
                return
            }
            for i in kernels.indices {
                kernels[i].enableOversampling()
            }
        }
    }

    fileprivate var oversample: WaveShaperOverSample {
        assert(WTF.isMainThread())
        return mainThreadOversample
    }

    fileprivate var curveCount: Int {
        assert(WTF.isMainThread())
        return mainThreadCurve.count
    }

    fileprivate func copyCurve(_ destination: inout MutableSpan<Float>) {
        assert(WTF.isMainThread())
        for i in mainThreadCurve.indices {
            destination[i] = mainThreadCurve[i]
        }
    }

    /// Whether the curve is empty, so that the node renders silence for silence; false while the main thread holds the
    /// lock.
    fileprivate var propagatesSilence: Bool {
        guarded.withLockIfAvailable { $0.curve.isEmpty } ?? false
    }
}

/// BiquadProcessor: the filter type and the four parameters BiquadFilterNode creates, read by a kernel per channel.
///
/// There is no lock: the main thread sets the type, which resets the kernels, with the graph
/// lock held, and the rendering thread reads the type and processes the kernels without it.
final class BiquadProcessorState: AudioProcessorState {
    private let frequency: WebCore.AudioParam
    private let q: WebCore.AudioParam
    private let gain: WebCore.AudioParam
    private let detune: WebCore.AudioParam
    private var kernels = UniqueArray<BiquadKernel>()

    private(set) var type = WebCore.BiquadFilterType.Lowpass

    private var filterCoefficientsDirty = true
    private(set) var hasSampleAccurateValues = false
    private(set) var shouldUseARate = true
    private var hasJustReset = true

    init(
        sampleRate: Float,
        numberOfChannels: Int,
        frequency: WebCore.AudioParam,
        q: WebCore.AudioParam,
        gain: WebCore.AudioParam,
        detune: WebCore.AudioParam
    ) {
        self.frequency = frequency
        self.q = q
        self.gain = gain
        self.detune = detune
        super.init(sampleRate: sampleRate, numberOfChannels: numberOfChannels)
    }

    override func createKernels(_ count: Int) {
        var kernels = UniqueArray<BiquadKernel>(capacity: count)
        for _ in 0..<count {
            kernels.append(BiquadKernel(sampleRate: sampleRate))
        }
        self.kernels = kernels
        hasJustReset = true
    }

    override func destroyKernels() {
        kernels = UniqueArray()
    }

    override func process(_ source: WebCore.AudioBus, _ destination: WebCore.AudioBus, _ framesToProcess: Int) {
        guard isInitialized else {
            destination.zero()
            return
        }

        checkForDirtyCoefficients()

        processKernels(&kernels, source, destination, framesToProcess)
    }

    private func processKernels(
        _ kernels: inout UniqueArray<BiquadKernel>,
        _ source: WebCore.AudioBus,
        _ destination: WebCore.AudioBus,
        _ framesToProcess: Int
    ) {
        // Recompute filter coefficients if any of the parameters have changed.
        // FIXME: as an optimization, implement a way that a Biquad object can simply copy its internal filter
        // coefficients from another Biquad object.
        // Then re-factor this code to only run for the first BiquadKernel of each BiquadProcessorState.
        if filterCoefficientsDirty {
            for channel in 0..<kernels.count {
                updateCoefficients(&kernels[channel], framesToProcess)
            }
        }
        source.forEachChannel(kernels.count, frames: framesToProcess, processingInto: destination) { channel, input, output in
            if let input {
                kernels[channel].process(input, &output)
            } else {
                kernels[channel].processInPlace(&output, framesToProcess)
            }
        }
    }

    override func processOnlyAudioParams(_ framesToProcess: Int) {
        var values = RenderQuantumValues(repeating: 0)
        var valuesSpan = values.mutableSpan
        frequency.calculateSampleAccurateValues(&valuesSpan, framesToProcess)
        q.calculateSampleAccurateValues(&valuesSpan, framesToProcess)
        gain.calculateSampleAccurateValues(&valuesSpan, framesToProcess)
        detune.calculateSampleAccurateValues(&valuesSpan, framesToProcess)
    }

    override func resetKernels() {
        // Forces snap to parameter values - first time.
        // Any processing depending on this value must set it to false at the appropriate time.
        hasJustReset = true
        for i in kernels.indices {
            kernels[i].reset()
        }
    }

    override var tailTime: Double {
        // It is expected that all the kernels have the same tailTime.
        kernels.isEmpty ? 0 : kernels[0].tailTime
    }

    /// Resets the filter memory if the type changes, with the graph lock held.
    func setType(_ type: WebCore.BiquadFilterType) {
        if type != self.type {
            self.type = type
            reset() // The filter state must be reset only if the type has changed.
        }
    }

    func responseKernel() -> BiquadKernel {
        // Compute the frequency response on a separate temporary kernel
        // to avoid interfering with the processing running in the audio
        // thread on the main kernels.
        var kernel = BiquadKernel(sampleRate: sampleRate)

        // Get a copy of the current biquad filter coefficients so we can update
        // |responseKernel| with these values.
        let cutoffFrequency: InlineArray<1, Float> = [frequency.value()]
        let q: InlineArray<1, Float> = [self.q.value()]
        let gain: InlineArray<1, Float> = [self.gain.value()]
        let detune: InlineArray<1, Float> = [self.detune.value()]
        kernel.updateCoefficients(1, type, cutoffFrequency.span, q.span, gain.span, detune.span)
        return kernel
    }

    private func updateCoefficients(_ kernel: inout BiquadKernel, _ framesToProcess: Int) {
        if hasSampleAccurateValues && shouldUseARate {
            precondition(framesToProcess <= WebCore.AudioUtilities.renderQuantumSize)
            // Use float arrays instead of AudioFloatArray to avoid heap allocations on the audio thread.
            var cutoffFrequency = RenderQuantumValues(repeating: 0)
            var q = RenderQuantumValues(repeating: 0)
            var gain = RenderQuantumValues(repeating: 0)
            var detune = RenderQuantumValues(repeating: 0) // in cents
            var cutoffFrequencySpan = cutoffFrequency.mutableSpan
            frequency.calculateSampleAccurateValues(&cutoffFrequencySpan, framesToProcess)
            var qSpan = q.mutableSpan
            self.q.calculateSampleAccurateValues(&qSpan, framesToProcess)
            var gainSpan = gain.mutableSpan
            self.gain.calculateSampleAccurateValues(&gainSpan, framesToProcess)
            var detuneSpan = detune.mutableSpan
            self.detune.calculateSampleAccurateValues(&detuneSpan, framesToProcess)

            let frames = 0..<framesToProcess
            // If all the values are actually constant for this render (or the
            // automation rate is "k-rate" for all of the AudioParams), we don't need
            // to compute filter coefficients for each frame since they would be the
            // same as the first.
            kernel
                .updateCoefficientsDetectingConstant(
                    framesToProcess,
                    type,
                    cutoffFrequency.span.extracting(frames),
                    q.span.extracting(frames),
                    gain.span.extracting(frames),
                    detune.span.extracting(frames)
                )
        } else {
            let cutoffFrequency: InlineArray<1, Float> = [frequency.finalValue()]
            let q: InlineArray<1, Float> = [self.q.finalValue()]
            let gain: InlineArray<1, Float> = [self.gain.finalValue()]
            let detune: InlineArray<1, Float> = [self.detune.finalValue()]
            kernel.updateCoefficients(1, type, cutoffFrequency.span, q.span, gain.span, detune.span)
        }
    }

    private func checkForDirtyCoefficients() {
        // Deal with smoothing / de-zippering. Start out assuming filter parameters are not changing.

        // The BiquadKernel objects rely on this value to see if they need to re-compute their internal filter coefficients.
        filterCoefficientsDirty = false
        hasSampleAccurateValues = false

        if frequency.hasSampleAccurateValues() || q.hasSampleAccurateValues() || gain.hasSampleAccurateValues()
            || detune.hasSampleAccurateValues()
        {
            filterCoefficientsDirty = true
            hasSampleAccurateValues = true

            shouldUseARate =
                frequency.automationRate() == .ARate || q.automationRate() == .ARate || gain.automationRate() == .ARate
                || detune.automationRate() == .ARate
        } else if hasJustReset {
            // Snap to exact values first time after reset, then smooth for subsequent changes.
            frequency.resetSmoothedValue()
            q.resetSmoothedValue()
            gain.resetSmoothedValue()
            detune.resetSmoothedValue()
            filterCoefficientsDirty = true
            hasJustReset = false
        } else {
            // Smooth all of the filter parameters. If they haven't yet converged to their target value then mark coefficients as dirty.
            let isFrequencyStable = frequency.smooth()
            let isQStable = q.smooth()
            let isGainStable = gain.smooth()
            let isDetuneStable = detune.smooth()
            if !(isFrequencyStable && isQStable && isGainStable && isDetuneStable) {
                filterCoefficientsDirty = true
            }
        }
    }
}

/// DelayProcessor: the delayTime parameter DelayNode creates, read by a delay kernel per channel.
///
/// There is no lock: the main thread initializes the kernels with the graph
/// lock held, and the rendering thread processes them without it.
final class DelayProcessorState: AudioProcessorState {
    private let delayTime: WebCore.AudioParam
    private let maxDelayTime: Double
    private var kernels = UniqueArray<DelayKernel>()
    private var kernelCount = 0
    private var kernelsHaveBuffer = false

    init(sampleRate: Float, numberOfChannels: Int, delayTime: WebCore.AudioParam) {
        self.delayTime = delayTime
        self.maxDelayTime = Double(delayTime.maxValue())
        super.init(sampleRate: sampleRate, numberOfChannels: numberOfChannels)
    }

    override func createKernels(_ count: Int) {
        let hasBuffer = sampleRate > 0 && maxDelayTime >= 0
        let maxDelayFrames: UInt =
            hasBuffer ? UInt(bitPattern: WebCore.AudioUtilities.timeToSampleFrame(maxDelayTime, Double(sampleRate), .Up)) : 0
        var kernels = UniqueArray<DelayKernel>(capacity: count)
        for _ in 0..<count {
            kernels.append(makeDelayKernel(maxDelayTime, sampleRate, maxDelayFrames))
        }
        kernelsHaveBuffer = count > 0 && kernels[0].hasBuffer
        kernelCount = count
        self.kernels = kernels
    }

    override func destroyKernels() {
        kernels = UniqueArray()
        kernelCount = 0
        kernelsHaveBuffer = false
    }

    override func process(_ source: WebCore.AudioBus, _ destination: WebCore.AudioBus, _ framesToProcess: Int) {
        guard isInitialized else {
            destination.zero()
            return
        }

        let channelCountMatches =
            source.numberOfChannels() == destination.numberOfChannels() && Int(source.numberOfChannels()) == kernelCount
        assert(channelCountMatches)
        guard channelCountMatches else {
            return
        }

        let count = kernelCount
        guard kernelsHaveBuffer else {
            return
        }

        // Each channel in turn, as the C++ kernels do: nothing is zeroed for a batch of delay times.
        let firstHasValues = delayTime.hasSampleAccurateValues()
        if !firstHasValues {
            // Without automation or connections the parameter reads only its own state, so the kernels, the lends and the
            // alignment are taken once for all the channels.
            Self.processUnconnected(&kernels, delayTime, source, destination, framesToProcess)
            return
        }

        // A connected parameter pulls its connections' outputs, which can be this node's own output, the destination:
        // its values are read between the channels, with no lend held.
        for channel in 0..<count {
            let hasValues = channel == 0 ? firstHasValues : delayTime.hasSampleAccurateValues()
            if hasValues && delayTime.automationRate() == .ARate {
                var delayTimes = RenderQuantumValues(repeating: 0)
                var delayTimesSpan = delayTimes.mutableSpan
                delayTime.calculateSampleAccurateValues(&delayTimesSpan, framesToProcess)
                Self.processARate(&kernels, channel, delayTimes.span.extracting(0..<framesToProcess), source, destination, framesToProcess)
            } else {
                Self.processKRate(&kernels, channel, Double(delayTime.finalValue()), source, destination, framesToProcess)
            }
        }
    }

    // hasSampleAccurateValues() was false when the first channel read it, so the parameter has no connection (it is
    // true for one), which the render quantum does not change: reading the delay times pulls no output and touches
    // no bus. Each channel still reads them in turn, as above, and the first has the answer already.
    @inline(always)
    private static func processUnconnected(
        _ kernels: inout UniqueArray<DelayKernel>,
        _ delayTime: WebCore.AudioParam,
        _ source: WebCore.AudioBus,
        _ destination: WebCore.AudioBus,
        _ framesToProcess: Int
    ) {
        source.forEachChannel(kernels.count, frames: framesToProcess, processingInto: destination) { channel, input, output in
            if channel > 0 && delayTime.hasSampleAccurateValues() && delayTime.automationRate() == .ARate {
                var delayTimes = RenderQuantumValues(repeating: 0)
                var delayTimesSpan = delayTimes.mutableSpan
                delayTime.calculateSampleAccurateValues(&delayTimesSpan, framesToProcess)
                let delayTimesInFrames = delayTimes.span.extracting(0..<framesToProcess)
                if let input {
                    kernels[channel].processARate(input, &output, delayTimesInFrames)
                } else {
                    kernels[channel].processARateInPlace(&output, framesToProcess, delayTimesInFrames)
                }
            } else {
                let delay = Double(delayTime.finalValue())
                // The interpolation result depends on the destination's offset from a 16-byte boundary.
                let alignment = WebCore.audioBusChannelAlignment(destination, UInt32(channel))
                if let input {
                    kernels[channel].processKRate(input, &output, delay, alignment)
                } else {
                    kernels[channel].processKRateInPlace(&output, framesToProcess, delay, alignment)
                }
            }
        }
    }

    @inline(always)
    private static func processKRate(
        _ kernels: inout UniqueArray<DelayKernel>,
        _ channel: Int,
        _ delay: Double,
        _ source: WebCore.AudioBus,
        _ destination: WebCore.AudioBus,
        _ framesToProcess: Int
    ) {
        source.forEachChannel(channel..<channel + 1, frames: framesToProcess, processingInto: destination) { channel, input, output in
            // The interpolation result depends on the destination's offset from a 16-byte boundary.
            let alignment = WebCore.audioBusChannelAlignment(destination, UInt32(channel))
            if let input {
                kernels[channel].processKRate(input, &output, delay, alignment)
            } else {
                kernels[channel].processKRateInPlace(&output, framesToProcess, delay, alignment)
            }
        }
    }

    @inline(always)
    private static func processARate(
        _ kernels: inout UniqueArray<DelayKernel>,
        _ channel: Int,
        _ delayTimes: Span<Float>,
        _ source: WebCore.AudioBus,
        _ destination: WebCore.AudioBus,
        _ framesToProcess: Int
    ) {
        source.forEachChannel(channel..<channel + 1, frames: framesToProcess, processingInto: destination) { channel, input, output in
            if let input {
                kernels[channel].processARate(input, &output, delayTimes)
            } else {
                kernels[channel].processARateInPlace(&output, framesToProcess, delayTimes)
            }
        }
    }

    override func processOnlyAudioParams(_ framesToProcess: Int) {
        for _ in 0..<kernels.count {
            var values = RenderQuantumValues(repeating: 0)
            var valuesSpan = values.mutableSpan
            delayTime.calculateSampleAccurateValues(&valuesSpan, framesToProcess)
        }
    }

    override func resetKernels() {
        for i in kernels.indices {
            kernels[i].reset()
        }
    }

    override var tailTime: Double {
        // It is expected that all the kernels have the same tailTime.
        kernels.isEmpty ? 0 : kernels[0].tailTime
    }
}

/// The processor AudioBasicProcessorNode holds.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public struct AudioProcessorHandle {
    fileprivate let state: AudioProcessorState
}

/// IIRFilterNode's processor, for its frequency response.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public struct IIRProcessorHandle {
    fileprivate let state: IIRProcessorState
}

/// WaveShaperNode's processor, for its curve and oversampling mode.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public struct WaveShaperProcessorHandle {
    fileprivate let state: WaveShaperProcessorState
}

/// BiquadFilterNode's processor, for its type and frequency response.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public struct BiquadProcessorHandle {
    fileprivate let state: BiquadProcessorState
}

/// BiquadProcessor's constructor, with the node's four parameters, not yet initialized.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public func makeBiquadProcessorHandle(
    _ sampleRate: Float,
    _ numberOfChannels: UInt32,
    _ frequency: WebCore.AudioParam,
    _ q: WebCore.AudioParam,
    _ gain: WebCore.AudioParam,
    _ detune: WebCore.AudioParam
) -> BiquadProcessorHandle {
    let state = BiquadProcessorState(
        sampleRate: sampleRate,
        numberOfChannels: Int(numberOfChannels),
        frequency: frequency,
        q: q,
        gain: gain,
        detune: detune
    )
    return BiquadProcessorHandle(state: state)
}

/// The Biquad processor as the node holds it.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public func audioProcessorHandle(_ biquad: borrowing BiquadProcessorHandle) -> AudioProcessorHandle {
    AudioProcessorHandle(state: biquad.state)
}

/// BiquadProcessor::type.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public func biquadProcessorType(_ handle: borrowing BiquadProcessorHandle) -> WebCore.BiquadFilterType {
    handle.state.type
}

/// BiquadProcessor::setType, with the graph lock held.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public func biquadProcessorSetType(_ handle: borrowing BiquadProcessorHandle, _ type: WebCore.BiquadFilterType) {
    handle.state.setType(type)
}

/// The kernel of BiquadProcessor::getFrequencyResponse, on the main thread.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public func biquadProcessorResponseKernel(_ handle: borrowing BiquadProcessorHandle) -> BiquadKernel {
    handle.state.responseKernel()
}

/// Whether the last render quantum had a sample-accurate parameter, for the benchmarks.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public func biquadProcessorHasSampleAccurateValues(_ handle: borrowing BiquadProcessorHandle) -> Bool {
    handle.state.hasSampleAccurateValues
}

/// Whether the last sample-accurate render quantum had an a-rate parameter, for the benchmarks.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public func biquadProcessorShouldUseARate(_ handle: borrowing BiquadProcessorHandle) -> Bool {
    handle.state.shouldUseARate
}

/// DelayProcessor's constructor, with the node's delayTime parameter, not yet initialized, as the node holds it.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public func makeDelayProcessorHandle(
    _ sampleRate: Float,
    _ numberOfChannels: UInt32,
    _ delayTime: WebCore.AudioParam
) -> AudioProcessorHandle {
    let state = DelayProcessorState(sampleRate: sampleRate, numberOfChannels: Int(numberOfChannels), delayTime: delayTime)
    return AudioProcessorHandle(state: state)
}

/// IIRProcessor's constructor; `feedforward` and `feedback` are the node's options, copied.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public func makeIIRProcessorHandle(
    _ sampleRate: Float,
    _ numberOfChannels: UInt32,
    _ feedforward: AudioDSPSpanConstDouble,
    _ feedback: AudioDSPSpanConstDouble,
    _ isFilterStable: Bool
) -> IIRProcessorHandle {
    // Safety: the caller owns this buffer for the call and nothing else writes it, as the top of the file says.
    let feedforwardSpan = unsafe Span<Double>(_unsafeCxxSpan: feedforward)
    // Safety: the caller owns this buffer for the call and nothing else writes it, as the top of the file says.
    let feedbackSpan = unsafe Span<Double>(_unsafeCxxSpan: feedback)
    return makeIIRProcessorHandle(sampleRate, numberOfChannels, feedforwardSpan, feedbackSpan, isFilterStable)
}

internal func makeIIRProcessorHandle(
    _ sampleRate: Float,
    _ numberOfChannels: UInt32,
    _ feedforward: Span<Double>,
    _ feedback: Span<Double>,
    _ isFilterStable: Bool
) -> IIRProcessorHandle {
    let state = IIRProcessorState(
        sampleRate: sampleRate,
        numberOfChannels: Int(numberOfChannels),
        feedforward: feedforward,
        feedback: feedback,
        isFilterStable: isFilterStable
    )
    return IIRProcessorHandle(state: state)
}

/// A WaveShaperProcessor with no curve, not yet initialized.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public func makeWaveShaperProcessorHandle(_ sampleRate: Float, _ numberOfChannels: UInt32) -> WaveShaperProcessorHandle {
    WaveShaperProcessorHandle(state: WaveShaperProcessorState(sampleRate: sampleRate, numberOfChannels: Int(numberOfChannels)))
}

/// The IIR processor as the node holds it.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public func audioProcessorHandle(_ iir: borrowing IIRProcessorHandle) -> AudioProcessorHandle {
    AudioProcessorHandle(state: iir.state)
}

/// The WaveShaper processor as the node holds it.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public func audioProcessorHandle(_ waveShaper: borrowing WaveShaperProcessorHandle) -> AudioProcessorHandle {
    AudioProcessorHandle(state: waveShaper.state)
}

/// Allocates the processor's kernels and marks it initialized, with the graph lock held.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public func audioProcessorInitialize(_ handle: borrowing AudioProcessorHandle) {
    handle.state.initialize()
}

/// Frees the processor's kernels and marks it uninitialized, with the graph lock held.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public func audioProcessorUninitialize(_ handle: borrowing AudioProcessorHandle) {
    handle.state.uninitialize()
}

/// Whether the processor is initialized.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public func audioProcessorIsInitialized(_ handle: borrowing AudioProcessorHandle) -> Bool {
    handle.state.isInitialized
}

/// The processor's channel count.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public func audioProcessorNumberOfChannels(_ handle: borrowing AudioProcessorHandle) -> UInt32 {
    UInt32(handle.state.numberOfChannels)
}

/// Sets the processor's channel count, with the graph lock held.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public func audioProcessorSetNumberOfChannels(_ handle: borrowing AudioProcessorHandle, _ numberOfChannels: UInt32) {
    handle.state.setNumberOfChannels(Int(numberOfChannels))
}

/// Renders `framesToProcess` frames from `source` into `destination`, on the rendering thread.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public func audioProcessorProcess(
    _ handle: borrowing AudioProcessorHandle,
    _ source: WebCore.AudioBus,
    _ destination: WebCore.AudioBus,
    _ framesToProcess: Int
) {
    handle.state.process(source, destination, framesToProcess)
}

/// Advances the processor's AudioParams, on the rendering thread for a render quantum the node does not render.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public func audioProcessorProcessOnlyAudioParams(_ handle: borrowing AudioProcessorHandle, _ framesToProcess: Int) {
    handle.state.processOnlyAudioParams(framesToProcess)
}

/// Clears the processor's kernel state.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public func audioProcessorReset(_ handle: borrowing AudioProcessorHandle) {
    handle.state.reset()
}

/// The processor's tail time in seconds.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public func audioProcessorTailTime(_ handle: borrowing AudioProcessorHandle) -> Double {
    handle.state.tailTime
}

/// The processor's latency in seconds.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public func audioProcessorLatencyTime(_ handle: borrowing AudioProcessorHandle) -> Double {
    handle.state.latencyTime
}

/// IIRProcessor::getFrequencyResponse's kernel call; computeFrequencyResponseOnDisjointArrays passes arrays that
/// overlap neither each other nor `frequencyHz`.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public func iirProcessorFrequencyResponse(
    _ handle: borrowing IIRProcessorHandle,
    _ frequencyHz: AudioDSPSpanConstFloat,
    _ magResponse: AudioDSPSpanFloat,
    _ phaseResponse: AudioDSPSpanFloat
) {
    // Safety: the caller owns this buffer for the call and nothing else writes it, as the top of the file says.
    let frequencySpan = unsafe Span<Float>(_unsafeCxxSpan: frequencyHz)
    // Safety: the caller owns this buffer for the call and nothing else writes it, as the top of the file says.
    var magSpan = unsafe MutableSpan<Float>(_unsafeCxxSpan: magResponse)
    // Safety: the caller owns this buffer for the call and nothing else writes it, as the top of the file says.
    var phaseSpan = unsafe MutableSpan<Float>(_unsafeCxxSpan: phaseResponse)
    iirProcessorFrequencyResponse(handle, frequencySpan, &magSpan, &phaseSpan)
}

internal func iirProcessorFrequencyResponse(
    _ handle: borrowing IIRProcessorHandle,
    _ frequencyHz: Span<Float>,
    _ magResponse: inout MutableSpan<Float>,
    _ phaseResponse: inout MutableSpan<Float>
) {
    handle.state.frequencyResponse(frequencyHz, &magResponse, &phaseResponse)
}

/// WaveShaperProcessor::setCurveForBindings, on the main thread: `curve` is the script's array, copied.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public func waveShaperSetCurve(_ handle: borrowing WaveShaperProcessorHandle, _ curve: AudioDSPSpanConstFloat) {
    // Safety: the caller owns this buffer for the call and nothing else writes it, as the top of the file says.
    let curveSpan = unsafe Span<Float>(_unsafeCxxSpan: curve)
    waveShaperSetCurve(handle, curveSpan)
}

internal func waveShaperSetCurve(_ handle: borrowing WaveShaperProcessorHandle, _ curve: Span<Float>) {
    handle.state.setCurve(copyOf(curve))
}

/// WaveShaperNode::setCurveForBindings(), on the main thread.
///
/// A curve, when there is one, has at least two values, and the processor keeps its own copy of them, so that later
/// changes to the script's array have no effect. No curve clears the processor's.
///
/// The caller passes the script's array as a span, once, and whether there is an array.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public func waveShaperNodeSetCurve(
    _ handle: borrowing WaveShaperProcessorHandle,
    _ hasCurve: Bool,
    _ curve: AudioDSPSpanConstFloat
) -> WebCore.AudioNodeExceptionOrVoid {
    if !hasCurve {
        return waveShaperNodeClearCurve(handle)
    }

    // Safety: the caller owns this buffer for the call and nothing else writes it, as the top of the file says.
    let curveSpan = unsafe Span<Float>(_unsafeCxxSpan: curve)
    return waveShaperNodeSetCurve(handle, curveSpan)
}

internal func waveShaperNodeClearCurve(_ handle: borrowing WaveShaperProcessorHandle) -> WebCore.AudioNodeExceptionOrVoid {
    handle.state.setCurve([])
    return WebCore.AudioNodeExceptionOrVoid()
}

internal func waveShaperNodeSetCurve(
    _ handle: borrowing WaveShaperProcessorHandle,
    _ curve: Span<Float>
) -> WebCore.AudioNodeExceptionOrVoid {
    guard curve.count >= 2 else {
        return audioNodeException(.InvalidStateError, "Length of curve array cannot be less than 2")
    }

    handle.state.setCurve(copyOf(curve))
    return WebCore.AudioNodeExceptionOrVoid()
}

/// The curve's length, on the main thread.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public func waveShaperCurveLength(_ handle: borrowing WaveShaperProcessorHandle) -> Int {
    handle.state.curveCount
}

/// Copies the curve into `destination`, which has its length, on the main thread.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public func waveShaperCopyCurve(_ handle: borrowing WaveShaperProcessorHandle, _ destination: AudioDSPSpanFloat) {
    // Safety: the caller owns this buffer for the call and nothing else writes it, as the top of the file says.
    var destinationSpan = unsafe MutableSpan<Float>(_unsafeCxxSpan: destination)
    waveShaperCopyCurve(handle, &destinationSpan)
}

internal func waveShaperCopyCurve(_ handle: borrowing WaveShaperProcessorHandle, _ destination: inout MutableSpan<Float>) {
    handle.state.copyCurve(&destination)
}

/// WaveShaperProcessor::setOversampleForBindings, called by WaveShaperNode with the graph lock held.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public func waveShaperSetOversample(_ handle: borrowing WaveShaperProcessorHandle, _ type: WebCore.OverSampleType) {
    switch type {
    case .None:
        handle.state.setOversample(.none)
    case ._2x:
        handle.state.setOversample(.twice)
    case ._4x:
        handle.state.setOversample(.fourTimes)
    @unknown default:
        assertionFailure()
        handle.state.setOversample(.none)
    }
}

/// WaveShaperProcessor::oversample, on the main thread.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public func waveShaperOversample(_ handle: borrowing WaveShaperProcessorHandle) -> WebCore.OverSampleType {
    switch handle.state.oversample {
    case .none:
        return .None
    case .twice:
        return ._2x
    case .fourTimes:
        return ._4x
    }
}

/// WaveShaperNode::propagatesSilence: whether there is no curve, and false when the lock is busy.
#if hasFeature(Embedded)
@_expose(!Cxx)
#else
@_expose(Cxx)
#endif
public func waveShaperPropagatesSilence(_ handle: borrowing WaveShaperProcessorHandle) -> Bool {
    handle.state.propagatesSilence
}

#if hasFeature(Embedded)
// Embedded Swift emits no type metadata, which the C++ header copies and destroys a Swift struct with, so in
// Embedded Swift C++ holds an AudioProcessorHandle, IIRProcessorHandle, WaveShaperProcessorHandle or
// BiquadProcessorHandle in its box, and calls these forms of their functions.
/// The box C++ holds an AudioProcessorHandle in under Embedded Swift.
@_expose(Cxx)
public final class AudioProcessorHandleBox {
    var handle: AudioProcessorHandle

    init(_ handle: consuming AudioProcessorHandle) {
        self.handle = handle
    }
}

/// The box C++ holds an IIRProcessorHandle in under Embedded Swift.
@_expose(Cxx)
public final class IIRProcessorHandleBox {
    var handle: IIRProcessorHandle

    init(_ handle: consuming IIRProcessorHandle) {
        self.handle = handle
    }
}

/// The box C++ holds a WaveShaperProcessorHandle in under Embedded Swift.
@_expose(Cxx)
public final class WaveShaperProcessorHandleBox {
    var handle: WaveShaperProcessorHandle

    init(_ handle: consuming WaveShaperProcessorHandle) {
        self.handle = handle
    }
}

/// The box C++ holds a BiquadProcessorHandle in under Embedded Swift.
@_expose(Cxx)
public final class BiquadProcessorHandleBox {
    var handle: BiquadProcessorHandle

    init(_ handle: consuming BiquadProcessorHandle) {
        self.handle = handle
    }
}

/// Makes the boxed handle of a BiquadProcessor.
@_expose(Cxx)
public func makeBiquadProcessorHandleBox(
    _ sampleRate: Float,
    _ numberOfChannels: UInt32,
    _ frequency: WebCore.AudioParam,
    _ q: WebCore.AudioParam,
    _ gain: WebCore.AudioParam,
    _ detune: WebCore.AudioParam
) -> BiquadProcessorHandleBox {
    BiquadProcessorHandleBox(makeBiquadProcessorHandle(sampleRate, numberOfChannels, frequency, q, gain, detune))
}

/// The boxed AudioProcessorHandle of a boxed BiquadProcessorHandle.
@_expose(Cxx)
public func audioProcessorHandle(_ biquad: BiquadProcessorHandleBox) -> AudioProcessorHandleBox {
    AudioProcessorHandleBox(audioProcessorHandle(biquad.handle))
}

/// The boxed form of biquadProcessorType().
@_expose(Cxx)
public func biquadProcessorType(_ handle: BiquadProcessorHandleBox) -> WebCore.BiquadFilterType {
    biquadProcessorType(handle.handle)
}

/// The boxed form of biquadProcessorSetType().
@_expose(Cxx)
public func biquadProcessorSetType(_ handle: BiquadProcessorHandleBox, _ type: WebCore.BiquadFilterType) {
    biquadProcessorSetType(handle.handle, type)
}

/// The boxed form of biquadProcessorResponseKernel().
@_expose(Cxx)
public func biquadProcessorResponseKernel(_ handle: BiquadProcessorHandleBox) -> BiquadKernelBox {
    BiquadKernelBox(biquadProcessorResponseKernel(handle.handle))
}

/// The boxed form of biquadProcessorHasSampleAccurateValues().
@_expose(Cxx)
public func biquadProcessorHasSampleAccurateValues(_ handle: BiquadProcessorHandleBox) -> Bool {
    biquadProcessorHasSampleAccurateValues(handle.handle)
}

/// The boxed form of biquadProcessorShouldUseARate().
@_expose(Cxx)
public func biquadProcessorShouldUseARate(_ handle: BiquadProcessorHandleBox) -> Bool {
    biquadProcessorShouldUseARate(handle.handle)
}

/// Makes the boxed handle of a DelayProcessor.
@_expose(Cxx)
public func makeDelayProcessorHandleBox(
    _ sampleRate: Float,
    _ numberOfChannels: UInt32,
    _ delayTime: WebCore.AudioParam
) -> AudioProcessorHandleBox {
    AudioProcessorHandleBox(makeDelayProcessorHandle(sampleRate, numberOfChannels, delayTime))
}

/// Makes the boxed handle of an IIRProcessor.
@_expose(Cxx)
public func makeIIRProcessorHandleBox(
    _ sampleRate: Float,
    _ numberOfChannels: UInt32,
    _ feedforward: AudioDSPSpanConstDouble,
    _ feedback: AudioDSPSpanConstDouble,
    _ isFilterStable: Bool
) -> IIRProcessorHandleBox {
    // Safety: the caller owns this buffer for the call and nothing else writes it, as the top of the file says.
    let feedforwardSpan = unsafe Span<Double>(_unsafeCxxSpan: feedforward)
    // Safety: the caller owns this buffer for the call and nothing else writes it, as the top of the file says.
    let feedbackSpan = unsafe Span<Double>(_unsafeCxxSpan: feedback)
    return IIRProcessorHandleBox(makeIIRProcessorHandle(sampleRate, numberOfChannels, feedforwardSpan, feedbackSpan, isFilterStable))
}

/// Makes the boxed handle of a WaveShaperProcessor.
@_expose(Cxx)
public func makeWaveShaperProcessorHandleBox(_ sampleRate: Float, _ numberOfChannels: UInt32) -> WaveShaperProcessorHandleBox {
    WaveShaperProcessorHandleBox(makeWaveShaperProcessorHandle(sampleRate, numberOfChannels))
}

/// The boxed AudioProcessorHandle of a boxed IIRProcessorHandle.
@_expose(Cxx)
public func audioProcessorHandle(_ iir: IIRProcessorHandleBox) -> AudioProcessorHandleBox {
    AudioProcessorHandleBox(audioProcessorHandle(iir.handle))
}

/// The boxed AudioProcessorHandle of a boxed WaveShaperProcessorHandle.
@_expose(Cxx)
public func audioProcessorHandle(_ waveShaper: WaveShaperProcessorHandleBox) -> AudioProcessorHandleBox {
    AudioProcessorHandleBox(audioProcessorHandle(waveShaper.handle))
}

/// The boxed form of audioProcessorInitialize().
@_expose(Cxx)
public func audioProcessorInitialize(_ handle: AudioProcessorHandleBox) {
    audioProcessorInitialize(handle.handle)
}

/// The boxed form of audioProcessorUninitialize().
@_expose(Cxx)
public func audioProcessorUninitialize(_ handle: AudioProcessorHandleBox) {
    audioProcessorUninitialize(handle.handle)
}

/// The boxed form of audioProcessorIsInitialized().
@_expose(Cxx)
public func audioProcessorIsInitialized(_ handle: AudioProcessorHandleBox) -> Bool {
    audioProcessorIsInitialized(handle.handle)
}

/// The boxed form of audioProcessorNumberOfChannels().
@_expose(Cxx)
public func audioProcessorNumberOfChannels(_ handle: AudioProcessorHandleBox) -> UInt32 {
    audioProcessorNumberOfChannels(handle.handle)
}

/// The boxed form of audioProcessorSetNumberOfChannels().
@_expose(Cxx)
public func audioProcessorSetNumberOfChannels(_ handle: AudioProcessorHandleBox, _ numberOfChannels: UInt32) {
    audioProcessorSetNumberOfChannels(handle.handle, numberOfChannels)
}

/// The boxed form of audioProcessorProcess().
@_expose(Cxx)
public func audioProcessorProcess(
    _ handle: AudioProcessorHandleBox,
    _ source: WebCore.AudioBus,
    _ destination: WebCore.AudioBus,
    _ framesToProcess: Int
) {
    audioProcessorProcess(handle.handle, source, destination, framesToProcess)
}

/// The boxed form of audioProcessorProcessOnlyAudioParams().
@_expose(Cxx)
public func audioProcessorProcessOnlyAudioParams(_ handle: AudioProcessorHandleBox, _ framesToProcess: Int) {
    audioProcessorProcessOnlyAudioParams(handle.handle, framesToProcess)
}

/// The boxed form of audioProcessorReset().
@_expose(Cxx)
public func audioProcessorReset(_ handle: AudioProcessorHandleBox) {
    audioProcessorReset(handle.handle)
}

/// The boxed form of audioProcessorTailTime().
@_expose(Cxx)
public func audioProcessorTailTime(_ handle: AudioProcessorHandleBox) -> Double {
    audioProcessorTailTime(handle.handle)
}

/// The boxed form of audioProcessorLatencyTime().
@_expose(Cxx)
public func audioProcessorLatencyTime(_ handle: AudioProcessorHandleBox) -> Double {
    audioProcessorLatencyTime(handle.handle)
}

/// The boxed form of iirProcessorFrequencyResponse().
@_expose(Cxx)
public func iirProcessorFrequencyResponse(
    _ handle: IIRProcessorHandleBox,
    _ cxxFrequencyHz: AudioDSPSpanConstFloat,
    _ cxxMagResponse: AudioDSPSpanFloat,
    _ cxxPhaseResponse: AudioDSPSpanFloat
) {
    // Safety: the caller owns this buffer for the call and nothing else writes it, as the top of the file says.
    let frequencySpan = unsafe Span<Float>(_unsafeCxxSpan: cxxFrequencyHz)
    // Safety: the caller owns this buffer for the call and nothing else writes it, as the top of the file says.
    var magSpan = unsafe MutableSpan<Float>(_unsafeCxxSpan: cxxMagResponse)
    // Safety: the caller owns this buffer for the call and nothing else writes it, as the top of the file says.
    var phaseSpan = unsafe MutableSpan<Float>(_unsafeCxxSpan: cxxPhaseResponse)
    iirProcessorFrequencyResponse(handle.handle, frequencySpan, &magSpan, &phaseSpan)
}

/// The boxed form of waveShaperSetCurve().
@_expose(Cxx)
public func waveShaperSetCurve(_ handle: WaveShaperProcessorHandleBox, _ cxxCurve: AudioDSPSpanConstFloat) {
    // Safety: the caller owns this buffer for the call and nothing else writes it, as the top of the file says.
    let curveSpan = unsafe Span<Float>(_unsafeCxxSpan: cxxCurve)
    waveShaperSetCurve(handle.handle, curveSpan)
}

/// The boxed form of waveShaperNodeSetCurve().
@_expose(Cxx)
public func waveShaperNodeSetCurve(
    _ handle: WaveShaperProcessorHandleBox,
    _ hasCurve: Bool,
    _ cxxCurve: AudioDSPSpanConstFloat
) -> WebCore.AudioNodeExceptionOrVoid {
    if !hasCurve {
        return waveShaperNodeClearCurve(handle.handle)
    }
    // Safety: the caller owns this buffer for the call and nothing else writes it, as the top of the file says.
    let curveSpan = unsafe Span<Float>(_unsafeCxxSpan: cxxCurve)
    return waveShaperNodeSetCurve(handle.handle, curveSpan)
}

/// The boxed form of waveShaperCurveLength().
@_expose(Cxx)
public func waveShaperCurveLength(_ handle: WaveShaperProcessorHandleBox) -> Int {
    waveShaperCurveLength(handle.handle)
}

/// The boxed form of waveShaperCopyCurve().
@_expose(Cxx)
public func waveShaperCopyCurve(_ handle: WaveShaperProcessorHandleBox, _ cxxDestination: AudioDSPSpanFloat) {
    // Safety: the caller owns this buffer for the call and nothing else writes it, as the top of the file says.
    var destinationSpan = unsafe MutableSpan<Float>(_unsafeCxxSpan: cxxDestination)
    waveShaperCopyCurve(handle.handle, &destinationSpan)
}

/// The boxed form of waveShaperSetOversample().
@_expose(Cxx)
public func waveShaperSetOversample(_ handle: WaveShaperProcessorHandleBox, _ type: WebCore.OverSampleType) {
    waveShaperSetOversample(handle.handle, type)
}

/// The boxed form of waveShaperOversample().
@_expose(Cxx)
public func waveShaperOversample(_ handle: WaveShaperProcessorHandleBox) -> WebCore.OverSampleType {
    waveShaperOversample(handle.handle)
}

/// The boxed form of waveShaperPropagatesSilence().
@_expose(Cxx)
public func waveShaperPropagatesSilence(_ handle: WaveShaperProcessorHandleBox) -> Bool {
    waveShaperPropagatesSilence(handle.handle)
}
#endif
