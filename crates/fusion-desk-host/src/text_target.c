#include <ApplicationServices/ApplicationServices.h>
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <time.h>

// Only roles, booleans, geometry and element references cross the AX boundary.
// Never copy AXValue, selected text, names, labels or application/window titles.
enum { MISS = 0, PLAIN = 1, PRIVATE = 2 };
typedef struct { float x, y, width, height; } FusionTextRect;

static CFTypeRef attribute(AXUIElementRef e, CFStringRef key) {
    CFTypeRef value = NULL;
    if (AXUIElementCopyAttributeValue(e, key, &value) != kAXErrorSuccess) return NULL;
    return value;
}

static AXUIElementRef related(AXUIElementRef e, CFStringRef key) {
    CFTypeRef item = attribute(e, key);
    if (!item) return NULL;
    if (CFGetTypeID(item) != AXUIElementGetTypeID()) {
        CFRelease(item);
        return NULL;
    }
    AXUIElementSetMessagingTimeout((AXUIElementRef)item, 0.035f);
    return (AXUIElementRef)item;
}

static bool field_role(CFTypeRef role) {
    return CFEqual(role, kAXTextFieldRole) || CFEqual(role, kAXTextAreaRole)
        || CFEqual(role, kAXComboBoxRole) || CFEqual(role, kAXSecureTextFieldSubrole);
}

static bool enabled(AXUIElementRef e) {
    CFTypeRef value = NULL;
    AXError status = AXUIElementCopyAttributeValue(e, kAXEnabledAttribute, &value);
    if (status != kAXErrorSuccess) return status == kAXErrorAttributeUnsupported;
    if (!value) return false;
    bool active = CFEqual(value, kCFBooleanTrue);
    CFRelease(value);
    return active;
}

static bool writable(AXUIElementRef e) {
    if (!enabled(e)) return false;
    CFTypeRef editable = attribute(e, kAXIsEditableAttribute);
    if (editable) {
        bool yes = CFEqual(editable, kCFBooleanTrue);
        CFRelease(editable);
        return yes;
    }
    // WebKit marks AXSelectedText settable even for readonly HTML inputs
    // and textareas. Only ask whether AXValue is writable, never read it.
    Boolean settable = false;
    return AXUIElementIsAttributeSettable(e, kAXValueAttribute, &settable) == kAXErrorSuccess && settable;
}

static uint8_t privacy(AXUIElementRef e, CFTypeRef role) {
    if (CFEqual(role, kAXSecureTextFieldSubrole)) return PRIVATE;
    CFTypeRef subrole = NULL;
    AXError status = AXUIElementCopyAttributeValue(e, kAXSubroleAttribute, &subrole);
    if (status == kAXErrorSuccess && subrole) {
        bool secure = CFEqual(subrole, kAXSecureTextFieldSubrole);
        CFRelease(subrole);
        if (secure) return PRIVATE;
    } else if (status != kAXErrorAttributeUnsupported && status != kAXErrorNoValue) {
        return PRIVATE;
    }
    CFTypeRef protected = NULL;
    status = AXUIElementCopyAttributeValue(e, CFSTR("AXProtectedContent"), &protected);
    if (status == kAXErrorSuccess && protected) {
        bool plain = CFEqual(protected, kCFBooleanFalse);
        CFRelease(protected);
        return plain ? PLAIN : PRIVATE;
    }
    return status == kAXErrorAttributeUnsupported || status == kAXErrorNoValue ? PLAIN : PRIVATE;
}

static bool geometry(AXUIElementRef e, CFStringRef key, AXValueType type, void *out) {
    CFTypeRef value = attribute(e, key);
    if (!value) return false;
    bool ok = CFGetTypeID(value) == AXValueGetTypeID() && AXValueGetValue((AXValueRef)value, type, out);
    CFRelease(value);
    return ok;
}

static bool bounds(AXUIElementRef e, CGRect *rect) {
    return geometry(e, kAXPositionAttribute, kAXValueTypeCGPoint, &rect->origin)
        && geometry(e, kAXSizeAttribute, kAXValueTypeCGSize, &rect->size)
        && isfinite(rect->origin.x) && isfinite(rect->origin.y)
        && isfinite(rect->size.width) && isfinite(rect->size.height)
        && rect->size.width > 2 && rect->size.height > 2;
}

static bool search(AXUIElementRef e) {
    CFTypeRef subrole = attribute(e, kAXSubroleAttribute);
    if (!subrole) return false;
    bool result = CFEqual(subrole, kAXSearchFieldSubrole);
    CFRelease(subrole);
    return result;
}

static bool text_bounds(AXUIElementRef e, CFTypeRef role, CGRect *rect) {
    if (!bounds(e, rect)) return false;
    if (search(e)) {
        *rect = CGRectInset(*rect, rect->size.height, 1);
    } else if (CFEqual(role, kAXComboBoxRole)) {
        rect->size.width -= rect->size.height;
    }
    return rect->size.width > 2 && rect->size.height > 2;
}

// AppKit can return the window for an NSSearchField. Check only the text
// portion of its immediate children, excluding clear and search buttons.
static uint8_t search_at(AXUIElementRef window, CGPoint p, AXUIElementRef expected) {
    CFArrayRef children = NULL;
    if (AXUIElementCopyAttributeValues(window, kAXChildrenAttribute, 0, 24, &children) != kAXErrorSuccess
        || !children) return MISS;
    uint8_t hit = MISS;
    for (CFIndex i = 0; i < CFArrayGetCount(children) && !hit; ++i) {
        AXUIElementRef child = (AXUIElementRef)CFArrayGetValueAtIndex(children, i);
        if (CFGetTypeID(child) != AXUIElementGetTypeID() || (expected && !CFEqual(child, expected))) continue;
        AXUIElementSetMessagingTimeout(child, 0.025f);
        CGRect rect;
        if (search(child) && bounds(child, &rect) && rect.size.width > 2 * rect.size.height
            && CGRectContainsPoint(CGRectInset(rect, rect.size.height, 1), p) && writable(child)) {
            hit = privacy(child, kAXTextFieldRole);
        }
    }
    CFRelease(children);
    return hit;
}

static uint8_t hit_test(AXUIElementRef system, CGPoint p, AXUIElementRef expected) {
    AXUIElementRef e = NULL;
    if (AXUIElementCopyElementAtPosition(system, p.x, p.y, &e) != kAXErrorSuccess || !e) return MISS;
    uint8_t kind = MISS;
    for (int depth = 0; depth < 6; ++depth) {
        AXUIElementSetMessagingTimeout(e, 0.035f);
        CFTypeRef role = attribute(e, kAXRoleAttribute);
        if (!role) break;
        bool field = field_role(role);
        bool window = depth == 0 && CFEqual(role, kAXWindowRole);
        bool child = CFEqual(role, kAXStaticTextRole) || CFEqual(role, kAXGroupRole);
        if (field && (!expected || CFEqual(expected, e)) && writable(e)) {
            CGRect rect;
            bool accessory = !expected && (CFEqual(role, kAXComboBoxRole) || search(e));
            if (!accessory || (text_bounds(e, role, &rect) && CGRectContainsPoint(rect, p))) {
                kind = expected ? PLAIN : privacy(e, role);
            }
        }
        CFRelease(role);
        if (window) kind = search_at(e, p, expected);
        if (!child) break; // Never climb past a button, link or other action.
        // Some multi-line web editors wrap each line in nested groups.
        AXUIElementRef next = depth == 0 ? related(e, CFSTR("AXEditableAncestor")) : NULL;
        if (next && CFEqual(e, next)) {
            CFRelease(next);
            next = NULL;
        }
        if (!next) next = related(e, kAXParentAttribute);
        if (!next) break;
        CFRelease(e);
        e = next;
    }
    CFRelease(e);
    return kind;
}

uint8_t fusion_text_kind_at(float x, float y) {
    if (!AXIsProcessTrusted()) return MISS;
    AXUIElementRef system = AXUIElementCreateSystemWide();
    if (!system) return MISS;
    uint8_t kind = hit_test(system, CGPointMake(x, y), NULL);
    CFRelease(system);
    return kind;
}

// After a navigation key, a point from the previous tap is no longer a
// reliable indicator of privacy. Never use this result to open a keyboard.
uint8_t fusion_focused_text_kind(FusionTextRect *out) {
    if (!out || !AXIsProcessTrusted()) return MISS;
    AXUIElementRef system = AXUIElementCreateSystemWide();
    if (!system) return MISS;
    AXUIElementRef e = related(system, kAXFocusedUIElementAttribute);
    CFTypeRef role = e ? attribute(e, kAXRoleAttribute) : NULL;
    uint8_t kind = MISS;
    CGRect rect;
    if (role && field_role(role) && writable(e) && text_bounds(e, role, &rect)) {
        CGPoint center = CGPointMake(CGRectGetMidX(rect), CGRectGetMidY(rect));
        if (hit_test(system, center, e)) {
            *out = (FusionTextRect){ rect.origin.x, rect.origin.y, rect.size.width, rect.size.height };
            kind = privacy(e, role);
        }
    }
    if (role) CFRelease(role);
    if (e) CFRelease(e);
    CFRelease(system);
    return kind;
}

typedef struct {
    AXUIElementRef system;
    CGRect window;
    FusionTextRect *out;
    size_t count, capacity;
    unsigned remaining;
    uint64_t deadline;
} Scan;

static bool exhausted(const Scan *s) {
    return !s->remaining || s->count >= s->capacity
        || clock_gettime_nsec_np(CLOCK_UPTIME_RAW) >= s->deadline;
}

static void add_field(Scan *s, AXUIElementRef e, CFTypeRef role) {
    CGRect rect;
    if (!text_bounds(e, role, &rect)) return;
    rect = CGRectIntersection(rect, s->window);
    if (CGRectIsEmpty(rect)) return;
    FusionTextRect field = { rect.origin.x, rect.origin.y, rect.size.width, rect.size.height };
    for (size_t i = 0; i < s->count; ++i) {
        FusionTextRect old = s->out[i];
        if (old.x == field.x && old.y == field.y && old.width == field.width && old.height == field.height) return;
    }
    // A partially covered control must not be treated as a giant input
    // target. Sample the center and two opposite interior points.
    const CGFloat samples[] = { .5, .12, .88 };
    for (size_t i = 0; i < 3; ++i) {
        CGPoint p = CGPointMake(rect.origin.x + rect.size.width * samples[i],
                                rect.origin.y + rect.size.height * samples[i]);
        if (exhausted(s) || !hit_test(s->system, p, e)) return;
    }
    s->out[s->count++] = field;
}

static CFArrayRef last_children(AXUIElementRef e, CFStringRef key) {
    CFIndex count = 0;
    if (AXUIElementGetAttributeValueCount(e, key, &count) != kAXErrorSuccess || count <= 0) return NULL;
    CFIndex start = count > 40 ? count - 40 : 0;
    CFArrayRef children = NULL;
    if (AXUIElementCopyAttributeValues(e, key, start, count - start, &children) != kAXErrorSuccess) return NULL;
    return children;
}

static void visit(Scan *s, AXUIElementRef e, int depth) {
    if (depth > 16 || exhausted(s)) return;
    --s->remaining;
    AXUIElementSetMessagingTimeout(e, 0.025f);
    CFTypeRef role = attribute(e, kAXRoleAttribute);
    if (!role) return;
    bool field = field_role(role);
    bool leaf = CFEqual(role, kAXStaticTextRole) || CFEqual(role, kAXButtonRole)
        || CFEqual(role, kAXImageRole) || CFEqual(role, CFSTR("AXLink"))
        || CFEqual(role, kAXScrollBarRole) || CFEqual(role, kAXMenuRole);
    if (field) add_field(s, e, role);
    CFRelease(role);
    if (field || leaf || exhausted(s)) return;
    CFArrayRef children = last_children(e, kAXVisibleChildrenAttribute);
    if (!children && !exhausted(s)) children = last_children(e, kAXChildrenAttribute);
    if (!children) return;
    // Prefer the bottom of a conversation over old scrollback.
    for (CFIndex i = CFArrayGetCount(children); i > 0 && !exhausted(s); --i) {
        AXUIElementRef child = (AXUIElementRef)CFArrayGetValueAtIndex(children, i - 1);
        if (CFGetTypeID(child) == AXUIElementGetTypeID()) visit(s, child, depth + 1);
    }
    CFRelease(children);
}

size_t fusion_text_areas(FusionTextRect *out, size_t capacity) {
    if (!capacity || !out || !AXIsProcessTrusted()) return 0;
    AXUIElementRef system = AXUIElementCreateSystemWide();
    if (!system) return 0;
    Scan s = { .system = system, .out = out, .capacity = capacity, .remaining = 160,
        .deadline = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + 55000000 };
    AXUIElementRef app = related(system, kAXFocusedApplicationAttribute);
    AXUIElementRef window = app ? related(app, kAXFocusedWindowAttribute) : NULL;
    if (window && bounds(window, &s.window)) {
        AXUIElementRef focused = related(app, kAXFocusedUIElementAttribute);
        if (focused) {
            CFTypeRef role = attribute(focused, kAXRoleAttribute);
            if (role && field_role(role)) add_field(&s, focused, role);
            if (role) CFRelease(role);
            CFRelease(focused);
        }
        visit(&s, window, 0);
    }
    if (window) CFRelease(window);
    if (app) CFRelease(app);
    CFRelease(system);
    return s.count;
}
