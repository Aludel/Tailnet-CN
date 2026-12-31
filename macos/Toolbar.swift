import AppKit
import SwiftUI

// The title bar owns the controls. No underlying document view competes with the
// native window drag region, even after the window has been moved or restored.
private struct ConnectionSummary: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        HStack(spacing: 8) {
            ConnectionSwitch(m: model).controlSize(.regular)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: model.status.login.isEmpty ? "Tailscale" : model.status.login)
                    .fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(model.switching ? "正在处理…" : model.status.label)
                    .foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 13))
        .padding(.leading, 12)
        .frame(width: 320, height: 36, alignment: .leading)
        .frame(height: 50, alignment: .bottom)
    }
}

private struct ToolbarFace: View {
    @ObservedObject var model: PanelModel
    var body: some View {
        AccountPortraitView(portrait: model.portrait, name: model.status.account,
            login: model.status.login, size: 28)
            .frame(width: 28, height: 28)
    }
}

// The NSButton alone is the hit target. The image inside it is decorative.
private final class FaceArtwork: NSHostingView<ToolbarFace> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }
}

@MainActor final class PanelToolbarButton: NSButton {
    private let handler: () -> Void
    private var tracking: NSTrackingArea?
    private var hovering = false { didSet { needsDisplay = true } }

    init(title: String, symbol: String?, model: PanelModel, action: @escaping () -> Void) {
        self.handler = action
        super.init(frame: .zero)
        self.title = ""
        isBordered = false
        bezelStyle = .toolbar
        setButtonType(.momentaryPushIn)
        imagePosition = .imageOnly
        imageScaling = .scaleNone
        toolTip = title
        setAccessibilityLabel(title)
        identifier = NSUserInterfaceItemIdentifier("panel.toolbar." + (symbol ?? "account"))
        target = self
        self.action = #selector(invokeHandler)
        if let symbol {
            let config = NSImage.SymbolConfiguration(pointSize: 16, weight: .regular)
            image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?.withSymbolConfiguration(config)
            contentTintColor = NSColor(name: nil) { appearance in
                let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                let ink = dark ? NSColor.white : NSColor.black
                return ink.withAlphaComponent(NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0.94 : 0.68)
            }
        } else {
            let photo = FaceArtwork(rootView: ToolbarFace(model: model))
            photo.sizingOptions = []
            photo.translatesAutoresizingMaskIntoConstraints = false
            addSubview(photo)
            NSLayoutConstraint.activate([
                photo.centerXAnchor.constraint(equalTo: centerXAnchor),
                photo.centerYAnchor.constraint(equalTo: centerYAnchor),
                photo.widthAnchor.constraint(equalToConstant: 28),
                photo.heightAnchor.constraint(equalToConstant: 28)
            ])
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func invokeHandler() { handler() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
        if let window {
            hovering = window.isKeyWindow && bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
        }
    }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func draw(_ dirtyRect: NSRect) {
        if isHighlighted || (hovering && window?.isKeyWindow == true) {
            NSColor.labelColor.withAlphaComponent(isHighlighted ? 0.13 : 0.065).setFill()
            let diameter = min(bounds.width,bounds.height) - 3
            let shape = image == nil
                ? NSRect(x: bounds.midX-diameter/2, y: bounds.midY-diameter/2, width: diameter, height: diameter)
                : bounds.insetBy(dx: 1.5, dy: 1.5)
            let radius: CGFloat = image == nil ? diameter / 2 : 7
            NSBezierPath(roundedRect: shape, xRadius: radius, yRadius: radius).fill()
        }
        super.draw(dirtyRect)
    }
}

@MainActor private final class ActionStrip: NSView {
    override var intrinsicContentSize: NSSize { NSSize(width: 154, height: 50) }
    override var mouseDownCanMoveWindow: Bool { false }

    init(model: PanelModel) {
        super.init(frame: NSRect(x: 0, y: 0, width: 154, height: 50))
        let buttons = [
            PanelToolbarButton(title: "切换至紧凑窗口", symbol: "pip.enter", model: model) { [weak model] in model?.onCompact?() },
            PanelToolbarButton(title: "故障排查", symbol: "ladybug", model: model) { [weak model] in model?.health() },
            PanelToolbarButton(title: "设置", symbol: "slider.horizontal.3", model: model) { [weak model] in model?.settings() },
            PanelToolbarButton(title: "管理账户", symbol: nil, model: model) { [weak model] in model?.settings(.account) }
        ]
        // The adjoining button frames use the optical centres of the native
        // symbols. There is no transparent drag gap between the four actions.
        let edges: [CGFloat] = [0, 37, 72, 105, 146]
        for (i, button) in buttons.enumerated() {
            button.frame = NSRect(x: edges[i], y: 0, width: edges[i + 1] - edges[i], height: 36)
            addSubview(button)
        }
    }
    required init?(coder: NSCoder) { fatalError() }
}

@MainActor final class PanelToolbar: NSObject, NSToolbarDelegate {
    let toolbar = NSToolbar(identifier: "TailnetCN.Header")
    private let statusID = NSToolbarItem.Identifier("TailnetCN.Connection")
    private let toolsID = NSToolbarItem.Identifier("TailnetCN.Actions")
    private let model: PanelModel

    init(model: PanelModel) {
        self.model = model
        super.init()
        // Reserve the system's full title-bar height. Custom items have
        // their own labels for accessibility, not a second row of text.
        toolbar.displayMode = .iconAndLabel
        toolbar.allowsUserCustomization = false
        toolbar.autosavesConfiguration = false
        toolbar.delegate = self
    }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [statusID, .flexibleSpace, toolsID]
    }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard id == statusID || id == toolsID else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.isBordered = false
        item.autovalidates = false
        item.isEnabled = true
        let control: NSView
        if id == statusID {
            item.paletteLabel = "Tailscale 连接"
            let summary = NSHostingView(rootView: ConnectionSummary(model: model)
                .environment(\.locale, Locale(identifier: "zh_CN")))
            summary.sizingOptions = [.intrinsicContentSize]
            control = summary
        } else {
            item.paletteLabel = "窗口和账户"
            control = ActionStrip(model: model)
        }
        control.setContentHuggingPriority(.required, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        control.heightAnchor.constraint(equalToConstant: 50).isActive = true
        item.label = ""
        item.view = control
        return item
    }
}
