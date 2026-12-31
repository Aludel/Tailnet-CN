import AppKit
import Foundation
import SwiftUI

private final class ErrorPipe:@unchecked Sendable {
    let reader=Pipe()
    let end=DispatchGroup()
    private var message=""
    func start() {
        end.enter()
        DispatchQueue.global(qos:.utility).async {
            let bytes=self.reader.fileHandleForReading.readDataToEndOfFile()
            self.message=ZH.clean(String(decoding:bytes.prefix(8192),as:UTF8.self))
            self.end.leave()
        }
    }
    func finish()->String { end.wait();return message }
}
enum LocalCommand {
    struct Result {
        var code: Int32
        var bytes: Data
        var error=""
        func failure(_ fallback:String)->String {error.isEmpty ? fallback:error}
        var text: String { String(decoding: bytes, as: UTF8.self) }
    }
    static let app = URL(fileURLWithPath: "/Applications/Tailscale.app", isDirectory: true)
    static let path = app.appendingPathComponent("Contents/MacOS/Tailscale").path
    static func run(_ args: [String], timeout: Double = 8, control: TransferStop? = nil) -> Result {
        #if GALLERY
        preconditionFailure("The gallery cannot run client commands")
        #else
        let binary=path
        let p = Process()
        let output = Pipe()
        p.executableURL = URL(fileURLWithPath: binary)
        p.arguments = args
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = output
        let errors=ErrorPipe()
        p.standardError=errors.reader
        var env = ProcessInfo.processInfo.environment
        env["LANG"] = "en_US.UTF-8"
        env["TAILSCALE_BE_CLI"] = "1"
        p.environment = env
        do {
            if let control {
                guard try control.start(p) else { return Result(code:-4,bytes:Data()) }
            } else { try p.run() }
        } catch {
            return Result(code:-1,bytes:Data(),error:FileManager.default.fileExists(atPath:binary) ? "Tailscale CLI unavailable" : "Tailscale client is not installed")
        }
        defer { control?.finished(p) }
        errors.start()
        let work = DispatchWorkItem { [weak p] in
            guard let p, p.isRunning else { return }
            p.terminate()
        }
        if timeout > 0 { DispatchQueue.global().asyncAfter(deadline:.now() + timeout, execute:work) }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        work.cancel()
        let why=errors.finish()
        return Result(code:p.terminationStatus, bytes:data,error:p.terminationReason == .uncaughtSignal ? "Tailscale CLI timed out":why)
        #endif
    }
}

struct Device: Identifiable {
    let id: String
    let nodeID: String
    let expiry: Date?
    let ownerID:String
    let target:Bool
    let isTagged:Bool
    let name: String
    let system: String
    let domain: String
    let ipv4: String
    let ipv6: String
    let local: Bool
    let online: Bool
    let own: Bool
    let active: Bool
    let direct: Bool
    let viaPeer: Bool
    let isExit: Bool
    let offersExit: Bool
    let rx: Int64
    let tx: Int64
    init(_ raw:[String:Any], local:Bool, owner:String?, running:Bool) {
        self.local=local
        let e = raw["KeyExpiry"] as? String ?? ""
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        expiry = fmt.date(from:e) ?? ISO8601DateFormatter().date(from:e)
        ownerID = (raw["UserID"] as? NSNumber)?.stringValue ?? ""
        target = (raw["TaildropTarget"] as? NSNumber)?.intValue == 1
        isTagged = !(raw["Tags"] as? [String] ?? []).isEmpty
        let ips = raw["TailscaleIPs"] as? [String] ?? []
        ipv4 = ips.first { a in
            var addr = in_addr()
            return inet_pton(AF_INET, a, &addr) == 1
        } ?? ""
        ipv6 = ips.first { a in
            var addr = in6_addr()
            return inet_pton(AF_INET6, a, &addr) == 1
        } ?? ""
        nodeID = raw["ID"] as? String ?? ""
        id = nodeID.isEmpty ? (local ? "localhost" : ipv4) : nodeID
        domain = (raw["DNSName"] as? String ?? "").trimmingCharacters(in:CharacterSet(charactersIn:"."))
        let h = domain.split(separator:".").first.map(String.init) ?? (raw["HostName"] as? String ?? "")
        name = h.isEmpty ? (domain.isEmpty ? (ipv4.isEmpty ? "当前设备" : ipv4) : domain) : h
        let os = raw["OS"] as? String ?? ""
        system = ["macos":"macOS","darwin":"macOS","windows":"Windows","ios":"iOS","android":"Android","linux":"Linux","tvos":"tvOS"][os.lowercased()] ?? (os.isEmpty ? "其他设备" : os)
        online = running && (raw["Online"] as? Bool ?? local)
        own = owner != nil && (raw["UserID"] as? NSNumber)?.stringValue == owner
        active = (raw["Active"] as? Bool ?? false) && online
        direct = !(raw["CurAddr"] as? String ?? "").isEmpty
        viaPeer = !(raw["PeerRelay"] as? String ?? "").isEmpty
        isExit = raw["ExitNode"] as? Bool ?? false
        offersExit = raw["ExitNodeOption"] as? Bool ?? false
        rx = (raw["RxBytes"] as? NSNumber)?.int64Value ?? 0
        tx = (raw["TxBytes"] as? NSNumber)?.int64Value ?? 0
    }
    var expiresIn:String {
        guard let expiry else {return "永不过期"}
        if expiry.timeIntervalSince1970 < 0 { return "永不过期" }
        if expiry < Date() {return "已过期"}
        let delta=Calendar.current.dateComponents([.year,.month,.day,.hour],from:Date(),to:expiry)
        if let n=delta.year,n>0{return "\(n) 年后"}
        if let n=delta.month,n>0{return "\(n) 个月后"}
        if let n=delta.day,n>0{return "\(n) 天后"}
        if let n=delta.hour,n>0{return "\(n) 小时后"}
        return "不到一小时"
    }
    var expiryText:String {
        guard let expiry,expiry.timeIntervalSince1970>0 else{return expiresIn}
        let fmt=DateFormatter();fmt.locale=Locale(identifier:"zh_CN");fmt.dateFormat="yyyy 年 M 月 d 日 HH:mm"
        return fmt.string(from:expiry)
    }
    var symbol:String {
        switch system {
        case "Windows":return "display"
        case "macOS":return "laptopcomputer"
        case "iOS","Android":return "iphone"
        case "Linux":return "server.rack"
        default:return "square.stack.3d.up"
        }
    }
    var route:String {
        if !online { return "离线" }
        if local { return "本机" }
        if !active { return "待测试" }
        if direct { return "点对点直连" }
        return viaPeer ? "设备中继" : "中继连接"
    }
    var usable:Bool { online && !local && !ipv4.isEmpty }
    static func bytes(_ val:Int64) -> String {
        var v = Double(val); var i = 0
        let u = ["B","KB","MB","GB","TB"]
        while v >= 1024 && i < u.count - 1 { v /= 1024; i += 1 }
        return (i == 0 ? String(Int64(v)) : String(format: "%.1f",v)) + " " + u[i]
    }
}

struct Snapshot {
    let version:String
    let state:String
    let devices:[Device]
    let issues:Int
    var login=""
    var account=""
    var names=[String:String]()
    var alerts=[String]()
    var pictureURL=""
    var screenTime:Bool { alerts.contains(where:{$0.localizedCaseInsensitiveContains("screen time")}) }
    var initial:String { (account.isEmpty ? login : account).first.map(String.init) ?? "人" }
    var mine:Device? { devices.first(where:{$0.local}) }
    var exits:[Device] { devices.filter{!$0.local && ($0.offersExit || $0.isExit)} }
    func ownerName(_ d:Device)->String { d.isTagged ? "已标记的设备" : names[d.ownerID] ?? (d.own ? "我的设备" : "其他设备") }
    var running: Bool { state == "Running" }
    var online:Int { devices.filter(\.online).count }
    var label:String {
        switch state {
        case "Running":return "已连接"
        case "Starting":return "正在连接"
        case "Stopped":return "已断开"
        case "NeedsLogin":return "需要登录"
        case "NeedsMachineAuth":return "等待管理员批准"
        case "InUseOtherUser":return "其他用户正在使用"
        case "NoState":return "未取得服务状态"
        case "Checking":return "正在读取"
        default:return "暂不可用"
        }
    }
    static func load() -> Snapshot {
        let r = LocalCommand.run(["status","--json"],timeout:7)
        guard let raw = (try? JSONSerialization.jsonObject(with:r.bytes)) as? [String:Any], let state = raw["BackendState"] as? String else {
            var failed=Snapshot(version:"",state:"Unavailable",devices:[],issues:1)
            failed.alerts=[r.failure(r.code==0 ? "Invalid status response":"Failed to query status")]
            return failed
        }
        let me = raw["Self"] as? [String:Any] ?? [:]
        let owner = (me["UserID"] as? NSNumber)?.stringValue
        let peers = (raw["Peer"] as? [String:[String:Any]] ?? [:]).values.map{Device($0,local:false,owner:owner,running:state == "Running")}.sorted { l,r in
            if l.online != r.online { return l.online }
            return l.name.localizedStandardCompare(r.name) == .orderedAscending
        }
        let list = (me.isEmpty ? [] : [Device(me,local:true,owner:owner,running:state == "Running")]) + peers
        let ver = (raw["Version"] as? String ?? "").split(separator:"-").first.map(String.init) ?? ""
        let users=raw["User"] as? [String:[String:Any]] ?? [:]
        let user=users[owner ?? ""] ?? [:]
        let alerts = raw["Health"] as? [String] ?? []
        var result=Snapshot(version:ver,state:state,devices:list,issues:alerts.count)
        result.login=user["LoginName"] as? String ?? ""
        result.account=user["DisplayName"] as? String ?? ""
        result.pictureURL=user["ProfilePicURL"] as? String ?? ""
        result.alerts=alerts
        if state=="NeedsLogin" && alerts.isEmpty { result.alerts=["Please sign in to establish the connection to your Tailscale network."] }
        if state=="NeedsMachineAuth" && alerts.isEmpty { result.alerts=["This device must be approved by an administrator before it can connect to the tailnet."] }
        if state=="InUseOtherUser" && alerts.isEmpty { result.alerts=["Tailscale is already in use by another user"] }
        for (k,u) in users { if let n=u["DisplayName"] as? String,!n.isEmpty {result.names[k] = n} }
        return result
    }
}
struct Probe {
    let path:String
    let delay:String
    let ok:Bool
    let time:Date
    var samples:[Double] = []
    var error=""
    static func parse(_ text:String) -> Probe {
        let lines = text.split(separator:"\n").filter { $0.lowercased().hasPrefix("pong from ") }
        guard let l=lines.last else {return Probe(path:"未收到响应",delay:"超时",ok:false,time:Date())}
        var ms = "已响应"
        if let r = l.range(of:#"<?[0-9]+(?:[.][0-9]+)?\s*(?:ms|µs|μs|s)\s*$"#,options:.regularExpression) {
            ms = l[r].replacingOccurrences(of:"ms",with:" 毫秒").replacingOccurrences(of:"µs",with:" 微秒").replacingOccurrences(of:"μs",with:" 微秒")
        }
        let path = l.contains("DERP") ? "中继连接" : l.localizedCaseInsensitiveContains("peer-relay") ? "设备中继" : l.contains(" via ") ? "点对点直连" : "已连通"
        var p=Probe(path:path,delay:ms,ok:true,time:Date())
        for l in lines {
            guard let last=l.split(separator:" ").last else{ continue }
            let v = String(last)
            guard let val=Double(v.filter{ $0.isNumber || $0=="." }) else { continue }
            let f:Double=v.hasSuffix("ms") ? 1 : v.hasSuffix("µs") || v.hasSuffix("μs") ? 0.001 : v.hasSuffix("s") ? 1000 : 1
            p.samples.append(val*f)
        }
        return p
    }
    static func test(_ d: Device) -> Probe {
        guard d.usable else { return parse("") }
        let r=LocalCommand.run(["ping","--c","4","--until-direct=false","--timeout","3s",d.ipv4],timeout:16)
        var result=parse(r.text)
        if !result.ok { result.error=r.failure(r.text.split(separator:"\n").last.map(String.init) ?? "no reply") }
        return result
    }
}

struct Connections:Decodable {
    let ShieldsUp:Bool?
    let CorpDNS:Bool?
    let RouteAll:Bool?
    let ExitNodeAllowLANAccess:Bool?
    let AdvertiseRoutes:[String]?
    var isExit:Bool { AdvertiseRoutes?.contains("0.0.0.0/0")==true || AdvertiseRoutes?.contains("::/0")==true }
    static func load()->Connections? {
        let r=LocalCommand.run(["debug","prefs"],timeout:5)
        return r.code==0 ? try? JSONDecoder().decode(Self.self,from:r.bytes) : nil
    }
}
