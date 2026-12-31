import Foundation
import AppKit
import UniformTypeIdentifiers

// Only the one-shot file cp subprocess belongs to this cancellation handle.
final class TransferStop: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var requested = false
    var stopped: Bool { lock.withLock { requested } }
    func start(_ task: Process) throws -> Bool {
        try lock.withLock {
            guard !requested else { return false }
            try task.run()
            process = task
            return true
        }
    }
    func finished(_ task: Process) {
        lock.withLock { if process === task { process = nil } }
    }
    func cancel() {
        let child = lock.withLock { () -> Process? in
            guard !requested else { return nil }
            requested = true
            return process
        }
        if let child, child.isRunning { child.terminate() }
    }
}

extension Device {
    var canReceiveFiles: Bool {
        own && usable && target && !isTagged && !nodeID.isEmpty && !ownerID.isEmpty
    }
    func sameRecipient(as other: Device) -> Bool {
        own && !local && !isTagged && !nodeID.isEmpty &&
            nodeID == other.nodeID && ownerID == other.ownerID && ipv4 == other.ipv4
    }
}
extension Snapshot {
    func acceptsFiles(for device: Device) -> Bool {
        running && devices.contains { $0.canReceiveFiles && $0.sameRecipient(as:device) }
    }
}

struct TransferError: LocalizedError {
    let message: String
    init(_ problem: String) { message = problem }
    var errorDescription: String? { message }
}

struct TransferStamp: Equatable {
    let device: dev_t
    let inode: ino_t
    let size: Int64
    let seconds: Int
    let nanos: Int

    init(url: URL) throws {
        guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost",
              url.path.hasPrefix("/"), !url.path.contains("\0") else {
            throw TransferError("请选择本机上的普通文件。")
        }
        var info = stat()
        guard url.withUnsafeFileSystemRepresentation({ $0.map { Darwin.lstat($0, &info) } ?? -1 }) == 0 else {
            throw TransferError("有文件不存在或无法访问，请重新选择。")
        }
        let kind = info.st_mode & S_IFMT
        if kind == S_IFDIR { throw TransferError("选择中有文件夹。请多选其中的文件，或先压缩文件夹再发送。") }
        guard kind == S_IFREG, (try? url.resourceValues(forKeys:[.isAliasFileKey]))?.isAliasFile != true else {
            throw TransferError("请选择普通文件。替身、符号链接和特殊文件无法直接发送。")
        }
        device = info.st_dev
        inode = info.st_ino
        size = info.st_size
        seconds = info.st_mtimespec.tv_sec
        nanos = info.st_mtimespec.tv_nsec
    }
}

struct TransferFile: Identifiable {
    let id: Int
    var source: URL?
    let stamp: TransferStamp
    let name: String
    var receiveName: String
    var sent = false
    var reason = "未发送"
    var original = ""
    var reviewName: String { name == receiveName ? name : name+"  →  "+receiveName }
    var bytes: Int64 { stamp.size }

    func arguments(for device: Device) -> [String]? {
        guard let source else { return nil }
        var args = ["file","cp","--update-interval","0"]
        if name != receiveName { args += ["--name", receiveName] }
        return args + [source.path, device.ipv4+":"]
    }
}
struct TransferProgress {
    let destination: Device
    let index: Int
    let total: Int
    let name: String
    let successes: Int
    let count: Int
    var stopping = false
    var label: String { stopping ? "正在停止…" : "正在发送  \(index) / \(total)" }
}
struct TransferBatch: Identifiable {
    let id = UUID()
    let destination: Device
    var files: [TransferFile]
    var stopped = ""
    var pending: [TransferFile] { files.filter { !$0.sent } }
    var completed: Int { files.reduce(0) { $0 + ($1.sent ? 1 : 0) } }
    var remaining: Int { files.count-completed }
    var summary: String {
        remaining == 0 ? "已发送 \(completed) 个文件" : "已发送 \(completed) 个，待重试 \(remaining) 个"
    }
    static func prepare(_ urls: [URL], for device: Device) throws -> Self {
        guard device.canReceiveFiles else { throw TransferError("这台设备暂时无法接收文件，请刷新后重试。") }
        guard !urls.isEmpty else { throw TransferError("请选择要发送的文件。") }
        var seen = Set<String>()
        var files = [TransferFile]()
        let controls = CharacterSet(charactersIn:"\u{0000}"..."\u{001F}").union(CharacterSet(charactersIn:"\u{007F}"..."\u{009F}")).union(CharacterSet(charactersIn:"\u{2028}\u{2029}\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2066}\u{2067}\u{2068}\u{2069}"))
        for value in urls {
            let stamp = try TransferStamp(url:value)
            let url = value.standardizedFileURL
            guard try TransferStamp(url:url) == stamp else { throw TransferError("文件位置已变化，请重新选择。") }
            guard seen.insert(url.path).inserted else { continue }
            let name = url.lastPathComponent
            guard !name.isEmpty, name.rangeOfCharacter(from:controls) == nil else {
                throw TransferError("有文件名包含无法准确显示的字符，请重命名后重试。")
            }
            files.append(TransferFile(id:files.count,source:url,stamp:stamp,name:name,receiveName:name))
        }
        // Reserve existing output names before resolving collisions across folders.
        func key(_ name:String) -> String { name.precomposedStringWithCanonicalMapping.lowercased() }
        var reserved = Set(files.map { key($0.name) })
        var next = [String:Int]()
        for i in files.indices {
            let name = files[i].name
            let k = key(name)
            if var n = next[k] {
                let stem = (name as NSString).deletingPathExtension
                let ext = (name as NSString).pathExtension
                var candidate: String
                repeat {
                    n += 1
                    candidate = stem+" (\(n))"+(ext.isEmpty ? "" : "."+ext)
                } while !reserved.insert(key(candidate)).inserted
                files[i].receiveName = candidate
                next[k] = n
            } else { next[k] = 1 }
            guard files[i].receiveName.utf8.count <= 255 else {
                throw TransferError("有文件名过长，请缩短后再发送。")
            }
        }
        return TransferBatch(destination:device,files:files)
    }
}

struct TransferClient: Sendable {
    var review: @MainActor @Sendable (TransferBatch,Bool) -> Bool = { TransferReview.confirm($0,retry:$1) }
    var snapshot: @Sendable () -> Snapshot = { Snapshot.load() }
    var execute: @Sendable ([String],TransferStop) -> LocalCommand.Result = {
        LocalCommand.run($0,timeout:0,control:$1)
    }

    // Work on a private copy. No per-file status change can retarget this batch.
    func send(_ input:TransferBatch, control:TransferStop,
              progress:(TransferProgress)->Void) -> TransferBatch {
        var result = input
        result.stopped = ""
        let device = input.destination
        let todo = input.files.indices.filter { !input.files[$0].sent }
        var successes = input.files.count - todo.count
        for i in todo {
            result.files[i].reason = "未发送"
            result.files[i].original = ""
        }
        for (index,i) in todo.enumerated() {
            if control.stopped { result.stopped = "已停止发送"; break }
            let entry = input.files[i]
            progress(TransferProgress(destination:device,index:index+1,total:todo.count,
                 name:entry.receiveName,successes:successes,count:input.files.count))
            let fresh = snapshot()
            if control.stopped { result.stopped = "已停止发送"; break }
            guard fresh.acceptsFiles(for:device) else {
                result.stopped = "接收设备已变更或不可用，剩余文件未发送。"
                break
            }
            guard let url = entry.source, let args = entry.arguments(for:device),
                  let current = try? TransferStamp(url:url), current == entry.stamp else {
                result.files[i].reason = "文件已更改或移走，请重新选择"
                continue
            }
            if control.stopped { result.stopped = "已停止发送"; break }
            let response = execute(args,control)
            if response.code == 0 {
                successes += 1
                result.files[i].sent = true
                result.files[i].reason = "已发送"
                result.files[i].source = nil
            } else if control.stopped || response.code == -4 {
                result.files[i].reason = "已中断，请先检查接收设备"
                result.stopped = "已停止发送"
                break
            } else {
                result.files[i].reason = "传输失败"
                let raw = response.failure("Cannot send the selected file")
                    .replacingOccurrences(of:url.path,with:"[文件]")
                    .replacingOccurrences(of:url.absoluteString,with:"[文件]")
                    .replacingOccurrences(of:NSHomeDirectory(),with:"~")
                result.files[i].original = ZH.clean(raw)
            }
        }
        return result
    }
}

// Finder may resolve providers in a different order from the original drag.
// Never silently send a subset if a provider fails or cannot supply a file URL.
final class DropURLs: @unchecked Sendable {
    private var values: [URL?]
    private var remaining: Int
    private var completion: (([URL]?)->Void)?
    private var timeout: DispatchWorkItem?
    private init(count: Int, completion: @escaping ([URL]?)->Void) {
        values = [URL?](repeating:nil,count:count)
        remaining = count
        self.completion = completion
    }
    private func finish(_ files: [URL]?) {
        let notify = completion
        completion = nil
        timeout?.cancel()
        timeout = nil
        values.removeAll()
        notify?(files)
    }
    private func add(_ file: URL?, at i: Int) {
        guard completion != nil, values[i] == nil else { return }
        guard let file, file.isFileURL else { finish(nil); return }
        values[i] = file
        remaining -= 1
        if remaining == 0 { finish(values.compactMap { $0 }) }
    }
    static func load(_ items:[NSItemProvider], timeout:Double=20, completion:@escaping ([URL]?)->Void) {
        let type = UTType.fileURL.identifier
        guard !items.isEmpty, items.allSatisfy({$0.hasItemConformingToTypeIdentifier(type)}) else {
            DispatchQueue.main.async { completion(nil) }
            return
        }
        let group = DropURLs(count:items.count,completion:completion)
        let deadline = DispatchWorkItem { group.finish(nil) }
        group.timeout = deadline
        DispatchQueue.main.asyncAfter(deadline:.now()+timeout,execute:deadline)
        for (i,item) in items.enumerated() {
            item.loadDataRepresentation(forTypeIdentifier:type) { data,_ in
                if let data, let url = URL(dataRepresentation:data,relativeTo:nil), url.isFileURL {
                    DispatchQueue.main.async { group.add(url,at:i) }
                } else {
                    item.loadObject(ofClass:NSURL.self) { value,_ in
                        let file = value as? URL
                        DispatchQueue.main.async { group.add(file,at:i) }
                    }
                }
            }
        }
    }
}

struct TransferState {
    var request: UUID?
    var acquiring: Device?
    var inline = false
    var progress: TransferProgress?
    var control: TransferStop?
    var report: TransferBatch?
    var busy: Bool { request != nil || progress != nil }
    var recipient: Device? { progress?.destination ?? acquiring ?? report?.destination }
}

extension PanelModel {
    func checkTransferOwner() {
        guard let d = transfer.recipient else { return }
        if ["NeedsLogin","InUseOtherUser"].contains(status.state) ||
            status.mine.map({ !$0.ownerID.isEmpty && $0.ownerID != d.ownerID }) == true {
            transfer.control?.cancel()
            transfer = TransferState()
        }
    }
    func canChoose(_ d:Device) -> Bool {
        !transfer.busy && !switching && d.canReceiveFiles && status.acceptsFiles(for:d)
    }
    func report(for d:Device) -> TransferBatch? {
        guard let report=transfer.report, d.sameRecipient(as:report.destination) else { return nil }
        return report
    }
    func clearReport(_ report: TransferBatch) {
        if !transfer.busy && report.id == transfer.report?.id { transfer.report=nil }
    }
    private func reserve(_ device:Device,inline:Bool) -> UUID? {
        guard canChoose(device) else { return nil }
        let request = UUID()
        transfer.request=request
        transfer.acquiring=device
        transfer.inline=inline
        return request
    }
    private func release(_ id:UUID) {
        if transfer.request==id { transfer.request=nil;transfer.acquiring=nil;transfer.inline=false }
    }
    @MainActor static func picker(_ d:Device) -> NSOpenPanel {
        let panel=NSOpenPanel()
        panel.title="发送文件给 "+d.name
        panel.message="可按住 ⌘ 或 Shift 选择多个文件，下一步将显示发送清单。"
        panel.canChooseDirectories=false
        panel.canChooseFiles=true
        panel.allowsMultipleSelection=true
        panel.resolvesAliases=false
        panel.prompt="下一步"
        return panel
    }
    @MainActor func send(_ device:Device,inline:Bool=false) {
        guard let request=reserve(device,inline:inline) else {return}
        NSApp.activate(ignoringOtherApps:true)
        let panel=Self.picker(device)
        guard panel.runModal() == .OK else { release(request);return }
        prepareTransfer(panel.urls,for:device,request:request)
    }
    @MainActor func receive(_ providers:[NSItemProvider],for device:Device) -> Bool {
        guard !providers.isEmpty, let request=reserve(device,inline:true) else {return false}
        DropURLs.load(providers) { [weak self] urls in
            guard let self, self.transfer.request==request else {return}
            guard let urls else {
                self.release(request)
                self.announce("未能读取全部文件，请从访达重新拖入，或点“选择文件…”。",seconds:6)
                return
            }
            self.prepareTransfer(urls,for:device,request:request)
        }
        return true
    }
    @MainActor private func prepareTransfer(_ urls:[URL],for device:Device,request:UUID) {
        guard transfer.request==request else {return}
        Task { @MainActor [weak self] in
            let batch = await Task.detached(priority:.userInitiated) {
                Result { try TransferBatch.prepare(urls,for:device) }
            }.value
            guard let self, self.transfer.request==request else {return}
            switch batch {
            case .success(let value): self.review(value,request:request,retry:false)
            case .failure(let issue):
                if !self.transfer.inline { self.onShowTransfer?(device) }
                self.release(request)
                self.announce(issue.localizedDescription,seconds:6)
            }
        }
    }
    @MainActor func retryTransfer(_ batch:TransferBatch) {
        guard transfer.report?.id==batch.id, batch.remaining>0,
              let target=device(batch.destination.id), target.sameRecipient(as:batch.destination),
              let request=reserve(target,inline:true) else {return}
        review(batch,request:request,retry:true)
    }
    @MainActor private func review(_ batch:TransferBatch,request:UUID,retry:Bool) {
        let target=batch.destination
        guard transfer.request==request else { return }
        defer { release(request) }
        let stayHere=transfer.inline
        guard !switching, status.acceptsFiles(for:target),
              !stayHere || (tab==0 && current?.id==target.id) else { announce("接收设备已变化，本批未发送。");return }
        guard transferClient.review(batch,retry) else { return }
        guard transfer.request==request,!switching,status.acceptsFiles(for:target),
              !stayHere || (tab==0 && current?.id==target.id) else {
            announce("接收设备已变化，本批未发送。");return
        }
        let control=TransferStop()
        let pending=batch.pending
        guard let first=pending.first else {return}
        let firstProgress=TransferProgress(destination:target,index:1,total:pending.count,
              name:first.receiveName,successes:batch.completed,count:batch.files.count)
        transfer=TransferState(progress:firstProgress,control:control)
        if !stayHere { onShowTransfer?(target) }
        let client=transferClient
        let paint: @MainActor @Sendable (TransferProgress)->Void = { [weak self] progress in
            guard let self,self.transfer.control===control,!control.stopped else {return}
            self.transfer.progress=progress
        }
        Task { @MainActor [weak self] in
            let result=await Task.detached(priority:.userInitiated) {
                client.send(batch,control:control) { progress in
                    DispatchQueue.main.async { paint(progress) }
                }
            }.value
            guard let self, self.transfer.control===control else {return}
            self.transfer=TransferState(report:result)
            if self.current?.id != target.id || self.tab != 0 { self.announce(result.summary+" · "+target.name,seconds:6) }
            self.onChange?()
        }
    }
    func stopTransfer() {
        guard let control=transfer.control, !control.stopped else {return}
        transfer.progress?.stopping=true
        control.cancel()
    }
}
