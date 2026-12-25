import AppKit

/// Drawing for the menu bar item. Images are drawn with a handler so the ring
/// track follows the menu bar's light or dark appearance each time it's drawn.
enum MenuBarIcon {}

// MARK: - Style options (previewed with `--render-menubar-options`)

enum MenuBarStyle: String, CaseIterable {
    case ringPercent      // A: coloured ring + "79%"
    case numberInRing     // B: number inside the ring
    case pill             // C: coloured pill with the number
    case barPercent       // D: battery-style bar + "79%"
    case dotPercent       // E: status dot + "79%"
    case dualRing         // F: CPU ring + RAM ring, no text

    var label: String {
        switch self {
        case .ringPercent: return "A  Ring + %"
        case .numberInRing: return "B  Number in ring"
        case .pill: return "C  Coloured pill"
        case .barPercent: return "D  Bar + %"
        case .dotPercent: return "E  Dot + %"
        case .dualRing: return "F  CPU + RAM rings"
        }
    }
}

/// Green / yellow / red status.
enum StatusLevel {
    case normal, warning, critical
    var color: NSColor {
        switch self {
        case .normal: return .systemGreen
        case .warning: return .systemYellow
        case .critical: return .systemRed
        }
    }

    var name: String {
        switch self {
        case .normal: return "normal"
        case .warning: return "warning"
        case .critical: return "critical"
        }
    }

    static func forCPU(_ pct: Double) -> StatusLevel {
        pct >= 85 ? .critical : pct >= 60 ? .warning : .normal
    }
}

extension MenuBarIcon {
    /// The whole menu bar item as one image (graphic and number together).
    /// - Parameter tint: a fixed colour for the graphic instead of the status colour.
    static func image(style: MenuBarStyle, percent: Double, level: StatusLevel,
                      cpuPercent: Double = 0, cpuLevel: StatusLevel = .normal,
                      tint: NSColor? = nil) -> NSImage {
        let text = "\(Int(percent.rounded()))%"
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold)
        let textW = ceil((text as NSString).size(withAttributes: [.font: font]).width)
        let h: CGFloat = 18
        let width: CGFloat
        switch style {
        case .ringPercent, .dotPercent: width = (style == .dotPercent ? 10 : 16) + 4 + textW
        case .numberInRing: width = 20
        case .pill: width = textW + 14
        case .barPercent: width = 22 + 5 + textW
        case .dualRing: width = 16 + 4 + 16
        }
        let p = CGFloat(min(1, max(0, percent / 100)))
        let img = NSImage(size: NSSize(width: width, height: h), flipped: false) { rect in
            func drawText(_ s: String, x: CGFloat, color: NSColor = .labelColor, f fontOverride: NSFont? = nil) {
                let f = fontOverride ?? font
                let size = (s as NSString).size(withAttributes: [.font: f])
                (s as NSString).draw(at: NSPoint(x: x, y: (rect.height - size.height) / 2 + 0.5),
                                     withAttributes: [.font: f, .foregroundColor: color])
            }
            func ring(in r: NSRect, fraction: CGFloat, color: NSColor, lineWidth: CGFloat) {
                let rr = r.insetBy(dx: lineWidth / 2 + 0.5, dy: lineWidth / 2 + 0.5)
                let track = NSBezierPath(ovalIn: rr); track.lineWidth = lineWidth
                NSColor.labelColor.withAlphaComponent(0.22).setStroke(); track.stroke()
                guard fraction > 0 else { return }
                let arc = NSBezierPath()
                arc.appendArc(withCenter: NSPoint(x: r.midX, y: r.midY), radius: rr.width / 2,
                              startAngle: 90, endAngle: 90 - 360 * fraction, clockwise: true)
                arc.lineWidth = lineWidth; arc.lineCapStyle = .round
                color.setStroke(); arc.stroke()
            }
            let midY = rect.midY
            switch style {
            case .ringPercent:
                ring(in: NSRect(x: 0, y: midY - 8, width: 16, height: 16), fraction: p,
                     color: tint ?? level.color, lineWidth: 2.8)
                drawText(text, x: 20)
            case .numberInRing:
                ring(in: NSRect(x: 0, y: midY - 10, width: 20, height: 20), fraction: p, color: level.color, lineWidth: 2.2)
                let f = NSFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .bold)
                let s = "\(Int(percent.rounded()))"
                let w = (s as NSString).size(withAttributes: [.font: f]).width
                drawText(s, x: 10 - w / 2, f: f)
            case .pill:
                let pr = NSRect(x: 0, y: midY - 8, width: rect.width, height: 16)
                level.color.setFill()
                NSBezierPath(roundedRect: pr, xRadius: 5, yRadius: 5).fill()
                drawText(text, x: 7, color: level == .warning ? .black : .white)
            case .barPercent:
                let outer = NSRect(x: 0.5, y: midY - 5.5, width: 20, height: 11)
                let frame = NSBezierPath(roundedRect: outer, xRadius: 3, yRadius: 3)
                frame.lineWidth = 1.2
                NSColor.labelColor.withAlphaComponent(0.55).setStroke(); frame.stroke()
                NSColor.labelColor.withAlphaComponent(0.55).setFill()
                NSRect(x: 21, y: midY - 2, width: 1.5, height: 4).fill()
                level.color.setFill()
                NSBezierPath(roundedRect: NSRect(x: 2.5, y: midY - 3.5, width: max(1.5, 16 * p), height: 7),
                             xRadius: 1.5, yRadius: 1.5).fill()
                drawText(text, x: 27)
            case .dotPercent:
                level.color.setFill()
                NSBezierPath(ovalIn: NSRect(x: 0, y: midY - 4.5, width: 9, height: 9)).fill()
                drawText(text, x: 14)
            case .dualRing:
                let cp = CGFloat(min(1, max(0, cpuPercent / 100)))
                ring(in: NSRect(x: 0, y: midY - 8, width: 16, height: 16), fraction: cp, color: cpuLevel.color, lineWidth: 2.8)
                ring(in: NSRect(x: 20, y: midY - 8, width: 16, height: 16), fraction: p, color: level.color, lineWidth: 2.8)
            }
            return true
        }
        img.isTemplate = false
        return img
    }
}
