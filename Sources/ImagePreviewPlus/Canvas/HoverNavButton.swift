import AppKit

final class HoverNavButton: NSButton {
    init(symbolName: String, accessibilityLabel: String, target: AnyObject?, action: Selector?) {
        super.init(frame: NSRect(x: 0, y: 0, width: 44, height: 44))
        self.target = target
        self.action = action
        self.isBordered = false
        self.title = ""
        self.wantsLayer = true
        self.layer?.cornerRadius = 22
        self.layer?.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 0.62).cgColor
        self.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.16).cgColor
        self.layer?.borderWidth = 1
        self.alphaValue = 0.0
        self.isHidden = true
        self.setAccessibilityLabel(accessibilityLabel)

        let config = NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: accessibilityLabel)?
            .withSymbolConfiguration(config)
        self.image = img
        self.contentTintColor = .white
        self.imagePosition = .imageOnly
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setVisible(_ visible: Bool, animated: Bool = true) {
        if visible {
            isHidden = false
        }
        let targetAlpha: CGFloat = visible ? 1.0 : 0.0
        if animated {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.16
                self.animator().alphaValue = targetAlpha
            }, completionHandler: {
                if targetAlpha == 0 {
                    self.isHidden = true
                }
            })
        } else {
            alphaValue = targetAlpha
            isHidden = !visible
        }
    }
}
