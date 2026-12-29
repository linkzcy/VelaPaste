import SwiftUI
import AppKit

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
// A nonactivating panel can become key to render its glass before the
// user asks to edit. Editing starts on F, a header click or release in stay mode.
private final class QueryField: NSTextField {
    weak var library:Library?
    override var acceptsFirstResponder:Bool { library?.manual == true && super.acceptsFirstResponder }
    override func becomeFirstResponder() -> Bool {
        guard library?.manual == true else { return false }
        return super.becomeFirstResponder()
    }
}
struct SearchField: NSViewRepresentable {
    let host: App
    @Environment(\.colorScheme) private var scheme
    @Environment(\.panelFinish) private var finish
    @Environment(\.accessibilityReduceTransparency) private var solid
    class Delegate: NSObject, NSTextFieldDelegate {
        let host:App
        init(_ host:App) { self.host = host }
        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            host.lib.query = field.stringValue
            host.lib.refresh()
        }
        func controlTextDidBeginEditing(_ obj:Notification) { host.latch() }
    }
    func makeCoordinator() -> Delegate { Delegate(host) }
    func makeNSView(context:Context) -> NSTextField {
        let f = QueryField()
        f.library = host.lib
        f.textColor = .labelColor
        f.focusRingType = .none; f.isBezeled = false; f.drawsBackground = false
        f.font = .systemFont(ofSize:14)
        f.delegate = context.coordinator; f.isEditable = true; f.isSelectable = true; f.lineBreakMode = .byTruncatingTail
        f.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        host.field = f
        return f
    }
    func updateNSView(_ f:NSTextField,context:Context) {
        let clearGlass = finish.native && !solid
        let color:NSColor = scheme == .dark || clearGlass ? .white : .black
        if f.textColor != color { f.textColor = color }
        let placeholder = NSAttributedString(string:"搜索内容或应用",attributes:[
            .font:NSFont.systemFont(ofSize:14),
            .foregroundColor:color.withAlphaComponent(clearGlass ? 0.92 : 0.63)
        ])
        if f.placeholderAttributedString != placeholder { f.placeholderAttributedString = placeholder }
    }
}
let blue = Color(red:0.12,green:0.43,blue:0.93)
let accentInk = Color(nsColor:NSColor(name:nil) { appearance in
    appearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua ? NSColor(srgbRed:0.42,green:0.75,blue:1,alpha:1) : NSColor(srgbRed:0.04,green:0.33,blue:0.78,alpha:1)
})
extension Clip {
    var age:String {
        let sec = max(0,Int(-date.timeIntervalSinceNow))
        if sec < 60 { return "刚刚" }
        if sec < 3600 { return "\(sec/60) 分钟前" }
        if sec < 86400 { return "\(sec/3600) 小时前" }
        return "\(sec/86400) 天前"
    }
}
struct PickerView: View {
    @ObservedObject var lib:Library
    let host:App
    var body:some View {
        ZStack {
            GlassPane()
            PanelContent(lib:lib,host:host)
        }.environment(\.panelFinish,lib.surface)
            .environment(\.selectionColor,lib.selectionColor)
    }
}
private struct PanelContent:View {
    @ObservedObject var lib:Library
    let host:App
    private var fx = Optics()
    @AppStorage("pictureEdit") private var edit = true
    @AppStorage("pictureFiles") private var files = true
    @AppStorage("pictureStitch") private var stitch = true
    @AppStorage("stay") private var stay = false
    @Namespace private var tabs
    @State private var presented = true
    var body:some View {
        VStack(spacing:0) {
            VStack(spacing:0) {
                HStack(spacing:8) {
                    Image(systemName:"magnifyingglass").font(.system(size:14,weight:.medium)).foregroundStyle(fx.labelInk.opacity(0.86))
                    SearchField(host:host).frame(height:19)
                    if !lib.manual { Text("F").font(.system(size:11,weight:.medium)).foregroundStyle(fx.labelInk.opacity(0.86)).padding(.trailing,2) }
                    else if !lib.query.isEmpty {
                        Button {
                            host.field?.stringValue = ""
                            lib.query = ""; lib.refresh(); host.focusField()
                        } label:{ Image(systemName:"xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(fx.labelInk.opacity(0.86)).help("清除搜索")
                    }
                    Button { host.showSettings() } label:{Image(systemName:"gearshape").font(.system(size:15)).frame(width:24,height:24)}
                        .buttonStyle(.plain).foregroundStyle(fx.labelInk.opacity(0.86)).help("设置")
                }.frame(height:35).glassLabel()
                    .padding(.leading,19).padding(.trailing,12)
                    .padding(.top,10).padding(.bottom,8)
                HStack(spacing:4) {
                    ForEach(Category.allCases,id:\.self) { c in
                        Button { lib.filter(c) } label: {
                            Text(c.rawValue)
                                .font(.system(size:12,weight:lib.category == c ? .semibold : .regular))
                                .foregroundStyle(lib.category == c ? fx.activeInk : fx.labelInk)
                                .glassLabel(enabled:lib.category != c)
                            .frame(width:48,height:25).contentShape(Capsule())
                            .background {
                                if lib.category == c {
                                    SelectionPlate(radius:12.5)
                                        .matchedGeometryEffect(id:"category",in:tabs)
                                }
                            }
                        }.buttonStyle(.plain)
                    }
                    Spacer(minLength:0)
                    Text(lib.rows.isEmpty ? "0" : "\(lib.index+1) / \(lib.rows.count)").font(.system(size:11).monospacedDigit()).foregroundStyle(fx.labelInk.opacity(0.9)).glassLabel().padding(.trailing,6)
                }.padding(.horizontal,12).padding(.bottom,8).animation(fx.spring,value:lib.category)
            }
            Group {
                if lib.runningOCR { ProgressView("正在识别图片文字…").controlSize(.small) }
                else if lib.preview, let item = lib.current { detail(item) }
                else if lib.rows.isEmpty { empty }
                else {
                    HistoryView(lib:lib,host:host)
                        .id(lib.query)
                        .transaction(value:lib.query) { t in
                            t.animation = nil
                            t.disablesAnimations = true
                        }
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
                .animation(fx.spring,value:lib.preview)
            HStack(spacing:6) {
                hints.lineLimit(1).minimumScaleFactor(0.9)
                Spacer(minLength:0)
                HStack(spacing:3) {
                    if stitch && lib.canStitch {
                        Button("拼接"){ host.openDesk(lib.selected) }.fontWeight(.medium).padding(.horizontal,4)
                    } else if let item = lib.current,item.kind == .image, (edit || files) && !lib.preview {
                        action(edit ? "crop" : "square.and.arrow.down","图片工具") { host.openDesk([item]) }
                    }
                    if lib.preview {
                        Button("返回") { lib.preview = false; lib.transform = -1 }.padding(.horizontal,4)
                    } else if lib.current != nil {
                        action("eye","预览") { lib.preview = true }
                    }
                    action("xmark","取消  Esc") { host.dismiss() }
                }.buttonStyle(.plain).fixedSize()
            }.font(.system(size:11.5)).foregroundStyle(fx.labelInk).glassLabel()
                .padding(.leading,19).padding(.trailing,11).frame(height:38)
        }.frame(width:408).frame(maxHeight:.infinity)
        .clipShape(RoundedRectangle(cornerRadius:23,style:.continuous))
        .scaleEffect(presented ? 1 : 0.994,anchor:.top)
        .onChange(of:lib.opening) { _,token in
            guard fx.animated else { presented = true; return }
            presented = false
            DispatchQueue.main.async {
                if token == lib.opening { withAnimation(fx.spring) { presented = true } }
            }
        }
    }
    // Hints and controls share the panel backdrop. Group related keys
    // with whitespace so every shortcut remains readable without keycaps.
    @ViewBuilder private var hints:some View {
        if !lib.notice.isEmpty { Text(lib.notice).foregroundStyle(fx.labelInk) }
        else if !lib.status.isEmpty { Text(lib.status).foregroundStyle(.orange).help(lib.status) }
        else if lib.manual && (!lib.hasAccess || lib.paused) { Text("点选拷贝，再按 ⌘V 粘贴") }
        else if !lib.marks.isEmpty {
            HStack(spacing:10) {
                Text("已选 \(lib.marks.count) 项").fontWeight(.medium)
                Text("按标记顺序粘贴")
            }
        } else if lib.preview {
            HStack(spacing:16) {
                shortcut("空格","返回")
                shortcut("X",lib.current?.kind == .image ? "识字" : "转换")
            }
        } else if lib.manual {
            HStack(spacing:16) {
                shortcut("↑↓","切换")
                shortcut("↩","粘贴")
                shortcut("esc","取消")
            }
        } else {
            HStack(spacing:14) {
                shortcut("V","下一项")
                shortcut("长按 V","标记")
                shortcut("松开 ⌘",stay ? "保持窗口" : "粘贴")
            }
        }
    }
    private func shortcut(_ key:String,_ title:String) -> some View {
        HStack(spacing:5) {
            Text(key).font(.system(size:11.5,weight:.medium)).foregroundStyle(fx.labelInk)
            Text(title).foregroundStyle(fx.labelInk.opacity(0.92))
        }.accessibilityElement(children:.combine)
    }
    private func action(_ icon:String,_ title:String,perform:@escaping ()->Void) -> some View {
        Button(action:perform) {
            Image(systemName:icon).font(.system(size:icon == "xmark" ? 11.5 : 13.5,weight:.medium))
                .frame(width:26,height:26).contentShape(Rectangle())
        }.help(title).accessibilityLabel(title)
    }
    var empty: some View {
        VStack(spacing:11) {
            Image(systemName:lib.items.isEmpty ? "doc.on.clipboard" : "magnifyingglass").font(.system(size:32,weight:.light)).foregroundStyle(fx.labelInk)
            Text(lib.items.isEmpty ? "还没有拷贝记录" : "没有匹配的记录").font(.headline)
            Text(lib.items.isEmpty ? "拷贝文字、链接、图片或文件后，就能在这里找到。" : "试试其他关键词或分类。")
                .foregroundStyle(fx.labelInk.opacity(0.86)).font(.system(size:12))
        }.foregroundStyle(fx.labelInk).glassLabel()
    }
    func detail(_ item:Clip) -> some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text(lib.variant?.0 ?? item.kind.rawValue).foregroundStyle(fx.labelInk).fontWeight(.semibold)
                Spacer()
                Text(item.source).foregroundStyle(fx.labelInk.opacity(0.86))
            }.font(.caption).glassLabel()
            if let img = item.thumbnail(1200) {
                Image(nsImage:img).resizable().scaledToFit().frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollView {
                    Text(verbatim:lib.variant?.1 ?? item.text).font(.system(size:14)).lineSpacing(4)
                        .frame(maxWidth:.infinity,alignment:.leading).padding(12)
                }.background { GlassRest() }.clipShape(RoundedRectangle(cornerRadius:Optics.tileRadius,style:.continuous))
            }
            Spacer(minLength:0)
            HStack {
                if item.kind == .image && (edit || files) {
                    Button("图片工具…"){ host.openDesk([item]) }
                }
                Button(item.kind == .image ? "识别图片文字" : "切换格式") { host.transform() }
                Spacer()
                Button(lib.hasAccess && !lib.paused ? "粘贴" : "拷贝") { host.finish() }.buttonStyle(.borderedProminent)
            }
        }.padding(16)
    }
}
