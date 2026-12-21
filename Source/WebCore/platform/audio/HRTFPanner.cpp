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

#include "config.h"

#if ENABLE(WEB_AUDIO)

#include "HRTFPanner.h"

#include "AudioBus.h"
#include "AudioUtilities.h"
#include "HRTFDatabaseLoader.h"
#include "WebCore-Swift.h"
#include <algorithm>
#include <wtf/MathExtras.h>
#include <wtf/TZoneMallocInlines.h>

namespace WebCore {

WTF_MAKE_TZONE_ALLOCATED_IMPL(HRTFPanner);

HRTFPanner::HRTFPanner(float sampleRate, HRTFDatabaseLoader* databaseLoader)
    : m_databaseLoader(databaseLoader)
    , m_swift(makeUnique<AudioDSPSwiftState<HRTFPannerKernel>>(makeHRTFPannerKernel(sampleRate, hrtfFFTSizeForSampleRate(sampleRate), maxDelayTimeSeconds, AudioUtilities::timeToSampleFrame(maxDelayTimeSeconds, sampleRate, AudioUtilities::SampleFrameRounding::Up))))
{
    ASSERT(databaseLoader);
}

HRTFPanner::~HRTFPanner() = default;

void HRTFPanner::pan(double desiredAzimuth, double elevation, AudioBus& inputBus, AudioBus& outputBus, size_t framesToProcess)
{
    unsigned numInputChannels = inputBus.numberOfChannels();

    bool isInputGood = numInputChannels >= 1 && numInputChannels <= 2;
    ASSERT(isInputGood);

    bool isOutputGood = outputBus.numberOfChannels() == 2 && framesToProcess <= outputBus.length();
    ASSERT(isOutputGood);

    if (!isInputGood || !isOutputGood) {
        outputBus.zero();
        return;
    }

    // This code only runs as long as the context is alive and after database has been loaded.
    auto* database = m_databaseLoader->database();
    ASSERT(database);
    if (!database) {
        outputBus.zero();
        return;
    }

    // IRCAM HRTF azimuths values from the loaded database is reversed from the panner's notion of azimuth.
    double azimuth = -desiredAzimuth;

    bool isAzimuthGood = azimuth >= -180.0 && azimuth <= 180.0;
    ASSERT(isAzimuthGood);
    if (!isAzimuthGood) {
        outputBus.zero();
        return;
    }

    size_t alignmentL = audioBusChannelAlignment(outputBus, 0);
    size_t alignmentR = audioBusChannelAlignment(outputBus, 1);

    bool areKernelsGood = hrtfPan(m_swift->kernel, database->kernel, azimuth, elevation, &inputBus, &outputBus, framesToProcess, alignmentL, alignmentR);
    ASSERT(areKernelsGood);
    if (!areKernelsGood)
        outputBus.zero();
}

} // namespace WebCore

#endif // ENABLE(WEB_AUDIO)
