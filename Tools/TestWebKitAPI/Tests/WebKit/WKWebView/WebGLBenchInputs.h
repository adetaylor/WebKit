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

#include "Helpers/Test.h"
#include <cstdlib>
#include <string>
#include <string_view>
#include <wtf/MonotonicTime.h>
#include <wtf/StdLibExtras.h>
#include <wtf/text/ASCIILiteral.h>
#include <wtf/text/MakeString.h>
#include <wtf/text/WTFString.h>

// The inputs and the driver of WebGLBench: the WebGL contexts' DOM API driven from page script, the way a page reaches it.
// One page script serves both paths. WebGLBenchOverIPC.mm loads it in a WKWebView, whose web process sends each call to
// the GPU process; WebGLBenchInProcess.mm loads it in a WebKitLegacy WebView, whose contexts run in the test process.
//
// Every shape is a synchronous function of the page, bench.run(name, pass), that issues its calls, ends with a call that
// waits for them (readPixels, getBufferSubData or getError after a finish) and returns "<ms>|<bytes>|<checksum>": the time
// of the calls, a nominal count of the bytes the pass moves, and a 64-bit digest, as 16 hex digits, of what the pass
// observed (return values, errors, read pixels and buffers). The inputs are a function of nothing but fixed seeds, so
// every pass has the same checksum. The recorded values are the machine's own: drawn pixels are flat colours at pixel
// boundaries and textures are sampled at texel centres, so they do not depend on a rasteriser's rounding, and values
// that are the driver's (limits, strings) are reduced to what is true of every driver.

namespace TestWebKitAPI::WebGLBenchInputs {

enum class Path : bool { InProcess, OverIPC };

struct Shape {
    ASCIILiteral name;
    // The checksum of one pass, recorded from the C++ implementation; a mismatch prints the pass's value.
    ASCIILiteral recordedInProcess;
    ASCIILiteral recordedOverIPC;
    unsigned iterations; // passes in the timed run over IPC; 0 runs passes until a second has gone, and prints their count
    unsigned iterationsInProcess; // the same for the in-process path, whose passes are faster
};

inline constexpr Shape drawLoop { "DrawLoop"_s, "ddb9706c6cba69e9"_s, "ddb9706c6cba69e9"_s, 300, 300 };
inline constexpr Shape uniformUploads { "UniformUploads"_s, "c65e8a0cb929dc47"_s, "c65e8a0cb929dc47"_s, 360, 360 };
inline constexpr Shape bufferUploads { "BufferUploads"_s, "2e036847a85c4e71"_s, "2e036847a85c4e71"_s, 4000, 4000 };
inline constexpr Shape texImageUploads { "TexImageUploads"_s, "f9f20464b3d43e92"_s, "f9f20464b3d43e92"_s, 65, 65 };
inline constexpr Shape stateQueries { "StateQueries"_s, "691575337794f003"_s, "691575337794f003"_s, 3, 1000 };
inline constexpr Shape objectChurn { "ObjectChurn"_s, "c14cd914ff922e1c"_s, "c14cd914ff922e1c"_s, 7, 40 };
inline constexpr Shape readPixels { "ReadPixels"_s, "827cc07774106f98"_s, "827cc07774106f98"_s, 90, 90 };
inline constexpr Shape conformanceMix { "ConformanceMix"_s, "e5de19f98bcf9d8b"_s, "e5de19f98bcf9d8b"_s, 60, 60 };

// ImageSourceUploads: texImage2D and texSubImage2D from a canvas, ImageBitmaps and 8- and 16-bit PNG images (the GPU
// process's image extractor and the context's texImageSource). QueryMix: getParameter, getUniform, getVertexAttrib,
// getExtension, getSupportedExtensions and getQuery* in a fixed mix (the WebGLAny results).
inline constexpr Shape imageSourceUploads { "ImageSourceUploads"_s, "06bfb8d680e0f0d8"_s, "06bfb8d680e0f0d8"_s, 22, 25 };
inline constexpr Shape queryMix { "QueryMix"_s, "01eff01040b486c1"_s, "01eff01040b486c1"_s, 4, 350 };

inline bool runsBenchmarks()
{
    auto* value = getenv("WEBKIT_RUN_BENCHMARKS");
    return value && *value && std::string_view(value) != "0";
}

// WEBKIT_BENCH_SETUP_ONLY=1 stops after the setup and the checksum pass, so a comparison can subtract the setup.
inline bool runsSetupOnly()
{
    auto* value = getenv("WEBKIT_BENCH_SETUP_ONLY");
    return value && *value && std::string_view(value) != "0";
}

struct PassResult {
    bool succeeded { false };
    double milliseconds { 0 };
    double bytes { 0 };
    std::string checksum;
    std::string error;
};

inline PassResult parsePass(const std::string& reply)
{
    PassResult result;
    auto first = reply.find('|');
    auto second = first == std::string::npos ? first : reply.find('|', first + 1);
    if (second == std::string::npos) {
        result.error = reply;
        return result;
    }
    result.succeeded = true;
    result.milliseconds = atof(reply.substr(0, first).c_str());
    result.bytes = atof(reply.substr(first + 1, second - first - 1).c_str());
    result.checksum = reply.substr(second + 1);
    return result;
}

// A Host has `std::string evaluate(const char* script)`, which runs the script in the page and returns its string value,
// and `void pump()`, which spins the run loop once so the page's tasks (image decodes, promises) run.
template<typename Host>
PassResult runPass(Host& host, const Shape& shape, unsigned pass)
{
    auto script = std::string("bench.run('") + shape.name.characters() + "', " + std::to_string(pass) + ")";
    auto result = parsePass(host.evaluate(script.c_str()));
    EXPECT_TRUE(result.succeeded) << "pass " << pass << " of " << shape.name.characters() << ": " << result.error;
    return result;
}

// The first pass checks its checksum; with WEBKIT_RUN_BENCHMARKS=1 the timed run repeats it (each pass equal to the
// first) for the shape's passes, or for a second. Prints `<name>: <ms> ms <n> MB/s checksum=<digest>`.
template<typename Host>
void runShape(Host& host, const Shape& shape, Path path)
{
    auto setup = host.evaluate((std::string("bench.setup('") + shape.name.characters() + "')").c_str());
    // A shape whose setup waits for the page (an image decode, a query's result) answers "pending" until bench.ready() is "ok".
    for (unsigned attempt = 0; setup == "pending" && attempt < 20000; ++attempt) {
        host.pump();
        setup = host.evaluate("bench.ready()");
    }
    ASSERT_EQ(setup, "ok") << setup;

    auto first = runPass(host, shape, 0);
    ASSERT_TRUE(first.succeeded);
    auto recorded = path == Path::InProcess ? shape.recordedInProcess : shape.recordedOverIPC;
    EXPECT_EQ(first.checksum, std::string(recorded.characters())) << "checksum=" << first.checksum;
    if (runsBenchmarks() && runsSetupOnly())
        return;

    double milliseconds = first.milliseconds;
    double bytes = first.bytes;
    unsigned passes = 1;
    unsigned iterations = path == Path::InProcess ? shape.iterationsInProcess : shape.iterations;
    if (runsBenchmarks()) {
        milliseconds = 0;
        bytes = 0;
        passes = 0;
        for (unsigned i = 0; iterations ? i < iterations : milliseconds < 1000; ++i) {
            auto result = runPass(host, shape, i + 1);
            if (!result.succeeded)
                return;
            EXPECT_EQ(result.checksum, first.checksum);
            milliseconds += result.milliseconds;
            bytes += result.bytes;
            ++passes;
        }
    }
    auto name = makeString(shape.name, path == Path::InProcess ? "InProcess"_s : "OverIPC"_s);
    SAFE_PRINTF("%s: %.1f ms %.3f MB/s checksum=%s\n", makeUTF8CString(name), milliseconds, milliseconds ? bytes / (milliseconds * 1000) : 0.0, ASCIICString(first.checksum));
    SAFE_PRINTF("%s: %u passes\n", makeUTF8CString(name), passes);
    fflush(stdout);
}

// The page. `bench.setup(name)` makes the shape's contexts, programs and data and returns "ok"; `bench.run(name, pass)`
// is one pass.
inline constexpr auto pageScript = R"WEBGLBENCH(
const bench = (() => {

class Hash {
    constructor() { this.a = 0x811c9dc5; this.b = 0x9747b28c; }
    byte(x) { this.a = Math.imul(this.a ^ x, 16777619) >>> 0; this.b = (Math.imul(this.b, 31) + x + 1) >>> 0; }
    word(w) { this.byte(w & 255); this.byte((w >>> 8) & 255); this.byte((w >>> 16) & 255); this.byte(w >>> 24); }
    num(n) { this.word(n >>> 0); this.word(Math.floor(n / 4294967296) >>> 0); }
    str(s) {
        s = String(s);
        this.num(s.length);
        for (let i = 0; i < s.length; ++i) { const c = s.charCodeAt(i); this.byte(c & 255); this.byte(c >>> 8); }
    }
    bytes(u8) {
        this.num(u8.length);
        for (let i = 0; i < u8.length; ++i) this.byte(u8[i]);
    }
    value(v) {
        if (v === null) { this.byte(1); return; }
        if (v === undefined) { this.byte(2); return; }
        switch (typeof v) {
        case 'number': this.byte(3); this.str(Number.isInteger(v) ? v : v.toFixed(6)); return;
        case 'boolean': this.byte(v ? 4 : 5); return;
        case 'string': this.byte(6); this.str(v); return;
        }
        if (ArrayBuffer.isView(v)) { this.byte(7); this.bytes(new Uint8Array(v.buffer, v.byteOffset, v.byteLength)); return; }
        if (Array.isArray(v)) { this.byte(8); this.num(v.length); for (const e of v) this.value(e); return; }
        this.byte(9); // an object: only that it is one
    }
    hex() { return this.a.toString(16).padStart(8, '0') + this.b.toString(16).padStart(8, '0'); }
}

function rng(seed) {
    let state = seed >>> 0;
    return () => { state = (Math.imul(state, 1664525) + 1013904223) >>> 0; return state >>> 8; };
}

const attributes = { antialias: false, alpha: true, premultipliedAlpha: true, depth: false, stencil: false, preserveDrawingBuffer: true };

function makeContext(type, size) {
    const canvas = document.createElement('canvas');
    canvas.width = size;
    canvas.height = size;
    const gl = canvas.getContext(type, attributes);
    if (!gl)
        throw new Error('no ' + type + ' context');
    return gl;
}

function compile(gl, vertexSource, fragmentSource, locations) {
    const make = (type, source) => {
        const shader = gl.createShader(type);
        gl.shaderSource(shader, source);
        gl.compileShader(shader);
        if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS))
            throw new Error('shader: ' + gl.getShaderInfoLog(shader));
        return shader;
    };
    const program = gl.createProgram();
    const vertex = make(gl.VERTEX_SHADER, vertexSource), fragment = make(gl.FRAGMENT_SHADER, fragmentSource);
    gl.attachShader(program, vertex);
    gl.attachShader(program, fragment);
    for (const name in (locations || { }))
        gl.bindAttribLocation(program, locations[name], name);
    gl.linkProgram(program);
    if (!gl.getProgramParameter(program, gl.LINK_STATUS))
        throw new Error('link: ' + gl.getProgramInfoLog(program));
    return { program, vertex, fragment };
}

const flatVertex = 'attribute vec2 a_pos; uniform mat4 u_m; void main() { gl_Position = u_m * vec4(a_pos, 0.0, 1.0); }';
const flatFragment = 'precision mediump float; uniform vec4 u_color; void main() { gl_FragColor = u_color; }';
const quadPositions = new Float32Array([-1, -1, 1, -1, -1, 1, 1, 1]);
const quadElements = new Uint8Array([0, 1, 2, 2, 1, 3]);
const identity = (scale) => new Float32Array([scale, 0, 0, 0, 0, scale, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]);

function readBack(gl, x, y, w, h) {
    const pixels = new Uint8Array(w * h * 4);
    gl.readPixels(x, y, w, h, gl.RGBA, gl.UNSIGNED_BYTE, pixels);
    return pixels;
}

// A shape is { setup(), run() }: run returns { bytes, observed: [values to hash] } and the page times the whole call.
const shapes = { };
let current = null;

shapes.DrawLoop = {
    setup() {
        const gl = makeContext('webgl', 64);
        const { program } = compile(gl, flatVertex, flatFragment, { a_pos: 0 });
        gl.useProgram(program);
        const vertices = gl.createBuffer();
        gl.bindBuffer(gl.ARRAY_BUFFER, vertices);
        gl.bufferData(gl.ARRAY_BUFFER, quadPositions, gl.STATIC_DRAW);
        const elements = gl.createBuffer();
        gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, elements);
        gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, quadElements, gl.STATIC_DRAW);
        gl.enableVertexAttribArray(0);
        gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
        return { gl, color: gl.getUniformLocation(program, 'u_color'), matrix: gl.getUniformLocation(program, 'u_m'), matrices: [identity(1), identity(0.5), identity(0.25)] };
    },
    run(c) {
        const { gl } = c;
        const count = 2000;
        gl.disable(gl.SCISSOR_TEST);
        gl.viewport(0, 0, 64, 64);
        gl.clearColor(0, 0, 0, 1);
        gl.clear(gl.COLOR_BUFFER_BIT);
        for (let i = 0; i < count; ++i) {
            gl.viewport((i % 8) * 8, ((i >> 3) % 8) * 8, 8, 8);
            gl.uniform4f(c.color, (i % 5) / 4, ((i >> 2) % 5) / 4, ((i >> 4) % 5) / 4, 1);
            gl.uniformMatrix4fv(c.matrix, false, c.matrices[i % 3]);
            if (i & 1)
                gl.drawElements(gl.TRIANGLES, 6, gl.UNSIGNED_BYTE, 0);
            else
                gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
        }
        const pixels = readBack(gl, 0, 0, 64, 64);
        return { bytes: count * 80, observed: [gl.getError(), pixels] };
    }
};

shapes.UniformUploads = {
    setup() {
        const gl = makeContext('webgl', 16);
        const fragment = `precision highp float; precision highp int;
            uniform float u_f; uniform vec2 u_v2; uniform vec3 u_v3; uniform vec4 u_v4[4];
            uniform mat2 u_m2; uniform mat3 u_m3; uniform mat4 u_m4; uniform int u_i; uniform ivec4 u_i4;
            void main() {
                vec4 c = u_v4[0] + u_v4[1] + u_v4[2] + u_v4[3] + u_m4 * u_v4[0];
                c.xy += u_v2 + u_m2 * u_v2; c.xyz += u_v3 + u_m3 * u_v3;
                c.w += u_f + float(u_i) + float(u_i4.x + u_i4.y + u_i4.z + u_i4.w);
                gl_FragColor = c;
            }`;
        const { program } = compile(gl, 'attribute vec2 a_pos; void main() { gl_Position = vec4(a_pos, 0.0, 1.0); }', fragment, { a_pos: 0 });
        gl.useProgram(program);
        const buffer = gl.createBuffer();
        gl.bindBuffer(gl.ARRAY_BUFFER, buffer);
        gl.bufferData(gl.ARRAY_BUFFER, quadPositions, gl.STATIC_DRAW);
        gl.enableVertexAttribArray(0);
        gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
        const next = rng(0x5eed1);
        const pool = new Float32Array(2048);
        for (let i = 0; i < pool.length; ++i)
            pool[i] = (next() & 255) / 16;
        const ints = new Int32Array(64);
        for (let i = 0; i < ints.length; ++i)
            ints[i] = (next() & 1023) - 512;
        const views = (length) => { const list = []; for (let offset = 0; offset + length <= 512; offset += length) list.push(pool.subarray(offset, offset + length)); return list; };
        const location = (name) => gl.getUniformLocation(program, name);
        return { gl, program, pool, ints, v2: views(2), v3: views(3), v4: views(16), m2: views(4), m3: views(9), m4: views(16),
            f: location('u_f'), v2l: location('u_v2'), v3l: location('u_v3'), v4l: location('u_v4'), v4l1: location('u_v4[1]'),
            m2l: location('u_m2'), m3l: location('u_m3'), m4l: location('u_m4'), il: location('u_i'), i4l: location('u_i4') };
    },
    run(c) {
        const { gl } = c;
        const count = 3000;
        let floats = 0;
        for (let i = 0; i < count; ++i) {
            const k = i & 31;
            gl.uniform1f(c.f, c.pool[i & 1023]);
            gl.uniform2f(c.v2l, c.pool[i & 511], c.pool[(i + 1) & 511]);
            gl.uniform3f(c.v3l, c.pool[i & 255], c.pool[(i + 1) & 255], c.pool[(i + 2) & 255]);
            gl.uniform4f(c.v4l1, c.pool[i & 127], c.pool[(i + 1) & 127], c.pool[(i + 2) & 127], c.pool[(i + 3) & 127]);
            gl.uniform1fv(c.f, c.pool.subarray(k, k + 1));
            gl.uniform2fv(c.v2l, c.v2[k]);
            gl.uniform3fv(c.v3l, c.v3[k]);
            gl.uniform4fv(c.v4l, c.v4[k]);
            gl.uniform3fv(c.v3l, [c.pool[k], c.pool[k + 1], c.pool[k + 2]]);
            gl.uniformMatrix2fv(c.m2l, false, c.m2[k]);
            gl.uniformMatrix3fv(c.m3l, false, c.m3[k]);
            gl.uniformMatrix4fv(c.m4l, false, c.m4[k]);
            gl.uniformMatrix4fv(c.m4l, false, [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, k, 0, 0, 1]);
            gl.uniform1i(c.il, c.ints[k]);
            gl.uniform4iv(c.i4l, c.ints.subarray(k, k + 4));
            floats += 1 + 2 + 3 + 4 + 1 + 2 + 3 + 16 + 3 + 4 + 9 + 16 + 16 + 1 + 4;
            if ((i & 63) == 63)
                gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
        }
        // What the last calls left, read back through the context.
        const observed = [gl.getError()];
        for (const [location, size] of [[c.f, 0], [c.v2l, 0], [c.v3l, 0], [c.v4l1, 0], [c.m2l, 0], [c.m3l, 0], [c.m4l, 0], [c.il, 0], [c.i4l, 0]])
            observed.push(gl.getUniform(c.program, location));
        return { bytes: floats * 4, observed };
    }
};

shapes.BufferUploads = {
    setup() {
        const gl = makeContext('webgl2', 16);
        const next = rng(0xb0ff3);
        const floats = new Float32Array(16384);
        for (let i = 0; i < floats.length; ++i) floats[i] = (next() & 1023) / 8;
        const shorts = new Uint16Array(32768);
        for (let i = 0; i < shorts.length; ++i) shorts[i] = next() & 0xffff;
        const raw = new Uint8Array(16384);
        for (let i = 0; i < raw.length; ++i) raw[i] = next() & 255;
        return { gl, floats, shorts, raw: raw.buffer, vertices: gl.createBuffer(), elements: gl.createBuffer(), readFloats: new Float32Array(16384), readShorts: new Uint16Array(32768) };
    },
    run(c) {
        const { gl } = c;
        const count = 48;
        let bytes = 0;
        for (let i = 0; i < count; ++i) {
            gl.bindBuffer(gl.ARRAY_BUFFER, c.vertices);
            gl.bufferData(gl.ARRAY_BUFFER, c.floats, gl.DYNAMIC_DRAW);
            gl.bufferSubData(gl.ARRAY_BUFFER, 4096 * (i % 8), c.floats.subarray(0, 4096));
            gl.bufferSubData(gl.ARRAY_BUFFER, 0, c.raw);
            gl.bufferData(gl.ARRAY_BUFFER, c.floats, gl.STREAM_DRAW, 1024, 4096);
            gl.bufferSubData(gl.ARRAY_BUFFER, 64, c.floats, 256, 2048);
            gl.bufferData(gl.ARRAY_BUFFER, 65536, gl.DYNAMIC_DRAW);
            gl.bufferSubData(gl.ARRAY_BUFFER, 0, c.floats);
            gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, c.elements);
            gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, c.shorts, gl.STATIC_DRAW);
            gl.bufferSubData(gl.ELEMENT_ARRAY_BUFFER, 0, c.shorts.subarray(0, 2048));
            bytes += 65536 + 16384 + 16384 + 16384 + 8192 + 65536 + 65536 + 65536 + 4096;
        }
        const observed = [gl.getError()];
        gl.bindBuffer(gl.ARRAY_BUFFER, c.vertices);
        gl.getBufferSubData(gl.ARRAY_BUFFER, 0, c.readFloats);
        gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, c.elements);
        gl.getBufferSubData(gl.ELEMENT_ARRAY_BUFFER, 0, c.readShorts);
        observed.push(c.readFloats, c.readShorts, gl.getBufferParameter(gl.ARRAY_BUFFER, gl.BUFFER_SIZE), gl.getError());
        return { bytes, observed };
    }
};

shapes.TexImageUploads = {
    setup() {
        const gl = makeContext('webgl', 64);
        const { program } = compile(gl, 'attribute vec2 a_pos; varying vec2 v_uv; void main() { v_uv = a_pos * 0.5 + 0.5; gl_Position = vec4(a_pos, 0.0, 1.0); }',
            'precision mediump float; uniform sampler2D u_tex; varying vec2 v_uv; void main() { gl_FragColor = texture2D(u_tex, v_uv); }', { a_pos: 0 });
        gl.useProgram(program);
        const buffer = gl.createBuffer();
        gl.bindBuffer(gl.ARRAY_BUFFER, buffer);
        gl.bufferData(gl.ARRAY_BUFFER, quadPositions, gl.STATIC_DRAW);
        gl.enableVertexAttribArray(0);
        gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
        const texture = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_2D, texture);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
        const next = rng(0x7e47);
        const rgba = new Uint8Array(128 * 128 * 4);
        for (let i = 0; i < rgba.length; ++i) rgba[i] = next() & 255;
        const small = new Uint8Array(64 * 64 * 4);
        for (let i = 0; i < small.length; ++i) small[i] = next() & 255;
        const shorts = new Uint16Array(128 * 128);
        for (let i = 0; i < shorts.length; ++i) shorts[i] = next() & 0xffff;
        const imageBytes = new Uint8ClampedArray(128 * 128 * 4);
        for (let i = 0; i < imageBytes.length; ++i) imageBytes[i] = next() & 255;
        const smallImageBytes = new Uint8ClampedArray(64 * 64 * 4);
        for (let i = 0; i < smallImageBytes.length; ++i) smallImageBytes[i] = next() & 255;
        return { gl, rgba, small, shorts, rgb: rgba.subarray(0, 128 * 128 * 3), luminance: rgba.subarray(0, 128 * 128),
            image: new ImageData(imageBytes, 128, 128), smallImage: new ImageData(smallImageBytes, 64, 64), location: gl.getUniformLocation(program, 'u_tex') };
    },
    run(c) {
        const { gl } = c;
        const count = 24;
        let bytes = 0;
        const observed = [];
        gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
        for (let i = 0; i < count; ++i) {
            gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, false);
            gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
            gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 128, 128, 0, gl.RGBA, gl.UNSIGNED_BYTE, c.rgba);
            gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGB, 128, 128, 0, gl.RGB, gl.UNSIGNED_BYTE, c.rgb);
            gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 128, 128, 0, gl.RGBA, gl.UNSIGNED_SHORT_4_4_4_4, c.shorts);
            gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGB, 128, 128, 0, gl.RGB, gl.UNSIGNED_SHORT_5_6_5, c.shorts);
            gl.texImage2D(gl.TEXTURE_2D, 0, gl.LUMINANCE, 128, 128, 0, gl.LUMINANCE, gl.UNSIGNED_BYTE, c.luminance);
            gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 128, 128, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
            gl.texSubImage2D(gl.TEXTURE_2D, 0, 16, 16, 64, 64, gl.RGBA, gl.UNSIGNED_BYTE, c.small);
            gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, true);
            gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, c.image);
            gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, true);
            gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, c.image);
            gl.texSubImage2D(gl.TEXTURE_2D, 0, 8, 8, gl.RGBA, gl.UNSIGNED_BYTE, c.smallImage);
            bytes += 65536 + 49152 + 32768 + 32768 + 16384 + 16384 + 65536 + 65536 + 16384;
            if (i == count - 1)
                observed.push(gl.getError());
        }
        // The pass ends with a known 64 x 64 texture, drawn 1:1 to the canvas.
        gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, false);
        gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 64, 64, 0, gl.RGBA, gl.UNSIGNED_BYTE, c.small);
        gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, gl.RGBA, gl.UNSIGNED_BYTE, c.smallImage);
        gl.uniform1i(c.location, 0);
        gl.viewport(0, 0, 64, 64);
        gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
        observed.push(readBack(gl, 0, 0, 64, 64), gl.getError());
        return { bytes, observed };
    }
};

function stateContext(version) {
    const gl = makeContext(version, 32);
    const { program, vertex } = compile(gl, flatVertex, flatFragment, { a_pos: 0 });
    gl.useProgram(program);
    const buffer = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, buffer);
    gl.bufferData(gl.ARRAY_BUFFER, quadPositions, gl.STATIC_DRAW);
    gl.enableVertexAttribArray(0);
    gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
    const texture = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, texture);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 4, 4, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(64));
    const framebuffer = gl.createFramebuffer();
    gl.bindFramebuffer(gl.FRAMEBUFFER, framebuffer);
    gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, texture, 0);
    gl.bindFramebuffer(gl.FRAMEBUFFER, null);
    gl.enable(gl.BLEND);
    gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);
    gl.clearColor(0.25, 0.5, 0.75, 1);
    gl.viewport(1, 2, 20, 10);
    gl.scissor(3, 4, 5, 6);
    gl.lineWidth(1);
    gl.depthRange(0.25, 0.75);
    gl.colorMask(true, false, true, true);
    const state = { gl, program, vertex, buffer, texture, framebuffer };
    if (version == 'webgl2') {
        // A buffer to read back with getBufferSubData at both sides of the proxy's inline limit (RemoteGraphicsContextGLProxy.cpp,
        // getBufferSubDataInlineSizeLimit = 64 * KB): a read of at most 64 KB goes inline, one of more goes through shared memory.
        // COPY_READ_BUFFER, so the ARRAY_BUFFER binding the queries check is untouched.
        const next = rng(0x57a7e);
        const big = new Uint8Array(66560);
        for (let i = 0; i < big.length; ++i) big[i] = next() & 255;
        state.bigBuffer = gl.createBuffer();
        gl.bindBuffer(gl.COPY_READ_BUFFER, state.bigBuffer);
        gl.bufferData(gl.COPY_READ_BUFFER, big, gl.STATIC_READ);
        state.inlineRead = new Uint8Array(65536); // 64 KB: inline
        state.sharedRead = new Uint8Array(66560); // 65 KB: shared memory
    }
    return state;
}

shapes.StateQueries = {
    setup() { return { contexts: [stateContext('webgl'), stateContext('webgl2')] }; },
    run(c) {
        const count = 600;
        const observed = [];
        let queries = 0, bufferBytes = 0;
        for (const s of c.contexts) {
            const gl = s.gl;
            for (let i = 0; i < count; ++i) {
                const sample = i == count - 1 ? observed : [];
                sample.push(gl.getParameter(gl.BLEND_SRC_RGB), gl.getParameter(gl.BLEND_DST_RGB), gl.getParameter(gl.VIEWPORT), gl.getParameter(gl.SCISSOR_BOX),
                    gl.getParameter(gl.COLOR_CLEAR_VALUE), gl.getParameter(gl.COLOR_WRITEMASK), gl.getParameter(gl.DEPTH_RANGE), gl.getParameter(gl.LINE_WIDTH),
                    gl.getParameter(gl.ARRAY_BUFFER_BINDING) === s.buffer, gl.getParameter(gl.TEXTURE_BINDING_2D) === s.texture,
                    gl.getParameter(gl.CURRENT_PROGRAM) === s.program, gl.getParameter(gl.FRAMEBUFFER_BINDING), gl.getParameter(gl.ACTIVE_TEXTURE),
                    gl.getParameter(gl.UNPACK_ALIGNMENT), gl.getParameter(gl.CULL_FACE_MODE), gl.getParameter(gl.FRONT_FACE));
                sample.push(gl.getError(), gl.isEnabled(gl.BLEND), gl.isEnabled(gl.DEPTH_TEST), gl.isEnabled(gl.SCISSOR_TEST), gl.isBuffer(s.buffer), gl.isTexture(s.texture),
                    gl.isProgram(s.program), gl.isShader(s.vertex), gl.isFramebuffer(s.framebuffer));
                sample.push(gl.getShaderParameter(s.vertex, gl.COMPILE_STATUS), gl.getShaderParameter(s.vertex, gl.SHADER_TYPE),
                    gl.getProgramParameter(s.program, gl.LINK_STATUS), gl.getProgramParameter(s.program, gl.ACTIVE_UNIFORMS), gl.getProgramParameter(s.program, gl.ACTIVE_ATTRIBUTES),
                    gl.getProgramParameter(s.program, gl.ATTACHED_SHADERS), gl.getShaderSource(s.vertex).length);
                const uniform = gl.getActiveUniform(s.program, i & 1);
                const attribute = gl.getActiveAttrib(s.program, 0);
                sample.push(uniform.name, uniform.type, uniform.size, attribute.name, attribute.type, gl.getAttribLocation(s.program, 'a_pos'),
                    gl.getUniformLocation(s.program, 'u_color') !== null, gl.getUniformLocation(s.program, 'nonexistent'));
                sample.push(gl.getBufferParameter(gl.ARRAY_BUFFER, gl.BUFFER_SIZE), gl.getBufferParameter(gl.ARRAY_BUFFER, gl.BUFFER_USAGE),
                    gl.getTexParameter(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER), gl.getTexParameter(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S),
                    gl.getVertexAttrib(0, gl.VERTEX_ATTRIB_ARRAY_ENABLED), gl.getVertexAttrib(0, gl.VERTEX_ATTRIB_ARRAY_SIZE), gl.getVertexAttrib(0, gl.VERTEX_ATTRIB_ARRAY_TYPE),
                    gl.getVertexAttribOffset(0, gl.VERTEX_ATTRIB_ARRAY_POINTER), gl.getContextAttributes().alpha, gl.isContextLost(),
                    gl.getFramebufferAttachmentParameter(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE));
                gl.bindFramebuffer(gl.FRAMEBUFFER, s.framebuffer);
                sample.push(gl.checkFramebufferStatus(gl.FRAMEBUFFER), gl.getFramebufferAttachmentParameter(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.FRAMEBUFFER_ATTACHMENT_OBJECT_NAME) === s.texture);
                gl.bindFramebuffer(gl.FRAMEBUFFER, null);
                queries += 70;
                if (s.bigBuffer && (i % 25) == 24) {
                    // One synchronous read-back of each size every 25 iterations (24 a context a pass), over IPC two round trips.
                    gl.getBufferSubData(gl.COPY_READ_BUFFER, 0, s.inlineRead);
                    gl.getBufferSubData(gl.COPY_READ_BUFFER, 0, s.sharedRead);
                    bufferBytes += s.inlineRead.length + s.sharedRead.length;
                    if (i == count - 1)
                        observed.push(s.inlineRead, s.sharedRead, gl.getError());
                }
            }
        }
        return { bytes: queries * 16 + bufferBytes, observed };
    }
};

function churn(gl, version, i) {
    const buffer = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, buffer);
    gl.bufferData(gl.ARRAY_BUFFER, 256, gl.STATIC_DRAW);
    const kinds = [gl.isBuffer(buffer)];
    const texture = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, texture);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 4, 4, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
    kinds.push(gl.isTexture(texture));
    const framebuffer = gl.createFramebuffer();
    gl.bindFramebuffer(gl.FRAMEBUFFER, framebuffer);
    gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, texture, 0);
    kinds.push(gl.checkFramebufferStatus(gl.FRAMEBUFFER));
    const renderbuffer = gl.createRenderbuffer();
    gl.bindRenderbuffer(gl.RENDERBUFFER, renderbuffer);
    gl.renderbufferStorage(gl.RENDERBUFFER, gl.RGBA4, 8, 8);
    kinds.push(gl.getRenderbufferParameter(gl.RENDERBUFFER, gl.RENDERBUFFER_WIDTH));
    gl.bindFramebuffer(gl.FRAMEBUFFER, null);
    gl.bindRenderbuffer(gl.RENDERBUFFER, null);
    gl.bindTexture(gl.TEXTURE_2D, null);
    gl.bindBuffer(gl.ARRAY_BUFFER, null);
    gl.deleteFramebuffer(framebuffer);
    gl.deleteRenderbuffer(renderbuffer);
    gl.deleteTexture(texture);
    gl.deleteBuffer(buffer);
    kinds.push(gl.isBuffer(buffer), gl.isTexture(texture), gl.isFramebuffer(framebuffer), gl.isRenderbuffer(renderbuffer));
    if (version == 'webgl2') {
        const vertexArray = gl.createVertexArray();
        gl.bindVertexArray(vertexArray);
        const sampler = gl.createSampler();
        gl.samplerParameteri(sampler, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
        const query = gl.createQuery();
        const feedback = gl.createTransformFeedback();
        gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, feedback);
        gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, null);
        gl.bindVertexArray(null);
        kinds.push(gl.isVertexArray(vertexArray), gl.isSampler(sampler), gl.isTransformFeedback(feedback));
        gl.deleteVertexArray(vertexArray);
        gl.deleteSampler(sampler);
        gl.deleteQuery(query);
        gl.deleteTransformFeedback(feedback);
    }
    if ((i & 127) == 0) {
        const { program, vertex, fragment } = compile(gl, flatVertex, flatFragment, { a_pos: 0 });
        gl.useProgram(program);
        kinds.push(gl.getProgramParameter(program, gl.ACTIVE_UNIFORMS));
        gl.useProgram(null);
        gl.deleteProgram(program);
        gl.deleteShader(vertex);
        gl.deleteShader(fragment);
    }
    kinds.push(gl.getError());
    return kinds;
}

shapes.ObjectChurn = {
    setup() { return { contexts: [['webgl', makeContext('webgl', 16)], ['webgl2', makeContext('webgl2', 16)]] }; },
    run(c) {
        const count = 400;
        const observed = [];
        for (const [version, gl] of c.contexts) {
            for (let i = 0; i < count; ++i) {
                const kinds = churn(gl, version, i);
                if (i == count - 1)
                    observed.push(kinds);
            }
            gl.clearColor(0, 0, 0, 1);
            gl.clear(gl.COLOR_BUFFER_BIT);
            observed.push(readBack(gl, 0, 0, 1, 1));
        }
        return { bytes: count * 2 * 1200, observed };
    }
};

shapes.ReadPixels = {
    setup() {
        const gl = makeContext('webgl2', 128);
        gl.enable(gl.SCISSOR_TEST);
        for (let ty = 0; ty < 16; ++ty) {
            for (let tx = 0; tx < 16; ++tx) {
                gl.scissor(tx * 8, ty * 8, 8, 8);
                gl.clearColor(tx / 15, ty / 15, ((tx * ty) % 16) / 15, 1);
                gl.clear(gl.COLOR_BUFFER_BIT);
            }
        }
        gl.disable(gl.SCISSOR_TEST);
        const texture = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_2D, texture);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, 32, 32, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
        const framebuffer = gl.createFramebuffer();
        gl.bindFramebuffer(gl.FRAMEBUFFER, framebuffer);
        gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, texture, 0);
        gl.clearColor(1, 0.5, 0, 1);
        gl.clear(gl.COLOR_BUFFER_BIT);
        gl.bindFramebuffer(gl.FRAMEBUFFER, null);
        const pack = gl.createBuffer();
        gl.bindBuffer(gl.PIXEL_PACK_BUFFER, pack);
        gl.bufferData(gl.PIXEL_PACK_BUFFER, 128 * 128 * 4, gl.STREAM_READ);
        gl.bindBuffer(gl.PIXEL_PACK_BUFFER, null);
        return { gl, framebuffer, pack, whole: new Uint8Array(128 * 128 * 4), part: new Uint8Array(37 * 29 * 4), edge: new Uint8Array(40 * 40 * 4).fill(0x55),
            fromTexture: new Uint8Array(32 * 32 * 4), packed: new Uint8Array(128 * 128 * 4) };
    },
    run(c) {
        const { gl } = c;
        const count = 40;
        let bytes = 0;
        const observed = [];
        for (let i = 0; i < count; ++i) {
            gl.pixelStorei(gl.PACK_ALIGNMENT, 4);
            gl.readPixels(0, 0, 128, 128, gl.RGBA, gl.UNSIGNED_BYTE, c.whole);
            gl.pixelStorei(gl.PACK_ALIGNMENT, 1);
            gl.readPixels(13, 7, 37, 29, gl.RGBA, gl.UNSIGNED_BYTE, c.part);
            gl.readPixels(-10, 100, 40, 40, gl.RGBA, gl.UNSIGNED_BYTE, c.edge);
            gl.bindFramebuffer(gl.FRAMEBUFFER, c.framebuffer);
            gl.readPixels(0, 0, 32, 32, gl.RGBA, gl.UNSIGNED_BYTE, c.fromTexture);
            gl.bindFramebuffer(gl.FRAMEBUFFER, null);
            gl.bindBuffer(gl.PIXEL_PACK_BUFFER, c.pack);
            gl.readPixels(0, 0, 128, 128, gl.RGBA, gl.UNSIGNED_BYTE, 0);
            gl.getBufferSubData(gl.PIXEL_PACK_BUFFER, 0, c.packed);
            gl.bindBuffer(gl.PIXEL_PACK_BUFFER, null);
            bytes += 65536 + 4292 + 6400 + 4096 + 65536;
            if (i == count - 1) {
                observed.push(c.whole, c.part, c.edge, c.fromTexture, c.packed, gl.getError());
                gl.readPixels(0, 0, 4, 4, gl.RGBA, gl.UNSIGNED_SHORT_5_6_5, new Uint16Array(16));
                observed.push(gl.getError());
                gl.readPixels(0, 0, 4, 4, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(8));
                observed.push(gl.getError());
            }
        }
        return { bytes, observed };
    }
};

// A run through what the conformance suites do, in their order: attributes and the error queue, invalid arguments of
// every kind, shaders that do not compile, framebuffer completeness, instancing, uniform blocks, transform feedback,
// blits, and a context lost on purpose; on a fresh context of each version in every pass.
function invalidCalls(gl, observed) {
    const errorAfter = (call) => { call(); observed.push(gl.getError()); };
    const buffer = gl.createBuffer();
    errorAfter(() => gl.bindBuffer(0x1234, buffer));
    errorAfter(() => gl.bufferData(gl.ARRAY_BUFFER, 16, gl.STATIC_DRAW)); // no buffer bound
    gl.bindBuffer(gl.ARRAY_BUFFER, buffer);
    errorAfter(() => gl.bufferData(gl.ARRAY_BUFFER, -1, gl.STATIC_DRAW));
    errorAfter(() => gl.bufferData(gl.ARRAY_BUFFER, 16, 0x1234));
    errorAfter(() => gl.bufferSubData(gl.ARRAY_BUFFER, 8, new Uint8Array(64)));
    errorAfter(() => gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 4, 4, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(3))); // no texture bound
    errorAfter(() => gl.drawArrays(gl.TRIANGLES, 0, -1));
    errorAfter(() => gl.drawArrays(0x1234, 0, 3));
    errorAfter(() => gl.enable(0x1234));
    errorAfter(() => gl.vertexAttribPointer(0, 5, gl.FLOAT, false, 0, 0));
    errorAfter(() => gl.vertexAttribPointer(99999, 2, gl.FLOAT, false, 0, 0));
    errorAfter(() => gl.uniform1f(gl.getUniformLocation(gl.createProgram(), 'x'), 1)); // an unlinked program
    errorAfter(() => gl.useProgram(gl.createProgram())); // not linked
    errorAfter(() => gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(3)));
    errorAfter(() => gl.copyTexImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 0, 0, 4, 4, 1));
    errorAfter(() => gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, null, 0));
    errorAfter(() => gl.deleteBuffer(buffer));
    errorAfter(() => gl.bindBuffer(gl.ARRAY_BUFFER, buffer)); // a deleted object is bindable only in the sense that it is an error
    errorAfter(() => gl.getParameter(0x1234));
    observed.push(gl.getShaderPrecisionFormat(gl.FRAGMENT_SHADER, gl.HIGH_FLOAT) !== null);
    const bad = gl.createShader(gl.FRAGMENT_SHADER);
    gl.shaderSource(bad, 'void main() { gl_FragColor = nothing; }');
    gl.compileShader(bad);
    observed.push(gl.getShaderParameter(bad, gl.COMPILE_STATUS), gl.getShaderInfoLog(bad).length > 0, gl.getError());
    const program = gl.createProgram();
    gl.attachShader(program, bad);
    gl.linkProgram(program);
    observed.push(gl.getProgramParameter(program, gl.LINK_STATUS), gl.getError());
}

function framebuffers(gl, observed) {
    const framebuffer = gl.createFramebuffer();
    gl.bindFramebuffer(gl.FRAMEBUFFER, framebuffer);
    observed.push(gl.checkFramebufferStatus(gl.FRAMEBUFFER)); // missing attachment
    const renderbuffer = gl.createRenderbuffer();
    gl.bindRenderbuffer(gl.RENDERBUFFER, renderbuffer);
    gl.renderbufferStorage(gl.RENDERBUFFER, gl.RGBA4, 16, 16);
    gl.framebufferRenderbuffer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.RENDERBUFFER, renderbuffer);
    observed.push(gl.checkFramebufferStatus(gl.FRAMEBUFFER));
    gl.clearColor(1, 0, 0, 1);
    gl.clear(gl.COLOR_BUFFER_BIT);
    observed.push(readBack(gl, 0, 0, 2, 2), gl.getError());
    const texture = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, texture);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 7, 5, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
    gl.generateMipmap(gl.TEXTURE_2D);
    observed.push(gl.getError(), gl.getTexParameter(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER)); // NPOT: an error in WebGL 1, fine in WebGL 2
    gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, texture, 0);
    observed.push(gl.checkFramebufferStatus(gl.FRAMEBUFFER));
    gl.framebufferRenderbuffer(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.RENDERBUFFER, renderbuffer); // a colour format as depth
    observed.push(gl.checkFramebufferStatus(gl.FRAMEBUFFER), gl.getError());
    gl.bindFramebuffer(gl.FRAMEBUFFER, null);
}

function webgl2Features(gl, observed) {
    const vertex = `#version 300 es
        in vec2 a_pos; in float a_offset; out float v_out;
        void main() { v_out = a_pos.x + a_offset + float(gl_InstanceID); gl_Position = vec4(a_pos * 0.25 + vec2(float(gl_InstanceID) * 0.25 - 0.5, 0.0), 0.0, 1.0); }`;
    const fragment = `#version 300 es
        precision mediump float;
        layout(std140) uniform Block { vec4 color; };
        out vec4 o_color;
        void main() { o_color = color; }`;
    const make = (feedback) => {
        const gl2 = gl;
        const vs = gl2.createShader(gl2.VERTEX_SHADER); gl2.shaderSource(vs, vertex); gl2.compileShader(vs);
        const fs = gl2.createShader(gl2.FRAGMENT_SHADER); gl2.shaderSource(fs, fragment); gl2.compileShader(fs);
        const program = gl2.createProgram();
        gl2.attachShader(program, vs); gl2.attachShader(program, fs);
        gl2.bindAttribLocation(program, 0, 'a_pos'); gl2.bindAttribLocation(program, 1, 'a_offset');
        if (feedback) gl2.transformFeedbackVaryings(program, ['v_out'], gl2.INTERLEAVED_ATTRIBS);
        gl2.linkProgram(program);
        if (!gl2.getProgramParameter(program, gl2.LINK_STATUS)) throw new Error('link: ' + gl2.getProgramInfoLog(program));
        return program;
    };
    const program = make(true);
    gl.useProgram(program);
    const vertexArray = gl.createVertexArray();
    gl.bindVertexArray(vertexArray);
    const positions = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, positions);
    gl.bufferData(gl.ARRAY_BUFFER, quadPositions, gl.STATIC_DRAW);
    gl.enableVertexAttribArray(0);
    gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
    const offsets = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, offsets);
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([1, 2, 3, 4]), gl.STATIC_DRAW);
    gl.enableVertexAttribArray(1);
    gl.vertexAttribPointer(1, 1, gl.FLOAT, false, 0, 0);
    gl.vertexAttribDivisor(1, 0);
    const block = gl.createBuffer();
    gl.bindBuffer(gl.UNIFORM_BUFFER, block);
    gl.bufferData(gl.UNIFORM_BUFFER, new Float32Array([0, 1, 0, 1]), gl.STATIC_DRAW);
    const index = gl.getUniformBlockIndex(program, 'Block');
    gl.uniformBlockBinding(program, index, 2);
    gl.bindBufferBase(gl.UNIFORM_BUFFER, 2, block);
    observed.push(index, gl.getActiveUniformBlockParameter(program, index, gl.UNIFORM_BLOCK_DATA_SIZE), gl.getActiveUniformBlockName(program, index));
    // Transform feedback capture of four instances' outputs, rasteriser discarded.
    const capture = gl.createBuffer();
    gl.bindBuffer(gl.TRANSFORM_FEEDBACK_BUFFER, capture);
    gl.bufferData(gl.TRANSFORM_FEEDBACK_BUFFER, 4 * 4 * 4, gl.STATIC_READ);
    const feedback = gl.createTransformFeedback();
    gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, feedback);
    gl.bindBufferBase(gl.TRANSFORM_FEEDBACK_BUFFER, 0, capture);
    gl.enable(gl.RASTERIZER_DISCARD);
    gl.beginTransformFeedback(gl.POINTS);
    gl.drawArraysInstanced(gl.POINTS, 0, 4, 1);
    gl.endTransformFeedback();
    gl.disable(gl.RASTERIZER_DISCARD);
    gl.bindTransformFeedback(gl.TRANSFORM_FEEDBACK, null);
    const captured = new Float32Array(4);
    gl.getBufferSubData(gl.TRANSFORM_FEEDBACK_BUFFER, 0, captured);
    observed.push(captured, gl.getError());
    // Instanced drawing into a multisampled renderbuffer, blitted to a texture.
    const colorBuffer = gl.createRenderbuffer();
    gl.bindRenderbuffer(gl.RENDERBUFFER, colorBuffer);
    gl.renderbufferStorageMultisample(gl.RENDERBUFFER, 4, gl.RGBA8, 16, 16);
    const drawFramebuffer = gl.createFramebuffer();
    gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER, drawFramebuffer);
    gl.framebufferRenderbuffer(gl.DRAW_FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.RENDERBUFFER, colorBuffer);
    const texture = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, texture);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, 16, 16, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
    const readFramebuffer = gl.createFramebuffer();
    gl.bindFramebuffer(gl.READ_FRAMEBUFFER, readFramebuffer);
    gl.framebufferTexture2D(gl.READ_FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, texture, 0);
    gl.viewport(0, 0, 16, 16);
    gl.clearBufferfv(gl.COLOR, 0, [0, 0, 0, 1]);
    gl.drawArraysInstanced(gl.TRIANGLE_STRIP, 0, 4, 4);
    observed.push(gl.checkFramebufferStatus(gl.DRAW_FRAMEBUFFER), gl.checkFramebufferStatus(gl.READ_FRAMEBUFFER));
    gl.bindFramebuffer(gl.READ_FRAMEBUFFER, drawFramebuffer);
    gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER, readFramebuffer);
    gl.blitFramebuffer(0, 0, 16, 16, 0, 0, 16, 16, gl.COLOR_BUFFER_BIT, gl.NEAREST);
    gl.bindFramebuffer(gl.READ_FRAMEBUFFER, readFramebuffer);
    observed.push(gl.getError(), readBack(gl, 0, 0, 16, 16));
    gl.bindFramebuffer(gl.FRAMEBUFFER, null);
    gl.bindVertexArray(null);
    // A 2D array texture.
    const layers = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D_ARRAY, layers);
    gl.texImage3D(gl.TEXTURE_2D_ARRAY, 0, gl.RGBA8, 4, 4, 3, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(4 * 4 * 3 * 4).fill(7));
    gl.texSubImage3D(gl.TEXTURE_2D_ARRAY, 0, 0, 0, 1, 2, 2, 1, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(16).fill(9));
    observed.push(gl.getError(), gl.getInternalformatParameter(gl.RENDERBUFFER, gl.RGBA8, gl.SAMPLES).length > 0);
}

function lostContext(type, observed) {
    const gl = makeContext(type, 8);
    const extension = gl.getExtension('WEBGL_lose_context');
    observed.push(extension !== null, gl.isContextLost());
    extension.loseContext();
    observed.push(gl.isContextLost(), gl.getError(), gl.createBuffer(), gl.getParameter(gl.VIEWPORT), gl.isEnabled(gl.BLEND), gl.checkFramebufferStatus(gl.FRAMEBUFFER));
    gl.clear(gl.COLOR_BUFFER_BIT);
    observed.push(gl.getError());
}

shapes.ConformanceMix = {
    setup() { return { }; },
    run(c) {
        const observed = [];
        let calls = 0;
        for (const type of ['webgl', 'webgl2']) {
            const gl = makeContext(type, 32);
            const attributesOut = gl.getContextAttributes();
            observed.push(attributesOut.alpha, attributesOut.antialias, attributesOut.depth, attributesOut.stencil, attributesOut.premultipliedAlpha, attributesOut.preserveDrawingBuffer,
                gl.getError(), gl.isContextLost(), gl.drawingBufferWidth, gl.drawingBufferHeight, gl.getExtension('NOT_AN_EXTENSION'), gl.getSupportedExtensions().includes('WEBGL_lose_context'));
            invalidCalls(gl, observed);
            framebuffers(gl, observed);
            if (type == 'webgl2')
                webgl2Features(gl, observed);
            observed.push(gl.getError());
            gl.getExtension('WEBGL_lose_context').loseContext(); // the page may hold 16 contexts; each pass makes four
            lostContext(type, observed);
            calls += 220;
        }
        return { bytes: calls * 32, observed };
    }
};

// PNGs of 32 x 32 noise, one of each kind the extractor meets: 8-bit RGBA, 16-bit RGB, gray and RGBA, and an 8-bit
// indexed one with transparency.
const pngs = {
    rgba8: 'data:image/png;base64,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',
    rgb16: 'data:image/png;base64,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',
    gray16: 'data:image/png;base64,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',
    rgba16: 'data:image/png;base64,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',
    indexed: 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAMAAABEpIrGAAAAMFBMVEUAAAAlWzVKtmpvEZ+UbNS5xwneIj4DfXMo2KhNM91yjhKX6Ue8RHzhn7EG+uYrVRvDB49hAAAAEHRSTlP/79/Pv6+fj39vX08/Lx8Ph+glhwAAAkRJREFUeNoNkwkKACEIRTX3/f63nYEgEi17/wv0hkAl7RllBt3byUsZfrASCKDU1iyWCMLzeHt9niuzgLFDZ8g+Bn+5sICRcVbZy5IUcBC7y84VyZXOMGqggWdsp9UK+thqSeOty3N4JH8kHnCwjw08C0AmzDSBrrN7RILinFlHDFcXnm/q4Uu9rQJGckfuW7yCPnmHz+vPF3wDtgIPKngYOAmcssUeNf0lpc1Uen/WkwtSTRAD6cHt2kjJigubPSzBFUcELF0ijCEzuckt9W6T/zPkOQ57ZRHIW8gXGM84Ktdb2KvjoOjHfXBLhUkSxq/CtUR0ZlnBXEMF8opXxr3h2nV3xAgABrj7h3AKtD+lNugZZUGVcHrNgPCKfxJQ/vM6Fa8Vmv+6HBFrGDZJv0ZG4f6bYD9GNtN+bkSQPou7hl1/vfGCwrtO0LWM/fcmc973mCEh6UeK+L/gej31u+iHDZs71Duc+8zxV6IQ9ac46gC8ITBO7Hn8Xsv9EeJU0r/3gw56pfNLhZYriNgyVvaUW3AUYqJe/6JzMXuATP4YX5YqOsWA4nFQp/z5R30Zbsk5pKb5E4MnvBctKrt//q6Ix0Noi/q1/MlHmv7O0vFi4yGkMAgSK7gsgppfEakywTi09oHURRtreW0JjhJUv0umNKp+C2xJe6ptyv5eEKmXmOgixHKF2kMJcwb/WgdMKLDsmIW73/kv9rmDGUq+vL9tZZt/NMQnQiPXDvQI/mEfVoWf0u+s+E8vmcP/yYcTUze+M9wPrJwd1VWGdOgAAAAASUVORK5CYII=',
};

shapes.ImageSourceUploads = {
    setup() {
        const gl = makeContext('webgl', 32);
        const { program } = compile(gl, 'attribute vec2 a_pos; varying vec2 v_uv; void main() { v_uv = a_pos * 0.5 + 0.5; gl_Position = vec4(a_pos, 0.0, 1.0); }',
            'precision mediump float; uniform sampler2D u_tex; varying vec2 v_uv; void main() { gl_FragColor = texture2D(u_tex, v_uv); }', { a_pos: 0 });
        gl.useProgram(program);
        const buffer = gl.createBuffer();
        gl.bindBuffer(gl.ARRAY_BUFFER, buffer);
        gl.bufferData(gl.ARRAY_BUFFER, quadPositions, gl.STATIC_DRAW);
        gl.enableVertexAttribArray(0);
        gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
        const texture = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_2D, texture);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
        gl.uniform1i(gl.getUniformLocation(program, 'u_tex'), 0);
        gl.viewport(0, 0, 32, 32);
        const canvas = document.createElement('canvas');
        canvas.width = 32;
        canvas.height = 32;
        const context = canvas.getContext('2d');
        const colors = ['rgba(255, 0, 0, 1)', 'rgba(0, 255, 0, 0.5)', 'rgba(0, 0, 255, 0.25)', 'rgba(255, 255, 0, 0.75)'];
        for (let i = 0; i < 4; ++i) {
            context.fillStyle = colors[i];
            context.fillRect((i & 1) * 16, (i >> 1) * 16, 16, 16);
        }
        const images = Object.keys(pngs).map((name) => { const image = new Image(); image.src = pngs[name]; return image; });
        const state = { gl, canvas, images, sources: [], bitmaps: [] };
        // Decoded images and ImageBitmaps exist only after the page's tasks have run: bench.setup answers "pending".
        state.ready = Promise.all(images.map((image) => image.decode()))
            .then(() => Promise.all([createImageBitmap(canvas), createImageBitmap(images[0]), createImageBitmap(images[3])]))
            .then((bitmaps) => {
                state.bitmaps = bitmaps;
                state.sources = [canvas, ...bitmaps, ...images];
                // One untimed pass of every source, so the first timed pass finds each decoded and each path warm.
                for (const source of state.sources)
                    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, source);
                gl.getError();
            });
        return state;
    },
    run(c) {
        const { gl } = c;
        const count = 6;
        let bytes = 0;
        const observed = [];
        for (let i = 0; i < count; ++i) {
            for (const flip of [false, true]) {
                gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, flip);
                for (const premultiply of [false, true]) {
                    gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, premultiply);
                    for (const source of c.sources) {
                        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, source);
                        bytes += 32 * 32 * 4;
                    }
                    gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, gl.RGBA, gl.UNSIGNED_BYTE, c.canvas);
                    gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, gl.RGBA, gl.UNSIGNED_BYTE, c.images[2]);
                    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGB, gl.RGB, gl.UNSIGNED_BYTE, c.images[3]);
                    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_SHORT_4_4_4_4, c.canvas);
                    bytes += 4 * 32 * 32 * 4;
                }
            }
            if (i == count - 1)
                observed.push(gl.getError());
        }
        // What each source leaves in the texture, drawn 1:1 to the canvas, for the two extreme settings.
        for (const [flip, premultiply] of [[false, false], [true, true]]) {
            gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, flip);
            gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, premultiply);
            for (const source of c.sources) {
                gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, source);
                gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
                observed.push(readBack(gl, 0, 0, 32, 32), gl.getError());
            }
        }
        gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, false);
        gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
        return { bytes, observed };
    }
};

// What a result is, for values that are the driver's: its kind and length, never the number.
function kind(value) {
    if (value === null || value === undefined)
        return String(value);
    if (ArrayBuffer.isView(value))
        return value.constructor.name + value.length;
    if (Array.isArray(value))
        return 'Array' + value.length;
    return typeof value;
}

const queryVertex = 'attribute vec2 a_pos; void main() { gl_Position = vec4(a_pos, 0.0, 1.0); }';
const queryFragment = `precision highp float; precision highp int;
    uniform float u_f; uniform vec2 u_v2; uniform vec3 u_v3; uniform vec4 u_v4[4]; uniform float u_fa[3];
    uniform mat2 u_m2; uniform mat3 u_m3; uniform mat4 u_m4; uniform int u_i; uniform ivec3 u_i3;
    uniform bool u_b; uniform bvec2 u_b2; uniform sampler2D u_tex;
    struct S { float a; vec2 b; }; uniform S u_s;
    void main() {
        vec4 c = u_v4[0] + u_v4[1] + u_v4[2] + u_v4[3] + u_m4 * u_v4[0] + texture2D(u_tex, u_v2);
        c.xy += u_v2 + u_m2 * u_v2 + u_s.b + vec2(u_s.a);
        c.xyz += u_v3 + u_m3 * u_v3;
        c.w += u_f + u_fa[0] + u_fa[1] + u_fa[2] + float(u_i + u_i3.x + u_i3.y + u_i3.z) + (u_b ? 1.0 : 0.0) + (u_b2.x ? 1.0 : 0.0) + (u_b2.y ? 1.0 : 0.0);
        gl_FragColor = c;
    }`;

function queryContext(version) {
    const gl = makeContext(version, 32);
    const { program } = compile(gl, queryVertex, queryFragment, { a_pos: 0 });
    gl.useProgram(program);
    const buffer = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, buffer);
    gl.bufferData(gl.ARRAY_BUFFER, quadPositions, gl.STATIC_DRAW);
    gl.enableVertexAttribArray(0);
    gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
    gl.vertexAttrib4f(1, 0.5, 0.25, 0.125, 1);
    const location = (name) => gl.getUniformLocation(program, name);
    const uniforms = ['u_f', 'u_v2', 'u_v3', 'u_v4', 'u_v4[2]', 'u_fa', 'u_fa[1]', 'u_m2', 'u_m3', 'u_m4', 'u_i', 'u_i3', 'u_b', 'u_b2', 'u_tex', 'u_s.a', 'u_s.b'].map(location);
    gl.uniform1f(location('u_f'), 1.5);
    gl.uniform2f(location('u_v2'), 0.25, 0.5);
    gl.uniform3f(location('u_v3'), 1, 2, 3);
    gl.uniform4fv(location('u_v4'), new Float32Array(16).map((v, i) => i / 4));
    gl.uniform1fv(location('u_fa'), [7, 8, 9]);
    gl.uniformMatrix2fv(location('u_m2'), false, [1, 2, 3, 4]);
    gl.uniformMatrix3fv(location('u_m3'), false, [1, 2, 3, 4, 5, 6, 7, 8, 9]);
    gl.uniformMatrix4fv(location('u_m4'), false, identity(2));
    gl.uniform1i(location('u_i'), -5);
    gl.uniform3i(location('u_i3'), 1, -2, 3);
    gl.uniform1i(location('u_b'), 1);
    gl.uniform2i(location('u_b2'), 1, 0);
    gl.uniform1i(location('u_tex'), 0);
    gl.uniform1f(location('u_s.a'), 0.75);
    gl.uniform2f(location('u_s.b'), 0.5, 0.125);
    const texture = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, texture);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 2, 2, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(16));
    const state = { gl, version, program, buffer, texture, uniforms, extensions: { } };
    gl.enable(gl.BLEND);
    gl.blendColor(0.25, 0.5, 0.75, 1);
    gl.stencilFunc(gl.EQUAL, 3, 0xf0);
    gl.sampleCoverage(0.5, true);
    gl.hint(gl.GENERATE_MIPMAP_HINT, gl.NICEST);
    gl.viewport(1, 2, 20, 10);
    if (version == 'webgl2') {
        // A query that has ended and been drawn into, whose result the page's tasks make available.
        const query = gl.createQuery();
        gl.beginQuery(gl.ANY_SAMPLES_PASSED, query);
        gl.viewport(0, 0, 32, 32);
        gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
        gl.endQuery(gl.ANY_SAMPLES_PASSED);
        gl.viewport(1, 2, 20, 10);
        state.query = query;
    }
    // The timer query extension, where the machine has it: a query ended and waited for.
    const timer = gl.getExtension(version == 'webgl2' ? 'EXT_disjoint_timer_query_webgl2' : 'EXT_disjoint_timer_query');
    state.timer = timer;
    if (timer) {
        if (version == 'webgl2') {
            state.timerQuery = gl.createQuery();
            gl.beginQuery(timer.TIME_ELAPSED_EXT, state.timerQuery);
            gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
            gl.endQuery(timer.TIME_ELAPSED_EXT);
        } else {
            state.timerQuery = timer.createQueryEXT();
            timer.beginQueryEXT(timer.TIME_ELAPSED_EXT, state.timerQuery);
            gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
            timer.endQueryEXT(timer.TIME_ELAPSED_EXT);
        }
    }
    gl.getError();
    return state;
}

function queryAvailable(s) {
    const gl = s.gl;
    if (s.query && !gl.getQueryParameter(s.query, gl.QUERY_RESULT_AVAILABLE))
        return false;
    if (s.timer && s.timerQuery) {
        const available = s.version == 'webgl2' ? gl.getQueryParameter(s.timerQuery, gl.QUERY_RESULT_AVAILABLE) : s.timer.getQueryObjectEXT(s.timerQuery, s.timer.QUERY_RESULT_AVAILABLE_EXT);
        if (!available)
            return false;
    }
    return true;
}

shapes.QueryMix = {
    setup() {
        const state = { contexts: [queryContext('webgl'), queryContext('webgl2')] };
        let attempts = 0;
        state.ready = new Promise((resolve, reject) => {
            const poll = () => {
                if (state.contexts.every(queryAvailable))
                    resolve();
                else if (++attempts > 2000)
                    reject(new Error('a query never became available'));
                else
                    setTimeout(poll, 1);
            };
            poll();
        });
        return state;
    },
    run(c) {
        const count = 100;
        const observed = [];
        let queries = 0;
        const stateNames = ['BLEND', 'BLEND_SRC_RGB', 'BLEND_DST_ALPHA', 'BLEND_EQUATION_RGB', 'BLEND_COLOR', 'VIEWPORT', 'SCISSOR_BOX', 'COLOR_CLEAR_VALUE', 'COLOR_WRITEMASK',
            'DEPTH_RANGE', 'DEPTH_FUNC', 'DEPTH_WRITEMASK', 'DEPTH_TEST', 'STENCIL_FUNC', 'STENCIL_REF', 'STENCIL_VALUE_MASK', 'STENCIL_WRITEMASK', 'CULL_FACE', 'CULL_FACE_MODE',
            'FRONT_FACE', 'POLYGON_OFFSET_FILL', 'SAMPLE_COVERAGE_VALUE', 'SAMPLE_COVERAGE_INVERT', 'LINE_WIDTH', 'PACK_ALIGNMENT', 'UNPACK_ALIGNMENT', 'UNPACK_FLIP_Y_WEBGL',
            'UNPACK_PREMULTIPLY_ALPHA_WEBGL', 'UNPACK_COLORSPACE_CONVERSION_WEBGL', 'ACTIVE_TEXTURE', 'GENERATE_MIPMAP_HINT', 'ARRAY_BUFFER_BINDING', 'ELEMENT_ARRAY_BUFFER_BINDING',
            'CURRENT_PROGRAM', 'TEXTURE_BINDING_2D', 'TEXTURE_BINDING_CUBE_MAP', 'FRAMEBUFFER_BINDING', 'RENDERBUFFER_BINDING'];
        const webgl2Names = ['VERTEX_ARRAY_BINDING', 'READ_FRAMEBUFFER_BINDING', 'DRAW_FRAMEBUFFER_BINDING', 'UNPACK_ROW_LENGTH', 'UNPACK_IMAGE_HEIGHT', 'PACK_ROW_LENGTH',
            'TEXTURE_BINDING_3D', 'TEXTURE_BINDING_2D_ARRAY', 'COPY_READ_BUFFER_BINDING', 'UNIFORM_BUFFER_BINDING', 'TRANSFORM_FEEDBACK_BINDING', 'SAMPLER_BINDING', 'READ_BUFFER'];
        // The driver's own numbers: only their kind is observed.
        const limitNames = ['MAX_TEXTURE_SIZE', 'MAX_VIEWPORT_DIMS', 'MAX_VERTEX_ATTRIBS', 'MAX_VARYING_VECTORS', 'MAX_VERTEX_UNIFORM_VECTORS', 'MAX_FRAGMENT_UNIFORM_VECTORS',
            'MAX_COMBINED_TEXTURE_IMAGE_UNITS', 'MAX_RENDERBUFFER_SIZE', 'ALIASED_LINE_WIDTH_RANGE', 'ALIASED_POINT_SIZE_RANGE', 'SUBPIXEL_BITS', 'RED_BITS', 'VERSION',
            'SHADING_LANGUAGE_VERSION', 'VENDOR', 'RENDERER', 'COMPRESSED_TEXTURE_FORMATS', 'IMPLEMENTATION_COLOR_READ_FORMAT', 'IMPLEMENTATION_COLOR_READ_TYPE'];
        const webgl2Limits = ['MAX_3D_TEXTURE_SIZE', 'MAX_ARRAY_TEXTURE_LAYERS', 'MAX_DRAW_BUFFERS', 'MAX_COLOR_ATTACHMENTS', 'MAX_SAMPLES', 'MAX_UNIFORM_BUFFER_BINDINGS',
            'MAX_TRANSFORM_FEEDBACK_SEPARATE_ATTRIBS', 'MAX_ELEMENT_INDEX', 'MAX_SERVER_WAIT_TIMEOUT', 'MIN_PROGRAM_TEXEL_OFFSET', 'MAX_PROGRAM_TEXEL_OFFSET'];
        const attribNames = ['VERTEX_ATTRIB_ARRAY_ENABLED', 'VERTEX_ATTRIB_ARRAY_SIZE', 'VERTEX_ATTRIB_ARRAY_STRIDE', 'VERTEX_ATTRIB_ARRAY_TYPE', 'VERTEX_ATTRIB_ARRAY_NORMALIZED',
            'VERTEX_ATTRIB_ARRAY_BUFFER_BINDING', 'CURRENT_VERTEX_ATTRIB'];
        const extensionNames = ['OES_standard_derivatives', 'OES_texture_float', 'OES_element_index_uint', 'OES_vertex_array_object', 'WEBGL_lose_context', 'WEBGL_debug_renderer_info',
            'EXT_texture_filter_anisotropic', 'ANGLE_instanced_arrays', 'EXT_color_buffer_float', 'WEBGL_compressed_texture_s3tc', 'NOT_AN_EXTENSION'];
        for (const s of c.contexts) {
            const gl = s.gl;
            const webgl2 = s.version == 'webgl2';
            const maxAttribs = gl.getParameter(gl.MAX_VERTEX_ATTRIBS);
            const attribIndices = [0, 1, maxAttribs - 1];
            const names = webgl2 ? stateNames.concat(webgl2Names) : stateNames;
            for (let i = 0; i < count; ++i) {
                const sample = i == count - 1 ? observed : [];
                // getParameter: the state the page set, then the driver's limits by kind.
                for (const name of names)
                    sample.push(gl.getParameter(gl[name]));
                for (const name of webgl2 ? limitNames.concat(webgl2Limits) : limitNames)
                    sample.push(kind(gl.getParameter(gl[name])));
                // An invalid pname, and an extension's before and after getExtension.
                sample.push(gl.getParameter(0x1234), gl.getError());
                queries += names.length + limitNames.length + 2;
                // getUniform of every kind of uniform.
                for (const location of s.uniforms)
                    sample.push(gl.getUniform(s.program, location));
                sample.push(gl.getError());
                queries += s.uniforms.length + 1;
                // getVertexAttrib at three indices, and the offset.
                for (const index of attribIndices) {
                    for (const name of attribNames)
                        sample.push(gl.getVertexAttrib(index, gl[name]));
                    if (webgl2)
                        sample.push(gl.getVertexAttrib(index, gl.VERTEX_ATTRIB_ARRAY_INTEGER), gl.getVertexAttrib(index, gl.VERTEX_ATTRIB_ARRAY_DIVISOR));
                    sample.push(gl.getVertexAttribOffset(index, gl.VERTEX_ATTRIB_ARRAY_POINTER));
                }
                sample.push(gl.getVertexAttrib(maxAttribs, gl.VERTEX_ATTRIB_ARRAY_ENABLED), gl.getError());
                queries += attribIndices.length * (attribNames.length + 1 + (webgl2 ? 2 : 0)) + 2;
                // getExtension of the names, present or not, and the supported list now and then.
                for (const name of extensionNames) {
                    const extension = gl.getExtension(name);
                    sample.push(kind(extension));
                    s.extensions[name] = extension;
                }
                if ((i & 7) == 0) {
                    const supported = gl.getSupportedExtensions();
                    sample.push(supported.length > 0, supported.includes('WEBGL_lose_context'));
                }
                if (s.extensions.WEBGL_debug_renderer_info)
                    sample.push(kind(gl.getParameter(s.extensions.WEBGL_debug_renderer_info.UNMASKED_RENDERER_WEBGL)));
                if (s.extensions.EXT_texture_filter_anisotropic)
                    sample.push(kind(gl.getParameter(s.extensions.EXT_texture_filter_anisotropic.MAX_TEXTURE_MAX_ANISOTROPY_EXT)));
                queries += extensionNames.length + 3;
                // getQuery* on WebGL 2, and the timer extension's where the machine has it.
                if (webgl2) {
                    sample.push(gl.getQuery(gl.ANY_SAMPLES_PASSED, gl.CURRENT_QUERY), gl.getQuery(gl.TRANSFORM_FEEDBACK_PRIMITIVES_WRITTEN, gl.CURRENT_QUERY),
                        gl.getQueryParameter(s.query, gl.QUERY_RESULT_AVAILABLE), gl.getQueryParameter(s.query, gl.QUERY_RESULT), gl.isQuery(s.query), gl.getError());
                    queries += 6;
                }
                if (s.timer && s.timerQuery) {
                    if (webgl2)
                        sample.push(kind(gl.getQueryParameter(s.timerQuery, gl.QUERY_RESULT)), gl.getQueryParameter(s.timerQuery, gl.QUERY_RESULT_AVAILABLE));
                    else
                        sample.push(kind(s.timer.getQueryObjectEXT(s.timerQuery, s.timer.QUERY_RESULT_EXT)), s.timer.getQueryObjectEXT(s.timerQuery, s.timer.QUERY_RESULT_AVAILABLE_EXT),
                            kind(s.timer.getQueryEXT(s.timer.TIME_ELAPSED_EXT, s.timer.QUERY_COUNTER_BITS_EXT)), s.timer.isQueryEXT(s.timerQuery));
                    queries += 4;
                }
                sample.push(gl.getError());
            }
        }
        return { bytes: queries * 16, observed };
    }
};

function ensure(name) {
    if (!shapes[name])
        throw new Error('no shape ' + name);
    if (!current || current.name != name)
        throw new Error('set up ' + (current ? current.name : 'nothing') + ', not ' + name);
    if (current.pending)
        throw new Error('setup of ' + name + ' has not finished');
    return current;
}

return {
    setup(name) {
        try {
            if (!shapes[name])
                throw new Error('no shape ' + name);
            current = { name, state: shapes[name].setup(), pending: false, failure: null };
            if (!current.state.ready)
                return 'ok';
            // A shape that waits for the page's tasks (decodes, queries): the host spins the run loop and asks ready().
            const entry = current;
            entry.pending = true;
            entry.state.ready.then(() => { entry.pending = false; }, (error) => { entry.pending = false; entry.failure = error; });
            return 'pending';
        } catch (error) {
            return 'error: setup ' + name + ': ' + error + ' ' + (error.stack || '');
        }
    },
    ready() {
        if (!current)
            return 'error: no setup';
        if (current.pending)
            return 'pending';
        return current.failure ? 'error: setup ' + current.name + ': ' + current.failure + ' ' + (current.failure.stack || '') : 'ok';
    },
    run(name, pass) {
        try {
            const entry = ensure(name);
            const start = performance.now();
            const result = shapes[name].run(entry.state);
            const milliseconds = performance.now() - start;
            const hash = new Hash();
            for (const value of result.observed)
                hash.value(value);
            return milliseconds + '|' + result.bytes + '|' + hash.hex();
        } catch (error) {
            return 'error: ' + name + ' pass ' + pass + ': ' + error + ' ' + (error.stack || '');
        }
    }
};

})();
)WEBGLBENCH"_s;

} // namespace TestWebKitAPI::WebGLBenchInputs
