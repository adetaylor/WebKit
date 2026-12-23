/*
 * Copyright (C) 2019-2025 Apple Inc. All rights reserved.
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

#pragma once

#if ENABLE(GPU_PROCESS)

#include "AudioMediaStreamTrackRendererInternalUnitIdentifier.h"
#include "Connection.h"
#include "GPUProcessConnectionIdentifier.h"
#include "MediaOverridesForTesting.h"
#include "MessageReceiverMap.h"
#include "RemoteGraphicsContextGLIdentifier.h"
#include "RemoteRenderingBackendIdentifier.h"
#include "StreamServerConnection.h"
#include "WebGPUIdentifier.h"
#include <WebCore/AudioSession.h>
#include <WebCore/MediaSessionIdentifier.h>
#include <WebCore/PlatformMediaSession.h>
#include <WebCore/SharedMemory.h>
#include <wtf/AbstractThreadSafeRefCountedAndCanMakeWeakPtr.h>
#include <wtf/Forward.h>
#include <wtf/RefCounted.h>
#include <wtf/StringPrintStream.h>
#include <wtf/ThreadSafeWeakHashSet.h>
#include <wtf/text/WTFString.h>

namespace WebCore {
class CAAudioStreamDescription;
class FloatSize;
class SharedBuffer;
struct GraphicsContextGLAttributes;
struct PageIdentifierType;
using PageIdentifier = ObjectIdentifier<PageIdentifierType>;
}

namespace IPC {
class Semaphore;
}

namespace WebKit {
struct RemoteSnapshotPrintData;
class RemoteAudioSourceProviderManager;
class RemoteMediaPlayerManager;
class RemoteSharedResourceCacheProxy;
class RemoteCDMFactory;
class SampleBufferDisplayLayerManager;
class UserMediaCaptureManager;
class WebPage;
struct GPUProcessConnectionInfo;
struct OverrideScreenDataForTesting;
struct WebPageCreationParameters;

#if ENABLE(VIDEO)
class RemoteVideoFrameObjectHeapProxy;
#endif

// FIXME: (rdar://170854276) Swift cannot spell std::optional<MediaSessionIdentifier>, so it names the optional with this alias.
using OptionalMediaSessionIdentifier = std::optional<WebCore::MediaSessionIdentifier>;

class SWIFT_PRIVATE_FILEID("WebKit/GPUProcessConnection.swift") GPUProcessConnection : public ThreadSafeRefCountedAndCanMakeThreadSafeWeakPtr<GPUProcessConnection>, public IPC::Connection::Client {
    WTF_DEPRECATED_MAKE_FAST_ALLOCATED(GPUProcessConnection);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(GPUProcessConnection);
public:
    static Ref<GPUProcessConnection> create(Ref<IPC::Connection>&&);
    ~GPUProcessConnection();
    GPUProcessConnectionIdentifier identifier() const { return m_identifier; }

    SWIFT_UNSAFE void ref() const final { ThreadSafeRefCountedAndCanMakeThreadSafeWeakPtr::ref(); }
    SWIFT_UNSAFE void deref() const final { ThreadSafeRefCountedAndCanMakeThreadSafeWeakPtr::deref(); }

    IPC::Connection& connection() LIFETIME_BOUND { return m_connection.get(); }
    IPC::MessageReceiverMap& messageReceiverMap() LIFETIME_BOUND { return m_messageReceiverMap; }

    void didBecomeUnresponsive();
#if HAVE(AUDIT_TOKEN)
    // FIXME: (rdar://170854276) Swift cannot spell std::optional<audit_token_t>, so it names the optional with this alias.
    using OptionalAuditToken = std::optional<audit_token_t>;
    std::optional<audit_token_t> auditToken();
#endif
    Ref<RemoteSharedResourceCacheProxy> sharedResourceCache();
#if PLATFORM(COCOA) && ENABLE(MEDIA_STREAM)
    SampleBufferDisplayLayerManager& sampleBufferDisplayLayerManager() LIFETIME_BOUND;
    void resetAudioMediaStreamTrackRendererInternalUnit(AudioMediaStreamTrackRendererInternalUnitIdentifier);
#endif
#if ENABLE(VIDEO)
    RemoteVideoFrameObjectHeapProxy& videoFrameObjectHeapProxy() LIFETIME_BOUND;
    RemoteMediaPlayerManager& mediaPlayerManager();
#endif

#if PLATFORM(COCOA) && ENABLE(WEB_AUDIO)
    RemoteAudioSourceProviderManager& audioSourceProviderManager() LIFETIME_BOUND;
#endif

    void updateMediaConfiguration(bool forceUpdate);

#if HAVE(VISIBILITY_PROPAGATION_VIEW)
    void createVisibilityPropagationContextForPage(WebPage&);
    void destroyVisibilityPropagationContextForPage(WebPage&);
#endif

#if ENABLE(EXTENSION_CAPABILITIES)
    void setMediaPlaybackEnvironment(WebCore::PageIdentifier, const String&);
    void setDisplayCaptureEnvironment(WebCore::PageIdentifier, const String&);
#endif

    void configureLoggingChannel(String, WTFLogChannelState, WTFLogLevel);

    void createRenderingBackend(RemoteRenderingBackendIdentifier, IPC::StreamServerConnection::Handle&&);
    void releaseRenderingBackend(RemoteRenderingBackendIdentifier);
#if ENABLE(WEBGL)
    void createGraphicsContextGL(RemoteGraphicsContextGLIdentifier, const WebCore::GraphicsContextGLAttributes&, RemoteRenderingBackendIdentifier, IPC::StreamServerConnection::Handle&&);
    void releaseGraphicsContextGL(RemoteGraphicsContextGLIdentifier);
#endif
#if ENABLE(GPU_PROCESS_WEBGPU_SWIFT)
    void createGPU(RemoteGPUIdentifier, RemoteRenderingBackendIdentifier, IPC::StreamServerConnection::Handle&&);
    void releaseGPU(RemoteGPUIdentifier);
#endif

    class Client : public AbstractThreadSafeRefCountedAndCanMakeWeakPtr {
    public:
        virtual ~Client() = default;

        virtual void gpuProcessConnectionDidClose(GPUProcessConnection&) { }
    };
    void addClient(const Client& client) { m_clients.add(client); }

    static constexpr Seconds defaultTimeout = 3_s;
    bool waitForDidInitialize();
    void close();

private:
    GPUProcessConnection(Ref<IPC::Connection>&&);
    void invalidate();
    void notifyClientsOfClose();

    // IPC::Connection::Client
    void didClose(IPC::Connection&) override;
    void didReceiveMessage(IPC::Connection&, IPC::Decoder&) final;
    void didReceiveSyncMessage(IPC::Connection&, IPC::Decoder&, UniqueRef<IPC::Encoder>&) final;
    void didReceiveInvalidMessage(IPC::Connection&, IPC::MessageName, const Vector<uint32_t>& indicesOfObjectsFailingDecoding) override;

    bool dispatchMessage(IPC::Connection&, IPC::Decoder&);
    bool dispatchSyncMessage(IPC::Connection&, IPC::Decoder&, UniqueRef<IPC::Encoder>&);
    // FIXME: Move to GPUProcessConnection.swift when Swift imports SampleBufferDisplayLayerManager.
#if PLATFORM(COCOA) && ENABLE(MEDIA_STREAM)
    void didReceiveSampleBufferDisplayLayerMessage(IPC::Connection&, IPC::Decoder&);
#endif
    // For GPUProcessConnection.swift's dispatchMessage.
    // FIXME: Move dispatchThroughReceiverMap to GPUProcessConnection.swift when the receiver map imports into Swift without an unsafe pointer.
    bool dispatchThroughReceiverMap(IPC::Connection& connection, IPC::Decoder& decoder) { return m_messageReceiverMap.dispatchMessage(connection, decoder); }
    String logIdentifier() const { return WTF::toString(RawPointer(this)); } // RELEASE_LOG's "%p" of this.
    // FIXME: Remove ConnectionTag when Swift imports a LIFETIME_BOUND accessor of the connection without an unsafe pointer.
    enum class ConnectionTag : uint8_t { Stored };
    IPC::Connection& operator[](ConnectionTag) const LIFETIME_BOUND { return m_connection.get(); }
    // FIXME: Move userMediaCaptureManager() and cdmFactory() to GPUProcessConnection.swift when Swift imports WebProcess's LIFETIME_BOUND accessors of them without an unsafe pointer.
#if PLATFORM(COCOA) && ENABLE(MEDIA_STREAM)
    UserMediaCaptureManager& userMediaCaptureManager();
#endif
#if ENABLE(GPU_PROCESS_CDM_SWIFT)
    RemoteCDMFactory& cdmFactory();
#endif

    // Messages.
    void didReceiveRemoteCommand(WebCore::PlatformMediaSessionRemoteControlCommandType, WebCore::PlatformMediaSessionRemoteCommandArgument, OptionalMediaSessionIdentifier targetSession);
    void didInitialize(std::optional<GPUProcessConnectionInfo>&&);

#if ENABLE(ROUTING_ARBITRATION)
    void beginRoutingArbitrationWithCategory(WebCore::AudioSession::CategoryType, WebCore::AudioSessionRoutingArbitrationClient::ArbitrationCallback&&);
    void endRoutingArbitration();
#endif

#if PLATFORM(COCOA)
    void drawSnapshotPrintDataToPDF(RemoteSnapshotPrintData&&, const WebCore::FloatSize&, CompletionHandler<void(RefPtr<WebCore::SharedBuffer>&&)>&&);
#endif

    // FIXME: Remove SWIFT_UNSAFE from m_connection below when Swift refuses to assign it in an extension in the type's own file.
    // The connection from the web process to the GPU process.
    SWIFT_UNSAFE const Ref<IPC::Connection> m_connection;
    IPC::MessageReceiverMap m_messageReceiverMap;
    GPUProcessConnectionIdentifier m_identifier { GPUProcessConnectionIdentifier::generate() };
    bool m_hasInitialized { false };
    SWIFT_UNSAFE const RefPtr<RemoteSharedResourceCacheProxy> m_sharedResourceCache;
#if HAVE(AUDIT_TOKEN)
    std::optional<audit_token_t> m_auditToken;
#endif
#if PLATFORM(COCOA) && ENABLE(MEDIA_STREAM)
    SWIFT_UNSAFE const std::unique_ptr<SampleBufferDisplayLayerManager> m_sampleBufferDisplayLayerManager;
#endif
#if ENABLE(VIDEO)
    SWIFT_UNSAFE const RefPtr<RemoteVideoFrameObjectHeapProxy> m_videoFrameObjectHeapProxy;
#endif
#if PLATFORM(COCOA) && ENABLE(WEB_AUDIO)
    SWIFT_UNSAFE const RefPtr<RemoteAudioSourceProviderManager> m_audioSourceProviderManager;
#endif

#if PLATFORM(COCOA)
    MediaOverridesForTesting m_mediaOverridesForTesting;
#endif

    ThreadSafeWeakHashSet<Client> m_clients;
};

} // namespace WebKit

#endif // ENABLE(GPU_PROCESS)
