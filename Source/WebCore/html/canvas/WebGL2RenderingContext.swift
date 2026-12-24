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

#if ENABLE_WEBGL

internal import CxxStdlib
internal import WebCoreANGLE
public import WebCore_Private.Core.GraphicsContextGL
public import WebCore_Private.Core.WebGL2RenderingContext
internal import WebCore_Private.Core.WebGLObject
internal import WebCore_Private.Core.WebGLActiveInfo
internal import WebCore_Private.Core.WebGLProgram
internal import WebCore_Private.Core.WebGLQuery
internal import WebCore_Private.Core.WebGLSampler
internal import WebCore_Private.Core.WebGLSync
internal import WebCore_Private.Core.WebGLTransformFeedback
internal import WebCore_Private.Core.WebGLVertexArrayObject
public import WebCore_Private.Core.WebGLRenderingContextBase
internal import WebCore_Private.Core.WebGLUtilities
internal import wtf

extension WebCore.WebGL2RenderingContext {
    @cxx
    @implementation
    func invalidateFramebuffer(_ target: GCGLenum, _ attachments: WebCore.WebGL2RenderingContextEnumVector) {
        guard !isContextLost() else {
            return
        }
        var translatedAttachments = attachments
        if !checkAndTranslateAttachments(ASCIILiteral("invalidateFramebuffer"), target, &translatedAttachments) {
            return
        }
        let attachmentSpan: Span<GCGLenum> = translatedAttachments.span()
        liveGraphicsContextGL.invalidateFramebuffer(target, attachmentSpan)
    }

    @cxx
    @implementation
    func invalidateSubFramebuffer(
        _ target: GCGLenum,
        _ attachments: WebCore.WebGL2RenderingContextEnumVector,
        _ x: GCGLint,
        _ y: GCGLint,
        _ width: GCGLsizei,
        _ height: GCGLsizei
    ) {
        guard !isContextLost() else {
            return
        }
        var translatedAttachments = attachments
        if !checkAndTranslateAttachments(ASCIILiteral("invalidateSubFramebuffer"), target, &translatedAttachments) {
            return
        }
        let attachmentSpan: Span<GCGLenum> = translatedAttachments.span()
        liveGraphicsContextGL.invalidateSubFramebuffer(target, attachmentSpan, x, y, width, height)
    }

    @cxx
    @implementation
    func vertexAttribDivisor(_ index: GCGLuint, _ divisor: GCGLuint) {
        guard !isContextLost() else {
            return
        }
        super.vertexAttribDivisor(index, divisor)
    }

    @cxx
    @implementation
    func drawArraysInstanced(_ mode: GCGLenum, _ first: GCGLint, _ count: GCGLsizei, _ instanceCount: GCGLsizei) {
        guard !isContextLost() else {
            return
        }
        super.drawArraysInstanced(mode, first, count, instanceCount)
    }

    @cxx
    @implementation
    func drawElementsInstanced(
        _ mode: GCGLenum,
        _ count: GCGLsizei,
        _ type: GCGLenum,
        _ offset: GCGLint64,
        _ instanceCount: GCGLsizei
    ) {
        guard !isContextLost() else {
            return
        }
        super.drawElementsInstanced(mode, count, type, offset, instanceCount)
    }

    @cxx
    @implementation
    func createQuery() -> WebCore.RefWebGLQuery {
        guard !isContextLost() else {
            return WebCore.WebGLQuery.createLost()
        }
        return WebCore.WebGLQuery.create(self)
    }

    @cxx
    @implementation
    func isQuery(_ query: WebCore.RefPtrWebGLQuery) -> GCGLboolean {
        guard !isContextLost(), let object = query.get(),
            isLiveObject(object as WebCore.WebGLObject, isUsable: object.isUsable(), isInitialized: object.isInitialized())
        else {
            return 0
        }
        return liveGraphicsContextGL.isQuery(object.object())
    }

    @cxx
    @implementation
    func createSampler() -> WebCore.RefWebGLSampler {
        guard !isContextLost() else {
            return WebCore.WebGLSampler.createLost()
        }
        return WebCore.WebGLSampler.create(self)
    }

    @cxx
    @implementation
    func isSampler(_ sampler: WebCore.RefPtrWebGLSampler) -> GCGLboolean {
        guard !isContextLost(), let object = sampler.get(),
            isLiveObject(object as WebCore.WebGLObject, isUsable: object.isUsable(), isInitialized: object.isInitialized())
        else {
            return 0
        }
        return liveGraphicsContextGL.isSampler(object.object())
    }

    @cxx
    @implementation
    func isSync(_ sync: WebCore.RefPtrWebGLSync) -> GCGLboolean {
        guard !isContextLost(), let object = sync.get(),
            isLiveObject(object as WebCore.WebGLObject, isUsable: object.isUsable(), isInitialized: object.isInitialized())
        else {
            return 0
        }
        return object.object() != 0 ? 1 : 0
    }

    @cxx
    @implementation
    func createTransformFeedback() -> WebCore.RefWebGLTransformFeedback {
        guard !isContextLost() else {
            return WebCore.WebGLTransformFeedback.createLost()
        }
        return WebCore.WebGLTransformFeedback.create(self)
    }

    @cxx
    @implementation
    func isTransformFeedback(_ feedbackObject: WebCore.RefPtrWebGLTransformFeedback) -> GCGLboolean {
        guard !isContextLost(), let object = feedbackObject.get(),
            isLiveObject(object as WebCore.WebGLObject, isUsable: object.isUsable(), isInitialized: object.isInitialized())
        else {
            return 0
        }
        return liveGraphicsContextGL.isTransformFeedback(object.object())
    }

    @cxx
    @implementation
    func createVertexArray() -> WebCore.RefWebGLVertexArrayObject {
        guard !isContextLost() else {
            return WebCore.WebGLVertexArrayObject.createLost()
        }
        return WebCore.WebGLVertexArrayObject.create(self, .User)
    }

    @cxx
    @implementation
    func isVertexArray(_ arrayObject: WebCore.RefPtrWebGLVertexArrayObject) -> GCGLboolean {
        guard !isContextLost(), let object = arrayObject.get(),
            isLiveObject(object as WebCore.WebGLObject, isUsable: object.isUsable(), isInitialized: object.isInitialized())
        else {
            return 0
        }
        return liveGraphicsContextGL.isVertexArray(object.object())
    }
}

// MARK: - Transform feedback

extension WebCore.WebGL2RenderingContext {
    @cxx
    @implementation
    func getTransformFeedbackVarying(_ program: WebCore.WebGLProgram, _ index: GCGLuint) -> WebCore.RefPtrWebGLActiveInfo {
        guard !isContextLost(), isValidProgram(ASCIILiteral("getTransformFeedbackVarying"), program) else {
            return WebCore.RefPtrWebGLActiveInfo()
        }
        guard program.linkStatus() else {
            reportGLError(
                GLenum(GL_INVALID_OPERATION),
                ASCIILiteral("getTransformFeedbackVarying"),
                ASCIILiteral("program not linked")
            )
            return WebCore.RefPtrWebGLActiveInfo()
        }
        guard let info = Optional(fromCxx: liveGraphicsContextGL.getTransformFeedbackVarying(program.object(), index)) else {
            return WebCore.RefPtrWebGLActiveInfo()
        }
        return WebCore.RefPtrWebGLActiveInfo(
            WebCore.WebGLActiveInfo.create(WebCore.stringFromUTF8CString(info.name), info.type, info.size).get()
        )
    }
}

// MARK: - Uniforms

extension WebCore.WebGL2RenderingContext {
    @cxx
    @implementation
    func getUniformIndices(
        _ program: WebCore.WebGLProgram,
        _ names: WebCore.WebGL2RenderingContextStringVector
    ) -> WebCore.WebGL2RenderingContextOptionalEnumVector {
        guard !isContextLost(), isValidProgram(ASCIILiteral("getUniformIndices"), program) else {
            return WebCore.WebGL2RenderingContextOptionalEnumVector()
        }
        // The program fills its uniform indices with a GL call on first use, whatever the number of names.
        WebCore.webGLLoadUniformIndices(program)
        var indices = WebCore.WebGL2RenderingContextEnumVector()
        for index in 0..<Int(names.size()) {
            indices.append(consuming: WebCore.webGLUniformIndex(program, names[index]))
        }
        return WebCore.WebGL2RenderingContextOptionalEnumVector(indices)
    }

    @cxx
    @implementation
    func getActiveUniformBlockParameter(
        _ program: WebCore.WebGLProgram,
        _ uniformBlockIndex: GCGLuint,
        _ pname: GCGLenum
    ) -> WebCore.WebGLAny {
        guard !isContextLost(), isValidProgram(ASCIILiteral("getActiveUniformBlockParameter"), program) else {
            return WebCore.webGLAnyNull()
        }
        switch pname {
        case GLenum(GL_UNIFORM_BLOCK_BINDING), GLenum(GL_UNIFORM_BLOCK_DATA_SIZE), GLenum(GL_UNIFORM_BLOCK_ACTIVE_UNIFORMS):
            return WebCore.webGLAnyUnsigned(
                GCGLuint(bitPattern: liveGraphicsContextGL.getActiveUniformBlocki(program.object(), uniformBlockIndex, pname))
            )
        case GLenum(GL_UNIFORM_BLOCK_ACTIVE_UNIFORM_INDICES):
            let size = liveGraphicsContextGL.getActiveUniformBlocki(
                program.object(),
                uniformBlockIndex,
                GLenum(GL_UNIFORM_BLOCK_ACTIVE_UNIFORMS)
            )
            var params = [Int32](repeating: 0, count: Int(max(size, 0)))
            var span = params.mutableSpan
            liveGraphicsContextGL.getActiveUniformBlockiv(program.object(), uniformBlockIndex, pname, &span)
            var indices = WebCore.WebGL2RenderingContextEnumVector()
            for index in 0..<params.count {
                indices.append(consuming: GCGLuint(bitPattern: params[index]))
            }
            return WebCore.webGLAnyUint32Array(indices)
        case GLenum(GL_UNIFORM_BLOCK_REFERENCED_BY_VERTEX_SHADER), GLenum(GL_UNIFORM_BLOCK_REFERENCED_BY_FRAGMENT_SHADER):
            return WebCore.webGLAnyBool(
                liveGraphicsContextGL.getActiveUniformBlocki(program.object(), uniformBlockIndex, pname) != 0
            )
        default:
            reportGLError(
                GLenum(GL_INVALID_ENUM),
                ASCIILiteral("getActiveUniformBlockParameter"),
                ASCIILiteral("invalid parameter name")
            )
            return WebCore.webGLAnyNull()
        }
    }
}

// MARK: - Indexed parameters

extension WebCore.WebGL2RenderingContext {
    @cxx
    @implementation
    func getIndexedBooleanArrayParameter(_ pname: GCGLenum, _ index: GCGLuint) -> WebCore.WebGL2RenderingContextBoolVector {
        assert(pname == GLenum(GL_COLOR_WRITEMASK))
        var value = InlineArray<4, Int32>(repeating: 0)
        var span = value.mutableSpan
        liveGraphicsContextGL.getIntegeri_v(pname, index, &span)
        var result = WebCore.WebGL2RenderingContextBoolVector()
        for i in 0..<4 {
            result.append(consuming: value[i] != 0)
        }
        return result
    }
}

#endif
