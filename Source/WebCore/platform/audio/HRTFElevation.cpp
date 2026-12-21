/*
 * Copyright (C) 2010 Google Inc. All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 *
 * 1.  Redistributions of source code must retain the above copyright
 *     notice, this list of conditions and the following disclaimer.
 * 2.  Redistributions in binary form must reproduce the above copyright
 *     notice, this list of conditions and the following disclaimer in the
 *     documentation and/or other materials provided with the distribution.
 * 3.  Neither the name of Apple Inc. ("Apple") nor the names of
 *     its contributors may be used to endorse or promote products derived
 *     from this software without specific prior written permission.
 *
 * THIS SOFTWARE IS PROVIDED BY APPLE AND ITS CONTRIBUTORS "AS IS" AND ANY
 * EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
 * WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
 * DISCLAIMED. IN NO EVENT SHALL APPLE OR ITS CONTRIBUTORS BE LIABLE FOR ANY
 * DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
 * (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
 * LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND
 * ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF
 * THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

#include "config.h"

#if ENABLE(WEB_AUDIO)

#include "HRTFElevation.h"

#include "AudioBus.h"
#include "AudioFileReader.h"
#include <algorithm>
#include <math.h>
#include <wtf/NeverDestroyed.h>
#include <wtf/text/MakeString.h>

namespace WebCore {

#if USE(CONCATENATED_IMPULSE_RESPONSES)
// Total number of components of an HRTF database.
constexpr size_t TotalNumberOfResponses = 240;

// Number of frames in an individual impulse response.
constexpr size_t ResponseFrameSize = 256;

// Sample-rate of the spatialization impulse responses as stored in the resource file.
// The impulse responses may be resampled to a different sample-rate (depending on the audio hardware) when they are loaded.
constexpr float ResponseSampleRate = 44100;

static Lock audioBusMapLock;
NODELETE static HashMap<String, Ref<AudioBus>>& concatenatedImpulseResponsesMap() WTF_REQUIRES_LOCK(audioBusMapLock)
{
    static NeverDestroyed<HashMap<String, Ref<AudioBus>>> audioBusMap;
    return audioBusMap;
}
#endif

// Lazily load a concatenated HRTF database for given subject and store it in a
// local hash table to ensure quick efficient future retrievals.
RefPtr<AudioBus> HRTFElevation::concatenatedImpulseResponse(const String& subjectName, unsigned startFrame, unsigned endFrame)
{
#if USE(CONCATENATED_IMPULSE_RESPONSES)
    RefPtr<AudioBus> bus;
    {
        Locker locker { audioBusMapLock };
        auto& cache = concatenatedImpulseResponsesMap();
        bus = cache.get(subjectName);
        if (!bus) {
            bus = AudioBus::loadPlatformResource(subjectName, ResponseSampleRate);
            ASSERT(bus);
            if (!bus)
                return nullptr;
            cache.add(subjectName.isolatedCopy(), *bus);
        }
    }

    size_t responseLength = bus->length();
    size_t expectedLength = static_cast<size_t>(TotalNumberOfResponses * ResponseFrameSize);

    // Check number of channels and length. For now these are fixed and known.
    bool isBusGood = responseLength == expectedLength && bus->numberOfChannels() == 2;
    ASSERT(isBusGood);
    if (!isBusGood)
        return nullptr;

    return AudioBus::createBufferFromRange(*bus, startFrame, endFrame);
#else
    UNUSED_PARAM(subjectName);
    UNUSED_PARAM(startFrame);
    UNUSED_PARAM(endFrame);
    return nullptr;
#endif
}

void HRTFElevation::clearCache()
{
#if USE(CONCATENATED_IMPULSE_RESPONSES)
    Locker locker { audioBusMapLock };
    concatenatedImpulseResponsesMap().clear();
#endif
}

RefPtr<AudioBus> HRTFElevation::impulseResponse(const String& subjectName, int azimuth, int positiveElevation, float sampleRate)
{
    // Construct the resource name from the subject name, azimuth, and elevation, for example:
    // "IRC_Composite_C_R0195_T015_P000"
    // Note: the passed in subjectName is not a string passed in via JavaScript or the web.
    // It's passed in as an internal ASCII identifier and is an implementation detail.
    auto resourceName = makeString("IRC_"_s, subjectName, "_C_R0195_T"_s, pad('0', 3, azimuth), "_P"_s, pad('0', 3, positiveElevation));
    return AudioBus::loadPlatformResource(resourceName, sampleRate);
}

} // namespace WebCore

#endif // ENABLE(WEB_AUDIO)
