// Copyright (C) 2026 Apple Inc. All rights reserved.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions
// are met:
// 1. Redistributions of source code must retain the above copyright
//    notice, this list of conditions and the following disclaimer.
// 2. Redistributions in binary form must reproduce the above copyright
//    notice, this list of conditions and the following disclaimer in the
//    documentation and/or other materials provided with the distribution.
//
// THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
// AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
// THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
// BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
// CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
// SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
// INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
// CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
// THE POSSIBILITY OF SUCH DAMAGE.

#if ENABLE_MEDIA_SESSION

internal import WebCore_Private.Core.MediaMetadata

extension WebCore.MediaMetadata {
    /// Attaches the session and refreshes the artwork image.
    @cxx
    @implementation
    public func setMediaSession(_ session: WebCore.MediaSession) {
        m_session = .init(session)
        refreshArtworkImage()
    }

    /// Detaches the session and drops the artwork loader and image.
    @cxx
    @implementation
    public func resetMediaSession() {
        m_session.clear()
        m_artworkLoader = .init()
        m_artworkImage = nil
    }

    /// Sets the title and notifies the session when it changes.
    @cxx
    @implementation
    public func setTitle(_ title: WTF.String) {
        if m_metadata.title == title {
            return
        }

        m_metadata.title = copy title
        metadataUpdated()
    }

    /// Sets the artist and notifies the session when it changes.
    @cxx
    @implementation
    public func setArtist(_ artist: WTF.String) {
        if m_metadata.artist == artist {
            return
        }

        m_metadata.artist = copy artist
        metadataUpdated()
    }

    /// Sets the album and notifies the session when it changes.
    @cxx
    @implementation
    public func setAlbum(_ album: WTF.String) {
        if m_metadata.album == album {
            return
        }

        m_metadata.album = copy album
        metadataUpdated()
    }

    #if ENABLE_MEDIA_SESSION_PLAYLIST
    /// Sets the track identifier and notifies the session when it changes.
    @cxx
    @implementation
    public func setTrackIdentifier(_ identifier: WTF.String) {
        if m_metadata.trackIdentifier == identifier {
            return
        }

        m_metadata.trackIdentifier = copy identifier
        metadataUpdated()
    }
    #endif

    /// Tells the session, when there is one, that this metadata changed.
    @cxx
    @implementation
    public func metadataUpdated() {
        if let session = m_session.get() {
            session.metadataUpdated(self)
        }
    }
}

#endif
