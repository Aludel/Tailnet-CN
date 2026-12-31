import AppKit
import Foundation
import QuartzCore
import SwiftUI

// CI only. Build in the same module as the app, omitting Program and the test mains.
private extension TransferStamp {
    init(gallerySize: Int64) {
        device = 0
        inode = 0
        size = gallerySize
        seconds = 0
        nanos = 0
    }
}

private enum GalleryError: String, Error {
    case arguments = "请提供模拟状态 JSON 路径和全新的输出目录，可在最后加 --1x。"
    case fixture = "需要完整的 macOS 模拟状态和可接收文件的 Windows 目标。"
    case glossary = "中文词库加载、模板或示例翻译检查未通过。"
    case versions = "版本信息检查未通过。"
    case toolbar = "无法取得原生工具栏控件。"
    case rendering = "无法渲染原生视图。"
}

private struct GalleryFixture {
    let status: Snapshot
    let target: Device
    let files: [TransferFile]

    init(data: Data) throws {
        typealias Object = [String: Any]
        guard let root = try JSONSerialization.jsonObject(with: data) as? Object,
              let version = root["Version"] as? String,
              let state = root["BackendState"] as? String, state == "Running",
              let health = root["Health"] as? [String], health.isEmpty,
              let local = root["Self"] as? Object, local["ID"] as? String == "self",
              let owner = local["UserID"] as? NSNumber, owner.intValue == 1,
              let users = root["User"] as? [String: Object], users.count == 1,
              let user = users[owner.stringValue],
              let peers = root["Peer"] as? [String: Object], peers.count == 4
        else { throw GalleryError.fixture }

        let me = Device(local, local: true, owner: owner.stringValue, running: true)
        let others = peers.values.map {
            Device($0, local: false, owner: owner.stringValue, running: true)
        }.sorted { a, b in
            if a.online != b.online { return a.online }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        let devices = [me] + others
        guard me.system == "macOS",
              Set(others.map(\.id)) == ["peer", "phone", "lab", "tablet"],
              devices.allSatisfy({ $0.own && $0.domain.hasSuffix(".example.invalid") }),
              let recipient = others.first(where: { $0.id == "peer" }),
              recipient.system == "Windows", recipient.canReceiveFiles, !recipient.ipv6.isEmpty
        else { throw GalleryError.fixture }

        var snapshot = Snapshot(version: version, state: state, devices: devices, issues: 0)
        guard user["DisplayName"] as? String == "模拟用户" else { throw GalleryError.fixture }
        snapshot.account = "模拟用户"
        snapshot.login = "模拟用户"
        status = snapshot
        target = recipient
        guard let rows = root["GalleryFiles"] as? [Object], rows.count == 3 else {
            throw GalleryError.fixture
        }
        files = try rows.enumerated().map { index, row in
            guard let name = row["name"] as? String, !name.isEmpty, !name.contains("/"),
                  let size = row["bytes"] as? NSNumber, size.int64Value > 0 else {
                throw GalleryError.fixture
            }
            return TransferFile(id: index, source: nil, stamp: TransferStamp(gallerySize: size.int64Value),
                                name: name, receiveName: name)
        }
    }
}

// Embed the product toolbar's two custom item views in the same offscreen
// canvas as NetworkPanel. The system window frame and its backdrop stay out.
@MainActor private struct GalleryToolbar: NSViewRepresentable {
    let leading: NSView
    let trailing: NSView

    init(model: PanelModel) throws {
        let source = PanelToolbar(model: model)
        let bar = source.toolbar
        let views = source.toolbarDefaultItemIdentifiers(bar).compactMap { id in
            source.toolbar(bar, itemForItemIdentifier: id, willBeInsertedIntoToolbar: true)?.view
        }
        guard views.count == 2 else { throw GalleryError.toolbar }
        leading = views[0]
        trailing = views[1]
    }

    func makeNSView(context: Context) -> NSView {
        let row = NSView(frame: .zero)
        for view in [leading, trailing] {
            view.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(view)
            view.topAnchor.constraint(equalTo: row.topAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            leading.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 8),
            trailing.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -8)
        ])
        return row
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

// Supply active control appearance to the nested toolbar hosts as well. The
// application stays prohibited and the window is never made key or main.
@MainActor private final class GalleryWindow: NSWindow {
    var rendering = false
    override var isKeyWindow: Bool { rendering }
    override var isMainWindow: Bool { rendering }
    override var mouseLocationOutsideOfEventStream: NSPoint { NSPoint(x: -1, y: -1) }
}

@main @MainActor
struct Gallery {
    // SwiftUI text, masks and AppKit controls can have separate backing stores.
    // Repaint those stores at export density after the lazy rows have appeared.
    private static func redraw(_ layer: CALayer, at scale: CGFloat) {
        if layer.shouldRasterize { layer.rasterizationScale = scale }
        // A bare layer with an assigned image has no drawing code to replay.
        let imageOnly = type(of: layer) == CALayer.self && layer.delegate == nil && layer.contents != nil
        if !imageOnly && layer.contentsScale != scale {
            layer.contentsScale = scale
            layer.setNeedsDisplay()
            layer.displayIfNeeded()
        }
        if let mask = layer.mask { redraw(mask, at: scale) }
        for child in layer.sublayers ?? [] { redraw(child, at: scale) }
    }

    private static func png<Content: View>(_ content: Content, width: CGFloat, dark: Bool,
                                           scale: CGFloat) throws -> Data {
        guard let appearance = NSAppearance(named: dark ? .darkAqua : .aqua) else {
            throw GalleryError.rendering
        }
        let edge = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let root = content
            .frame(width: width, alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: true)
            .background(Color(nsColor: .windowBackgroundColor))
            .clipShape(edge)
            .overlay(edge.strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75))
            .scrollIndicators(.hidden)
            .allowsHitTesting(false)
            .tint(.blue)
            .environment(\.locale, Locale(identifier: "zh_CN"))
            .environment(\.colorScheme, dark ? .dark : .light)
            .environment(\.displayScale, scale)
            .transaction { $0.disablesAnimations = true }
        let host = NSHostingView(rootView: root)
        host.appearance = appearance
        let size = NSSize(width: width, height: ceil(host.fittingSize.height))
        guard size.height > 0, size.height < 2048 else { throw GalleryError.rendering }
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: size)
        host.wantsLayer = true

        let frame = NSRect(origin: NSPoint(x: -18000, y: -18000), size: size)
        let window = GalleryWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = appearance
        window.isReleasedWhenClosed = false
        window.isExcludedFromWindowsMenu = true
        window.ignoresMouseEvents = true
        window.animationBehavior = .none
        window.isOpaque = false
        window.backgroundColor = .clear
        window.alphaValue = 0

        // Keep the product's layout in logical points. Map those points into a
        // canvas with one native backing pixel per output pixel *before* drawing.
        let backing = window.backingScaleFactor
        let pixels = NSSize(width: size.width * scale, height: size.height * scale)
        let canvasSize = NSSize(width: pixels.width / backing, height: pixels.height / backing)
        let canvas = NSView(frame: NSRect(origin: .zero, size: canvasSize))
        window.setContentSize(canvasSize)
        window.contentView = canvas
        window.setFrameOrigin(frame.origin)
        window.orderBack(nil)
        defer {
            window.rendering = false
            window.close()
        }
        window.rendering = true
        let layout = NSView(frame: canvas.bounds)
        layout.bounds = host.bounds
        canvas.addSubview(layout)
        layout.addSubview(host)
        canvas.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        canvas.layoutSubtreeIfNeeded()
        if scale != backing {
            guard let layer = host.layer else { throw GalleryError.rendering }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            redraw(layer, at: scale)
            CATransaction.commit()
        }

        // Cache at the canvas's native resolution, never resize a captured image.
        guard let image = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds),
              image.pixelsWide == Int(pixels.width), image.pixelsHigh == Int(pixels.height)
        else { throw GalleryError.rendering }
        canvas.cacheDisplay(in: canvas.bounds, to: image)
        // Set point-size metadata only after the pixels have been drawn.
        image.size = size
        guard let data = image.representation(using: .png, properties: [:]) else {
            throw GalleryError.rendering
        }
        return data
    }

    // Render the actual control without invoking its pasteboard action or saving extra images.
    private static func checkVersions(scale: CGFloat) throws {
        let loaded = AboutVersions(panel: "2.3.4", client: "1.90.8")
        let missing = AboutVersions(panel: "2.3.4", client: "")
        guard loaded.summary == "Tailnet CN v2.3.4，Tailscale v1.90.8",
              missing.summary == "Tailnet CN v2.3.4",
              AboutVersions(panel: nil, client: "1.90.8").summary == "Tailscale v1.90.8",
              AboutVersions(panel: nil, client: "1.90.8\ndemo@example.invalid").summary.isEmpty,
              AboutVersions(panel: "2.3.4", client: "192.0.2.1").summary == missing.summary
        else { throw GalleryError.versions }
        let ready = try png(VersionDetails(versions: loaded, checking: false),
                            width: 300, dark: false, scale: scale)
        let offline = try png(VersionDetails(versions: missing, checking: false),
                              width: 300, dark: true, scale: scale)
        guard let a = NSBitmapImageRep(data: ready), let b = NSBitmapImageRep(data: offline),
              a.pixelsHigh == b.pixelsHigh else { throw GalleryError.versions }
        print("About versions verified")
    }

    private static func generate(_ fixture: GalleryFixture, into directory: URL, scale: CGFloat) throws {
        // No Launcher, application delegate, refresh timer, picker or transfer job.
        let model = PanelModel()
        let target = fixture.target
        model.status = fixture.status
        model.selected = target.id
        model.transferClient.snapshot = { fixture.status }
        model.transferClient.review = { _, _ in false }
        model.transferClient.execute = { _, _ in .init(code: -1, bytes: Data()) }

        let toolbar = try GalleryToolbar(model: model)
        let panel = VStack(spacing: 0) {
            toolbar.frame(maxWidth: .infinity).frame(height: 66)
            NetworkPanel(m: model).frame(height: 800)
        }
        let devices = try png(panel, width: 1088, dark: false, scale: scale)

        var batch = TransferBatch(destination: target, files: fixture.files)
        let review = ReviewContent(device: target, files: batch.pending, retry: false) { _ in }
        let confirm = try png(review, width: 476, dark: false, scale: scale)

        // The product shows pending entries first. Keep the original file order.
        for i in batch.files.indices {
            let sent = i != 0
            batch.files[i].sent = sent
            batch.files[i].reason = sent ? "已发送" : "传输失败"
            batch.files[i].original = sent ? "" : "Cannot send the selected file"
        }
        model.transfer = TransferState(report: batch)
        let results = VStack(alignment: .leading, spacing: 0) {
            Head("文件传输（Taildrop）")
            DropBox(m: model, d: target).padding(.top, 10)
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .font(.system(size: 13))
        .background(Color.panel)
        let retry = try png(results, width: 476, dark: true, scale: scale)

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        for (name, data) in [("macos-devices.png", devices), ("macos-confirm.png", confirm),
                             ("macos-retry.png", retry)] {
            try data.write(to: directory.appendingPathComponent(name), options: .withoutOverwriting)
        }
    }

    // Use the same loader as the panel. Invalid patterns can otherwise be skipped silently.
    private static func checkGlossary() throws {
        let zh = ZH.shared
        let templates = zh.rows.filter { !$0.p.isEmpty }
        guard !templates.isEmpty, templates.count == zh.ruleCount else { throw GalleryError.glossary }
        for row in templates {
            guard let regex = try? NSRegularExpression(pattern: row.p, options: [.caseInsensitive]),
                  regex.numberOfCaptureGroups == row.f.count, row.t.count == row.f.count + 1,
                  row.f.allSatisfy({ $0 == "0" || $0 == "1" }) else { throw GalleryError.glossary }
        }
        guard zh.translate("permission denied").value == "权限不足",
              zh.translate("3 days").value == "3 天",
              zh.translate("ping: permission denied").value == "连接测试失败（权限不足）"
        else { throw GalleryError.glossary }
        print("Glossary verified · \(zh.rows.count) entries · \(zh.ruleCount) templates · 3 examples")
    }

    static func main() {
        do {
            let args = CommandLine.arguments
            let naturalSize = args.count == 4 && args[3] == "--1x"
            guard args.count == 3 || naturalSize else { throw GalleryError.arguments }
            let input = URL(fileURLWithPath: args[1], isDirectory: false)
            let output = URL(fileURLWithPath: args[2], isDirectory: true)
            try checkGlossary()
            let fixture = try GalleryFixture(data: Data(contentsOf: input))
            NSApplication.shared.setActivationPolicy(.prohibited)
            try checkVersions(scale: naturalSize ? 1 : 2)
            try generate(fixture, into: output, scale: naturalSize ? 1 : 2)
        } catch {
            // Keep paths, JSON fields and underlying OS error messages out of CI logs.
            print((error as? GalleryError)?.rawValue ?? "请检查模拟 JSON 和输出目录。")
            exit(EXIT_FAILURE)
        }
    }
}
