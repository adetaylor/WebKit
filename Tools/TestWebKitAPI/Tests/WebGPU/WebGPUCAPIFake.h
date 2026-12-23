/*
 * Copyright (C) 2026 Apple Inc. All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
 * AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
 * THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
 * BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
 * CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
 * SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
 * INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
 * CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
 * THE POSSIBILITY OF SUCH DAMAGE.
 */

#pragma once

#include <WebGPU/WebGPU.h>
#include <cstdint>
#include <wtf/text/WTFString.h>

// A recording fake of the WebGPU C++ API (WebGPUCpp.h): an implementation of Instance, Adapter, Device, Queue,
// Buffer, Texture, TextureView, Sampler, BindGroup, BindGroupLayout, PipelineLayout, ShaderModule, RenderPipeline,
// CommandEncoder, RenderPassEncoder, CommandBuffer and ExternalTexture, whose objects the wgpu* entries of the C API
// wrap (a WGPUInstance is the Instance itself). The WebGPU C API benchmark (WebGPUCAPIBench) and the equivalence
// rig reach the fake through these functions and the C API alone, so one source drives the C++ and the Swift entries.
//
// The contract, each point something that a client relies on:
// - createInstance() returns a +1 WGPUInstance. The instance's requestAdapter() completes its handler
//   synchronously with one adapter, and the adapter's requestDevice() completes synchronously with one device (a
//   second adapter and device on the same instance work too). Every other method of these objects succeeds and
//   returns a valid object of the kind asked for, or nullptr for the kinds the fake does not implement (compute
//   passes and pipelines, render bundles, query sets, presentation contexts, XR), and none blocks.
// - Device::destroy() loses the device with the reason Destroyed and runs the handler set by
//   resolveDeviceLostPromise() before it returns. Device::isLost() is then true.
// - Instance::dispatchEvents() returns NotNeeded.
// - Recording is off by default: a call then only increments a counter, with no allocation, lock or hashing. With
//   recording on, each call appends one line to a trace: the method, the id of the receiver, and the arguments by
//   value (strings and spans by their contents, objects by their id, the order of creation, never by address), and
//   the line is folded into a running FNV-1a digest. So the digest is the same in every process. The descriptors
//   are described field by field for the kinds the benchmark exercises (buffers, textures, views, samplers, shader
//   modules, bind groups and their layouts, pipeline layouts, render pipelines, render passes, device and adapter
//   requests); the other arguments (limits, copies between textures, external images, compute and bundle
//   descriptors) are recorded by method name only.
// - While completions are held, the handlers of Queue::onSubmittedWorkDone() are kept and not run;
//   setHoldCompletions(false) runs the ones kept, in the order they came. A fake destroyed with handlers kept drops
//   them.
// - The fake is for one thread at a time, and the state (counters, trace, ids) is global: ids restart at
//   createInstance(), so make instances one after the other, not alongside.

namespace WebGPUCAPIFake {

WGPUInstance createInstance();

// The C API has no entry that creates an external texture, so the benchmark asks the fake for one. +1.
WGPUExternalTexture createExternalTexture(WGPUDevice);

void setRecording(bool);
// Clears the trace, the digest and the call count. Not the ids.
void resetTrace();
uint64_t traceDigest();
// Calls of the fake's methods since resetTrace(), recorded or not.
uint64_t callCount();

// The lines of the trace, kept while this is on (and recording is on). The rig reads them to compare traces.
void setKeepTraceText(bool);
WTF::String traceText();

void setHoldCompletions(bool);

} // namespace WebGPUCAPIFake
