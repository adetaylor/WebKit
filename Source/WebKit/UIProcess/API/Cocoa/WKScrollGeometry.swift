// Copyright (C) 2025 Apple Inc. All rights reserved.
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

import Foundation
import WebKit_Internal

@objc
@implementation
extension WKScrollGeometry {
    #if WTF_PLATFORM_IOS_FAMILY
    typealias CocoaEdgeInsets = UIEdgeInsets
    #else
    typealias CocoaEdgeInsets = NSEdgeInsets
    #endif

    let containerSize: CGSize
    let contentInsets: CocoaEdgeInsets
    let contentOffset: CGPoint
    let contentSize: CGSize

    override init() {
        containerSize = .zero
        contentInsets = .init()
        contentOffset = .zero
        contentSize = .zero
        super.init()
    }

    init!(containerSize: CGSize, contentInsets: CocoaEdgeInsets, contentOffset: CGPoint, contentSize: CGSize) {
        self.containerSize = containerSize
        self.contentInsets = contentInsets
        self.contentOffset = contentOffset
        self.contentSize = contentSize
        super.init()
    }

    @_implementationOnly
    public override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? WKScrollGeometry else {
            return false
        }
        if other === self {
            return true
        }
        return containerSize == other.containerSize
            && contentInsets.top == other.contentInsets.top
            && contentInsets.left == other.contentInsets.left
            && contentInsets.bottom == other.contentInsets.bottom
            && contentInsets.right == other.contentInsets.right
            && contentOffset == other.contentOffset
            && contentSize == other.contentSize
    }
}
