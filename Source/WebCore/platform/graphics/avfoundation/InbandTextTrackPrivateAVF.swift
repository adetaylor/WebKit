// Copyright (C) 2012-2026 Apple Inc. All rights reserved.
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

import WebCore_Private.Core.InbandMetadataTextTrackPrivateAVF
import WebCore_Private.Core.InbandTextTrackPrivateAVF
import WebCore_Private.Core.InbandTextTrackPrivateAVFSwift

#if ENABLE_VIDEO && (USE_AVFOUNDATION || WTF_PLATFORM_IOS_FAMILY)

internal import CoreMedia
internal import Foundation

// Some of the attributes become per-cue WebVTT settings and are repeated on each part of an attributed string, so only
// the first instance of each is processed.
private struct ProcessedAttributes: OptionSet {
    let rawValue: UInt8

    static let line = ProcessedAttributes(rawValue: 1 << 0)
    static let position = ProcessedAttributes(rawValue: 1 << 1)
    static let size = ProcessedAttributes(rawValue: 1 << 2)
    static let align = ProcessedAttributes(rawValue: 1 << 3)
    static let fontName = ProcessedAttributes(rawValue: 1 << 4)
}

private func cfString(_ object: AnyObject) -> CFString? {
    CFGetTypeID(object) == CFStringGetTypeID() ? (object as! CFString) : nil
}

private func cfArray(_ object: AnyObject) -> CFArray? {
    CFGetTypeID(object) == CFArrayGetTypeID() ? (object as! CFArray) : nil
}

private func cfNumber(_ object: AnyObject) -> CFNumber? {
    CFGetTypeID(object) == CFNumberGetTypeID() ? (object as! CFNumber) : nil
}

// FIXME: CFString globals are not concurrency-safe, so each builder caches its tag strings (no radar: not yet filed).
// The tag strings are made the first time a cue needs each, then kept for the cue's later runs.
@inline(always)
private func cached(_ slot: inout CFString?, _ text: Swift.String) -> CFString {
    if let string = slot {
        return string
    }
    let string = text as CFString
    slot = string
    return string
}

// The tag text that closes the markup opened so far: each closing tag goes in front.
private func prependTagEnd(_ tagEnd: inout CFMutableString?, _ closingTag: CFString) {
    let target: CFMutableString = tagEnd ?? CFStringCreateMutable(kCFAllocatorDefault, 0)
    CFStringInsert(target, 0, closingTag)
    tagEnd = target
}

private func isEqual(_ a: CFString, _ b: CFString) -> Bool {
    CFStringCompare(a, b, []) == .compareEqualTo
}

private func isTrue(_ value: AnyObject) -> Bool {
    value === kCFBooleanTrue
}

private func nonEmptyString(_ value: AnyObject) -> CFString? {
    guard let string = cfString(value), CFStringGetLength(string) != 0 else {
        return nil
    }
    return string
}

private func doubleValue(_ value: AnyObject) -> Double? {
    cfNumber(value)?.value(as: Double.self).value
}

// Safety: the pointer is to an inout parameter backed by the caller's local, which the call writes the range through and does not keep.
private func cfAttributes(of string: CFAttributedString, at index: CFIndex, effectiveRange: inout CFRange) -> CFDictionary? {
    // Safety: effectiveRange is storage the caller lends, which the call writes and does not keep.
    unsafe CFAttributedStringGetAttributes(string, index, &effectiveRange)
}

// The attributes in the order they are tried; the table below maps CFHash of each one's constant to the attributes that
// share it, in that order.
private enum CueAttribute: CaseIterable {
    case preventLineWrapping
    case alignment
    case bold
    case italic
    case underline
    case line
    case position
    case size
    case verticalLayout
    case baseFontSize
    case relativeFontSize
    case fontFamilyName
    case foregroundColor
    case backgroundColor
    case highlightColor
}

extension CueAttribute {
    fileprivate var constant: CFString? {
        switch self {
        case .preventLineWrapping: CoreMediaSoftLink.kCMTextMarkupAttribute_PreventLineWrapping
        case .alignment: CoreMediaSoftLink.kCMTextMarkupAttribute_Alignment
        case .bold: CoreMediaSoftLink.kCMTextMarkupAttribute_BoldStyle
        case .italic: CoreMediaSoftLink.kCMTextMarkupAttribute_ItalicStyle
        case .underline: CoreMediaSoftLink.kCMTextMarkupAttribute_UnderlineStyle
        case .line: CoreMediaSoftLink.kCMTextMarkupAttribute_OrthogonalLinePositionPercentageRelativeToWritingDirection
        case .position: CoreMediaSoftLink.kCMTextMarkupAttribute_TextPositionPercentageRelativeToWritingDirection
        case .size: CoreMediaSoftLink.kCMTextMarkupAttribute_WritingDirectionSizePercentage
        case .verticalLayout: CoreMediaSoftLink.kCMTextMarkupAttribute_VerticalLayout
        case .baseFontSize: CoreMediaSoftLink.kCMTextMarkupAttribute_BaseFontSizePercentageRelativeToVideoHeight
        case .relativeFontSize: CoreMediaSoftLink.kCMTextMarkupAttribute_RelativeFontSize
        case .fontFamilyName: CoreMediaSoftLink.kCMTextMarkupAttribute_FontFamilyName
        case .foregroundColor: CoreMediaSoftLink.kCMTextMarkupAttribute_ForegroundColorARGB
        case .backgroundColor: CoreMediaSoftLink.kCMTextMarkupAttribute_BackgroundColorARGB
        case .highlightColor: CoreMediaSoftLink.kCMTextMarkupAttribute_CharacterBackgroundColorARGB
        }
    }
}

// Built on first use from the soft-linked constants; an attribute whose constant is absent is not entered.
private let cueAttributeTable: [CFHashCode: [CueAttribute]] = {
    var table: [CFHashCode: [CueAttribute]] = [:]
    for attribute in CueAttribute.allCases {
        if let constant = attribute.constant {
            table[CFHash(constant), default: []].append(attribute)
        }
    }
    return table
}()

// A color from a CFArray of ARGB numbers; inbandGenericCueColorFromARGB converts them.
private func makeColor(fromARGB value: AnyObject) -> WebCore.Color? {
    guard let array = cfArray(value) else {
        return nil
    }
    let components = array as NSArray
    if components.count < 4 {
        return nil
    }
    guard let alpha = CFNumber.checked(components[0]),
        let red = CFNumber.checked(components[1]),
        let green = CFNumber.checked(components[2]),
        let blue = CFNumber.checked(components[3])
    else {
        return nil
    }
    return inbandGenericCueColorFromARGB(
        alpha.value(as: Float.self).value,
        red.value(as: Float.self).value,
        green.value(as: Float.self).value,
        blue.value(as: Float.self).value
    )
}

// The cue's settings, which only this file sets (the class names this file as its private file).
extension WebCore.InbandGenericCue {
    fileprivate func setPreventLineWrapping(_ value: Bool) { m_cueData.m_preventLineWrapping = value }
    fileprivate func setAlign(_ value: WebCore.GenericCueData.Alignment) { m_cueData.m_align = value }
    fileprivate func setLine(_ value: Double) { m_cueData.m_line = value }
    fileprivate func setPosition(_ value: Double) { m_cueData.m_position = value }
    fileprivate func setSize(_ value: Double) { m_cueData.m_size = value }
    fileprivate func setBaseFontSize(_ value: Double) { m_cueData.m_baseFontSize = value }
    fileprivate func setRelativeFontSize(_ value: Double) { m_cueData.m_relativeFontSize = value }
    fileprivate func setFontName(_ value: WTF.String) { m_cueData.m_fontName = value }
    fileprivate func setForegroundColor(_ value: WebCore.Color) { m_cueData.m_foregroundColor = value }
    fileprivate func setBackgroundColor(_ value: WebCore.Color) { m_cueData.m_backgroundColor = value }
    fileprivate func setHighlightColor(_ value: WebCore.Color) { m_cueData.m_highlightColor = value }
    fileprivate func setStatus(_ value: WebCore.GenericCueData.Status) { m_cueData.m_status = value }

    // AVFoundation cue "position" is to the center of the text so calculate the correct position and positionAlign
    // relative to the cue's indicated alignment, size, and initial position.
    fileprivate func convertCenterPositionToStart() {
        if m_cueData.m_position >= 0 && m_cueData.m_size >= 0 {
            switch m_cueData.m_align {
            case .None, .Middle, .Start:
                // By default, VTT cues alignment align as "start", and AVFoundation generates "middle" alignment cues
                // for single line cues and multi-line cues with lines of equal length, so "middle" is treated as "start".
                m_cueData.m_positionAlign = .Start
                m_cueData.m_position -= m_cueData.m_size / 2
            case .End:
                m_cueData.m_positionAlign = .End
                m_cueData.m_position += m_cueData.m_size / 2
            @unknown default:
                break
            }
        }
    }
}

// The content and settings a cue's attributed string gives it, one run of the string at a time.
private struct CueBuilder {
    private struct TagStrings {
        var boldOpen: CFString?
        var boldClose: CFString?
        var italicOpen: CFString?
        var italicClose: CFString?
        var underlineOpen: CFString?
        var underlineClose: CFString?
        var leftToRightMark: CFString?
        var rightToLeftMark: CFString?
    }

    let content: CFMutableString = CFStringCreateMutable(kCFAllocatorDefault, 0)
    private var processed: ProcessedAttributes = []
    private var tags = TagStrings()
    // The closing tags of the run being read.
    private var tagEnd: CFMutableString?

    // False when the key's other attributes are still to be tried.
    @inline(always)
    mutating func apply(_ attribute: CueAttribute, _ value: AnyObject, to cueData: WebCore.InbandGenericCue) -> Bool {
        switch attribute {
        case .preventLineWrapping:
            cueData.setPreventLineWrapping(isTrue(value))
            return false

        case .alignment:
            guard let valueString = nonEmptyString(value) else {
                return true
            }
            if processed.contains(.align) {
                return true
            }
            processed.insert(.align)

            if isEqual(valueString, CoreMediaSoftLink.kCMTextMarkupAlignmentType_Start) {
                cueData.setAlign(.Start)
            } else if isEqual(valueString, CoreMediaSoftLink.kCMTextMarkupAlignmentType_Middle) {
                cueData.setAlign(.Middle)
            } else if isEqual(valueString, CoreMediaSoftLink.kCMTextMarkupAlignmentType_End) {
                cueData.setAlign(.End)
            } else {
                assertionFailure()
            }
            return true

        case .bold:
            if isTrue(value) {
                CFStringAppend(content, cached(&tags.boldOpen, "<b>"))
                prependTagEnd(&tagEnd, cached(&tags.boldClose, "</b>"))
            }
            return true

        case .italic:
            if isTrue(value) {
                CFStringAppend(content, cached(&tags.italicOpen, "<i>"))
                prependTagEnd(&tagEnd, cached(&tags.italicClose, "</i>"))
            }
            return true

        case .underline:
            if isTrue(value) {
                CFStringAppend(content, cached(&tags.underlineOpen, "<u>"))
                prependTagEnd(&tagEnd, cached(&tags.underlineClose, "</u>"))
            }
            return true

        case .line:
            guard let line = doubleValue(value) else {
                return true
            }
            if processed.contains(.line) {
                return true
            }
            processed.insert(.line)
            cueData.setLine(line)
            return true

        case .position:
            guard let position = doubleValue(value) else {
                return true
            }
            if processed.contains(.position) {
                return true
            }
            processed.insert(.position)
            cueData.setPosition(position)
            return true

        case .size:
            guard let size = doubleValue(value) else {
                return true
            }
            if processed.contains(.size) {
                return true
            }
            processed.insert(.size)
            cueData.setSize(size)
            return true

        case .verticalLayout:
            guard let valueString = nonEmptyString(value) else {
                return true
            }
            if isEqual(valueString, CoreMediaSoftLink.kCMTextVerticalLayout_LeftToRight) {
                CFStringAppend(content, cached(&tags.leftToRightMark, "\u{200E}"))
            } else if isEqual(valueString, CoreMediaSoftLink.kCMTextVerticalLayout_RightToLeft) {
                CFStringAppend(content, cached(&tags.rightToLeftMark, "\u{200F}"))
            }
            return true

        case .baseFontSize:
            if let baseFontSize = doubleValue(value) {
                cueData.setBaseFontSize(baseFontSize)
            }
            return true

        case .relativeFontSize:
            if let relativeFontSize = doubleValue(value) {
                cueData.setRelativeFontSize(relativeFontSize)
            }
            return true

        case .fontFamilyName:
            guard let valueString = nonEmptyString(value) else {
                return true
            }
            if processed.contains(.fontName) {
                return true
            }
            processed.insert(.fontName)
            cueData.setFontName(WTF.String(valueString))
            return true

        case .foregroundColor:
            if let color = makeColor(fromARGB: value) {
                cueData.setForegroundColor(color)
            }
            return true

        case .backgroundColor:
            if let color = makeColor(fromARGB: value) {
                cueData.setBackgroundColor(color)
            }
            return true

        case .highlightColor:
            if let color = makeColor(fromARGB: value) {
                cueData.setHighlightColor(color)
            }
            return true
        }
    }

    @inline(always)
    mutating func endRun(_ string: CFString, _ range: CFRange) {
        CFStringAppend(content, CFStringCreateWithSubstring(kCFAllocatorDefault, string, range))
        if let tagEnd {
            CFStringAppend(content, tagEnd)
        }
        tagEnd = nil
    }
}

/// Reads the attributed string into a cue that the caller creates; true when it gives the cue content.
private func processCueAttributes(_ attributedString: CFAttributedString, _ cueData: WebCore.InbandGenericCue) -> Bool {
    let string: CFString = CFAttributedStringGetString(attributedString)
    let length = CFStringGetLength(string)
    if length == 0 {
        return false
    }

    var builder = CueBuilder()
    let table = cueAttributeTable
    var effectiveRange = CFRange(location: 0, length: 0)
    while effectiveRange.location + effectiveRange.length < length {
        guard
            let attributes = cfAttributes(
                of: attributedString,
                at: effectiveRange.location + effectiveRange.length,
                effectiveRange: &effectiveRange
            )
        else {
            continue
        }

        let dictionary = attributes as NSDictionary
        for anyKey in dictionary.allKeys {
            let keyObject = anyKey as AnyObject
            guard let key = nonEmptyString(keyObject), let candidates = table[CFHash(key)] else {
                continue
            }
            guard let anyValue = dictionary.object(forKey: keyObject) else {
                continue
            }
            let value = anyValue as AnyObject

            for attribute in candidates {
                guard let attributeConstant = attribute.constant, isEqual(key, attributeConstant) else {
                    continue
                }
                if builder.apply(attribute, value, to: cueData) {
                    break
                }
            }
        }

        builder.endRun(string, effectiveRange)
    }

    cueData.convertCenterPositionToStart()

    if CFStringGetLength(builder.content) == 0 {
        return false
    }
    cueData.setContent(WTF.String(builder.content))
    return true
}

extension WebCore.InbandTextTrackPrivateAVF {
    @cxx
    @implementation
    func disconnect() {
        m_index = 0
    }

    @cxx
    @implementation
    func beginSeeking() {
        // Forget any partially accumulated cue data as the seek could be to a time outside of the cue's
        // range, which will mean that the next cue delivered will result in the current cue getting the
        // incorrect duration.
        resetCueValues()
        m_seeking = true
    }

    @cxx
    @implementation
    func processCue(_ attributedStrings: CFArray?, _ nativeSamples: CFArray?, _ time: WTF.MediaTime) {
        if !hasClientsFromSwift() {
            return
        }

        processAttributedStrings(attributedStrings, time)
        if let nativeSamples {
            let count = CFArrayGetCount(nativeSamples)
            if count != 0 {
                processVTTSamples(nativeSamples, count, time)
            }
        }
    }

    fileprivate func processAttributedStrings(_ attributedStrings: CFArray?, _ time: WTF.MediaTime) {
        precondition(WTF.isMainThread())
        let count = attributedStrings.map { CFArrayGetCount($0) } ?? 0

        if count != 0 {
            logAddedCues(count, time)
        }

        var arrivingCues = type(of: m_cues).init()
        if let attributedStrings {
            let strings = attributedStrings as NSArray
            autoreleasepool {
                for i in 0..<count {
                    let value = strings[i] as AnyObject
                    guard CFGetTypeID(value) == CFAttributedStringGetTypeID() else {
                        continue
                    }
                    let attributedString = value as! CFAttributedString
                    if CFAttributedStringGetLength(attributedString) == 0 {
                        continue
                    }

                    let cue = WebCore.InbandGenericCue.create()
                    let cueData = cue.ptr()
                    if !processCueAttributes(attributedString, cueData) {
                        continue
                    }

                    cueData.setStartTime(time)
                    cueData.setEndTime(WTF.MediaTime.positiveInfinite)
                    cueData.setStatus(.Partial)

                    arrivingCues.append(consuming: cue)
                }
            }
        }

        if m_pendingCueStatus != WebCore.InbandTextTrackPrivateAVF.None {
            // Cues do not have an explicit duration, they are displayed until the next "cue" (which might be empty) is emitted.
            m_currentCueEndTime = time

            if WebCore.mediaTimeIsLessThan(m_currentCueStartTime, m_currentCueEndTime) || m_currentCueEndTime == m_currentCueStartTime {
                for cueIndex in 0..<m_cues.size() {
                    let cueData = m_cues[cueIndex].ptr()
                    // See if one of the newly-arrived cues is an extension of this cue.
                    var nonExtensionCues = type(of: m_cues).init()
                    for index in 0..<arrivingCues.size() {
                        if !arrivingCues[index].ptr().doesExtendCueData(cueData) {
                            nonExtensionCues.append(consuming: arrivingCues[index])
                        } else {
                            logCue(.Extension, cueData)
                        }
                    }

                    let currentCueIsExtended = arrivingCues.size() != nonExtensionCues.size()

                    arrivingCues.swap(&nonExtensionCues)

                    if currentCueIsExtended {
                        continue
                    }

                    if m_pendingCueStatus == WebCore.InbandTextTrackPrivateAVF.Valid {
                        cueData.setEndTime(m_currentCueEndTime)
                        cueData.setStatus(.Complete)

                        logCue(.Updating, cueData)

                        notifyCue(cueData)
                    } else {
                        // We have to assume the implicit duration is invalid for cues delivered during a seek because the AVF decode pipeline may not
                        // see every cue, so DO NOT update cue duration while seeking.
                        logCue(.Ignored, cueData)
                    }
                }
            } else {
                logNegativeLengthCues()
            }

            removeCompletedCues()
        }

        if arrivingCues.isEmpty() {
            return
        }

        m_currentCueStartTime = time

        for index in 0..<arrivingCues.size() {
            let cueData = arrivingCues[index].ptr()
            m_cues.append(consuming: arrivingCues[index])
            logCue(.Adding, cueData)
            notifyCue(cueData)
        }

        m_pendingCueStatus =
            seeking() ? WebCore.InbandTextTrackPrivateAVF.DeliveredDuringSeek : WebCore.InbandTextTrackPrivateAVF.Valid
    }

    @cxx
    @implementation
    func removeCompletedCues() {
        if hasClientsFromSwift() {
            var index = 0
            while index < m_cues.size() {
                let cue = m_cues[index].ptr()
                if cue.status() != .Complete {
                    index += 1
                    continue
                }
                logRemovedCue(cue)
                m_cues.removeAt(index)
            }
        }

        if m_cues.isEmpty() {
            m_pendingCueStatus = WebCore.InbandTextTrackPrivateAVF.None
        }

        let zeroTime = WTF.MediaTime.zero
        m_currentCueStartTime = zeroTime
        m_currentCueEndTime = zeroTime
    }

    @cxx
    @implementation
    func processVTTFileHeader(_ formatDescription: CMFormatDescription?) -> Bool {
        assert(!m_haveReportedVTTHeader)
        guard let formatDescription else {
            return false
        }

        guard let extensions = CMFormatDescriptionGetExtensions(formatDescription) else {
            return false
        }

        guard
            let sampleDescriptionExtensions = (extensions as NSDictionary)[
                CoreMediaSoftLink.kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms
            ] as? NSDictionary
        else {
            return false
        }

        guard let webvttHeaderData = sampleDescriptionExtensions["vttC"] as? NSData else {
            return false
        }

        if webvttHeaderData.length == 0 {
            return false
        }

        notifyWebVTTFileHeader(webvttHeaderData as CFData)

        return true
    }

    fileprivate func processVTTSamples(_ nativeSamples: CFArray, _ count: CFIndex, _ presentationTime: WTF.MediaTime) {
        assert(WTF.isMainThread())

        logVTTSampleCount(count, presentationTime)

        let samples = nativeSamples as NSArray
        let sampleBufferTypeID = CMSampleBufferGetTypeID()
        for i in 0..<count {
            let element = samples[i] as AnyObject
            if CFGetTypeID(element) == sampleBufferTypeID {
                let sampleBuffer = element as! CMSampleBuffer
                processVTTSample(sampleBuffer, presentationTime)
            }
        }
    }
}

#if ENABLE_DATACUE_VALUE && USE_AVFOUNDATION

extension WebCore.InbandMetadataTextTrackPrivateAVF {
    private var hasCurrentCueStartTime: Bool {
        !(!m_currentCueStartTime)
    }

    @cxx
    @implementation
    func updatePendingCueEndTimes(_ time: WTF.MediaTime) {
        precondition(WTF.isMainThread())
        assert(WebCore.mediaTimeIsLessThan(WTF.MediaTime.zero, time) || time == WTF.MediaTime.zero)

        if WebCore.mediaTimeIsLessThan(m_currentCueStartTime, time) || time == m_currentCueStartTime {
            if hasClientsFromSwift() {
                assert(hasOneClientFromSwift())
                for index in 0..<m_incompleteCues.size() {
                    notifyUpdatedCue(m_incompleteCues[index], time)
                }
            }
        } else {
            logNegativeLengthCues(time)
        }

        m_incompleteCues.shrink(0)
        m_currentCueStartTime = WTF.MediaTime.zero
    }

    @cxx
    @implementation
    func flushPartialCues() {
        precondition(WTF.isMainThread())
        if hasCurrentCueStartTime && !m_incompleteCues.isEmpty() {
            logFlushingCues()
        }

        if hasClientsFromSwift() {
            assert(hasOneClientFromSwift())
            for index in 0..<m_incompleteCues.size() {
                notifyRemovedCue(m_incompleteCues[index])
            }
        }

        m_incompleteCues.shrink(0)
        m_currentCueStartTime = WTF.MediaTime.zero
    }
}

#endif

#endif
