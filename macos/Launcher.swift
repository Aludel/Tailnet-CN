import AppKit
import SwiftUI

extension Snapshot {
    func isStopNotice(_ raw: String) -> Bool {
        guard state == "Stopped" else { return false }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return text == "Tailscale is stopped." || text == "Tailscale is stopped" || text == "Tailscale is not connected"
    }
    var trayIssueCount: Int {
        // A routine stop can also appear in Health. Keep the text available in the panel.
        return max(issues, alerts.count) - alerts.filter(isStopNotice).count
    }
}

enum PanelIcon: String {
    case connected = "StatusBarIcon"
    case disconnected = "StatusBarIconDimmed"
    case connecting = "StatusBarIconDot1"
    case onlineIssue = "StatusBarIconErrorOnline"
    case offlineIssue = "StatusBarIconErrorOffline"
    case usingExit = "StatusBarIconDefaultRouterOnline"
    case exitOffline = "StatusBarIconDefaultRouterOffline"
    case exitSymbol = "ExitNodeIcon"

    static func status(_ snapshot: Snapshot) -> Self {
        let issue = snapshot.trayIssueCount > 0
        if snapshot.running {
            let exit = snapshot.devices.first { !$0.local && $0.isExit }
            if exit?.online == false { return .exitOffline }
            if issue { return .onlineIssue }
            return exit == nil ? .connected : .usingExit
        }
        if issue { return .offlineIssue }
        switch snapshot.state {
        case "Checking", "Starting": return .connecting
        case "Stopped": return .disconnected
        default: return .offlineIssue
        }
    }

    // The normal artwork is a template. Only warnings have red, appearance-specific variants.
    func image(dark: Bool = false, highlighted: Bool = false) -> NSImage? {
        let colored = !highlighted && (self == .onlineIssue || self == .offlineIssue || self == .exitOffline)
        return Self.load(rawValue, dark: colored && dark, template: !colored)
    }

    // The same light warning bitmap can be used in color or as a selection mask.
    private static var images = [String: NSImage]()
    private static func load(_ base: String, dark: Bool = false, template: Bool = true) -> NSImage? {
        let name = base + (dark ? "-dark" : "")
        let key = name + (template ? "-template" : "")
        if let image = images[key] { return image }
        #if GALLERY
        let local: NSImage? = nil
        #else
        // Use the installed client's own resources, if available. Never copy them into a release.
        let local = Bundle(url: LocalCommand.app)?.image(forResource: NSImage.Name(base))?.copy() as? NSImage
        #endif
        let fallback: String
        switch base {
        case PanelIcon.disconnected.rawValue: fallback = "circle.dashed"
        case PanelIcon.exitSymbol.rawValue, PanelIcon.usingExit.rawValue: fallback = "rectangle.portrait.and.arrow.right"
        case PanelIcon.onlineIssue.rawValue, PanelIcon.offlineIssue.rawValue, PanelIcon.exitOffline.rawValue: fallback = "exclamationmark.triangle"
        case let n where n.hasPrefix("StatusBarIconDot"): fallback = "ellipsis.circle"
        default: fallback = "point.3.connected.trianglepath.dotted"
        }
        let image = local ?? NSImage(systemSymbolName: fallback, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "network", accessibilityDescription: nil)
        image?.isTemplate = local == nil || template
        images[key] = image
        return image
    }

    static let connectingFrames = (1...16).compactMap { load("StatusBarIconDot\($0)") }
    static let exitNodeImage = exitSymbol.image()
}

private final class ConnectionAnimation {
    private let interval: TimeInterval = 0.1
    private var timer: Timer?
    private var index = 0

    deinit { timer?.invalidate() }

    // A menu or appearance change must not restart an animation already in progress.
    func update(playing: Bool, display: @escaping (NSImage) -> Void) -> NSImage? {
        guard playing, PanelIcon.connectingFrames.count > 1 else {
            timer?.invalidate()
            timer = nil
            index = 0
            return nil
        }
        let frames = PanelIcon.connectingFrames
        if timer == nil {
            let clock = Timer(fire: Date(timeIntervalSinceNow: interval), interval: interval, repeats: true) { [weak self] _ in
                guard let self else { return }
                self.index = (self.index + 1) % frames.count
                display(frames[self.index])
            }
            timer = clock
            RunLoop.main.add(clock, forMode: .common)
        }
        return frames[index]
    }
}

final class ActionItem:NSMenuItem {
    var run:()->Void
    init(_ name:String,key:String="",icon:String?=nil,enabled:Bool=true,run:@escaping ()->Void) {
        self.run=run
        super.init(title:name,action:#selector(performJob),keyEquivalent:key)
        target=self;isEnabled=enabled
        if let icon { image=NSImage(systemSymbolName:icon,accessibilityDescription:name) }
    }
    required init(coder:NSCoder){fatalError()}
    @objc func performJob(){run()}
}
final class Launcher:NSObject,NSApplicationDelegate,NSMenuDelegate,NSWindowDelegate {
    let m=PanelModel()
    var window:NSWindow!
    private var panelToolbar: PanelToolbar!
    var settings:NSWindow!
    var compact:NSWindow!
    var lookup:NSWindow!
    let input=LookupModel()
    var item:NSStatusItem!
    var refreshTimer:Timer?
    private var appearanceObservation: NSKeyValueObservation?
    private var trayOpen = false
    private let animation = ConnectionAnimation()

    @objc private func displayOptionsChanged(_ notification: Notification) {
        updateTray()
    }

    private func updateTray() {
        guard let button = item?.button else { return }
        let icon = PanelIcon.status(m.status)
        let dark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let playing = icon == .connecting && m.status.state == "Starting"
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let frame = animation.update(playing: playing) { [weak button] in button?.image = $0 }
        button.image = frame ?? icon.image(dark: dark, highlighted: trayOpen)
        button.title = button.image == nil ? "中" : ""
        button.imagePosition = button.image == nil ? .noImage : .imageOnly
        var label = m.status.label
        if icon == .usingExit { label += " · 正在使用出口节点" }
        if icon == .exitOffline { label += " · 出口节点离线" }
        if m.status.trayIssueCount > 0 { label += " · \(m.status.trayIssueCount) 个问题" }
        button.toolTip = "Tailnet 中文 · " + label
        button.setAccessibilityLabel("Tailnet 中文")
        button.setAccessibilityValue(label)
    }
    func menuWillOpen(_ menu: NSMenu) {
        trayOpen = true
        updateTray()
    }
    func menuDidClose(_ menu: NSMenu) {
        trayOpen = false
        updateTray()
    }
    func mainMenu() {
        let menu=NSMenu()
        let top=NSMenuItem(), app=NSMenu()
        app.addItem(ActionItem("关于 Tailnet 中文"){[weak self] in self?.m.settings(.about)})
        app.addItem(.separator())
        app.addItem(ActionItem("设置…",key:","){[weak self] in self?.m.settings()})
        app.addItem(.separator())
        app.addItem(ActionItem("隐藏 Tailnet 中文",key:"h"){NSApp.hide(nil)})
        app.addItem(ActionItem("退出 Tailnet 中文",key:"q"){NSApp.terminate(nil)})
        menu.addItem(top);menu.setSubmenu(app,for:top)
        let e=NSMenuItem();let edit=NSMenu(title:"编辑")
        for (title,sel,key) in [("撤销","undo:","z"),("剪切","cut:","x"),("复制","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] {
            edit.addItem(withTitle:title,action:Selector(sel),keyEquivalent:key)
        }
        menu.addItem(e);menu.setSubmenu(edit,for:e)
        let w=NSMenuItem();let wm=NSMenu(title:"窗口")
        wm.addItem(ActionItem("显示主窗口",key:"1"){[weak self] in self?.show()})
        wm.addItem(ActionItem("刷新",key:"r"){[weak self] in self?.refresh()})
        wm.addItem(ActionItem("最小化",key:"m"){NSApp.keyWindow?.miniaturize(nil)})
        wm.addItem(ActionItem("关闭窗口",key:"w"){NSApp.keyWindow?.performClose(nil)})
        menu.addItem(w);menu.setSubmenu(wm,for:w)
        let h=NSMenuItem();let hm=NSMenu(title:"帮助")
        hm.addItem(ActionItem("翻译提示…",key:"/"){[weak self] in
            guard let self else { return }
            let diagnostics = self.settings?.isKeyWindow == true && self.m.prefPage == .diagnostics
            self.m.onLookup?(diagnostics ? self.m.healthOriginals : "")
        })
        hm.addItem(ActionItem("Tailscale 帮助"){[weak self] in self?.m.open("https://tailscale.com/docs")})
        hm.addItem(ActionItem("故障排查"){[weak self] in self?.m.health()})
        hm.addItem(ActionItem("打开原版 Tailscale"){[weak self] in self?.m.openOfficial()})
        menu.addItem(h);menu.setSubmenu(hm,for:h)
        NSApp.mainMenu=menu
    }
    func newWindow<Content:View>(_ title:String,_ size:NSSize,_ mask:NSWindow.StyleMask,_ root:Content)->NSWindow {
        let w=NSWindow(contentRect:NSRect(origin:.zero,size:size),styleMask:mask,backing:.buffered,defer:false)
        w.title=title;w.titlebarAppearsTransparent=true;w.isReleasedWhenClosed=false;w.delegate=self
        let host=NSHostingView(rootView:root.environment(\.locale,Locale(identifier:"zh_CN")))
        host.sizingOptions=[]
        w.contentView=host;w.setContentSize(size);w.center()
        return w
    }
    @MainActor func makeMainWindow() -> NSWindow {
        let size = NSSize(width: 890, height: 566)
        let w = newWindow("Tailnet 中文", size, [.titled,.closable,.resizable,.miniaturizable], NetworkPanel(m:m))
        w.titleVisibility = .hidden
        w.toolbarStyle = .unified
        panelToolbar = PanelToolbar(model: m)
        w.toolbar = panelToolbar.toolbar
        w.titlebarSeparatorStyle = .line
        w.minSize = NSSize(width: 720, height: 435)
        w.setFrame(NSRect(origin: w.frame.origin, size: size), display: false)
        w.center()
        return w
    }
    func applicationDidFinishLaunching(_ notification:Notification) {
        mainMenu()
        window=MainActor.assumeIsolated { makeMainWindow() }
        settings=newWindow("Tailscale 设置",SettingsPane.contentSize,[.titled,.closable],SettingsPane(m:m))
        settings.titlebarSeparatorStyle = .none
        settings.contentMinSize = SettingsPane.contentSize
        settings.contentMaxSize = SettingsPane.contentSize
        compact=newWindow("设备",NSSize(width:320,height:380),[.titled,.closable,.resizable],MiniPane(m:m))
        compact.contentMinSize=NSSize(width:250,height:240)
        compact.level = .floating
        lookup=newWindow("翻译提示",NSSize(width:555,height:406),[.titled,.closable,.resizable],LookupPane(data:input,m:m))
        lookup.contentMinSize=NSSize(width:460,height:335)
        input.dismiss={ [weak self] in self?.lookup.performClose(nil) }
        input.stateChanged={ [weak self] in self?.m.translateWarnings(true) }
        m.onLookup={ [weak self] value in guard let self else{return};self.input.input=value;self.input.inspect();self.present(self.lookup) }
        m.onSettings={ [weak self] in
            guard let self, !self.settings.isKeyWindow else {return}
            self.present(self.settings)
        }
        m.onCompact={ [weak self] in
            guard let self else {return}
            if self.compact.isVisible {self.show()} else {self.window.orderOut(nil);self.present(self.compact)}
        }
        item=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        item.button?.imageScaling = .scaleProportionallyDown
        appearanceObservation = item.button?.observe(\.effectiveAppearance, options: [.new]) { [weak self] _,_ in
            self?.updateTray()
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(displayOptionsChanged(_:)),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        let tray=NSMenu();tray.autoenablesItems=false;tray.delegate=self;item.menu=tray
        m.onChange={ [weak self] in self?.updateTray() }
        m.onShowTransfer={ [weak self] device in
            guard let self else {return}
            if self.m.tab != 0 || self.m.current?.id != device.id || !self.window.isVisible || self.window.isMiniaturized {
                self.show(device)
            } else if !self.window.isKeyWindow { self.present(self.window) }
            DispatchQueue.main.asyncAfter(deadline:.now()+0.08) { [weak self] in
                guard let self, self.m.tab==0, self.m.current?.id==device.id else {return}
                self.m.onScroll?("taildrop")
            }
        }
        updateTray()
        show(activate:false)
        refreshTimer=Timer.scheduledTimer(withTimeInterval:25,repeats:true) { [weak self] _ in
            guard let self, self.item.isVisible || self.anyVisible else{return}
            self.refresh()
        }
    }
    private func refresh() {
        m.reload()
        if settings?.isVisible == true && m.prefPage == .general { m.readSettings() }
    }
    var anyVisible:Bool { [window,settings,compact,lookup].contains{w in w?.isVisible==true && w?.isMiniaturized != true && w?.occlusionState.contains(.visible)==true} }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool{false}
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply { m.mayQuit() ? .terminateNow : .terminateCancel }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool{show();return true}
    func windowDidBecomeKey(_ notification:Notification) {
        if m.lastCheck.map({ Date().timeIntervalSince($0)>8 }) ?? true { m.reload() }
        if let w = notification.object as? NSWindow, w === settings, m.prefPage == .general {
            m.readSettings(force: false)
        }
    }
    func windowWillClose(_ notification:Notification) {
        if let w=notification.object as? NSWindow,w===lookup {input.input="";w.undoManager?.removeAllActions()}
        DispatchQueue.main.async { [weak self] in
            guard let self,self.m.hideDock,![self.window,self.settings,self.compact,self.lookup].contains(where:{$0?.isVisible==true}) else{return}
            NSApp.setActivationPolicy(.accessory)
        }
    }
    func present(_ w:NSWindow,activate:Bool=true) {
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        if w.isMiniaturized {w.deminiaturize(nil)}
        w.makeKeyAndOrderFront(nil)
        if activate { NSApp.activate(ignoringOtherApps:true) }
        if m.lastCheck.map({Date().timeIntervalSince($0)>8}) ?? true {m.reload()}
    }
    func show(_ d:Device?=nil, activate:Bool=true) {
        if let d {m.query="";m.tab=0;m.selected=d.id}
        compact.orderOut(nil)
        present(window,activate:activate)
    }
    func addDevice(_ d:Device,menu:NSMenu) {
        let item=NSMenuItem(title:d.local ? "本机："+d.name+"（"+d.ipv4+"）":d.name,action:nil,keyEquivalent:"")
        item.image=NSImage(systemSymbolName:d.symbol,accessibilityDescription:nil)
        let sub=NSMenu();sub.autoenablesItems=false
        for (t,value) in [("MagicDNS",d.domain),("IPv4",d.ipv4),("IPv6",d.ipv6)] where !value.isEmpty {
            sub.addItem(ActionItem(value,icon:"doc.on.doc"){[weak self] in self?.m.copy(value,t)})
        }
        sub.addItem(.separator())
        sub.addItem(ActionItem("在窗口中打开"){[weak self] in self?.show(d)})
        if d.usable {
            if d.canReceiveFiles {
                sub.addItem(ActionItem("发送文件…",enabled:m.canChoose(d)){ [weak self] in
                    DispatchQueue.main.async { self?.m.send(d) }
                })
            }
            sub.addItem(ActionItem("测试设备"){[weak self] in self?.show(d);self?.m.probe(d)
                DispatchQueue.main.asyncAfter(deadline:.now()+0.18){ self?.m.onScroll?("ping") }
            })
        }
        menu.addItem(item);menu.setSubmenu(sub,for:item)
    }
    func menuNeedsUpdate(_ menu:NSMenu) {
        menu.removeAllItems()
        if m.lastCheck.map({Date().timeIntervalSince($0)>10}) ?? true { m.reload() }
        let state=ActionItem(m.status.label,enabled:m.canConnect && !m.sending && !m.switching){[weak self] in self?.m.toggleNetwork()}
        let row = NSHostingView(rootView: ConnectionSwitch(m: m, dismissMenu: { [weak menu] in
            menu?.cancelTracking()
        }).padding(.horizontal, 14))
        row.sizingOptions = []
        row.frame = NSRect(x: 0, y: 0, width: 224, height: 36)
        row.autoresizingMask = [.width]
        state.view = row
        menu.addItem(state)
        if !m.status.login.isEmpty {
            menu.addItem(.separator())
            let title = m.status.account.isEmpty || m.status.account == m.status.login ? "账户设置…" : m.status.account
            let profile = ActionItem(title, icon:"person.crop.circle") { [weak self] in self?.m.settings(.account) }
            if let thumbnail=m.portrait.menuImage() { profile.image=thumbnail }
            profile.subtitle = m.status.login
            profile.toolTip = "账户设置…"
            menu.addItem(profile)
        }
        if !m.status.alerts.isEmpty {
            let symbol = m.status.trayIssueCount > 0 ? "exclamationmark.triangle" : "info.circle"
            menu.addItem(ActionItem(m.warningTitle,icon:symbol){[weak self] in self?.m.health()})
        }
        menu.addItem(.separator())
        if let job=m.transfer.progress {
            let item=ActionItem(job.label,icon:"arrow.up.doc") { [weak self] in self?.m.onShowTransfer?(job.destination) }
            item.subtitle=job.destination.name
            menu.addItem(item)
            menu.addItem(ActionItem("停止发送",enabled:!job.stopping){[weak self] in self?.m.stopTransfer()})
            menu.addItem(.separator())
        } else if let report=m.transfer.report, report.remaining>0 {
            menu.addItem(ActionItem("待重试 \(report.remaining) 个文件",icon:"arrow.clockwise"){
                [weak self] in self?.m.onShowTransfer?(report.destination)
            })
            menu.addItem(.separator())
        }
        if let me=m.status.mine {addDevice(me,menu:menu)}
        let devices=NSMenuItem(title:"网络设备",action:nil,keyEquivalent:"")
        let peers=NSMenu();peers.autoenablesItems=false
        for d in m.status.devices where !d.local {addDevice(d,menu:peers)}
        if peers.items.isEmpty {peers.addItem(ActionItem("暂无其他设备",enabled:false){})}
        menu.addItem(devices);menu.setSubmenu(peers,for:devices)
        let exit = ActionItem("出口节点"){[weak self] in self?.m.tab=1;self?.show()}
        if m.status.running, let node = m.status.exits.first(where: { $0.isExit }) {
            exit.subtitle = (node.online ? "正在使用 " : "出口节点离线 · ") + node.name
        }
        menu.addItem(exit)
        menu.addItem(.separator())
        menu.addItem(ActionItem("打开 Tailnet 中文"){[weak self] in self?.show()})
        menu.addItem(ActionItem("管理控制台…"){[weak self] in self?.m.admin()})
        menu.addItem(ActionItem("设置…",key:","){[weak self] in self?.m.settings()})
        menu.addItem(ActionItem("关于 Tailnet 中文"){[weak self] in self?.m.settings(.about)})
        menu.addItem(.separator())
        menu.addItem(ActionItem(m.status.running ? "退出（保持 VPN 连接）" : "退出 Tailnet 中文",key:"q"){NSApp.terminate(nil)})
    }
}
#if !GALLERY
@main struct Program {
    static func main() {
        let app=NSApplication.shared
        if let id=Bundle.main.bundleIdentifier, let other=NSRunningApplication.runningApplications(withBundleIdentifier:id).first(where:{$0.processIdentifier != ProcessInfo.processInfo.processIdentifier}) {
            other.activate(options:[.activateAllWindows])
            return
        }
        let runner=Launcher()
        app.setActivationPolicy(.regular);app.delegate=runner
        withExtendedLifetime(runner){app.run()}
    }
}

#endif
