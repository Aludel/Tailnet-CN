import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Translation

private typealias ViewState<T> = SwiftUI.State<T>

extension Color {
    static var panel:Color {Color(nsColor:.textBackgroundColor)}
    static var hair:Color {Color(nsColor:.separatorColor)}
    static var block:Color {Color.primary.opacity(0.038)}
    static var active:Color {Color.accentColor}
    static var live:Color {Color(nsColor:.systemGreen)}
}
struct Dot:View {
    let online:Bool
    var body:some View { Circle().fill(online ? Color.live : Color.secondary.opacity(0.6)).frame(width:8,height:8).accessibilityHidden(true) }
}
struct IconButton:View {
    let name:String
    let label:String
    var size:CGFloat=15
    let job:()->Void
    @ViewState private var over=false
    @Environment(\.isEnabled) private var enabled
    var body:some View {
        Button(action:job) {
            Image(systemName:name).font(.system(size:size)).frame(width:26,height:26)
                .contentShape(Rectangle())
                .contentShape(.focusEffect, RoundedRectangle(cornerRadius:6))
                .background(RoundedRectangle(cornerRadius:6).fill(Color.primary.opacity(over && enabled ? 0.075:0)))
        }.onHover{over=$0}.buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
}
struct ConnectionSwitch: View {
    @ObservedObject var m: PanelModel
    var dismissMenu: (() -> Void)?

    private func request(_ running: Bool) {
        guard running != m.status.running, m.canConnect, !m.sending, !m.switching else { return }
        dismissMenu?()
        m.toggleNetwork()
    }
    var body: some View {
        let label = m.switching ? "正在处理…" : m.status.state == "Stopped" ? "未连接" : m.status.label
        HStack(spacing: 8) {
            if dismissMenu != nil {
                Button { request(!m.status.running) } label: {
                    Text(label).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHidden(true)
            }
            Toggle("Tailscale VPN 状态", isOn: Binding(get: { m.status.running }, set: request))
                .labelsHidden().toggleStyle(.switch).accessibilityValue(label)
        }.disabled(!m.canConnect || m.sending || m.switching).help(m.switchLabel())
    }
}

struct ExitNodeSymbol: View {
    var body: some View {
        if let image = PanelIcon.exitNodeImage {
            Image(nsImage: image).renderingMode(.template).resizable().scaledToFit()
                .frame(width: 30, height: 22).accessibilityHidden(true)
        } else {
            Image(systemName:"rectangle.portrait.and.arrow.right")
        }
    }
}

struct SideBar:View {
    @ObservedObject var m:PanelModel
    @ViewState private var hoveredTab:Int?
    func row<Icon: View>(_ index:Int,_ title:String, @ViewBuilder icon: () -> Icon)->some View {
        Button {
            m.tab=index
        } label:{
            HStack(spacing:7) {
                icon().frame(width:21).font(.system(size:15)).foregroundStyle(Color.accentColor)
                Text(title).font(.system(size:14))
                Spacer()
            }.padding(.horizontal,11).frame(height:34)
                .foregroundStyle(Color.primary)
                .background(RoundedRectangle(cornerRadius:6).fill(Color.primary.opacity(m.tab==index ? 0.105 : hoveredTab==index ? 0.047:0)))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityAddTraits(m.tab==index ? .isSelected : [])
            .onHover{ active in if active {hoveredTab=index} else if hoveredTab==index {hoveredTab=nil} }
    }
    var body:some View {
        VStack(spacing:1){
            row(0,"设备") { Image(systemName:"macbook.and.iphone") }
            row(1,"出口节点") { ExitNodeSymbol() }
            Spacer()
            if let job=m.transfer.progress, m.current?.id != job.destination.id || m.tab != 0 {
                VStack(alignment:.leading,spacing:7) {
                    Button {m.onShowTransfer?(job.destination)} label:{
                        VStack(alignment:.leading,spacing:3) {
                            Label(job.label,systemImage:"arrow.up.doc").font(.system(size:12,weight:.medium))
                            Text(job.destination.name).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                        }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("查看传输进度")
                    Button("停止发送"){m.stopTransfer()}.disabled(job.stopping).controlSize(.small)
                }.padding(9).background(RoundedRectangle(cornerRadius:8).fill(Color.block)).padding(.bottom,5)
            }
            if !m.status.alerts.isEmpty {
                Button {m.health()} label:{
                    HStack(alignment:.top,spacing:8) {
                        Image(systemName:"exclamationmark.octagon.fill").font(.system(size:15))
                        VStack(alignment:.leading,spacing:2) {
                            Text(m.warningTitle).fontWeight(.bold).lineLimit(2)
                            Text(m.warningBody).lineLimit(2)
                        }.multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
                        Spacer(minLength:0)
                    }.font(.system(size:13)).foregroundStyle(.white)
                        .padding(10).frame(maxWidth:.infinity,alignment:.leading)
                        .background(RoundedRectangle(cornerRadius:10).fill(Color(red:0.91,green:0.20,blue:0.20)))
                }.buttonStyle(.plain).help("查看详情")
            }
        }.padding(10).background(.regularMaterial,ignoresSafeAreaEdges:[]).background(Color(nsColor:.windowBackgroundColor),ignoresSafeAreaEdges:[]).clipped()
    }
}
struct LiveFind:View {
    @Binding var text:String
    var body:some View {
        HStack(spacing:10) {
            Image(systemName:"magnifyingglass").font(.system(size:13,weight:.semibold)).foregroundStyle(.tertiary)
            TextField("搜索…",text:$text).textFieldStyle(.plain).font(.system(size:13))
            Button { text="" } label:{ Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary) }
                .buttonStyle(.plain).help("清除搜索").accessibilityLabel("清除搜索")
                .opacity(text.isEmpty ? 0:1).disabled(text.isEmpty).accessibilityHidden(text.isEmpty)
        }.padding(.horizontal,11).frame(height:32).background(RoundedRectangle(cornerRadius:5).fill(Color.primary.opacity(0.055)))
    }
}
struct DeviceList:View {
    @ObservedObject var m:PanelModel
    var exit=false
    var compact=false
    @ViewState private var find=""
    @ViewState private var hovered:String?
    var sections:[(String,[Device])] {
        if !exit { return m.parts }
        return [("可用的出口节点",m.status.exits.filter{d in find.isEmpty || d.name.localizedCaseInsensitiveContains(find) || d.ipv4.contains(find)})]
    }
    @ViewBuilder func deviceRow(_ d:Device)->some View {
        let on=(exit ? m.currentExit:m.current)?.id==d.id
        Button {
            if exit {m.exitChoice=d.id} else {m.selected=d.id}
            if compact {m.onCompact?()}
        } label:{
            VStack(alignment:.leading,spacing:2) {
                HStack(spacing:6){
                    Dot(online:d.online)
                    Text(d.name).lineLimit(1)
                    if d.local {Image(systemName:"desktopcomputer").font(.system(size:12)).help("本机")}
                    if exit && d.isExit {Image(systemName:"checkmark")}
                }
                Text(d.ipv4.isEmpty ? d.ipv6:d.ipv4).font(.system(size:11)).lineLimit(1)
            }.frame(maxWidth:.infinity,minHeight:43,alignment:.leading)
                .padding(.horizontal,12).foregroundStyle(on ? Color.white:Color.primary)
                .background(RoundedRectangle(cornerRadius:5).fill(on ? Color(nsColor:.selectedContentBackgroundColor):(hovered==d.id ? Color.primary.opacity(0.045):.clear))).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(d.name+"，"+(d.online ? "已连接":"离线")+(d.local ? "，本机":""))
        .accessibilityAddTraits(on ? .isSelected:[])
        .onHover { isOver in if isOver {hovered=d.id} else if hovered==d.id {hovered=nil} }
        .contextMenu {
            Button(m.pins.contains(d.id) ? "取消置顶":"置顶设备") {m.pin(d)}
            Divider()
            Button("复制 MagicDNS 主机名") {m.copy(d.domain,"主机名")}.disabled(d.domain.isEmpty)
            Button("复制 IPv4") {m.copy(d.ipv4,"IPv4 地址")}.disabled(d.ipv4.isEmpty)
            Button("复制 IPv6") {m.copy(d.ipv6,"IPv6 地址")}.disabled(d.ipv6.isEmpty)
            if d.usable {
                Divider()
                if d.canReceiveFiles {Button("发送文件…"){m.send(d)}.disabled(!m.canChoose(d))}
                Button("测试设备"){m.tab=0;m.selected=d.id;m.probe(d);m.onScroll?("ping")}
            }
            Divider()
            Button("在管理控制台中打开"){m.admin(d)}
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            if !compact {
                Text(exit ? "出口节点":"设备").font(.system(size:22,weight:.medium)).padding(.leading,12).frame(height:28)
                    .padding(.top,24).padding(.bottom,18)
            }
            LiveFind(text:exit ? $find : $m.query)
            ScrollView {
                VStack(alignment:.leading,spacing:0) {
                    ForEach(Array(sections.enumerated()),id:\.offset) { _,section in
                        if !section.1.isEmpty {
                            Text(section.0).lineLimit(1).font(.system(size:15,weight:.semibold)).foregroundStyle(.secondary)
                                .padding(.top,18).padding(.bottom,8).padding(.horizontal,12)
                            ForEach(section.1) {d in deviceRow(d)}
                        }
                    }
                    if !exit && m.visible.isEmpty {
                        VStack(spacing:10) {
                            if m.loading {ProgressView().controlSize(.small)}
                            Text(m.loading ? "正在读取设备…" : m.status.devices.isEmpty ? "连接后可查看设备" : "未找到匹配的设备").foregroundStyle(.secondary)
                            if m.status.devices.isEmpty && !m.loading {
                                Button(m.status.state=="Stopped" ? "连接":"打开 Tailscale"){if m.status.state=="Stopped"{m.toggleNetwork()}else{m.openOfficial()}}
                                Button("刷新") {m.reload()}
                            }
                        }.frame(maxWidth:.infinity).padding(.top,48)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
        }.padding(.horizontal,8).frame(maxHeight:.infinity,alignment:.top)
    }
}

struct FieldCell:View {
    @ObservedObject var m:PanelModel
    let value:String
    let title:String
    @ViewState private var over=false
    var body:some View {
        Button {
            m.copy(value,title)
        } label:{
            HStack(spacing:5) {
                VStack(alignment:.leading,spacing:5) {
                    Text(value).font(.system(size:13)).lineLimit(1).truncationMode(.middle)
                    Text(title).font(.system(size:11)).foregroundStyle(.secondary)
                }
                Spacer(minLength:0)
                Image(systemName:"doc.on.doc").font(.system(size:13)).foregroundStyle(.secondary)
                    .opacity(over ? 1:0).accessibilityHidden(true)
            }.padding(.horizontal,10).frame(height:55)
                .background(Color.primary.opacity(over ? 0.05:0)).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover{over=$0}.help("点按复制 "+value).accessibilityLabel("复制 "+title+"，"+value)
            .contextMenu{Button("复制 "+title){m.copy(value,title)}}
    }
}
struct Head:View {
    var label:String
    init(_ text:String) {label=text}
    var body:some View {
        Text(label).font(.system(size:15,weight:.semibold)).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading)
    }
}
struct PairEntry:View {
    let name:String
    let value:String
    var body:some View { HStack{Text(name);Spacer();Text(value).foregroundStyle(.secondary)}.padding(.horizontal,10).frame(height:36) }
}
struct PingBox:View {
    @ObservedObject var m:PanelModel
    let d:Device
    var body:some View {
        let p=m.probes[d.id]
        let busy=m.testing.contains(d.id)
        let points=p?.samples ?? []
        let height=max((points.max() ?? 8)*1.15,1)
        VStack(spacing:0) {
            Text(busy ? "正在测试连接…" : (p.map{$0.path+"  ·  "+$0.delay} ?? "测试连接稳定性"))
                .foregroundStyle(.secondary).frame(height:33)
            Divider()
            ZStack(alignment:.bottomLeading) {
                if !points.isEmpty {
                    GeometryReader { box in
                        Path { path in
                            for (idx,value) in points.enumerated() {
                                let x=CGFloat(idx)*box.size.width/CGFloat(max(points.count-1,1))
                                let pos=CGPoint(x:x,y:box.size.height * (1-value/height))
                                if idx==0 { path.move(to:pos) } else { path.addLine(to:pos) }
                            }
                        }.stroke(Color.accentColor.opacity(0.8),lineWidth:1.5)
                    }.padding(.leading,12).padding(.trailing,56).padding(.bottom,10).frame(height:45)
                    HStack { Spacer()
                        VStack(alignment:.trailing) {Text(String(format:"%.0f 毫秒",height));Spacer();Text("0 毫秒")}.font(.system(size:10)).foregroundStyle(.secondary)
                    }.padding(8).frame(height:55)
                } else {
                    HStack { Spacer()
                        VStack(alignment:.trailing) {Text("600 毫秒");Spacer();Text("300 毫秒");Spacer();Text("0 毫秒")}.font(.system(size:11)).foregroundStyle(.quaternary)
                    }.padding(13)
                }
                VStack {
                    if busy {ProgressView().controlSize(.small)}
                    else {Button(p==nil ? "测试设备":"重新测试") {m.probe(d)}.disabled(!d.usable)}
                    Spacer()
                }.padding(.top,points.isEmpty ? 19:9).frame(maxWidth:.infinity)
            }.frame(height:96)
        }.overlay(RoundedRectangle(cornerRadius:6).stroke(Color.secondary.opacity(0.42),lineWidth:1))
    }
}
struct DeviceDetails:View {
    @ObservedObject var m:PanelModel
    let d:Device
    var exit=false
    var body:some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment:.leading,spacing:0) {
                    HStack(spacing:10) {
                        Text(d.name).font(.system(size:21,weight:.regular)).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if exit {
                            IconButton(name:d.isExit ? "pause.circle.fill":"play.circle.fill",label:d.isExit ? "停止使用此出口节点":"使用此出口节点",size:20) {m.useExit(d.isExit ? nil : d)}
                                .disabled(!d.usable && !d.isExit)
                        } else {
                            IconButton(name:m.pins.contains(d.id) ? "pin.fill":"pin",label:m.pins.contains(d.id) ? "取消置顶":"置顶设备",size:15) {m.pin(d)}
                                .foregroundStyle(m.pins.contains(d.id) ? Color.accentColor:Color.secondary)
                            IconButton(name:"arrow.up.forward.square.fill",label:"在管理控制台中打开设备",size:14) {m.admin(d)}.foregroundStyle(.secondary)
                        }
                    }.frame(height:28).id("head")
                    HStack(spacing:6) {
                        Dot(online:d.online)
                        Text(d.online ? "已连接":"离线").foregroundStyle(.secondary).font(.system(size:11))
                    }.padding(.top,5)
                    if exit {
                        Button(d.isExit ? "停止使用此出口节点":"使用此出口节点"){m.useExit(d.isExit ? nil : d)}
                            .disabled(m.switching || (!d.usable && !d.isExit)).padding(.top,22)
                    }
                    Head("Tailscale 地址").padding(.top,18)
                    VStack(spacing:0) {
                        if !d.domain.isEmpty {
                            FieldCell(m:m,value:d.domain,title:"MagicDNS")
                            Divider().opacity(0.45).padding(.horizontal,10)
                        }
                        if !d.ipv4.isEmpty {FieldCell(m:m,value:d.ipv4,title:"IPv4")}
                        if !d.ipv6.isEmpty {
                            Divider().opacity(0.45).padding(.horizontal,10)
                            FieldCell(m:m,value:d.ipv6,title:"IPv6")
                        }
                    }.background(Color.primary.opacity(0.028)).clipShape(RoundedRectangle(cornerRadius:9)).overlay(RoundedRectangle(cornerRadius:9).strokeBorder(Color.primary.opacity(0.045),lineWidth:0.5)).padding(.horizontal,2).padding(.top,10)
                    if !exit && !d.local {
                        if d.own && !d.isTagged && (d.target || !d.online || m.report(for:d) != nil || m.transfer.progress?.destination.id == d.id) {
                            Head("文件传输（Taildrop）").padding(.top,26)
                            DropBox(m:m,d:d).padding(.top,10).id("taildrop")
                        }
                        Head("网络测试（Ping）").padding(.top,25)
                        PingBox(m:m,d:d).padding(.top,10).id("ping")
                    }
                    Head("详细信息").padding(.top,d.local ? 36:26)
                    VStack(spacing:0) {
                        if !d.local {
                            PairEntry(name:"操作系统",value:d.system)
                            Divider().opacity(0.45).padding(.horizontal,10)
                        }
                        PairEntry(name:"密钥到期时间",value:d.expiresIn).help(d.expiryText)
                    }.background(Color.block).clipShape(RoundedRectangle(cornerRadius:12))
                        .padding(.horizontal,2).padding(.top,14)
                }.padding(.horizontal,16).padding(.top,14).padding(.bottom,23)
            }.onAppear {m.onScroll={ name in withAnimation {reader.scrollTo(name,anchor:.center)} }}
             .onChange(of:d.id) { _,_ in reader.scrollTo("head",anchor:.top) }
        }
    }
}
struct NetworkPanel:View {
    @ObservedObject var m:PanelModel
    @ViewState private var first:CGFloat=250
    @ViewState private var second:CGFloat=320
    @ViewState private var startA:CGFloat?
    @ViewState private var startB:CGFloat?
    var body:some View {
        VStack(spacing:0) {
            GeometryReader { g in
                let a=min(first,max(158,g.size.width-520))
                let b=min(second,max(210,g.size.width-a-286))
                HStack(spacing:0) {
                    SideBar(m:m).frame(width:a)
                    Divider()
                    Group {
                        if m.tab==1 && m.status.exits.isEmpty {
                            VStack(spacing:15) {
                                ExitNodeSymbol().font(.system(size:17)).foregroundStyle(.secondary)
                                VStack(spacing:3) {
                                    Text("没有可用的出口节点。")
                                    Link("了解如何配置出口节点。",destination:URL(string:"https://tailscale.com/docs/features/exit-nodes")!)
                                }
                                Button("在管理控制台中打开"){m.admin()}.buttonStyle(.borderedProminent)
                            }.frame(maxWidth:.infinity,maxHeight:.infinity)
                        } else { DeviceList(m:m,exit:m.tab==1).id(m.tab) }
                    }.frame(width:b)
                    Divider()
                    Group {
                        if let d=(m.tab==1 ? m.currentExit:m.current) { DeviceDetails(m:m,d:d,exit:m.tab==1).id(d.id) }
                        else if m.tab==0 {Text("选择一台设备以查看详细信息").foregroundStyle(.secondary)}
                        else {Color.clear}
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                }
                Color.clear.frame(width:6).contentShape(Rectangle()).offset(x:a-3)
                    .onHover{ on in if on {NSCursor.resizeLeftRight.push()} else {NSCursor.pop()} }
                    .gesture(DragGesture(minimumDistance:1,coordinateSpace:.global).onChanged { v in
                        if startA==nil {startA=a}
                        first=max(158,min(g.size.width-520,(startA ?? a)+v.translation.width))
                    }.onEnded{_ in startA=nil})
                Color.clear.frame(width:6).contentShape(Rectangle()).offset(x:a+b-2)
                    .onHover{ on in if on {NSCursor.resizeLeftRight.push()} else {NSCursor.pop()} }
                    .gesture(DragGesture(minimumDistance:1,coordinateSpace:.global).onChanged { v in
                        if startB==nil {startB=b}
                        second=max(210,min(g.size.width-a-286,(startB ?? b)+v.translation.width))
                    }.onEnded{_ in startB=nil})
            }
        }.overlay(alignment:.bottom) {
            if !m.notice.isEmpty {
                Text(m.notice).font(.system(size:13,weight:.medium)).foregroundStyle(.white).padding(.horizontal,15).padding(.vertical,9)
                    .background(Capsule().fill(.black.opacity(0.84))).padding(.bottom,20).allowsHitTesting(false)
            }
        }.font(.system(size:13)).background(Color.panel)
        .overlay(alignment: .top) {
            Color.primary.opacity(0.10).frame(height: 1).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

struct AboutVersions {
    let panel: String?
    let client: String?

    init(panel: String? = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
         client: String) {
        self.panel = Self.number(panel)
        self.client = Self.number(client)
    }

    // Only release numbers belong in a public issue. Never copy raw status text.
    private static func number(_ value: String?) -> String? {
        guard let value,
              value.range(of: #"\A[0-9]{1,5}(\.[0-9]{1,5}){1,2}\z"#, options: .regularExpression) != nil
        else { return nil }
        return value
    }

    var summary: String {
        [panel.map { "Tailnet CN v" + $0 }, client.map { "Tailscale v" + $0 }]
            .compactMap { $0 }.joined(separator: "，")
    }
}

struct VersionDetails: View {
    let versions: AboutVersions
    let checking: Bool
    @ViewState private var feedback = ""

    var body: some View {
        VStack(spacing: 8) {
            Grid(horizontalSpacing: 12, verticalSpacing: 5) {
                GridRow {
                    Text("Tailnet CN 面板").gridColumnAlignment(.trailing)
                    Text(verbatim: versions.panel ?? "未读取到").gridColumnAlignment(.leading)
                        .frame(width: 136, alignment: .leading)
                }
                GridRow {
                    Text("Tailscale 客户端")
                    Text(verbatim: versions.client ?? (checking ? "正在读取…" : "未读取到"))
                }
            }
            .monospacedDigit()
            .foregroundStyle(.secondary)
            Button {
                let board = NSPasteboard.general
                board.clearContents()
                feedback = board.setString(versions.summary, forType: .string) ? "已复制" : "复制失败，请重试"
            } label: {
                Text(feedback.isEmpty ? "复制版本信息" : feedback).frame(width: 112)
            }
            .disabled(versions.summary.isEmpty)
            .help("只复制已读取到的面板和客户端版本号")
            .task(id: feedback) {
                guard !feedback.isEmpty else { return }
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                feedback = ""
            }
        }
    }
}

struct SettingsPane:View {
    static let contentSize = NSSize(width: 602, height: 578)
    @ObservedObject var m:PanelModel
    @FocusState private var tabsFocused: Bool
    @ViewState private var hoveredPage: SettingsPage?
    @Environment(\.colorSchemeContrast) private var contrast

    private func choose(_ page: SettingsPage) {
        tabsFocused = true
        if m.prefPage != page { m.selectSettingsPage(page) }
    }
    private func step(_ delta: Int) -> KeyPress.Result {
        let pages = SettingsPage.allCases
        guard let index = pages.firstIndex(of: m.prefPage) else { return .ignored }
        choose(pages[(index + delta + pages.count) % pages.count])
        return .handled
    }
    private func nav(_ page: SettingsPage) -> some View {
        let selected = m.prefPage == page
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return Button { choose(page) } label: {
            VStack(spacing: 3) {
                Image(systemName: page.symbol).font(.system(size: 18)).frame(height: 22)
                Text(page.rawValue).font(.system(size: 11, weight: selected ? .medium : .regular))
                    .lineLimit(1)
            }
            .frame(width: 60, height: 50)
            .foregroundStyle(selected ? Color.accentColor : Color.secondary)
            .background(shape.fill(Color.primary.opacity(selected ? 0.085 : hoveredPage == page ? 0.05 : 0)))
            .overlay(shape.strokeBorder(Color.primary.opacity(selected && contrast == .increased ? 0.45 : 0)))
            .contentShape(Rectangle()).contentShape(.focusEffect, shape)
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { inside in
            if inside { hoveredPage = page } else if hoveredPage == page { hoveredPage = nil }
        }
        .accessibilityLabel(page.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("settings.tab." + page.rawValue)
    }
    private var tabs: some View {
        // One keyboard stop for the strip. Arrow keys change selection without moving focus.
        HStack(spacing: 2) {
            ForEach(SettingsPage.allCases, id: \.self) { nav($0) }
        }
        .contentShape(.focusEffect, RoundedRectangle(cornerRadius: 9))
        .focusable().focused($tabsFocused)
        .defaultFocus($tabsFocused, true)
        .onKeyPress(.leftArrow) { step(-1) }
        .onKeyPress(.rightArrow) { step(1) }
        .onChange(of: m.prefPage) { _, _ in tabsFocused = true }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("设置页签").accessibilityValue(m.prefPage.rawValue)
        .accessibilityHint("使用左右方向键切换页签，按 Tab 进入当前页面")
        .frame(maxWidth: .infinity).frame(height: 58)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .bottom) { Divider() }
    }
    func row<V:View>(_ title:String,@ViewBuilder _ content:()->V)->some View {
        HStack(alignment:.firstTextBaseline,spacing:10) {
            Text(title.isEmpty ? "":title+"：").fontWeight(.medium).frame(width:149,alignment:.trailing)
            content().frame(maxWidth:.infinity,alignment:.leading)
        }
    }
    func option(_ label:String,_ flag:String,_ value:Bool?) -> some View {
        let binding = Binding<Bool>(get: { value ?? false }, set: { newValue in
            guard let value, newValue != value else { return }
            m.change(flag, flag == "shields-up" ? !newValue : newValue, label)
        })
        // Keep the native checkbox and its baseline in place, even before the first read.
        let sources: [Binding<Bool>] = value == nil ? [.constant(false), .constant(true)] : [binding]
        let waiting = m.preferences == nil && (!m.settingsReadFailed || m.readingSettings)
        let unavailable = waiting ? "正在读取设置" : "未能读取此选项"
        return Toggle(label, sources: sources, isOn: \.self)
            .toggleStyle(.checkbox).frame(height: 20)
            .disabled(value == nil || m.switching || m.sending || !m.status.running)
            .accessibilityValue(value.map { $0 ? "已开启" : "已关闭" } ?? unavailable)
            .help(value == nil ? unavailable : m.status.running ? label : "连接后可以更改此选项")
    }
    func managed(_ name:String,_ key:String,_ explanation:String)->some View {
        HStack {
            Text(name)
            Spacer()
            Button("管理…") {m.helpOfficial(name,key+"  ·  "+explanation)}.controlSize(.small)
        }
    }
    func note(_ text:String)->some View {
        Text(text).font(.system(size:11)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true).padding(.leading,22)
    }
    var basic:some View {
        VStack(alignment:.leading,spacing:16) {
            row("常规") {
                VStack(alignment:.leading,spacing:6) {
                    option("允许传入连接","shields-up",m.preferences?.ShieldsUp.map{!$0})
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(alignment: .trailing) {
                            if m.preferences == nil {
                                if m.settingsReadFailed && !m.readingSettings {
                                    Button("重新读取设置") { m.readSettings() }.controlSize(.small)
                                } else {
                                    ProgressView().controlSize(.small).accessibilityLabel("正在读取设置")
                                }
                            }
                        }
                    HStack {
                        option("使用 Tailscale DNS 设置","accept-dns",m.preferences?.CorpDNS)
                        Spacer()
                        Button("管理…"){m.open("https://login.tailscale.com/admin/dns")}.controlSize(.small)
                    }
                    option("使用 Tailscale 子网","accept-routes",m.preferences?.RouteAll)
                    note("按网络规则路由流量。部分网络需要开启此项，才能访问不以 100.x.y.z 开头的地址。")
                    managed("登录时启动 Tailscale","Launch Tailscale at login","让官方客户端随系统登录启动。")
                    HStack {
                        Text("通知")
                        Spacer()
                        Button("打开系统设置"){m.open("x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=io.tailscale.ipn.macsys")}.controlSize(.small)
                    }
                }
            }
            row("窗口") {
                VStack(alignment:.leading,spacing:4){
                    Toggle("隐藏程序坞图标",isOn:$m.hideDock).toggleStyle(.checkbox)
                    note("关闭所有中文窗口时隐藏程序坞图标。")
                }
            }
            row("按需 VPN") {managed("按需连接","VPN On Demand","设置自动连接的条件。")}
            row("出口节点") {
                VStack(alignment:.leading,spacing:6) {
                    option("将此 Mac 用作出口节点","advertise-exit-node",m.preferences?.isExit)
                    note("其他设备可选择经由此 Mac 访问互联网。出口节点须先在管理控制台中获批。")
                    option("允许访问本地网络","exit-node-allow-lan-access",m.preferences?.ExitNodeAllowLANAccess)
                    note("通过出口节点访问互联网时，仍可直接访问局域网。")
                }
            }
            row("Tailnet 锁") {managed("网络锁","Tailnet Lock","管理设备签名和网络锁。")}
            row("命令行集成") {HStack{
                Text("通过终端管理 Tailscale。");Spacer()
                Button("查看方法"){m.open("https://tailscale.com/docs/reference/tailscale-cli")}.controlSize(.small)
            }}
        }.padding(.leading,10).padding(.trailing,22).padding(.vertical,20)
    }
    @ViewBuilder private var page: some View {
        switch m.prefPage {
            case .general:
                ScrollView { basic }
            case .diagnostics:
                DiagnosticsPane(m: m)
            case .account:
                VStack(spacing:13) {
                    AccountPortraitView(portrait:m.portrait,name:m.status.account,login:m.status.login,size:58)
                    Text(verbatim:m.status.account.isEmpty ? "Tailscale":m.status.account).font(.title2)
                        .lineLimit(1).truncationMode(.middle).help(m.status.account)
                    Text(verbatim:m.status.login).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).help(m.status.login)
                    HStack{Dot(online:m.status.running);Text(m.status.label)}
                    Button("打开管理控制台"){m.admin()}
                    Button("在原版中管理账户…"){m.openOfficial()}
                }.padding(.horizontal,24).frame(maxWidth:.infinity,maxHeight:.infinity)
            case .about:
                VStack(spacing:12) {
                    Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:88,height:88)
                    Text("Tailnet 中文").font(.title2.bold())
                    VersionDetails(versions: AboutVersions(client: m.status.version), checking: m.status.state == "Checking")
                    Text("独立中文面板，连接由本机的官方客户端管理。")
                    HStack{Button("打开 Tailscale"){m.openOfficial()};Button("帮助文档"){m.open("https://tailscale.com/docs")};Button("翻译提示"){m.onLookup?("")}}
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            tabs
            // The remaining space is the viewport. Page content never sizes the window.
            Color.panel.overlay {
                page.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .animation(nil, value: m.prefPage)
            }.clipped()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .font(.system(size: 13))
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
private struct DiagnosticsPane: View {
    @ObservedObject var m: PanelModel
    @ViewState private var position = ScrollPosition(edge: .top)

    private var header: some View {
        let issues = m.status.trayIssueCount
        let title = issues > 0 ? "当前问题（\(issues)）" : m.healthMessages.isEmpty ? "当前问题" : "连接状态"
        return HStack(spacing: 10) {
            Text(title)
                .font(.headline).accessibilityAddTraits(.isHeader)
            Spacer()
            if m.loading {
                ProgressView().controlSize(.small).accessibilityLabel("正在检查")
            }
            if let checked = m.lastCheck {
                Text("上次检查 \(checked.formatted(date: .omitted, time: .standard))")
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            Button { m.reload() } label: {
                Label("刷新", systemImage: "arrow.clockwise")
            }
            .controlSize(.small).disabled(m.loading)
            .help("刷新当前问题（⌘R）")
        }
        .padding(.horizontal, 20).frame(height: 46)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var empty: some View {
        let checking = m.status.state == "Checking"
        let unavailable = m.status.state == "NoState" || m.status.state == "Unavailable"
        let symbol = checking ? "clock" : unavailable ? "exclamationmark.circle" : "checkmark.circle"
        return VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 32, weight: .light))
                .foregroundStyle(checking || unavailable ? Color.secondary : Color(nsColor: .systemGreen))
                .accessibilityHidden(true)
            Text(checking ? "正在读取状态…" : unavailable ? "未取得服务状态" : "Tailscale 没有报告异常")
                .font(.headline).accessibilityAddTraits(.isHeader)
            if !checking {
                Text(unavailable ? "请稍后刷新，或查看原版 Tailscale 的连接状态。" :
                        "要测试连接，请在主窗口选择另一台设备，在“网络测试”中点按“测试设备”。")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 330)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func issue(_ message: HealthMessage, number: Int) -> some View {
        let explanation = message.explanation(translations: m.translatedProblems, pending: m.pendingTranslations)
        let info = m.status.isStopNotice(message.original)
        return GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: info ? "info.circle" : "exclamationmark.triangle")
                        .foregroundStyle(info ? Color.secondary : Color(nsColor: .systemOrange)).accessibilityHidden(true)
                    Text(verbatim: message.summary).font(.headline)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 4)
                    if m.healthMessages.count > 1 {
                        Button("翻译此条…") { m.onLookup?(message.original) }
                            .controlSize(.small).fixedSize()
                            .accessibilityLabel("翻译第 \(number) 条提示")
                    }
                }
                Divider()
                if message.summary != explanation.text || explanation.machine {
                    passage(explanation.machine ? "中文释义（离线机翻）" : "中文释义", explanation.text)
                }
                passage("原文", message.original.isEmpty ? "未提供错误详情。" : message.original)
                    .font(.system(size: 12))
            }
            .padding(6).frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
    }

    private func passage(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption.weight(.medium)).foregroundStyle(.secondary)
            Text(verbatim: text).lineSpacing(2).textSelection(.enabled)
                .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Color.panel.overlay {
                if m.healthMessages.isEmpty {
                    empty
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(Array(m.healthMessages.enumerated()), id: \.offset) { i, message in
                                issue(message, number: i + 1)
                            }
                        }
                        .padding(.horizontal, 18).padding(.vertical, 14)
                    }
                    .scrollPosition($position)
                    .onChange(of: m.status.alerts) { previous, current in
                        if !current.starts(with: previous) { position.scrollTo(edge: .top) }
                    }
                }
            }.clipped()
            HStack(spacing: 8) {
                Button("翻译提示…") { m.onLookup?(m.healthOriginals) }
                .help("在本机查看中文释义和原文（⌘/）")
                Spacer()
                Button("联系支持团队…") { m.open("https://tailscale.com/contact/support") }
                    .help("在浏览器中打开 Tailscale 支持页面")
            }
            .padding(.horizontal, 20).frame(height: 50)
            .background(Color(nsColor: .windowBackgroundColor))
            .overlay(alignment: .top) { Divider() }
        }
    }
}

struct MiniPane:View {
    @ObservedObject var m:PanelModel
    var body:some View {
        VStack(spacing:8) {
            HStack {
                Dot(online:m.status.running)
                Text(m.status.label)
                Spacer()
                IconButton(name:"pip.exit",label:"返回主窗口"){m.onCompact?()}
            }.padding(.horizontal,12).padding(.top,9)
            DeviceList(m:m,compact:true)
        }.background(Color.panel)
    }
}

struct LookupPane:View {
    @ObservedObject var data:LookupModel
    @ObservedObject var m:PanelModel
    var body:some View {
        let text=ZH.clean(data.input)
        let result=ZH.shared.translate(text)
        let matches=text.isEmpty || result.known ? [] : ZH.shared.search(text)
        VStack(alignment:.leading,spacing:13) {
            HStack {
                Head("原版提示")
                Button("当前问题"){data.input=m.healthOriginals}.disabled(m.status.alerts.isEmpty)
                Button("清空"){data.input=""}.disabled(text.isEmpty)
            }
            TextEditor(text:$data.input).font(.system(size:13)).frame(minHeight:74,idealHeight:94,maxHeight:130)
                .padding(7).background(Color.panel).overlay(RoundedRectangle(cornerRadius:6).stroke(Color.hair))
                .accessibilityLabel("原版提示")
            HStack {
                Head(data.machineText==nil ? "中文释义":"中文释义（离线机翻）")
                if data.translating {ProgressView().controlSize(.small)}
            }
            ScrollView {
                VStack(alignment:.leading,spacing:10) {
                    if text.isEmpty {
                        Text("粘贴英文提示或输入关键词，可查找本机词库中的对应内容。请勿粘贴密码、密钥或登录链接。").foregroundStyle(.secondary)
                    } else if let translated=data.machineText {
                        Text(translated).font(.system(size:14)).textSelection(.enabled).lineSpacing(3)
                        if !matches.isEmpty {Divider();Text("相关词条").foregroundStyle(.secondary);ForEach(Array(matches.prefix(4).enumerated()),id:\.offset){ _,r in Text(r.e+"  ·  "+r.z).textSelection(.enabled)}}
                    } else if data.translating && matches.isEmpty {
                        Text("正在本机翻译…").foregroundStyle(.secondary)
                    } else if result.known || matches.isEmpty {
                        Text(result.value).font(.system(size:14)).textSelection(.enabled).lineSpacing(3)
                    } else {
                        ForEach(Array(matches.enumerated()),id:\.offset) { _,entry in
                            VStack(alignment:.leading,spacing:4) {
                                Text(entry.e).font(.system(size:12)).foregroundStyle(.secondary).textSelection(.enabled)
                                Text(entry.z).font(.system(size:14)).textSelection(.enabled)
                            };Divider()
                        }
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            Divider()
            HStack {
                Image(systemName:"lock")
                Text(data.note).font(.caption)
                if !data.installed {Button("启用离线翻译"){data.request()}.disabled(data.setup)}
                Spacer()
                Button("完成"){data.dismiss?()}
            }.foregroundStyle(.secondary)
        }.padding(20).background(Color(nsColor:.windowBackgroundColor))
        .translationTask(data.config) { session in await data.prepare(session) }
    }
}
