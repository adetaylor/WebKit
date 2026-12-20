/*
 * Copyright (C) 2026 Apple Inc. All rights reserved.
 */

#pragma once

#include <array>
#include <cstdint>

// Deterministic inputs for MediaPlayerBench. Fixed seeds only.
namespace TestWebKitAPI::MediaPlayerBenchmark {

static constexpr unsigned corpusSize = 200;
static constexpr unsigned cueCount = 1000;
static constexpr size_t vttSmallBytes = 100 * 1024;
static constexpr size_t vttLargeBytes = 1024 * 1024;
static constexpr size_t remoteChunkBytes = 64 * 1024;

class Random {
public:
    explicit Random(uint64_t seed)
        : m_state(seed)
    {
    }
    unsigned below(unsigned bound)
    {
        m_state = m_state * 6364136223846793005ULL + 1442695040888963407ULL;
        return static_cast<unsigned>(m_state >> 33) % bound;
    }
private:
    uint64_t m_state;
};

} // namespace TestWebKitAPI::MediaPlayerBenchmark
