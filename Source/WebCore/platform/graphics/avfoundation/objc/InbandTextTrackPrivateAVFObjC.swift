// Copyright (C) 2012-2025 Apple Inc. All rights reserved.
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
// THIS SOFTWARE IS PROVIDED BY APPLE INC. ``AS IS'' AND ANY
// EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
// IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
// CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
// EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
// PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
// PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
// OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
// OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

import WebCore_Private.Core.AVTrackPrivateAVFObjCImpl
import WebCore_Private.Core.InbandTextTrackPrivateAVFObjC

#if ENABLE_VIDEO && (USE_AVFOUNDATION || WTF_PLATFORM_IOS_FAMILY)

internal import AVFoundation

extension WebCore.InbandTextTrackPrivateAVFObjC {
    private func mediaType() -> AVMediaType? {
        if let option = m_mediaSelectionOption.get() {
            return option.mediaType
        }

        if let track = m_assetTrack.get() {
            return track.mediaType
        }

        return nil
    }

    private func hasMediaCharacteristic(_ characteristic: AVMediaCharacteristic) -> Bool {
        if let option = m_mediaSelectionOption.get() {
            return option.hasMediaCharacteristic(characteristic)
        }

        if let track = m_assetTrack.get() {
            return hasCharacteristic(track, characteristic)
        }

        return false
    }

    private func title(_ items: (titles: NSArray, inPreferredLanguages: NSArray)?) -> WTF.String {
        guard let (titles, inPreferredLanguages) = items else {
            return WTF.String()
        }

        // FIXME: Read the item's stringValue directly when SoftLinkAccessors.in lists AVMetadataItem's stringValue.
        func stringValue(_ element: Any) -> NSString? {
            guard let item = AVFoundationClass.cast(element as AnyObject, to: AVFoundationClass.AVMetadataItem) else {
                return nil
            }
            return item.value(forKey: "stringValue") as? NSString
        }

        // If possible, return a title in one of the user's preferred languages.
        let preferredTitle = inPreferredLanguages.count > 0 ? stringValue(inPreferredLanguages.object(at: 0)) : nil
        guard let title = preferredTitle ?? stringValue(titles.object(at: 0)) else {
            return WTF.String()
        }
        return WTF.String(title as CFString)
    }

    @cxx
    @implementation
    override func disconnect() {
        disconnectFromBase()
        m_mediaSelectionGroup = .init(nil)
        m_mediaSelectionOption = .init(nil)
        m_assetTrack = .init(nil)
    }

    @cxx
    @implementation
    override func kind() -> WebCore.InbandTextTrackPrivate.Kind {
        if let option = m_mediaSelectionOption.get() {
            return textKind(of: option)
        }

        if let track = m_assetTrack.get() {
            return textKind(of: track)
        }

        return .None
    }

    @cxx
    @implementation
    override func isClosedCaptions() -> Bool {
        mediaType() == AVFoundationSoftLink.AVMediaTypeClosedCaption
    }

    @cxx
    @implementation
    override func isSDH() -> Bool {
        if mediaType() != AVFoundationSoftLink.AVMediaTypeSubtitle {
            return false
        }

        return hasMediaCharacteristic(AVFoundationSoftLink.AVMediaCharacteristicTranscribesSpokenDialogForAccessibility)
            && hasMediaCharacteristic(AVFoundationSoftLink.AVMediaCharacteristicDescribesMusicAndSoundForAccessibility)
    }

    @cxx
    @implementation
    override func containsOnlyForcedSubtitles() -> Bool {
        hasMediaCharacteristic(AVFoundationSoftLink.AVMediaCharacteristicContainsOnlyForcedSubtitles)
    }

    @cxx
    @implementation
    override func isMainProgramContent() -> Bool {
        hasMediaCharacteristic(AVFoundationSoftLink.AVMediaCharacteristicIsMainProgramContent)
    }

    @cxx
    @implementation
    override func isEasyToRead() -> Bool {
        hasMediaCharacteristic(AVFoundationSoftLink.AVMediaCharacteristicEasyToRead)
    }

    @cxx
    @implementation
    override func isMachineGenerated() -> Bool {
        guard let machineGenerated = AVFoundationSoftLink.AVMediaCharacteristicMachineGenerated else {
            return false
        }
        return hasMediaCharacteristic(machineGenerated)
    }

    @cxx
    @implementation
    override func label() -> WTF.String {
        if let option = m_mediaSelectionOption.get() {
            return title(titleItems(of: option))
        }

        if let track = m_assetTrack.get() {
            return title(titleItems(of: track))
        }

        return emptyWTFString()
    }

    @cxx
    @implementation
    override func language() -> WTF.String {
        if let option = m_mediaSelectionOption.get() {
            return language(of: option)
        }

        if let track = m_assetTrack.get() {
            return language(of: track)
        }

        return emptyWTFString()
    }

    @cxx
    @implementation
    override func isDefault() -> Bool {
        if let group = m_mediaSelectionGroup.get(), let option = m_mediaSelectionOption.get() {
            return group.defaultOption === option
        }

        return false
    }
}

#endif
