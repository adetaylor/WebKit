/*
 * Copyright (C) 2023 Apple Inc. All rights reserved.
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

#include "BufferIdentifierSet.h"
#include "Connection.h"
#include "ImageBufferSetIdentifier.h"
#include "MarkSurfacesAsVolatileRequestIdentifier.h"
#include "MessageNames.h"
#include "PrepareBackingStoreBuffersData.h"
#include "RemoteGraphicsContextProxy.h"
#include "RemoteImageBufferSetConfiguration.h"
#include "RenderingUpdateID.h"
#include "WorkQueueMessageReceiver.h"
#include <wtf/AbstractCanMakeCheckedPtr.h>
#include <wtf/CheckedRef.h>
#include <wtf/Identified.h>
#include <wtf/Lock.h>
#include <wtf/TZoneMallocInlines.h>

#if ENABLE(MODEL_PROCESS) && ENABLE(SPATIAL_PORTAL)
#include <wtf/CompletionHandler.h>
#include <wtf/MachSendRight.h>
#endif

#if ENABLE(GPU_PROCESS)

namespace IPC {
class Connection;
class Decoder;
class StreamClientConnection;
}

namespace WebKit {

class RemoteImageBufferSetProxyFlushFence;
struct BufferSetBackendHandle;

class ThreadSafeImageBufferSetFlusher {
    WTF_MAKE_TZONE_ALLOCATED_INLINE(ThreadSafeImageBufferSetFlusher);
    WTF_MAKE_NONCOPYABLE(ThreadSafeImageBufferSetFlusher);
public:
    enum class FlushType {
        BackendHandlesOnly,
        BackendHandlesAndDrawing,
    };

    ThreadSafeImageBufferSetFlusher() = default;
    virtual ~ThreadSafeImageBufferSetFlusher() = default;
    // Returns true if flush succeeded, false if it failed.
    virtual bool flushAndCollectHandles(HashMap<ImageBufferSetIdentifier, std::unique_ptr<BufferSetBackendHandle>>&) = 0;
};

class ImageBufferSetClient : public AbstractCanMakeCheckedPtr {
public:
    virtual ~ImageBufferSetClient() = default;

    virtual void setNeedsDisplay() = 0;
};

// A RemoteImageBufferSet is a set of three ImageBuffers (front, back, secondary back) owned by the GPU process,
// for the purpose of drawing successive layer frames.
// To draw a frame, the consumer allocates a new RemoteGraphicsContextProxy and
// asks the RemoteImageBufferSet set to map it to an appropriate new front
// buffer (either by picking one of the back buffers, or by allocating a new
// one). It then copies across the pixels from the previous front buffer,
// clips to the dirty region and clears that region.
// Usage is done through RemoteRenderingBackendProxy::prepareImageBufferSetsForDisplay,
// so that a Vector of RemoteImageBufferSets can be used with a single
// IPC call.
class SWIFT_PRIVATE_FILEID("WebKit/RemoteImageBufferSetProxy.swift") RemoteImageBufferSetProxy : public IPC::WorkQueueMessageReceiver<WTF::DestructionThread::MainRunLoop>, public Identified<ImageBufferSetIdentifier> {
public:
    ImageBufferSetIdentifier bufferSetIdentifier() const { return identifier(); }
    static Ref<RemoteImageBufferSetProxy> create(RemoteRenderingBackendProxy&, ImageBufferSetClient&);
    ~RemoteImageBufferSetProxy();

    OptionSet<BufferInSetType> requestedVolatility() { return m_requestedVolatility; }
    OptionSet<BufferInSetType> confirmedVolatility() { return m_confirmedVolatility; }
    NODELETE void clearVolatility();
    NODELETE void addRequestedVolatility(OptionSet<BufferInSetType> request);
    NODELETE void setConfirmedVolatility(OptionSet<BufferInSetType> types);

    void setNeedsDisplay();

    // True if the GPU process reported that the last prepare didn't produce a front buffer.
    bool remoteFrontBufferIsMissing();

#if PLATFORM(COCOA)
    void prepareToDisplay(WebCore::Region dirtyRegion, bool supportsPartialRepaint, bool hasEmptyDirtyRegion, bool drawingRequiresClearedPixels);
#endif

    NODELETE WebCore::GraphicsContext& context() LIFETIME_BOUND;
    bool hasContext() const { return !!m_context; }

    RemoteGraphicsContextIdentifier contextIdentifier() const { return m_contextIdentifier; }

    std::unique_ptr<ThreadSafeImageBufferSetFlusher> flushFrontBufferAsync(ThreadSafeImageBufferSetFlusher::FlushType);
    // Implemented in Swift: sends SubmitDrawingCommands through the generated sender.
    void submitDrawingCommands();

    void setConfiguration(RemoteImageBufferSetConfiguration);
    void willPrepareForDisplay();
    void disconnect();

#if ENABLE(RE_DYNAMIC_CONTENT_SCALING)
    std::optional<WebCore::DynamicContentScalingDisplayList> dynamicContentScalingDisplayList();
#endif

#if ENABLE(MODEL_PROCESS) && ENABLE(SPATIAL_PORTAL)
    // Shares the current front buffer so another process can display it, replying on the main run loop. There is no
    // buffer to share while one is being prepared for display, or before the first one is painted.
    void frontBufferForExternalRead(CompletionHandler<void(std::optional<MachSendRight>&&)>&&);
#endif

    unsigned generation() const { return m_generation; }
    void close();

private:
    RemoteImageBufferSetProxy(RemoteRenderingBackendProxy&, ImageBufferSetClient&);
    // C++ for the sends that stay: UpdateConfiguration and DynamicContentScalingDisplayList (each is part of a body that
    // Swift cannot write, with its cause there), and the ones with an asynchronous reply, which have no generated sender.
    template<typename T> auto send(T&& message);
    template<typename T> auto sendSync(T&& message);
    template<typename T, typename C> auto sendWithAsyncReply(T&& message, C&& handler);
    RefPtr<IPC::StreamClientConnection> connection() const;
    void didBecomeUnresponsive() const;
    // The log line of a send that failed, written in C++ with IPC::description() and errorAsString(), which return an
    // ASCIILiteral.
    void logSendFailure(IPC::MessageName, IPC::Error) const;
    // Sends UpdateConfiguration, then makes the context for the configuration, with the generated Messages types and the
    // context's transform, in C++.
    void updateConfiguration(RemoteRenderingBackendProxy&);
    // The lock is a C++ type that Swift cannot name, so these hold it for the guarded fields only, and the Swift
    // members (willPrepareForDisplay, close, remoteFrontBufferIsMissing, disconnect) call them.
    bool storedRemoteFrontBufferIsMissing()
    {
        Locker locker { m_lock };
        return m_remoteFrontBufferIsMissing;
    }
    void markDisconnected()
    {
        Locker locker { m_lock };
        m_prepareForDisplayIsPending = false;
        // The remote buffers went away with the connection. Mark the front buffer missing so that the first
        // prepare on the new connection repaints the whole layer, even if the dirty region from
        // gpuProcessConnectionWasDestroyed() was already consumed by a rendering update on the old connection.
        m_remoteFrontBufferIsMissing = true;
        m_generation++;
        m_remoteNeedsConfigurationUpdate = true;
        m_context = std::nullopt;
    }
    void markPrepareForDisplayPending()
    {
        Locker locker { m_lock };
        m_prepareForDisplayIsPending = true;
        m_remoteFrontBufferIsMissing = false;
    }
    void markClosed()
    {
        Locker locker { m_lock };
        m_closed = true;
        m_client = nullptr;
    }
#if PLATFORM(COCOA)
    // The sent data is a C++ aggregate over this image buffer set, built here.
    void sendPrepareImageBufferSetForDisplay(RemoteRenderingBackendProxy&, WebCore::Region, bool supportsPartialRepaint, bool hasEmptyDirtyRegion, bool drawingRequiresClearedPixels);
#endif

    const RemoteGraphicsContextIdentifier m_contextIdentifier { RemoteGraphicsContextIdentifier::generate() };
    WeakPtr<RemoteRenderingBackendProxy> m_remoteRenderingBackendProxy;
    std::optional<RemoteGraphicsContextProxy> m_context;

    CheckedPtr<ImageBufferSetClient> m_client;

    OptionSet<BufferInSetType> m_requestedVolatility;
    OptionSet<BufferInSetType> m_confirmedVolatility;

    RemoteImageBufferSetConfiguration m_configuration;

    unsigned m_generation { 0 };
    bool m_remoteNeedsConfigurationUpdate { false };

    SWIFT_UNAVAILABLE_IN_SWIFT Lock m_lock;
    SWIFT_UNAVAILABLE_IN_SWIFT bool m_prepareForDisplayIsPending WTF_GUARDED_BY_LOCK(m_lock) { false };
    SWIFT_UNAVAILABLE_IN_SWIFT bool m_remoteFrontBufferIsMissing WTF_GUARDED_BY_LOCK(m_lock) { false };
    SWIFT_UNAVAILABLE_IN_SWIFT bool m_closed WTF_GUARDED_BY_LOCK(m_lock) { false };
} DERIVED_CLASS_SWIFT_SHARED_REFERENCE(.ref, .deref);

inline TextStream& operator<<(TextStream& ts, RemoteImageBufferSetProxy& bufferSet)
{
    ts << bufferSet.identifier();
    return ts;
}

} // namespace WebKit

#endif // ENABLE(GPU_PROCESS)
