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

#include "config.h"

#include "Helpers/Test.h"
#include "WebGPUCAPIFake.h"
#include <WebGPU/WebGPU.h>
#include <array>
#include <cstdio>
#include <cstdlib>
#include <wtf/Function.h>
#include <wtf/MonotonicTime.h>
#include <wtf/Vector.h>

// The entries of the WebGPU C API that WebGL on WebGPU calls hot, one test for each shape, through the production
// wgpu* entry points over the recording fake (WebGPUCAPIFake.h). Each test first runs one short pass with the fake
// recording, and checks the digest of the fake's trace and of the entries' results. With WEBKIT_RUN_BENCHMARKS=1 in
// the environment, it then times a fixed number of long passes with the fake only counting, and prints
// "<Shape>: <ms> ms <MB/s> MB/s checksum=<checksum>". With WEBKIT_BENCH_SETUP_ONLY=1 as well, it returns before the
// timed passes and prints nothing.
//
// A shape's MB/s is the bytes of the arguments the entry reads (the descriptor, the data written) for each call, so
// it is a rate of entry calls and not of memory traffic.
//
// The expected checksums are the recorded checksums of the C++ entries. A test that fails on one prints the value its
// pass produced.

namespace TestWebKitAPI {

namespace WebGPUCAPIBench {

// FNV-1a over every output, in a fixed order.
class Digest {
public:
    void addInteger(uint64_t value)
    {
        for (unsigned i = 0; i < 8; ++i)
            addByte(static_cast<uint8_t>(value >> (8 * i)));
    }
    uint64_t value() const { return m_hash; }

private:
    void addByte(uint8_t byte) { m_hash = (m_hash ^ byte) * 0x100000001B3ULL; }

    uint64_t m_hash { 0xCBF29CE484222325ULL };
};

// The timed passes add the results up, so that their time is the entries'.
class Tally {
public:
    void addInteger(uint64_t value) { m_value += value; }
    uint64_t value() const { return m_value; }

private:
    uint64_t m_value { 0 };
};

static volatile uint64_t timedSink;

static bool environmentFlag(const char* name)
{
    auto* value = std::getenv(name);
    return value && *value && *value != '0';
}

// A shape's recorded checksum. Zero is a shape whose checksum is not recorded yet: its test prints the checksum
// and asserts nothing. The baseline run of the C++ entries records them.
struct ShapeSize {
    unsigned checkCalls; // Calls of the pass that the fake records. Few, so that the trace stays small.
    unsigned benchmarkCalls; // Calls of each timed pass.
    unsigned benchmarkPasses;
    uint64_t bytesPerCall; // For the MB/s.
};

// pass(sink, calls) makes `calls` calls of the shape's entry, cycling through the shape's variants, and adds what
// they return to the sink.
template<typename Pass>
static void runShape(const char* shape, ShapeSize size, uint64_t expectedChecksum, const Pass& pass)
{
    WebGPUCAPIFake::resetTrace();
    WebGPUCAPIFake::setRecording(true);
    Digest digest;
    pass(digest, size.checkCalls);
    digest.addInteger(WebGPUCAPIFake::traceDigest());
    digest.addInteger(WebGPUCAPIFake::callCount());
    WebGPUCAPIFake::setRecording(false);
    uint64_t checksum = digest.value();

    if (expectedChecksum)
        EXPECT_EQ(checksum, expectedChecksum) << shape << " checksum=0x" << std::hex << checksum;
    else
        std::printf("%s: checksum not recorded yet, checksum=0x%016llx\n", shape, static_cast<unsigned long long>(checksum));

    if (!environmentFlag("WEBKIT_RUN_BENCHMARKS"))
        return;

    // One short untimed pass for the code pages and caches of both arms. It runs before the early return, so that a
    // run with the timed passes skipped, which is subtracted, has it too.
    Tally warmUp;
    pass(warmUp, size.benchmarkCalls / 10);
    timedSink = warmUp.value();

    if (environmentFlag("WEBKIT_BENCH_SETUP_ONLY"))
        return;

    Tally tally;
    auto start = MonotonicTime::now();
    for (unsigned i = 0; i < size.benchmarkPasses; ++i)
        pass(tally, size.benchmarkCalls);
    auto elapsed = (MonotonicTime::now() - start).seconds();
    timedSink = tally.value();

    double bytes = static_cast<double>(size.bytesPerCall) * size.benchmarkCalls * size.benchmarkPasses;
    std::printf("%s: %.3f ms %.3f MB/s checksum=0x%016llx\n", shape, elapsed * 1000, bytes / elapsed / 1e6, static_cast<unsigned long long>(checksum));
}

// The objects of the C API that the shapes call on, made through the C API over the fake, and released in the
// reverse order.
class Scene {
public:
    Scene()
        : m_instance(WebGPUCAPIFake::createInstance())
    {
        m_valid = !!m_instance;
    }

    ~Scene()
    {
        // Held futures complete or are dropped before the objects go.
        WebGPUCAPIFake::setHoldCompletions(false);
        while (!m_releases.isEmpty())
            m_releases.takeLast()();
        if (m_instance)
            wgpuInstanceRelease(m_instance);
    }

    bool valid() const { return m_valid; }
    WGPUInstance instance() const { return m_instance; }

    template<typename Handle, typename Release>
    Handle keep(Handle handle, Release release)
    {
        if (!handle)
            m_valid = false;
        else
            m_releases.append([handle, release] { release(handle); });
        return handle;
    }

    // An adapter and its device, which the adapter creates once.
    WGPUDevice makeDevice()
    {
        struct AdapterResult {
            WGPURequestAdapterStatus status { WGPURequestAdapterStatus_Error };
            WGPUAdapter adapter { nullptr };
        } adapterResult;
        WGPURequestAdapterCallbackInfo adapterInfo = WGPU_REQUEST_ADAPTER_CALLBACK_INFO_INIT;
        adapterInfo.mode = WGPUCallbackMode_AllowSpontaneous;
        adapterInfo.callback = [](WGPURequestAdapterStatus status, WGPUAdapter adapter, WGPUStringView, void* userdata1, void*) {
            auto& result = *static_cast<AdapterResult*>(userdata1);
            result.status = status;
            result.adapter = adapter;
        };
        adapterInfo.userdata1 = &adapterResult;
        wgpuInstanceRequestAdapter(m_instance, nullptr, adapterInfo);
        auto adapter = keep(adapterResult.adapter, wgpuAdapterRelease);

        struct DeviceResult {
            WGPURequestDeviceStatus status { WGPURequestDeviceStatus_Error };
            WGPUDevice device { nullptr };
        } deviceResult;
        WGPURequestDeviceCallbackInfo deviceInfo = WGPU_REQUEST_DEVICE_CALLBACK_INFO_INIT;
        deviceInfo.mode = WGPUCallbackMode_AllowSpontaneous;
        deviceInfo.callback = [](WGPURequestDeviceStatus status, WGPUDevice device, WGPUStringView, void* userdata1, void*) {
            auto& result = *static_cast<DeviceResult*>(userdata1);
            result.status = status;
            result.device = device;
        };
        deviceInfo.userdata1 = &deviceResult;
        if (adapter)
            wgpuAdapterRequestDevice(adapter, nullptr, deviceInfo);
        return keep(deviceResult.device, wgpuDeviceRelease);
    }

private:
    WGPUInstance m_instance { nullptr };
    bool m_valid { false };
    Vector<Function<void()>> m_releases;
};

static WGPUStringView label(const char* text)
{
    return { text, WGPU_STRLEN };
}

// A device with a 2D texture and its view, as a render pass attaches them.
struct RenderTarget {
    WGPUTexture texture { nullptr };
    WGPUTextureView view { nullptr };
};

static RenderTarget makeRenderTarget(Scene& scene, WGPUDevice device, WGPUTextureFormat format, WGPUTextureUsage usage)
{
    WGPUTextureDescriptor descriptor = WGPU_TEXTURE_DESCRIPTOR_INIT;
    descriptor.label = label("WebGPUCAPIBench texture");
    descriptor.usage = usage;
    descriptor.dimension = WGPUTextureDimension_2D;
    descriptor.size = { 256, 256, 1 };
    descriptor.format = format;
    RenderTarget target;
    target.texture = scene.keep(wgpuDeviceCreateTexture(device, &descriptor), wgpuTextureRelease);
    if (target.texture)
        target.view = scene.keep(wgpuTextureCreateView(target.texture, nullptr), wgpuTextureViewRelease);
    return target;
}

static WGPUBuffer makeBuffer(Scene& scene, WGPUDevice device, WGPUBufferUsage usage, uint64_t size)
{
    WGPUBufferDescriptor descriptor = WGPU_BUFFER_DESCRIPTOR_INIT;
    descriptor.label = label("WebGPUCAPIBench buffer");
    descriptor.usage = usage;
    descriptor.size = size;
    return scene.keep(wgpuDeviceCreateBuffer(device, &descriptor), wgpuBufferRelease);
}

// One encoder and one render pass on it, which stays open: the shapes make their calls on the pass.
static WGPURenderPassEncoder makeRenderPass(Scene& scene, WGPUDevice device)
{
    auto target = makeRenderTarget(scene, device, WGPUTextureFormat_RGBA8Unorm, WGPUTextureUsage_RenderAttachment);
    WGPUCommandEncoderDescriptor encoderDescriptor = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    encoderDescriptor.label = label("WebGPUCAPIBench encoder");
    auto encoder = scene.keep(wgpuDeviceCreateCommandEncoder(device, &encoderDescriptor), wgpuCommandEncoderRelease);
    if (!encoder || !target.view)
        return nullptr;
    WGPURenderPassColorAttachment attachment = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
    attachment.view = target.view;
    attachment.loadOp = WGPULoadOp_Clear;
    attachment.storeOp = WGPUStoreOp_Store;
    attachment.clearValue = { 0.25, 0.5, 0.75, 1 };
    WGPURenderPassDescriptor descriptor = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    descriptor.label = label("WebGPUCAPIBench pass");
    descriptor.colorAttachmentCount = 1;
    descriptor.colorAttachments = &attachment;
    return scene.keep(wgpuCommandEncoderBeginRenderPass(encoder, &descriptor), wgpuRenderPassEncoderRelease);
}

// The layout of the bind group of the shapes: a uniform buffer, a sampler, a texture and an external texture.
// WebGL on WebGPU binds one of each kind.
struct BindGroupParts {
    WGPUBindGroupLayout layout { nullptr };
    WGPUBuffer buffer { nullptr };
    WGPUSampler sampler { nullptr };
    WGPUTextureView textureView { nullptr };
    WGPUExternalTexture externalTexture { nullptr };
};

static BindGroupParts makeBindGroupParts(Scene& scene, WGPUDevice device)
{
    BindGroupParts parts;

    std::array<WGPUBindGroupLayoutEntry, 3> layoutEntries;
    layoutEntries.fill(WGPU_BIND_GROUP_LAYOUT_ENTRY_INIT);
    layoutEntries[0].binding = 0;
    layoutEntries[0].visibility = WGPUShaderStage_Vertex | WGPUShaderStage_Fragment;
    layoutEntries[0].buffer.type = WGPUBufferBindingType_Uniform;
    layoutEntries[0].buffer.hasDynamicOffset = WGPU_TRUE;
    layoutEntries[1].binding = 1;
    layoutEntries[1].visibility = WGPUShaderStage_Fragment;
    layoutEntries[1].sampler.type = WGPUSamplerBindingType_Filtering;
    layoutEntries[2].binding = 2;
    layoutEntries[2].visibility = WGPUShaderStage_Fragment;
    layoutEntries[2].texture.sampleType = WGPUTextureSampleType_Float;
    layoutEntries[2].texture.viewDimension = WGPUTextureViewDimension_2D;
    WGPUBindGroupLayoutDescriptor layoutDescriptor = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    layoutDescriptor.label = label("WebGPUCAPIBench layout");
    layoutDescriptor.entryCount = layoutEntries.size();
    layoutDescriptor.entries = layoutEntries.data();
    parts.layout = scene.keep(wgpuDeviceCreateBindGroupLayout(device, &layoutDescriptor), wgpuBindGroupLayoutRelease);

    parts.buffer = makeBuffer(scene, device, WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst, 4096);

    WGPUSamplerDescriptor samplerDescriptor = WGPU_SAMPLER_DESCRIPTOR_INIT;
    samplerDescriptor.addressModeU = WGPUAddressMode_ClampToEdge;
    samplerDescriptor.addressModeV = WGPUAddressMode_ClampToEdge;
    samplerDescriptor.addressModeW = WGPUAddressMode_ClampToEdge;
    samplerDescriptor.magFilter = WGPUFilterMode_Linear;
    samplerDescriptor.minFilter = WGPUFilterMode_Linear;
    samplerDescriptor.mipmapFilter = WGPUMipmapFilterMode_Linear;
    samplerDescriptor.lodMaxClamp = 32;
    samplerDescriptor.maxAnisotropy = 1;
    parts.sampler = scene.keep(wgpuDeviceCreateSampler(device, &samplerDescriptor), wgpuSamplerRelease);

    parts.textureView = makeRenderTarget(scene, device, WGPUTextureFormat_RGBA8Unorm, WGPUTextureUsage_TextureBinding).view;

    parts.externalTexture = scene.keep(WebGPUCAPIFake::createExternalTexture(device), wgpuExternalTextureRelease);
    return parts;
}

// The four entries of a bind group, one of each resource kind. The external texture is chained, as the header says.
struct BindGroupEntries {
    std::array<WGPUBindGroupEntry, 4> entries;
    WGPUExternalTextureBindingEntry externalTextureEntry = WGPU_EXTERNAL_TEXTURE_BINDING_ENTRY_INIT;

    explicit BindGroupEntries(const BindGroupParts& parts)
    {
        entries.fill(WGPU_BIND_GROUP_ENTRY_INIT);
        entries[0].binding = 0;
        entries[0].buffer = parts.buffer;
        entries[0].offset = 256;
        entries[0].size = 1024;
        entries[1].binding = 1;
        entries[1].sampler = parts.sampler;
        entries[2].binding = 2;
        entries[2].textureView = parts.textureView;
        externalTextureEntry.externalTexture = parts.externalTexture;
        entries[3].binding = 3;
        entries[3].nextInChain = &externalTextureEntry.chain;
    }
};

TEST(WebGPUCAPIBench, StartUp)
{
}

// wgpuRenderPassEncoderDraw: the entry's per-call cost on one open encoder, over the argument values of a draw loop.
TEST(WebGPUCAPIBench, Draw)
{
    Scene scene;
    auto device = scene.makeDevice();
    auto pass = device ? makeRenderPass(scene, device) : nullptr;
    ASSERT_TRUE(scene.valid());

    runShape("Draw", { 64, 1000000, 150, 16 }, 0x41a24a72b9d7aab9ull, [&](auto& sink, unsigned calls) {
        for (unsigned i = 0; i < calls; ++i)
            wgpuRenderPassEncoderDraw(pass, 3 + (i & 7), 1 + (i & 3), i & 15, i & 1);
        sink.addInteger(calls);
    });
}

// wgpuRenderPassEncoderSetBindGroup with no dynamic offsets and with four, alternating, over four group indices.
TEST(WebGPUCAPIBench, SetBindGroup)
{
    Scene scene;
    auto device = scene.makeDevice();
    auto pass = device ? makeRenderPass(scene, device) : nullptr;
    ASSERT_TRUE(scene.valid());
    auto parts = makeBindGroupParts(scene, device);
    BindGroupEntries entries(parts);
    WGPUBindGroupDescriptor descriptor = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    descriptor.layout = parts.layout;
    descriptor.entryCount = entries.entries.size();
    descriptor.entries = entries.entries.data();
    auto bindGroup = scene.keep(wgpuDeviceCreateBindGroup(device, &descriptor), wgpuBindGroupRelease);
    ASSERT_TRUE(scene.valid());

    static constexpr std::array<uint32_t, 4> dynamicOffsets { 0, 256, 512, 768 };
    runShape("SetBindGroup", { 64, 1000000, 85, 20 }, 0xf6b978636e449400ull, [&](auto& sink, unsigned calls) {
        for (unsigned i = 0; i < calls; ++i) {
            bool withOffsets = i & 1;
            wgpuRenderPassEncoderSetBindGroup(pass, i & 3, bindGroup, withOffsets ? dynamicOffsets.size() : 0, withOffsets ? dynamicOffsets.data() : nullptr);
        }
        sink.addInteger(calls);
    });
}

// wgpuQueueWriteBuffer of 256 bytes and of 64 KiB, alternating, at offsets that stay in the buffer.
TEST(WebGPUCAPIBench, WriteBuffer)
{
    Scene scene;
    auto device = scene.makeDevice();
    ASSERT_TRUE(scene.valid());
    auto queue = scene.keep(wgpuDeviceGetQueue(device), wgpuQueueRelease);
    static constexpr size_t smallSize = 256;
    static constexpr size_t largeSize = 64 * 1024;
    auto buffer = makeBuffer(scene, device, WGPUBufferUsage_CopyDst | WGPUBufferUsage_Vertex, largeSize);
    ASSERT_TRUE(scene.valid());

    // A fixed byte pattern: splitmix64, which the traces digest by contents.
    Vector<uint8_t> data(largeSize);
    uint64_t state = 0x1234ABCD;
    for (auto& byte : data) {
        state += 0x9E3779B97F4A7C15ULL;
        uint64_t z = state;
        z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ULL;
        z = (z ^ (z >> 27)) * 0x94D049BB133111EBULL;
        byte = static_cast<uint8_t>((z ^ (z >> 31)) >> 24);
    }

    runShape("WriteBuffer", { 8, 1000000, 125, (smallSize + largeSize) / 2 }, 0x33b0b47f1d3b9242ull, [&](auto& sink, unsigned calls) {
        for (unsigned i = 0; i < calls; ++i) {
            if (i & 1)
                wgpuQueueWriteBuffer(queue, buffer, 0, data.span().data(), largeSize);
            else
                wgpuQueueWriteBuffer(queue, buffer, (i & 63) * smallSize, data.span().data(), smallSize);
        }
        sink.addInteger(calls);
    });
}

// wgpuDeviceCreateBindGroup with four entries, one of each resource kind, the conversion of a descriptor with a
// variant resource. Each bind group is released at once, so the fake holds one at a time.
TEST(WebGPUCAPIBench, CreateBindGroup)
{
    Scene scene;
    auto device = scene.makeDevice();
    ASSERT_TRUE(scene.valid());
    auto parts = makeBindGroupParts(scene, device);
    ASSERT_TRUE(scene.valid());
    BindGroupEntries entries(parts);
    WGPUBindGroupDescriptor descriptor = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    descriptor.label = label("WebGPUCAPIBench bind group");
    descriptor.layout = parts.layout;
    descriptor.entryCount = entries.entries.size();
    descriptor.entries = entries.entries.data();

    runShape("CreateBindGroup", { 16, 200000, 70, sizeof(WGPUBindGroupDescriptor) + sizeof(entries.entries) }, 0x2c655864ea3dde0bull, [&](auto& sink, unsigned calls) {
        for (unsigned i = 0; i < calls; ++i) {
            auto bindGroup = wgpuDeviceCreateBindGroup(device, &descriptor);
            sink.addInteger(!!bindGroup);
            wgpuBindGroupRelease(bindGroup);
        }
    });
}

// wgpuDeviceCreateRenderPipeline with two vertex buffers of four attributes, one color target with blending and a
// depth state: the largest conversion. Each pipeline is released at once.
TEST(WebGPUCAPIBench, CreateRenderPipeline)
{
    Scene scene;
    auto device = scene.makeDevice();
    ASSERT_TRUE(scene.valid());
    auto parts = makeBindGroupParts(scene, device);
    ASSERT_TRUE(scene.valid());

    WGPUPipelineLayoutDescriptor layoutDescriptor = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    layoutDescriptor.bindGroupLayoutCount = 1;
    layoutDescriptor.bindGroupLayouts = &parts.layout;
    auto pipelineLayout = scene.keep(wgpuDeviceCreatePipelineLayout(device, &layoutDescriptor), wgpuPipelineLayoutRelease);

    static constexpr auto shaderSource = "struct V { @builtin(position) p : vec4f, @location(0) c : vec4f }\n"
        "@vertex fn vs_main(@location(0) a : vec4f, @location(1) b : vec2f, @location(2) c : vec4f, @location(3) d : vec3f) -> V { return V(a, c); }\n"
        "@fragment fn fs_main(v : V) -> @location(0) vec4f { return v.c; }\n"_s;
    WGPUShaderSourceWGSL wgsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wgsl.code = { shaderSource.characters(), shaderSource.length() };
    WGPUShaderModuleDescriptor moduleDescriptor = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    moduleDescriptor.nextInChain = &wgsl.chain;
    moduleDescriptor.label = label("WebGPUCAPIBench shader");
    auto shaderModule = scene.keep(wgpuDeviceCreateShaderModule(device, &moduleDescriptor), wgpuShaderModuleRelease);
    ASSERT_TRUE(scene.valid());

    std::array<WGPUVertexAttribute, 8> attributes;
    attributes.fill(WGPU_VERTEX_ATTRIBUTE_INIT);
    static constexpr std::array<WGPUVertexFormat, 4> firstFormats { WGPUVertexFormat_Float32x4, WGPUVertexFormat_Float32x2, WGPUVertexFormat_Float32x4, WGPUVertexFormat_Float32x3 };
    static constexpr std::array<uint64_t, 4> firstOffsets { 0, 16, 24, 40 };
    static constexpr std::array<WGPUVertexFormat, 4> secondFormats { WGPUVertexFormat_Float32x4, WGPUVertexFormat_Float32x3, WGPUVertexFormat_Float32x2, WGPUVertexFormat_Uint32 };
    static constexpr std::array<uint64_t, 4> secondOffsets { 0, 16, 28, 36 };
    for (unsigned i = 0; i < 4; ++i) {
        attributes[i].format = firstFormats[i];
        attributes[i].offset = firstOffsets[i];
        attributes[i].shaderLocation = i;
        attributes[4 + i].format = secondFormats[i];
        attributes[4 + i].offset = secondOffsets[i];
        attributes[4 + i].shaderLocation = 4 + i;
    }
    std::array<WGPUVertexBufferLayout, 2> vertexBuffers;
    vertexBuffers.fill(WGPU_VERTEX_BUFFER_LAYOUT_INIT);
    vertexBuffers[0].stepMode = WGPUVertexStepMode_Vertex;
    vertexBuffers[0].arrayStride = 52;
    vertexBuffers[0].attributeCount = 4;
    vertexBuffers[0].attributes = attributes.data();
    vertexBuffers[1].stepMode = WGPUVertexStepMode_Instance;
    vertexBuffers[1].arrayStride = 40;
    vertexBuffers[1].attributeCount = 4;
    vertexBuffers[1].attributes = attributes.data() + 4;

    WGPUBlendState blend = { { WGPUBlendOperation_Add, WGPUBlendFactor_SrcAlpha, WGPUBlendFactor_OneMinusSrcAlpha }, { WGPUBlendOperation_Add, WGPUBlendFactor_One, WGPUBlendFactor_OneMinusSrcAlpha } };
    WGPUColorTargetState target = WGPU_COLOR_TARGET_STATE_INIT;
    target.format = WGPUTextureFormat_BGRA8Unorm;
    target.blend = &blend;
    WGPUFragmentState fragment = WGPU_FRAGMENT_STATE_INIT;
    fragment.module = shaderModule;
    fragment.entryPoint = label("fs_main");
    fragment.targetCount = 1;
    fragment.targets = &target;

    WGPUDepthStencilState depthStencil = WGPU_DEPTH_STENCIL_STATE_INIT;
    depthStencil.format = WGPUTextureFormat_Depth24Plus;
    depthStencil.depthWriteEnabled = WGPUOptionalBool_True;
    depthStencil.depthCompare = WGPUCompareFunction_Less;
    depthStencil.stencilFront = { WGPUCompareFunction_Always, WGPUStencilOperation_Keep, WGPUStencilOperation_Keep, WGPUStencilOperation_Keep };
    depthStencil.stencilBack = depthStencil.stencilFront;
    depthStencil.depthBias = 2;
    depthStencil.depthBiasSlopeScale = 1.5f;

    WGPURenderPipelineDescriptor descriptor = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    descriptor.label = label("WebGPUCAPIBench pipeline");
    descriptor.layout = pipelineLayout;
    descriptor.vertex.module = shaderModule;
    descriptor.vertex.entryPoint = label("vs_main");
    descriptor.vertex.bufferCount = vertexBuffers.size();
    descriptor.vertex.buffers = vertexBuffers.data();
    descriptor.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    descriptor.primitive.frontFace = WGPUFrontFace_CCW;
    descriptor.primitive.cullMode = WGPUCullMode_Back;
    descriptor.depthStencil = &depthStencil;
    descriptor.multisample.count = 1;
    descriptor.multisample.mask = 0xFFFFFFFF;
    descriptor.fragment = &fragment;

    uint64_t bytesPerCall = sizeof(descriptor) + sizeof(vertexBuffers) + sizeof(attributes) + sizeof(target) + sizeof(blend) + sizeof(depthStencil) + sizeof(fragment);
    runShape("CreateRenderPipeline", { 8, 50000, 140, bytesPerCall }, 0xf8ee65accd390bb6ull, [&](auto& sink, unsigned calls) {
        for (unsigned i = 0; i < calls; ++i) {
            auto pipeline = wgpuDeviceCreateRenderPipeline(device, &descriptor);
            sink.addInteger(!!pipeline);
            wgpuRenderPipelineRelease(pipeline);
        }
    });
}

// wgpuInstanceWaitAny over eight futures of one instance, one completed: the lost future of a destroyed device,
// which stays completed while its device lives, so that every call finds it at once, and seven futures of
// submitted work that the fake holds. The completed one is not the first, and the wait has a zero timeout.
TEST(WebGPUCAPIBench, WaitAny)
{
    Scene scene;
    auto device = scene.makeDevice();
    auto lostDevice = scene.makeDevice();
    ASSERT_TRUE(scene.valid());
    auto queue = scene.keep(wgpuDeviceGetQueue(device), wgpuQueueRelease);
    ASSERT_TRUE(scene.valid());

    std::array<WGPUFutureWaitInfo, 8> baseInfos;
    baseInfos.fill({ WGPU_FUTURE_INIT, WGPU_FALSE });
    constexpr unsigned lostIndex = 5;
    WebGPUCAPIFake::setHoldCompletions(true);
    for (unsigned i = 0; i < baseInfos.size(); ++i) {
        if (i == lostIndex) {
            baseInfos[i].future = wgpuDeviceGetLostFuture(lostDevice);
            continue;
        }
        WGPUQueueWorkDoneCallbackInfo callbackInfo = WGPU_QUEUE_WORK_DONE_CALLBACK_INFO_INIT;
        callbackInfo.mode = WGPUCallbackMode_AllowProcessEvents;
        callbackInfo.callback = [](WGPUQueueWorkDoneStatus, WGPUStringView, void*, void*) { };
        baseInfos[i].future = wgpuQueueOnSubmittedWorkDone(queue, callbackInfo);
    }
    wgpuDeviceDestroy(lostDevice);

    auto instance = scene.instance();
    runShape("WaitAny", { 16, 1000000, 17, sizeof(WGPUFutureWaitInfo) * baseInfos.size() }, 0x6ea56361c673f64cull, [&](auto& sink, unsigned calls) {
        for (unsigned i = 0; i < calls; ++i) {
            auto infos = baseInfos;
            auto status = wgpuInstanceWaitAny(instance, infos.size(), infos.data(), 0);
            uint64_t completedMask = 0;
            for (unsigned j = 0; j < infos.size(); ++j)
                completedMask |= static_cast<uint64_t>(infos[j].completed ? 1 : 0) << j;
            sink.addInteger((static_cast<uint64_t>(status) << 8) | completedMask);
        }
    });
}

} // namespace WebGPUCAPIBench

} // namespace TestWebKitAPI
