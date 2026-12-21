/*
 * Copyright (C) 2010 Google Inc. All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1.  Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2.  Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS'' AND ANY
 * EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
 * WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
 * DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS BE LIABLE FOR ANY
 * DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
 * (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
 * LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON
 * ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
 * SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

#pragma once

#include "AnalyserOptions.h"
#include "AudioBasicInspectorNode.h"
#include "AudioDSPBoundaryTypes.h"
#include <JavaScriptCore/Float32Array.h>
#include <JavaScriptCore/Forward.h>
#include <JavaScriptCore/Uint8Array.h>
#include <memory>
#include <span>
#include <wtf/Compiler.h>

namespace WebCore {
class AnalyserKernel;
}

// Declared, not defined, so that the Swift importer does not instantiate it over the incomplete kernel type;
// AnalyserNode.cpp defines it.
template<> struct AudioDSPSwiftState<WebCore::AnalyserKernel>;

namespace WebCore {

// The Swift analysis's copy into the arrays it is asked for: the array must hold at least source's size.
// The typed arrays' headers are included above, not only forwarded: the safe overload for the span parameter is not
// generated while JSC::Float32Array and JSC::Uint8Array are incomplete in this module.
// FIXME: A bounded copy into a typed array belongs to JSC's, whose setNative() checks its index only in debug builds.
void copyToFloat32Array(JSC::Float32Array&, std::span<const float> source NOESCAPE);
void copyToUint8Array(JSC::Uint8Array&, std::span<const uint8_t> source NOESCAPE);

class SWIFT_PRIVATE_FILEID("WebCore/BasicNodes.swift") WEBCORE_EXPORT AnalyserNode final : public AudioBasicInspectorNode {
    WTF_MAKE_TZONE_ALLOCATED(AnalyserNode);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(AnalyserNode);
public:
    static ExceptionOr<Ref<AnalyserNode>> create(BaseAudioContext&, const AnalyserOptions& = { });

    virtual ~AnalyserNode();

    unsigned fftSize() const;
    ExceptionOr<void> setFftSize(unsigned);

    unsigned frequencyBinCount() const;

    ExceptionOr<void> setMinMaxDecibels(double minDecibels, double maxDecibels);
    
    ExceptionOr<void> setMinDecibels(double);
    double minDecibels() const;

    ExceptionOr<void> setMaxDecibels(double);
    double maxDecibels() const;

    ExceptionOr<void> setSmoothingTimeConstant(double);
    double smoothingTimeConstant() const;

    void getFloatFrequencyData(const Ref<JSC::Float32Array>&);
    void getByteFrequencyData(const Ref<JSC::Uint8Array>&);
    void getFloatTimeDomainData(const Ref<JSC::Float32Array>&);
    void getByteTimeDomainData(const Ref<JSC::Uint8Array>&);

private:
    AnalyserNode(BaseAudioContext&);

    void process(size_t framesToProcess) final;
    void updatePullStatus() final;

    double tailTime() const final;
    double latencyTime() const final { return 0; }
    NODELETE bool requiresTailProcessing() const final;
    NODELETE bool propagatesSilence() const final;

    std::unique_ptr<AudioDSPSwiftState<AnalyserKernel>> m_swift;
};

} // namespace WebCore

SPECIALIZE_TYPE_TRAITS_AUDIONODE(AnalyserNode, NodeTypeAnalyser);
