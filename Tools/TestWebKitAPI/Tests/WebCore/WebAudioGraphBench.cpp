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

// In-tree benchmark for the WebCore Web Audio graph: contexts, nodes, parameters and their timelines, up- and
// down-mixing, and the platform DSP the nodes call.
//
// Each TEST builds one fixed graph through the nodes' C++ API on an OfflineAudioContext and renders all of it through
// the destination's startRendering, the production entry point an offline context uses: 48 kHz, two channels, a second
// (375 quanta) a pass. It runs one pass by default and compares the bits of the rendered buffer (and of the analyser's
// data where the shape has one) with its checksum, NaN canonicalised. With WEBKIT_RUN_BENCHMARKS=1 it also runs
// `passes` more, each building a new context (an offline context renders once), and prints
// `<Shape>: <ms> ms <n> MB/s checksum=<digest>`. A pass includes building its graph, so the graphs are built from the
// same calls on every build. Every input comes from one LCG, seeded with 0x5EED plus the shape's index. No input has
// more than two connections, since the order a node sums more of them in is not fixed. Every shape's render must not
// be silent.
//
// The checksums are the first run's on the unmodified C++, and the pass counts (graphShapePasses) give about a second a shape.

#include "config.h"

#if ENABLE(WEB_AUDIO)

#include "Helpers/Test.h"
#include "Helpers/Utilities.h"
#include <JavaScriptCore/Float32Array.h>
#include <JavaScriptCore/GenericTypedArrayViewInlines.h>
#include <JavaScriptCore/JSGenericTypedArrayViewInlines.h>
#include <WebCore/AnalyserNode.h>
#include <WebCore/AudioBuffer.h>
#include <WebCore/AudioBufferSourceNode.h>
#include <WebCore/AudioContextState.h>
#include <WebCore/AudioDestinationNode.h>
#include <WebCore/AudioParam.h>
#include <WebCore/BaseAudioContext.h>
#include <WebCore/BiquadFilterNode.h>
#include <WebCore/ChannelMergerNode.h>
#include <WebCore/ChannelSplitterNode.h>
#include <WebCore/CommonAtomStrings.h>
#include <WebCore/ConstantSourceNode.h>
#include <WebCore/ConvolverNode.h>
#include <WebCore/DelayNode.h>
#include <WebCore/DocumentInlines.h>
#include <WebCore/DynamicsCompressorNode.h>
#include <WebCore/ExceptionOr.h>
#include <WebCore/GainNode.h>
#include <WebCore/HTMLBodyElement.h>
#include <WebCore/HTMLHtmlElement.h>
#include <WebCore/IIRFilterNode.h>
#include <WebCore/OfflineAudioContext.h>
#include <WebCore/OfflineAudioDestinationNode.h>
#include <WebCore/OscillatorNode.h>
#include <WebCore/PannerNode.h>
#include <WebCore/PeriodicWave.h>
#include <WebCore/ProcessWarming.h>
#include <WebCore/Settings.h>
#include <WebCore/StereoPannerNode.h>
#include <WebCore/WaveShaperNode.h>
#include <algorithm>
#include <array>
#include <bit>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <optional>
#include <string_view>
#include <wtf/Function.h>
#include <wtf/MonotonicTime.h>
#include <wtf/Vector.h>
#include <wtf/text/WTFString.h>

namespace TestWebKitAPI {

using namespace WebCore;

static constexpr unsigned graphQuantumSize = 128;
static constexpr unsigned graphQuantaPerPass = 375; // 48,000 frames: one second at 48 kHz.
static constexpr unsigned graphFramesPerPass = graphQuantumSize * graphQuantaPerPass;
static constexpr unsigned graphOutputChannels = 2;
static constexpr float graphSampleRate = 48000;
static constexpr unsigned graphSourceFrames = 48000; // a second of source material.

// A shape whose expected checksum is 0 is not recorded yet: it fails on ARM64 Cocoa and prints its digest.
static constexpr uint64_t checksumPlaceholder = 0;

// The call sites' first guesses of the timed passes: light graphs, medium graphs, and the heavy ones (HRTF, long
// convolvers, the large graphs). benchGraph replaces each with the calibrated count in graphShapePasses below.
static constexpr unsigned passesLight = 60;
static constexpr unsigned passesMedium = 30;
static constexpr unsigned passesHeavy = 8;

// The shapes in file order: a shape's index in this list is the one its generator's seed adds to 0x5EED.
static constexpr const char* graphShapeNames[] = {
    "GainStatic", "GainAutomated", "DelayKRate", "DelayARate", "DelayFeedback", "BiquadLowpass", "BiquadHighpass",
    "BiquadBandpass", "BiquadLowshelf", "BiquadHighshelf", "BiquadPeaking", "BiquadNotch", "BiquadAllpass",
    "BiquadAutomated", "BiquadPeakingAutomated", "IIRFilter", "IIRFilter20", "OscillatorSine", "OscillatorSquare",
    "OscillatorSawtooth", "OscillatorTriangle", "OscillatorPeriodicWave", "BufferSourcePlain", "BufferSourceMono",
    "BufferSourceLoop", "BufferSourceRateDetune", "BufferSourceRateSlow", "BufferSourceLoopRate", "BufferSourceGrain",
    "ConstantSource", "ConstantSourceStatic", "WaveShaperNone", "WaveShaper2x", "WaveShaper4x", "WaveShaperNoCurve",
    "DynamicsCompressor", "StereoPannerMonoKRate", "StereoPannerStereoKRate", "StereoPanner",
    "PannerEqualPowerStatic", "PannerEqualPower", "PannerEqualPowerStereo", "PannerDistanceLinear",
    "PannerDistanceExponential", "PannerHRTFStatic", "PannerHRTF", "PannerHRTFStereo", "ConvolverShort",
    "ConvolverShortMono", "ConvolverMedium", "ConvolverLong", "ConvolverLongNoNormalize", "ConvolverTrueStereo",
    "Analyser", "AnalyserLarge", "ChannelSplitterMerger", "SplitterMerger", "TimelineSetValueARate",
    "TimelineSetValueKRate", "TimelineLinearRamp", "TimelineLinearRampKRate", "TimelineExponentialRamp",
    "TimelineExponentialRampKRate", "TimelineTarget", "TimelineSetTargetKRate", "TimelineValueCurve",
    "TimelineValueCurveKRate", "TimelineCancelScheduledARate", "TimelineCancelScheduledKRate",
    "TimelineCancelAndHold", "TimelineCancelAndHoldKRate", "TimelineSequenceARate", "TimelineKRate",
    "ParamInputARate", "ParamInputKRate", "MixMonoToStereo", "MixMonoToQuad", "MixMonoTo51", "MixStereoToQuad",
    "MixStereoTo51", "MixQuadTo51", "MixStereoToMono", "MixQuadToMono", "MixQuadToStereo", "Mix51ToMono",
    "Mix51ToStereo", "MixMaxMode51", "MixClampedMaxMode", "MixDiscreteUp", "MixDiscreteDown", "MixTwoSources",
    "UpDownMix", "BiquadAllTypes", "LargeMixedGraph", "LargeChain",
};

static constexpr uint64_t graphShapeChecksums[] = {
    0x491c618f78cea24e, 0x3e19b71625e45385, 0xbe04d0e7e837d06d,
    0x4fddc0677695655e, 0x9ca32fce943e0d5e, 0x4b3777458ac9b3d6,
    0x80dc0805e1776fdb, 0x96e8fa4c9fe8f595, 0x4ca760179d91386c,
    0x33e407dc721ce638, 0xb60fe1aa7eda5026, 0x9df9b88862392cf9,
    0x789b95c2eeeb4b5a, 0x9e770e9d7c6cfb84, 0x9e232a588e6e37f9,
    0x74d722486ccaa957, 0x375ab959f2a22fac, 0x400b972727070bed,
    0xb315808942f476ed, 0xd17141172a5e8f49, 0x712a1b8b425c6c8d,
    0x08480ac3fda74411, 0x0d1bbe95abc80cf1, 0x599768fe3dd9b1f5,
    0x124747e87d4316e3, 0xc4782a23472bb20e, 0xa7b4d8f9f1b603fb,
    0x8af5b8dc2248aa11, 0x5c88c04831324a2d, 0x6d6908dc453cf10d,
    0xd4b5f12b74f9ef25, 0x59f25760c370614f, 0x3e8071e5804e31a5,
    0xba373907ed18e15d, 0x0f67588cab6f5565, 0xd7db562c671ca2b1,
    0xe49040f035510de4, 0x4369656721fa1063, 0x7f21534a4ecef3eb,
    0xcb78b9c640ccefd6, 0xecfcab5955cd13b0, 0x30f3168557bb7dc5,
    0xa61ecf94304167a8, 0x34de0798afc5cd90, 0x7a7e3cb486d804dc,
    0x680f868b88b27446, 0x248ac9f7b732a0d2, 0xe8bfc6ab50d8c880,
    0x16b415a0f944ccf5, 0xfcd1263a5ee1405c, 0xc9a565d71e3c016a,
    0x1123e6b73b946def, 0x6c74532dd8cdacb9, 0x86a78427da9e512e,
    0xf0a82cda70cc90fd, 0xbdcdb8579aa33832, 0x92fb3710fca78bec,
    0x93467f42b6234ae0, 0xcb0ee6fd8b7ba1f1, 0x8d164686e95c22ae,
    0x11bc64a102b2f738, 0x48015afddf1397f4, 0xa16b6862a8087e73,
    0x6447ed9ecf103e3d, 0x4921b40c67505b84, 0xf4e5e3e1284d05ce,
    0x20e889a68de63edc, 0xff2e3cbe4ce0a170, 0x50cfba2fd6c177ae,
    0x80e0f8d4b49ed569, 0x3f5dd487ee891754, 0xd1401053ecb1fb78,
    0xd1058d508178af53, 0x3d15fb8ea9c314fd, 0xf954bd5a5c419804,
    0x13069ba792b95185, 0x024de5855f4d65c9, 0x0b7a7db8115cead1,
    0x42edb56f770800c5, 0xc8549a3d5711f729, 0xcc758e43151a94d9,
    0x32413175a39076e9, 0xd5ca95bc3b24e5bd, 0x416027b426fe3174,
    0x5df05a3e3fe2ff81, 0x0dbc7b0c05e947e4, 0xb513eabcb8192db1,
    0x3042490a0e579693, 0x9721db86e1939920, 0x6394192490053ac1,
    0x39094e717814da00, 0x4742305b40e79b59, 0xcac78498fff3b0da,
    0xee471a5f7b213c7c, 0x3b5895d3bbb6442e,
};
static_assert(std::size(graphShapeChecksums) == std::size(graphShapeNames));

// The timed passes of each shape, in graphShapeNames order: its passes in one second on the unmodified C++ (one pass
// renders 384,000 bytes, so passes = MB/s / 0.384 from WEBKIT_RUN_BENCHMARKS=1, two figures kept).
static constexpr unsigned graphShapePasses[] = {
    380, 360, 360, 380, 360, 390, 370, 390, 390, 390, 380, 390, 400, 400, 410, 150, 31, 380, 380, 380, 370, 370, 370,
    390, 360, 380, 370, 380, 370, 400, 400, 370, 400, 390, 390, 380, 390, 370, 380, 400, 220, 210, 220, 200, 390,
    140, 150, 420, 420, 200, 120, 110, 81, 380, 270, 400, 370, 370, 360, 360, 360, 350, 360, 350, 360, 170, 130, 360,
    380, 370, 360, 330, 330, 370, 380, 410, 400, 410, 400, 400, 370, 380, 380, 370, 360, 320, 340, 360, 390, 350,
    370, 78, 200, 13, 140,
};
static_assert(std::size(graphShapePasses) == std::size(graphShapeNames));

static uint32_t graphShapeIndex(const char* shape)
{
    for (uint32_t i = 0; i < std::size(graphShapeNames); ++i) {
        if (std::string_view(graphShapeNames[i]) == shape)
            return i;
    }
    ADD_FAILURE() << shape << " is not in graphShapeNames";
    return 0;
}

static bool graphBenchRunFull()
{
    const char* value = getenv("WEBKIT_RUN_BENCHMARKS");
    return value && *value && *value != '0';
}

// FNV-1a over the bits of what one pass produced.
class GraphDigest {
public:
    // Every NaN hashes as one (webaudio's N1: NaN against NaN is equal whatever its sign and payload).
    void add(float value) { add(static_cast<uint64_t>(std::isnan(value) ? 0x7fc00000u : std::bit_cast<uint32_t>(value))); }
    void add(uint64_t value) { m_hash = (m_hash ^ value) * prime; }
    uint64_t checksum() const { return m_hash; }

private:
    static constexpr uint64_t prime = 0x100000001b3ULL;
    uint64_t m_hash { 0xcbf29ce484222325ULL };
};

static Ref<Document> createGraphBenchDocument()
{
    ProcessWarming::initializeNames();

    auto settings = Settings::create(nullptr);
    auto document = Document::create(settings.get(), aboutBlankURL());
    auto documentElement = HTMLHtmlElement::create(document);
    document->appendChild(documentElement);
    auto body = HTMLBodyElement::create(document);
    documentElement->appendChild(body);
    return document;
}

// What a shape's builder gets: the context to build in, its document, and a hook to read the nodes' state after the
// render (the analyser's data).
struct GraphScope {
    BaseAudioContext& context;
    Document& document;
    Function<void(GraphDigest&)> afterRender;
    // Nodes the first pass keeps alive until the shape ends (the HRTF panner's database loader is shared by the nodes
    // that hold it, and is loaded again when none is left): null on the passes that are timed.
    Vector<Ref<AudioNode>>* retained { nullptr };

    void retain(Ref<AudioNode>&& node)
    {
        if (retained)
            retained->append(WTF::move(node));
    }
};

template<typename T> static Ref<T> take(ExceptionOr<Ref<T>>&& result)
{
    if (result.hasException()) {
        ADD_FAILURE() << "a graph call threw an exception";
        RELEASE_ASSERT_NOT_REACHED();
    }
    return result.releaseReturnValue();
}

static void must(ExceptionOr<void>&& result)
{
    if (result.hasException())
        ADD_FAILURE() << "a graph call threw an exception";
}

static void must(ExceptionOr<Ref<AudioParam>>&& result)
{
    if (result.hasException())
        ADD_FAILURE() << "an automation call threw an exception";
}

template<typename From, typename To> static void link(const Ref<From>& from, const Ref<To>& to, unsigned output = 0, unsigned input = 0)
{
    must(from->connect(to.get(), output, input));
}

template<typename From> static void linkParam(const Ref<From>& from, AudioParam& param, unsigned output = 0)
{
    must(from->connect(param, output));
}

template<typename From> static void linkDestination(const Ref<From>& from, GraphScope& scope)
{
    must(from->connect(scope.context.destination(), 0, 0));
}

// The generator: a fixed-seed LCG, seed 0x5EED plus the shape's index (its place in `graphShapeNames`). It is reset at
// the start of every pass, and the builders draw from it in a fixed order, so every pass builds the same inputs.
static constexpr uint32_t graphSeedBase = 0x5EED;

class GraphLcg {
public:
    void reset(uint32_t seed) { m_state = seed; }
    // Uniform in [-1, 1).
    float next()
    {
        m_state = m_state * 1664525u + 1013904223u;
        return static_cast<float>(m_state >> 8) / 8388608.0f - 1.0f;
    }

private:
    uint32_t m_state { graphSeedBase };
};

static GraphLcg& graphLcg()
{
    static GraphLcg lcg;
    return lcg;
}

static Vector<float> lcgValues(unsigned count, float scale)
{
    Vector<float> values;
    values.reserveCapacity(count);
    for (unsigned i = 0; i < count; ++i)
        values.append(graphLcg().next() * scale);
    return values;
}

// A second of LCG noise in each channel.
static Ref<AudioBuffer> makeInputBuffer(BaseAudioContext& context, unsigned channels)
{
    auto buffer = take(context.createBuffer(channels, graphSourceFrames, graphSampleRate));
    for (unsigned c = 0; c < channels; ++c) {
        for (auto& sample : buffer->channelData(c)->typedMutableSpan())
            sample = graphLcg().next() * 0.5f;
    }
    return buffer;
}

// An impulse response: LCG noise under an exponential decay (a running product, so no libm in the loop).
static Ref<AudioBuffer> makeImpulse(BaseAudioContext& context, unsigned channels, unsigned frames, float decayPerFrame)
{
    auto buffer = take(context.createBuffer(channels, frames, graphSampleRate));
    for (unsigned c = 0; c < channels; ++c) {
        float envelope = 0.5f;
        for (auto& sample : buffer->channelData(c)->typedMutableSpan()) {
            sample = graphLcg().next() * envelope;
            envelope *= decayPerFrame;
        }
    }
    return buffer;
}

static Ref<AudioBufferSourceNode> bufferSource(BaseAudioContext& context, unsigned channels, bool loop = true, float playbackRate = 1, float detune = 0)
{
    AudioBufferSourceOptions options;
    options.buffer = makeInputBuffer(context, channels);
    options.loop = loop;
    options.playbackRate = playbackRate;
    options.detune = detune;
    auto source = take(AudioBufferSourceNode::create(context, WTF::move(options)));
    must(source->startLater(0, 0, std::nullopt));
    return source;
}

static Ref<OscillatorNode> oscillator(BaseAudioContext& context, OscillatorType type = OscillatorType::Sine, float frequency = 440, float detune = 0)
{
    OscillatorOptions options;
    options.type = type;
    options.frequency = frequency;
    options.detune = detune;
    auto node = take(OscillatorNode::create(context, options));
    must(node->startLater(0));
    return node;
}

static Ref<GainNode> gainNode(BaseAudioContext& context, float gain)
{
    auto node = take(context.createGain());
    node->gain().setValue(gain);
    return node;
}

static Ref<ConstantSourceNode> constantSource(BaseAudioContext& context, float offset)
{
    ConstantSourceOptions options;
    options.offset = offset;
    auto node = take(ConstantSourceNode::create(context, options));
    must(node->startLater(0));
    return node;
}

// Sums nodes through a binary tree of gains, so that no input has more than two connections: the order a node's
// connections are summed in follows how they are stored, and a sum of more than two is not the same bits on every run.
static Ref<AudioNode> sumTree(BaseAudioContext& context, Vector<Ref<AudioNode>>&& nodes, float level)
{
    RELEASE_ASSERT(!nodes.isEmpty());
    while (nodes.size() > 1) {
        Vector<Ref<AudioNode>> next;
        for (size_t i = 0; i < nodes.size(); i += 2) {
            if (i + 1 == nodes.size()) {
                next.append(nodes[i].copyRef());
                break;
            }
            auto sum = gainNode(context, level);
            must(nodes[i]->connect(sum.get(), 0, 0));
            must(nodes[i + 1]->connect(sum.get(), 0, 0));
            next.append(Ref<AudioNode>(WTF::move(sum)));
        }
        nodes = WTF::move(next);
    }
    return nodes[0].copyRef();
}

static void waitForRenderToFinish(OfflineAudioContext& context)
{
    // The render thread posts back to the main thread, which closes the context.
    auto deadline = MonotonicTime::now() + 120_s;
    while (context.state() != AudioContextState::Closed) {
        Util::runFor(2_ms);
        if (MonotonicTime::now() > deadline) {
            ADD_FAILURE() << "the offline render did not finish";
            return;
        }
    }
}

// Builds a context, runs `build` on it and renders it. Digests the rendered buffer if `digest` is given.
struct GraphResult {
    GraphDigest digest;
    float peak { 0 };
};

static uint32_t currentGraphSeed { graphSeedBase };

template<typename Build> static void renderGraphPass(Document& document, Build& build, GraphResult* result, Vector<Ref<AudioNode>>* retained)
{
    Ref context = take(OfflineAudioContext::create(document, graphOutputChannels, graphFramesPerPass, graphSampleRate));
    GraphScope scope { context.get(), document, { }, retained };
    graphLcg().reset(currentGraphSeed);
    build(scope);

    static_cast<BaseAudioContext&>(context.get()).lazyInitialize();

    bool started = false;
    context->destination().startRendering([&started](std::optional<Exception>&& exception) {
        started = !exception;
        if (exception)
            ADD_FAILURE() << "the offline render did not start";
    });
    if (!started)
        return;
    waitForRenderToFinish(context);

    if (!result)
        return;
    if (RefPtr target = context->destination().renderTarget()) {
        for (unsigned c = 0; c < graphOutputChannels; ++c) {
            for (float sample : target->channelData(c)->typedSpan()) {
                result->digest.add(sample);
                if (std::isfinite(sample))
                    result->peak = std::max(result->peak, std::abs(sample));
            }
        }
    }
    if (scope.afterRender)
        scope.afterRender(result->digest);
}

static void reportOrCheckGraph(const char* shape, [[maybe_unused]] uint64_t expected, const GraphDigest& digest, float peak, double seconds, size_t bytes)
{
    // A shape whose output is silent measures nothing.
    EXPECT_GT(peak, 0.0001f) << shape << ": the render is silent";
    if (!graphBenchRunFull()) {
#if CPU(ARM64) && PLATFORM(COCOA)
        if (expected == checksumPlaceholder) {
            SAFE_PRINTF("%s: PLACEHOLDER checksum=%016llx peak=%.4f\n", makeUTF8CString(String::fromLatin1(shape)), static_cast<unsigned long long>(digest.checksum()), peak);
            fflush(stdout);
            ADD_FAILURE() << shape << ": the checksum is still a placeholder";
        } else
            EXPECT_EQ(expected, digest.checksum()) << shape;
#endif
        return;
    }
    double ms = seconds * 1000;
    double mbPerSecond = seconds > 0 ? bytes / seconds / 1e6 : 0;
    SAFE_PRINTF("%s: %.2f ms %.1f MB/s checksum=%016llx\n", makeUTF8CString(String::fromLatin1(shape)), ms, mbPerSecond, static_cast<unsigned long long>(digest.checksum()));
    fflush(stdout);
}

template<typename Build> static void benchGraph(const char* shape, unsigned passes, Build build)
{
    uint64_t expected = graphShapeChecksums[graphShapeIndex(shape)];
    passes = graphShapePasses[graphShapeIndex(shape)];
    Ref document = createGraphBenchDocument();
    currentGraphSeed = graphSeedBase + graphShapeIndex(shape);

    GraphResult result;
    Vector<Ref<AudioNode>> retained;
    renderGraphPass(document, build, &result, &retained);

    double seconds = 0;
    size_t bytes = 0;
    if (graphBenchRunFull()) {
        auto start = std::chrono::steady_clock::now();
        for (unsigned i = 0; i < passes; ++i)
            renderGraphPass(document, build, nullptr, nullptr);
        seconds = std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
        bytes = static_cast<size_t>(passes) * graphOutputChannels * graphFramesPerPass * sizeof(float);
    }
    reportOrCheckGraph(shape, expected, result.digest, result.peak, seconds, bytes);
}

// ---------------------------------------------------------------------------------------------------------------
// Gain and delay.

TEST(WebAudioGraphBench, GainStatic)
{
    benchGraph("GainStatic", passesLight, [](GraphScope& scope) {
        auto source = bufferSource(scope.context, 2);
        auto gain = gainNode(scope.context, 0.6f);
        link(source, gain);
        linkDestination(gain, scope);
    });
}

TEST(WebAudioGraphBench, GainAutomated)
{
    benchGraph("GainAutomated", passesLight, [](GraphScope& scope) {
        auto source = bufferSource(scope.context, 2);
        auto gain = gainNode(scope.context, 0.1f);
        must(gain->gain().setValueAtTime(0.1f, 0));
        must(gain->gain().linearRampToValueAtTime(1, 0.9));
        link(source, gain);
        linkDestination(gain, scope);
    });
}

TEST(WebAudioGraphBench, DelayKRate)
{
    benchGraph("DelayKRate", passesLight, [](GraphScope& scope) {
        auto source = bufferSource(scope.context, 2);
        auto delay = take(scope.context.createDelay(1));
        delay->delayTime().setValue(0.0123f);
        link(source, delay);
        linkDestination(delay, scope);
    });
}

TEST(WebAudioGraphBench, DelayARate)
{
    benchGraph("DelayARate", passesLight, [](GraphScope& scope) {
        auto source = bufferSource(scope.context, 2);
        auto delay = take(scope.context.createDelay(1));
        must(delay->delayTime().setValueAtTime(0.002f, 0));
        must(delay->delayTime().linearRampToValueAtTime(0.4f, 0.9));
        link(source, delay);
        linkDestination(delay, scope);
    });
}

// A feedback loop through a delay, as echo effects build it.
TEST(WebAudioGraphBench, DelayFeedback)
{
    benchGraph("DelayFeedback", passesLight, [](GraphScope& scope) {
        auto source = bufferSource(scope.context, 2);
        auto delay = take(scope.context.createDelay(1));
        delay->delayTime().setValue(0.15f);
        auto feedback = gainNode(scope.context, 0.45f);
        link(source, delay);
        link(delay, feedback);
        link(feedback, delay);
        linkDestination(delay, scope);
    });
}

// ---------------------------------------------------------------------------------------------------------------
// Biquad, one shape for each type, and IIR.

static void biquadShape(const char* shape, BiquadFilterType type, bool automated)
{
    benchGraph(shape, passesLight, [type, automated](GraphScope& scope) {
        auto source = bufferSource(scope.context, 2);
        auto filter = take(scope.context.createBiquadFilter());
        filter->setType(type);
        filter->frequency().setValue(1200);
        filter->q().setValue(4);
        filter->gain().setValue(6);
        filter->detune().setValue(25);
        if (automated) {
            must(filter->frequency().setValueAtTime(300, 0));
            must(filter->frequency().exponentialRampToValueAtTime(8000, 0.9));
        }
        link(source, filter);
        linkDestination(filter, scope);
    });
}

TEST(WebAudioGraphBench, BiquadLowpass) { biquadShape("BiquadLowpass", BiquadFilterType::Lowpass, false); }
TEST(WebAudioGraphBench, BiquadHighpass) { biquadShape("BiquadHighpass", BiquadFilterType::Highpass, false); }
TEST(WebAudioGraphBench, BiquadBandpass) { biquadShape("BiquadBandpass", BiquadFilterType::Bandpass, false); }
TEST(WebAudioGraphBench, BiquadLowshelf) { biquadShape("BiquadLowshelf", BiquadFilterType::Lowshelf, false); }
TEST(WebAudioGraphBench, BiquadHighshelf) { biquadShape("BiquadHighshelf", BiquadFilterType::Highshelf, false); }
TEST(WebAudioGraphBench, BiquadPeaking) { biquadShape("BiquadPeaking", BiquadFilterType::Peaking, false); }
TEST(WebAudioGraphBench, BiquadNotch) { biquadShape("BiquadNotch", BiquadFilterType::Notch, false); }
TEST(WebAudioGraphBench, BiquadAllpass) { biquadShape("BiquadAllpass", BiquadFilterType::Allpass, false); }
TEST(WebAudioGraphBench, BiquadAutomated) { biquadShape("BiquadAutomated", BiquadFilterType::Lowpass, true); }
TEST(WebAudioGraphBench, BiquadPeakingAutomated) { biquadShape("BiquadPeakingAutomated", BiquadFilterType::Peaking, true); }

static void iirShape(const char* shape, unsigned order)
{
    benchGraph(shape, passesLight, [order](GraphScope& scope) {
        Vector<double> feedforward;
        Vector<double> feedback;
        if (order == 4) {
            // A fourth-order Butterworth lowpass.
            feedforward = { 0.00482434, 0.01929736, 0.02894604, 0.01929736, 0.00482434 };
            feedback = { 1.0, -2.36951301, 2.31398841, -1.05472877, 0.18737949 };
        } else {
            // The longest the API allows, 20 coefficients each. The feedback's terms sum to under 1, so it is stable.
            for (unsigned k = 0; k < order; ++k) {
                feedforward.append(1.0 / (k + 2));
                feedback.append(k ? ((k & 1) ? -0.01 : 0.01) / k : 1.0);
            }
        }
        auto source = bufferSource(scope.context, 2);
        auto filter = take(scope.context.createIIRFilter(scope.document, WTF::move(feedforward), WTF::move(feedback)));
        link(source, filter);
        linkDestination(filter, scope);
    });
}

TEST(WebAudioGraphBench, IIRFilter) { iirShape("IIRFilter", 4); }
TEST(WebAudioGraphBench, IIRFilter20) { iirShape("IIRFilter20", 20); }

// ---------------------------------------------------------------------------------------------------------------
// Sources: oscillator, buffer source, constant source.

static void oscillatorShape(const char* shape, OscillatorType type)
{
    benchGraph(shape, passesLight, [type](GraphScope& scope) {
        auto osc = oscillator(scope.context, type, 220);
        must(osc->frequency().setValueAtTime(220, 0));
        must(osc->frequency().exponentialRampToValueAtTime(1760, 0.9));
        must(osc->detune().setValueAtTime(0, 0));
        must(osc->detune().linearRampToValueAtTime(200, 0.9));
        auto gain = gainNode(scope.context, 0.5f);
        link(osc, gain);
        linkDestination(gain, scope);
    });
}

TEST(WebAudioGraphBench, OscillatorSine) { oscillatorShape("OscillatorSine", OscillatorType::Sine); }
TEST(WebAudioGraphBench, OscillatorSquare) { oscillatorShape("OscillatorSquare", OscillatorType::Square); }
TEST(WebAudioGraphBench, OscillatorSawtooth) { oscillatorShape("OscillatorSawtooth", OscillatorType::Sawtooth); }
TEST(WebAudioGraphBench, OscillatorTriangle) { oscillatorShape("OscillatorTriangle", OscillatorType::Triangle); }

TEST(WebAudioGraphBench, OscillatorPeriodicWave)
{
    benchGraph("OscillatorPeriodicWave", passesLight, [](GraphScope& scope) {
        auto real = lcgValues(64, 1);
        auto imaginary = lcgValues(64, 1);
        auto wave = take(scope.context.createPeriodicWave(WTF::move(real), WTF::move(imaginary)));
        OscillatorOptions options;
        options.type = OscillatorType::Custom;
        options.frequency = 220;
        options.periodicWave = wave.ptr();
        auto osc = take(OscillatorNode::create(scope.context, options));
        must(osc->startLater(0));
        auto gain = gainNode(scope.context, 0.5f);
        link(osc, gain);
        linkDestination(gain, scope);
    });
}

TEST(WebAudioGraphBench, BufferSourcePlain)
{
    benchGraph("BufferSourcePlain", passesLight, [](GraphScope& scope) {
        auto source = bufferSource(scope.context, 2, false);
        linkDestination(source, scope);
    });
}

TEST(WebAudioGraphBench, BufferSourceMono)
{
    benchGraph("BufferSourceMono", passesLight, [](GraphScope& scope) {
        auto source = bufferSource(scope.context, 1, false);
        linkDestination(source, scope);
    });
}

// Loops several times in a pass: a loop of a tenth of a second between the loop points.
TEST(WebAudioGraphBench, BufferSourceLoop)
{
    benchGraph("BufferSourceLoop", passesLight, [](GraphScope& scope) {
        auto source = bufferSource(scope.context, 2, true);
        source->setLoopStartForBindings(0.2);
        source->setLoopEndForBindings(0.3);
        linkDestination(source, scope);
    });
}

TEST(WebAudioGraphBench, BufferSourceRateDetune)
{
    benchGraph("BufferSourceRateDetune", passesLight, [](GraphScope& scope) {
        auto source = bufferSource(scope.context, 2, true, 1.37f, 150);
        linkDestination(source, scope);
    });
}

TEST(WebAudioGraphBench, BufferSourceRateSlow)
{
    benchGraph("BufferSourceRateSlow", passesLight, [](GraphScope& scope) {
        auto source = bufferSource(scope.context, 2, false, 0.5f, -100);
        linkDestination(source, scope);
    });
}

TEST(WebAudioGraphBench, BufferSourceLoopRate)
{
    benchGraph("BufferSourceLoopRate", passesLight, [](GraphScope& scope) {
        auto source = bufferSource(scope.context, 2, true);
        must(source->playbackRate().setValueAtTime(0.75f, 0));
        must(source->playbackRate().linearRampToValueAtTime(1.5f, 0.9));
        source->detune().setValue(100);
        linkDestination(source, scope);
    });
}

// A grain: start at an offset for a duration.
TEST(WebAudioGraphBench, BufferSourceGrain)
{
    benchGraph("BufferSourceGrain", passesLight, [](GraphScope& scope) {
        AudioBufferSourceOptions options;
        options.buffer = makeInputBuffer(scope.context, 2);
        options.loop = true;
        auto source = take(AudioBufferSourceNode::create(scope.context, WTF::move(options)));
        must(source->startLater(0.05, 0.25, 0.6));
        linkDestination(source, scope);
    });
}

TEST(WebAudioGraphBench, ConstantSource)
{
    benchGraph("ConstantSource", passesLight, [](GraphScope& scope) {
        auto source = constantSource(scope.context, 0.1f);
        must(source->offset().setValueAtTime(0.1f, 0));
        must(source->offset().linearRampToValueAtTime(0.9f, 0.9));
        linkDestination(source, scope);
    });
}

TEST(WebAudioGraphBench, ConstantSourceStatic)
{
    benchGraph("ConstantSourceStatic", passesLight, [](GraphScope& scope) {
        auto source = constantSource(scope.context, 0.25f);
        linkDestination(source, scope);
    });
}

// ---------------------------------------------------------------------------------------------------------------
// Wave shaper.

static void waveShaperShape(const char* shape, OverSampleType oversample, bool withCurve)
{
    benchGraph(shape, passesLight, [oversample, withCurve](GraphScope& scope) {
        WaveShaperOptions options;
        if (withCurve)
            options.curve = lcgValues(1024, 1);
        options.oversample = oversample;
        auto shaper = take(WaveShaperNode::create(scope.context, options));
        auto source = bufferSource(scope.context, oversample == OverSampleType::None ? 2 : 1); // Debug asserts on a channel-count change under oversampling.
        link(source, shaper);
        linkDestination(shaper, scope);
    });
}

TEST(WebAudioGraphBench, WaveShaperNone) { waveShaperShape("WaveShaperNone", OverSampleType::None, true); }
TEST(WebAudioGraphBench, WaveShaper2x) { waveShaperShape("WaveShaper2x", OverSampleType::_2x, true); }
TEST(WebAudioGraphBench, WaveShaper4x) { waveShaperShape("WaveShaper4x", OverSampleType::_4x, true); }
TEST(WebAudioGraphBench, WaveShaperNoCurve) { waveShaperShape("WaveShaperNoCurve", OverSampleType::None, false); }

// ---------------------------------------------------------------------------------------------------------------
// Dynamics compressor, stereo panner, panner.

TEST(WebAudioGraphBench, DynamicsCompressor)
{
    benchGraph("DynamicsCompressor", passesMedium, [](GraphScope& scope) {
        auto source = bufferSource(scope.context, 2);
        auto compressor = take(scope.context.createDynamicsCompressor());
        must(compressor->threshold().setValueAtTime(-20, 0));
        must(compressor->threshold().linearRampToValueAtTime(-50, 0.9));
        link(source, compressor);
        linkDestination(compressor, scope);
    });
}

TEST(WebAudioGraphBench, StereoPannerMonoKRate)
{
    benchGraph("StereoPannerMonoKRate", passesLight, [](GraphScope& scope) {
        auto source = bufferSource(scope.context, 1);
        auto panner = take(scope.context.createStereoPanner());
        panner->pan().setValue(-0.35f);
        link(source, panner);
        linkDestination(panner, scope);
    });
}

TEST(WebAudioGraphBench, StereoPannerStereoKRate)
{
    benchGraph("StereoPannerStereoKRate", passesLight, [](GraphScope& scope) {
        auto source = bufferSource(scope.context, 2);
        auto panner = take(scope.context.createStereoPanner());
        panner->pan().setValue(0.6f);
        link(source, panner);
        linkDestination(panner, scope);
    });
}

TEST(WebAudioGraphBench, StereoPanner)
{
    benchGraph("StereoPanner", passesLight, [](GraphScope& scope) {
        auto source = bufferSource(scope.context, 2);
        auto panner = take(scope.context.createStereoPanner());
        must(panner->pan().setValueAtTime(-1, 0));
        must(panner->pan().linearRampToValueAtTime(1, 0.9));
        link(source, panner);
        linkDestination(panner, scope);
    });
}

static void pannerShape(const char* shape, PanningModelType model, DistanceModelType distance, unsigned channels, bool moving, unsigned passes)
{
    benchGraph(shape, passes, [model, distance, channels, moving](GraphScope& scope) {
        PannerOptions options;
        options.panningModel = model;
        options.distanceModel = distance;
        options.positionX = -4;
        options.positionY = 1;
        options.positionZ = 3;
        options.orientationX = 0;
        options.orientationZ = 1;
        options.coneInnerAngle = 90;
        options.coneOuterAngle = 200;
        options.coneOuterGain = 0.3;
        options.refDistance = 1;
        options.rolloffFactor = 1.5;
        options.maxDistance = 50;
        auto panner = take(PannerNode::create(scope.context, options));
        if (moving) {
            must(panner->positionX().setValueAtTime(-4, 0));
            must(panner->positionX().linearRampToValueAtTime(4, 0.9));
            must(panner->positionZ().setValueAtTime(3, 0));
            must(panner->positionZ().linearRampToValueAtTime(-3, 0.9));
        }
        auto source = bufferSource(scope.context, channels);
        link(source, panner);
        linkDestination(panner, scope);
        if (model == PanningModelType::HRTF)
            scope.retain(panner.copyRef());
    });
}

TEST(WebAudioGraphBench, PannerEqualPowerStatic) { pannerShape("PannerEqualPowerStatic", PanningModelType::Equalpower, DistanceModelType::Inverse, 1, false, passesLight); }
TEST(WebAudioGraphBench, PannerEqualPower) { pannerShape("PannerEqualPower", PanningModelType::Equalpower, DistanceModelType::Inverse, 1, true, passesLight); }
TEST(WebAudioGraphBench, PannerEqualPowerStereo) { pannerShape("PannerEqualPowerStereo", PanningModelType::Equalpower, DistanceModelType::Inverse, 2, true, passesLight); }
TEST(WebAudioGraphBench, PannerDistanceLinear) { pannerShape("PannerDistanceLinear", PanningModelType::Equalpower, DistanceModelType::Linear, 1, true, passesLight); }
TEST(WebAudioGraphBench, PannerDistanceExponential) { pannerShape("PannerDistanceExponential", PanningModelType::Equalpower, DistanceModelType::Exponential, 1, true, passesLight); }
TEST(WebAudioGraphBench, PannerHRTFStatic) { pannerShape("PannerHRTFStatic", PanningModelType::HRTF, DistanceModelType::Inverse, 1, false, passesMedium); }
TEST(WebAudioGraphBench, PannerHRTF) { pannerShape("PannerHRTF", PanningModelType::HRTF, DistanceModelType::Inverse, 1, true, passesMedium); }
TEST(WebAudioGraphBench, PannerHRTFStereo) { pannerShape("PannerHRTFStereo", PanningModelType::HRTF, DistanceModelType::Inverse, 2, true, passesMedium); }

// ---------------------------------------------------------------------------------------------------------------
// Convolver.

static void convolverShape(const char* shape, unsigned sourceChannels, unsigned impulseChannels, unsigned impulseFrames, float decay, bool normalize, unsigned passes)
{
    benchGraph(shape, passes, [sourceChannels, impulseChannels, impulseFrames, decay, normalize](GraphScope& scope) {
        auto convolver = take(ConvolverNode::create(scope.context));
        convolver->setNormalizeForBindings(normalize);
        must(convolver->setBufferForBindings(makeImpulse(scope.context, impulseChannels, impulseFrames, decay).ptr()));
        auto source = bufferSource(scope.context, sourceChannels);
        link(source, convolver);
        linkDestination(convolver, scope);
    });
}

TEST(WebAudioGraphBench, ConvolverShort) { convolverShape("ConvolverShort", 2, 2, 128, 0.97f, true, passesMedium); }
TEST(WebAudioGraphBench, ConvolverShortMono) { convolverShape("ConvolverShortMono", 1, 1, 256, 0.985f, true, passesMedium); }
TEST(WebAudioGraphBench, ConvolverMedium) { convolverShape("ConvolverMedium", 2, 2, 8192, 0.9994f, true, passesMedium); }
TEST(WebAudioGraphBench, ConvolverLong) { convolverShape("ConvolverLong", 2, 2, 96000, 0.99997f, true, passesHeavy); }
TEST(WebAudioGraphBench, ConvolverLongNoNormalize) { convolverShape("ConvolverLongNoNormalize", 2, 1, 96000, 0.99997f, false, passesHeavy); }
TEST(WebAudioGraphBench, ConvolverTrueStereo) { convolverShape("ConvolverTrueStereo", 2, 4, 22050, 0.9998f, true, passesHeavy); }

// ---------------------------------------------------------------------------------------------------------------
// Analyser, channel splitter and merger.

TEST(WebAudioGraphBench, Analyser)
{
    benchGraph("Analyser", passesLight, [](GraphScope& scope) {
        AnalyserOptions options;
        options.fftSize = 2048;
        auto analyser = take(AnalyserNode::create(scope.context, options));
        auto source = bufferSource(scope.context, 2);
        link(source, analyser);
        linkDestination(analyser, scope);
        scope.afterRender = [analyser](GraphDigest& digest) {
            // The analyser's last window, read from the main thread as a script does.
            auto frequency = Float32Array::create(analyser->frequencyBinCount());
            analyser->getFloatFrequencyData(frequency);
            for (float value : frequency->typedSpan())
                digest.add(value);
            auto time = Float32Array::create(analyser->fftSize());
            analyser->getFloatTimeDomainData(time);
            for (float value : time->typedSpan())
                digest.add(value);
        };
    });
}

TEST(WebAudioGraphBench, AnalyserLarge)
{
    benchGraph("AnalyserLarge", passesLight, [](GraphScope& scope) {
        AnalyserOptions options;
        options.fftSize = 32768;
        options.smoothingTimeConstant = 0.5;
        auto analyser = take(AnalyserNode::create(scope.context, options));
        auto source = bufferSource(scope.context, 2);
        link(source, analyser);
        linkDestination(analyser, scope);
        scope.afterRender = [analyser](GraphDigest& digest) {
            auto frequency = Float32Array::create(analyser->frequencyBinCount());
            analyser->getFloatFrequencyData(frequency);
            for (float value : frequency->typedSpan())
                digest.add(value);
        };
    });
}

// Splits a stereo source and merges it back crossed over, with a different gain on each side.
TEST(WebAudioGraphBench, ChannelSplitterMerger)
{
    benchGraph("ChannelSplitterMerger", passesLight, [](GraphScope& scope) {
        auto source = bufferSource(scope.context, 2);
        auto splitter = take(scope.context.createChannelSplitter(2));
        auto merger = take(scope.context.createChannelMerger(2));
        auto left = gainNode(scope.context, 0.8f);
        auto right = gainNode(scope.context, 0.4f);
        link(source, splitter);
        link(splitter, left, 0, 0);
        link(splitter, right, 1, 0);
        link(left, merger, 0, 1);
        link(right, merger, 0, 0);
        linkDestination(merger, scope);
    });
}

// Six channels split and merged in the opposite order.
TEST(WebAudioGraphBench, SplitterMerger)
{
    benchGraph("SplitterMerger", passesLight, [](GraphScope& scope) {
        auto source = bufferSource(scope.context, 6);
        auto splitter = take(scope.context.createChannelSplitter(6));
        auto merger = take(scope.context.createChannelMerger(6));
        link(source, splitter);
        for (unsigned c = 0; c < 6; ++c)
            link(splitter, merger, c, 5 - c);
        linkDestination(merger, scope);
    });
}

// ---------------------------------------------------------------------------------------------------------------
// The timeline's curves, each on a gain's parameter, as a-rate and as k-rate.

// A parameter's events, a thousand of a kind in a pass, a little under a millisecond apart (about 45 frames) so that
// several fall in each quantum. `scale` is the parameter's range: 1 for a gain, a frequency in Hz for a filter's.
static constexpr unsigned timelineEventCount = 1000;
static constexpr double timelineStep = 0.00095;

static float eventValue(float scale)
{
    return scale * (0.05f + 0.9f * (graphLcg().next() * 0.5f + 0.5f));
}

template<typename Events> static void timelineShape(const char* shape, AutomationRate rate, Events events)
{
    benchGraph(shape, passesLight, [rate, events](GraphScope& scope) {
        auto source = bufferSource(scope.context, 2);
        auto gain = gainNode(scope.context, 1);
        must(gain->gain().setAutomationRate(rate));
        events(gain->gain(), 1);
        link(source, gain);
        linkDestination(gain, scope);
    });
}

static void eventsSetValue(AudioParam& param, float scale)
{
    for (unsigned i = 0; i < timelineEventCount; ++i)
        must(param.setValueAtTime(eventValue(scale), timelineStep * i));
}

static void eventsLinearRamp(AudioParam& param, float scale)
{
    must(param.setValueAtTime(eventValue(scale), 0));
    for (unsigned i = 1; i <= timelineEventCount; ++i)
        must(param.linearRampToValueAtTime(eventValue(scale), timelineStep * i));
}

static void eventsExponentialRamp(AudioParam& param, float scale)
{
    must(param.setValueAtTime(eventValue(scale), 0));
    for (unsigned i = 1; i <= timelineEventCount; ++i)
        must(param.exponentialRampToValueAtTime(eventValue(scale), timelineStep * i));
}

static void eventsSetTarget(AudioParam& param, float scale)
{
    for (unsigned i = 0; i < timelineEventCount; ++i)
        must(param.setTargetAtTime(eventValue(scale), timelineStep * i, 0.0003f));
}

// Each curve is four points over 0.8 ms, which ends before the next begins (curves may not overlap).
static void eventsValueCurve(AudioParam& param, float scale)
{
    for (unsigned i = 0; i < timelineEventCount; ++i) {
        Vector<float> curve;
        for (unsigned k = 0; k < 4; ++k)
            curve.append(eventValue(scale));
        must(param.setValueCurveAtTime(WTF::move(curve), timelineStep * i, 0.0008));
    }
}

// Groups of four events, 3.8 ms apart: a value, a ramp towards the next, a cancel in the middle of the ramp and an
// event after it.
static void eventsCancelScheduled(AudioParam& param, float scale)
{
    for (unsigned g = 0; g < timelineEventCount / 4; ++g) {
        double t = 0.0038 * g;
        must(param.setValueAtTime(eventValue(scale), t));
        must(param.linearRampToValueAtTime(eventValue(scale), t + 0.0020));
        must(param.cancelScheduledValues(t + 0.0010));
        must(param.setValueAtTime(eventValue(scale), t + 0.0015));
    }
}

static void eventsCancelAndHold(AudioParam& param, float scale)
{
    for (unsigned g = 0; g < timelineEventCount / 4; ++g) {
        double t = 0.0038 * g;
        must(param.setValueAtTime(eventValue(scale), t));
        must(param.linearRampToValueAtTime(eventValue(scale), t + 0.0020));
        must(param.cancelAndHoldAtTime(t + 0.0012));
        must(param.setTargetAtTime(eventValue(scale), t + 0.0014, 0.0005f));
    }
}

// The mix: a set value, a linear ramp, an exponential ramp, a target and a curve, two hundred times over.
static void eventsSequence(AudioParam& param, float scale)
{
    for (unsigned c = 0; c < timelineEventCount / 5; ++c) {
        double t = 5 * timelineStep * c;
        must(param.setValueAtTime(eventValue(scale), t));
        must(param.linearRampToValueAtTime(eventValue(scale), t + timelineStep));
        must(param.exponentialRampToValueAtTime(eventValue(scale), t + 2 * timelineStep));
        must(param.setTargetAtTime(eventValue(scale), t + 3 * timelineStep, 0.0003f));
        Vector<float> curve;
        for (unsigned k = 0; k < 4; ++k)
            curve.append(eventValue(scale));
        must(param.setValueCurveAtTime(WTF::move(curve), t + 4 * timelineStep, 0.0008));
    }
}

TEST(WebAudioGraphBench, TimelineSetValueARate) { timelineShape("TimelineSetValueARate", AutomationRate::ARate, eventsSetValue); }
TEST(WebAudioGraphBench, TimelineSetValueKRate) { timelineShape("TimelineSetValueKRate", AutomationRate::KRate, eventsSetValue); }
TEST(WebAudioGraphBench, TimelineLinearRamp) { timelineShape("TimelineLinearRamp", AutomationRate::ARate, eventsLinearRamp); }
TEST(WebAudioGraphBench, TimelineLinearRampKRate) { timelineShape("TimelineLinearRampKRate", AutomationRate::KRate, eventsLinearRamp); }
TEST(WebAudioGraphBench, TimelineExponentialRamp) { timelineShape("TimelineExponentialRamp", AutomationRate::ARate, eventsExponentialRamp); }
TEST(WebAudioGraphBench, TimelineExponentialRampKRate) { timelineShape("TimelineExponentialRampKRate", AutomationRate::KRate, eventsExponentialRamp); }
TEST(WebAudioGraphBench, TimelineTarget) { timelineShape("TimelineTarget", AutomationRate::ARate, eventsSetTarget); }
TEST(WebAudioGraphBench, TimelineSetTargetKRate) { timelineShape("TimelineSetTargetKRate", AutomationRate::KRate, eventsSetTarget); }
TEST(WebAudioGraphBench, TimelineValueCurve) { timelineShape("TimelineValueCurve", AutomationRate::ARate, eventsValueCurve); }
TEST(WebAudioGraphBench, TimelineValueCurveKRate) { timelineShape("TimelineValueCurveKRate", AutomationRate::KRate, eventsValueCurve); }
TEST(WebAudioGraphBench, TimelineCancelScheduledARate) { timelineShape("TimelineCancelScheduledARate", AutomationRate::ARate, eventsCancelScheduled); }
TEST(WebAudioGraphBench, TimelineCancelScheduledKRate) { timelineShape("TimelineCancelScheduledKRate", AutomationRate::KRate, eventsCancelScheduled); }
TEST(WebAudioGraphBench, TimelineCancelAndHold) { timelineShape("TimelineCancelAndHold", AutomationRate::ARate, eventsCancelAndHold); }
TEST(WebAudioGraphBench, TimelineCancelAndHoldKRate) { timelineShape("TimelineCancelAndHoldKRate", AutomationRate::KRate, eventsCancelAndHold); }
TEST(WebAudioGraphBench, TimelineSequenceARate) { timelineShape("TimelineSequenceARate", AutomationRate::ARate, eventsSequence); }

// The same event mix on a k-rate parameter that is not a gain: a lowpass filter's frequency.
TEST(WebAudioGraphBench, TimelineKRate)
{
    benchGraph("TimelineKRate", passesLight, [](GraphScope& scope) {
        auto source = bufferSource(scope.context, 2);
        auto filter = take(scope.context.createBiquadFilter());
        filter->setType(BiquadFilterType::Lowpass);
        must(filter->frequency().setAutomationRate(AutomationRate::KRate));
        eventsSequence(filter->frequency(), 4000);
        link(source, filter);
        linkDestination(filter, scope);
    });
}

// An oscillator driving a gain's parameter (a tremolo), a-rate and k-rate: the parameter's audio input is summed
// into its timeline value.
static void paramInputShape(const char* shape, AutomationRate rate)
{
    benchGraph(shape, passesLight, [rate](GraphScope& scope) {
        auto source = bufferSource(scope.context, 2);
        auto gain = gainNode(scope.context, 0.6f);
        must(gain->gain().setAutomationRate(rate));
        must(gain->gain().setValueAtTime(0.6f, 0));
        must(gain->gain().linearRampToValueAtTime(0.4f, 0.9));
        auto lfo = oscillator(scope.context, OscillatorType::Sine, 5);
        auto depth = gainNode(scope.context, 0.3f);
        link(lfo, depth);
        linkParam(depth, gain->gain());
        link(source, gain);
        linkDestination(gain, scope);
    });
}

TEST(WebAudioGraphBench, ParamInputARate) { paramInputShape("ParamInputARate", AutomationRate::ARate); }
TEST(WebAudioGraphBench, ParamInputKRate) { paramInputShape("ParamInputKRate", AutomationRate::KRate); }

// ---------------------------------------------------------------------------------------------------------------
// Up- and down-mixing: a source of some channel count into a gain of another, whose output is mixed to the stereo
// destination.

static void mixShape(const char* shape, unsigned sourceChannels, unsigned nodeChannels, ChannelCountMode mode, ChannelInterpretation interpretation)
{
    benchGraph(shape, passesLight, [=](GraphScope& scope) {
        auto source = bufferSource(scope.context, sourceChannels);
        auto gain = gainNode(scope.context, 0.7f);
        must(gain->setChannelCountMode(mode));
        must(gain->setChannelCount(nodeChannels));
        must(gain->setChannelInterpretation(interpretation));
        link(source, gain);
        linkDestination(gain, scope);
    });
}

TEST(WebAudioGraphBench, MixMonoToStereo) { mixShape("MixMonoToStereo", 1, 2, ChannelCountMode::Explicit, ChannelInterpretation::Speakers); }
TEST(WebAudioGraphBench, MixMonoToQuad) { mixShape("MixMonoToQuad", 1, 4, ChannelCountMode::Explicit, ChannelInterpretation::Speakers); }
TEST(WebAudioGraphBench, MixMonoTo51) { mixShape("MixMonoTo51", 1, 6, ChannelCountMode::Explicit, ChannelInterpretation::Speakers); }
TEST(WebAudioGraphBench, MixStereoToQuad) { mixShape("MixStereoToQuad", 2, 4, ChannelCountMode::Explicit, ChannelInterpretation::Speakers); }
TEST(WebAudioGraphBench, MixStereoTo51) { mixShape("MixStereoTo51", 2, 6, ChannelCountMode::Explicit, ChannelInterpretation::Speakers); }
TEST(WebAudioGraphBench, MixQuadTo51) { mixShape("MixQuadTo51", 4, 6, ChannelCountMode::Explicit, ChannelInterpretation::Speakers); }
TEST(WebAudioGraphBench, MixStereoToMono) { mixShape("MixStereoToMono", 2, 1, ChannelCountMode::Explicit, ChannelInterpretation::Speakers); }
TEST(WebAudioGraphBench, MixQuadToMono) { mixShape("MixQuadToMono", 4, 1, ChannelCountMode::Explicit, ChannelInterpretation::Speakers); }
TEST(WebAudioGraphBench, MixQuadToStereo) { mixShape("MixQuadToStereo", 4, 2, ChannelCountMode::Explicit, ChannelInterpretation::Speakers); }
TEST(WebAudioGraphBench, Mix51ToMono) { mixShape("Mix51ToMono", 6, 1, ChannelCountMode::Explicit, ChannelInterpretation::Speakers); }
TEST(WebAudioGraphBench, Mix51ToStereo) { mixShape("Mix51ToStereo", 6, 2, ChannelCountMode::Explicit, ChannelInterpretation::Speakers); }
TEST(WebAudioGraphBench, MixMaxMode51) { mixShape("MixMaxMode51", 6, 2, ChannelCountMode::Max, ChannelInterpretation::Speakers); }
TEST(WebAudioGraphBench, MixClampedMaxMode) { mixShape("MixClampedMaxMode", 6, 4, ChannelCountMode::ClampedMax, ChannelInterpretation::Speakers); }
TEST(WebAudioGraphBench, MixDiscreteUp) { mixShape("MixDiscreteUp", 2, 6, ChannelCountMode::Explicit, ChannelInterpretation::Discrete); }
TEST(WebAudioGraphBench, MixDiscreteDown) { mixShape("MixDiscreteDown", 6, 2, ChannelCountMode::Explicit, ChannelInterpretation::Discrete); }

// Two sources of different channel counts into one input: the input's mode mixes both.
TEST(WebAudioGraphBench, MixTwoSources)
{
    benchGraph("MixTwoSources", passesLight, [](GraphScope& scope) {
        auto mono = bufferSource(scope.context, 1);
        auto quad = bufferSource(scope.context, 4);
        auto sum = gainNode(scope.context, 0.4f);
        link(mono, sum);
        link(quad, sum);
        linkDestination(sum, scope);
    });
}

// Up- and down-mixing: mono, stereo, quad and 5.1 sources into gains with each channelCountMode and
// interpretation, all into the one destination.
TEST(WebAudioGraphBench, UpDownMix)
{
    benchGraph("UpDownMix", passesLight, [](GraphScope& scope) {
        static constexpr unsigned sourceChannels[] = { 1, 2, 4, 6 };
        static constexpr ChannelCountMode modes[] = { ChannelCountMode::Max, ChannelCountMode::ClampedMax, ChannelCountMode::Explicit };
        static constexpr ChannelInterpretation interpretations[] = { ChannelInterpretation::Speakers, ChannelInterpretation::Discrete };
        Vector<Ref<AudioNode>> gains;
        for (unsigned channels : sourceChannels) {
            for (auto mode : modes) {
                for (auto interpretation : interpretations) {
                    auto source = bufferSource(scope.context, channels);
                    auto gain = gainNode(scope.context, 0.5f);
                    must(gain->setChannelCountMode(mode));
                    if (mode == ChannelCountMode::Explicit)
                        must(gain->setChannelCount(channels == 2 ? 4 : 2));
                    must(gain->setChannelInterpretation(interpretation));
                    link(source, gain);
                    gains.append(Ref<AudioNode>(WTF::move(gain)));
                }
            }
        }
        auto sum = sumTree(scope.context, WTF::move(gains), 0.5f);
        linkDestination(sum, scope);
    });
}

// All filter types: eight biquads in parallel, one per type.
TEST(WebAudioGraphBench, BiquadAllTypes)
{
    benchGraph("BiquadAllTypes", passesLight, [](GraphScope& scope) {
        static constexpr BiquadFilterType types[] = { BiquadFilterType::Lowpass, BiquadFilterType::Highpass, BiquadFilterType::Bandpass, BiquadFilterType::Lowshelf, BiquadFilterType::Highshelf, BiquadFilterType::Peaking, BiquadFilterType::Notch, BiquadFilterType::Allpass };
        auto source = bufferSource(scope.context, 2);
        Vector<Ref<AudioNode>> filters;
        for (auto type : types) {
            auto filter = take(scope.context.createBiquadFilter());
            filter->setType(type);
            filter->frequency().setValue(1200);
            filter->q().setValue(4);
            filter->gain().setValue(6);
            link(source, filter);
            filters.append(Ref<AudioNode>(WTF::move(filter)));
        }
        auto sum = sumTree(scope.context, WTF::move(filters), 0.5f);
        linkDestination(sum, scope);
    });
}

// Not a shape: a process that starts and exits as a shape's does, so the comparison can subtract the start-up cost.
TEST(WebAudioGraphBench, StartUp)
{
}

// ---------------------------------------------------------------------------------------------------------------
// Large graphs.

// A voice: a source of one of three kinds, a filter, a delay and a gain.
static Ref<AudioNode> makeVoice(GraphScope& scope, unsigned index)
{
    Ref<AudioNode> head = [&] -> Ref<AudioNode> {
        if (!(index % 3))
            return bufferSource(scope.context, 1 + index % 2, true, 1.0f + 0.05f * (index % 5), 10.0f * index);
        if (index % 3 == 1)
            return oscillator(scope.context, static_cast<OscillatorType>(index % 4), 110.0f * (1 + index % 7), 3.0f * index);
        return constantSource(scope.context, 0.1f + 0.01f * index);
    }();
    auto filter = take(scope.context.createBiquadFilter());
    filter->setType(static_cast<BiquadFilterType>(index % 8));
    filter->frequency().setValue(400.0f + 300.0f * (index % 6));
    filter->q().setValue(2);
    filter->gain().setValue(5);
    auto delay = take(scope.context.createDelay(0.5));
    delay->delayTime().setValue(0.01f * (1 + index % 5));
    auto level = gainNode(scope.context, 0.2f);
    if (index % 4 == 1) {
        must(level->gain().setValueAtTime(0.05f, 0));
        must(level->gain().linearRampToValueAtTime(0.25f, 0.8));
    }
    must(head->connect(filter.get(), 0, 0));
    link(filter, delay);
    link(delay, level);
    if (!(index % 4)) {
        PannerOptions options;
        options.positionX = static_cast<float>(index % 7) - 3;
        options.positionZ = 1 + static_cast<float>(index % 5);
        auto panner = take(PannerNode::create(scope.context, options));
        link(level, panner);
        return panner;
    }
    return level;
}

// Sixty-four voices of every kind, summed through a tree of gains, a compressor, a convolver mixed with the dry signal,
// and an analyser, into the destination.
TEST(WebAudioGraphBench, LargeMixedGraph)
{
    benchGraph("LargeMixedGraph", passesHeavy, [](GraphScope& scope) {
        Vector<Ref<AudioNode>> voices;
        for (unsigned i = 0; i < 64; ++i)
            voices.append(makeVoice(scope, i));
        auto mix = sumTree(scope.context, WTF::move(voices), 0.5f);

        auto compressor = take(scope.context.createDynamicsCompressor());
        link(mix, compressor);

        auto convolver = take(ConvolverNode::create(scope.context));
        must(convolver->setBufferForBindings(makeImpulse(scope.context, 2, 4096, 0.9993f).ptr()));
        auto wet = gainNode(scope.context, 0.3f);
        auto dry = gainNode(scope.context, 0.8f);
        auto master = gainNode(scope.context, 0.9f);
        link(compressor, convolver);
        link(convolver, wet);
        link(compressor, dry);
        link(wet, master);
        link(dry, master);

        AnalyserOptions analyserOptions;
        auto analyser = take(AnalyserNode::create(scope.context, analyserOptions));
        link(master, analyser);
        linkDestination(analyser, scope);
        scope.afterRender = [analyser](GraphDigest& digest) {
            auto frequency = Float32Array::create(analyser->frequencyBinCount());
            analyser->getFloatFrequencyData(frequency);
            for (float value : frequency->typedSpan())
                digest.add(value);
        };
    });
}

// A long chain of nodes of mixed kinds: the pull passes through every one of them in turn.
TEST(WebAudioGraphBench, LargeChain)
{
    benchGraph("LargeChain", passesHeavy, [](GraphScope& scope) {
        auto source = bufferSource(scope.context, 2);
        Ref<AudioNode> tail = source;
        for (unsigned i = 0; i < 48; ++i) {
            Ref<AudioNode> next = [&] -> Ref<AudioNode> {
                if (!(i % 3))
                    return gainNode(scope.context, 0.98f);
                if (i % 3 == 1) {
                    auto filter = take(scope.context.createBiquadFilter());
                    filter->setType(static_cast<BiquadFilterType>(i % 8));
                    filter->frequency().setValue(2000);
                    return filter;
                }
                auto delay = take(scope.context.createDelay(0.1));
                delay->delayTime().setValue(0.0005f * (i % 7));
                return delay;
            }();
            must(tail->connect(next.get(), 0, 0));
            tail = WTF::move(next);
        }
        must(tail->connect(scope.context.destination(), 0, 0));
    });
}

} // namespace TestWebKitAPI

#endif // ENABLE(WEB_AUDIO)
