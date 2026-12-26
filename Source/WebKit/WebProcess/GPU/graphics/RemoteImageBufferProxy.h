/*
 * Copyright (C) 2020-2022 Apple Inc. All rights reserved.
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

#if ENABLE(GPU_PROCESS)

#include "ImageBufferBackendHandle.h"
#include "RemoteGraphicsContextProxy.h"
#include "RemoteImageBufferMessages.h"
#include "RemoteRenderingBackendIdentifier.h"
#include "RemoteSerializedImageBufferIdentifier.h"
#include <WebCore/ImageBuffer.h>
#include <WebCore/ImageBufferBackend.h>
#include <wtf/Condition.h>
#include <wtf/Identified.h>
#include <wtf/Lock.h>
#include <wtf/TZoneMalloc.h>

namespace IPC {
class Connection;
}

namespace WebKit {

class RemoteRenderingBackendProxy;
class RemoteImageBufferProxyFlushFence;
// The template instantiations the Swift members are spelled with.
using UniqueSerializedImageBuffer = std::unique_ptr<WebCore::SerializedImageBuffer>;
#if PLATFORM(COCOA)
class DisplayBufferDisplayDelegate;
class DisplayBufferFence;
#endif

class SWIFT_PRIVATE_FILEID("WebKit/RemoteImageBufferProxy.swift") RemoteImageBufferProxy final : public WebCore::ImageBuffer {
    WTF_MAKE_TZONE_ALLOCATED(RemoteImageBufferProxy);
    friend class RemoteSerializedImageBufferProxy;
public:
    template<typename BackendType, typename... Args>
    static RefPtr<RemoteImageBufferProxy> create(const WebCore::ImageBuffer::Parameters& parameters, RemoteRenderingBackendProxy& remoteRenderingBackendProxy, Args&&... backendArgs)
    {
        if (BackendType::calculateSafeBackendSize(parameters).isEmpty())
            return nullptr;
        std::unique_ptr<WebCore::ImageBufferBackend> backend = BackendType::create(parameters, std::forward<Args>(backendArgs)...);
        if (!backend)
            return nullptr;
        return adoptRef(new RemoteImageBufferProxy(parameters, WTF::move(backend), remoteRenderingBackendProxy));
    }

    // Used when re-materialising a serialized buffer. The GPU process keeps the
    // existing ImageBuffer, so the backend is built from what the serialized buffer
    // carried: the backing store this process allocated, or nothing at all.
    static Ref<RemoteImageBufferProxy> createForSerializedBuffer(const WebCore::ImageBuffer::Parameters&, std::unique_ptr<WebCore::ImageBufferBackend>&&, RemoteRenderingBackendProxy&);

    ~RemoteImageBufferProxy();
    NODELETE bool isValid() const;

    void disconnect();

    // Non-null iff this process allocated the backing store, in which case the handle
    // is passed to the GPU process with CreateImageBuffer.
    std::optional<ImageBufferBackendHandle> createBackingStoreHandleForGPUProcess() const;

    // Reaching for the sharing interface means someone is about to take the backend
    // handle, so ask the GPU process for it if the backing store is theirs.
    WebCore::ImageBufferBackendSharing* toBackendSharing() final;

    // The backing store this process allocated travels with the serialized buffer;
    // for anything else the GPU process is asked for the handle after unserializing.
    std::optional<ImageBufferBackendHandle> takeBackendHandleForSerialization();

    void backingStoreWillChange();
    std::unique_ptr<WebCore::SerializedImageBuffer> sinkIntoSerializedImageBuffer() final;

    void didReceiveMessage(IPC::Connection&, IPC::Decoder&);

    // Messages
    void didFailToCreateBackend();

    RemoteGraphicsContextIdentifier contextIdentifier() const { return m_context.identifier(); }

    // Sends single-line strokes that have been buffered on the proxy's graphics
    // context into the IPC stream. Call before any cross-buffer read of this
    // image buffer (drawImageBuffer source, etc.) so the GPU process sees the
    // up-to-date contents.
    void sendPendingDrawsIfNecessary() const { m_context.sendPendingDrawsIfNecessary(); }

private:
    RemoteImageBufferProxy(Parameters, std::unique_ptr<WebCore::ImageBufferBackend>&&, RemoteRenderingBackendProxy&);

    // Implemented in Swift, with copyMappedNativeImage(), createNativeImageForCopy() and sendCopyNativeImage().
    RefPtr<WebCore::NativeImage> copyNativeImage() const final;
    // Implemented in Swift, with sendFlushContext().
    bool flushDrawingContextAsync() final;
    // ImageBuffer's copy, for a backend this process maps. C++ makes the non-virtual call to the base.
    RefPtr<WebCore::NativeImage> copyMappedNativeImage() const;
    // Makes the NativeImage that stands for the GPU process's copy. C++ because the colour space it passes is a platform
    // one; sendCopyNativeImage() sends the message.
    RefPtr<WebCore::NativeImage> createNativeImageForCopy(RemoteRenderingBackendProxy&) const;
    // Implemented in Swift: the sender of CopyNativeImage.
    void sendCopyNativeImage(WebCore::NativeImage&) const;
    RefPtr<WebCore::NativeImage> createNativeImageReference() const final;
    bool isRemoteImageBufferProxy() const final { return true; }
    // Implemented in Swift, with sinkIntoNativeImageOf().
    SWIFT_UNSAFE RefPtr<WebCore::NativeImage> sinkIntoNativeImage() final;
    // Abandons the graphics context, then has the rendering backend turn this buffer into a NativeImage in the GPU
    // process and returns it; the backend removes this buffer from its table and sends the message. m_context is a member
    // of type RemoteGraphicsContextProxy, and the Ref of the subclass is converted to a RefPtr of NativeImage here.
    RefPtr<WebCore::NativeImage> sinkIntoNativeImageOf(RemoteRenderingBackendProxy&);

    RefPtr<ImageBuffer> sinkIntoBufferForDifferentThread() final;

    WebCore::GraphicsContext& context() const final;

    RefPtr<WebCore::PixelBuffer> getPixelBuffer(const WebCore::PixelBufferFormat& destinationFormat, const WebCore::IntRect& srcRect, const WebCore::ImageBufferAllocator&) const final;
    void putPixelBuffer(const WebCore::PixelBufferSourceView&, const WebCore::IntRect& srcRect, const WebCore::IntPoint& destPoint = { }, WebCore::AlphaPremultiplication = WebCore::AlphaPremultiplication::Premultiplied) final;

    // Implemented in Swift: each sends buffered draws, then its message through the generated sender.
    void convertToLuminanceMask() final;
    void transformToColorSpace(WebCore::ColorSpace) final;

    void flushDrawingContext() final;
    std::unique_ptr<WebCore::ThreadSafeImageBufferFlusher> createFlusher() final;

    // If nothing was drawn since the last flush, sends nothing and returns whether a flush is pending. Otherwise sends
    // FlushContext, preceded by SetFlushSignal with a new event when the pending flush's event cannot be reused, and
    // makes the pending flush wait for that event; if no event could be made, flushes synchronously instead and returns
    // false. Needs a rendering backend.
    // Stays in C++: the senders exist, but the body also makes an IPC::Event and a RemoteImageBufferProxyFlushFence,
    // and sets m_pendingFlush, a mutable member of the fence's type.
    bool sendFlushContext();

    void prepareForBackingStoreChange();
    // Implemented in Swift, with sendFlushContextSync() and waitForPendingFlush().
    void flushDrawingContextImpl() const;
    // If something was drawn since the last flush, drops the pending flush, sends FlushContextSync through sendSync()
    // and returns true; otherwise sends nothing and returns false. Needs a rendering backend.
    // Stays in C++: the sender exists, but m_context and m_pendingFlush are mutable members, and the body drops the
    // pending flush through them.
    bool sendFlushContextSync() const;
    // Waits for the pending flush, if there is one, and forgets it. Swift cannot name RemoteImageBufferProxyFlushFence.
    void waitForPendingFlush() const;
    // Implemented in Swift: sends GetEffectiveRenderingModeForTesting and waits for the reply; empty if the send fails.
    std::optional<WebCore::RenderingMode> getEffectiveRenderingModeForTesting() const final;

    NODELETE void assertDispatcherIsCurrent() const;
    // Implemented in Swift, with hasDisplayDelegate() and requestDisplayBuffer().
    void prepareForDisplay() final;
#if PLATFORM(COCOA)
    bool hasDisplayDelegate() const { return !!m_displayDelegate; }
    // Sends PrepareForDisplay through sendSync() and hands the display buffer it returns, with a new fence, to the
    // display delegate, or an empty one when the GPU process returns none. Needs a display delegate.
    // Stays in C++: the sender exists, but the body makes an IPC::Semaphore and a DisplayBufferFence, and the reply
    // is a move-only send right.
    void requestDisplayBuffer();

    RefPtr<WebCore::GraphicsLayerContentsDisplayDelegate> layerContentsDisplayDelegate() final;
    void releaseLayerContentsDisplayDelegate() final;
#endif

    // C++ for the sends that stay (the flush sends, the display buffer, the backend handle and PutPixelBuffer), each
    // with its cause above. The sends that moved to Swift log through the two members below, which call IPC::description()
    // and errorAsString() (they return an ASCIILiteral): the first is for a send, with the error it returned;
    // the second is for a synchronous send, which has no error.
    template<typename T> void send(T&& message) const;
    template<typename T> auto sendSync(T&& message) const;
    void logSendFailure(IPC::MessageName, IPC::Error) const;
    void logSyncSendFailure(IPC::MessageName) const;
    RefPtr<IPC::StreamClientConnection> connection() const;
    void didBecomeUnresponsive() const;

    // Fetches the backing store handle from the GPU process, for a backend that
    // stands in for a backing store this process cannot map. Implemented in Swift, with awaitsBackendHandle() and
    // requestBackendHandle().
    void ensureBackendHandle();
    // True if the backend shares its handle and has not been given it. Swift has no downcast of a C++ class
    // (no radar filed yet), so this does the one dynamicDowncast.
    bool awaitsBackendHandle() const;
    // Sends GetBackendHandle through sendSync() and gives the backend the handle it returns; a shared memory handle
    // replaces the backend, since the GPU process fell back to a backing store that is not its own. Swift cannot read
    // a C++ sum type with std::get_if or construct one (rdar://155050719). Stays in C++: the sender exists, but
    // its reply is that sum type.
    void requestBackendHandle();

    // What the Swift members above call for: a mutable member, a complete type or a downcast.
    void abandonContext() { m_context.abandon(); }
    void disconnectContext() { m_context.consumeHasDrawn(); m_context.disconnect(); }
    void clearPendingFlush();
    OptionalImageBufferBackendHandle takeSharedBackendHandle();
    OptionalImageBufferBackendHandle createSharedBackendHandle() const;
    void clearSharedBackendHandle();
    RefPtr<WebCore::NativeImage> createMappedNativeImageReference() const { return ImageBuffer::createNativeImageReference(); }
    void drawSelfCopyInto(WebCore::ImageBuffer&);
    UniqueSerializedImageBuffer moveToSerializedBufferOf(RemoteRenderingBackendProxy&);
    static UniqueSerializedImageBuffer emptySerializedImageBuffer() { return nullptr; }
#if PLATFORM(COCOA)
    void forceSignalDisplayBufferFence();
    void makeDisplayDelegate();
    void clearDisplayDelegate();
    WebCore::RefPtrGraphicsLayerContentsDisplayDelegate currentDisplayDelegate() const;
#endif

    mutable RefPtr<RemoteImageBufferProxyFlushFence> m_pendingFlush;
#if PLATFORM(COCOA)
    RefPtr<DisplayBufferDisplayDelegate> m_displayDelegate;
    RefPtr<DisplayBufferFence> m_displayBufferFence;
#endif
    mutable RemoteGraphicsContextProxy m_context;
    WeakPtr<RemoteRenderingBackendProxy> m_renderingBackend;
};

using RefPtrSinkImageBuffer = RefPtr<WebCore::ImageBuffer>;

class SWIFT_PRIVATE_FILEID("WebKit/RemoteImageBufferProxy.swift") RemoteSerializedImageBufferProxy : public WebCore::SerializedImageBuffer, public Identified<RemoteSerializedImageBufferIdentifier> {
    WTF_MAKE_TZONE_ALLOCATED(RemoteSerializedImageBufferProxy);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(RemoteSerializedImageBufferProxy);
    friend class RemoteRenderingBackendProxy;
public:
    ~RemoteSerializedImageBufferProxy();

    static RefPtr<WebCore::ImageBuffer> sinkIntoImageBuffer(std::unique_ptr<RemoteSerializedImageBufferProxy>, RemoteRenderingBackendProxy&);
    static RefPtrSinkImageBuffer sinkProxyIntoImageBuffer(RemoteSerializedImageBufferProxy&, RemoteRenderingBackendProxy&);

    size_t memoryCost() const final
    {
        return m_memoryCost;
    }

    const WebCore::ImageBuffer::Parameters& parameters() const LIFETIME_BOUND { return m_parameters; }
    WebCore::RenderingMode renderingMode() const { return m_renderingMode; }
    // Swift cannot call identifier(), a member of Identified<>, so this names it for the generated senders.
    RemoteSerializedImageBufferIdentifier serializedIdentifier() const { return identifier(); }
    // Non-null only for a backing store this process allocated, which is handed to
    // the re-materialised buffer as-is.
    std::optional<ImageBufferBackendHandle> takeBackendHandle() { return std::exchange(m_backendHandle, std::nullopt); }

    std::unique_ptr<WebCore::SerializedImageBuffer> clone() const final;

private:
    // Not public, so that Swift can't construct one: Swift imports a public constructor even when it is SWIFT_UNSAFE.
    // RemoteRenderingBackendProxy, a friend, makes one.
    RemoteSerializedImageBufferProxy(WebCore::ImageBuffer::Parameters, WebCore::RenderingMode, size_t memoryCost, std::optional<ImageBufferBackendHandle>&&, RemoteRenderingBackendProxy&);
    RemoteSerializedImageBufferProxy(const WebCore::ImageBuffer::Parameters& parameters, WebCore::RenderingMode renderingMode, size_t memoryCost, std::optional<ImageBufferBackendHandle>&& backendHandle, const RefPtr<IPC::Connection>& connection)
        : m_parameters(parameters)
        , m_renderingMode(renderingMode)
        , m_memoryCost(memoryCost)
        , m_backendHandle(WTF::move(backendHandle))
        , m_connection(connection)
    {
    }

    // The handle a clone shares: the Swift body keeps a bitmap or a send right and drops a display list, which a clone does not share.
    static OptionalImageBufferBackendHandle copyBackendHandle(OptionalImageBufferBackendHandle);
    static bool holdsDisplayList(const OptionalImageBufferBackendHandle& handle)
    {
#if ENABLE(RE_DYNAMIC_CONTENT_SCALING)
        return handle && std::holds_alternative<WebCore::DynamicContentScalingDisplayList>(*handle);
#else
        UNUSED_PARAM(handle);
        return false;
#endif
    }

    RefPtr<WebCore::ImageBuffer> sinkIntoImageBuffer() final
    {
        ASSERT_NOT_REACHED();
        return nullptr;
    }

    WebCore::ImageBufferTransferHandleOrNone sinkIntoTransferHandle() final;

    bool isRemoteSerializedImageBufferProxy() const final { return true; }
    // Swift has no conversion from a RefPtr of the subclass to one of ImageBuffer.
    static RefPtrSinkImageBuffer upcastToImageBuffer(const RefPtr<RemoteImageBufferProxy>& proxy) { return proxy; }

    const WebCore::ImageBuffer::Parameters m_parameters;
    const WebCore::RenderingMode m_renderingMode;
    const size_t m_memoryCost;
    std::optional<ImageBufferBackendHandle> m_backendHandle;
    RefPtr<IPC::Connection> m_connection;
    WeakPtr<RemoteRenderingBackendProxy> m_renderingBackend;
} DERIVED_CLASS_SWIFT_SHARED_REFERENCE(.incrementCheckedPtrCount, .decrementCheckedPtrCount);

} // namespace WebKit

SPECIALIZE_TYPE_TRAITS_BEGIN(WebKit::RemoteSerializedImageBufferProxy)
    static bool isType(const WebCore::SerializedImageBuffer& buffer) { return buffer.isRemoteSerializedImageBufferProxy(); }
SPECIALIZE_TYPE_TRAITS_END()


#endif // ENABLE(GPU_PROCESS)
