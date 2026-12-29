import SwiftUI
import AppKit

// Keep all mouse tracking in the fitted image's top-left coordinate system,
// including a drag that ends in the letterboxed area outside the image.
final class CropTracker:NSView {
    override var isFlipped:Bool { true }
    var change:((CGRect?)->Void)?
    var anchor:CGPoint?
    override func resetCursorRects() { addCursorRect(bounds,cursor:.crosshair) }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    private func position(_ event:NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow,from:nil)
        return CGPoint(x:min(1,max(0,p.x/max(1,bounds.width))),y:min(1,max(0,p.y/max(1,bounds.height))))
    }
    override func mouseDown(with event:NSEvent) { anchor = position(event) }
    override func mouseDragged(with event:NSEvent) {
        guard let a = anchor else { return }
        let b = position(event)
        let r = CGRect(x:min(a.x,b.x),y:min(a.y,b.y),width:abs(a.x-b.x),height:abs(a.y-b.y))
        change?(r.width*bounds.width >= 1 && r.height*bounds.height >= 1 ? r : nil)
    }
    override func mouseUp(with event:NSEvent) { mouseDragged(with:event);anchor = nil }
}
private struct TrackingSurface:NSViewRepresentable {
    @Binding var selection:CGRect?
    func makeNSView(context:Context) -> CropTracker { CropTracker() }
    func updateNSView(_ v:CropTracker,context:Context) { v.change = {selection = $0} }
}

private struct CropCanvas:View {
    let image:CGImage
    @Binding var selection:CGRect?
    let enabled:Bool
    var body:some View {
        GeometryReader { proxy in
            let scale = min(proxy.size.width/CGFloat(image.width),proxy.size.height/CGFloat(image.height))
            let w = CGFloat(image.width)*scale, h = CGFloat(image.height)*scale
            ZStack(alignment:.topLeading) {
                Image(decorative:image,scale:1).resizable().frame(width:w,height:h)
                if let s = selection {
                    let r = CGRect(x:s.minX*w,y:s.minY*h,width:s.width*w,height:s.height*h)
                    Path { p in p.addRect(CGRect(x:0,y:0,width:w,height:h)); p.addRect(r) }
                        .fill(.black.opacity(0.42),style:FillStyle(eoFill:true))
                    Path(r).stroke(.white,lineWidth:1.5).shadow(color:.black.opacity(0.6),radius:1)
                }
            }.frame(width:w,height:h).contentShape(Rectangle())
                .overlay { if enabled { TrackingSurface(selection:$selection) } }
                .frame(maxWidth:.infinity,maxHeight:.infinity)
        }
    }
}

struct PictureDesk:View {
    let host:App
    @State var clips:[Clip]
    @State private var mode = LayoutMode.smart
    @State private var gap = 0.0
    @State private var radius = 0.0
    @State private var canvas:CGImage?
    @State private var original:CGImage?
    @State private var selection:CGRect?
    @State private var busy = false
    @State private var hint = ""
    @State private var report = ""
    @State private var jpeg = false
    @State private var limit = 0
    @State private var alive = true
    @AppStorage("pictureFiles") private var files = true
    @AppStorage("pictureEdit") private var edit = true
    private var multi:Bool { clips.count > 1 }
    private var output:CGImage? {
        guard let canvas else { return nil }
        return try? Pictures.crop(canvas,selection)
    }
    var body:some View {
        VStack(spacing:14) {
            if multi {
                HStack {
                    Picker("排列",selection:$mode) {
                        ForEach(LayoutMode.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().pickerStyle(.segmented).frame(maxWidth:390)
                    Spacer()
                    Button("反转顺序",systemImage:"arrow.up.arrow.down"){ clips.reverse();rebuild() }
                }.onChange(of:mode){ _,_ in rebuild() }
                HStack {
                    ScrollView(.horizontal,showsIndicators:false) {
                        HStack(spacing:6) {
                            ForEach(Array(clips.enumerated()),id:\.element.id) { i,c in
                                Button {
                                    if i > 0 { clips.swapAt(i,i-1);rebuild() }
                                } label:{
                                    HStack(spacing:6) {
                                        if let thumbnail = host.lib.thumb(c) { Image(nsImage:thumbnail).resizable().scaledToFit().frame(width:32,height:30) }
                                        Text("\(i+1)").font(.caption.monospacedDigit())
                                    }.padding(4).background(.quaternary,in:RoundedRectangle(cornerRadius:7))
                                }.buttonStyle(.plain).help("点按向前移动一位")
                            }
                        }
                    }
                    if mode != .smart {
                        styleSlider("间距",$gap)
                        styleSlider("圆角",$radius)
                    } else { Text("点缩略图前移一位").font(.caption).foregroundStyle(.secondary) }
                }.frame(height:40)
            }
            ZStack {
                RoundedRectangle(cornerRadius:14).fill(Color(white:0.46).opacity(0.12))
                if let canvas {
                    CropCanvas(image:canvas,selection:$selection,enabled:edit && !busy).padding(12)
                }
                if busy { ProgressView().controlSize(.regular).padding(18).background(.regularMaterial,in:RoundedRectangle(cornerRadius:14)) }
            }.frame(minHeight:190)
            HStack {
                if let output {
                    Text("\(output.width) × \(output.height)").monospacedDigit()
                    if edit && selection != nil { Button("取消框选"){ selection = nil } }
                }
                Text(hint.isEmpty ? report : hint).lineLimit(2).foregroundStyle(.secondary).textSelection(.enabled)
                Spacer(minLength:0)
                if canvas != nil && original !== canvas {
                    Button("还原"){canvas = original;selection = nil;hint = ""}
                }
            }.font(.callout).frame(height:26)
            if files {
                HStack {
                    Picker("文件",selection:$jpeg) { Text("PNG").tag(false);Text("JPEG").tag(true) }
                        .pickerStyle(.segmented).frame(width:168)
                    if jpeg {
                        Picker("上限",selection:$limit){
                            Text("不限").tag(0)
                            ForEach([1,2,5,10],id:\.self){ n in Text("\(n) MB").tag(n) }
                        }.frame(width:122)
                    }
                    Spacer()
                    Label("拖出文件",systemImage:"arrow.up.right.square").font(.callout)
                        .padding(.horizontal,10).padding(.vertical,5).background(.quaternary,in:Capsule())
                        .onDrag { fileProvider() }.help("拖到访达、网页或其他应用")
                    Button("另存为…"){ save() }
                }.disabled(canvas == nil)
            }
            HStack {
                if edit {
                    Button("裁剪"){ canvas = output;selection = nil;hint = "" }.disabled(selection == nil)
                    Button("抠出主体",systemImage:"person.crop.rectangle"){ cutout() }
                }
                Spacer()
                Button("关闭"){ host.desk?.close() }.keyboardShortcut(.cancelAction)
                Button(selection == nil ? "拷贝图片" : "拷贝选区"){ copy() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(canvas == nil)
            }
        }.padding(20).background(Color(nsColor:.windowBackgroundColor)).disabled(busy)
            .frame(minWidth:600,minHeight:multi ? 510 : 420)
            .onAppear { rebuild() }.onDisappear { alive = false }
            .onChange(of:selection) { _,_ in hint = "" }
    }
    func styleSlider(_ name:String,_ value:Binding<Double>) -> some View {
        HStack(spacing:4) {
            Text(name);Slider(value:Binding(get:{value.wrappedValue},set:{value.wrappedValue = $0.rounded()}),in:0...48,onEditingChanged:{ if !$0 { rebuild() } }).frame(width:74)
            Text("\(Int(value.wrappedValue))").monospacedDigit().frame(width:20)
        }.font(.caption)
    }
    func process<T>(_ operation:@escaping () throws -> T,done:@escaping (T)->Void) {
        busy = true;hint = ""
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Result { try operation() }
            DispatchQueue.main.async {
                guard alive else { return }
                busy = false
                switch result {
                case .success(let v): done(v)
                case .failure(let e): hint = e.localizedDescription
                }
            }
        }
    }
    func rebuild() {
        let source = clips, style = mode, g = Int(gap), r = Int(radius)
        selection = nil;canvas = nil; original = nil
        process({
            var count = 0
            let images = try source.map { c -> CGImage in
                guard let data = c.pixels else { throw PictureError("请只选择图片") }
                let img = try Pictures.decode(data)
                count += img.width*img.height
                guard count <= 72_000_000 else { throw PictureError("原图合计过大，请减少图片数量。") }
                return img
            }
            return try Pictures.join(images,mode:style,gap:g,radius:r)
        }) { result in
            original = result.image; canvas = result.image
            report = multi && style == .smart ? "已去重 \(result.seams)/\(source.count-1) 处 · 未确认的接缝保留原图" : (edit ? "拖动框选区域，可直接拷贝或抠图" : "")
        }
    }
    func cutout() {
        guard let output else { return }
        process({try Pictures.subject(output)}) { result in
            canvas = result;selection = nil;jpeg = false;hint = "已移除背景 · PNG 保留透明度"
        }
    }
    func copy() {
        guard let output else { return }
        let name = multi ? "图片拼接" : "图片工具"
        process({try Pictures.clip(output,name:name)}) { clip in
            if host.copyResult(clip) { host.desk?.close() }
            else { hint = "无法拷贝，请尝试另存为。" }
        }
    }
    func save() {
        guard let output else { return }
        let jpg = jpeg, bytes = limit*1_000_000
        process({try Pictures.export(output,jpeg:jpg,limit:bytes)}) { data in
            host.savePicture(data,jpeg:jpg,from:host.desk) { hint = $0 }
        }
    }
    func fileProvider() -> NSItemProvider {
        guard let output else { return NSItemProvider() }
        do {
            let data = try Pictures.export(output,jpeg:jpeg,limit:limit*1_000_000)
            let file = try DragFiles.shared.put(data,ext:jpeg ? "jpg" : "png")
            return NSItemProvider(object:file as NSURL)
        } catch { hint = error.localizedDescription;return NSItemProvider() }
    }
}

extension App {
    func openDesk(_ clips:[Clip]) {
        guard !clips.isEmpty,clips.allSatisfy({$0.kind == .image}) else { lib.flash("请只标记图片");return }
        guard clips.count <= 20 else { lib.flash("每次最多拼接 20 张图片");return }
        dismiss()
        desk?.close()
        let size = NSSize(width:752,height:clips.count > 1 ? 612 : 540)
        let win = NSWindow(contentRect:NSRect(origin:.zero,size:size),styleMask:[.titled,.closable,.resizable,.miniaturizable],backing:.buffered,defer:false)
        win.title = clips.count > 1 ? "图片拼接" : "图片工具"
        win.isReleasedWhenClosed = false; win.delegate = self;win.appearance = NSApp.appearance
        let view = NSHostingView(rootView:PictureDesk(host:self,clips:clips))
        view.sizingOptions = [.minSize]
        win.contentView = view;win.setContentSize(size);win.center();desk = win
        NSApp.activate(ignoringOtherApps:true);win.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification:Notification) {
        if let window = notification.object as? NSWindow, window === desk { desk = nil }
    }
}
