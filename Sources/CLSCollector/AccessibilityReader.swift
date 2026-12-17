import ApplicationServices
import Foundation

final class AccessibilityReader {
    struct Limits {
        var maximumDepth = 16
        var maximumNodes = 5_000
        var maximumChildrenPerNode = 1_000
    }

    private let limits: Limits
    private(set) var lastNodeCount = 0

    init(limits: Limits = Limits()) {
        self.limits = limits
    }

    func snapshot(application: AXUIElement) -> AccessibilityNode {
        lastNodeCount = 0
        return read(element: application, depth: 0)
    }

    func dump(_ node: AccessibilityNode) -> String {
        var lines: [String] = []

        func visit(_ node: AccessibilityNode, depth: Int) {
            let indent = String(repeating: "  ", count: depth)
            let text = node.texts
                .map { $0.replacingOccurrences(of: "\n", with: "\\n") }
                .joined(separator: " | ")
            lines.append("\(indent)\(node.role)\(text.isEmpty ? "" : " — \(text)")")
            node.children.forEach { visit($0, depth: depth + 1) }
        }

        visit(node, depth: 0)
        return lines.joined(separator: "\n")
    }

    private func read(element: AXUIElement, depth: Int) -> AccessibilityNode {
        guard depth <= limits.maximumDepth, lastNodeCount < limits.maximumNodes else {
            return AccessibilityNode(role: "AXTraversalLimit", texts: [], children: [])
        }
        lastNodeCount += 1

        let role = stringAttribute(kAXRoleAttribute, of: element) ?? "AXUnknown"
        let texts = textAttributes(of: element)
        let children = elementArrayAttribute(kAXChildrenAttribute, of: element)
            .prefix(limits.maximumChildrenPerNode)
            .map { read(element: $0, depth: depth + 1) }

        return AccessibilityNode(role: role, texts: texts, children: children)
    }

    private func textAttributes(of element: AXUIElement) -> [String] {
        let names = [
            kAXTitleAttribute,
            kAXValueAttribute,
            kAXDescriptionAttribute,
            kAXHelpAttribute
        ]
        var result: [String] = []
        var seen = Set<String>()

        for name in names {
            guard let value = copyAttribute(name, of: element) else { continue }
            let strings: [String]
            if let string = value as? String {
                strings = [string]
            } else if let array = value as? [String] {
                strings = array
            } else if CFGetTypeID(value) == AXUIElementGetTypeID() {
                strings = []
            } else {
                strings = []
            }

            for string in strings {
                let normalized = TextNormalizer.normalize(string)
                guard !normalized.isEmpty, seen.insert(normalized).inserted else {
                    continue
                }
                result.append(normalized)
            }
        }
        return result
    }

    private func stringAttribute(
        _ attribute: String,
        of element: AXUIElement
    ) -> String? {
        copyAttribute(attribute, of: element) as? String
    }

    private func elementArrayAttribute(
        _ attribute: String,
        of element: AXUIElement
    ) -> [AXUIElement] {
        copyAttribute(attribute, of: element) as? [AXUIElement] ?? []
    }

    private func copyAttribute(
        _ attribute: String,
        of element: AXUIElement
    ) -> CFTypeRef? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(
            element,
            attribute as CFString,
            &value
        )
        guard error == .success else { return nil }
        return value
    }
}
