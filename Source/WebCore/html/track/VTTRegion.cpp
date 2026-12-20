/*
 * Copyright (C) 2013 Google Inc. All rights reserved.
 * Copyright (C) 2014 Apple Inc. All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions are
 * met:
 *
 *     * Redistributions of source code must retain the above copyright
 * notice, this list of conditions and the following disclaimer.
 *     * Redistributions in binary form must reproduce the above
 * copyright notice, this list of conditions and the following disclaimer
 * in the documentation and/or other materials provided with the
 * distribution.
 *     * Neither the name of Google Inc. nor the names of its
 * contributors may be used to endorse or promote products derived from
 * this software without specific prior written permission.
 *
 * THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
 * "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
 * LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
 * A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
 * OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
 * SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
 * LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
 * DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
 * THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
 * OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

#include "config.h"
#include "VTTRegion.h"

#if ENABLE(VIDEO)

#include "ContainerNodeInlines.h"
#include "ContextDestructionObserverInlines.h"
#include "DOMRect.h"
#include "DOMTokenList.h"
#include "ElementChildIteratorInlines.h"
#include "HTMLDivElement.h"
#include "Logging.h"
#include "RenderElement.h"
#include "UserAgentParts.h"
#include "VTTCue.h"
#include "WebCore-Swift.h"
#include <wtf/MathExtras.h>

namespace WebCore {

// The default values are defined within the WebVTT Regions Spec.
// https://dvcs.w3.org/hg/text-tracks/raw-file/default/608toVTT/region.html

// Default region line-height (vh units)
static const float lineHeight = 6;

// Default scrolling animation time period (s).
static const Seconds scrollTime { 433_ms };

VTTRegion::VTTRegion(ScriptExecutionContext& context)
    : ContextDestructionObserver(&context)
    , m_id(emptyString())
    , m_scrollTimer(*this, &VTTRegion::scrollTimerFired)
#if !RELEASE_LOG_DISABLED
    , m_logger(&downcast<Document>(context).logger())
    , m_logIdentifier(uniqueLogIdentifier())
#endif
{
}

VTTRegion::~VTTRegion() = default;

void VTTRegion::setId(const String& id)
{
    m_id = id;
}

ExceptionOr<void> VTTRegion::setWidth(double value)
{
    if (!(value >= 0 && value <= 100))
        return Exception { WebCore::ExceptionCode::IndexSizeError };
    m_width = value;
    return { };
}

void VTTRegion::setLines(unsigned value)
{
    m_lines = value;
}

ExceptionOr<void> VTTRegion::setRegionAnchorX(double value)
{
    if (!(value >= 0 && value <= 100))
        return Exception { WebCore::ExceptionCode::IndexSizeError };
    m_regionAnchor.setX(value);
    return { };
}

ExceptionOr<void> VTTRegion::setRegionAnchorY(double value)
{
    if (!(value >= 0 && value <= 100))
        return Exception { WebCore::ExceptionCode::IndexSizeError };
    m_regionAnchor.setY(value);
    return { };
}

ExceptionOr<void> VTTRegion::setViewportAnchorX(double value)
{
    if (!(value >= 0 && value <= 100))
        return Exception { WebCore::ExceptionCode::IndexSizeError };
    m_viewportAnchor.setX(value);
    return { };
}

ExceptionOr<void> VTTRegion::setViewportAnchorY(double value)
{
    if (!(value >= 0 && value <= 100))
        return Exception { WebCore::ExceptionCode::IndexSizeError };
    m_viewportAnchor.setY(value);
    return { };
}

void VTTRegion::setScroll(const ScrollSetting value)
{
    m_scroll = value;
}

void VTTRegion::updateParametersFromRegion(const VTTRegion& other)
{
    m_lines = other.m_lines;
    m_width = other.m_width;
    m_regionAnchor = other.m_regionAnchor;
    m_viewportAnchor = other.m_viewportAnchor;
    m_scroll = other.m_scroll;
}

void VTTRegion::setRegionSettings(const String& inputString)
{
    // https://w3c.github.io/webvtt/#region-settings-parsing
    // 6.2. WebVTT region settings parsing
    m_settings = inputString;

    // The settings of the string replace the ones they are for, and the others stay as they are.
    WebVTTRegionSettings settings {
        .width = m_width, .lines = m_lines, .regionAnchorX = m_regionAnchor.x(), .regionAnchorY = m_regionAnchor.y(),
        .viewportAnchorX = m_viewportAnchor.x(), .viewportAnchorY = m_viewportAnchor.y(), .scrollUp = m_scroll == ScrollSetting::Up
    };
    inputString.is8Bit() ? webVTTParseRegionSettings8(inputString.span8(), settings) : webVTTParseRegionSettings16(inputString.span16(), settings);

    if (settings.hasId)
        m_id = inputString.substring(settings.idStart, settings.idLength);
    m_width = settings.width;
    m_lines = settings.lines;
    m_regionAnchor = FloatPoint(settings.regionAnchorX, settings.regionAnchorY);
    m_viewportAnchor = FloatPoint(settings.viewportAnchorX, settings.viewportAnchorY);
    m_scroll = settings.scrollUp ? ScrollSetting::Up : ScrollSetting::EmptyString;
    if (settings.invalid)
        ERROR_LOG(LOGIDENTIFIER, "invalid settings");
}

const AtomString& VTTRegion::textTrackCueContainerScrollingClass()
{
    static MainThreadNeverDestroyed<const AtomString> trackRegionCueContainerScrollingClass("scrolling"_s);

    return trackRegionCueContainerScrollingClass;
}

void VTTRegion::appendTextTrackCueBox(Ref<TextTrackCueBox>&& displayBox)
{
    ASSERT(m_cueContainer);

    if (m_cueContainer->contains(displayBox.ptr()))
        return;

    m_cueContainer->appendChild(displayBox);
    displayLastTextTrackCueBox();
}

void VTTRegion::displayLastTextTrackCueBox()
{
    ASSERT(m_cueContainer);

    // The container needs to be rendered, if it is not empty and the region is not currently scrolling.
    if (!m_cueContainer->renderer() || !m_cueContainer->hasChildNodes() || m_scrollTimer.isActive())
        return;

    // If it's a scrolling region, add the scrolling class.
    if (scroll() == ScrollSetting::Up)
        protect(m_cueContainer->classList())->add(textTrackCueContainerScrollingClass());

    float regionBottom = m_regionDisplayTree->boundingClientRect().maxY();

    // Find first cue that is not entirely displayed and scroll it upwards.
    for (Ref child : childrenOfType<Element>(*m_cueContainer)) {
        auto rect = child->boundingClientRect();
        float childTop = rect.y();
        float childBottom = rect.maxY();

        if (regionBottom >= childBottom)
            continue;

        float height = childBottom - childTop;

        m_currentTop -= std::min(height, childBottom - regionBottom);
        m_cueContainer->setInlineStyleProperty(CSSPropertyID::Top, m_currentTop, CSSUnitType::Px);

        startTimer();
        break;
    }
}

void VTTRegion::willRemoveTextTrackCueBox(VTTCueBox* box)
{
    DEBUG_LOG(LOGIDENTIFIER);
    ASSERT(m_cueContainer->contains(box));

    double boxHeight = box->boundingClientRect().height();

    protect(m_cueContainer->classList())->remove(textTrackCueContainerScrollingClass());

    m_currentTop += boxHeight;
    m_cueContainer->setInlineStyleProperty(CSSPropertyID::Top, m_currentTop, CSSUnitType::Px);
}

HTMLDivElement& VTTRegion::getDisplayTree()
{
    if (!m_regionDisplayTree) {
        lazyInitialize(m_regionDisplayTree, HTMLDivElement::create(*protect(document())));
        m_regionDisplayTree->setUserAgentPart(UserAgentParts::webkitMediaTextTrackRegion());
        m_recalculateStyles = true;
    }

    if (m_recalculateStyles)
        prepareRegionDisplayTree();

    return *m_regionDisplayTree;
}

void VTTRegion::prepareRegionDisplayTree()
{
    ASSERT(m_regionDisplayTree);

    // 7.2 Prepare region CSS boxes

    // FIXME: Change the code below to use viewport units when
    // http://crbug/244618 is fixed.

    // The cue container is used to wrap the cues and it is the object which is
    // gradually scrolled out as multiple cues are appended to the region.
    if (!m_cueContainer) {
        lazyInitialize(m_cueContainer, HTMLDivElement::create(*protect(document())));
        m_cueContainer->setUserAgentPart(UserAgentParts::webkitMediaTextTrackRegionContainer());
        m_regionDisplayTree->appendChild(*m_cueContainer);
    }

    // Let regionWidth be the WebVTT region width.
    // Let width be 'regionWidth vw' ('vw' is a CSS unit)
    m_regionDisplayTree->setInlineStyleProperty(CSSPropertyID::Width, m_width, CSSUnitType::Cqw);
    m_cueContainer->setInlineStyleProperty(CSSPropertyID::Width, m_width, CSSUnitType::Cqw);

    // Let lineHeight be '6vh' ('vh' is a CSS unit) and regionHeight be
    // the WebVTT region lines. Let lines be 'lineHeight' multiplied
    // by regionHeight.
    double lines = lineHeight * m_lines;

    // Although the spec does not say to set the height property to lines, without doing so,
    // the caption is not visible
    m_regionDisplayTree->setInlineStyleProperty(CSSPropertyID::Height, lines, CSSUnitType::Cqh);
    m_cueContainer->setInlineStyleProperty(CSSPropertyID::Height, lines, CSSUnitType::Cqh);

    // Let viewportAnchorX be the x dimension of the WebVTT viewport
    // anchor and regionAnchorX be the x dimension of the WebVTT region
    // anchor. Let leftOffset be regionAnchorX multiplied by width divided by
    // 100.0. Let left be leftOffset subtracted from 'viewportAnchorX vw'.
    double leftOffset = m_regionAnchor.x() * m_width / 100;
    double left = m_viewportAnchor.x() - leftOffset;
    m_regionDisplayTree->setInlineStyleProperty(CSSPropertyID::Left, left, CSSUnitType::Cqw);
    m_cueContainer->setInlineStyleProperty(CSSPropertyID::Left, left, CSSUnitType::Cqw);

    // Let viewportAnchorY be the y dimension of the WebVTT region viewport
    // anchor and regionAnchorY be the y dimension of the WebVTT region
    // anchor. Let topOffset be regionAnchorY multiplied by lines divided by
    // 100.0. Let top be topOffset subtracted from 'viewportAnchorY vh'.
    double topOffset = m_regionAnchor.y() * lines / 100;
    double top = m_viewportAnchor.y() - topOffset;
    m_regionDisplayTree->setInlineStyleProperty(CSSPropertyID::Top, top, CSSUnitType::Cqh);
    m_cueContainer->setInlineStyleProperty(CSSPropertyID::Top, top, CSSUnitType::Cqh);

    // 7.5 Every WebVTT region object is initialised with the following CSS

    m_recalculateStyles = false;

    m_regionDisplayTree->setAttributeWithoutSynchronization(HTMLNames::idAttr, AtomString(id()));
}

void VTTRegion::startTimer()
{
    DEBUG_LOG(LOGIDENTIFIER);

    if (m_scrollTimer.isActive())
        return;

    Seconds duration = scroll() == ScrollSetting::Up ? scrollTime : 0_s;
    m_scrollTimer.startOneShot(duration);
}

void VTTRegion::stopTimer()
{
    DEBUG_LOG(LOGIDENTIFIER);

    if (m_scrollTimer.isActive())
        m_scrollTimer.stop();
}

void VTTRegion::scrollTimerFired()
{
    DEBUG_LOG(LOGIDENTIFIER);

    stopTimer();
    displayLastTextTrackCueBox();
}

Document* VTTRegion::document() const
{
    return downcast<Document>(scriptExecutionContext());
}

#if !RELEASE_LOG_DISABLED
ASCIILiteral VTTRegion::logClassName() const
{
    return "VTTRegion"_s;
}

WTFLogChannel& VTTRegion::logChannel() const
{
    return LogMedia;
}

const Logger& VTTRegion::logger() const
{
    return *m_logger;
}

uint64_t VTTRegion::logIdentifier() const
{
    return m_logIdentifier;
}
#endif

} // namespace WebCore

#endif
