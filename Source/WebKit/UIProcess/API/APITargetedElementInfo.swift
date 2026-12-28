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

internal import WebKit_Internal

extension API.TargetedElementInfo {
    @cxx
    @implementation
    func takeSnapshot(_ completion: API.SnapshotCompletion) {
        var handler = completion.take()
        guard let page = m_page.get() else {
            handler(consuming: .init())
            return
        }
        page.takeSnapshotForTargetedElement(self, consuming: handler)
    }

    @cxx
    @implementation
    func offsetEdges() -> API.TargetedElementOffsetEdges {
        m_info.offsetEdges
    }

    @cxx
    @implementation
    func positionType() -> WebCore.PositionType {
        m_info.positionType
    }

    @cxx
    @implementation
    func boundsInRootView() -> WebCore.FloatRect {
        m_info.boundsInRootView
    }

    @cxx
    @implementation
    func boundsInClientCoordinates() -> WebCore.FloatRect {
        m_info.boundsInClientCoordinates
    }

    @cxx
    @implementation
    func isNearbyTarget() -> Bool {
        m_info.isNearbyTarget
    }

    @cxx
    @implementation
    func isPseudoElement() -> Bool {
        m_info.isPseudoElement
    }

    @cxx
    @implementation
    func isInShadowTree() -> Bool {
        m_info.isInShadowTree
    }

    @cxx
    @implementation
    func isInVisibilityAdjustmentSubtree() -> Bool {
        m_info.isInVisibilityAdjustmentSubtree
    }

    @cxx
    @implementation
    func hasLargeReplacedDescendant() -> Bool {
        m_info.hasLargeReplacedDescendant
    }

    @cxx
    @implementation
    func hasAudibleMedia() -> Bool {
        m_info.hasAudibleMedia
    }

    @cxx
    @implementation
    func nodeIdentifier() -> WebCore.NodeIdentifier {
        m_info.nodeIdentifier
    }

    @cxx
    @implementation
    func documentIdentifier() -> WebCore.ScriptExecutionContextIdentifier {
        m_info.documentIdentifier
    }
}
