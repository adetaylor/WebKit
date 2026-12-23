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
#include "WebGPUCAPIFake.h"

#include <WebGPU/WebGPUCAPIHandles.h>
#include <WebGPU/WebGPUCpp.h>
#include <bit>
#include <wtf/CompletionHandler.h>
#include <wtf/HexNumber.h>
#include <wtf/NeverDestroyed.h>
#include <wtf/text/StringBuilder.h>

// See WebGPUCAPIFake.h for the contract. The fake is small on purpose: the benchmark measures the entries, so a
// call of the fake does a counter increment and a virtual call when recording is off.

namespace WebGPUCAPIFake {

namespace {

using namespace WebGPU;

bool g_recording { false };
bool g_hold { false };
uint64_t g_calls { 0 };
uint32_t g_lastId { 0 };

constexpr uint64_t fnvOffset = 0xCBF29CE484222325ULL;
constexpr uint64_t fnvPrime = 0x100000001B3ULL;

// What every fake object has: an id, by order of creation. The tests build without RTTI, so an object of the C++
// API gets to its id by a static_cast to the fake of its interface.
class Identified {
public:
    uint32_t fakeId() const { return m_id; }

protected:
    Identified()
        : m_id(++g_lastId)
    {
    }

private:
    uint32_t m_id;
};

template<typename Interface>
class IdentifiedFake : public Interface, public Identified { };

// The trace: the text lines of the calls, folded into a digest. The put() overloads describe the values.
class Trace {
public:
    template<typename... Args>
    void record(const char* method, const Identified* self, const Args&... args)
    {
        m_line.clear();
        m_line.append(StringView::fromLatin1(method));
        if (self)
            m_line.append(" #"_s, self->fakeId());
        ((m_line.append(' '), put(args)), ...);
        auto line = m_line.toString();
        if (line.is8Bit()) {
            for (auto character : line.span8())
                fold(character);
        } else {
            for (auto character : line.span16()) {
                fold(character & 0xFF);
                fold(character >> 8);
            }
        }
        fold('\n');
        if (m_keepText) {
            m_text.append(line);
            m_text.append('\n');
        }
    }

    void reset()
    {
        m_digest = fnvOffset;
        m_text.clear();
    }
    uint64_t digest() const { return m_digest; }
    void setKeepText(bool keep) { m_keepText = keep; }
    String text() { return m_text.toString(); }

private:
    void fold(uint8_t byte) { m_digest = (m_digest ^ byte) * fnvPrime; }

    // Values.
    void put(bool value) { m_line.append(value ? "true"_s : "false"_s); }
    template<typename T> requires (std::is_integral_v<T> && !std::is_same_v<T, bool>)
    void put(T value)
    {
        if constexpr (std::is_signed_v<T>)
            m_line.append(static_cast<int64_t>(value));
        else
            m_line.append(static_cast<uint64_t>(value));
    }
    template<typename T> requires std::is_enum_v<T>
    void put(T value) { put(static_cast<std::underlying_type_t<T>>(value)); }
    template<typename T>
    void put(const OptionSet<T>& value) { put(value.toRaw()); }
    void put(float value) { m_line.append("f0x"_s, hex(std::bit_cast<uint32_t>(value), 8)); }
    void put(double value) { m_line.append("d0x"_s, hex(std::bit_cast<uint64_t>(value), 16)); }
    void put(Seconds value) { put(value.seconds()); }
    void put(const String& value)
    {
        if (value.isNull())
            m_line.append("null"_s);
        else
            m_line.append('"', value, '"');
    }
    template<typename T>
    void put(const std::optional<T>& value)
    {
        if (value)
            put(*value);
        else
            m_line.append("none"_s);
    }
    // A span of bytes is its length and a hash, so that a 64 KiB write is one short line.
    template<typename T, size_t Extent>
    void put(std::span<T, Extent> values)
    {
        if constexpr (sizeof(T) == 1 && std::is_integral_v<T>) {
            uint64_t hash = fnvOffset;
            for (auto byte : values)
                hash = (hash ^ static_cast<uint8_t>(byte)) * fnvPrime;
            m_line.append("bytes("_s, values.size(), ',', hex(hash, 16), ')');
        } else {
            m_line.append('[');
            for (auto& value : values) {
                put(value);
                m_line.append(' ');
            }
            m_line.append(']');
        }
    }
    template<typename T>
    void put(const Vector<T>& values) { put(values.span()); }

    // Objects, by id.
    template<typename T> requires std::is_polymorphic_v<T>
    void put(const T& object) { m_line.append('#', static_cast<const IdentifiedFake<T>&>(object).fakeId()); }
    template<typename T>
    void put(const T* object)
    {
        if (object)
            put(*object);
        else
            m_line.append("#0"_s);
    }
    template<typename T>
    void put(const Ref<T>& object) { put(object.get()); }
    template<typename T>
    void put(const RefPtr<T>& object) { put(object.get()); }

    // Fields, for the descriptors: { name=value ... }.
#define FIELD(object, name) do { m_line.append(" " #name "="_s); put((object).name); } while (0)
    void put(const Extent3D& v) { m_line.append('{'); FIELD(v, width); FIELD(v, height); FIELD(v, depthOrArrayLayers); m_line.append('}'); }
    void put(const Extent2D& v) { m_line.append('{'); FIELD(v, width); FIELD(v, height); m_line.append('}'); }
    void put(const Origin3D& v) { m_line.append('{'); FIELD(v, x); FIELD(v, y); FIELD(v, z); m_line.append('}'); }
    void put(const Color& v) { m_line.append('{'); FIELD(v, r); FIELD(v, g); FIELD(v, b); FIELD(v, a); m_line.append('}'); }
    void put(const TextureComponentSwizzle& v) { m_line.append('{'); FIELD(v, r); FIELD(v, g); FIELD(v, b); FIELD(v, a); m_line.append('}'); }
    void put(const BufferDescriptor& v) { m_line.append('{'); FIELD(v, label); FIELD(v, usage); FIELD(v, size); FIELD(v, mappedAtCreation); m_line.append('}'); }
    void put(const SamplerDescriptor& v)
    {
        m_line.append('{');
        FIELD(v, label); FIELD(v, addressModeU); FIELD(v, addressModeV); FIELD(v, addressModeW); FIELD(v, magFilter); FIELD(v, minFilter);
        FIELD(v, mipmapFilter); FIELD(v, lodMinClamp); FIELD(v, lodMaxClamp); FIELD(v, compare); FIELD(v, maxAnisotropy);
        m_line.append('}');
    }
    void put(const TextureDescriptor& v)
    {
        m_line.append('{');
        FIELD(v, label); FIELD(v, usage); FIELD(v, dimension); FIELD(v, size); FIELD(v, format); FIELD(v, mipLevelCount);
        FIELD(v, sampleCount); FIELD(v, viewFormats);
        m_line.append('}');
    }
    void put(const TextureViewDescriptor& v)
    {
        m_line.append('{');
        FIELD(v, label); FIELD(v, format); FIELD(v, dimension); FIELD(v, baseMipLevel); FIELD(v, mipLevelCount); FIELD(v, baseArrayLayer);
        FIELD(v, arrayLayerCount); FIELD(v, aspect); FIELD(v, usage); FIELD(v, swizzle);
        m_line.append('}');
    }
    void put(const ShaderModuleCompilationHint& v) { m_line.append('{'); FIELD(v, entryPoint); FIELD(v, layout); m_line.append('}'); }
    void put(const ShaderModuleDescriptor& v) { m_line.append('{'); FIELD(v, label); FIELD(v, code); FIELD(v, hints); m_line.append('}'); }
    void put(const CommandEncoderDescriptor& v) { m_line.append('{'); FIELD(v, label); m_line.append('}'); }
    void put(const CommandBufferDescriptor& v) { m_line.append('{'); FIELD(v, label); m_line.append('}'); }
    void put(const PassTimestampWrites& v) { m_line.append('{'); FIELD(v, querySet); FIELD(v, beginningOfPassWriteIndex); FIELD(v, endOfPassWriteIndex); m_line.append('}'); }
    void put(const ComputePassDescriptor& v) { m_line.append('{'); FIELD(v, label); FIELD(v, timestampWrites); m_line.append('}'); }
    void put(const RenderPassAttachmentView& v)
    {
        if (auto* view = attachmentTextureView(v))
            m_line.append("view "_s), put(*view);
        else
            m_line.append("texture "_s), put(*attachmentTexture(v));
    }
    void put(const RenderPassColorAttachment& v)
    {
        m_line.append('{');
        FIELD(v, view); FIELD(v, depthSlice); FIELD(v, resolveTarget); FIELD(v, clearValue); FIELD(v, loadOp); FIELD(v, storeOp);
        m_line.append('}');
    }
    void put(const RenderPassDepthStencilAttachment& v)
    {
        m_line.append('{');
        FIELD(v, view); FIELD(v, depthClearValue); FIELD(v, depthLoadOp); FIELD(v, depthStoreOp); FIELD(v, depthReadOnly);
        FIELD(v, stencilClearValue); FIELD(v, stencilLoadOp); FIELD(v, stencilStoreOp); FIELD(v, stencilReadOnly);
        m_line.append('}');
    }
    void put(const RenderPassDescriptor& v)
    {
        m_line.append('{');
        FIELD(v, label); FIELD(v, colorAttachments); FIELD(v, depthStencilAttachment); FIELD(v, occlusionQuerySet);
        FIELD(v, timestampWrites); FIELD(v, maxDrawCount);
        m_line.append('}');
    }
    void put(const RequestAdapterOptions& v) { m_line.append('{'); FIELD(v, powerPreference); FIELD(v, forceFallbackAdapter); FIELD(v, xrCompatible); m_line.append('}'); }
    // The required limits are recorded by whether there are any.
    void put(const DeviceDescriptor& v) { m_line.append('{'); FIELD(v, label); FIELD(v, requiredFeatures); m_line.append(" hasRequiredLimits="_s); put(v.requiredLimits.has_value()); m_line.append('}'); }
    void put(const TexelCopyBufferLayout& v) { m_line.append('{'); FIELD(v, offset); FIELD(v, bytesPerRow); FIELD(v, rowsPerImage); m_line.append('}'); }
    void put(const ConstantEntry& v) { m_line.append('{'); FIELD(v, key); FIELD(v, value); m_line.append('}'); }
    void put(const ProgrammableStage& v) { m_line.append('{'); FIELD(v, module); FIELD(v, entryPoint); FIELD(v, constants); m_line.append('}'); }
    void put(const VertexAttribute& v) { m_line.append('{'); FIELD(v, format); FIELD(v, offset); FIELD(v, shaderLocation); m_line.append('}'); }
    void put(const VertexBufferLayout& v) { m_line.append('{'); FIELD(v, arrayStride); FIELD(v, stepMode); FIELD(v, attributes); m_line.append('}'); }
    void put(const VertexState& v) { m_line.append('{'); FIELD(v, stage); FIELD(v, buffers); m_line.append('}'); }
    void put(const BlendComponent& v) { m_line.append('{'); FIELD(v, operation); FIELD(v, srcFactor); FIELD(v, dstFactor); m_line.append('}'); }
    void put(const BlendState& v) { m_line.append('{'); FIELD(v, color); FIELD(v, alpha); m_line.append('}'); }
    void put(const ColorTargetState& v) { m_line.append('{'); FIELD(v, format); FIELD(v, blend); FIELD(v, writeMask); m_line.append('}'); }
    void put(const FragmentState& v) { m_line.append('{'); FIELD(v, stage); FIELD(v, targets); m_line.append('}'); }
    void put(const PrimitiveState& v) { m_line.append('{'); FIELD(v, topology); FIELD(v, stripIndexFormat); FIELD(v, frontFace); FIELD(v, cullMode); FIELD(v, unclippedDepth); m_line.append('}'); }
    void put(const StencilFaceState& v) { m_line.append('{'); FIELD(v, compare); FIELD(v, failOp); FIELD(v, depthFailOp); FIELD(v, passOp); m_line.append('}'); }
    void put(const DepthStencilState& v)
    {
        m_line.append('{');
        FIELD(v, format); FIELD(v, depthWriteEnabled); FIELD(v, depthCompare); FIELD(v, stencilFront); FIELD(v, stencilBack);
        FIELD(v, stencilReadMask); FIELD(v, stencilWriteMask); FIELD(v, depthBias); FIELD(v, depthBiasSlopeScale); FIELD(v, depthBiasClamp);
        m_line.append('}');
    }
    void put(const MultisampleState& v) { m_line.append('{'); FIELD(v, count); FIELD(v, mask); FIELD(v, alphaToCoverageEnabled); m_line.append('}'); }
    void put(const RenderPipelineDescriptor& v)
    {
        m_line.append('{');
        FIELD(v, label); FIELD(v, layout); FIELD(v, vertex); FIELD(v, primitive); FIELD(v, depthStencil); FIELD(v, multisample); FIELD(v, fragment);
        m_line.append('}');
    }
    void put(const BufferBindingLayout& v) { m_line.append('{'); FIELD(v, type); FIELD(v, hasDynamicOffset); FIELD(v, minBindingSize); m_line.append('}'); }
    void put(const SamplerBindingLayout& v) { m_line.append('{'); FIELD(v, type); m_line.append('}'); }
    void put(const TextureBindingLayout& v) { m_line.append('{'); FIELD(v, sampleType); FIELD(v, viewDimension); FIELD(v, multisampled); m_line.append('}'); }
    void put(const StorageTextureBindingLayout& v) { m_line.append('{'); FIELD(v, access); FIELD(v, format); FIELD(v, viewDimension); m_line.append('}'); }
    void put(const ExternalTextureBindingLayout&) { m_line.append("{}"_s); }
    void put(const BindGroupLayoutEntry& v)
    {
        m_line.append('{');
        FIELD(v, binding); FIELD(v, visibility); FIELD(v, buffer); FIELD(v, sampler); FIELD(v, texture); FIELD(v, storageTexture); FIELD(v, externalTexture);
        m_line.append('}');
    }
    void put(const BindGroupLayoutDescriptor& v) { m_line.append('{'); FIELD(v, label); FIELD(v, entries); m_line.append('}'); }
    void put(const PipelineLayoutDescriptor& v) { m_line.append('{'); FIELD(v, label); FIELD(v, bindGroupLayouts); FIELD(v, isAutogenerated); m_line.append('}'); }
    void put(const BufferBinding& v) { m_line.append('{'); FIELD(v, buffer); FIELD(v, offset); FIELD(v, size); m_line.append('}'); }
    void put(const BindGroupEntry& v)
    {
        m_line.append("{ binding="_s);
        put(v.binding);
        if (auto* buffer = std::get_if<BufferBinding>(&v.resource))
            m_line.append(" buffer="_s), put(*buffer);
        else if (auto* sampler = v.resourceSampler())
            m_line.append(" sampler="_s), put(*sampler);
        else if (auto* texture = v.resourceTexture())
            m_line.append(" texture="_s), put(*texture);
        else if (auto* textureView = v.resourceTextureView())
            m_line.append(" textureView="_s), put(*textureView);
        else if (auto* externalTexture = v.resourceExternalTexture())
            m_line.append(" externalTexture="_s), put(*externalTexture);
        m_line.append('}');
    }
    void put(const BindGroupDescriptor& v) { m_line.append('{'); FIELD(v, label); FIELD(v, layout); FIELD(v, entries); m_line.append('}'); }
    void put(const TexelCopyBufferInfo& v) { m_line.append('{'); FIELD(v, layout); FIELD(v, buffer); m_line.append('}'); }
    void put(const TexelCopyTextureInfo& v) { m_line.append('{'); FIELD(v, texture); FIELD(v, mipLevel); FIELD(v, origin); FIELD(v, aspect); m_line.append('}'); }
#undef FIELD

    StringBuilder m_line;
    StringBuilder m_text;
    uint64_t m_digest { fnvOffset };
    bool m_keepText { false };
};

Trace& trace()
{
    static NeverDestroyed<Trace> trace;
    return trace;
}

// One call of a fake's method: counted, and recorded when recording is on. The arguments are evaluated either way
// but they are references and constants, so the fake costs a counter increment and a flag test.
#define REC(...) do { ++g_calls; if (g_recording) trace().record(__func__, this __VA_OPT__(,) __VA_ARGS__); } while (0)

template<typename T, typename... Args>
Ref<T> make(Args&&... args)
{
    return adoptRef(*new T(std::forward<Args>(args)...));
}

// The label of the objects is a String&&, or a String.
template<typename Interface, typename Label = String>
class Fake : public IdentifiedFake<Interface> {
public:
    void setLabel(Label label) override { REC(label); }
    bool isValid() const override { REC(); return true; }
};

class FakeBindGroup final : public Fake<BindGroup> {
public:
    bool updateExternalTextures(ExternalTexture& texture) override { REC(texture); return true; }
};

class FakeBindGroupLayout final : public Fake<BindGroupLayout> { };
class FakeCommandBuffer final : public Fake<CommandBuffer> { };
class FakePipelineLayout final : public Fake<PipelineLayout> { };
class FakeSampler final : public Fake<Sampler> { };
class FakeTextureView final : public Fake<TextureView> { };

class FakeExternalTexture final : public Fake<ExternalTexture> {
public:
    void destroy() override { REC(); }
    void undestroy() override { REC(); }
    void updateExternalTexture(CVPixelBufferRef) override { REC(); }
};

class FakeRenderPipeline final : public Fake<RenderPipeline> {
public:
    Ref<BindGroupLayout> getBindGroupLayout(uint32_t index) override { REC(index); return make<FakeBindGroupLayout>(); }
};

class FakeRenderPassEncoder final : public Fake<RenderPassEncoder> {
public:
    void setPipeline(const RenderPipeline& pipeline) override { REC(pipeline); }
    void setIndexBuffer(Buffer& buffer, IndexFormat format, uint64_t offset, std::optional<uint64_t> size) override { REC(buffer, format, offset, size); }
    void setVertexBuffer(uint32_t slot, Buffer* buffer, uint64_t offset, std::optional<uint64_t> size) override { REC(slot, buffer, offset, size); }
    void draw(uint32_t vertexCount, uint32_t instanceCount, uint32_t firstVertex, uint32_t firstInstance) override { REC(vertexCount, instanceCount, firstVertex, firstInstance); }
    void drawIndexed(uint32_t indexCount, uint32_t instanceCount, uint32_t firstIndex, int32_t baseVertex, uint32_t firstInstance) override { REC(indexCount, instanceCount, firstIndex, baseVertex, firstInstance); }
    void drawIndirect(Buffer& buffer, uint64_t offset) override { REC(buffer, offset); }
    void drawIndexedIndirect(Buffer& buffer, uint64_t offset) override { REC(buffer, offset); }
    void setBindGroup(uint32_t index, const BindGroup* group, std::optional<Vector<uint32_t>> dynamicOffsets) override { REC(index, group, dynamicOffsets); }
    void pushDebugGroup(String label) override { REC(label); }
    void popDebugGroup() override { REC(); }
    void insertDebugMarker(String label) override { REC(label); }
    void setViewport(float x, float y, float width, float height, float minDepth, float maxDepth) override { REC(x, y, width, height, minDepth, maxDepth); }
    void setScissorRect(uint32_t x, uint32_t y, uint32_t width, uint32_t height) override { REC(x, y, width, height); }
    void setBlendConstant(Color color) override { REC(color); }
    void setStencilReference(uint32_t reference) override { REC(reference); }
    void beginOcclusionQuery(uint32_t index) override { REC(index); }
    void endOcclusionQuery() override { REC(); }
    void executeBundles(Vector<Ref<RenderBundle>> bundles) override { REC(bundles); }
    void end() override { REC(); }
    void makeInvalid(String&& error) override { REC(error); }
};

class FakeCommandEncoder final : public Fake<CommandEncoder> {
public:
    RefPtr<RenderPassEncoder> beginRenderPass(RenderPassDescriptor descriptor) override { REC(descriptor); return make<FakeRenderPassEncoder>(); }
    RefPtr<ComputePassEncoder> beginComputePass(std::optional<ComputePassDescriptor> descriptor) override { REC(descriptor); return nullptr; }
    void copyBufferToBuffer(const Buffer& source, uint64_t sourceOffset, Buffer& destination, uint64_t destinationOffset, uint64_t size) override { REC(source, sourceOffset, destination, destinationOffset, size); }
    void copyBufferToTexture(TexelCopyBufferInfo source, TexelCopyTextureInfo destination, Extent3D size) override { REC(source, destination, size); }
    void copyTextureToBuffer(TexelCopyTextureInfo source, TexelCopyBufferInfo destination, Extent3D size) override { REC(source, destination, size); }
    void copyTextureToTexture(TexelCopyTextureInfo source, TexelCopyTextureInfo destination, Extent3D size) override { REC(source, destination, size); }
    void clearBuffer(Buffer& buffer, uint64_t offset, std::optional<uint64_t> size) override { REC(buffer, offset, size); }
    void pushDebugGroup(String label) override { REC(label); }
    void popDebugGroup() override { REC(); }
    void insertDebugMarker(String label) override { REC(label); }
    void writeTimestamp(QuerySet& querySet, uint32_t index) override { REC(querySet, index); }
    void resolveQuerySet(const QuerySet& querySet, uint32_t firstQuery, uint32_t queryCount, Buffer& destination, uint64_t destinationOffset) override { REC(querySet, firstQuery, queryCount, destination, destinationOffset); }
    RefPtr<CommandBuffer> finish(CommandBufferDescriptor descriptor) override { REC(descriptor); return make<FakeCommandBuffer>(); }
    RefPtr<RenderPassEncoder> beginInvalidRenderPass(String&& error) override { REC(error); return make<FakeRenderPassEncoder>(); }
    RefPtr<ComputePassEncoder> beginInvalidComputePass(String&& error) override { REC(error); return nullptr; }
    void makeInvalid(String&& error) override { REC(error); }
};

class FakeShaderModule final : public Fake<ShaderModule> {
public:
    explicit FakeShaderModule(Device& device)
        : m_device(device)
    {
    }
    void compilationInfo(CompletionHandler<void(CompilationInfo&&)>&& handler) override { REC(); handler(CompilationInfo { }); }
    Device& device() const override { REC(); return m_device; }

private:
    Ref<Device> m_device;
};

class FakeBuffer final : public Fake<Buffer> {
public:
    FakeBuffer(Device& device, const BufferDescriptor& descriptor)
        : m_device(device)
        , m_size(descriptor.size)
        , m_usage(descriptor.usage)
    {
    }
    void mapAsync(OptionSet<MapMode> mode, uint64_t offset, std::optional<uint64_t> size, CompletionHandler<void(bool)>&& handler) override { REC(mode, offset, size); m_mapped = true; handler(true); }
    void getMappedRange(uint64_t offset, std::optional<uint64_t> size, NOESCAPE const Function<void(std::span<uint8_t>)>& callback) override { REC(offset, size); callback(range(offset, size)); }
    std::span<uint8_t> persistentMappedRange(uint64_t offset, std::optional<uint64_t> size) override { REC(offset, size); return range(offset, size); }
    void unmap() override { REC(); m_mapped = false; }
    void destroy() override { REC(); }
    std::span<uint8_t> getBufferContents() override { REC(); return range(0, std::nullopt); }
    void copyFrom(std::span<const uint8_t> data, size_t offset) override { REC(data, offset); }
    Device& device() const override { REC(); return m_device; }
    uint64_t size() const override { REC(); return m_size; }
    OptionSet<BufferUsage> usage() const override { REC(); return m_usage; }
    BufferMapState mapState() const override { REC(); return m_mapped ? BufferMapState::Mapped : BufferMapState::Unmapped; }

private:
    // Storage for what a client maps, at most 1 MiB however large the buffer claims to be.
    std::span<uint8_t> range(uint64_t offset, std::optional<uint64_t> size)
    {
        constexpr uint64_t maximum = 1 << 20;
        if (m_contents.isEmpty())
            m_contents.grow(std::min<uint64_t>(m_size, maximum));
        auto available = static_cast<uint64_t>(m_contents.size());
        offset = std::min(offset, available);
        return m_contents.mutableSpan().subspan(offset, std::min(size.value_or(available), available - offset));
    }

    Ref<Device> m_device;
    uint64_t m_size;
    OptionSet<BufferUsage> m_usage;
    Vector<uint8_t> m_contents;
    bool m_mapped { false };
};

class FakeTexture final : public Fake<Texture> {
public:
    FakeTexture(Device& device, const TextureDescriptor& descriptor)
        : m_device(device)
        , m_size(descriptor.size)
        , m_mipLevelCount(descriptor.mipLevelCount)
        , m_sampleCount(descriptor.sampleCount)
        , m_dimension(descriptor.dimension)
        , m_format(descriptor.format)
        , m_usage(descriptor.usage)
    {
    }
    Device& device() const override { REC(); return m_device; }
    RefPtr<TextureView> createView(std::optional<TextureViewDescriptor> descriptor) override { REC(descriptor); return make<FakeTextureView>(); }
    RefPtr<TextureView> createInvalidView() override { REC(); return make<FakeTextureView>(); }
    void destroy() override { REC(); }
    void undestroy() override { REC(); }
    uint32_t width() const override { REC(); return m_size.width; }
    uint32_t height() const override { REC(); return m_size.height; }
    uint32_t depthOrArrayLayers() const override { REC(); return m_size.depthOrArrayLayers; }
    uint32_t mipLevelCount() const override { REC(); return m_mipLevelCount; }
    uint32_t sampleCount() const override { REC(); return m_sampleCount; }
    TextureDimension dimension() const override { REC(); return m_dimension; }
    std::optional<TextureFormat> optionalFormat() const override { REC(); return m_format; }
    OptionSet<TextureUsage> usage() const override { REC(); return m_usage; }

private:
    Ref<Device> m_device;
    Extent3D m_size;
    uint32_t m_mipLevelCount;
    uint32_t m_sampleCount;
    TextureDimension m_dimension;
    TextureFormat m_format;
    OptionSet<TextureUsage> m_usage;
};

class FakeQueue final : public Fake<Queue> {
public:
    explicit FakeQueue(Device& device)
        : m_device(device)
    {
    }
    RefPtr<Device> device() const override { REC(); return m_device.get(); }
    void submit(Vector<Ref<CommandBuffer>> buffers) override { REC(buffers); }
    void onSubmittedWorkDone(CompletionHandler<void(bool)>&& handler) override;
    void writeBuffer(Buffer& buffer, uint64_t offset, std::span<const uint8_t> data) override { REC(buffer, offset, data); }
    void writeTexture(const TexelCopyTextureInfo& destination, std::span<const uint8_t> data, const TexelCopyBufferLayout& layout, const Extent3D& size) override { REC(destination, data, layout, size); }
    void copyExternalImageToTexture(ImageCopyExternalImage, ImageCopyTextureTagged, Extent3D size) override { REC(size); }

private:
    ThreadSafeWeakPtr<Device> m_device;
};

Vector<CompletionHandler<void(bool)>>& heldCompletions()
{
    static NeverDestroyed<Vector<CompletionHandler<void(bool)>>> held;
    return held;
}

void FakeQueue::onSubmittedWorkDone(CompletionHandler<void(bool)>&& handler)
{
    REC();
    if (g_hold)
        heldCompletions().append(WTF::move(handler));
    else
        handler(true);
}

class FakeDevice final : public Fake<Device> {
public:
    explicit FakeDevice(Adapter& adapter)
        : m_adapter(adapter)
    {
    }

    Adapter& adapter() const override { REC(); return m_adapter; }
    RefPtr<Instance> instance() const override { REC(); return m_adapter->instance(); }
    Vector<FeatureName> features() const override { REC(); return { }; }
    Limits limits() const override { REC(); return defaultLimits(); }
    Ref<Queue> queue() override
    {
        REC();
        if (!m_queue)
            m_queue = make<FakeQueue>(*this);
        return *m_queue;
    }
    void destroy() override
    {
        REC();
        if (m_lost)
            return;
        m_lost = true;
        if (m_lostHandler)
            m_lostHandler(DeviceLostReason::Destroyed, "destroyed"_s);
    }

    RefPtr<Buffer> createBuffer(const BufferDescriptor& descriptor) override { REC(descriptor); return make<FakeBuffer>(*this, descriptor); }
    RefPtr<Texture> createTexture(const TextureDescriptor& descriptor) override { REC(descriptor); return make<FakeTexture>(*this, descriptor); }
    RefPtr<Sampler> createSampler(const SamplerDescriptor& descriptor) override { REC(descriptor); return make<FakeSampler>(); }
    RefPtr<ExternalTexture> importExternalTexture(ExternalTextureDescriptor descriptor) override { REC(descriptor.label, descriptor.visibleSize); return make<FakeExternalTexture>(); }
    RefPtr<BindGroupLayout> createBindGroupLayout(const BindGroupLayoutDescriptor& descriptor) override { REC(descriptor); return make<FakeBindGroupLayout>(); }
    RefPtr<PipelineLayout> createPipelineLayout(const PipelineLayoutDescriptor& descriptor) override { REC(descriptor); return make<FakePipelineLayout>(); }
    RefPtr<BindGroup> createBindGroup(BindGroupDescriptor descriptor) override { REC(descriptor); return make<FakeBindGroup>(); }
    RefPtr<ShaderModule> createShaderModule(const ShaderModuleDescriptor& descriptor) override { REC(descriptor); return make<FakeShaderModule>(*this); }
    RefPtr<ComputePipeline> createComputePipeline(const ComputePipelineDescriptor& descriptor) override { REC(descriptor.label, descriptor.layout); return nullptr; }
    RefPtr<RenderPipeline> createRenderPipeline(const RenderPipelineDescriptor& descriptor) override { REC(descriptor); return make<FakeRenderPipeline>(); }
    void createComputePipelineAsync(const ComputePipelineDescriptor& descriptor, CompletionHandler<void(std::expected<Ref<ComputePipeline>, PipelineError>&&)>&& handler) override
    {
        REC(descriptor.label, descriptor.layout);
        handler(std::unexpected(PipelineError { PipelineErrorReason::Internal, "no compute pipelines"_s }));
    }
    void createRenderPipelineAsync(const RenderPipelineDescriptor& descriptor, CompletionHandler<void(std::expected<Ref<RenderPipeline>, PipelineError>&&)>&& handler) override
    {
        REC(descriptor);
        handler(Ref<RenderPipeline> { make<FakeRenderPipeline>() });
    }
    void createComputePipelineWithPipelineLayoutFromPipelineAsync(const ComputePipelineDescriptor& descriptor, const ComputePipeline& pipeline, CompletionHandler<void(std::expected<Ref<ComputePipeline>, PipelineError>&&)>&& handler) override
    {
        REC(descriptor.label, pipeline);
        handler(std::unexpected(PipelineError { PipelineErrorReason::Internal, "no compute pipelines"_s }));
    }
    void createRenderPipelineWithPipelineLayoutFromPipelineAsync(const RenderPipelineDescriptor& descriptor, const RenderPipeline& pipeline, CompletionHandler<void(std::expected<Ref<RenderPipeline>, PipelineError>&&)>&& handler) override
    {
        REC(descriptor, pipeline);
        handler(Ref<RenderPipeline> { make<FakeRenderPipeline>() });
    }
    RefPtr<CommandEncoder> createCommandEncoder(const CommandEncoderDescriptor& descriptor) override { REC(descriptor); return make<FakeCommandEncoder>(); }
    RefPtr<RenderBundleEncoder> createRenderBundleEncoder(const RenderBundleEncoderDescriptor& descriptor) override { REC(descriptor.label); return nullptr; }
    RefPtr<QuerySet> createQuerySet(const QuerySetDescriptor& descriptor) override { REC(descriptor.label, descriptor.type, descriptor.count); return nullptr; }
    RefPtr<XRBinding> createXRBinding() override { REC(); return nullptr; }

    void pushErrorScope(ErrorFilter filter) override { REC(filter); }
    void popErrorScope(CompletionHandler<void(bool, std::optional<Error>&&)>&& handler) override { REC(); handler(true, std::nullopt); }
    void setUncapturedErrorCallback(Function<void(Error&&)>&& callback) override { REC(); m_uncapturedErrorCallback = WTF::move(callback); }
    void resolveDeviceLostPromise(CompletionHandler<void(DeviceLostReason, String&&)>&& handler) override
    {
        REC();
        m_lostHandler = WTF::move(handler);
        if (m_lost && m_lostHandler)
            m_lostHandler(DeviceLostReason::Destroyed, "destroyed"_s);
    }
    bool isLost() const override { REC(); return m_lost; }
    void pauseAllErrorReporting(bool pause) override { REC(pause); }

    RefPtr<BindGroup> createInvalidBindGroup() override { REC(); return make<FakeBindGroup>(); }
    RefPtr<BindGroupLayout> createInvalidBindGroupLayout() override { REC(); return make<FakeBindGroupLayout>(); }
    RefPtr<Buffer> createInvalidBuffer() override { REC(); return make<FakeBuffer>(*this, BufferDescriptor { }); }
    RefPtr<CommandBuffer> createInvalidCommandBuffer() override { REC(); return make<FakeCommandBuffer>(); }
    RefPtr<CommandEncoder> createInvalidCommandEncoder() override { REC(); return make<FakeCommandEncoder>(); }
    RefPtr<ComputePipeline> createInvalidComputePipeline() override { REC(); return nullptr; }
    RefPtr<PipelineLayout> createInvalidPipelineLayout() override { REC(); return make<FakePipelineLayout>(); }
    RefPtr<QuerySet> createInvalidQuerySet() override { REC(); return nullptr; }
    RefPtr<RenderBundleEncoder> createInvalidRenderBundleEncoder(String&& error) override { REC(error); return nullptr; }
    RefPtr<RenderPipeline> createInvalidRenderPipeline() override { REC(); return make<FakeRenderPipeline>(); }
    RefPtr<Sampler> createInvalidSampler() override { REC(); return make<FakeSampler>(); }
    RefPtr<ShaderModule> createInvalidShaderModule() override { REC(); return make<FakeShaderModule>(*this); }
    RefPtr<Texture> createInvalidTexture() override { REC(); return make<FakeTexture>(*this, TextureDescriptor { }); }
    void generateAValidationError(String&& message) override { REC(message); }

private:
    Ref<Adapter> m_adapter;
    RefPtr<Queue> m_queue;
    CompletionHandler<void(DeviceLostReason, String&&)> m_lostHandler;
    Function<void(Error&&)> m_uncapturedErrorCallback;
    bool m_lost { false };
};

class FakeAdapter final : public Fake<Adapter, String&&> {
public:
    explicit FakeAdapter(Instance& instance)
        : m_instance(instance)
    {
    }
    RefPtr<Instance> instance() const override { REC(); return m_instance.copyRef(); }
    Vector<FeatureName> features() const override { REC(); return { }; }
    Limits limits() const override { REC(); return defaultLimits(); }
    AdapterInfo info() override { REC(); return { "fake"_s, false, 0, 0, false }; }
    bool isXRCompatible() const override { REC(); return false; }
    void requestDevice(const DeviceDescriptor& descriptor, CompletionHandler<void(std::expected<Ref<Device>, String>&&)>&& handler) override
    {
        REC(descriptor);
        handler(Ref<Device> { make<FakeDevice>(*this) });
    }

private:
    Ref<Instance> m_instance;
};

class FakeInstance final : public Fake<Instance, String&&> {
public:
    DispatchEventsResult dispatchEvents(Seconds timeout) override { REC(timeout); return DispatchEventsResult::NotNeeded; }
    void requestAdapter(const RequestAdapterOptions& options, CompletionHandler<void(RefPtr<Adapter>&&)>&& handler) override
    {
        REC(options);
        handler(RefPtr<Adapter> { make<FakeAdapter>(*this) });
    }
    RefPtr<PresentationContext> createPresentationContext(const PresentationContextDescriptor&) override { REC(); return nullptr; }
    void destroy() override { REC(); }
};

} // namespace

WGPUInstance createInstance()
{
    g_lastId = 0;
    auto instance = make<FakeInstance>();
    return retainCAPIHandle(instance.get());
}

// A handle of the C API is the object of the C++ API (CAPIConversions.h), with a reference of its own.
WGPUExternalTexture createExternalTexture(WGPUDevice handle)
{
    auto& device = *reinterpret_cast<Device*>(handle);
    auto externalTexture = device.importExternalTexture({ });
    if (!externalTexture)
        return nullptr;
    return reinterpret_cast<WGPUExternalTexture>(externalTexture.leakRef());
}

void setRecording(bool recording) { g_recording = recording; }

void resetTrace()
{
    trace().reset();
    g_calls = 0;
}

uint64_t traceDigest() { return trace().digest(); }
uint64_t callCount() { return g_calls; }
void setKeepTraceText(bool keep) { trace().setKeepText(keep); }
String traceText() { return trace().text(); }

void setHoldCompletions(bool hold)
{
    g_hold = hold;
    if (hold)
        return;
    auto held = std::exchange(heldCompletions(), { });
    for (auto& handler : held)
        handler(true);
}

} // namespace WebGPUCAPIFake
