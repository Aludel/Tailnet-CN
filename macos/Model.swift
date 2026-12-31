import AppKit
import SwiftUI

enum SettingsPage: String, CaseIterable {
    case account = "账户"
    case general = "设置"
    case diagnostics = "故障排查"
    case about = "关于"

    var symbol: String {
        switch self {
        case .account: return "person.crop.circle"
        case .general: return "slider.horizontal.3"
        case .diagnostics: return "ladybug"
        case .about: return "info.circle"
        }
    }
}

struct HealthMessage {
    let original: String
    let summary: String
    let parts: [String]
    let local: [ChineseFinding]

    init(_ raw: String) {
        original = ZH.redacted(raw)
        summary = ZH.shared.summary(original)
        // The existing translator supports up to 4,096 characters and 12 lines per request.
        var rest = original[...]
        var chunks = [String]()
        while !rest.isEmpty {
            let prefix = rest.prefix(4096)
            var end = prefix.endIndex
            var lines = 1
            for i in prefix.indices where prefix[i].isNewline {
                if lines == 12 { end = i; break }
                lines += 1
            }
            if end == prefix.endIndex, end != rest.endIndex,
               let space = prefix.lastIndex(where: \.isWhitespace), space > rest.startIndex {
                end = space
            }
            let part = rest[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
            if !part.isEmpty { chunks.append(part) }
            rest = rest[end...].drop(while: \.isWhitespace)
        }
        parts = chunks.isEmpty ? [""] : chunks
        local = parts.map { ZH.shared.translate($0, includeOriginal: false) }
    }

    func explanation(translations: [String: String], pending: Set<String>) -> (text: String, machine: Bool) {
        var lines = [String]()
        var machine = false, waiting = false, missing = false
        for (part, entry) in zip(parts, local) {
            if let result = translations[part] {
                lines.append(result)
                machine = true
            } else if !entry.known && pending.contains(part) {
                waiting = true
            } else if entry.value.isEmpty {
                missing = true
            } else {
                lines.append(entry.value)
            }
        }
        if waiting {
            lines.append("正在本机翻译…")
        } else if missing {
            lines.append(lines.isEmpty ? "本机词库未收录此提示。可在“翻译提示”中检查离线翻译。" : "部分内容暂未收录，请参阅原文。")
        }
        return (lines.joined(separator: "\n"), machine)
    }
}

final class PanelModel:ObservableObject {
    let portrait=AccountPortrait()
    @Published var status=Snapshot(version:"",state:"Checking",devices:[],issues:0) {
        didSet {
            if oldValue.alerts != status.alerts { healthMessages = status.alerts.map(HealthMessage.init) }
            checkTransferOwner()
        }
    }
    private(set) var healthMessages = [HealthMessage]()
    var healthOriginals: String { healthMessages.map(\.original).joined(separator: "\n") }
    @Published var selected:String=""
    @Published var query=""
    @Published var loading=false
    @Published var testing=Set<String>()
    @Published var probes=[String:Probe]()
    @Published var transfer = TransferState()
    var sending:Bool { transfer.progress != nil }
    var onShowTransfer:((Device)->Void)?
    var transferClient = TransferClient()
    @Published var switching=false
    @Published var notice=""
    @Published var translatedProblems=[String:String]()
    @Published private(set) var pendingTranslations = Set<String>()
    private var warnTask:Task<Void,Never>?
    private var previousWarnings=[String]()
    func translateWarnings(_ force:Bool=false){
        let problems=healthMessages.flatMap(\.parts)
        if !force && previousWarnings==problems{return}
        warnTask?.cancel();previousWarnings=problems
        translatedProblems=translatedProblems.filter{problems.contains($0.key)}
        var seen = Set<String>()
        let pending = problems.filter { seen.insert($0).inserted && translatedProblems[$0] == nil && AppleLocal.shouldTranslate($0) }
        pendingTranslations = Set(pending)
        guard !pending.isEmpty else{return}
        warnTask=Task{ @MainActor [weak self] in
            for raw in pending {
                if Task.isCancelled{return}
                let result = await AppleLocal.machine(raw)
                guard let self, !Task.isCancelled, self.previousWarnings == problems else { return }
                if let result { self.translatedProblems[raw] = result }
                self.pendingTranslations.remove(raw)
            }
        }
    }
    @Published var lastCheck:Date?
    #if GALLERY
    @Published var hideDock = false
    @Published var pins = Set<String>()
    #else
    @Published var hideDock=UserDefaults.standard.bool(forKey:"hideDock") {didSet{UserDefaults.standard.set(hideDock,forKey:"hideDock")}}
    @Published var pins=Set(UserDefaults.standard.stringArray(forKey:"Pinned") ?? [])
    #endif
    @Published var tab=0
    @Published var exitChoice=""
    @Published var preferences:Connections?
    @Published private(set) var readingSettings = false
    private var lastSettingsRead: Date?
    private var repeatSettingsRead = false
    var settingsReadFailed: Bool { preferences == nil && lastSettingsRead != nil }
    @Published private(set) var prefPage: SettingsPage = .general
    var onLookup:((String)->Void)?
    var onSettings:(()->Void)?
    var onCompact:(()->Void)?
    var onScroll:((String)->Void)?
    var currentExit:Device? { status.exits.first{ $0.id==exitChoice } ?? status.exits.first }
    var parts:[(String,[Device])] {
        let v=visible
        let pinned=v.filter{pins.contains($0.id)}
        var parts:[(String,[Device])] = pinned.isEmpty ? [] : [("已置顶",pinned)]
        for d in v {
            let group=status.ownerName(d)
            if let i=parts.firstIndex(where:{$0.0==group}) { parts[i].1.append(d) } else { parts.append((group,[d])) }
        }
        return parts
    }
    func pin(_ d:Device) {
        if pins.contains(d.id) {pins.remove(d.id)} else { pins.insert(d.id) }
        #if !GALLERY
        UserDefaults.standard.set(Array(pins),forKey:"Pinned")
        #endif
    }
    func settings(_ page: SettingsPage = .general) {
        selectSettingsPage(page)
        onSettings?()
    }
    func selectSettingsPage(_ page: SettingsPage) {
        if prefPage != page { prefPage = page }
        if page == .general { readSettings(force: false) }
        if page == .diagnostics, lastCheck.map({ Date().timeIntervalSince($0) > 8 }) ?? true { reload() }
    }
    func readSettings(force: Bool = true) {
        if readingSettings {
            if force { repeatSettingsRead = true }
            return
        }
        if !force, let lastSettingsRead, Date().timeIntervalSince(lastSettingsRead) < 8 { return }
        readingSettings = true
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Connections.load()
            DispatchQueue.main.async {
                self.readingSettings = false
                if self.repeatSettingsRead {
                    self.repeatSettingsRead = false
                    self.readSettings()
                    return
                }
                self.lastSettingsRead = Date()
                self.preferences = result
            }
        }
    }
    private var token=UUID()
    var onChange:(()->Void)?
    var visible:[Device] {
        let q=query.trimmingCharacters(in:.whitespacesAndNewlines)
        if q.isEmpty {return status.devices}
        return status.devices.filter { d in [d.ipv4,d.ipv6,d.domain,d.name,d.system,d.local ? "本机":"远程设备",d.online ? "在线":"离线"].joined(separator:" ").localizedCaseInsensitiveContains(q) }
    }
    var current: Device? { visible.first{$0.id==selected} ?? visible.first }
    func device(_ id:String) -> Device? { status.devices.first{$0.id==id} }
    var canConnect:Bool { status.running || status.state=="Stopped" }
    func announce(_ message:String,seconds:Double=3.5) {
        let new=UUID();token=new;notice=message
        DispatchQueue.main.asyncAfter(deadline:.now()+seconds) { [weak self] in if self?.token==new { self?.notice="" } }
    }
    func reload() {
        guard !loading else { return }
        loading=true
        DispatchQueue.global(qos:.userInitiated).async {
            let snapshot=Snapshot.load()
            DispatchQueue.main.async {
                self.portrait.sync(login:snapshot.login,source:snapshot.pictureURL)
                self.status=snapshot
                self.translateWarnings()
                self.loading=false
                self.lastCheck=Date()
                if self.device(self.selected)==nil {
                    self.selected=snapshot.devices.first?.id ?? ""
                }
                self.probes = self.probes.filter { key, result in self.device(key)?.online==true && Date().timeIntervalSince(result.time)<180 }
                self.onChange?()
            }
        }
    }
    func copy(_ text:String, _ label:String) {
        guard !text.isEmpty else {return}
        let p=NSPasteboard.general
        p.clearContents()
        if p.setString(text,forType:.string) { announce("已复制"+label) }
    }
    func probe(_ d:Device) {
        guard d.usable, !testing.contains(d.id) else {return}
        testing.insert(d.id)
        DispatchQueue.global(qos:.userInitiated).async {
            let result=Probe.test(d)
            DispatchQueue.main.async {
                self.testing.remove(d.id)
                self.probes[d.id]=result
                if !result.ok { self.problem("连接测试失败",result.error.isEmpty ? "no reply":result.error) }
                self.onChange?()
            }
        }
    }
    func toggleNetwork() {
        guard canConnect && !switching && !sending else {return}
        let disconnect=status.running
        if disconnect {
            let a=NSAlert()
            a.messageText="断开本机的 Tailscale 连接？"
            a.informativeText="通过 Tailscale 建立的 SSH 和 Orca 远程连接也会中断。如只想关闭中文面板，请关闭窗口或按 ⌘Q。"
            a.alertStyle = .warning
            a.addButton(withTitle:"保持连接")
            a.addButton(withTitle:"断开网络").hasDestructiveAction=true
            guard a.runModal() == .alertSecondButtonReturn else {return}
        }
        switching=true
        DispatchQueue.global(qos:.userInitiated).async {
            let r=LocalCommand.run([disconnect ? "down" : "up"],timeout:18)
            DispatchQueue.main.async {
                self.switching=false; self.reload()
                if r.code==0 {self.announce(disconnect ? "已断开网络":"已请求连接")} else {self.problem(disconnect ? "无法断开连接":"无法连接",r.failure("Client operation failed"))}
            }
        }
    }
    func switchLabel() -> String {switching ? "正在处理…" : status.running ? "断开连接…" : "连接网络"}
    func openOfficial() {
        NSWorkspace.shared.openApplication(at:LocalCommand.app,configuration:NSWorkspace.OpenConfiguration()) { _,error in
            DispatchQueue.main.async { self.announce(error == nil ? "从菜单栏的 Tailscale 图标打开原版菜单" : "请先安装官方 Tailscale 客户端") }
        }
    }
    func open(_ str:String) { if let url=URL(string:str) { NSWorkspace.shared.open(url) } }
    func admin(_ device:Device?=nil) {
        let ip=device?.ipv4 ?? ""
        open("https://login.tailscale.com/admin/machines"+(ip.isEmpty ? "" : "/"+ip))
    }
    var warningTitle:String {
        if status.alerts.count>1 {return "\(status.alerts.count) 个问题"}
        return status.alerts.first.map{ZH.shared.summary($0)} ?? "故障排查"
    }
    var warningBody:String {
        status.alerts.map{raw in let key=ZH.clean(raw);if let value=translatedProblems[key]{return AppleLocal.display(key,value)};return ZH.shared.translate(key).value}.joined(separator:"\n\n")
    }
    func problem(_ title:String,_ input:String) {
        let safe=ZH.clean(input)
        Task { @MainActor [weak self] in
            guard let self else{return}
            let answer=await AppleLocal.machine(safe)
            let a=NSAlert();a.alertStyle = .warning
            a.messageText=title
            a.informativeText=String(AppleLocal.display(safe,answer).prefix(800))
            a.addButton(withTitle:"好");a.addButton(withTitle:"查看详情…")
            if a.runModal() == .alertSecondButtonReturn {self.onLookup?(safe)}
        }
    }
    func health() {
        settings(.diagnostics)
    }
    func helpOfficial(_ name:String,_ detail:String="") {
        let a=NSAlert()
        a.messageText=name
        a.informativeText=detail+"\n\n此项由原版 Tailscale 管理。请在原版窗口点右上角的调节图标，然后选择 Settings（设置）。"
        a.addButton(withTitle:"好");a.addButton(withTitle:"打开原版")
        if a.runModal() == .alertSecondButtonReturn { openOfficial() }
    }
    func change(_ flag:String,_ value:Bool,_ label:String) {
        guard ["shields-up","accept-dns","accept-routes","advertise-exit-node","exit-node-allow-lan-access"].contains(flag) else {return}
        let yes=flag=="shields-up" ? !value:value
        confirmSetting("--"+flag+"="+(value ? "true":"false"),title:(yes ? "开启" : "关闭")+"“"+label+"”？")
    }
    func useExit(_ target:Device?) {
        if let d=target,!d.offersExit || !d.usable || !status.exits.contains(where:{$0.ipv4==d.ipv4 && $0.id==d.id}) {return}
        confirmSetting("--exit-node="+(target?.ipv4 ?? ""),title:target.map{"通过“"+$0.name+"”访问互联网？"} ?? "停止使用出口节点？")
    }
    private func confirmSetting(_ argument:String,title:String) {
        guard !switching,status.running,!sending else {return}
        let a=NSAlert();a.alertStyle = .warning
        a.messageText=title;a.informativeText="这会改变本机 Tailscale 的网络设置，可能影响联网或中断远程连接。"
        a.addButton(withTitle:"取消");a.addButton(withTitle:"确认更改")
        guard a.runModal() == .alertSecondButtonReturn else{return}
        switching=true
        DispatchQueue.global(qos:.userInitiated).async {
            let result=LocalCommand.run(["set",argument],timeout:10)
            DispatchQueue.main.async {
                self.switching=false; self.readSettings(); self.reload()
                if result.code != 0 {self.problem("设置未能应用",result.failure("Failed to apply setting"))}
            }
        }
    }
    func downloads() {
        if let url=FileManager.default.urls(for:.downloadsDirectory,in:.userDomainMask).first {NSWorkspace.shared.open(url)}
    }
    func mayQuit() -> Bool {
        if !sending {return true}
        let a=NSAlert()
        a.messageText="文件正在发送"
        a.informativeText="已发送的文件会保留。可以等待本批发送完成，或先停止发送再退出。"
        a.addButton(withTitle:"继续发送")
        a.addButton(withTitle:"停止发送")
        if a.runModal() == .alertSecondButtonReturn { stopTransfer() }
        return false
    }
}
