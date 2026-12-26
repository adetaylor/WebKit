/*
 * Copyright (C) 2009-2017 Apple Inc. All rights reserved.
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
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. ``AS IS'' AND ANY
 * EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
 * CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
 * EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
 * PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
 * PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
 * OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
 * OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

#pragma once

#if ENABLE(WEBGL)

#include <WebCore/GraphicsTypesGL.h>
#include <wtf/Atomics.h>
#include <wtf/Forward.h>
#include <wtf/Lock.h>
#include <wtf/Locker.h>
#include <wtf/Noncopyable.h>
#include <wtf/RefCounted.h>
#include <wtf/SwiftBridging.h>
#include <wtf/ThreadSafetyAnalysis.h>
#include <wtf/Threading.h>
#include <wtf/WeakPtr.h>

namespace WebCore {

class GraphicsContextGL;
class WebCoreOpaqueRoot;
class WebGLRenderingContextBase;

template<typename T, unsigned target = 0>
class WebGLBindingPoint {
    WTF_MAKE_NONCOPYABLE(WebGLBindingPoint);
public:
    WebGLBindingPoint() = default;
    explicit WebGLBindingPoint(RefPtr<T> object)
        : m_object(WTF::move(object))
    {
        if (m_object)
            didBind(*m_object);
    }
    WebGLBindingPoint(WebGLBindingPoint&&) = default;
    WebGLBindingPoint& operator=(WebGLBindingPoint&&) = default;

    WebGLBindingPoint& operator=(RefPtr<T> object)
    {
        if (m_object == object)
            return *this;
        m_object = WTF::move(object);
        if (auto* object = m_object.get())
            didBind(*object);
        return *this;
    }
    // The assignment above, for Swift, which cannot call operator=.
    // FIXME: Remove set when Swift can call a C++ assignment operator.
    void set(RefPtr<T> object) { *this = WTF::move(object); }
    bool operator==(const T* a) const { return a == m_object; }
    bool operator==(const RefPtr<T>& a) const { return a == m_object; }
    explicit operator bool() const { return m_object; }
    T* get() const LIFETIME_BOUND { return m_object.get(); }
    T* operator->() const { return m_object.get(); }
    T& operator*() const { return *m_object; }
    operator RefPtr<T>() const { return m_object; }
    // Empties the binding point, which Swift must not do: a context's bound vertex array object is never null while the
    // context is live.
    SWIFT_UNSAFE Ref<T> releaseNonNull() { return m_object.releaseNonNull(); }

private:
    void didBind(T& object)
    {
        if constexpr(!target)
            object.didBind();
        else
            object.didBind(target);
    }

    RefPtr<T> m_object;
};

} // namespace WebCore

namespace WTF {

template<typename T, unsigned target>
ALWAYS_INLINE RefPtr<T> protect(const WebCore::WebGLBindingPoint<T, target>& bindingPoint)
{
    return bindingPoint.get();
}

} // namespace WTF

namespace WebCore {

// The object graph lock of a WebGL context: a Lock that also records which thread holds it. Lock::isHeld says that some
// thread holds the lock, and a destructor must tell the thread that holds it, whose chain of destructors it is in, from
// another thread, such as the collector's marker in addMembersToOpaqueRoots, that it must wait for. The record is the
// uid of the holder, written after the lock is taken and cleared before it is released, so a thread reads its own uid
// only while it holds the lock. Only a Locker<WebGLObjectGraphLock>, below, takes it, so no holder goes unrecorded: that
// Locker has no constructor that adopts a lock already taken or that takes none. Swift cannot name it, so it cannot take or
// release the lock.
class SWIFT_UNAVAILABLE_IN_SWIFT WTF_CAPABILITY_LOCK WebGLObjectGraphLock {
    WTF_MAKE_NONCOPYABLE(WebGLObjectGraphLock);
public:
    WebGLObjectGraphLock() = default;

    WTF_IGNORES_THREAD_SAFETY_ANALYSIS void lock() WTF_ACQUIRES_LOCK()
    {
        m_lock.lock();
        m_owner.storeRelaxed(Thread::currentSingleton().uid());
    }

    WTF_IGNORES_THREAD_SAFETY_ANALYSIS void unlock() WTF_RELEASES_LOCK()
    {
        m_owner.storeRelaxed(0);
        m_lock.unlock();
    }

    // True only if the calling thread holds the lock: one load and one compare. The uid of a thread is never 0 and never
    // reused, and a thread clears its own record before it unlocks, so a thread that does not hold the lock never reads
    // its own uid here.
    bool isHeldByCurrentThread() const { return m_owner.loadRelaxed() == Thread::currentSingleton().uid(); }

private:
    Lock m_lock;
    Atomic<uint32_t> m_owner { 0 };
};

} // namespace WebCore

namespace WTF {

// Holds a WebGLObjectGraphLock for its scope, the same as Locker does for a Lock: `Locker locker { objectGraphLock() };`.
// The generic Locker<T> carries no thread safety annotations, so a Locker deduced for this lock would let the analysis
// see no lock held; this specialization is the scoped capability that WTF_REQUIRES_LOCK and WTF_GUARDED_BY check. It
// takes the lock in its one constructor and releases it in its destructor, and has no other: none that adopts a lock
// that is held already or one that takes none (NoLockingNecessary), since the lock records its holder, and none that
// takes a pointer.
template<>
class SWIFT_UNAVAILABLE_IN_SWIFT WTF_CAPABILITY_SCOPED_LOCK Locker<WebCore::WebGLObjectGraphLock> : public AbstractLocker {
public:
    explicit Locker(WebCore::WebGLObjectGraphLock& lock) WTF_ACQUIRES_LOCK(lock)
        : m_lock(lock)
    {
        m_lock.lock();
    }

    ~Locker() WTF_RELEASES_LOCK()
    {
        m_lock.unlock();
    }

    Locker(const Locker&) = delete;
    Locker& operator=(const Locker&) = delete;

private:
    WebCore::WebGLObjectGraphLock& m_lock;
};

} // namespace WTF

namespace WebCore {

using WebGLObjectGraphLocker = WTF::Locker<WebGLObjectGraphLock>;

// States that the caller holds the object graph lock of a WebGL context, for one call into Swift. Only C++ that holds
// an AbstractLocker can make one, and Swift cannot store it or let it outlive the call it was given to. It names the
// lock it proves, so that an object can check that the lock is its own context's. The form without a lock is for an
// object that has no context, which is in no context's graph: it names no lock, so only an object without a context
// accepts it as its own, and it never names a context's lock. The AbstractLocker is a WebGLObjectGraphLocker, that is a
// Locker<WebGLObjectGraphLock>, or the one made in WebGLObject::runDestructor for a thread that holds the lock already.
struct SWIFT_VIEW SWIFT_NONSENDABLE WebGLObjectGraphLockHeld {
    SWIFT_UNAVAILABLE_IN_SWIFT explicit WebGLObjectGraphLockHeld(const AbstractLocker& locker, const WebGLObjectGraphLock& lock)
        : m_locker(locker)
        , m_lock(&lock)
    {
        ASSERT(lock.isHeldByCurrentThread());
    }
    SWIFT_UNAVAILABLE_IN_SWIFT explicit WebGLObjectGraphLockHeld(const AbstractLocker& locker)
        : m_locker(locker)
    {
    }

    const AbstractLocker& locker() const LIFETIME_BOUND { return m_locker; }
    SWIFT_UNAVAILABLE_IN_SWIFT const WebGLObjectGraphLock& lock() const LIFETIME_BOUND
    {
        RELEASE_ASSERT(m_lock);
        return *m_lock;
    }

private:
    const AbstractLocker& m_locker;
    const WebGLObjectGraphLock* m_lock { nullptr };
};

class SWIFT_PRIVATE_FILEID("WebCore/WebGLObject.swift") WebGLObject : public RefCounted<WebGLObject> {
public:
    virtual ~WebGLObject();

    NODELETE WebGLRenderingContextBase* context() const;
    NODELETE GraphicsContextGL* graphicsContextGL() const;

    PlatformGLObject object() const { return m_object; }

    // deleteObject may not always delete the OpenGL resource.  For programs and
    // shaders, deletion is delayed until they are no longer attached.
    // The AbstractLocker argument enforces at compile time that the objectGraphLock
    // is held. This isn't necessary for all object types, but enough of them that
    // it's done for all of them.
    void deleteObject(const AbstractLocker&, GraphicsContextGL*);
    void deleteObject(WEBGL_NOESCAPE_VIEW WebGLObjectGraphLockHeld, GraphicsContextGL*);
    // Begins with checkObjectGraphLock(held). It stays in C++: it calls deleteObjectImpl, which is SWIFT_UNAVAILABLE_IN_SWIFT.
    void deleteObjectBody(WEBGL_NOESCAPE_VIEW WebGLObjectGraphLockHeld, GraphicsContextGL*);

    void onAttached() { ++m_attachmentCount; }
    void onDetached(const AbstractLocker&, GraphicsContextGL*);
    void onDetached(WEBGL_NOESCAPE_VIEW WebGLObjectGraphLockHeld, GraphicsContextGL*);
    // Its Swift definition begins with checkObjectGraphLock(held).
    void onDetachedBody(WEBGL_NOESCAPE_VIEW WebGLObjectGraphLockHeld, GraphicsContextGL*);

    // Crashes unless held names this object's context's object graph lock: script can pass an object of one context
    // to another.
    void checkObjectGraphLock(WEBGL_NOESCAPE_VIEW WebGLObjectGraphLockHeld) const;
    // Crashes unless this object has a context and held names its object graph lock. A member that takes a
    // WebGLObjectGraphLockHeld calls it on each non-null object it stores into its graph, after its own check, so no object of another
    // context, or of a lost one, joins the graph.
    void checkLinkableUnder(WEBGL_NOESCAPE_VIEW WebGLObjectGraphLockHeld) const;

    // This indicates whether the client side issue a delete call already, not
    // whether the OpenGL resource is deleted.
    // object()==0 indicates the OpenGL resource is deleted.
    bool isDeleted() const { return m_deleted; }

    // True if this object belongs to the context.
    NODELETE bool validate(const WebGLRenderingContextBase&) const;
    // True if the other is this object. Swift cannot compare references to foreign reference types.
    // FIXME: Remove isSameObject when Swift can compare references to foreign reference types.
    bool isSameObject(const WebGLObject& other) const { return this == &other; }

    SWIFT_UNAVAILABLE_IN_SWIFT NODELETE WebGLObjectGraphLock& objectGraphLockForContext();

    bool hasActiveInspectorCanvasCallTracer() const;

protected:
    WebGLObject(WebGLRenderingContextBase&, PlatformGLObject);
    // The WebGLObjectGraphLockHeld for the caller's locker, naming this object's context's lock, or none if it has no context.
    SWIFT_UNAVAILABLE_IN_SWIFT WebGLObjectGraphLockHeld lockHeld(const AbstractLocker&) const;
    WebGLObject() = default;

    // Deletes the object under the context's object graph lock: takes it, unless the calling thread holds it already,
    // as in a chain of destructors that began under it. When another thread holds it, waits for that thread.
    void runDestructor();

    // deleteObjectImpl should be only called once to delete the OpenGL resource.
    SWIFT_UNAVAILABLE_IN_SWIFT virtual void deleteObjectImpl(WEBGL_NOESCAPE_VIEW WebGLObjectGraphLockHeld, GraphicsContextGL*, PlatformGLObject) = 0;

    WeakPtr<WebGLRenderingContextBase> m_context;
private:
    PlatformGLObject m_object { 0 };
    unsigned m_attachmentCount { 0 };
    bool m_deleted { false };
};

template<typename T>
PlatformGLObject objectOrZero(const T& object)
{
    return object ? object->object() : 0;
}

NODELETE WebCoreOpaqueRoot root(WebGLObject*);

} // namespace WebCore

#endif
