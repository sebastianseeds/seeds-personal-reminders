import AppKit
import RemindersCore
import SwiftUI

/// Black rounded square with the outstanding count: red when > 0, green at zero.
enum BadgeImage {
    static func color(for count: Int) -> NSColor {
        count == 0 ? NSColor(red: 0.2, green: 0.85, blue: 0.4, alpha: 1) : NSColor(red: 1.0, green: 0.23, blue: 0.19, alpha: 1)
    }

    static func make(count: Int, size: CGFloat, corner: CGFloat = 0.22, inset: CGFloat = 0) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            let rect = NSRect(x: 0, y: 0, width: size, height: size).insetBy(dx: size * inset, dy: size * inset)
            let path = NSBezierPath(roundedRect: rect, xRadius: rect.width * corner, yRadius: rect.width * corner)
            NSColor.black.setFill(); path.fill()
            let text = PrimaryList.label(count)
            let factor: CGFloat = text.count <= 1 ? 0.7 : text.count == 2 ? 0.55 : 0.4
            let font = NSFont.systemFont(ofSize: rect.width * factor, weight: .heavy)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color(for: count)]
            let str = NSAttributedString(string: text, attributes: attrs)
            let sz = str.size()
            str.draw(at: NSPoint(x: rect.midX - sz.width / 2, y: rect.midY - sz.height / 2))
            return true
        }
    }
}

struct BadgeView: View {
    let count: Int
    var size: CGFloat = 22
    var body: some View { Image(nsImage: BadgeImage.make(count: count, size: size * 2)).resizable().frame(width: size, height: size) }
}
