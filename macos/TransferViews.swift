import AppKit
import SwiftUI
import UniformTypeIdentifiers

private typealias TransferViewState<Value> = SwiftUI.State<Value>

struct ReviewContent: View {
    let device: Device
    let files: [TransferFile]
    let retry: Bool
    let respond: (Bool)->Void

    var totalSize: Int64 {
        files.reduce(Int64(0)) { acc, entry in
            let sum = acc.addingReportingOverflow(entry.bytes)
            return sum.overflow ? Int64.max : sum.partialValue
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:12) {
                Image(systemName:device.symbol).font(.system(size:26)).foregroundStyle(Color.accentColor)
                    .frame(width:38).accessibilityHidden(true)
                VStack(alignment:.leading,spacing:3) {
                    Text("发送到 "+device.name).font(.system(size:17,weight:.semibold))
                        .lineLimit(1).truncationMode(.middle).help(device.name)
                    Text(device.system+"  ·  "+device.ipv4).foregroundStyle(.secondary).monospacedDigit()
                }
            }.padding(.bottom,18)
            HStack {
                Text((retry ? "仅重试 " : "共 ")+String(files.count)+" 个文件").fontWeight(.medium)
                Spacer()
                Text("合计 "+Device.bytes(totalSize)).foregroundStyle(.secondary).monospacedDigit()
            }.padding(.bottom,8)
            ScrollView {
                LazyVStack(spacing:0) {
                    ForEach(files) { file in
                        HStack(spacing:10) {
                            Image(systemName:"doc").foregroundStyle(.secondary).accessibilityHidden(true)
                            Text(verbatim:file.reviewName).lineLimit(1).truncationMode(.middle)
                                .help(file.reviewName).frame(maxWidth:.infinity,alignment:.leading)
                            Text(Device.bytes(file.bytes)).font(.system(size:12)).monospacedDigit()
                                .foregroundStyle(.secondary).fixedSize()
                        }.padding(.horizontal,12).frame(height:39)
                        Divider().opacity(file.id == files.last?.id ? 0 : 0.55).padding(.horizontal,12).frame(height:1)
                    }
                }
            }
            .frame(height:CGFloat(min(files.count,6))*40)
            .background(RoundedRectangle(cornerRadius:9).fill(Color(nsColor:.textBackgroundColor)))
            .clipShape(RoundedRectangle(cornerRadius:9))
            .overlay(RoundedRectangle(cornerRadius:9).stroke(Color.secondary.opacity(0.17)))
            .accessibilityLabel("待发送文件清单")
            HStack(spacing:10) {
                Spacer()
                Button("取消"){respond(false)}.keyboardShortcut(.cancelAction).controlSize(.large)
                Button(retry ? "重新发送" : "发送"){respond(true)}
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .accessibilityIdentifier("TaildropConfirm")
            }.padding(.top,18)
        }
        .padding(.horizontal,22).padding(.top,18).padding(.bottom,17)
        .font(.system(size:13)).background(Color(nsColor:.windowBackgroundColor))
    }
}

// Only an explicit action on the send button approves a batch. A Return key
// left over from the system picker must never accept a second dialog.
@MainActor final class TransferReview: NSPanel {
    func finish(_ approved:Bool) {
        if NSApp.modalWindow === self { NSApp.stopModal(withCode:approved ? .OK : .cancel) }
    }
    override func cancelOperation(_ sender:Any?) { finish(false) }
    override func close() { finish(false);super.close() }
    override func sendEvent(_ event:NSEvent) {
        if event.type == .keyDown {
            if event.keyCode == 53 { finish(false);return }
            if event.keyCode == 36 || event.keyCode == 76 {return}
        }
        super.sendEvent(event)
    }
    static func build(_ batch:TransferBatch,retry:Bool)->TransferReview {
        let panel=TransferReview(contentRect:.zero,styleMask:[.titled,.closable],backing:.buffered,defer:false)
        panel.title=retry ? "确认重新发送文件" : "确认发送文件"
        panel.titlebarSeparatorStyle = .none
        panel.isReleasedWhenClosed=false
        panel.isFloatingPanel=false
        panel.hidesOnDeactivate=false
        let width=min(476,max(320,(NSScreen.main?.visibleFrame.width ?? 900)-48))
        let content=ReviewContent(device:batch.destination,files:batch.pending,retry:retry) { [weak panel] accepted in
            panel?.finish(accepted)
        }.frame(width:width).fixedSize(horizontal:false,vertical:true)
         .environment(\.locale,Locale(identifier:"zh_CN"))
        let host=NSHostingView(rootView:content)
        panel.contentView=host
        panel.setContentSize(host.fittingSize)
        panel.center()
        return panel
    }
    static func confirm(_ batch:TransferBatch,retry:Bool)->Bool {
        guard batch.remaining>0 else {return false}
        NSApp.activate(ignoringOtherApps:true)
        let panel=build(batch,retry:retry)
        defer { panel.orderOut(nil);panel.close() }
        return NSApp.runModal(for:panel) == .OK
    }
}

struct DropBox:View {
    @ObservedObject var m:PanelModel
    let d:Device
    @TransferViewState private var targeted=false
    var enabled:Bool {m.canChoose(d)}
    var prompt:String {
        if !d.online {return "设备离线，暂时无法发送。"}
        if m.transfer.acquiring?.id==d.id {return "正在核对文件清单…"}
        if !d.canReceiveFiles {return "这台设备暂时无法接收文件。"}
        if m.sending {return "另一批文件正在发送。"}
        if targeted && enabled {return "松开鼠标，\n核对待发送的文件…"}
        return "选择文件或将文件拖到这里，\n发送给这台设备…"
    }
    var zone:some View {
        let hot=targeted && enabled
        return VStack(spacing:10) {
            Image(systemName:"square.and.arrow.down").font(.system(size:18))
                .foregroundStyle(hot ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
                .accessibilityHidden(true)
            Text(prompt).multilineTextAlignment(.center).foregroundStyle(.secondary)
                .frame(minHeight:30)
            Button("选择文件…"){ m.send(d,inline:true) }.disabled(!enabled)
                .help("按住 ⌘ 或 Shift 可多选文件").accessibilityIdentifier("TaildropChoose")
        }.frame(maxWidth:.infinity,minHeight:116)
        .contentShape(Rectangle())
        .background(RoundedRectangle(cornerRadius:7).fill(Color.accentColor.opacity(hot ? 0.08:0)))
        .overlay(RoundedRectangle(cornerRadius:7).stroke(hot ? Color.accentColor:Color.secondary.opacity(0.4),
            style:StrokeStyle(lineWidth:1,dash:[6,6])).allowsHitTesting(false))
        .onDrop(of:[UTType.fileURL],isTargeted:$targeted){ items in
            guard enabled else {return false}
            return m.receive(items,for:d)
        }
    }
    @ViewBuilder func progressView(_ job:TransferProgress)->some View {
        VStack(alignment:.leading,spacing:8) {
            HStack(spacing:8) {
                Text(job.label).fontWeight(.semibold).monospacedDigit().lineLimit(1)
                Spacer(minLength:0)
                Button("停止发送"){m.stopTransfer()}.controlSize(.small).disabled(job.stopping)
                    .help("停止本次传输，保留已发送的文件")
            }
            Text(verbatim:job.name).lineLimit(1).truncationMode(.middle).help(job.name)
                .frame(maxWidth:.infinity,alignment:.leading)
            ProgressView(value:job.index>1 ? Double(job.index-1) : nil,total:Double(job.total))
                .progressViewStyle(.linear).accessibilityLabel("本次传输进度")
            Text("本批已发送 \(job.successes) / \(job.count) 个文件").font(.system(size:11))
                .monospacedDigit().foregroundStyle(.secondary)
        }.padding(.horizontal,14).frame(maxWidth:.infinity,minHeight:116,alignment:.leading)
        .background(RoundedRectangle(cornerRadius:7).fill(Color.block))
        .overlay(RoundedRectangle(cornerRadius:7).stroke(Color.secondary.opacity(0.14)))
    }
    var body:some View {
        VStack(spacing:7) {
            if let job=m.transfer.progress, d.sameRecipient(as:job.destination) {
                progressView(job)
            } else {
                zone
                if let batch=m.report(for:d) { TransferResults(m:m,d:d,batch:batch).id(batch.id) }
            }
        }.font(.system(size:13))
    }
}

struct TransferResults:View {
    @ObservedObject var m:PanelModel
    let d:Device
    let batch:TransferBatch
    let entries:[TransferFile]
    @TransferViewState private var expanded:Bool
    @TransferViewState private var page=0
    let pageSize=5
    init(m:PanelModel,d:Device,batch:TransferBatch) {
        self.m=m;self.d=d;self.batch=batch
        entries=batch.pending + batch.files.filter(\.sent)
        _expanded=TransferViewState(initialValue:batch.remaining>0)
    }
    @ViewBuilder func row(_ f:TransferFile)->some View {
        HStack(spacing:9) {
            Image(systemName:f.sent ? "checkmark.circle.fill":"exclamationmark.circle")
                .foregroundStyle(f.sent ? Color.green:Color.orange).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:2) {
                Text(verbatim:f.receiveName).lineLimit(1).truncationMode(.middle).help(f.reviewName)
                Text(f.reason).font(.system(size:11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal:false,vertical:true)
            }.frame(maxWidth:.infinity,alignment:.leading)
            if !f.original.isEmpty {
                Button("原因"){m.problem("传输失败",f.original)}.controlSize(.small)
                    .help("查看中文说明和原文")
            } else {
                Text(Device.bytes(f.bytes)).font(.system(size:11)).foregroundStyle(.secondary).fixedSize()
            }
        }.padding(.horizontal,10).padding(.vertical,7)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:7) {
            HStack(spacing:6){
                Button{expanded.toggle()} label:{
                    HStack(spacing:5){
                        Image(systemName:expanded ? "chevron.down":"chevron.right")
                            .font(.system(size:10,weight:.semibold)).frame(width:12)
                        Text(batch.summary).lineLimit(1).monospacedDigit().font(.system(size:12))
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help(expanded ? "收起明细":"展开明细")
                Spacer(minLength:0)
                if batch.remaining>0 {
                    Button("重试"){m.retryTransfer(batch)}.controlSize(.small)
                        .disabled(!m.canChoose(d)).help("仅重试未发送成功的文件")
                }
                IconButton(name:"xmark.circle.fill",label:"清除本次传输记录",size:13){m.clearReport(batch)}
                    .disabled(m.transfer.busy).foregroundStyle(.secondary)
            }.padding(.leading,2)
            if !batch.stopped.isEmpty {
                Text(batch.stopped).font(.system(size:12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal:false,vertical:true)
            }
            if expanded {
                let slice=entries.dropFirst(page*pageSize).prefix(pageSize)
                VStack(spacing:0) {
                    ForEach(slice){ f in
                        row(f)
                        if f.id != slice.last?.id {Divider().opacity(0.45).padding(.horizontal,10)}
                    }
                }.background(RoundedRectangle(cornerRadius:8).fill(Color.block))
                if entries.count>pageSize {
                    HStack{
                        Text("\(page+1) / \((entries.count+pageSize-1)/pageSize)").foregroundStyle(.secondary)
                        Spacer()
                        Button("上一页"){page-=1}.disabled(page==0)
                        Button("下一页"){page+=1}.disabled((page+1)*pageSize>=entries.count)
                    }.controlSize(.small).font(.system(size:12))
                }
            }
        }
    }
}
