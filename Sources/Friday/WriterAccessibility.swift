import AppKit
import ApplicationServices

extension AXUIElement {
    func read<T>(_ name: String, as: T.Type = T.self) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, name as CFString, &value) == .success else { return nil }
        return value as? T
    }

    var parent: AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, kAXParentAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    var secure: Bool {
        [kAXSubroleAttribute, kAXRoleAttribute].contains { read($0, as: String.self)?.contains("Secure") == true }
    }

    var textInput: Bool {
        ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"].contains(read(kAXRoleAttribute, as: String.self) ?? "")
            || (valueSettable && selection != nil)
    }

    var valueSettable: Bool {
        var settable = DarwinBoolean(false)
        AXUIElementIsAttributeSettable(self, kAXValueAttribute as CFString, &settable)
        return settable.boolValue
    }

    var selection: NSRange? {
        var range = CFRange()
        guard let v: AXValue = read(kAXSelectedTextRangeAttribute), AXValueGetValue(v, .cfRange, &range),
              range.location >= 0, range.length >= 0 else { return nil }
        return NSRange(location: range.location, length: range.length)
    }

    func select(_ r: NSRange) {
        var range = CFRange(location: r.location, length: r.length)
        if let v = AXValueCreate(.cfRange, &range) {
            AXUIElementSetAttributeValue(self, kAXSelectedTextRangeAttribute as CFString, v)
        }
    }

    var frame: CGRect {
        var rect = CGRect.zero
        if let point: AXValue = read(kAXPositionAttribute) { AXValueGetValue(point, .cgPoint, &rect.origin) }
        if let size: AXValue = read(kAXSizeAttribute) { AXValueGetValue(size, .cgSize, &rect.size) }
        rect.origin.y = (NSScreen.screens.first?.frame.maxY ?? 0) - rect.maxY
        return rect
    }

    var anchor: CGRect {
        var rect = CGRect.zero
        var out: CFTypeRef?
        if !secure, let range: AXValue = read(kAXSelectedTextRangeAttribute),
           AXUIElementCopyParameterizedAttributeValue(self, kAXBoundsForRangeParameterizedAttribute as CFString, range, &out) == .success,
           let out, CFGetTypeID(out) == AXValueGetTypeID() {
            _ = AXValueGetValue(out as! AXValue, .cgRect, &rect)
        }
        guard rect.height > 0 else { return frame }
        rect.origin.y = (NSScreen.screens.first?.frame.maxY ?? 0) - rect.maxY
        return rect
    }
}

struct Clipboard {
    let items: [NSPasteboardItem]
    init() {
        items = (NSPasteboard.general.pasteboardItems ?? []).map { original in
            let copy = NSPasteboardItem()
            for type in original.types {
                if let data = original.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
    }
    func restore() {
        NSPasteboard.general.clearContents()
        if !items.isEmpty { NSPasteboard.general.writeObjects(items) }
    }
    static func put(_ text: String) -> Int {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        return NSPasteboard.general.changeCount
    }
}
