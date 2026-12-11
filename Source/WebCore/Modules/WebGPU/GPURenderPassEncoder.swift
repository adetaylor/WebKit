// Copyright (C) 2021-2026 Apple Inc. All rights reserved.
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

internal import WebCore_Private.Core.GPURenderPassEncoder
internal import wtf

extension WebCore.GPURenderPassEncoder {
    @cxx
    @implementation
    func popDebugGroup() {
        do {
            let b = m_backing
            b.get().popDebugGroup()
        }
    }

    @cxx
    @implementation
    func setViewport(_ x: Float, _ y: Float, _ width: Float, _ height: Float, _ minDepth: Float, _ maxDepth: Float) {
        do {
            let b = m_backing
            b.get().setViewport(x, y, width, height, minDepth, maxDepth)
        }
    }

    @cxx
    @implementation
    func setScissorRect(_ x: UInt32, _ y: UInt32, _ width: UInt32, _ height: UInt32) {
        do {
            let b = m_backing
            b.get().setScissorRect(x, y, width, height)
        }
    }

    @cxx
    @implementation
    func setStencilReference(_ stencilValue: UInt32) {
        do {
            let b = m_backing
            b.get().setStencilReference(stencilValue)
        }
    }

    @cxx
    @implementation
    func beginOcclusionQuery(_ queryIndex: UInt32) {
        do {
            let b = m_backing
            b.get().beginOcclusionQuery(queryIndex)
        }
    }

    @cxx
    @implementation
    func endOcclusionQuery() {
        do {
            let b = m_backing
            b.get().endOcclusionQuery()
        }
    }
}
