/*
 * Copyright (C) 2016-2021 Apple Inc. All rights reserved.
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
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. ``AS IS'' AND ANY
 * EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
 * CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
 * EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
 * PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
 * PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
 * OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
 * OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE. 
 */

#import "config.h"
#import "AVAssetMIMETypeCache.h"

#if PLATFORM(COCOA)

#import "AVAssetMIMETypeCacheSwift.h"
#import "ContentType.h"
#import "SourceBufferParserWebM.h"
#import "WebCore-Swift.h"
#import "WebMAudioUtilitiesCocoa.h"
#import <pal/spi/cocoa/AVFoundationSPI.h>
#import <pal/spi/cocoa/AudioToolboxSPI.h>
#import <wtf/SortedArrayMap.h>
#import <wtf/text/MakeString.h>

#import <pal/cf/CoreMediaSoftLink.h>
#import <pal/cocoa/AVFoundationSoftLink.h>

namespace WebCore {

AVAssetMIMETypeCache& AVAssetMIMETypeCache::singleton()
{
    static NeverDestroyed<AVAssetMIMETypeCache> cache;
    return cache.get();
}

bool AVAssetMIMETypeCache::isAvailable() const
{
#if ENABLE(VIDEO) && USE(AVFOUNDATION)
    return PAL::isAVFoundationFrameworkAvailable();
#else
    return false;
#endif
}

// FIXME: Move this member to Swift when MIMETypeCache::canDecodeType, which calls it, is ported to Swift.
bool AVAssetMIMETypeCache::canDecodeExtendedType(const ContentType& typeParameter)
{
#if ENABLE(VIDEO) && USE(AVFOUNDATION)
    ASSERT(isAvailable());
    return avAssetMIMETypeCacheCanDecodeExtendedType(typeParameter.raw());
#else
    UNUSED_PARAM(typeParameter);
    return false;
#endif
}

// FIXME: Move this member to Swift when MIMETypeCache::canDecodeType, which calls it, is ported to Swift.
bool AVAssetMIMETypeCache::isUnsupportedContainerType(const String& type)
{
    return type.is8Bit() ? avAssetMIMETypeCacheIsUnsupportedContainerType8(type.span8()) : avAssetMIMETypeCacheIsUnsupportedContainerType16(type.span16());
}

// FIXME: Move this member to Swift when MIMETypeCache::canDecodeType, which calls it, is ported to Swift.
bool AVAssetMIMETypeCache::isStaticContainerType(StringView type)
{
    return type.is8Bit() ? avAssetMIMETypeCacheIsStaticContainerType8(type.span8()) : avAssetMIMETypeCacheIsStaticContainerType16(type.span16());
}

void AVAssetMIMETypeCache::addSupportedTypes(const Vector<String>& types)
{
    MIMETypeCache::addSupportedTypes(types);
    if (m_cacheTypeCallback)
        m_cacheTypeCallback(types);
}

void AVAssetMIMETypeCache::initializeCache(HashSet<String>& cache)
{
#if ENABLE(VIDEO) && USE(AVFOUNDATION)
    if (!isAvailable())
        return;

    for (NSString *type in [PAL::getAVURLAssetClassSingleton() audiovisualMIMETypes])
        cache.add(type);

    if (m_cacheTypeCallback)
        m_cacheTypeCallback(copyToVector(cache));
#endif
}

}

#endif
