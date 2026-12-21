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

#ifndef HRTFElevation_h
#define HRTFElevation_h

#include "AudioBus.h"
#include <wtf/text/WTFString.h>

namespace WebCore {

// The impulse responses of the default HRTF database, which HRTFPanner.swift loads into the HRTFDatabase.
class HRTFElevation final {
public:
    static void clearCache();

    // Whether the impulse responses of a subject are in one concatenated resource, rather than one resource per azimuth and elevation.
#if USE(CONCATENATED_IMPULSE_RESPONSES)
    static constexpr bool usesConcatenatedImpulseResponses() { return true; }
#else
    static constexpr bool usesConcatenatedImpulseResponses() { return false; }
#endif

    // A copy of the frames [startFrame, endFrame) of the concatenated impulse responses of the given HRTF database subject, which
    // are loaded once and cached, or null if they do not load or the range is not within them. The cached bus is never handed out,
    // since the loader threads of every sample rate read it.
    static RefPtr<AudioBus> concatenatedImpulseResponse(const String& subjectName, unsigned startFrame, unsigned endFrame);

    // The impulse response of the given HRTF database subject, azimuth and elevation (with negative elevations expressed as
    // angle + 360), from its own resource, sample-rate converted to sampleRate on loading.
    static RefPtr<AudioBus> impulseResponse(const String& subjectName, int azimuth, int positiveElevation, float sampleRate);
};

} // namespace WebCore

#endif // HRTFElevation_h
