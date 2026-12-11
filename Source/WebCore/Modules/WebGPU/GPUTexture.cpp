/*
 * Copyright (C) 2021-2023 Apple Inc. All rights reserved.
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

#include "config.h"
#include "GPUTexture.h"

#include "ExceptionOr.h"
#include "GPUDevice.h"
#include "GPUTextureDescriptor.h"
#include "GPUTextureView.h"
#include "GPUTextureViewDescriptor.h"
#include <WebCore/WebGPUCppAPI.h>

namespace WebCore {

template<int dimension>
static uint32_t getDimension(auto& extent3D)
{
    static_assert(dimension >= 0 && dimension <= 2, "dimension must be 0, 1, or 2");
    return WTF::switchOn(extent3D, [&](const Vector<GPUIntegerCoordinate>& vector) {
        return dimension <vector.size() ? vector[dimension] : 1;
    }, [&](const GPUExtent3DDict& extent3DDict) {
        switch (dimension) {
        case 0:
            return extent3DDict.width;
        case 1:
            return extent3DDict.height;
        case 2:
            return extent3DDict.depthOrArrayLayers;
        default:
            ASSERT_NOT_REACHED();
            return 0u;
        }
    });
}

GPUTexture::GPUTexture(Ref<WebGPU::Texture>&& backing, const GPUTextureDescriptor& descriptor, GPUDevice& device, bool isCanvasBacking)
    : m_backing(WTF::move(backing))
    , m_label(descriptor.label)
    , m_format(descriptor.format)
    , m_width(getDimension<0>(descriptor.size))
    , m_height(getDimension<1>(descriptor.size))
    , m_depthOrArrayLayers(getDimension<2>(descriptor.size))
    , m_mipLevelCount(descriptor.mipLevelCount)
    , m_sampleCount(descriptor.sampleCount)
    , m_dimension(descriptor.dimension)
    , m_usage(descriptor.usage)
    , m_device(device)
    , m_isCanvasBacking(isCanvasBacking)
{
}

GPUTexture::~GPUTexture()
{
    m_device->willDestroyTexture(*this);
}

bool GPUTexture::hasActiveInspectorCanvasCallTracer() const
{
    return m_device->hasActiveInspectorCanvasCallTracer();
}

GPUDevice* GPUTexture::device() const
{
    return m_device.ptr();
}

void GPUTexture::setLabel(String&& label)
{
    m_label = label;
    m_backing->setLabel(WTF::move(label));
}

NODELETE static std::optional<WebGPU::TextureViewDescriptor> convertToBacking(const std::optional<GPUTextureViewDescriptor>& textureViewDescriptor)
{
    if (!textureViewDescriptor)
        return WebGPU::TextureViewDescriptor { };

    return textureViewDescriptor->convertToBacking();
}

ExceptionOr<Ref<GPUTextureView>> GPUTexture::createView(const std::optional<GPUTextureViewDescriptor>& textureViewDescriptor) const
{
    if (textureViewDescriptor.has_value() && textureViewDescriptor->format.has_value()) {
        if (auto error = m_device->errorValidatingSupportedFormat(*textureViewDescriptor->format))
            return Exception { ExceptionCode::TypeError, makeString("GPUTexture.createView: Unsupported texture format: "_s, *error) };
    }
    auto backingDescriptor = convertToBacking(textureViewDescriptor);
    if (!backingDescriptor)
        return Exception { ExceptionCode::TypeError, "GPUTexture.createView: swizzle must be four characters, each of which is one of \"rgba01\"."_s };
    RefPtr view = m_backing->createView(backingDescriptor);
    if (!view)
        return Exception { ExceptionCode::InvalidStateError, "GPUTexture.createView: Unable to create view."_s };
    return GPUTextureView::create(view.releaseNonNull(), WTF::move(backingDescriptor->label), *this);
}

// Only compatibility mode, which WebKit does not implement, gives a texture a binding view
// dimension; undefined tells code written for that mode there is no restriction here.
JSC::JSValue GPUTexture::textureBindingViewDimension() const
{
    return JSC::jsUndefined();
}

}
