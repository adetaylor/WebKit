/*
 * Copyright (C) 2021 Apple Inc. All rights reserved.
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

#import "config.h"
#import "SharedRoutingArbitrator.h"

#if ENABLE(ROUTING_ARBITRATION) && HAVE(AVAUDIO_ROUTING_ARBITER)

#import "Logging.h"
#import <wtf/LoggerHelper.h>
#import <wtf/NeverDestroyed.h>
#import <wtf/TZoneMallocInlines.h>

#import <AVFAudio/AVAudioRoutingArbiter.h>
#import <pal/cocoa/AVFoundationSoftLink.h>

namespace WebCore {

WTF_MAKE_TZONE_ALLOCATED_IMPL(SharedRoutingArbitratorToken);

#define TOKEN_LOGIDENTIFIER(token) WTF::Logger::LogSiteIdentifier(logClassName(), __func__, token.logIdentifier())

UniqueRef<SharedRoutingArbitratorToken> SharedRoutingArbitratorToken::create()
{
    return makeUniqueRef<SharedRoutingArbitratorToken>();
}

SharedRoutingArbitratorToken::~SharedRoutingArbitratorToken()
{
    if (m_logIdentifier)
        sharedRoutingArbitrationTokenDestroyed(m_logIdentifier);
}

uint64_t SharedRoutingArbitratorToken::logIdentifier() const
{
    if (!m_logIdentifier)
        m_logIdentifier = LoggerHelper::uniqueLogIdentifier();

    return m_logIdentifier;
}

SharedRoutingArbitrator& SharedRoutingArbitrator::sharedInstance()
{
    static NeverDestroyed<SharedRoutingArbitrator> instance;
    return instance;
}

bool SharedRoutingArbitrator::isInRoutingArbitrationForToken(const SharedRoutingArbitratorToken& token)
{
    return sharedRoutingArbitrationIsLive(token.logIdentifier());
}

void SharedRoutingArbitrator::beginRoutingArbitrationForToken(const SharedRoutingArbitratorToken& token, AudioSession::CategoryType requestedCategory, ArbitrationCallback&& callback)
{
    ASSERT(!isInRoutingArbitrationForToken(token));

    auto identifier = TOKEN_LOGIDENTIFIER(token);
    ALWAYS_LOG_IF(m_logger, identifier, requestedCategory);

    if (sharedRoutingArbitrationIsSetupOngoing()) {
        ALWAYS_LOG_IF(m_logger, identifier, "enqueing callback, arbitration ongoing");
        sharedRoutingArbitrationEnqueue(token.logIdentifier(), [this, callback = WTF::move(callback), identifier = WTF::move(identifier)](RoutingArbitrationError error, DefaultRouteChanged routeChanged) mutable {
            ALWAYS_LOG_IF(m_logger, identifier, "pending arbitration finished, error = ", error, ", routeChanged = ", routeChanged);
            callback(error, routeChanged);
        });

        return;
    }

    SharedRoutingArbitrationCallbackArgument argument { WTF::move(callback) };
    if (sharedRoutingArbitrationGrantIfCovered(token.logIdentifier(), m_currentCategory, requestedCategory, argument)) {
        ALWAYS_LOG_IF(m_logger, identifier, "ignoring, nothing to change");
        return;
    }

    if (m_currentCategory) {
        ALWAYS_LOG_IF(m_logger, identifier, "leaving current arbitration");
        [[PAL::getAVAudioRoutingArbiterClassSingleton() sharedRoutingArbiter] leaveArbitration];
    }

    m_currentCategory = requestedCategory;

    auto arbitrationCategory = static_cast<AVAudioRoutingArbitrationCategory>(sharedRoutingArbitrationArbiterCategory(requestedCategory));

    sharedRoutingArbitrationEnqueue(token.logIdentifier(), argument.take());

    [[PAL::getAVAudioRoutingArbiterClassSingleton() sharedRoutingArbiter] beginArbitrationWithCategory:arbitrationCategory completionHandler:[this, identifier = WTF::move(identifier)](BOOL defaultDeviceChanged, NSError * _Nullable error) mutable {
        callOnMainRunLoop([this, defaultDeviceChanged, error = retainPtr(error), identifier = WTF::move(identifier)] {
            if (error)
                ERROR_LOG(identifier, error.get(), ", routeChanged = ", !!defaultDeviceChanged);

            // FIXME: Do we need to reset sample rate and buffer size if the default device changes?

            ALWAYS_LOG_IF(m_logger, identifier, "arbitration completed, category = ", m_currentCategory ? *m_currentCategory : AudioSession::CategoryType::None, ", default device changed = ", !!defaultDeviceChanged);

            sharedRoutingArbitrationComplete(error ? RoutingArbitrationError::Failed : RoutingArbitrationError::None, defaultDeviceChanged);
        });
    }];
}

void SharedRoutingArbitrator::endRoutingArbitrationForToken(const SharedRoutingArbitratorToken& token)
{
    ALWAYS_LOG_IF(m_logger, TOKEN_LOGIDENTIFIER(token));

    if (!sharedRoutingArbitrationEnd(token.logIdentifier()))
        return;

    m_currentCategory.reset();
    [[PAL::getAVAudioRoutingArbiterClassSingleton() sharedRoutingArbiter] leaveArbitration];
}

void SharedRoutingArbitrator::setLogger(const Logger& logger)
{
    if (!m_logger)
        m_logger = logger;
}

const Logger& SharedRoutingArbitrator::logger()
{
    ASSERT(m_logger);
    return *m_logger.get();
}

WTFLogChannel& SharedRoutingArbitrator::logChannel() const
{
    return LogMedia;
}

}
#endif
