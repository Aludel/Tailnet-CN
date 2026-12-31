import Foundation

struct Phrase:Decodable {
    let e:String
    let z:String
    let p:String
    let t:[String]
    let f:String
}
struct ChineseFinding {
    let value:String
    let known:Bool
}
final class ZH {
    static let shared=ZH()
    var rows=[Phrase]()
    private var lookup=[String:String]()
    private var rules=[(Phrase,NSRegularExpression)]()
    var ruleCount:Int {rules.count}
    init() {
        let file=Bundle.main.url(forResource:"zh-Hans",withExtension:"json") ?? Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("zh-Hans.json")
        guard let contents=try? Data(contentsOf:file),let arr=try? JSONDecoder().decode([Phrase].self,from:contents) else{return}
        rows=arr
        for r in arr {
            lookup[r.e.lowercased()]=r.z
            if !r.p.isEmpty,let pattern=try? NSRegularExpression(pattern:r.p,options:[.caseInsensitive]) {rules.append((r,pattern))}
        }
    }
    static func clean(_ raw:String)->String {
        redacted(String(raw.prefix(4096)))
    }
    // Redact the full warning before dividing it into bounded translation requests.
    static func redacted(_ raw:String)->String {
        var value=raw
        let rules=[
           (#"(?i)\b(?:tskey-[A-Za-z0-9_-]+|(?:privkey|nodekey|machinekey|private|mkey|discokey):[A-Za-z0-9:/+=_-]+)"#,"[已隐藏密钥]"),
           (#"(?i)https?://(?:login|controlplane)\.tailscale\.com/(?:a|auth|login|register)/\S+"#,"[已隐藏登录链接]"),
           (#"(?i)(?:authorization:\s*(?:bearer|basic)\s+|(?:token|authkey|password|secret)\s*[:=]\s*)\S+"#,"[已隐藏凭据]")
        ]
        for (p,replacement) in rules { value=value.replacingOccurrences(of:p,with:replacement,options:.regularExpression) }
        return value.trimmingCharacters(in:.whitespacesAndNewlines)
    }
    static func normalize(_ raw:String)->String {
        raw.replacingOccurrences(of:"’",with:"'").replacingOccurrences(of:"‘",with:"'").replacingOccurrences(of:"“",with:"\"").replacingOccurrences(of:"”",with:"\"").split(whereSeparator:\.isWhitespace).joined(separator:" ")
    }
    private func match(_ value:String,depth:Int=0)->String? {
        if let exact=lookup[value.lowercased()] {return exact}
        if depth>3 || value.count>2300 {return nil}
        let span=NSRange(value.startIndex..<value.endIndex,in:value)
        for (r,rule) in rules {
            guard let match=rule.firstMatch(in:value,range:span), match.numberOfRanges==r.t.count else {continue}
            let mask=Array(r.f)
            var out=r.t[0]
            for i in 1..<match.numberOfRanges {
                guard let part=Range(match.range(at:i),in:value) else {continue}
                let token=String(value[part])
                out += (mask[i-1]=="1" ? (self.match(token,depth:depth+1) ?? token) : token) + r.t[i]
            }
            return out
        }
        return nil
    }
    func translate(_ raw:String, includeOriginal:Bool = true)->ChineseFinding {
        let original=Self.clean(raw)
        let line=Self.normalize(original)
        if line.isEmpty{return ChineseFinding(value:"未提供错误详情。",known:false)}
        if let val=match(line) {return ChineseFinding(value:val,known:true)}
        let parts=original.split(whereSeparator:\.isNewline).prefix(12)
        if parts.count>1 {
            let vals=parts.map{match(Self.normalize(String($0)))}
            if vals.contains(where:{$0 != nil}) {
                return ChineseFinding(value:zip(parts,vals).map{ $0.1 ?? (includeOriginal ? "未收录的提示（"+String($0.0)+"）" : "此行暂未收录。") }.joined(separator:"\n"),known:vals.allSatisfy{$0 != nil})
            }
        }
        if let i=line.range(of:": ",options:.backwards){
            let tail=String(line[i.upperBound...])
            if let known=match(tail) {return ChineseFinding(value:known+"\n"+String(line[..<i.lowerBound]),known:true)}
        }
        if let c=line.first, c.isNumber,let rawCode=line.split(separator:" ").first,let code=Int(rawCode),code>=400 && code<=599 {
            return ChineseFinding(value:(code>=500 ? "服务端返回错误" : "请求未被接受")+"（HTTP \(code)）"+(includeOriginal ? "\n"+original : ""),known:false)
        }
        return ChineseFinding(value:includeOriginal ? "这条提示暂未收录。以下是原文。\n"+original : "",known:false)
    }
    func summary(_ raw:String)->String {
        let pairs=[
            ("Screen Time","屏幕使用时间阻止了 Tailscale"),("network is down","网络不可用"),("DNS","DNS 配置问题"),
            ("exit node","出口节点异常"),("coordination server","网络状态未同步"),("relay server","中继服务器连接异常"),
            ("requires you to log in using your web browser","需要登录当前网络"),("logged out","已退出登录"),
            ("removed from the tailnet","设备已移除"),("encrypted connection","加密连接失败"),("Windows network","Windows 网络配置异常"),
            ("network category","Windows 网络配置失败"),("login","登录异常"),("security update","有可用的安全更新"),("update from version","有可用更新")
        ]
        if let entry=pairs.first(where:{raw.localizedCaseInsensitiveContains($0.0)}){return entry.1}
        let translated=translate(raw)
        return translated.known && translated.value.count<=24 ? translated.value : "Tailscale 连接提示"
    }
    func search(_ query:String)->[Phrase] {
        let t=Self.normalize(query)
        guard t.count>=2,t.count<200 else {return []}
        return Array(rows.filter{ $0.e.localizedCaseInsensitiveContains(t) || $0.z.localizedCaseInsensitiveContains(t) }.sorted{$0.e.count<$1.e.count}.prefix(25))
    }
}
