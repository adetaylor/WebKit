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

// The page ProcessIPCBench loads. Every shape is a function of `bench.shapes` taking the pass number and returning
// { ms, bytes, checksum }: `ms` is the time of the calls that cross a process boundary alone (building the inputs and
// hashing the outputs are outside it), `bytes` what one pass sends and receives, `checksum` a 64-bit digest, as 16 hex
// digits, of what the page observed (the first pass only: later passes return an empty one). `setup` runs once before
// the first pass. The web process talks to the UI process through the UI delegate (confirm and prompt, which are
// synchronous messages) and a script message handler with a reply (an asynchronous message with a reply), and to the
// GPU process through a 2D canvas (its drawing is a stream of messages and its reads are synchronous ones).

namespace TestWebKitAPI::ProcessIPCBenchInputs {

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
    // A long string is hashed by its length and every 61st code unit.
    sample(s) {
        this.num(s.length);
        for (let i = 0; i < s.length; i += 61) this.byte(s.charCodeAt(i) & 255);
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

const largeLength = 256 * 1024;
const largeCount = 32;

// One 256 KB text; the large messages are rotations of it, so no two are alike.
const source = (() => {
    const next = rng(0x5eed);
    const chunks = [];
    for (let i = 0; i < largeLength / 1024; ++i) {
        let s = '';
        for (let j = 0; j < 1024; ++j) s += String.fromCharCode(97 + next() % 26);
        chunks.push(s);
    }
    return chunks.join('');
})();
const largeText = i => { const k = (i * 7919) % largeLength; return source.substring(k) + source.substring(0, k); };

const shapes = {};
let prepared = null; // what the shape's setup built

// ---- Web process to UI process ----

shapes.WebToUIAsyncSmall = {
    count: 1000,
    async run(pass) {
        const replies = new Array(this.count);
        const t0 = performance.now();
        for (let i = 0; i < this.count; ++i)
            replies[i] = webkit.messageHandlers.bench.postMessage(i);
        const values = await Promise.all(replies);
        const ms = performance.now() - t0;
        const hash = new Hash();
        if (pass == 0) { hash.str('WebToUIAsyncSmall'); for (const v of values) hash.num(v); }
        return { ms, bytes: this.count * 16, checksum: pass == 0 ? hash.hex() : '' };
    }
};

shapes.WebToUIAsyncLarge = {
    setup() { prepared = Array.from({ length: largeCount }, (_, i) => largeText(i)); },
    async run(pass) {
        const replies = new Array(largeCount);
        const t0 = performance.now();
        for (let i = 0; i < largeCount; ++i)
            replies[i] = webkit.messageHandlers.bench.postMessage(prepared[i]);
        const values = await Promise.all(replies);
        const ms = performance.now() - t0;
        const hash = new Hash();
        if (pass == 0) { hash.str('WebToUIAsyncLarge'); for (const v of values) hash.sample(v); }
        return { ms, bytes: largeCount * largeLength * 2, checksum: pass == 0 ? hash.hex() : '' };
    }
};

// confirm() is a synchronous message to the UI process; the delegate answers by the parity of the message's length.
shapes.WebToUISyncSmall = {
    count: 500,
    setup() { prepared = Array.from({ length: this.count }, (_, i) => 'c' + 'x'.repeat(i % 7) + i); },
    async run(pass) {
        const answers = new Array(this.count);
        const t0 = performance.now();
        for (let i = 0; i < this.count; ++i)
            answers[i] = confirm(prepared[i]);
        const ms = performance.now() - t0;
        const hash = new Hash();
        if (pass == 0) { hash.str('WebToUISyncSmall'); for (const a of answers) hash.byte(a ? 1 : 0); }
        return { ms, bytes: this.count * 16, checksum: pass == 0 ? hash.hex() : '' };
    }
};

// prompt() is a synchronous message to the UI process; the delegate returns the default text, so both directions are large.
shapes.WebToUISyncLarge = {
    setup() { prepared = Array.from({ length: largeCount }, (_, i) => largeText(i)); },
    async run(pass) {
        const answers = new Array(largeCount);
        const t0 = performance.now();
        for (let i = 0; i < largeCount; ++i)
            answers[i] = prompt('m' + i, prepared[i]);
        const ms = performance.now() - t0;
        const hash = new Hash();
        if (pass == 0) { hash.str('WebToUISyncLarge'); for (const a of answers) hash.sample(a); }
        return { ms, bytes: largeCount * largeLength * 2, checksum: pass == 0 ? hash.hex() : '' };
    }
};

// ---- Web process to GPU process ----

function makeContext(size) {
    const canvas = document.createElement('canvas');
    canvas.width = size;
    canvas.height = size;
    return canvas.getContext('2d');
}

const colors = Array.from({ length: 64 }, (_, i) => `rgb(${(i * 37) & 255}, ${(i * 91 + 17) & 255}, ${(i * 53 + 101) & 255})`);

// Many drawing calls, which the GPU process takes as a stream of messages, and one read that waits for them.
shapes.WebToGPUStreamDraw = {
    count: 4000,
    setup() { prepared = makeContext(256); },
    async run(pass) {
        const ctx = prepared, next = rng(0xd2a3);
        const t0 = performance.now();
        ctx.fillStyle = 'rgb(0, 0, 0)';
        ctx.fillRect(0, 0, 256, 256);
        for (let i = 0; i < this.count; ++i) {
            ctx.fillStyle = colors[next() & 63];
            ctx.fillRect(next() & 255, next() & 255, 1 + (next() & 31), 1 + (next() & 31));
        }
        ctx.getImageData(0, 0, 1, 1);
        const ms = performance.now() - t0;
        const hash = new Hash();
        if (pass == 0) { hash.str('WebToGPUStreamDraw'); hash.bytes(ctx.getImageData(0, 0, 256, 256).data); }
        return { ms, bytes: this.count * 48, checksum: pass == 0 ? hash.hex() : '' };
    }
};

// A one-pixel write and a one-pixel read: each read is a synchronous message to the GPU process.
shapes.WebToGPUSyncSmall = {
    count: 200,
    setup() { prepared = makeContext(256); },
    async run(pass) {
        const ctx = prepared, next = rng(0x51a1);
        const pixels = new Array(this.count);
        ctx.fillStyle = 'rgb(0, 0, 0)';
        ctx.fillRect(0, 0, 256, 256);
        const t0 = performance.now();
        for (let i = 0; i < this.count; ++i) {
            ctx.fillStyle = colors[next() & 63];
            ctx.fillRect(next() & 255, next() & 255, 4, 4);
            pixels[i] = ctx.getImageData(i & 255, (i * 7) & 255, 1, 1).data;
        }
        const ms = performance.now() - t0;
        const hash = new Hash();
        if (pass == 0) { hash.str('WebToGPUSyncSmall'); for (const p of pixels) { hash.byte(p[0]); hash.byte(p[1]); hash.byte(p[2]); hash.byte(p[3]); } }
        return { ms, bytes: this.count * 64, checksum: pass == 0 ? hash.hex() : '' };
    }
};

// A 4 MB read back from the GPU process, eight times: each reply is a large synchronous one.
shapes.WebToGPUSyncLarge = {
    count: 8,
    setup() {
        prepared = makeContext(1024);
        for (let i = 0; i < 64; ++i) { prepared.fillStyle = colors[i]; prepared.fillRect((i & 7) * 128, (i >> 3) * 128, 128, 128); }
    },
    async run(pass) {
        const ctx = prepared;
        const images = new Array(this.count);
        const t0 = performance.now();
        for (let i = 0; i < this.count; ++i) {
            ctx.fillStyle = colors[(i * 5) & 63];
            ctx.fillRect(i, i, 8, 8);
            images[i] = ctx.getImageData(0, 0, 1024, 1024);
        }
        const ms = performance.now() - t0;
        const hash = new Hash();
        if (pass == 0) { hash.str('WebToGPUSyncLarge'); for (const image of images) hash.bytes(image.data); }
        return { ms, bytes: this.count * 4 * 1024 * 1024, checksum: pass == 0 ? hash.hex() : '' };
    }
};

// A 4 MB write to the GPU process, eight times, then one read that waits for them.
shapes.WebToGPUStreamLarge = {
    count: 8,
    setup() {
        prepared = { ctx: makeContext(1024), image: new ImageData(1024, 1024) };
        const words = new Uint32Array(prepared.image.data.buffer), next = rng(0x77aa);
        for (let i = 0; i < words.length; ++i) words[i] = (next() | 0xff000000) >>> 0;
    },
    async run(pass) {
        const { ctx, image } = prepared;
        const t0 = performance.now();
        for (let i = 0; i < this.count; ++i)
            ctx.putImageData(image, i * 4, i * 4);
        ctx.getImageData(0, 0, 1, 1);
        const ms = performance.now() - t0;
        const hash = new Hash();
        if (pass == 0) { hash.str('WebToGPUStreamLarge'); hash.bytes(ctx.getImageData(0, 0, 1024, 1024).data); }
        return { ms, bytes: this.count * 4 * 1024 * 1024, checksum: pass == 0 ? hash.hex() : '' };
    }
};

// Drawing that moves between two canvases every 16 calls, alternating fillRect and fillText, with a 768x768 image write
// (2.25 MB, over the 2 MB stream buffer) as every 1024th call. Each canvas has its own destination in the one stream, so
// every move sends SetStreamDestinationID and makes the GPU process look the receiver up, and each image write goes out
// of stream. (Both calls reach the same receiver type: fillText is not a second receiver.) Two reads, one pixel each,
// wait for the pass.
shapes.WebToGPUStreamDestinationSwitch = {
    count: 4096,
    setup() {
        const image = new ImageData(768, 768);
        const words = new Uint32Array(image.data.buffer), next = rng(0x3c5e);
        for (let i = 0; i < words.length; ++i) words[i] = (next() | 0xff000000) >>> 0;
        const contexts = [makeContext(256), makeContext(256)];
        for (const ctx of contexts) ctx.font = '12px Helvetica';
        prepared = { contexts, image, texts: Array.from({ length: 8 }, (_, i) => 'bench ' + i) };
    },
    async run(pass) {
        const { contexts, image, texts } = prepared, next = rng(0x6e51);
        const t0 = performance.now();
        for (const ctx of contexts) {
            ctx.fillStyle = 'rgb(0, 0, 0)';
            ctx.fillRect(0, 0, 256, 256);
        }
        for (let i = 0; i < this.count; ++i) {
            const ctx = contexts[(i >> 4) & 1];
            if ((i & 1023) == 1023) {
                ctx.putImageData(image, 0, 0);
                continue;
            }
            ctx.fillStyle = colors[next() & 63];
            if (i & 1)
                ctx.fillText(texts[next() & 7], next() & 255, next() & 255);
            else
                ctx.fillRect(next() & 255, next() & 255, 1 + (next() & 31), 1 + (next() & 31));
        }
        for (const ctx of contexts)
            ctx.getImageData(0, 0, 1, 1);
        const ms = performance.now() - t0;
        const hash = new Hash();
        if (pass == 0) {
            hash.str('WebToGPUStreamDestinationSwitch');
            for (const ctx of contexts) hash.bytes(ctx.getImageData(0, 0, 256, 256).data);
        }
        return { ms, bytes: this.count * 48 + 4 * 768 * 768 * 4, checksum: pass == 0 ? hash.hex() : '' };
    }
};

// The shapes the four-queue kind runs on four pages at once: each page runs the single-page shape under another name.
shapes.WebToGPUStreamDrawFourQueues = shapes.WebToGPUStreamDraw;
shapes.WebToGPUStreamLargeFourQueues = shapes.WebToGPUStreamLarge;
shapes.WebToGPUStreamDestinationSwitchFourQueues = shapes.WebToGPUStreamDestinationSwitch;

// Draws once, so that the page's web process opens its connection to the GPU process.
shapes.Lifecycle = {
    async run() {
        const ctx = makeContext(64);
        ctx.fillStyle = 'rgb(200, 100, 50)';
        ctx.fillRect(0, 0, 64, 64);
        const hash = new Hash();
        hash.bytes(ctx.getImageData(0, 0, 64, 64).data);
        return { ms: 0, bytes: 0, checksum: hash.hex() };
    }
};

// Cache API lookups, many in flight at once: each is a message to the network process whose reply is a promise
// (Connection::sendWithPromisedReply), so the reply runs through the connection's reply dispatcher. Needs a secure
// context, so the page comes from the local server.
shapes.WebToNetworkPromisedReply = {
    count: 1000,
    async setup() {
        const cache = await caches.open('bench');
        for (let i = 0; i < 64; ++i)
            await cache.put('/entry/' + i, new Response('body' + i, { status: 200 + (i % 3), headers: { 'x-n': String(i) } }));
        prepared = cache;
    },
    async run(pass) {
        const cache = prepared;
        const lookups = new Array(this.count);
        const t0 = performance.now();
        for (let i = 0; i < this.count; ++i)
            lookups[i] = cache.match('/entry/' + (i % 64));
        const responses = await Promise.all(lookups);
        const ms = performance.now() - t0;
        const hash = new Hash();
        if (pass == 0) {
            hash.str('WebToNetworkPromisedReply');
            for (const r of responses) { hash.num(r.status); hash.str(r.headers.get('x-n')); hash.str(r.type); }
        }
        return { ms, bytes: this.count * 64, checksum: pass == 0 ? hash.hex() : '' };
    }
};

return {
    shapes,
    async setup(name) { const shape = shapes[name]; if (shape.setup) await shape.setup(); },
    async run(name, pass) { return await shapes[name].run(pass); },
};
})();
)BENCH"_s;

// The page NetworkSubresourceLoad serves: it fetches /resource/0 to /resource/<count - 1> at once and posts
// "<count> <sum of their bytes>" to testHandler once all have resolved.
static constexpr unsigned networkSubresourceCount = 256;
static constexpr unsigned networkSubresourceLength = 1024;

static constexpr auto networkPage = R"BENCH(<!DOCTYPE html><meta charset=utf-8><script>
(async () => {
    try {
        const buffers = await Promise.all(Array.from({ length: 256 }, (_, i) =>
            fetch('/resource/' + i, { cache: 'no-store' }).then(response => response.arrayBuffer())));
        let sum = 0;
        for (const buffer of buffers) {
            const bytes = new Uint8Array(buffer);
            for (let i = 0; i < bytes.length; ++i)
                sum += bytes[i];
        }
        webkit.messageHandlers.testHandler.postMessage(buffers.length + ' ' + sum);
    } catch (error) {
        webkit.messageHandlers.testHandler.postMessage('error ' + error);
    }
})();
</script>)BENCH"_s;

} // namespace TestWebKitAPI::ProcessIPCBenchInputs
