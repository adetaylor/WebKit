/*
 * Copyright (C) 2010, 2014, 2015 Apple Inc. All rights reserved.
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

#pragma once

#include <WebCore/AnimationFrameRate.h>
#include <WebCore/DisplayUpdate.h>
#include <WebCore/PlatformScreen.h>
#include <wtf/CheckedPtr.h>
#include <wtf/HashSet.h>
#include <wtf/Lock.h>
#include <wtf/RefPtr.h>
#include <wtf/SwiftBridging.h>
#include <wtf/ThreadSafeWeakPtr.h>
#include <wtf/text/TextStream.h>

namespace WebCore {

class DisplayAnimationClient;
class DisplayRefreshMonitorClient;
class DisplayRefreshMonitorFactory;

class DisplayRefreshMonitor : public ThreadSafeRefCountedAndCanMakeThreadSafeWeakPtr<DisplayRefreshMonitor> {
    friend class DisplayRefreshMonitorManager;
public:
    static RefPtr<DisplayRefreshMonitor> create(DisplayRefreshMonitorFactory*, PlatformDisplayID);
    WEBCORE_EXPORT virtual ~DisplayRefreshMonitor();
    
    WEBCORE_EXPORT virtual void stop();

    // Return true if callback request was scheduled, false if it couldn't be
    // (e.g., hardware refresh is not available)
    WEBCORE_EXPORT virtual bool requestRefreshCallback();

    void windowScreenDidChange(PlatformDisplayID);
    
    bool hasClients() const { return m_clients.size(); }
    void addClient(DisplayRefreshMonitorClient&);
    bool removeClient(DisplayRefreshMonitorClient&);

    void clientPreferredFramesPerSecondChanged(DisplayRefreshMonitorClient&);
    std::optional<FramesPerSecond> maxClientPreferredFramesPerSecond() const { return m_maxClientPreferredFramesPerSecond; }

    virtual std::optional<FramesPerSecond> displayNominalFramesPerSecond() { return std::nullopt; }

    PlatformDisplayID displayID() const { return m_displayID; }

    static RefPtr<DisplayRefreshMonitor> createDefaultDisplayRefreshMonitor(PlatformDisplayID);
    WEBCORE_EXPORT virtual void displayLinkFired(DisplayUpdate);

protected:
    WEBCORE_EXPORT explicit DisplayRefreshMonitor(PlatformDisplayID);

    WEBCORE_EXPORT virtual void dispatchDisplayDidRefresh(DisplayUpdate);

    Lock& lock() LIFETIME_BOUND WTF_RETURNS_LOCK(m_lock) { return m_lock; }
    SWIFT_UNSAFE void setMaxUnscheduledFireCount(unsigned count) WTF_REQUIRES_LOCK(m_lock) { m_maxUnscheduledFireCount = count; }

    // FIXME: (rdar://192229417) Swift cannot import WTF::Lock or its thread-safety annotations, so a Swift body takes m_lock through these two.
    // Both are unsafe: a stray call leaves the lock held or released under a caller that did not take it.
    SWIFT_UNSAFE void lockForSwift() WTF_ACQUIRES_LOCK(m_lock) { m_lock.lock(); }
    SWIFT_UNSAFE void unlockForSwift() WTF_RELEASES_LOCK(m_lock) { m_lock.unlock(); }

    // Swift imports the TextStream& that operator<< returns as an unsafe pointer, so Swift logs the monitor's address through this.
    void writeAddress(TextStream& ts) const { ts << this; }

    // Returns true if the start was successful.
    WEBCORE_EXPORT virtual bool startNotificationMechanism() = 0;
    WEBCORE_EXPORT virtual void stopNotificationMechanism() = 0;

    SWIFT_UNSAFE bool isScheduled() const WTF_REQUIRES_LOCK(m_lock) { return m_scheduled; }
    SWIFT_UNSAFE void setIsScheduled(bool scheduled) WTF_REQUIRES_LOCK(m_lock) { m_scheduled = scheduled; }

    SWIFT_UNSAFE bool isPreviousFrameDone() const WTF_REQUIRES_LOCK(m_lock) { return m_previousFrameDone; }
    SWIFT_UNSAFE void setIsPreviousFrameDone(bool done) WTF_REQUIRES_LOCK(m_lock) { m_previousFrameDone = done; }

    WEBCORE_EXPORT void displayDidRefresh(DisplayUpdate);

    NODELETE SWIFT_UNSAFE bool firedAndReachedMaxUnscheduledFireCount() WTF_REQUIRES_LOCK(m_lock);

private:
    virtual void adjustPreferredFramesPerSecond(FramesPerSecond) { }

    NODELETE std::optional<FramesPerSecond> maximumClientPreferredFramesPerSecond() const;
    void computeMaxPreferredFramesPerSecond();

    // FIXME: (rdar://191435358) Swift cannot operate on a HashSet of CheckedPtr without `unsafe`, so the client set mechanics stay in this helper.
    bool eraseClient(DisplayRefreshMonitorClient&);

    HashSet<CheckedPtr<DisplayRefreshMonitorClient>> m_clients;
    HashSet<CheckedPtr<DisplayRefreshMonitorClient>>* m_clientsToBeNotified { nullptr };

    PlatformDisplayID m_displayID { 0 };
    std::optional<FramesPerSecond> m_maxClientPreferredFramesPerSecond;

    Lock m_lock;
    bool m_scheduled WTF_GUARDED_BY_LOCK(m_lock) { false };
    bool m_previousFrameDone WTF_GUARDED_BY_LOCK(m_lock) { true };
    
    unsigned m_unscheduledFireCount WTF_GUARDED_BY_LOCK(m_lock) { 0 };
    unsigned m_maxUnscheduledFireCount WTF_GUARDED_BY_LOCK(m_lock) { 0 };
} DERIVED_CLASS_SWIFT_SHARED_REFERENCE(.ref, .deref) SWIFT_PRIVATE_FILEID("WebCore/DisplayRefreshMonitor.swift");

}
