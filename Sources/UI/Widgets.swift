import AppKit
import ImageIO

// MARK: - Small helpers

func makeLabel(_ text: String, size: CGFloat = 13, weight: NSFont.Weight = .regular,
               color: NSColor = .labelColor, wraps: Bool = false) -> NSTextField {
    let field = wraps ? NSTextField(wrappingLabelWithString: text) : NSTextField(labelWithString: text)
    field.font = NSFont.systemFont(ofSize: size, weight: weight)
    field.textColor = color
    field.translatesAutoresizingMaskIntoConstraints = false
    if !wraps {
        field.lineBreakMode = .byTruncatingMiddle
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }
    return field
}

func makeButton(_ title: String, target: AnyObject?, action: Selector) -> NSButton {
    let button = NSButton(title: title, target: target, action: action)
    button.bezelStyle = .rounded
    button.translatesAutoresizingMaskIntoConstraints = false
    return button
}

func symbolImage(_ name: String, pointSize: CGFloat, weight: NSFont.Weight = .regular) -> NSImage? {
    guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
    return image.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight))
}

func abbreviatePath(_ path: String) -> String {
    (path as NSString).abbreviatingWithTildeInPath
}

extension NSView {
    func pinEdges(to other: NSView, insets: NSEdgeInsets = NSEdgeInsets()) {
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: other.leadingAnchor, constant: insets.left),
            trailingAnchor.constraint(equalTo: other.trailingAnchor, constant: -insets.right),
            topAnchor.constraint(equalTo: other.topAnchor, constant: insets.top),
            bottomAnchor.constraint(equalTo: other.bottomAnchor, constant: -insets.bottom)
        ])
    }
}

@discardableResult
func showAlert(on window: NSWindow?, style: NSAlert.Style = .warning, title: String, message: String,
               buttons: [String] = ["OK"], completion: ((Int) -> Void)? = nil) -> NSAlert {
    let alert = NSAlert()
    alert.alertStyle = style
    alert.messageText = title
    alert.informativeText = message
    for b in buttons { alert.addButton(withTitle: b) }
    if let window = window, window.isVisible {
        alert.beginSheetModal(for: window) { response in
            completion?(response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue)
        }
    } else {
        let response = alert.runModal()
        completion?(response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue)
    }
    return alert
}

// MARK: - Image loading

struct LoadedImage {
    let image: CGImage
    let pixelWidth: Int
    let pixelHeight: Int
}

enum ImageLoader {
    /// Decodes a display-sized, orientation-corrected version of the image. Returns nil if
    /// the file can't be decoded; callers must keep working without a preview.
    static func load(path: String, maxPixel: Int) -> LoadedImage? {
        let url = URL(fileURLWithPath: path) as CFURL
        guard let source = CGImageSourceCreateWithURL(url, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0 else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        var width = image.width
        var height = image.height
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let w = props[kCGImagePropertyPixelWidth] as? Int,
           let h = props[kCGImagePropertyPixelHeight] as? Int {
            let orientation = (props[kCGImagePropertyOrientation] as? Int) ?? 1
            let rotated = orientation >= 5 && orientation <= 8
            width = rotated ? h : w
            height = rotated ? w : h
        }
        return LoadedImage(image: image, pixelWidth: width, pixelHeight: height)
    }
}

// MARK: - Preview

final class PreviewView: NSView {
    enum Content {
        case empty
        case image(CGImage)
        case failed(name: String)
    }

    var content: Content = .empty { didSet { needsDisplay = true } }

    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedWhite: 0.07, alpha: 1).setFill()
        bounds.fill()
        switch content {
        case .empty:
            break
        case .image(let image):
            guard let ctx = NSGraphicsContext.current?.cgContext else { return }
            let area = bounds.insetBy(dx: 18, dy: 14)
            guard area.width > 4, area.height > 4, image.width > 0, image.height > 0 else { return }
            let fit = min(area.width / CGFloat(image.width), area.height / CGFloat(image.height))
            let scale = min(fit, 2.0)
            let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
            let rect = CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2,
                              width: size.width, height: size.height).integral
            ctx.interpolationQuality = .high
            ctx.draw(image, in: rect)
        case .failed(let name):
            let title = NSAttributedString(string: "No preview for “\(name)”", attributes: [
                .font: NSFont.systemFont(ofSize: 20, weight: .semibold),
                .foregroundColor: NSColor(calibratedWhite: 0.92, alpha: 1)
            ])
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            let body = NSAttributedString(
                string: "The file may be damaged or in a format macOS can't decode.\nYou can still Bin (B), Keep (K) or Skip (S) it.",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 14),
                    .foregroundColor: NSColor(calibratedWhite: 0.65, alpha: 1),
                    .paragraphStyle: style
                ])
            let ts = title.size()
            let bs = body.size()
            let maxWidth = bounds.width - 60
            let titleRect = NSRect(x: bounds.midX - min(ts.width, maxWidth) / 2, y: bounds.midY + 6,
                                   width: min(ts.width, maxWidth), height: ts.height)
            title.draw(with: titleRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            let bodyRect = NSRect(x: bounds.midX - min(bs.width, maxWidth) / 2, y: bounds.midY - bs.height - 6,
                                  width: min(bs.width, maxWidth), height: bs.height)
            body.draw(with: bodyRect, options: [.usesLineFragmentOrigin])
            if let icon = symbolImage("exclamationmark.triangle", pointSize: 34, weight: .light) {
                let tinted = icon.copy() as! NSImage
                tinted.lockFocus()
                NSColor(calibratedRed: 1.0, green: 0.76, blue: 0.3, alpha: 1).set()
                NSRect(origin: .zero, size: tinted.size).fill(using: .sourceAtop)
                tinted.unlockFocus()
                let s = tinted.size
                tinted.draw(in: NSRect(x: bounds.midX - s.width / 2, y: titleRect.maxY + 14, width: s.width, height: s.height))
            }
        }
    }
}

// MARK: - Progress strip

final class ProgressStrip: NSView {
    var fraction: CGFloat = 0 { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedWhite: 1, alpha: 0.10).setFill()
        bounds.fill()
        let f = max(0, min(1, fraction))
        guard f > 0 else { return }
        NSColor.controlAccentColor.setFill()
        NSRect(x: 0, y: 0, width: bounds.width * f, height: bounds.height).fill()
    }
}

// MARK: - Big action button

/// Large, clearly labelled button with a key-cap hint. Never takes keyboard focus, so
/// it can't swallow the single-key shortcuts of the triage view.
final class ActionButton: NSButton {
    var fill: NSColor = .darkGray { didSet { needsDisplay = true } }
    var keyHint: String = "" { didSet { needsDisplay = true; invalidateIntrinsicContentSize() } }
    var symbolName: String? { didSet { needsDisplay = true } }
    var titleSize: CGFloat = 20
    var minWidth: CGFloat = 210
    var buttonHeight: CGFloat = 60

    convenience init(title: String, keyHint: String, symbol: String?, fill: NSColor,
                     target: AnyObject?, action: Selector) {
        self.init(frame: .zero)
        self.title = title
        self.keyHint = keyHint
        self.symbolName = symbol
        self.fill = fill
        self.target = target
        self.action = action
        isBordered = false
        setButtonType(.momentaryChange)
        refusesFirstResponder = true
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityLabel("\(title) (\(keyHint))")
    }

    override var acceptsFirstResponder: Bool { false }

    override var intrinsicContentSize: NSSize {
        NSSize(width: minWidth, height: buttonHeight)
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 1, dy: 1)
        var color = fill
        if isHighlighted { color = fill.blended(withFraction: 0.28, of: .black) ?? fill }
        let alpha: CGFloat = isEnabled ? 1 : 0.32
        color.withAlphaComponent(alpha).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 13, yRadius: 13).fill()

        let textColor = NSColor.white.withAlphaComponent(isEnabled ? 1 : 0.5)
        let titleString = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: titleSize, weight: .semibold),
            .foregroundColor: textColor
        ])
        let hintString = NSAttributedString(string: keyHint, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: titleSize * 0.62, weight: .semibold),
            .foregroundColor: textColor
        ])
        let titleSizeMeasured = titleString.size()
        let hintSize = hintString.size()
        let capWidth = keyHint.isEmpty ? 0 : max(hintSize.width + 14, hintSize.height + 8)
        let capHeight = hintSize.height + 8
        var icon: NSImage?
        if let name = symbolName, let base = symbolImage(name, pointSize: titleSize * 0.9, weight: .semibold) {
            let tinted = base.copy() as! NSImage
            tinted.lockFocus()
            textColor.set()
            NSRect(origin: .zero, size: tinted.size).fill(using: .sourceAtop)
            tinted.unlockFocus()
            icon = tinted
        }
        let iconWidth = icon.map { $0.size.width + 10 } ?? 0
        let gap: CGFloat = keyHint.isEmpty ? 0 : 12
        let totalWidth = iconWidth + titleSizeMeasured.width + gap + capWidth
        var x = rect.midX - totalWidth / 2
        if let icon = icon {
            icon.draw(in: NSRect(x: x, y: rect.midY - icon.size.height / 2, width: icon.size.width, height: icon.size.height))
            x += iconWidth
        }
        titleString.draw(at: NSPoint(x: x, y: rect.midY - titleSizeMeasured.height / 2))
        x += titleSizeMeasured.width + gap
        if !keyHint.isEmpty {
            let cap = NSRect(x: x, y: rect.midY - capHeight / 2, width: capWidth, height: capHeight)
            NSColor.black.withAlphaComponent(isEnabled ? 0.25 : 0.12).setFill()
            NSBezierPath(roundedRect: cap, xRadius: 6, yRadius: 6).fill()
            hintString.draw(at: NSPoint(x: cap.midX - hintSize.width / 2, y: cap.midY - hintSize.height / 2))
        }
    }
}

// MARK: - Centered message (no folder / finished)

final class MessageView: NSView {
    private let iconView = NSImageView()
    private let titleLabel = makeLabel("", size: 26, weight: .semibold, color: NSColor(calibratedWhite: 0.95, alpha: 1))
    private let bodyLabel = makeLabel("", size: 14, color: NSColor(calibratedWhite: 0.68, alpha: 1), wraps: true)
    private let buttonRow = NSStackView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentTintColor = NSColor(calibratedWhite: 0.55, alpha: 1)
        bodyLabel.alignment = .center
        titleLabel.alignment = .center
        buttonRow.orientation = .horizontal
        buttonRow.spacing = 14
        let stack = NSStackView(views: [iconView, titleLabel, bodyLabel, buttonRow])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 14
        stack.setCustomSpacing(22, after: bodyLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -80),
            bodyLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 560)
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(symbol: String, title: String, body: String, buttons: [NSView]) {
        iconView.image = symbolImage(symbol, pointSize: 54, weight: .light)
        titleLabel.stringValue = title
        bodyLabel.stringValue = body
        for view in buttonRow.arrangedSubviews {
            buttonRow.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for b in buttons { buttonRow.addArrangedSubview(b) }
    }
}
