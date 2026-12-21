// Copyright (C) 2010 Google Inc. All rights reserved.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions
// are met:
//
// 1.  Redistributions of source code must retain the above copyright
//     notice, this list of conditions and the following disclaimer.
// 2.  Redistributions in binary form must reproduce the above copyright
//     notice, this list of conditions and the following disclaimer in the
//     documentation and/or other materials provided with the distribution.
// 3.  Neither the name of Apple Inc. ("Apple") nor the names of
//     its contributors may be used to endorse or promote products derived
//     from this software without specific prior written permission.
//
// THIS SOFTWARE IS PROVIDED BY APPLE AND ITS CONTRIBUTORS "AS IS" AND ANY
// EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
// WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
// DISCLAIMED. IN NO EVENT SHALL APPLE OR ITS CONTRIBUTORS BE LIABLE FOR ANY
// DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
// (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
// LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND
// ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF
// THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
//
// Copyright (C) 2010 Google Inc. All rights reserved.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions
// are met:
// 1.  Redistributions of source code must retain the above copyright
//    notice, this list of conditions and the following disclaimer.
// 2.  Redistributions in binary form must reproduce the above copyright
//    notice, this list of conditions and the following disclaimer in the
//    documentation and/or other materials provided with the distribution.
//
// THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS'' AND ANY
// EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
// WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
// DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS BE LIABLE FOR ANY
// DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
// (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
// LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON
// ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
// SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

// The panner's azimuth and elevation, and its distance and cone gains (OpenAL's models), and PannerNode's state under
// the lock that synchronizes its render with its setters. Multiply-adds are fused where Clang's -ffp-contract=on fuses
// them (addingContractedProduct).

internal import Synchronization
public import WebCore_Private.AudioDSPBoundaryTypes
internal import WebCore_Private.Core.AudioBus
internal import WebCore_Private.Core.AudioListener
internal import WebCore_Private.Core.AudioNode
internal import WebCore_Private.Core.AudioParam
internal import WebCore_Private.Core.AudioUtilities
internal import WebCore_Private.Core.BaseAudioContext
internal import WebCore_Private.Core.FloatPoint3D
internal import WebCore_Private.Core.PannerNode
internal import wtf
internal import wtf.Core.Stopwatch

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

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

// DistanceModelType's raw values. PannerNode.cpp checks them with static_asserts.
private let distanceModelLinear = 0
private let distanceModelInverse = 1
private let distanceModelExponential = 2

/// The distance gain. `model` is DistanceModelType's raw value; another value gives 0.
@_expose(Cxx)
public func distanceEffectGain(
    _ model: Int,
    _ isClamped: Bool,
    _ refDistance: Double,
    _ maxDistance: Double,
    _ rolloffFactor: Double,
    _ distance: Double
) -> Double {
    // Not beyond the maximum distance; if clamped, not closer than the reference distance.
    var distance = audioCxxMinDouble(distance, maxDistance)
    if isClamped { distance = audioCxxMaxDouble(distance, refDistance) }

    switch model {
    case distanceModelLinear:
        // Clamp the rolloff to [0, 1].
        let clampedRolloffFactor = rolloffFactor < 0.0 ? 0.0 : (1.0 < rolloffFactor ? 1.0 : rolloffFactor)
        // The spec permits refDistance == maxDistance; avoid the division by zero.
        if refDistance == maxDistance { return 1.0 - clampedRolloffFactor }
        // A gain that decreases linearly from 1 at refDistance to maxDistance.
        return 1.0 - clampedRolloffFactor * (distance - refDistance) / (maxDistance - refDistance)
    case distanceModelInverse:
        // The spec clamps distance to at least refDistance for this model, so the only division by zero left is
        // both being 0.
        if refDistance == 0 && distance == 0 { return 0 }
        return refDistance / refDistance.addingContractedProduct(rolloffFactor, audioCxxMaxDouble(distance, refDistance) - refDistance)
    case distanceModelExponential:
        if refDistance == 0 && distance == 0 { return 0 }
        return pow(audioCxxMaxDouble(distance, refDistance) / refDistance, -rolloffFactor)
    default:
        return 0.0
    }
}

/// Normalizes as FloatPoint3D::normalize does; the length is hypot from the port's math library.
@inline(always)
private func coneNormalized(_ x: Float, _ y: Float, _ z: Float) -> (Float, Float, Float) {
    var v = WebCore.FloatPoint3D(x, y, z)
    v.normalize()
    return (v.x(), v.y(), v.z())
}

/// FloatPoint3D::dot: x * x' + y * y' + z * z', in float, contracted as fma(z, z', fma(x, x', y * y')).
@inline(always)
private func contractedDot(_ ax: Float, _ ay: Float, _ az: Float, _ bx: Float, _ by: Float, _ bz: Float) -> Float {
    (ay * by).addingContractedProduct(ax, bx).addingContractedProduct(az, bz)
}

@inline(always)
private func pannerDot(_ a: WebCore.FloatPoint3D, _ b: WebCore.FloatPoint3D) -> Float {
    contractedDot(a.x(), a.y(), a.z(), b.x(), b.y(), b.z())
}

/// FloatPoint3D::cross: each coordinate p * q - r * s, in float, contracted as fma(p, q, -(r * s)).
@inline(always)
private func pannerCross(_ a: WebCore.FloatPoint3D, _ b: WebCore.FloatPoint3D) -> WebCore.FloatPoint3D {
    WebCore.FloatPoint3D(
        (-(a.z() * b.y())).addingContractedProduct(a.y(), b.z()),
        (-(a.x() * b.z())).addingContractedProduct(a.z(), b.x()),
        (-(a.y() * b.x())).addingContractedProduct(a.x(), b.y())
    )
}

/// The azimuth and elevation of a source, in degrees, as the listener at its position, facing front with its up
/// vector, hears it; both 0 when the source is at the listener's position.
@_expose(Cxx)
public func pannerAzimuthElevation(
    _ sourceX: Float,
    _ sourceY: Float,
    _ sourceZ: Float,
    _ listenerX: Float,
    _ listenerY: Float,
    _ listenerZ: Float,
    _ frontX: Float,
    _ frontY: Float,
    _ frontZ: Float,
    _ upX: Float,
    _ upY: Float,
    _ upZ: Float
) -> PannerAzimuthElevation {
    // Calculate the source-listener vector
    var sourceListener = WebCore.FloatPoint3D(sourceX - listenerX, sourceY - listenerY, sourceZ - listenerZ)

    if sourceListener.isZero() {
        // degenerate case if source and listener are at the same point
        return PannerAzimuthElevation(azimuth: 0, elevation: 0)
    }
    sourceListener.normalize()

    // Align axes
    let listenerFront = WebCore.FloatPoint3D(frontX, frontY, frontZ)
    var listenerRight = pannerCross(listenerFront, WebCore.FloatPoint3D(upX, upY, upZ))
    listenerRight.normalize()
    var listenerFrontNorm = listenerFront
    listenerFrontNorm.normalize()
    let up = pannerCross(listenerRight, listenerFrontNorm)

    let upProjection = pannerDot(sourceListener, up)
    var projectedSource = WebCore.FloatPoint3D(
        sourceListener.x() - upProjection * up.x(),
        sourceListener.y() - upProjection * up.y(),
        sourceListener.z() - upProjection * up.z()
    )
    projectedSource.normalize()

    // std::clamp to [-1, 1], acos and rad2deg in float, then fixNANs.
    let rightCosine = pannerDot(projectedSource, listenerRight)
    let clampedRightCosine: Float = rightCosine < -1 ? -1 : (1 < rightCosine ? 1 : rightCosine)
    // WTF's degreesPerRadianFloat: 180 over std::numbers::pi_v<float>, which is Double.pi rounded to nearest.
    let degreesPerRadian: Float = 180 / Float(Double.pi)
    var azimuth = Double(acos(clampedRightCosine) * degreesPerRadian)
    if !azimuth.isFinite { azimuth = 0 } // avoid illegal values

    // Source  in front or behind the listener
    if pannerDot(projectedSource, listenerFrontNorm) < 0 { azimuth = 360.0 - azimuth }

    // Make azimuth relative to "front" and not "right" listener vector
    if azimuth >= 0.0 && azimuth <= 270.0 {
        azimuth = 90.0 - azimuth
    } else {
        azimuth = 450.0 - azimuth
    }

    // Elevation
    var elevation = 90.0 - 180.0 * Double(acos(upProjection)) / Double.pi
    if !elevation.isFinite { elevation = 0 } // avoid illegal values

    if elevation > 90.0 {
        elevation = 180.0 - elevation
    } else if elevation < -90.0 {
        elevation = -180.0 - elevation
    }

    return PannerAzimuthElevation(azimuth: azimuth, elevation: elevation)
}

/// The cone gain of a source, with the positions and the orientation as their coordinates; angles are in degrees.
@_expose(Cxx)
public func coneEffectGain(
    _ innerAngle: Double,
    _ outerAngle: Double,
    _ outerGain: Double,
    _ sourceX: Float,
    _ sourceY: Float,
    _ sourceZ: Float,
    _ orientationX: Float,
    _ orientationY: Float,
    _ orientationZ: Float,
    _ listenerX: Float,
    _ listenerY: Float,
    _ listenerZ: Float
) -> Double {
    // No cone: unity gain.
    if (orientationX == 0 && orientationY == 0 && orientationZ == 0) || (innerAngle == 360.0 && outerAngle == 360.0) {
        return 1.0
    }

    // The normalized source-listener vector, and the normalized orientation.
    let toListener = coneNormalized(listenerX - sourceX, listenerY - sourceY, listenerZ - sourceZ)
    let orientation = coneNormalized(orientationX, orientationY, orientationZ)

    let dot = contractedDot(toListener.0, toListener.1, toListener.2, orientation.0, orientation.1, orientation.2)
    // clampTo<double>(dot, -1, 1): rounding can put the dot product just outside [-1, 1], where acos is NaN.
    let value = Double(dot)
    let dotProduct = value >= 1.0 ? 1.0 : (value <= -1.0 ? -1.0 : value)

    // The angle between the orientation and the source-listener vector; the API's angles are whole, not half.
    let absAngle = abs(acos(dotProduct) * (180.0 / Double.pi))
    let absInnerAngle = abs(innerAngle) / 2.0
    let absOuterAngle = abs(outerAngle) / 2.0

    if absAngle <= absInnerAngle { return 1.0 }
    if absAngle >= absOuterAngle { return outerGain }
    // Between the cones, x goes from 0 to 1.
    let x = (absAngle - absInnerAngle) / (absOuterAngle - absInnerAngle)
    return (1.0 - x).addingContractedProduct(outerGain, x)
}

/// The panner's total gain: the distance gain, from the distance between the source and the listener, times the cone
/// gain, in float. `model` is DistanceModelType's raw value.
@_expose(Cxx)
public func pannerDistanceConeGain(
    _ model: Int,
    _ isClamped: Bool,
    _ refDistance: Double,
    _ maxDistance: Double,
    _ rolloffFactor: Double,
    _ innerAngle: Double,
    _ outerAngle: Double,
    _ outerGain: Double,
    _ sourceX: Float,
    _ sourceY: Float,
    _ sourceZ: Float,
    _ orientationX: Float,
    _ orientationY: Float,
    _ orientationZ: Float,
    _ listenerX: Float,
    _ listenerY: Float,
    _ listenerZ: Float
) -> Float {
    let listenerDistance = Double(
        WebCore.FloatPoint3D(sourceX, sourceY, sourceZ).distanceTo(WebCore.FloatPoint3D(listenerX, listenerY, listenerZ))
    )
    let distanceGain = distanceEffectGain(model, isClamped, refDistance, maxDistance, rolloffFactor, listenerDistance)
    let coneGain = coneEffectGain(
        innerAngle,
        outerAngle,
        outerGain,
        sourceX,
        sourceY,
        sourceZ,
        orientationX,
        orientationY,
        orientationZ,
        listenerX,
        listenerY,
        listenerZ
    )

    return Float(distanceGain * coneGain)
}

// MARK: PannerNode's state

/// The panning model and the distance and cone parameters, with DistanceEffect's and ConeEffect's defaults.
private struct PannerParameters: Sendable {
    var panningModel: WebCore.PanningModelType
    var distanceModel = WebCore.DistanceModelType.Inverse
    var refDistance = 1.0
    var maxDistance = 10000.0
    var rolloffFactor = 1.0
    var coneInnerAngle = 360.0
    var coneOuterAngle = 360.0
    var coneOuterGain = 0.0

    /// The total gain of a source.
    ///
    /// DistanceEffect was always clamped: setModel(model, true) was its only setter.
    func distanceConeGain(
        _ sourceX: Float,
        _ sourceY: Float,
        _ sourceZ: Float,
        _ orientationX: Float,
        _ orientationY: Float,
        _ orientationZ: Float,
        _ listenerX: Float,
        _ listenerY: Float,
        _ listenerZ: Float
    ) -> Float {
        pannerDistanceConeGain(
            Int(distanceModel.rawValue),
            true,
            refDistance,
            maxDistance,
            rolloffFactor,
            coneInnerAngle,
            coneOuterAngle,
            coneOuterGain,
            sourceX,
            sourceY,
            sourceZ,
            orientationX,
            orientationY,
            orientationZ,
            listenerX,
            listenerY,
            listenerZ
        )
    }
}

/// A FloatPoint3D's coordinates.
///
/// The synthesized == compares them one by one, as FloatPoint3D's defaulted operator== does.
private struct PannerPoint: Equatable, Sendable {
    var x: Float = 0
    var y: Float = 0
    var z: Float = 0

    init() {}

    init(_ point: WebCore.FloatPoint3D) {
        x = point.x()
        y = point.y()
        z = point.z()
    }
}

/// Everything PannerNode's m_processLock guarded, except the HRTF panner, which stays in C++ (see pan and setHRTFPanner).
///
/// It is not copyable, so it lives only in PannerState's Mutex, and its mutating members run only with the lock held.
private struct PannerGuarded: ~Copyable, Sendable {
    // The ID of the state this lock belongs to. C++ traps on a call with another node's ID, so the panner it reads or
    // writes is always the panner of the node whose state holds this lock.
    let kernelID: Int
    var parameters: PannerParameters
    var cachedAzimuthElevation: PannerAzimuthElevation?
    var cachedConeGain: Float?
    var lastPosition = PannerPoint()
    var lastOrientation = PannerPoint()

    init(kernelID: Int, parameters: PannerParameters) {
        self.kernelID = kernelID
        self.parameters = parameters
    }

    /// PannerNode::process() under the lock.
    mutating func process(
        _ node: WebCore.PannerNode,
        _ source: WebCore.AudioBus,
        _ destination: WebCore.AudioBus,
        _ framesToProcess: Int
    ) {
        // HRTFDatabase should be loaded before proceeding for offline audio context when the panning model is "HRTF".
        if parameters.panningModel == .HRTF && !node.hrtfDatabaseIsLoaded() {
            destination.zero()
            return
        }

        let listener = node.listener()
        invalidateCachedPropertiesIfNecessary(node, listener)

        if (node.hasSampleAccurateValues() || listener.hasSampleAccurateValues())
            && (node.shouldUseARate() || listener.shouldUseARate())
        {
            processSampleAccurateValues(node, listener, source, destination, framesToProcess)
            return
        }

        // Apply the panning effect. Only the first azimuth is read at k-rate.
        let calculated = azimuthElevation(node, listener)
        let azimuth = InlineArray<1, Double>(repeating: calculated.azimuth)
        pan(node, azimuth.span, calculated.elevation, false, source, destination, framesToProcess)

        // Get the distance and cone gain.
        let totalGain = distanceConeGain(node, listener)

        // Apply gain in-place.
        destination.copyWithGainFrom(destination, totalGain)
    }

    private mutating func processSampleAccurateValues(
        _ node: WebCore.PannerNode,
        _ listener: WebCore.AudioListener,
        _ source: WebCore.AudioBus,
        _ destination: WebCore.AudioBus,
        _ framesToProcess: Int
    ) {
        let size = WebCore.AudioUtilities.renderQuantumSize

        // Get the sample accurate values from all of the AudioParams: position x, y and z, then orientation x, y and z.
        var values = InlineArray<768, Float>(repeating: 0)
        do {
            var valuesSpan = values.mutableSpan
            node.calculateSampleAccurateValues(&valuesSpan, framesToProcess)
        }

        // Get the automation values from the listener: position, forward and up, each x, y and z.
        var listenerValues = InlineArray<1152, Float>(repeating: 0)
        do {
            var listenerValuesSpan = listenerValues.mutableSpan
            WebCore.PannerNode.copyListenerValues(listener, &listenerValuesSpan)
        }

        // Compute the azimuth, elevation, and total gains for each position. Only the first elevation is read: the
        // HRTF panner is k-rate.
        var azimuths = InlineArray<128, Double>(repeating: 0)
        var elevation = 0.0
        var totalGains = RenderQuantumValues(repeating: 0)

        for k in 0..<framesToProcess {
            let sourceX = values[k]
            let sourceY = values[size + k]
            let sourceZ = values[2 * size + k]
            let listenerX = listenerValues[k]
            let listenerY = listenerValues[size + k]
            let listenerZ = listenerValues[2 * size + k]

            let calculated = pannerAzimuthElevation(
                sourceX,
                sourceY,
                sourceZ,
                listenerX,
                listenerY,
                listenerZ,
                listenerValues[3 * size + k],
                listenerValues[4 * size + k],
                listenerValues[5 * size + k],
                listenerValues[6 * size + k],
                listenerValues[7 * size + k],
                listenerValues[8 * size + k]
            )
            azimuths[k] = calculated.azimuth
            if k == 0 {
                elevation = calculated.elevation
            }

            // Get distance and cone gain
            totalGains[k] = parameters.distanceConeGain(
                sourceX,
                sourceY,
                sourceZ,
                values[3 * size + k],
                values[4 * size + k],
                values[5 * size + k],
                listenerX,
                listenerY,
                listenerZ
            )
        }

        pan(node, azimuths.span, elevation, true, source, destination, framesToProcess)
        destination.copyWithSampleAccurateGainValuesFrom(destination, gains: totalGains.span, framesToProcess)
    }

    /// The only use of the HRTF panner on the audio thread: the inout self is the witness that the lock is held.
    private mutating func pan(
        _ node: WebCore.PannerNode,
        _ azimuths: Span<Double>,
        _ elevation: Double,
        _ sampleAccurate: Bool,
        _ source: WebCore.AudioBus,
        _ destination: WebCore.AudioBus,
        _ framesToProcess: Int
    ) {
        if parameters.panningModel == .HRTF {
            // Safety: this runs under the Mutex, the only place the HRTF panner is read or written, and the node traps unless
            // kernelID is its own state's: the panner this lock guards.
            unsafe node.panHRTF(kernelID, azimuths[0], elevation, source, destination, framesToProcess) // U5(Mutex): held
        } else if sampleAccurate {
            eppPanSampleAccurate(azimuths, source, destination, framesToProcess)
        } else {
            eppPan(azimuths[0], source, destination, framesToProcess)
        }
    }

    /// The only write of the HRTF panner after the constructor: the inout self is the witness that the lock is held.
    mutating func setHRTFPanner(_ node: WebCore.PannerNode, _ model: WebCore.PanningModelType) {
        // Safety: see above.
        unsafe node.setHRTFPanner(kernelID, model) // U5(render Mutex): see above
    }

    private mutating func invalidateCachedPropertiesIfNecessary(_ node: WebCore.PannerNode, _ listener: WebCore.AudioListener) {
        let position = PannerPoint(node.position())
        let hasPositionChanged = position != lastPosition
        lastPosition = position
        let orientation = PannerPoint(node.orientation())
        let hasOrientationChanged = orientation != lastOrientation
        lastOrientation = orientation

        if hasPositionChanged || listener.isPositionDirty() || listener.isOrientationDirty() || listener.isUpVectorDirty() {
            cachedAzimuthElevation = nil
        }

        if hasPositionChanged || hasOrientationChanged || listener.isPositionDirty() {
            cachedConeGain = nil
        }
    }

    private mutating func azimuthElevation(_ node: WebCore.PannerNode, _ listener: WebCore.AudioListener) -> PannerAzimuthElevation {
        if let cached = cachedAzimuthElevation {
            return cached
        }
        let position = node.position()
        let listenerPosition = listener.position()
        let front = listener.orientation()
        let up = listener.upVector()
        let calculated = pannerAzimuthElevation(
            position.x(),
            position.y(),
            position.z(),
            listenerPosition.x(),
            listenerPosition.y(),
            listenerPosition.z(),
            front.x(),
            front.y(),
            front.z(),
            up.x(),
            up.y(),
            up.z()
        )
        cachedAzimuthElevation = calculated
        return calculated
    }

    /// The combined distance and cone gain attenuation.
    private mutating func distanceConeGain(_ node: WebCore.PannerNode, _ listener: WebCore.AudioListener) -> Float {
        if let cached = cachedConeGain {
            return cached
        }
        let sourcePosition = node.position()
        let sourceOrientation = node.orientation()
        let listenerPosition = listener.position()
        let gain = parameters.distanceConeGain(
            sourcePosition.x(),
            sourcePosition.y(),
            sourcePosition.z(),
            sourceOrientation.x(),
            sourceOrientation.y(),
            sourceOrientation.z(),
            listenerPosition.x(),
            listenerPosition.y(),
            listenerPosition.z()
        )
        cachedConeGain = gain
        return gain
    }
}

private let nextPannerKernelID = Atomic<Int>(Int.zero)

/// PannerNode's state: the guarded state behind the Mutex that stands for m_processLock, and the main thread's copy of
/// the parameters.
///
/// The main thread sets the parameters with the lock held. The audio thread only tries the lock: when the main thread
/// holds it, the render is silence and the tail and latency are unknown, as with the C++'s tryLock().
final class PannerState {
    fileprivate let guarded: Mutex<PannerGuarded>
    // What PannerGuarded passes to the node, which traps on any other: this state's lock is the lock of this node's panner.
    fileprivate let kernelID: Int
    // The main thread alone writes and reads it, so its getters take no lock and never make the audio thread lose its
    // try-lock.
    fileprivate var mainThread: PannerParameters

    fileprivate init(panningModel: WebCore.PanningModelType) {
        let parameters = PannerParameters(panningModel: panningModel)
        kernelID = nextPannerKernelID.wrappingAdd(1, ordering: .relaxed).newValue
        guarded = Mutex(PannerGuarded(kernelID: kernelID, parameters: parameters))
        mainThread = parameters
    }

    fileprivate var parameters: PannerParameters {
        precondition(WTF.isMainThread())
        return mainThread
    }

    /// A distance or cone parameter's setter: a change drops the cached cone gain.
    fileprivate func set<Value: Equatable & Sendable>(
        _ parameter: any WritableKeyPath<PannerParameters, Value> & Sendable,
        _ value: Value
    ) {
        precondition(WTF.isMainThread())
        // This synchronizes with process().
        guarded.withLock { guarded in
            if guarded.parameters[keyPath: parameter] == value {
                return
            }
            guarded.parameters[keyPath: parameter] = value
            guarded.cachedConeGain = nil
        }
        mainThread[keyPath: parameter] = value
    }

    fileprivate func set<Value: Equatable & Sendable>(
        checked check: WebCore.AudioNodeExceptionOrVoid,
        _ parameter: any WritableKeyPath<PannerParameters, Value> & Sendable,
        _ value: Value
    ) -> WebCore.AudioNodeExceptionOrVoid {
        precondition(WTF.isMainThread())
        if check.hasException() {
            return check
        }
        set(parameter, value)
        return WebCore.AudioNodeExceptionOrVoid()
    }
}

// Reflection would read the guarded state without the lock.
extension PannerState: CustomReflectable {
    var customMirror: Mirror { Mirror(self, children: [:]) }
}

// MARK: PannerNode's entries

/// The handle the node holds in AudioDSPSwiftState<PannerKernel>: no Swift class crosses the boundary.
@_expose(Cxx)
public struct PannerKernel {
    fileprivate let state: PannerState
}

/// A PannerNode's state, with the options' panning model and the default parameters, which the constructor then sets.
@_expose(Cxx)
public func makePannerKernel(_ panningModel: WebCore.PanningModelType) -> PannerKernel {
    PannerKernel(state: PannerState(panningModel: panningModel))
}

/// The ID the node passes to every call that reaches its HRTF panner, and that PannerNode checks it against: no two
/// states have the same.
@_expose(Cxx)
public func pannerKernelID(_ kernel: borrowing PannerKernel) -> Int {
    kernel.state.kernelID
}

/// PannerNode::process(): the input panned into the output, then attenuated by the distance and cone gain.
///
/// Runs on the audio thread, in the render quantum's process(). An uninitialized or unconnected node, or a busy lock (the
/// panner is being changed), outputs silence.
@_expose(Cxx)
public func pannerProcess(_ kernel: borrowing PannerKernel, _ node: WebCore.PannerNode, _ framesToProcess: Int) {
    // Safety: the render thread owns the quantum's buses, and the connection check reads no state a main-thread change
    // writes. The node has its one input from its constructor, so the input's bus exists even when it is unconnected.
    let destination = unsafe node.outputBus(0) // U5(audio thread): the render quantum's process
    if !node.isInitialized() || !(unsafe node.inputAt(0).isConnected()) { // U5(audio thread): see above
        destination.zero()
        return
    }
    let source = unsafe node.inputBus(0) // U5(audio thread): see above

    // The audio thread can't block on this lock, so we use withLockIfAvailable() instead.
    let processed: Void? = kernel.state.guarded.withLockIfAvailable { guarded in
        guarded.process(node, source, destination, framesToProcess)
    }
    if processed == nil {
        // Too bad - withLockIfAvailable() failed. We must be in the middle of changing the panner.
        destination.zero()
    }
}

/// PannerNode::processOnlyAudioParams(): runs the params' and the listener's timelines for a render quantum the node
/// does not render, unless the lock is busy.
@_expose(Cxx)
public func pannerProcessOnlyAudioParams(_ kernel: borrowing PannerKernel, _ node: WebCore.PannerNode, _ framesToProcess: Int) {
    assert(framesToProcess <= WebCore.AudioUtilities.renderQuantumSize)
    _ = kernel.state.guarded.withLockIfAvailable { _ in
        var values = InlineArray<768, Float>(repeating: 0)
        var valuesSpan = values.mutableSpan
        node.calculateSampleAccurateValues(&valuesSpan, framesToProcess)
        node.listener().updateValuesIfNeeded(framesToProcess)
    }
}

/// PannerNode::requiresTailProcessing(): the HRTF panner's tail and latency are never zero.
///
/// The equal-power panner has neither. True when the lock is busy.
@_expose(Cxx)
public func pannerRequiresTailProcessing(_ kernel: borrowing PannerKernel) -> Bool {
    kernel.state.guarded.withLockIfAvailable { $0.parameters.panningModel == .HRTF } ?? true
}

/// PannerNode::tailTime(): infinity when the lock is busy.
@_expose(Cxx)
public func pannerTailTime(_ kernel: borrowing PannerKernel, _ sampleRate: Float, _ maxDelayTimeSeconds: Double) -> Double {
    guard let isHRTF = kernel.state.guarded.withLockIfAvailable({ $0.parameters.panningModel == .HRTF }) else {
        return .infinity
    }
    return isHRTF ? hrtfPannerTailTime(sampleRate, maxDelayTimeSeconds) : 0
}

/// PannerNode::latencyTime(): infinity when the lock is busy.
@_expose(Cxx)
public func pannerLatencyTime(_ kernel: borrowing PannerKernel, _ sampleRate: Float) -> Double {
    guard let isHRTF = kernel.state.guarded.withLockIfAvailable({ $0.parameters.panningModel == .HRTF }) else {
        return .infinity
    }
    return isHRTF ? hrtfPannerLatencyTime(sampleRate) : 0
}

/// PannerNode::setPanningModelForBindings(): the HRTF panner exists exactly when the model is HRTF, and both change
/// under the lock.
@_expose(Cxx)
public func pannerSetPanningModel(_ kernel: borrowing PannerKernel, _ node: WebCore.PannerNode, _ model: WebCore.PanningModelType) {
    let state = kernel.state
    precondition(WTF.isMainThread())
    // This synchronizes with process().
    state.guarded.withLock { guarded in
        if guarded.parameters.panningModel == model {
            return
        }
        guarded.setHRTFPanner(node, model)
        guarded.parameters.panningModel = model
    }
    state.mainThread.panningModel = model
}

/// The three params' values at the context's current time, stopping at the first exception.
private func setValuesAtCurrentTime(
    _ node: WebCore.PannerNode,
    _ params: [(WebCore.AudioParam, Float)]
) -> WebCore.AudioNodeExceptionOrVoid {
    let now = node.context().currentTime()
    for (param, value) in params {
        var result = param.setValueAtTime(value, now)
        if result.hasException() {
            // Safety: releaseException() moves the exception out of a result that hasException(), as the C++ did, and
            // the result is not used again.
            return WebCore.AudioNodeExceptionOrVoid(consuming: unsafe result.releaseException())
        }
    }
    return WebCore.AudioNodeExceptionOrVoid()
}

/// PannerNode::setPosition() and setOrientation(): the three params' values at the current time, set under the lock.
@_expose(Cxx)
public func pannerSetValuesAtCurrentTime(
    _ kernel: borrowing PannerKernel,
    _ node: WebCore.PannerNode,
    _ x: WebCore.AudioParam,
    _ y: WebCore.AudioParam,
    _ z: WebCore.AudioParam,
    _ xValue: Float,
    _ yValue: Float,
    _ zValue: Float
) -> WebCore.AudioNodeExceptionOrVoid {
    precondition(WTF.isMainThread())
    let params = [(x, xValue), (y, yValue), (z, zValue)]
    // Written from the closure rather than returned from it, which would make the C++ value `sending`.
    var result = WebCore.AudioNodeExceptionOrVoid()
    // This synchronizes with process().
    kernel.state.guarded.withLock { _ in
        result = setValuesAtCurrentTime(node, params)
    }
    return result
}

// The distance and cone setters, on the main thread. The checked ones make their check before they take the lock.

/// PannerNode::setDistanceModelForBindings().
@_expose(Cxx)
public func pannerSetDistanceModel(_ kernel: borrowing PannerKernel, _ model: WebCore.DistanceModelType) {
    kernel.state.set(\.distanceModel, model)
}

/// PannerNode::setRefDistanceForBindings(): an invalid value is an exception.
@_expose(Cxx)
public func pannerSetRefDistance(_ kernel: borrowing PannerKernel, _ refDistance: Double) -> WebCore.AudioNodeExceptionOrVoid {
    kernel.state.set(checked: WebCore.PannerNode.checkRefDistance(refDistance), \.refDistance, refDistance)
}

/// PannerNode::setMaxDistanceForBindings(): an invalid value is an exception.
@_expose(Cxx)
public func pannerSetMaxDistance(_ kernel: borrowing PannerKernel, _ maxDistance: Double) -> WebCore.AudioNodeExceptionOrVoid {
    kernel.state.set(checked: WebCore.PannerNode.checkMaxDistance(maxDistance), \.maxDistance, maxDistance)
}

/// PannerNode::setRolloffFactorForBindings(): an invalid value is an exception.
@_expose(Cxx)
public func pannerSetRolloffFactor(_ kernel: borrowing PannerKernel, _ rolloffFactor: Double) -> WebCore.AudioNodeExceptionOrVoid {
    kernel.state.set(checked: WebCore.PannerNode.checkRolloffFactor(rolloffFactor), \.rolloffFactor, rolloffFactor)
}

/// PannerNode::setConeInnerAngleForBindings().
@_expose(Cxx)
public func pannerSetConeInnerAngle(_ kernel: borrowing PannerKernel, _ angle: Double) {
    kernel.state.set(\.coneInnerAngle, angle)
}

/// PannerNode::setConeOuterAngleForBindings().
@_expose(Cxx)
public func pannerSetConeOuterAngle(_ kernel: borrowing PannerKernel, _ angle: Double) {
    kernel.state.set(\.coneOuterAngle, angle)
}

/// PannerNode::setConeOuterGainForBindings(): an invalid value is an exception.
@_expose(Cxx)
public func pannerSetConeOuterGain(_ kernel: borrowing PannerKernel, _ gain: Double) -> WebCore.AudioNodeExceptionOrVoid {
    kernel.state.set(checked: WebCore.PannerNode.checkConeOuterGain(gain), \.coneOuterGain, gain)
}

// The getters, on the main thread: its copy of the parameters, without the lock.

/// PannerNode::panningModelForBindings().
@_expose(Cxx)
public func pannerPanningModel(_ kernel: borrowing PannerKernel) -> WebCore.PanningModelType {
    kernel.state.parameters.panningModel
}

/// PannerNode::distanceModelForBindings().
@_expose(Cxx)
public func pannerDistanceModel(_ kernel: borrowing PannerKernel) -> WebCore.DistanceModelType {
    kernel.state.parameters.distanceModel
}

/// PannerNode::refDistanceForBindings().
@_expose(Cxx)
public func pannerRefDistance(_ kernel: borrowing PannerKernel) -> Double {
    kernel.state.parameters.refDistance
}

/// PannerNode::maxDistanceForBindings().
@_expose(Cxx)
public func pannerMaxDistance(_ kernel: borrowing PannerKernel) -> Double {
    kernel.state.parameters.maxDistance
}

/// PannerNode::rolloffFactorForBindings().
@_expose(Cxx)
public func pannerRolloffFactor(_ kernel: borrowing PannerKernel) -> Double {
    kernel.state.parameters.rolloffFactor
}

/// PannerNode::coneInnerAngleForBindings().
@_expose(Cxx)
public func pannerConeInnerAngle(_ kernel: borrowing PannerKernel) -> Double {
    kernel.state.parameters.coneInnerAngle
}

/// PannerNode::coneOuterAngleForBindings().
@_expose(Cxx)
public func pannerConeOuterAngle(_ kernel: borrowing PannerKernel) -> Double {
    kernel.state.parameters.coneOuterAngle
}

/// PannerNode::coneOuterGainForBindings().
@_expose(Cxx)
public func pannerConeOuterGain(_ kernel: borrowing PannerKernel) -> Double {
    kernel.state.parameters.coneOuterGain
}
