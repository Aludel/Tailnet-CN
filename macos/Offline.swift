import AppKit
import SwiftUI
import Translation

enum AppleLocal {
    static let source=Locale.Language(identifier:"en")
    static let target=Locale.Language(identifier:"zh-Hans")
    static func installed() async -> Bool {
        await LanguageAvailability().status(from:source,to:target) == .installed
    }
    static func shouldTranslate(_ raw:String) -> Bool {
        let text=ZH.clean(raw)
        if text.isEmpty || text.range(of:"[A-Za-z]{2,}",options:.regularExpression)==nil{return false}
        let local=ZH.shared.translate(text)
        if !local.known {return true}
        if local.value.range(of:"[A-Za-z]+(?: +[A-Za-z]+){3,}",options:.regularExpression) != nil &&
            !text.contains("http") && !text.contains("command") {return true}
        return false
    }
    static func machine(_ input:String) async ->String? {
        let text=ZH.clean(input)
        guard !Task.isCancelled,shouldTranslate(text),await installed(),!Task.isCancelled else {return nil}
        do {
            let session=TranslationSession(installedSource:source,target:target)
            let translated=try await session.translate(text)
            guard !Task.isCancelled else {return nil}
            let cn=ZH.clean(translated.targetText)
            return cn.isEmpty || cn==text ? nil:cn
        } catch {return nil}
    }
    static func display(_ input:String, _ machine:String?=nil)->String {
        let raw=ZH.clean(input)
        if let machine {return "离线机翻\n"+machine+"\n\n原文\n"+raw}
        let result=ZH.shared.translate(raw)
        if !result.known {return result.value}
        return result.value+"\n\n原文\n"+raw
    }
}
final class LookupModel:ObservableObject {
    @Published var input="" {
        didSet { if oldValue != input { update() } }
    }
    @Published var machineText:String?
    @Published var translating=false
    @Published var installed=false
    @Published var setup=false
    @Published var config:TranslationSession.Configuration?
    @Published var note="正在检查离线翻译…"
    var stateChanged:(()->Void)?
    var dismiss:(()->Void)?
    private var job:Task<Void,Never>?
    func inspect() {
        Task { @MainActor [weak self] in
            guard let self else{return}
            let ok=await AppleLocal.installed()
            if self.setup{return}
            self.installed=ok
            self.note=ok ? "英中离线翻译已启用" : "英中离线语言包尚未安装"
            if ok {self.update()}
        }
    }
    func request() {
        guard !setup else{return}
        note="正在准备英中离线翻译…"
        setup=true
        if config == nil {config = .init(source:AppleLocal.source,target:AppleLocal.target)}
        else {config?.invalidate()}
    }
    @MainActor func prepare(_ session:TranslationSession) async {
        do {
            try await session.prepareTranslation()
            installed=await AppleLocal.installed()
            note=installed ? "英中离线翻译已启用" : "正在等待系统安装语言包"
        } catch {
            installed=await AppleLocal.installed()
            note=installed ? "英中离线翻译已启用" : "下载未完成，可重试。原有词库仍可用。"
        }
        setup=false
        if installed {update();stateChanged?()}
    }
    func update(){
        job?.cancel()
        machineText=nil;translating=false
        let raw=ZH.clean(input)
        guard installed,AppleLocal.shouldTranslate(raw),raw.count>=3 else {return}
        translating=true
        job=Task { @MainActor [weak self] in
            do {try await Task.sleep(nanoseconds:380_000_000)} catch {return}
            let answer=await AppleLocal.machine(raw)
            guard let self,!Task.isCancelled,ZH.clean(self.input)==raw else {return}
            self.machineText=answer;self.translating=false
        }
    }
}
