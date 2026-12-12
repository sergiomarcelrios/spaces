// Ported from jurplel/InstantSpaceSwitcher (MIT, Copyright (c) 2026 jurplel) — see LICENSE.
// Only the gesture-posting path (iss_post_modern_dock_swipe / iss_post_dock_swipe / iss_perform_switch_gesture).
#include "include/DockSwipe.h"
#include "event_serialize.h"
#include <ApplicationServices/ApplicationServices.h>
#include <mach/mach_time.h>

static const CGEventField kCGSEventTypeField = (CGEventField)55;
static const CGEventField kCGEventGestureHIDType = (CGEventField)110;
static const CGEventField kCGEventGestureSwipeMotion = (CGEventField)123;
static const CGEventField kCGEventGestureSwipeProgress = (CGEventField)124;
static const CGEventField kCGEventGestureSwipePositionX = (CGEventField)125;
static const CGEventField kCGEventGestureSwipeVelocityX = (CGEventField)129;
static const CGEventField kCGEventGestureSwipeVelocityY = (CGEventField)130;
static const CGEventField kCGEventGesturePhase = (CGEventField)132;
static const CGEventField kCGEventGesturePhaseAlias = (CGEventField)134;
static const CGEventField kCGEventGestureZoomDeltaY = (CGEventField)138;
static const CGEventField kCGEventSourceUnixProcessIDAlias = (CGEventField)169;
static const uint32_t kIOHIDEventTypeDockSwipe = 23;
enum { kCGSEventGesture = 29, kCGSEventDockControl = 30 };
enum { kPhaseBegan = 1, kPhaseChanged = 2, kPhaseEnded = 4 };
static const int kCGGestureMotionHorizontal = 1;
static const double kModernFlingVelocity = 9999.0;

bool dockswipe_modern(void) { return iss_requires_event_augmentation(); }

// On macOS 27 right is negative, and the Dock reads the posted sign through the natural scrolling preference.
static double modern_sign(bool right) {
    Boolean valid = false;
    Boolean natural = CFPreferencesGetAppBooleanValue(CFSTR("com.apple.swipescrolldirection"), kCFPreferencesAnyApplication, &valid);
    int ns = (!valid || natural) ? 1 : 0;
    const double sign = right ? -1.0 : 1.0;
    return ns ? sign : -sign;
}

static bool post_modern(int phase, bool right) {
    const double sign = modern_sign(right);
    CGEventRef ev = CGEventCreate(NULL);
    if (!ev) return false;
    CGEventSetIntegerValueField(ev, kCGSEventTypeField, kCGSEventDockControl);
    CGEventSetIntegerValueField(ev, kCGEventGestureHIDType, kIOHIDEventTypeDockSwipe);
    CGEventSetIntegerValueField(ev, kCGEventGesturePhase, phase);
    CGEventSetIntegerValueField(ev, kCGEventGestureSwipeMotion, kCGGestureMotionHorizontal);
    CGEventSetDoubleValueField(ev, kCGEventGestureSwipeProgress, sign * 0.000016);
    CGEventSetIntegerValueField(ev, kCGEventGesturePhaseAlias, phase);
    CGEventSetDoubleValueField(ev, kCGEventGestureZoomDeltaY, 3.0);
    CGEventSetDoubleValueField(ev, kCGEventSourceUnixProcessIDAlias, (double)mach_absolute_time());
    CGEventSetDoubleValueField(ev, kCGEventGestureSwipePositionX, 0.1);
    if (phase == kPhaseEnded) CGEventSetDoubleValueField(ev, kCGEventGestureSwipeVelocityX, sign * kModernFlingVelocity);
    CGEventRef augmented = iss_augment_dock_swipe_event(ev);
    CFRelease(ev);
    if (!augmented) return false;
    CGEventRef companion = CGEventCreate(NULL);   // the Dock ignores DockControl without a companion gesture event
    if (!companion) { CFRelease(augmented); return false; }
    CGEventSetIntegerValueField(companion, kCGSEventTypeField, kCGSEventGesture);
    CGEventPost(kCGSessionEventTap, augmented);
    CGEventPost(kCGSessionEventTap, companion);
    CFRelease(augmented); CFRelease(companion);
    return true;
}

static bool post_legacy(int phase, bool right, double velocity) {
    const double progress = right ? 0.000016 : -0.000016;
    const double vel = right ? velocity : -velocity;
    CGEventRef ev = CGEventCreate(NULL);
    if (!ev) return false;
    CGEventSetIntegerValueField(ev, kCGSEventTypeField, kCGSEventDockControl);
    CGEventSetIntegerValueField(ev, kCGEventGestureHIDType, kIOHIDEventTypeDockSwipe);
    CGEventSetIntegerValueField(ev, kCGEventGesturePhase, phase);
    CGEventSetDoubleValueField(ev, kCGEventGestureSwipeProgress, progress);
    CGEventSetIntegerValueField(ev, kCGEventGestureSwipeMotion, kCGGestureMotionHorizontal);
    CGEventSetDoubleValueField(ev, kCGEventGestureSwipeVelocityX, vel);
    CGEventSetDoubleValueField(ev, kCGEventGestureSwipeVelocityY, vel);
    CGEventPost(kCGSessionEventTap, ev);
    CFRelease(ev);
    return true;
}

static bool post(int phase, bool right, double velocity) {
    return dockswipe_modern() ? post_modern(phase, right) : post_legacy(phase, right, velocity);
}

bool dockswipe_switch(bool right, double velocity) {
    // Three phases — with only two, Mission Control misbehaves afterwards.
    return post(kPhaseBegan, right, velocity) && post(kPhaseChanged, right, velocity) && post(kPhaseEnded, right, velocity);
}
