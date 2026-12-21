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

#ifndef HRTFPanner_h
#define HRTFPanner_h

#include "AudioDSPBoundaryTypes.h"
#include <memory>
#include <wtf/RefPtr.h>
#include <wtf/TZoneMalloc.h>

namespace WebCore {

class AudioBus;
class HRTFDatabaseLoader;
class HRTFPannerKernel;

// The HRTF panning model's state: the kernel in Swift and the database it pans with.
class HRTFPanner final {
    WTF_MAKE_TZONE_ALLOCATED(HRTFPanner);
public:
    // The value of 2 milliseconds is larger than the largest delay which exists in any HRTFKernel from the default HRTFDatabase (0.0136 seconds).
    // We ASSERT the delay values used in process() with this value.
    static constexpr double maxDelayTimeSeconds = 0.002;

    explicit HRTFPanner(float sampleRate, HRTFDatabaseLoader*);
    ~HRTFPanner();

    void pan(double azimuth, double elevation, AudioBus& inputBus, AudioBus& outputBus, size_t framesToProcess);

private:
    const RefPtr<HRTFDatabaseLoader> m_databaseLoader;

    std::unique_ptr<AudioDSPSwiftState<HRTFPannerKernel>> m_swift;
};

} // namespace WebCore

#endif // HRTFPanner_h
