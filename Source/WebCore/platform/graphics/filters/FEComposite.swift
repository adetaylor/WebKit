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

#if ENABLE_WEBCORE_SWIFT

import WebCore_Private.Core.FEComposite
import WebCore_Private.Core.FECompositeParameters

extension WebCore.FEComposite {
    /// FEComposite::hasEqualParameters(): the parameters equal.
    ///
    /// Each field is compared as the defaulted operator== does (a float NaN is never equal).
    @cxx
    @implementation
    public func hasEqualParameters(_ other: borrowing WebCore.FEComposite) -> Bool {
        m_parameters.operation == other.m_parameters.operation
            && m_parameters.k1 == other.m_parameters.k1
            && m_parameters.k2 == other.m_parameters.k2
            && m_parameters.k3 == other.m_parameters.k3
            && m_parameters.k4 == other.m_parameters.k4
    }

    /// FEComposite::setOperation(): whether the operation changed.
    @cxx
    @implementation
    public func setOperation(_ type: WebCore.CompositeOperationType) -> Bool {
        if m_parameters.operation == type {
            return false
        }
        m_parameters.operation = type
        return true
    }

    /// FEComposite::setK1(): whether the coefficient changed.
    @cxx
    @implementation
    public func setK1(_ k1: Float) -> Bool {
        if m_parameters.k1 == k1 {
            return false
        }
        m_parameters.k1 = k1
        return true
    }

    /// FEComposite::setK2(): whether the coefficient changed.
    @cxx
    @implementation
    public func setK2(_ k2: Float) -> Bool {
        if m_parameters.k2 == k2 {
            return false
        }
        m_parameters.k2 = k2
        return true
    }

    /// FEComposite::setK3(): whether the coefficient changed.
    @cxx
    @implementation
    public func setK3(_ k3: Float) -> Bool {
        if m_parameters.k3 == k3 {
            return false
        }
        m_parameters.k3 = k3
        return true
    }

    /// FEComposite::setK4(): whether the coefficient changed.
    @cxx
    @implementation
    public func setK4(_ k4: Float) -> Bool {
        if m_parameters.k4 == k4 {
            return false
        }
        m_parameters.k4 = k4
        return true
    }
}

#endif // ENABLE_WEBCORE_SWIFT
