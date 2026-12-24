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

public import WebCore_Private.Core.WebGLUtilities
internal import WebCoreANGLE
internal import WebCore_Private.Core.GraphicsContextGL
internal import WebCore_Private.Core.WebGLObject
internal import WebCore_Private.Core.WebGLRenderingContextBase

extension WebCore {
    /// Blends the inspector's highlight color over the draw buffer 0, and returns the blend state it replaces.
    @cxx
    @implementation
    public static func showShaderProgramHighlight(
        _ context: WebCore.WebGLRenderingContextBase,
        _ drawBuffersIndexed: Bool
    ) -> WebCore.WebGLSavedBlend {
        let gl = context.liveGraphicsContextGL
        var saved = WebCore.WebGLSavedBlend()
        // When OES_draw_buffers_indexed extension is enabled, these state queries return the state for draw buffer 0.
        // Constant blend color is always the same for all draw buffers.
        var color = InlineArray<4, Swift.Float>(repeating: 0)
        var colorSpan = color.mutableSpan
        gl.getFloatv(GLenum(GL_BLEND_COLOR), &colorSpan)
        saved.red = color[0]
        saved.green = color[1]
        saved.blue = color[2]
        saved.alpha = color[3]
        saved.equationRGB = GLenum(bitPattern: gl.getInteger(GLenum(GL_BLEND_EQUATION_RGB)))
        saved.equationAlpha = GLenum(bitPattern: gl.getInteger(GLenum(GL_BLEND_EQUATION_ALPHA)))
        saved.srcRGB = GLenum(bitPattern: gl.getInteger(GLenum(GL_BLEND_SRC_RGB)))
        saved.dstRGB = GLenum(bitPattern: gl.getInteger(GLenum(GL_BLEND_DST_RGB)))
        saved.srcAlpha = GLenum(bitPattern: gl.getInteger(GLenum(GL_BLEND_SRC_ALPHA)))
        saved.dstAlpha = GLenum(bitPattern: gl.getInteger(GLenum(GL_BLEND_DST_ALPHA)))
        saved.enabled = gl.isEnabled(GLenum(GL_BLEND))

        // Computed in double, then rounded once.
        let highlightRed = Swift.Float(111.0 / 255.0 as Double)
        let highlightGreen = Swift.Float(168.0 / 255.0 as Double)
        let highlightBlue = Swift.Float(220.0 / 255.0 as Double)
        let highlightAlpha = Swift.Float(2.0 / 3.0 as Double)
        gl.blendColor(highlightRed, highlightGreen, highlightBlue, highlightAlpha)

        if drawBuffersIndexed {
            gl.enableiOES(GLenum(GL_BLEND), 0)
            gl.blendEquationiOES(0, GLenum(GL_FUNC_ADD))
            gl.blendFunciOES(0, GLenum(GL_CONSTANT_COLOR), GLenum(GL_ONE_MINUS_SRC_ALPHA))
        } else {
            gl.enable(GLenum(GL_BLEND))
            gl.blendEquation(GLenum(GL_FUNC_ADD))
            gl.blendFunc(GLenum(GL_CONSTANT_COLOR), GLenum(GL_ONE_MINUS_SRC_ALPHA))
        }
        return saved
    }

    /// Restores the blend state that showShaderProgramHighlight returned.
    @cxx
    @implementation
    public static func hideShaderProgramHighlight(
        _ context: WebCore.WebGLRenderingContextBase,
        _ saved: WebCore.WebGLSavedBlend,
        _ drawBuffersIndexed: Bool
    ) {
        let gl = context.liveGraphicsContextGL
        gl.blendColor(saved.red, saved.green, saved.blue, saved.alpha)

        if drawBuffersIndexed {
            gl.blendEquationSeparateiOES(0, saved.equationRGB, saved.equationAlpha)
            gl.blendFuncSeparateiOES(0, saved.srcRGB, saved.dstRGB, saved.srcAlpha, saved.dstAlpha)
            if saved.enabled == 0 {
                gl.disableiOES(GLenum(GL_BLEND), 0)
            }
        } else {
            gl.blendEquationSeparate(saved.equationRGB, saved.equationAlpha)
            gl.blendFuncSeparate(saved.srcRGB, saved.dstRGB, saved.srcAlpha, saved.dstAlpha)
            if saved.enabled == 0 {
                gl.disable(GLenum(GL_BLEND))
            }
        }
    }
}

extension WebCore.WebGLRenderingContextBase {
    /// The graphics context of a context that is not lost, which always has one.
    var liveGraphicsContextGL: WebCore.GraphicsContextGL {
        guard let graphicsContext = graphicsContextGL() else {
            preconditionFailure("A context that is not lost has a graphics context")
        }
        return graphicsContext
    }

    /// queryCounterEXT's checks, for a query of either timer query extension, after an error if one fails: the query
    /// belongs to this context and is not deleted, the target is TIMESTAMP_EXT, and the query has no other target.
    func isValidQueryCounter(_ query: WebCore.WebGLObject, isUsable: Bool, queryTarget: GCGLenum, _ target: GCGLenum) -> Bool {
        let functionName = ASCIILiteral("queryCounterEXT")
        if !isValidObject(functionName, query, isUsable: isUsable) {
            return false
        }
        if target != GLenum(GL_TIMESTAMP_EXT) {
            reportGLError(GLenum(GL_INVALID_ENUM), functionName, ASCIILiteral("invalid target"))
            return false
        }
        if queryTarget != 0 && queryTarget != target {
            reportGLError(GLenum(GL_INVALID_OPERATION), functionName, ASCIILiteral("query type does not match target"))
            return false
        }
        return true
    }

    /// Whether a multi-draw call's drawcount is not negative, after an error if it is.
    func isValidMultiDrawCount(_ functionName: ASCIILiteral, _ drawcount: GCGLsizei) -> Bool {
        if drawcount < 0 {
            reportGLError(GLenum(GL_INVALID_VALUE), functionName, ASCIILiteral("negative drawcount"))
            return false
        }
        return true
    }

    /// Whether a multi-draw call's drawcount elements from offset fit in an array of size elements, after an error if not.
    ///
    /// The comparisons are unsigned, with drawcount converted by its bit pattern, so a negative drawcount is out of
    /// bounds.
    func isValidMultiDrawOffset(
        _ functionName: ASCIILiteral,
        _ outOfBoundsDescription: ASCIILiteral,
        _ size: Int,
        _ offset: GCGLuint,
        _ drawcount: GCGLsizei
    ) -> Bool {
        let count = UInt(bitPattern: Int(drawcount))
        let bound = UInt(bitPattern: size)
        if count > bound {
            reportGLError(GLenum(GL_INVALID_OPERATION), functionName, ASCIILiteral("drawcount out of bounds"))
            return false
        }
        if UInt(offset) > bound - count {
            reportGLError(GLenum(GL_INVALID_OPERATION), functionName, outOfBoundsDescription)
            return false
        }
        return true
    }
}

#endif
