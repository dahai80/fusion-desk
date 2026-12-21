#include <ApplicationServices/ApplicationServices.h>
#include <stdbool.h>

// Ask about the topmost control at the actual click point. Do not inspect
// the text, selection, window title or any other part of the desktop.
static bool writable(AXUIElementRef element) {
    CFTypeRef enabled = NULL;
    AXError status = AXUIElementCopyAttributeValue(element, kAXEnabledAttribute, &enabled);
    // NSTextView omits AXEnabled. It still distinguishes read-only and
    // editable views through AXValue's settable flag.
    if (status == kAXErrorSuccess) {
        bool active = CFEqual(enabled, kCFBooleanTrue);
        CFRelease(enabled);
        if (!active) return false;
    } else if (status != kAXErrorAttributeUnsupported) {
        return false;
    }
    Boolean settable = false;
    return AXUIElementIsAttributeSettable(element, kAXValueAttribute, &settable) == kAXErrorSuccess
        && settable;
}

static bool geometry(AXUIElementRef element, CFStringRef name, AXValueType type, void *out) {
    CFTypeRef value = NULL;
    if (AXUIElementCopyAttributeValue(element, name, &value) != kAXErrorSuccess) return false;
    bool ok = CFGetTypeID(value) == AXValueGetTypeID() && AXValueGetValue((AXValueRef)value, type, out);
    CFRelease(value);
    return ok;
}

// AppKit can report the containing window for an NSSearchField. Limit
// fallback to immediate children and the text area between its two icons.
static bool search_field(AXUIElementRef window, float x, float y) {
    CFArrayRef children = NULL;
    if (AXUIElementCopyAttributeValues(window, kAXChildrenAttribute, 0, 24, &children) != kAXErrorSuccess)
        return false;
    bool hit = false;
    for (CFIndex i = 0; i < CFArrayGetCount(children) && !hit; i++) {
        AXUIElementRef child = (AXUIElementRef)CFArrayGetValueAtIndex(children, i);
        if (CFGetTypeID(child) != AXUIElementGetTypeID()) continue;
        AXUIElementSetMessagingTimeout(child, 0.08f);
        CFTypeRef subrole = NULL;
        if (AXUIElementCopyAttributeValue(child, kAXSubroleAttribute, &subrole) != kAXErrorSuccess) continue;
        bool search = CFEqual(subrole, kAXSearchFieldSubrole);
        CFRelease(subrole);
        if (!search) continue;
        CGRect rect;
        if (geometry(child, kAXPositionAttribute, kAXValueTypeCGPoint, &rect.origin)
            && geometry(child, kAXSizeAttribute, kAXValueTypeCGSize, &rect.size)
            && rect.size.width > 2 * rect.size.height
            && CGRectContainsPoint(CGRectInset(rect, rect.size.height, 1), CGPointMake(x, y))) {
            hit = writable(child);
        }
    }
    CFRelease(children);
    return hit;
}

bool fusion_editable_at(float x, float y) {
    if (!AXIsProcessTrusted()) return false;
    AXUIElementRef system = AXUIElementCreateSystemWide();
    if (!system) return false;
    AXUIElementRef element = NULL;
    AXError status = AXUIElementCopyElementAtPosition(system, x, y, &element);
    CFRelease(system);
    if (status != kAXErrorSuccess || !element) return false;

    bool editable = false;
    // A field's text or placeholder can itself be the hit. Never climb past
    // a button (e.g. the clear or reveal button inside a search field).
    for (int depth = 0; depth < 3; depth++) {
        AXUIElementSetMessagingTimeout(element, 0.08f);
        CFTypeRef role = NULL;
        if (AXUIElementCopyAttributeValue(element, kAXRoleAttribute, &role) != kAXErrorSuccess) break;
        bool field = CFEqual(role, kAXTextFieldRole) || CFEqual(role, kAXTextAreaRole)
            || CFEqual(role, kAXComboBoxRole);
        bool child = CFEqual(role, kAXStaticTextRole) || CFEqual(role, kAXGroupRole);
        bool window = depth == 0 && CFEqual(role, kAXWindowRole);
        CFRelease(role);
        if (window) {
            editable = search_field(element, x, y);
            break;
        }
        if (field) {
            editable = writable(element);
            break;
        }
        if (!child) break;
        CFTypeRef parent = NULL;
        if (AXUIElementCopyAttributeValue(element, kAXParentAttribute, &parent) != kAXErrorSuccess) break;
        CFRelease(element);
        if (CFGetTypeID(parent) != AXUIElementGetTypeID()) {
            CFRelease(parent);
            return false;
        }
        element = (AXUIElementRef)parent;
    }
    CFRelease(element);
    return editable;
}
