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

// The page script WebGPUWebProcessBench loads. Every shape is a member of `bench.shapes` with an optional `setup()` and
// a `run(pass)` returning { ms, bytes, checksum, note }: `ms` is the time of the shape's WebGPU calls alone, the calls
// the web process answers (encoding, creating, writing, mapping; the awaited GPU work, the readback and the hashing are
// outside it, except where a shape says otherwise), `bytes` a nominal size of what one pass moves (32 bytes a call
// where nothing moves), `checksum` a 64-bit digest, as 16 hex digits, of the readback of the pass's final buffers and
// textures and, for the error shapes, of the exception and validation-error text. Every pass of a shape ends in the
// same state, so every pass has the same checksum. The recorded values are the machine's own: a pixel's rounding and
// the limits are the GPU's.

namespace TestWebKitAPI::WebGPUWebProcessBenchInputs {

static constexpr auto pageScript = R"BENCH(
const bench = (() => {

class Hash {
    constructor() { this.a = 0x811c9dc5; this.b = 0x9747b28c; }
    byte(x) { this.a = Math.imul(this.a ^ x, 16777619) >>> 0; this.b = (Math.imul(this.b, 31) + x + 1) >>> 0; }
    num(n) { this.word(n >>> 0); this.word(Math.floor(n / 4294967296) >>> 0); }
    word(w) { this.byte(w & 255); this.byte((w >>> 8) & 255); this.byte((w >>> 16) & 255); this.byte(w >>> 24); }
    str(s) {
        s = String(s);
        this.num(s.length);
        for (let i = 0; i < s.length; ++i) { const c = s.charCodeAt(i); this.byte(c & 255); this.byte(c >>> 8); }
    }
    bytes(u8) {
        this.num(u8.length);
        let i = 0;
        if (u8.byteOffset % 4 == 0) {
            const words = new Uint32Array(u8.buffer, u8.byteOffset, u8.length >>> 2);
            let a = this.a, b = this.b;
            for (let j = 0; j < words.length; ++j) { a = Math.imul(a ^ words[j], 16777619) >>> 0; b = (Math.imul(b, 31) + words[j] + 1) >>> 0; }
            this.a = a; this.b = b;
            i = words.length * 4;
        }
        for (; i < u8.length; ++i) this.byte(u8[i]);
    }
    hex() { return this.a.toString(16).padStart(8, '0') + this.b.toString(16).padStart(8, '0'); }
}

function rng(seed) {
    let state = seed >>> 0;
    return () => { state = (Math.imul(state, 1664525) + 1013904223) >>> 0; return state >>> 8; };
}

const GBU = GPUBufferUsage, GTU = GPUTextureUsage, GSS = GPUShaderStage;
const uncaptured = [];
let adapter = null, device = null, queue = null;

async function ensureDevice() {
    if (device)
        return;
    if (!navigator.gpu)
        throw new Error('navigator.gpu is undefined: WebGPU is not enabled');
    adapter = await navigator.gpu.requestAdapter();
    if (!adapter)
        throw new Error('no adapter');
    device = await adapter.requestDevice();
    queue = device.queue;
    device.addEventListener('uncapturederror', event => { uncaptured.push(event.error.message); });
}

async function checkClean(label = '') {
    // An uncaptured error arrives after the GPU process has answered, so wait for it.
    await queue.onSubmittedWorkDone();
    if (uncaptured.length)
        throw new Error('uncaptured validation error' + (label ? ' after ' + label : '') + ': ' + uncaptured[0]);
}

const roundUp = (n, to) => Math.ceil(n / to) * to;

function makeBuffer(usage, data, label) {
    const buffer = device.createBuffer({ label, size: roundUp(data.byteLength, 4), usage: usage | GBU.COPY_DST });
    queue.writeBuffer(buffer, 0, data);
    return buffer;
}

async function hashBuffer(hash, buffer, size, offset = 0) {
    const staging = device.createBuffer({ size, usage: GBU.MAP_READ | GBU.COPY_DST });
    const encoder = device.createCommandEncoder();
    encoder.copyBufferToBuffer(buffer, offset, staging, 0, size);
    queue.submit([encoder.finish()]);
    await staging.mapAsync(GPUMapMode.READ);
    hash.bytes(new Uint8Array(staging.getMappedRange()));
    staging.unmap();
    staging.destroy();
}

async function hashTexture(hash, texture, width, height, bytesPerPixel, mipLevel = 0) {
    const bytesPerRow = roundUp(width * bytesPerPixel, 256);
    const staging = device.createBuffer({ size: bytesPerRow * height, usage: GBU.MAP_READ | GBU.COPY_DST });
    const encoder = device.createCommandEncoder();
    encoder.copyTextureToBuffer({ texture, mipLevel }, { buffer: staging, bytesPerRow }, [width, height]);
    queue.submit([encoder.finish()]);
    await staging.mapAsync(GPUMapMode.READ);
    const all = new Uint8Array(staging.getMappedRange());
    for (let y = 0; y < height; ++y)
        hash.bytes(all.subarray(y * bytesPerRow, y * bytesPerRow + width * bytesPerPixel));
    staging.unmap();
    staging.destroy();
}

const now = () => performance.now();
const result = (ms, bytes, hash, note) => ({ ms, bytes, checksum: hash.hex(), note });
const settle = async promise => { try { return 'ok:' + await promise; } catch (e) { return e.name + ':' + e.message; } };

// A pipeline whose vertex stage reads one float32x2 origin per instance and whose fragment stage returns a uniform
// colour, blended additively: the order of draws does not change the pixels, only their count does.
const additive = { color: { srcFactor: 'one', dstFactor: 'one', operation: 'add' }, alpha: { srcFactor: 'one', dstFactor: 'one', operation: 'add' } };

const shapes = { };

// ---- CreateResources: buffers, textures and views, samplers, layouts, modules, auto-layout and async pipelines, bundles, queries ----
let resourceState = null;
shapes.CreateResources = {
    async setup() {
        await ensureDevice();
        const bundleModule = device.createShaderModule({ code: `
            @vertex fn vs(@builtin(vertex_index) vi: u32) -> @builtin(position) vec4f {
                var corners = array<vec2f, 3>(vec2f(-1.0, -1.0), vec2f(3.0, -1.0), vec2f(-1.0, 3.0));
                return vec4f(corners[vi], 0.0, 1.0);
            }
            @fragment fn fs() -> @location(0) vec4f { return vec4f(1.0 / 255.0, 2.0 / 255.0, 3.0 / 255.0, 1.0 / 255.0); }` });
        const computeModule = device.createShaderModule({ code: `
            override k: u32 = 1u;
            override base: u32 = 0u;
            @group(0) @binding(0) var<storage, read_write> out: array<u32, 512>;
            @compute @workgroup_size(1) fn main(@builtin(global_invocation_id) id: vec3u) {
                out[id.x + base] = (id.x + base) * k + 12345u;
            }` });
        resourceState = { bundleModule, computeModule };
    },
    async run() {
        const { bundleModule, computeModule } = resourceState;
        const hash = new Hash();
        let ms = 0;
        let start = now();
        const buffers = [];
        for (let i = 0; i < 300; ++i)
            buffers.push(device.createBuffer({ label: 'buffer' + i, size: 64 + (i % 17) * 16, usage: [GBU.COPY_DST | GBU.COPY_SRC, GBU.UNIFORM | GBU.COPY_DST, GBU.STORAGE | GBU.COPY_DST, GBU.VERTEX | GBU.INDEX | GBU.COPY_DST][i % 4] }));
        await checkClean('buffers');
        const formats = [['rgba8unorm', 4], ['r8unorm', 1], ['rg8unorm', 2], ['bgra8unorm', 4], ['r32uint', 4], ['rgba16float', 8], ['rgba32float', 16], ['rgba8unorm-srgb', 4]];
        const textures = [];
        const views = [];
        for (let i = 0; i < 200; ++i) {
            const [format] = formats[i % 8];
            const kind = Math.floor(i / 8) % 3;
            const descriptor = kind == 0 ? { size: [16, 16], mipLevelCount: 3 } : (kind == 1 ? { size: [8, 8, 4] } : { size: [8, 8, 8], dimension: '3d' });
            const texture = device.createTexture({ label: 'texture' + i, format, usage: GTU.TEXTURE_BINDING | GTU.COPY_DST | GTU.COPY_SRC, ...descriptor });
            textures.push(texture);
            views.push(texture.createView());
            if (kind == 0)
                views.push(texture.createView({ baseMipLevel: 1, mipLevelCount: 1, format }));
            else if (kind == 1)
                views.push(texture.createView({ dimension: '2d', baseArrayLayer: 1, arrayLayerCount: 1 }));
        }
        await checkClean('textures');
        const samplers = [];
        for (let i = 0; i < 50; ++i)
            samplers.push(device.createSampler({ label: 'sampler' + i, magFilter: i % 2 ? 'linear' : 'nearest', minFilter: i % 2 ? 'linear' : 'nearest', mipmapFilter: i % 2 ? 'linear' : 'nearest', addressModeU: ['repeat', 'mirror-repeat', 'clamp-to-edge'][i % 3], lodMaxClamp: 8 + i, maxAnisotropy: 1 + (i % 4) * (i % 2 ? 1 : 0), compare: i % 5 == 0 ? 'less' : undefined }));
        await checkClean('samplers');
        const layouts = [];
        for (let i = 0; i < 50; ++i) {
            const entries = [{ binding: 0, visibility: GSS.COMPUTE | GSS.FRAGMENT, buffer: { type: ['uniform', 'storage', 'read-only-storage'][i % 3] } }];
            if (i % 2) entries.push({ binding: 1, visibility: GSS.FRAGMENT, texture: { sampleType: 'float', viewDimension: i % 4 == 1 ? '2d' : '2d-array', multisampled: false } });
            if (i % 3 == 0) entries.push({ binding: 2, visibility: GSS.FRAGMENT, sampler: { type: 'comparison' } });
            if (i % 5 == 0) entries.push({ binding: 3, visibility: GSS.COMPUTE, storageTexture: { access: 'write-only', format: 'rgba8unorm', viewDimension: '2d' } });
            layouts.push(device.createBindGroupLayout({ label: 'layout' + i, entries }));
        }
        await checkClean('layouts');
        const pipelineLayouts = layouts.map((layout, i) => device.createPipelineLayout({ label: 'plain' + i, bindGroupLayouts: [layout] }));
        for (let i = 0; i < 50; ++i)
            device.createShaderModule({ label: 'module' + i, code: `@compute @workgroup_size(${1 + i % 8}) fn main() { var x = ${i}u; x = x + 1u; }` });
        ms += now() - start;
        await checkClean('modules');

        // Compute pipelines with an automatic layout, which take their group's layout back from the pipeline.
        const out = device.createBuffer({ size: 2048, usage: GBU.STORAGE | GBU.COPY_SRC | GBU.COPY_DST });
        queue.writeBuffer(out, 0, new Uint32Array(512));
        start = now();
        const pipelines = [];
        for (let j = 0; j < 50; ++j)
            pipelines.push(device.createComputePipeline({ label: 'auto' + j, layout: 'auto', compute: { module: computeModule, entryPoint: 'main', constants: { k: j + 1, base: j * 4 } } }));
        const asyncPipelines = [];
        for (let j = 50; j < 70; ++j)
            asyncPipelines.push(device.createComputePipelineAsync({ label: 'async' + j, layout: 'auto', compute: { module: computeModule, entryPoint: 'main', constants: { k: j + 1, base: 200 + (j - 50) * 4 } } }));
        const renderAsync = [];
        for (let j = 0; j < 20; ++j)
            renderAsync.push(device.createRenderPipelineAsync({ label: 'renderAsync' + j, layout: 'auto', vertex: { module: bundleModule, entryPoint: 'vs' }, fragment: { module: bundleModule, entryPoint: 'fs', targets: [{ format: 'rgba8unorm', blend: additive }] }, primitive: { cullMode: j % 2 ? 'back' : 'none' } }));
        const allPipelines = pipelines.concat(await Promise.all(asyncPipelines));
        const renderPipelines = await Promise.all(renderAsync);
        ms += now() - start;
        await checkClean('pipelines');
        const encoder = device.createCommandEncoder();
        const pass = encoder.beginComputePass();
        allPipelines.forEach(pipeline => {
            pass.setPipeline(pipeline);
            pass.setBindGroup(0, device.createBindGroup({ layout: pipeline.getBindGroupLayout(0), entries: [{ binding: 0, resource: { buffer: out } }] }));
            pass.dispatchWorkgroups(4);
        });
        pass.end();
        queue.submit([encoder.finish()]);
        await checkClean('pipeline dispatch');
        await hashBuffer(hash, out, 2048);
        hash.str(renderPipelines.map(pipeline => pipeline.label).join(','));

        // Render bundles of two draws each, executed 100 at a time into a 32x32 target, with an occlusion query round them.
        const target = device.createTexture({ size: [32, 32], format: 'rgba8unorm', usage: GTU.RENDER_ATTACHMENT | GTU.COPY_SRC });
        const querySet = device.createQuerySet({ type: 'occlusion', count: 1 });
        const resolved = device.createBuffer({ size: 8, usage: GBU.QUERY_RESOLVE | GBU.COPY_SRC });
        start = now();
        const bundles = [];
        for (let b = 0; b < 100; ++b) {
            const bundleEncoder = device.createRenderBundleEncoder({ label: 'bundle' + b, colorFormats: ['rgba8unorm'] });
            bundleEncoder.setPipeline(renderPipelines[0]);
            bundleEncoder.draw(3);
            bundleEncoder.pushDebugGroup('second');
            bundleEncoder.draw(3);
            bundleEncoder.popDebugGroup();
            bundles.push(bundleEncoder.finish());
        }
        ms += now() - start;
        const bundleCommands = device.createCommandEncoder();
        const bundlePass = bundleCommands.beginRenderPass({ colorAttachments: [{ view: target.createView(), loadOp: 'clear', storeOp: 'store', clearValue: { r: 0, g: 0, b: 0, a: 0 } }], occlusionQuerySet: querySet });
        bundlePass.beginOcclusionQuery(0);
        bundlePass.executeBundles(bundles);
        bundlePass.endOcclusionQuery();
        bundlePass.end();
        bundleCommands.resolveQuerySet(querySet, 0, 1, resolved, 0);
        queue.submit([bundleCommands.finish()]);
        await checkClean('bundles');
        await hashTexture(hash, target, 32, 32, 4);
        const resolvedWords = new Uint32Array(8 / 4);
        {
            const staging = device.createBuffer({ size: 8, usage: GBU.MAP_READ | GBU.COPY_DST });
            const copy = device.createCommandEncoder();
            copy.copyBufferToBuffer(resolved, 0, staging, 0, 8);
            queue.submit([copy.finish()]);
            await staging.mapAsync(GPUMapMode.READ);
            resolvedWords.set(new Uint32Array(staging.getMappedRange()));
            staging.unmap();
        }
        hash.str(resolvedWords[0] > 0 ? 'samples' : 'none');

        // The first eight textures, each of a different format, written and read back.
        const next = rng(0x7e57);
        for (let i = 0; i < 8; ++i) {
            const [, bytesPerPixel] = formats[i];
            const data = new Uint8Array(16 * 16 * bytesPerPixel).map(() => next());
            queue.writeTexture({ texture: textures[i] }, data, { offset: 0, bytesPerRow: 16 * bytesPerPixel, rowsPerImage: 16 }, [16, 16]);
            await hashTexture(hash, textures[i], 16, 16, bytesPerPixel);
        }
        // Writes through the buffers, read back.
        for (let i = 0; i < 4; ++i) {
            const data = new Uint8Array(64).map(() => next());
            queue.writeBuffer(buffers[i * 4], 0, data);
            await hashBuffer(hash, buffers[i * 4], 64);
        }
        hash.str(buffers.length + ',' + textures.length + ',' + views.length + ',' + samplers.length + ',' + pipelineLayouts.length);
        await checkClean();
        return result(ms, (300 + 200 + 50 * 4 + 120) * 32, hash);
    }
};

// ---- BufferMapping: mappedAtCreation, mapAsync for write and read over ranges, getMappedRange, unmap ----
let mappingState = null;
shapes.BufferMapping = {
    async setup() {
        await ensureDevice();
        const source = new Uint8Array(65536);
        const next = rng(0x3a9);
        for (let i = 0; i < source.length; ++i) source[i] = next();
        // A MAP_READ buffer takes no usage besides COPY_DST, so it is filled with writeBuffer.
        const mapped = device.createBuffer({ size: 65536, usage: GBU.MAP_READ | GBU.COPY_DST });
        queue.writeBuffer(mapped, 0, source);
        mappingState = { source: mapped, destination: device.createBuffer({ size: 65536, usage: GBU.COPY_DST | GBU.COPY_SRC }) };
    },
    async run() {
        const { source, destination } = mappingState;
        const hash = new Hash();
        const start = now();
        // Created mapped: one range, written, unmapped, and copied on.
        const created = device.createBuffer({ size: 4096, usage: GBU.COPY_SRC, mappedAtCreation: true });
        {
            const range = new Uint32Array(created.getMappedRange());
            for (let i = 0; i < range.length; ++i) range[i] = Math.imul(i, 2654435761);
            created.unmap();
            const encoder = device.createCommandEncoder();
            encoder.copyBufferToBuffer(created, 0, destination, 0, 4096);
            queue.submit([encoder.finish()]);
        }
        // 100 write mappings of 256 bytes, each with two ranges, copied into the destination.
        for (let i = 0; i < 100; ++i) {
            const staging = device.createBuffer({ size: 256, usage: GBU.MAP_WRITE | GBU.COPY_SRC });
            await staging.mapAsync(GPUMapMode.WRITE, 0, 256);
            const low = new Uint8Array(staging.getMappedRange(0, 128));
            const high = new Uint8Array(staging.getMappedRange(128, 128));
            for (let k = 0; k < 128; ++k) { low[k] = i + k; high[k] = i * 3 + k * 5; }
            staging.unmap();
            const encoder = device.createCommandEncoder();
            encoder.copyBufferToBuffer(staging, 0, destination, 4096 + i * 256, 256);
            queue.submit([encoder.finish()]);
            staging.destroy();
        }
        // 100 read mappings of different ranges of one buffer, kept open at different offsets, hashed while mapped.
        for (let i = 0; i < 100; ++i) {
            const offset = (i * 8) % 4096;
            const size = 8 + (i % 13) * 8;
            await source.mapAsync(GPUMapMode.READ, offset, size);
            const range = new Uint8Array(source.getMappedRange(offset, size));
            hash.bytes(range);
            // Ranges of one mapping may not overlap, so there is no second getMappedRange over this one.
            source.unmap();
            hash.num(range.length);
        }
        // 1,024 disjoint ranges of one mapping, so that GPUBuffer::m_arrayBuffers grows well past a handful, then 2,048
        // more after an unmap and a remap (the list is cleared on unmap).
        for (let round = 0; round < 2; ++round) {
            await source.mapAsync(GPUMapMode.READ, 0, 16384);
            const count = round ? 2048 : 1024;
            const size = round ? 8 : 16;
            for (let r = 0; r < count; ++r) {
                const range = new Uint8Array(source.getMappedRange(r * size, size));
                hash.num(range[0] + range[size - 1] * 256);
            }
            source.unmap();
        }
        const ms = now() - start;
        await queue.onSubmittedWorkDone();
        await hashBuffer(hash, destination, 4096 + 100 * 256);
        await checkClean();
        return result(ms, 4096 + 100 * 256 + 100 * 8 * 7, hash);
    }
};

// ---- ValidationErrors: invalid descriptors and arguments; the checksum is the text of every error, message and exception ----
let errorState = null;
shapes.ValidationErrors = {
    async setup() {
        await ensureDevice();
        const module = device.createShaderModule({ code: '@compute @workgroup_size(1) fn main() { }' });
        errorState = { module };
    },
    async run() {
        const { module } = errorState;
        const hash = new Hash();
        const start = now();
        // Runs `body` inside a validation error scope and records what it threw and what the scope caught.
        const scoped = async (name, body) => {
            device.pushErrorScope('validation');
            let outcome;
            try { outcome = 'ok:' + await body(); } catch (e) { outcome = e.name + ':' + e.message; }
            let caught;
            try { const error = await device.popErrorScope(); caught = error ? error.constructor.name + ':' + error.message : 'none'; } catch (e) { caught = e.name + ':' + e.message; }
            hash.str(name + '|' + outcome + '|' + caught);
            if (uncaptured.length)
                throw new Error('uncaptured validation error after ' + name + ': ' + uncaptured[0]);
        };
        // A MAP_READ buffer takes no usage besides COPY_DST.
        const good = device.createBuffer({ size: 64, usage: GBU.COPY_DST | GBU.MAP_READ });
        const copySource = device.createBuffer({ size: 64, usage: GBU.COPY_DST | GBU.COPY_SRC });
        const other = device.createBuffer({ size: 64, usage: GBU.COPY_DST | GBU.COPY_SRC });
        const uniform = device.createBuffer({ size: 64, usage: GBU.UNIFORM });
        const texture = device.createTexture({ size: [4, 4], format: 'rgba8unorm', usage: GTU.COPY_DST | GTU.TEXTURE_BINDING });

        await scoped('buffer usage conflict', () => device.createBuffer({ size: 16, usage: GBU.MAP_READ | GBU.UNIFORM }).size);
        await scoped('buffer mapped size', () => device.createBuffer({ size: 6, usage: GBU.COPY_SRC, mappedAtCreation: true }).size);
        await scoped('buffer no usage', () => device.createBuffer({ size: 16, usage: 0 }).size);
        await scoped('texture zero width', () => device.createTexture({ size: [0, 4], format: 'rgba8unorm', usage: GTU.TEXTURE_BINDING }).width);
        await scoped('texture bad format', () => device.createTexture({ size: [4, 4], format: 'bogus', usage: GTU.TEXTURE_BINDING }).width);
        await scoped('texture too many mips', () => device.createTexture({ size: [4, 4], mipLevelCount: 9, format: 'rgba8unorm', usage: GTU.TEXTURE_BINDING }).width);
        await scoped('texture bad sample count', () => device.createTexture({ size: [4, 4], sampleCount: 3, format: 'rgba8unorm', usage: GTU.RENDER_ATTACHMENT }).width);
        await scoped('texture feature format', () => device.createTexture({ size: [4, 4], format: 'bc1-rgba-unorm', usage: GTU.TEXTURE_BINDING }).width);
        await scoped('view bad range', () => texture.createView({ baseMipLevel: 4 }).label);
        await scoped('sampler lod clamp', () => device.createSampler({ lodMinClamp: 5, lodMaxClamp: 1 }).label);
        await scoped('sampler anisotropy', () => device.createSampler({ maxAnisotropy: 4, magFilter: 'nearest' }).label);
        await scoped('query set feature', () => device.createQuerySet({ type: 'timestamp', count: 1 }).count);
        await scoped('query set count', () => device.createQuerySet({ type: 'occlusion', count: 5000 }).count);
        await scoped('layout duplicate binding', () => device.createBindGroupLayout({ entries: [{ binding: 0, visibility: GSS.COMPUTE, buffer: { } }, { binding: 0, visibility: GSS.COMPUTE, buffer: { } }] }).label);
        await scoped('layout two kinds', () => device.createBindGroupLayout({ entries: [{ binding: 0, visibility: GSS.COMPUTE, buffer: { }, sampler: { } }] }).label);
        await scoped('layout visibility', () => device.createBindGroupLayout({ entries: [{ binding: 0, visibility: GSS.VERTEX, buffer: { type: 'storage' } }] }).label);
        const layout = device.createBindGroupLayout({ entries: [{ binding: 0, visibility: GSS.COMPUTE, buffer: { type: 'uniform' } }] });
        await scoped('bind group wrong resource', () => device.createBindGroup({ layout, entries: [{ binding: 0, resource: device.createSampler() }] }).label);
        await scoped('bind group usage', () => device.createBindGroup({ layout, entries: [{ binding: 0, resource: { buffer: other } }] }).label);
        await scoped('bind group missing entry', () => device.createBindGroup({ layout, entries: [] }).label);
        await scoped('bind group size', () => device.createBindGroup({ layout, entries: [{ binding: 0, resource: { buffer: uniform, offset: 32, size: 64 } }] }).label);
        await scoped('pipeline layout limit', () => device.createPipelineLayout({ bindGroupLayouts: new Array(40).fill(layout) }).label);
        await scoped('module syntax', async () => {
            const bad = device.createShaderModule({ code: 'fn main( { let x = ; }' });
            const info = await bad.getCompilationInfo();
            return info.messages.map(m => [m.type, m.message, m.lineNum, m.linePos, m.offset, m.length].join(',')).join(';');
        });
        await scoped('module type error', async () => {
            const bad = device.createShaderModule({ code: '@compute @workgroup_size(1) fn main() { var x: u32 = 1.5; }' });
            const info = await bad.getCompilationInfo();
            return info.messages.map(m => [m.type, m.message, m.lineNum, m.linePos].join(',')).join(';');
        });
        await scoped('compute entry point', () => device.createComputePipeline({ layout: 'auto', compute: { module, entryPoint: 'nope' } }).label);
        await scoped('compute constant', () => device.createComputePipeline({ layout: 'auto', compute: { module, entryPoint: 'main', constants: { nothing: 1 } } }).label);
        await scoped('render no targets', () => device.createRenderPipeline({ layout: 'auto', vertex: { module, entryPoint: 'main' } }).label);
        await scoped('render bad vertex stage', () => device.createRenderPipeline({ layout: 'auto', vertex: { module, entryPoint: 'main' }, fragment: { module, entryPoint: 'main', targets: [{ format: 'rgba8unorm' }] } }).label);
        await scoped('render async bad', async () => (await device.createRenderPipelineAsync({ layout: 'auto', vertex: { module, entryPoint: 'main' }, fragment: { module, entryPoint: 'main', targets: [{ format: 'rgba8unorm' }] } })).label);
        await scoped('compute async bad', async () => (await device.createComputePipelineAsync({ layout: 'auto', compute: { module, entryPoint: 'missing' } })).label);
        await scoped('copy misaligned', () => { const e = device.createCommandEncoder(); e.copyBufferToBuffer(copySource, 3, other, 0, 8); queue.submit([e.finish()]); return 'submitted'; });
        await scoped('copy out of range', () => { const e = device.createCommandEncoder(); e.copyBufferToBuffer(copySource, 0, other, 0, 128); return e.finish().label; });
        await scoped('copy texture to buffer', () => { const e = device.createCommandEncoder(); e.copyTextureToBuffer({ texture }, { buffer: other, bytesPerRow: 16 }, [4, 4]); return e.finish().label; });
        await scoped('pass already ended', () => { const e = device.createCommandEncoder(); const p = e.beginComputePass(); p.end(); p.setPipeline(device.createComputePipeline({ layout: 'auto', compute: { module, entryPoint: 'main' } })); return e.finish().label; });
        await scoped('encoder finished twice', () => { const e = device.createCommandEncoder(); e.finish(); return e.finish().label; });
        await scoped('draw without pipeline', () => { const e = device.createCommandEncoder(); const p = e.beginRenderPass({ colorAttachments: [{ view: texture.createView(), loadOp: 'clear', storeOp: 'store' }] }); p.draw(3); p.end(); return e.finish().label; });
        await scoped('submit twice', () => { const e = device.createCommandEncoder(); const c = e.finish(); queue.submit([c]); queue.submit([c]); return 'ok'; });
        await scoped('write buffer misaligned', () => queue.writeBuffer(good, 3, new Uint8Array(8)));
        await scoped('write buffer odd size', () => queue.writeBuffer(good, 0, new Uint8Array(7)));
        await scoped('write buffer past end', () => queue.writeBuffer(good, 60, new Uint8Array(16)));
        await scoped('write buffer data offset', () => queue.writeBuffer(good, 0, new Uint8Array(16), 17));
        await scoped('write buffer data size', () => queue.writeBuffer(good, 0, new Uint8Array(16), 8, 16));
        await scoped('write buffer element size', () => queue.writeBuffer(good, 0, new Uint32Array(4), 2, 3));
        await scoped('write buffer huge offsets', () => queue.writeBuffer(good, Number.MAX_SAFE_INTEGER - 3, new Uint8Array(4), Number.MAX_SAFE_INTEGER - 1, 1));
        await scoped('write buffer huge float64', () => queue.writeBuffer(good, 0, new Float64Array(2), Number.MAX_SAFE_INTEGER, 1));
        await scoped('write texture short', () => queue.writeTexture({ texture }, new Uint8Array(10), { bytesPerRow: 16 }, [4, 4]));
        await scoped('write texture row', () => queue.writeTexture({ texture }, new Uint8Array(64), { bytesPerRow: 8 }, [4, 4]));
        await scoped('write texture huge offset', () => queue.writeTexture({ texture }, new Uint8Array(64), { offset: Number.MAX_SAFE_INTEGER, bytesPerRow: 16 }, [4, 4]));
        await scoped('write texture rows', () => queue.writeTexture({ texture }, new Uint8Array(64), { bytesPerRow: 16, rowsPerImage: 2 }, [4, 4, 2]));
        await scoped('write texture bad usage', () => queue.writeTexture({ texture: device.createTexture({ size: [4, 4], format: 'rgba8unorm', usage: GTU.TEXTURE_BINDING }) }, new Uint8Array(64), { bytesPerRow: 16 }, [4, 4]));
        await scoped('external image bad size', () => queue.copyExternalImageToTexture({ source: new ImageData(4, 4) }, { texture }, [8, 8]));
        await scoped('external image bad usage', () => queue.copyExternalImageToTexture({ source: new ImageData(4, 4) }, { texture }, [4, 4]));
        await scoped('error scopes nested', async () => {
            device.pushErrorScope('out-of-memory');
            device.pushErrorScope('internal');
            device.createBuffer({ size: 16, usage: 0 });
            const a = await device.popErrorScope();
            const b = await device.popErrorScope();
            return [a, b].map(e => e ? e.message : 'none').join('/');
        });

        // The mapping state machine.
        await scoped('map not a map buffer', async () => { await other.mapAsync(GPUMapMode.READ); return 'mapped'; });
        await scoped('map misaligned', async () => { await good.mapAsync(GPUMapMode.READ, 3, 8); return 'mapped'; });
        await scoped('map past end', async () => { await good.mapAsync(GPUMapMode.READ, 0, 128); return 'mapped'; });
        await scoped('map bad mode', async () => { await good.mapAsync(0); return 'mapped'; });
        await scoped('mapped range unmapped', () => good.getMappedRange().byteLength);
        await scoped('map ok twice', async () => {
            const first = good.mapAsync(GPUMapMode.READ);
            let second;
            try { await good.mapAsync(GPUMapMode.READ); second = 'mapped'; } catch (e) { second = e.name + ':' + e.message; }
            await first;
            return second;
        });
        await scoped('mapped ranges', () => {
            const results = [];
            const range = (offset, size) => { try { return good.getMappedRange(offset, size).byteLength; } catch (e) { return e.name; } };
            results.push(range(), range(0, 16), range(8, 16), range(16, 16), range(3, 8), range(0, 6), range(60, 8), range(64, 0), range(0, 0));
            const whole = good.getMappedRange(32, 32);
            good.unmap();
            results.push(whole.byteLength);
            return results.join(',');
        });
        await scoped('unmap during map', async () => {
            const pending = good.mapAsync(GPUMapMode.READ);
            good.unmap();
            try { await pending; return 'mapped'; } catch (e) { return e.name + ':' + e.message; }
        });
        await scoped('destroy during map', async () => {
            const victim = device.createBuffer({ size: 16, usage: GBU.MAP_READ });
            const pending = victim.mapAsync(GPUMapMode.READ);
            victim.destroy();
            try { await pending; return 'mapped'; } catch (e) { return e.name + ':' + e.message; }
        });
        await scoped('mapped at creation ranges', () => {
            const created = device.createBuffer({ size: 32, usage: GBU.COPY_SRC, mappedAtCreation: true });
            const a = created.getMappedRange(0, 16);
            let overlap;
            try { created.getMappedRange(8, 16); overlap = 'ok'; } catch (e) { overlap = e.name; }
            created.unmap();
            return [a.byteLength, overlap, created.mapState].join(',');
        });
        await scoped('use mapped buffer', async () => {
            await good.mapAsync(GPUMapMode.READ);
            try { queue.writeBuffer(good, 0, new Uint8Array(4)); } catch (e) { hash.str(e.name); }
            const e = device.createCommandEncoder();
            e.copyBufferToBuffer(good, 0, other, 0, 4);
            queue.submit([e.finish()]);
            good.unmap();
            return good.mapState;
        });
        await scoped('destroyed buffer', async () => {
            const victim = device.createBuffer({ size: 16, usage: GBU.COPY_DST });
            victim.destroy();
            queue.writeBuffer(victim, 0, new Uint8Array(4));
            return victim.size;
        });
        await scoped('destroyed texture', () => { const t = device.createTexture({ size: [4, 4], format: 'rgba8unorm', usage: GTU.TEXTURE_BINDING }); t.destroy(); return t.createView().label; });
        await scoped('pop without push', async () => { await device.popErrorScope(); return 'popped'; });

        // The adapter and the device.
        const trial = async (name, options) => {
            const a = await navigator.gpu.requestAdapter();
            try { const d = await a.requestDevice(options); d.destroy(); hash.str(name + '|ok'); } catch (e) { hash.str(name + '|' + e.name + ':' + e.message); }
        };
        await trial('unknown feature', { requiredFeatures: ['no-such-feature'] });
        await trial('unknown limit', { requiredLimits: { noSuchLimit: 1 } });
        await trial('limit too big', { requiredLimits: { maxBindGroups: 1000 } });
        await trial('limit too small', { requiredLimits: { maxBindGroups: 1 } });
        await trial('limit alignment', { requiredLimits: { minUniformBufferOffsetAlignment: 512 } });
        await trial('limit not a power of two', { requiredLimits: { minStorageBufferOffsetAlignment: 300 } });
        await trial('limit undefined', { requiredLimits: { maxBindGroups: undefined } });
        const ms = now() - start;
        await checkClean();
        return result(ms, 100 * 32, hash);
    }
};

// ======== The benchmark's shapes: one generator each, the table of the island's benchmark section. ========

const tileTriangles = grid => {
    const vertices = new Float32Array(grid * grid * 6);
    for (let t = 0; t < grid * grid; ++t) {
        const x = -1 + 2 * (t % grid) / grid, y = -1 + 2 * Math.floor(t / grid) / grid, s = 1.6 / grid;
        vertices.set([x, y, x + s, y, x, y + s], t * 6);
    }
    return vertices;
};

// ---- DrawCallEncoding: one render pass of 10,000 x (setBindGroup with a dynamic offset cycling over 4 values, setVertexBuffer, draw(3)) ----
let pDraw = null;
shapes.DrawCallEncoding = {
    async setup() {
        await ensureDevice();
        const module = device.createShaderModule({ code: `
            @group(0) @binding(0) var<uniform> color: vec4f;
            @vertex fn vs(@location(0) p: vec2f) -> @builtin(position) vec4f { return vec4f(p, 0.0, 1.0); }
            @fragment fn fs() -> @location(0) vec4f { return color; }` });
        const layout = device.createBindGroupLayout({ entries: [{ binding: 0, visibility: GSS.FRAGMENT, buffer: { type: 'uniform', hasDynamicOffset: true, minBindingSize: 16 } }] });
        const colors = new Float32Array(4 * 64);
        for (let slot = 0; slot < 4; ++slot) { colors[slot * 64 + slot % 3] = 1 / 255; colors[slot * 64 + 3] = 1 / 255; }
        const colorBuffer = makeBuffer(GBU.UNIFORM, colors, 'colors');
        pDraw = {
            pipeline: device.createRenderPipeline({
                layout: device.createPipelineLayout({ bindGroupLayouts: [layout] }),
                vertex: { module, entryPoint: 'vs', buffers: [{ arrayStride: 8, attributes: [{ shaderLocation: 0, offset: 0, format: 'float32x2' }] }] },
                fragment: { module, entryPoint: 'fs', targets: [{ format: 'rgba8unorm', blend: additive }] }
            }),
            target: device.createTexture({ size: [256, 256], format: 'rgba8unorm', usage: GTU.RENDER_ATTACHMENT | GTU.COPY_SRC }),
            bindGroup: device.createBindGroup({ layout, entries: [{ binding: 0, resource: { buffer: colorBuffer, size: 16 } }] }),
            vertexBuffer: makeBuffer(GBU.VERTEX, tileTriangles(8), 'tiles'),
            offsets: [[0], [256], [512], [768]]
        };
    },
    async run() {
        const { pipeline, target, bindGroup, vertexBuffer, offsets } = pDraw;
        const start = now();
        const encoder = device.createCommandEncoder();
        const pass = encoder.beginRenderPass({ colorAttachments: [{ view: target.createView(), loadOp: 'clear', storeOp: 'store', clearValue: { r: 0, g: 0, b: 0, a: 0 } }] });
        pass.setPipeline(pipeline);
        for (let i = 0; i < 10000; ++i) {
            pass.setBindGroup(0, bindGroup, offsets[i & 3]);
            pass.setVertexBuffer(0, vertexBuffer);
            pass.draw(3, 1, (i & 63) * 3, 0);
        }
        pass.end();
        queue.submit([encoder.finish()]);
        const ms = now() - start;
        await queue.onSubmittedWorkDone();
        const hash = new Hash();
        await hashTexture(hash, target, 256, 256, 4);
        await checkClean();
        return result(ms, 10000 * 32, hash);
    }
};

// ---- ComputeDispatch: one compute pass of 10,000 x (setBindGroup with a dynamic offset, dispatchWorkgroups(1)) ----
let pCompute = null;
shapes.ComputeDispatch = {
    async setup() {
        await ensureDevice();
        const module = device.createShaderModule({ code: `
            struct Params { base: u32, mul: u32, pad0: u32, pad1: u32 }
            @group(0) @binding(0) var<storage, read_write> data: array<u32, 1024>;
            @group(0) @binding(1) var<uniform> params: Params;
            @compute @workgroup_size(64) fn main(@builtin(local_invocation_index) i: u32) {
                let k = (params.base + i) % 1024u;
                data[k] = data[k] * params.mul + k + 1u;
            }` });
        const layout = device.createBindGroupLayout({ entries: [
            { binding: 0, visibility: GSS.COMPUTE, buffer: { type: 'storage' } },
            { binding: 1, visibility: GSS.COMPUTE, buffer: { type: 'uniform', hasDynamicOffset: true, minBindingSize: 16 } }] });
        const params = new Uint32Array(8 * 64);
        for (let slot = 0; slot < 8; ++slot) { params[slot * 64] = slot * 128; params[slot * 64 + 1] = 2 * slot + 1; }
        const data = device.createBuffer({ size: 4096, usage: GBU.STORAGE | GBU.COPY_SRC | GBU.COPY_DST });
        const paramsBuffer = makeBuffer(GBU.UNIFORM, params, 'params');
        pCompute = {
            data,
            pipeline: device.createComputePipeline({ layout: device.createPipelineLayout({ bindGroupLayouts: [layout] }), compute: { module, entryPoint: 'main' } }),
            bindGroup: device.createBindGroup({ layout, entries: [{ binding: 0, resource: { buffer: data } }, { binding: 1, resource: { buffer: paramsBuffer, size: 16 } }] }),
            offsets: Array.from({ length: 8 }, (_, slot) => [slot * 256])
        };
    },
    async run() {
        const { data, pipeline, bindGroup, offsets } = pCompute;
        const initial = new Uint32Array(1024);
        for (let k = 0; k < 1024; ++k) initial[k] = Math.imul(k, 2654435761);
        queue.writeBuffer(data, 0, initial);
        const start = now();
        const encoder = device.createCommandEncoder();
        const pass = encoder.beginComputePass();
        pass.setPipeline(pipeline);
        for (let i = 0; i < 10000; ++i) {
            pass.setBindGroup(0, bindGroup, offsets[i & 7]);
            pass.dispatchWorkgroups(1);
        }
        pass.end();
        queue.submit([encoder.finish()]);
        const ms = now() - start;
        await queue.onSubmittedWorkDone();
        const hash = new Hash();
        await hashBuffer(hash, data, 4096);
        await checkClean();
        return result(ms, 10000 * 32, hash);
    }
};

// ---- WriteBufferSmall: 10,000 queue.writeBuffer(buf, (i*64) % 65536, data64) from a Uint8Array ----
let pWrite = null;
shapes.WriteBufferSmall = {
    async setup() {
        await ensureDevice();
        pWrite = { data: new Uint8Array(64).map((_, i) => i * 3 + 1), buffer: device.createBuffer({ size: 65536, usage: GBU.COPY_DST | GBU.COPY_SRC }) };
    },
    async run() {
        const { data, buffer } = pWrite;
        queue.writeBuffer(buffer, 0, new Uint8Array(65536));
        const start = now();
        for (let i = 0; i < 10000; ++i) {
            data[0] = i & 255;
            data[1] = (i >> 8) & 255;
            queue.writeBuffer(buffer, (i * 64) % 65536, data);
        }
        const ms = now() - start;
        await queue.onSubmittedWorkDone();
        const hash = new Hash();
        await hashBuffer(hash, buffer, 65536);
        await checkClean();
        return result(ms, 10000 * 64, hash);
    }
};

// ---- CreateBindGroups: 2,000 createBindGroup of 8 entries (4 buffers, 2 textures, 1 sampler, 1 storage texture) ----
let pGroups = null;
shapes.CreateBindGroups = {
    async setup() {
        await ensureDevice();
        const layout = device.createBindGroupLayout({ entries: [
            { binding: 0, visibility: GSS.COMPUTE, buffer: { type: 'uniform' } },
            { binding: 1, visibility: GSS.COMPUTE, buffer: { type: 'uniform' } },
            { binding: 2, visibility: GSS.COMPUTE, buffer: { type: 'read-only-storage' } },
            { binding: 3, visibility: GSS.COMPUTE, buffer: { type: 'storage' } },
            { binding: 4, visibility: GSS.COMPUTE, texture: { sampleType: 'float', viewDimension: '2d' } },
            { binding: 5, visibility: GSS.COMPUTE, texture: { sampleType: 'float', viewDimension: '2d' } },
            { binding: 6, visibility: GSS.COMPUTE, sampler: { type: 'filtering' } },
            { binding: 7, visibility: GSS.COMPUTE, storageTexture: { access: 'write-only', format: 'rgba8unorm', viewDimension: '2d' } }
        ] });
        const module = device.createShaderModule({ code: `
            @group(0) @binding(0) var<uniform> u0: vec4u;
            @group(0) @binding(1) var<uniform> u1: vec4u;
            @group(0) @binding(2) var<storage, read> ro: array<u32, 64>;
            @group(0) @binding(3) var<storage, read_write> rw: array<u32, 64>;
            @group(0) @binding(4) var t0: texture_2d<f32>;
            @group(0) @binding(5) var t1: texture_2d<f32>;
            @group(0) @binding(6) var s: sampler;
            @group(0) @binding(7) var st: texture_storage_2d<rgba8unorm, write>;
            @compute @workgroup_size(1) fn main() {
                let a = textureLoad(t0, vec2i(1, 1), 0);
                let b = textureSampleLevel(t1, s, vec2f(0.375, 0.625), 0.0);
                rw[0] = u0.x + u1.y + ro[1] + u32(a.r * 255.0 + 0.5) + u32(b.g * 255.0 + 0.5);
                textureStore(st, vec2i(1, 1), vec4f(a.r, b.g, 0.0, 1.0));
            }` });
        const words = new Uint32Array(1024);
        const next = rng(0xb1d);
        for (let i = 0; i < words.length; ++i) words[i] = next();
        const views = [0, 1].map(n => {
            const texture = device.createTexture({ size: [4, 4], format: 'rgba8unorm', usage: GTU.TEXTURE_BINDING | GTU.COPY_DST });
            queue.writeTexture({ texture }, new Uint8Array(64).map((_, i) => (i * (n + 3) + 5 * n) & 255), { bytesPerRow: 16 }, [4, 4]);
            return texture.createView();
        });
        pGroups = {
            layout, views,
            pipeline: device.createComputePipeline({ layout: device.createPipelineLayout({ bindGroupLayouts: [layout] }), compute: { module, entryPoint: 'main' } }),
            uniform: makeBuffer(GBU.UNIFORM, words, 'uniform'),
            readOnly: makeBuffer(GBU.STORAGE, words, 'readOnly'),
            readWrite: device.createBuffer({ size: 1024, usage: GBU.STORAGE | GBU.COPY_SRC | GBU.COPY_DST }),
            sampler: device.createSampler({}),
            storageTexture: device.createTexture({ size: [4, 4], format: 'rgba8unorm', usage: GTU.STORAGE_BINDING | GTU.COPY_SRC })
        };
    },
    async run() {
        const { layout, views, pipeline, uniform, readOnly, readWrite, sampler, storageTexture } = pGroups;
        queue.writeBuffer(readWrite, 0, new Uint32Array(256));
        const storageView = storageTexture.createView();
        const groups = [];
        const start = now();
        for (let i = 0; i < 2000; ++i) {
            groups.push(device.createBindGroup({ layout, entries: [
                { binding: 0, resource: { buffer: uniform, offset: (i % 16) * 256, size: 16 } },
                { binding: 1, resource: { buffer: uniform, offset: (i % 8) * 256, size: 16 } },
                { binding: 2, resource: { buffer: readOnly, offset: (i % 4) * 256, size: 256 } },
                { binding: 3, resource: { buffer: readWrite, offset: (i % 4) * 256, size: 256 } },
                { binding: 4, resource: views[i & 1] },
                { binding: 5, resource: views[(i >> 1) & 1] },
                { binding: 6, resource: sampler },
                { binding: 7, resource: storageView }
            ] }));
        }
        const ms = now() - start;
        // The last group is used: the GPU reads and writes through what the creation sent.
        const encoder = device.createCommandEncoder();
        const pass = encoder.beginComputePass();
        pass.setPipeline(pipeline);
        pass.setBindGroup(0, groups[groups.length - 1]);
        pass.dispatchWorkgroups(1);
        pass.end();
        queue.submit([encoder.finish()]);
        const hash = new Hash();
        hash.num(groups.length);
        await hashBuffer(hash, readWrite, 1024);
        await hashTexture(hash, storageTexture, 4, 4, 4);
        await checkClean();
        return result(ms, 2000 * 8 * 32, hash);
    }
};

// ---- CreatePipelines: 200 createRenderPipeline: 4 vertex buffers x 4 attributes, 2 blended colour targets, depth and stencil ----
let pPipelines = null;
shapes.CreatePipelines = {
    async setup() {
        await ensureDevice();
        const module = device.createShaderModule({ code: `
            struct VOut { @builtin(position) pos: vec4f, @location(0) t: vec2f }
            struct FOut { @location(0) a: vec4f, @location(1) b: vec4f }
            @vertex fn vs(@location(0) p: vec2f, @location(4) t: vec2f) -> VOut { var o: VOut; o.pos = vec4f(p, 0.0, 1.0); o.t = t; return o; }
            @fragment fn fs(in: VOut) -> FOut { var o: FOut; o.a = vec4f(in.t, 0.0, 1.0); o.b = vec4f(0.0, in.t, 1.0); return o; }` });
        const blends = [additive,
            { color: { srcFactor: 'src-alpha', dstFactor: 'one-minus-src-alpha', operation: 'add' }, alpha: { srcFactor: 'one', dstFactor: 'zero', operation: 'add' } },
            { color: { srcFactor: 'one', dstFactor: 'one', operation: 'max' }, alpha: { srcFactor: 'one', dstFactor: 'one', operation: 'max' } }];
        const formats = ['float32x2', 'float32x2', 'unorm8x4', 'float32'], offsets = [0, 8, 16, 20];
        const descriptors = [];
        for (let i = 0; i < 200; ++i) {
            const stride = 32 + (i % 5) * 8;
            const buffers = [0, 1, 2, 3].map(b => ({
                arrayStride: stride,
                stepMode: (b == 0 || (b == 2 && i % 2)) ? 'vertex' : 'instance',
                attributes: formats.map((format, a) => ({ shaderLocation: b * 4 + a, offset: offsets[a], format }))
            }));
            descriptors.push({
                label: 'pipeline' + i,
                layout: 'auto',
                vertex: { module, entryPoint: 'vs', buffers },
                fragment: { module, entryPoint: 'fs', targets: [
                    { format: 'rgba8unorm', blend: blends[i % 3], writeMask: GPUColorWrite.ALL },
                    { format: 'rgba8unorm', blend: blends[(i + 1) % 3], writeMask: i % 5 == 4 ? GPUColorWrite.RED | GPUColorWrite.GREEN : GPUColorWrite.ALL }] },
                primitive: { topology: 'triangle-list', cullMode: i == 199 ? 'none' : ['none', 'back', 'front'][i % 3], frontFace: i % 4 < 2 ? 'ccw' : 'cw' },
                depthStencil: { format: 'depth24plus-stencil8', depthWriteEnabled: i % 2 == 0, depthCompare: ['always', 'less', 'greater-equal'][i % 3],
                    stencilFront: { compare: 'always', failOp: 'keep', depthFailOp: 'keep', passOp: 'increment-clamp' },
                    stencilBack: { compare: 'always', failOp: 'keep', depthFailOp: 'keep', passOp: 'decrement-clamp' },
                    depthBias: i % 5, depthBiasSlopeScale: 1.0 }
            });
        }
        // The data for the last pipeline's draw: a triangle in buffer 0, one instance's tint in buffer 1.
        const strideWords = (32 + (199 % 5) * 8) / 4;
        const first = new Float32Array(256 / 4), second = new Float32Array(256 / 4);
        [-0.8, -0.8, 0.8, -0.8, -0.8, 0.8].forEach((value, n) => { first[Math.floor(n / 2) * strideWords + n % 2] = value; });
        second[0] = 0.5; second[1] = 0.25;
        const texture = (format, usage) => device.createTexture({ size: [32, 32], format, usage });
        pPipelines = {
            descriptors,
            vertexBuffers: [makeBuffer(GBU.VERTEX, first, 'first'), makeBuffer(GBU.VERTEX, second, 'second'), makeBuffer(GBU.VERTEX, new Float32Array(64), 'third'), makeBuffer(GBU.VERTEX, new Float32Array(64), 'fourth')],
            targets: [texture('rgba8unorm', GTU.RENDER_ATTACHMENT | GTU.COPY_SRC), texture('rgba8unorm', GTU.RENDER_ATTACHMENT | GTU.COPY_SRC)],
            depth: texture('depth24plus-stencil8', GTU.RENDER_ATTACHMENT)
        };
    },
    async run() {
        const { descriptors, vertexBuffers, targets, depth } = pPipelines;
        const pipelines = [];
        const start = now();
        for (let i = 0; i < 200; ++i)
            pipelines.push(device.createRenderPipeline(descriptors[i]));
        const ms = now() - start;
        const encoder = device.createCommandEncoder();
        const clearValue = { r: 0, g: 0, b: 0, a: 1 };
        const pass = encoder.beginRenderPass({
            colorAttachments: targets.map(texture => ({ view: texture.createView(), loadOp: 'clear', storeOp: 'store', clearValue })),
            depthStencilAttachment: { view: depth.createView(), depthLoadOp: 'clear', depthStoreOp: 'store', depthClearValue: 1, stencilLoadOp: 'clear', stencilStoreOp: 'store', stencilClearValue: 0 }
        });
        pass.setPipeline(pipelines[199]);
        vertexBuffers.forEach((buffer, slot) => pass.setVertexBuffer(slot, buffer));
        pass.draw(3);
        pass.end();
        queue.submit([encoder.finish()]);
        const hash = new Hash();
        hash.num(pipelines.length);
        for (const target of targets)
            await hashTexture(hash, target, 32, 32, 4);
        await checkClean();
        return result(ms, 200 * 512, hash);
    }
};

// ---- CopyExternalImage: a 1024x1024 ImageData and ImageBitmap into rgba8unorm and rgba16float, premultipliedAlpha and flipY true: 4 copies ----
let pCopy = null;
shapes.CopyExternalImage = {
    async setup() {
        await ensureDevice();
        const imageData = new ImageData(1024, 1024);
        const words = new Uint32Array(imageData.data.buffer);
        const next = rng(0x1ee7);
        for (let i = 0; i < words.length; ++i) {
            const x = i % 1024, y = Math.floor(i / 1024);
            words[i] = ((next() & 0xffffff) | ((((x ^ y) * 3 + (x >> 2)) & 255) << 24)) >>> 0;
        }
        const sources = [imageData, await createImageBitmap(imageData)];
        const destinations = [];
        for (let s = 0; s < 2; ++s)
            for (const format of ['rgba8unorm', 'rgba16float'])
                destinations.push({ source: sources[s], format, texture: device.createTexture({ size: [1024, 1024], format, usage: GTU.COPY_DST | GTU.COPY_SRC | GTU.RENDER_ATTACHMENT }) });
        // Untimed copies until two readbacks agree: an ImageData's upload can lose the race to its copy, seen only on a fresh texture.
        let previous = null, rounds = 0;
        for (;;) {
            ++rounds;
            for (const { source, texture } of destinations)
                queue.copyExternalImageToTexture({ source, flipY: true }, { texture, premultipliedAlpha: true }, [1024, 1024]);
            await queue.onSubmittedWorkDone();
            const hash = new Hash();
            for (const { texture, format } of destinations)
                await hashTexture(hash, texture, 1024, 1024, format == 'rgba8unorm' ? 4 : 8);
            if (hash.hex() == previous) break;
            if (rounds == 8) throw new Error('the copies did not settle in 8 rounds');
            previous = hash.hex();
        }
        pCopy = { destinations };
    },
    async run() {
        const { destinations } = pCopy;
        const start = now();
        for (const { source, texture } of destinations)
            queue.copyExternalImageToTexture({ source, flipY: true }, { texture, premultipliedAlpha: true }, [1024, 1024]);
        const ms = now() - start;
        await queue.onSubmittedWorkDone();
        const hash = new Hash();
        for (const { texture, format } of destinations)
            await hashTexture(hash, texture, 1024, 1024, format == 'rgba8unorm' ? 4 : 8);
        await checkClean();
        return result(ms, 2 * (4 + 8) * 1024 * 1024, hash);
    }
};

// ---- SubmitMany: 1,000 queue.submit of 4 command buffers, each with an empty pass ----
let pSubmit = null;
shapes.SubmitMany = {
    async setup() {
        await ensureDevice();
        pSubmit = { check: makeBuffer(GBU.COPY_SRC, new Uint32Array([1, 2, 3, 4]), 'check') };
    },
    async run() {
        const hash = new Hash();
        let done = 0;
        const waits = [];
        const start = now();
        for (let s = 0; s < 1000; ++s) {
            const buffers = [];
            for (let k = 0; k < 4; ++k) {
                const encoder = device.createCommandEncoder();
                encoder.beginComputePass().end();
                buffers.push(encoder.finish());
            }
            queue.submit(buffers);
            if (s % 100 == 99)
                waits.push(queue.onSubmittedWorkDone().then(() => { ++done; }));
        }
        const ms = now() - start;
        await Promise.all(waits);
        hash.num(done);
        await hashBuffer(hash, pSubmit.check, 16);
        await checkClean();
        return result(ms, 1000 * 4 * 32, hash);
    }
};

// ---- FrameLoop: 300 frames of 200 draws, 4 writeBuffers of 256 bytes, a compute pass of 16 dispatches and 1 submit ----
let frameState = null;
shapes.FrameLoop = {
    async setup() {
        await ensureDevice();
        const sceneModule = device.createShaderModule({ code: `
            struct Frame { time: f32, a: f32, b: f32, c: f32 }
            struct Obj { origin: vec2f, scale: f32, pad: f32, color: vec4f }
            @group(0) @binding(0) var<uniform> frame: Frame;
            @group(1) @binding(0) var<uniform> obj: Obj;
            @vertex fn vs(@location(0) position: vec2f) -> @builtin(position) vec4f {
                return vec4f(obj.origin + position * obj.scale + vec2f(frame.time * 0.0, 0.0), 0.0, 1.0);
            }
            @fragment fn fs() -> @location(0) vec4f { return obj.color; }` });
        const computeModule = device.createShaderModule({ code: `
            struct Frame { time: f32, a: f32, b: f32, c: f32 }
            @group(0) @binding(0) var<uniform> frame: Frame;
            @group(1) @binding(0) var<storage, read_write> particles: array<u32, 256>;
            @compute @workgroup_size(64) fn main(@builtin(global_invocation_id) id: vec3u) {
                for (var n = 0u; n < 4u; n = n + 1u) {
                    let k = id.x * 4u + n;
                    particles[k] = particles[k] * 1664525u + u32(frame.time) + k;
                }
            }` });
        const frameLayout = device.createBindGroupLayout({ entries: [{ binding: 0, visibility: GSS.VERTEX | GSS.FRAGMENT | GSS.COMPUTE, buffer: { type: 'uniform' } }] });
        const objectLayout = device.createBindGroupLayout({ entries: [{ binding: 0, visibility: GSS.VERTEX | GSS.FRAGMENT, buffer: { type: 'uniform', hasDynamicOffset: true, minBindingSize: 32 } }] });
        const particleLayout = device.createBindGroupLayout({ entries: [{ binding: 0, visibility: GSS.COMPUTE, buffer: { type: 'storage' } }] });
        const renderPipeline = device.createRenderPipeline({
            layout: device.createPipelineLayout({ bindGroupLayouts: [frameLayout, objectLayout] }),
            vertex: { module: sceneModule, entryPoint: 'vs', buffers: [{ arrayStride: 8, attributes: [{ shaderLocation: 0, offset: 0, format: 'float32x2' }] }] },
            fragment: { module: sceneModule, entryPoint: 'fs', targets: [{ format: 'rgba8unorm', blend: additive }] }
        });
        const computePipeline = device.createComputePipeline({ layout: device.createPipelineLayout({ bindGroupLayouts: [frameLayout, particleLayout] }), compute: { module: computeModule, entryPoint: 'main' } });
        const frameBuffer = device.createBuffer({ size: 16, usage: GBU.UNIFORM | GBU.COPY_DST });
        const objectBuffer = device.createBuffer({ size: 16 * 256, usage: GBU.UNIFORM | GBU.COPY_DST });
        const particleBuffer = device.createBuffer({ size: 1024, usage: GBU.STORAGE | GBU.COPY_SRC | GBU.COPY_DST });
        frameState = {
            renderPipeline, computePipeline, frameBuffer, objectBuffer, particleBuffer,
            frameGroup: device.createBindGroup({ layout: frameLayout, entries: [{ binding: 0, resource: { buffer: frameBuffer } }] }),
            objectGroup: device.createBindGroup({ layout: objectLayout, entries: [{ binding: 0, resource: { buffer: objectBuffer, size: 32 } }] }),
            particleGroup: device.createBindGroup({ layout: particleLayout, entries: [{ binding: 0, resource: { buffer: particleBuffer } }] }),
            triangle: makeBuffer(GBU.VERTEX, new Float32Array([0, 0, 0.25, 0, 0, 0.25]), 'triangle'),
            target: device.createTexture({ size: [64, 64], format: 'rgba8unorm', usage: GTU.RENDER_ATTACHMENT | GTU.COPY_SRC }),
        };
    },
    async run() {
        const s = frameState;
        queue.writeBuffer(s.particleBuffer, 0, new Uint32Array(256));
        queue.writeBuffer(s.objectBuffer, 0, new Float32Array(1024));
        const data = new Float32Array(64);
        let ms = 0;
        const wallStart = now();
        for (let f = 0; f < 300; ++f) {
            const start = now();
            for (let k = 0; k < 4; ++k) {
                const slot = (f * 4 + k) % 16;
                data[0] = -1 + ((slot * 7 + f) % 16) * 0.125; data[1] = -1 + ((slot * 5 + (f >> 1)) % 16) * 0.125;
                data[2] = 0.5; data[3] = 0;
                data[4] = ((slot + f) % 4) / 255; data[5] = ((slot * 3 + f) % 4) / 255; data[6] = ((slot * 5 + f) % 4) / 255; data[7] = 1 / 255;
                queue.writeBuffer(s.objectBuffer, slot * 256, data);
            }
            const encoder = device.createCommandEncoder();
            const compute = encoder.beginComputePass();
            compute.setPipeline(s.computePipeline);
            compute.setBindGroup(0, s.frameGroup);
            compute.setBindGroup(1, s.particleGroup);
            for (let d = 0; d < 16; ++d)
                compute.dispatchWorkgroups(1);
            compute.end();
            const pass = encoder.beginRenderPass({ colorAttachments: [{ view: s.target.createView(), loadOp: 'clear', storeOp: 'store', clearValue: { r: 0, g: 0, b: 0, a: 0 } }] });
            pass.setPipeline(s.renderPipeline);
            pass.setBindGroup(0, s.frameGroup);
            pass.setVertexBuffer(0, s.triangle);
            for (let d = 0; d < 200; ++d) {
                pass.setBindGroup(1, s.objectGroup, [(d % 16) * 256]);
                pass.draw(3);
            }
            pass.end();
            queue.submit([encoder.finish()]);
            ms += now() - start;
            if (f % 8 == 7)
                await queue.onSubmittedWorkDone();
        }
        await queue.onSubmittedWorkDone();
        const wall = now() - wallStart;
        const hash = new Hash();
        await hashTexture(hash, s.target, 64, 64, 4);
        await hashBuffer(hash, s.particleBuffer, 1024);
        await checkClean();
        return result(ms, 300 * (4 * 256 + 200 * 32 + 16 * 32), hash, 'frame loop wall ' + wall.toFixed(1) + ' ms');
    }
};

// ======== Capacities (PREREG 5b): sizes on both sides of the inline-vs-shared-memory threshold and of the stream buffer ========

// ---- WriteBufferSizes: writeBuffer and writeTexture sizes round the stream buffer (2 MB, connectionBufferSizeLog2 = 21) and
// maxCrossProcessResourceCopySize (16 MB: larger goes through shared memory, this size and smaller inline) ----
let pSizes = null;
shapes.WriteBufferSizes = {
    async setup() {
        await ensureDevice();
        const MB = 1 << 20;
        const source = new Uint8Array(16 * MB + 16384);
        const next = rng(0x51235);
        const block = new Uint8Array(65536).map(() => next());
        for (let i = 0; i < source.length; i += block.length)
            source.set(block.subarray(0, Math.min(block.length, source.length - i)), i);
        pSizes = {
            source,
            buffer: device.createBuffer({ size: 16 * MB + 4, usage: GBU.COPY_DST | GBU.COPY_SRC }),
            sizes: [4096, 65536, MB, 2 * MB - 64, 2 * MB, 2 * MB + 4, 4 * MB, 16 * MB, 16 * MB + 4],
            textures: [2048, 2050].map(height => device.createTexture({ size: [2048, height], format: 'rgba8unorm', usage: GTU.COPY_DST | GTU.COPY_SRC }))
        };
    },
    async run() {
        const { source, buffer, sizes, textures } = pSizes;
        const hash = new Hash();
        let ms = 0, bytes = 0;
        const slice = async (offset) => hashBuffer(hash, buffer, 4096, offset);
        for (const size of sizes) {
            const start = now();
            queue.writeBuffer(buffer, 0, source, 0, size);
            ms += now() - start;
            bytes += size;
            await slice(0);
            await slice(size - 4096);
        }
        // Mid-buffer offsets and an element-count write.
        const start = now();
        queue.writeBuffer(buffer, 4096, new Uint32Array(source.buffer, 0, (4 << 20) / 4));
        ms += now() - start;
        bytes += 4 << 20;
        await slice(4096);
        await slice((4 << 20) - 4096 + 4096);
        for (const texture of textures) {
            const height = texture.height;
            const t = now();
            queue.writeTexture({ texture }, source, { offset: 0, bytesPerRow: 2048 * 4, rowsPerImage: height }, [2048, height]);
            ms += now() - t;
            bytes += 2048 * 4 * height;
            await queue.onSubmittedWorkDone();
            const staging = device.createBuffer({ size: 256 * 4, usage: GBU.MAP_READ | GBU.COPY_DST });
            const encoder = device.createCommandEncoder();
            encoder.copyTextureToBuffer({ texture, origin: { x: 2048 - 64, y: height - 4 } }, { buffer: staging, bytesPerRow: 256 }, [64, 4]);
            queue.submit([encoder.finish()]);
            await staging.mapAsync(GPUMapMode.READ);
            hash.bytes(new Uint8Array(staging.getMappedRange()));
            staging.unmap();
            staging.destroy();
        }
        await checkClean();
        return result(ms, bytes, hash);
    }
};

// ======== The external sources: importExternalTexture and copyExternalImageToTexture from deterministic in-page sources ========

// A 64x64 H.264 clip of 5 frames of a gradient (made with ffmpeg, `-fflags +bitexact`), 2.7 KB, played from a data: URL, so
// that no network, no server route and no media file is needed. If the web view will not play it, or will not import it as
// same-origin, the page falls back to a canvas capture stream; the note says which.
const clipBase64 = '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';

// A 4x4-pixel-block pattern with an alpha that varies, drawn by script into a canvas context of any kind.
function drawPattern(context, side) {
    for (let y = 0; y < side; y += 4)
        for (let x = 0; x < side; x += 4) {
            const alpha = (64 + (((x >> 2) + (y >> 2)) * 9) % 192) / 255;
            context.fillStyle = 'rgba(' + ((x * 3) & 255) + ',' + ((y * 5) & 255) + ',' + (((x ^ y) * 7) & 255) + ',' + alpha.toFixed(4) + ')';
            context.fillRect(x, y, 4, 4);
        }
}

const withTimeout = (promise, ms, what) => Promise.race([promise, new Promise((_, reject) => setTimeout(() => reject(new Error(what + ' timed out')), ms))]);

// A video element that has a current frame and can be imported as same-origin: from the clip, else from a capture stream of
// `canvas`. Returns { video, kind }, or { video: null, kind: 'unavailable: ...' }.
async function makeVideo(canvas) {
    const attempts = [
        ['data URL', video => { video.src = 'data:video/mp4;base64,' + clipBase64; }],
        ['capture stream', video => {
            video.srcObject = canvas.captureStream(10);
            // A capture stream only produces a frame when the canvas is drawn on: draw the same pattern until one arrives.
            timer = setInterval(() => drawPattern(canvas.getContext('2d'), canvas.width), 100);
        }]
    ];
    let timer = 0;
    const reasons = [];
    for (const [kind, attach] of attempts) {
        const video = document.createElement('video');
        video.muted = true;
        video.playsInline = true;
        video.preload = 'auto';
        document.body.appendChild(video);
        try {
            const loaded = new Promise((resolve, reject) => {
                video.addEventListener('loadeddata', resolve, { once: true });
                video.addEventListener('error', () => reject(new Error('media error ' + (video.error ? video.error.code : '?'))), { once: true });
            });
            attach(video);
            if (kind == 'capture stream')
                video.play().catch(() => { });
            await withTimeout(loaded, 8000, 'loadeddata');
            clearInterval(timer);
            if (video.readyState < 2)
                throw new Error('no current frame');
            if (kind == 'data URL') {
                // Show the first frame for certain (the first presentation of a decoded frame can lag the event), then let it settle.
                const seeked = new Promise(resolve => video.addEventListener('seeked', resolve, { once: true }));
                video.currentTime = 0.01;
                await withTimeout(seeked, 8000, 'seeked');
                await new Promise(resolve => setTimeout(resolve, 300));
            }
            // The import must work here and now (a tainted video throws SecurityError).
            device.importExternalTexture({ source: video });
            return { video, kind };
        } catch (e) {
            clearInterval(timer);
            reasons.push(kind + ': ' + e.name + ' ' + e.message);
            video.remove();
        }
    }
    return { video: null, kind: 'unavailable (' + reasons.join('; ') + ')' };
}

// ---- ExternalTexture: importExternalTexture from a video element (the second import of the same video, in the same task, is the
// cache hit; later rounds re-import it) and from a VideoFrame, each sampled by a compute shader and read back ----
const videoRounds = 20, frameRounds = 20;
let pExternal = null;
shapes.ExternalTexture = {
    async setup() {
        await ensureDevice();
        const canvas = document.createElement('canvas');
        canvas.width = canvas.height = 64;
        drawPattern(canvas.getContext('2d'), 64);
        const { video, kind } = await makeVideo(canvas);
        const layout = device.createBindGroupLayout({ entries: [
            { binding: 0, visibility: GSS.COMPUTE, externalTexture: { } },
            { binding: 1, visibility: GSS.COMPUTE, buffer: { type: 'storage' } }] });
        const module = device.createShaderModule({ code: `
            @group(0) @binding(0) var ext: texture_external;
            @group(0) @binding(1) var<storage, read_write> out: array<u32, 16>;
            @compute @workgroup_size(16) fn main(@builtin(local_invocation_index) i: u32) {
                let c = textureLoad(ext, vec2u((i % 4u) * 15u + 2u, (i / 4u) * 15u + 2u));
                out[i] = u32(c.r * 255.0 + 0.5) | (u32(c.g * 255.0 + 0.5) << 8u) | (u32(c.b * 255.0 + 0.5) << 16u);
            }` });
        pExternal = {
            canvas, video, kind, layout,
            pipeline: device.createComputePipeline({ layout: device.createPipelineLayout({ bindGroupLayouts: [layout] }), compute: { module, entryPoint: 'main' } }),
            out: device.createBuffer({ size: 64, usage: GBU.STORAGE | GBU.COPY_SRC }),
            results: device.createBuffer({ size: (videoRounds + frameRounds) * 64, usage: GBU.COPY_DST | GBU.COPY_SRC })
        };
    },
    async run() {
        const { canvas, video, kind, layout, pipeline, out, results } = pExternal;
        const hash = new Hash();
        let ms = 0, round = 0;
        const doRound = async (label, source, colorSpace) => {
            const start = now();
            const first = device.importExternalTexture({ source, colorSpace });
            const second = device.importExternalTexture({ source, colorSpace });
            const entries = [{ binding: 0, resource: first }, { binding: 1, resource: { buffer: out } }];
            device.createBindGroup({ layout, entries });
            const group = device.createBindGroup({ layout, entries });
            const encoder = device.createCommandEncoder();
            const pass = encoder.beginComputePass();
            pass.setPipeline(pipeline);
            pass.setBindGroup(0, group);
            pass.dispatchWorkgroups(1);
            pass.end();
            encoder.copyBufferToBuffer(out, 0, results, round * 64, 64);
            queue.submit([encoder.finish()]);
            ms += now() - start;
            ++round;
            hash.str(label + (first === second ? ':cached' : ':fresh'));
            // The imported texture expires with its task: the next round imports again.
            await queue.onSubmittedWorkDone();
        };
        if (video) {
            for (let r = 0; r < videoRounds; ++r)
                await doRound('video', video, r % 5 == 4 ? 'display-p3' : 'srgb');
        }
        for (let r = 0; r < frameRounds; ++r) {
            const frame = new VideoFrame(canvas, { timestamp: r });
            await doRound('frame', frame, r % 5 == 4 ? 'display-p3' : 'srgb');
            frame.close();
        }
        const labels = hash.hex();
        // What a video element decodes to depends on the machine's state (the display asleep or locked changed it), so the
        // checksum holds the VideoFrame rounds' pixels and, for the video rounds, only what the path must guarantee: each
        // colour space's re-imports (the cache hit and the later rounds) sample the same texels as its first, and the
        // texels are not all zero. The video's own digest is in the note, outside the checksum.
        const staging = device.createBuffer({ size: round * 64, usage: GBU.MAP_READ | GBU.COPY_DST });
        const encoder = device.createCommandEncoder();
        encoder.copyBufferToBuffer(results, 0, staging, 0, round * 64);
        queue.submit([encoder.finish()]);
        await staging.mapAsync(GPUMapMode.READ);
        const all = new Uint8Array(staging.getMappedRange().slice(0));
        staging.unmap();
        staging.destroy();
        const roundBytes = r => all.subarray(r * 64, r * 64 + 64);
        const same = (x, y) => roundBytes(x).every((value, i) => value == roundBytes(y)[i]);
        const videoPixels = new Hash(), framePixels = new Hash();
        let videoStable = true, videoNonZero = false;
        for (let r = 0; r < round; ++r) {
            if (r < (video ? videoRounds : 0)) {
                videoPixels.bytes(roundBytes(r));
                const reference = r % 5 == 4 ? 4 : 0;
                if (!same(r, reference))
                    videoStable = false;
                if (roundBytes(r).some(value => value))
                    videoNonZero = true;
            } else
                framePixels.bytes(roundBytes(r));
        }
        hash.str(framePixels.hex());
        hash.str('video ' + (video ? videoStable + ':' + videoNonZero : 'none'));
        await checkClean();
        return result(ms, round * 3 * 32, hash, 'video source: ' + kind + ' labels ' + labels + ' frame pixels ' + framePixels.hex() + ' video pixels ' + videoPixels.hex() + ' video stable ' + videoStable + ' nonzero ' + videoNonZero);
    }
};

// ---- CopyExternalSources: copyExternalImageToTexture from an HTMLImageElement (a data-URL PNG), an HTMLCanvasElement, an
// OffscreenCanvas, a VideoFrame built from a canvas, an ImageData, an ImageBitmap and, where there is one, a video element,
// each into rgba8unorm (premultiplied, flipped), rgba16float (premultiplied, flipped) and rgba8unorm (neither) ----
const sourceSide = 256;
let pSources = null;
const firstParts = { };
shapes.CopyExternalSources = {
    async setup() {
        await ensureDevice();
        const canvas = document.createElement('canvas');
        canvas.width = canvas.height = sourceSide;
        const context = canvas.getContext('2d');
        drawPattern(context, sourceSide);
        const offscreen = new OffscreenCanvas(sourceSide, sourceSide);
        drawPattern(offscreen.getContext('2d'), sourceSide);
        const image = new Image();
        image.src = canvas.toDataURL('image/png');
        await image.decode();
        const { video, kind } = await makeVideo(canvas);
        const sources = [['image', image], ['canvas', canvas], ['offscreen', offscreen], ['frame', new VideoFrame(canvas, { timestamp: 0 })], ['imageData', context.getImageData(0, 0, sourceSide, sourceSide)], ['bitmap', await createImageBitmap(canvas)]];
        if (video)
            sources.push(['video', video]);
        const variants = [['rgba8unorm', true, true], ['rgba16float', true, true], ['rgba8unorm', false, false]];
        const destinations = [];
        for (const [name, source] of sources) {
            const width = source.videoWidth || source.displayWidth || source.naturalWidth || source.width;
            const height = source.videoHeight || source.displayHeight || source.naturalHeight || source.height;
            for (const [format, premultipliedAlpha, flipY] of variants)
                destinations.push({ name, source, format, premultipliedAlpha, flipY, width, height, texture: device.createTexture({ size: [width, height], format, usage: GTU.COPY_DST | GTU.COPY_SRC | GTU.RENDER_ATTACHMENT }) });
        }
        // One untimed round of copies, so that the first measured pass sees the sources as every later pass does (an
        // image's first copy can read a different decode of it).
        for (const { source, texture, premultipliedAlpha, flipY, width, height } of destinations)
            queue.copyExternalImageToTexture({ source, flipY }, { texture, premultipliedAlpha }, [width, height]);
        await queue.onSubmittedWorkDone();
        pSources = { destinations, kind };
    },
    async run() {
        const { destinations, kind } = pSources;
        const start = now();
        for (const { source, texture, premultipliedAlpha, flipY, width, height } of destinations)
            queue.copyExternalImageToTexture({ source, flipY }, { texture, premultipliedAlpha }, [width, height]);
        const ms = now() - start;
        await queue.onSubmittedWorkDone();
        const hash = new Hash();
        let index = 0;
        let bytes = 0;
        let diff = '';
        for (const { name, texture, format, width, height } of destinations) {
            hash.str(name + format + width + 'x' + height);
            const bytesPerPixel = format == 'rgba8unorm' ? 4 : 8;
            const part = new Hash();
            await hashTexture(part, texture, width, height, bytesPerPixel);
            // A video element's decoded texels vary with the machine's state: the copy is still made and checked clean, and
            // the part is compared across passes below, but its digest is left out of the checksum.
            if (name != 'video')
                hash.str(part.hex());
            const key = name + format.slice(4, 6) + (index++);
            if (firstParts[key] === undefined) firstParts[key] = part.hex();
            else if (firstParts[key] != part.hex()) diff += ' DIFF ' + key;
            bytes += width * height * bytesPerPixel;
        }
        await checkClean();
        return result(ms, bytes, hash, 'sources ' + destinations.length / 3 + ', video source: ' + kind + diff);
    }
};

return {
    shapes,
    // A shape that throws reports where, with the page's own line numbers.
    async setup(name) { try { await shapes[name].setup(); } catch (e) { throw new Error(name + ' setup: ' + e.name + ': ' + e.message + ' | ' + e.stack); } },
    async run(name, pass) { try { return await shapes[name].run(pass); } catch (e) { throw new Error(name + ' run: ' + e.name + ': ' + e.message + ' | ' + e.stack); } },
};
})();
)BENCH"_s;

} // namespace TestWebKitAPI::WebGPUWebProcessBenchInputs
