import ApplicationServices
import Foundation

/// Probe the owning application, so a visible glass panel cannot be mistaken
/// for the toolbar underneath it. Coordinates here are WindowServer points.
enum ToolbarTargets {
    private static let queue = DispatchQueue(label: "app.trafficlightsplus.glass.toolbar", qos: .utility)

    static func read(pid: pid_t, window: AXUIElement, strip: CGRect, completion: @escaping ([CGRect]?) -> Void) {
        queue.async {
            let result = scan(pid: pid, window: window, strip: strip)
            DispatchQueue.main.async { completion(result) }
        }
    }

    // An empty list means a known toolbar with free space. nil means the
    // application did not expose enough information for precise avoidance.
    static func scan(pid: pid_t, window: AXUIElement, strip: CGRect) -> [CGRect]? {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.06)
        let deadline = ProcessInfo.processInfo.systemUptime + 0.12
        var targets: [CGRect] = []
        var sawToolbar = false
        var x = strip.minX + 1
        while x < strip.maxX && ProcessInfo.processInfo.systemUptime < deadline {
            var hit: AXUIElement?
            guard AXUIElementCopyElementAtPosition(application, Float(x), Float(strip.midY), &hit) == .success,
                  var item = hit else { break }
            x += 8
            // A toolbar item's image or label can be returned instead of
            // its actionable parent. Never inspect content outside this window.
            for _ in 0..<4 {
                guard ProcessInfo.processInfo.systemUptime < deadline else { break }
                AXUIElementSetMessagingTimeout(item, 0.06)
                guard let role: String = attribute(kAXRoleAttribute, of: item),
                      role != kAXWindowRole, role != kAXApplicationRole else { break }
                if role == kAXToolbarRole {
                    if let owner: AXUIElement = attribute(kAXWindowAttribute, of: item), CFEqual(owner, window) {
                        sawToolbar = true
                    }
                    break
                }
                if isControl(item, role: role), let frame = bounds(of: item),
                   frame.minX >= strip.minX - 1, frame.intersects(strip),
                   let owner: AXUIElement = attribute(kAXWindowAttribute, of: item), CFEqual(owner, window) {
                    targets.append(frame)
                    x = max(x, frame.maxX + 1)
                    break
                }
                guard let parent: AXUIElement = attribute(kAXParentAttribute, of: item) else { break }
                item = parent
            }
        }
        return !targets.isEmpty || (sawToolbar && x >= strip.maxX) ? targets : nil
    }

    private static func isControl(_ element: AXUIElement, role: String) -> Bool {
        switch role {
        case kAXButtonRole, kAXCheckBoxRole, kAXRadioButtonRole, kAXPopUpButtonRole,
             kAXMenuButtonRole, kAXTextFieldRole, kAXComboBoxRole, kAXSliderRole:
            return true
        default:
            var actions: CFArray?
            return AXUIElementCopyActionNames(element, &actions) == .success
                && (actions as? [String])?.contains(kAXPressAction) == true
        }
    }

    private static func bounds(of element: AXUIElement) -> CGRect? {
        guard let position: AXValue = attribute(kAXPositionAttribute, of: element),
              let size: AXValue = attribute(kAXSizeAttribute, of: element) else { return nil }
        var frame = CGRect.zero
        guard AXValueGetValue(position, .cgPoint, &frame.origin),
              AXValueGetValue(size, .cgSize, &frame.size), !frame.isEmpty else { return nil }
        return frame
    }

    private static func attribute<T>(_ name: String, of element: AXUIElement) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? T
    }
}
