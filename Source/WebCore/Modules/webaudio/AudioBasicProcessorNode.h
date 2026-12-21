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

#include "AudioDSPBoundaryTypes.h"
#include "AudioNode.h"
#include <memory>

namespace WebCore {

class AudioBus;
class AudioNodeInput;
#if USE(SWIFT_EMBEDDED)
class AudioProcessorHandleBox;
#else
class AudioProcessorHandle;
#endif
    
// AudioBasicProcessorNode is an AudioNode with one input and one output where the input and output have the same number of channels.
class SWIFT_PRIVATE_FILEID("WebCore/BasicNodes.swift") AudioBasicProcessorNode : public AudioNode {
    WTF_MAKE_TZONE_ALLOCATED(AudioBasicProcessorNode);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(AudioBasicProcessorNode);
public:
    AudioBasicProcessorNode(BaseAudioContext&, NodeType);
    virtual ~AudioBasicProcessorNode();

    // AudioNode
    SWIFT_UNSAFE void process(size_t framesToProcess) override;
    SWIFT_UNSAFE void processOnlyAudioParams(size_t framesToProcess) override;
    SWIFT_UNSAFE void pullInputs(size_t framesToProcess) override;
    SWIFT_UNSAFE void initialize() override;
    SWIFT_UNSAFE void uninitialize() override;

    // Called in the main thread when the number of channels for the input may have changed.
    SWIFT_UNSAFE void checkNumberOfChannelsForInput(AudioNodeInput*) override;

    // Returns the number of channels for both the input and the output.
    NODELETE unsigned numberOfChannels();

protected:
    SWIFT_UNSAFE double tailTime() const override;
    SWIFT_UNSAFE double latencyTime() const override;
    bool requiresTailProcessing() const override;

    float noiseInjectionMultiplier() const override { return 0.01; }

#if USE(SWIFT_EMBEDDED)
    const std::unique_ptr<AudioDSPSwiftState<AudioProcessorHandleBox>> m_swiftProcessor;
#else
    const std::unique_ptr<AudioDSPSwiftState<AudioProcessorHandle>> m_swiftProcessor;
#endif

private:
    bool hasProcessor() const;
    unsigned processorNumberOfChannels() const;
    SWIFT_UNSAFE void setProcessorInitialized(bool);
};

} // namespace WebCore
