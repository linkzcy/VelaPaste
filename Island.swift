import SwiftUI
import AppKit

// The source hands its original clips directly to our own island. Other
// applications get normal file URLs or text, never private history identifiers.
final class PullView:NSView,NSDraggingSource {
    var clips = [Clip]()
    var bundle = false
    var click:(()->Void)?
    var begin:(()->Void)?
    var failed:((String)->Void)?
    var start:NSPoint?
    var dragging = [Clip]()
    override func hitTest(_ point:NSPoint) -> NSView? {
        if let event = NSApp.currentEvent, event.type == .rightMouseDown || event.modifierFlags.contains(.control) { return nil }
        return super.hitTest(point)
    }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    override func mouseDown(with event:NSEvent) { start = event.locationInWindow }
    override func mouseUp(with event:NSEvent) {
        defer { start = nil }
        if start != nil && bounds.contains(convert(event.locationInWindow,from:nil)) { click?() }
    }
    override func mouseDragged(with event:NSEvent) {
        guard let p = start,hypot(p.x-event.locationInWindow.x,p.y-event.locationInWindow.y) >= 4 else { return }
        start = nil
        begin?()
        do {
            var items = [NSDraggingItem]()
            for clip in clips {
                let writers:[NSPasteboardWriting]
                if clip.kind == .image && !prefs.bool(forKey:"pictureFiles") {
                    writers = clip.pasteObjects()
                } else {
                    let urls = try DragFiles.shared.urls(clip,includeText:bundle)
                    writers = urls.isEmpty ? clip.pasteObjects() : urls.map { $0 as NSURL }
                }
                for writer in writers {
                    let item = NSDraggingItem(pasteboardWriter:writer)
                    let icon = clip.thumbnail(128) ?? NSImage(systemSymbolName:clip.kind.symbol,accessibilityDescription:nil)
                    let pt = convert(event.locationInWindow,from:nil)
                    let shift = CGFloat(min(items.count,4)*4)
                    let size = icon?.size ?? NSSize(width:44,height:44)
                    let factor = 52/max(1,max(size.width,size.height))
                    item.setDraggingFrame(NSRect(x:pt.x-20+shift,y:pt.y-20+shift,width:size.width*factor,height:size.height*factor),contents:icon)
                    items.append(item)
                }
            }
            guard !items.isEmpty else { return }
            dragging = clips
            let session = beginDraggingSession(with:items,event:event,source:self)
            session.draggingFormation = .stack
        } catch { failed?(error.localizedDescription) }
    }
    func draggingSession(_ session:NSDraggingSession,sourceOperationMaskFor context:NSDraggingContext) -> NSDragOperation { .copy }
    func draggingSession(_ session:NSDraggingSession,endedAt screenPoint:NSPoint,operation:NSDragOperation) { dragging = [] }
}
struct PullArea:NSViewRepresentable {
    let clips:[Clip]
    var bundle = false
    var begin:(()->Void)? = nil
    var failed:((String)->Void)? = nil
    let click:()->Void
    func makeNSView(context:Context) -> PullView { PullView() }
    func updateNSView(_ view:PullView,context:Context) {
        view.clips = clips;view.bundle = bundle;view.click = click;view.begin = begin;view.failed = failed
    }
}
final class IslandState:ObservableObject {
    @Published var clips = [Clip]()
    @Published var expanded = false
    @Published var targeted = false
    @Published var message = ""
    func collect(_ incoming:[Clip]) {
        var next = clips
        for c in incoming where !next.contains(where:{ $0.id == c.id || $0.matches(c) }) { next.append(c) }
        guard next.count <= 100,next.reduce(0,{$0+$1.size}) <= 128*1024*1024 else { message = "收藏岛已满，请先移出部分内容";return }
        clips = next;message = ""
    }
    func clear() { clips = [];message = "";targeted = false }
}
private final class IslandHost:NSHostingView<IslandBody> {
    weak var owner:App?
    override func draggingEntered(_ sender:NSDraggingInfo) -> NSDragOperation {
        guard let owner,sender.draggingSourceOperationMask.contains(.copy) else { return [] }
        owner.island.targeted = true;return .copy
    }
    override func draggingUpdated(_ sender:NSDraggingInfo) -> NSDragOperation { owner?.island.targeted == true ? .copy : [] }
    override func draggingExited(_ sender:NSDraggingInfo?) {owner?.island.targeted = false}
    override func prepareForDragOperation(_ sender:NSDraggingInfo) -> Bool { owner?.island.targeted == true }
    override func performDragOperation(_ sender:NSDraggingInfo) -> Bool {
        guard let owner else { return false }
        defer { owner.island.targeted = false }
        if let local = sender.draggingSource as? PullView,!local.dragging.isEmpty {
            owner.collect(local.dragging);return true
        }
        let board = sender.draggingPasteboard
        guard let item = Clip.read(board,source:"收藏岛",bundle:"") else { return false }
        if item.kind == .file {
            var incoming = [Clip]()
            for path in item.paths {
                let url = URL(fileURLWithPath:path)
                if let c = DragFiles.shared.original(url,in:owner.lib.items) { incoming.append(c) }
                else if url.deletingLastPathComponent().standardizedFileURL.path == DragFiles.shared.folder.standardizedFileURL.path,
                        let data = try? Data(contentsOf:url),let image = try? Pictures.decode(data),let c = try? Pictures.clip(image,name:"收藏岛") {
                    incoming.append(c)
                } else { incoming.append(Clip(source:"访达",bundle:"",kind:.file,text:path,paths:[path])) }
            }
            owner.collect(incoming)
        } else { owner.collect([item]) }
        return true
    }
}

private struct IslandBody:View {
    let host:App
    @ObservedObject var state:IslandState
    @ObservedObject var lib:Library
    @AppStorage("pictureStitch") private var stitch = true
    private var images:[Clip] { state.clips.filter { $0.kind == .image } }
    var body:some View {
        Group {
            if state.expanded {
                VStack(spacing:10) {
                    HStack {
                        Label("收藏岛",systemImage:"tray.full").font(.headline)
                        Text("\(state.clips.count)").monospacedDigit().foregroundStyle(.secondary)
                        Spacer()
                        Button {host.setIsland(false)} label:{Image(systemName:"chevron.right").frame(width:23,height:22)}.buttonStyle(.plain).help("收起")
                    }
                    if state.clips.isEmpty {
                        Spacer()
                        Image(systemName:"arrow.down.to.line.compact").font(.title)
                        Text("拖入文字、图片或文件").foregroundStyle(.secondary)
                        Spacer()
                    } else {
                        ScrollView {
                            LazyVStack(spacing:5) {
                                ForEach(state.clips) { clip in
                                    HStack(spacing:7) {
                                        HStack(spacing:7) {
                                            if let img = lib.thumb(clip) { Image(nsImage:img).resizable().scaledToFit().frame(width:35,height:31) }
                                            else { Image(systemName:clip.kind.symbol).frame(width:27) }
                                            Text(verbatim:clip.summaryTitle(maximum:22)).lineLimit(1).font(.callout)
                                            Spacer(minLength:0)
                                        }.frame(height:35)
                                            .overlay { PullArea(clips:[clip],failed:{ state.message = $0 }) { host.copyIsland([clip]) } }
                                            .help("点按拷贝，或拖到其他应用")
                                        Button {state.clips.removeAll{$0.id == clip.id};state.message = ""} label:{Image(systemName:"xmark.circle")}.buttonStyle(.plain).foregroundStyle(.secondary)
                                    }.padding(.horizontal,8).background(.quaternary,in:RoundedRectangle(cornerRadius:10))
                                }
                            }
                        }
                    }
                    Text(state.message.isEmpty ? "点按拷贝 · 关闭功能或退出时清空" : state.message)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    HStack {
                        Button("清空"){state.clear()}.disabled(state.clips.isEmpty)
                        if stitch && images.count >= 2 {
                            Button("拼图"){ host.setIsland(false);host.openDesk(images) }.disabled(images.count > 20)
                        }
                        Spacer()
                        Label("全部拖出",systemImage:"square.and.arrow.up").font(.callout).padding(.horizontal,10).padding(.vertical,6)
                            .background(.quaternary,in:Capsule())
                            .overlay { PullArea(clips:state.clips,bundle:true,failed:{state.message = $0}) { host.copyIsland(state.clips) } }
                            .help("拖出全部，文字转成 TXT 文件。点按可拷贝。")
                            .opacity(state.clips.isEmpty ? 0.45 : 1)
                    }
                }.padding(14)
            } else {
                Button {host.setIsland(true)} label:{
                    VStack(spacing:5) {
                        Image(systemName:state.targeted ? "plus" : "tray.full.fill").font(.system(size:16))
                        Text("\(state.clips.count)").monospacedDigit().font(.caption)
                    }.frame(maxWidth:.infinity,maxHeight:.infinity).contentShape(Rectangle())
                }.buttonStyle(.plain).help("收藏岛 · 拖入或点按展开")
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
            .background(.regularMaterial,in:RoundedRectangle(cornerRadius:20,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:20,style:.continuous).strokeBorder(state.targeted ? Color.accentColor : Color.white.opacity(0.45),lineWidth:state.targeted ? 2.5 : 0.7).allowsHitTesting(false))
    }
}

extension App {
    func setIsland(_ expanded:Bool) {
        guard prefs.bool(forKey:"islandEnabled") else {
            islandWindow?.orderOut(nil);islandWindow = nil;island.clear();island.expanded = false;return
        }
        if islandWindow == nil {
            let window = NSPanel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            window.isOpaque = false;window.backgroundColor = .clear;window.hasShadow = true
            window.hidesOnDeactivate = false;window.isReleasedWhenClosed = false
            window.level = .floating;window.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
            let view = IslandHost(rootView:IslandBody(host:self,state:island,lib:lib))
            view.sizingOptions = [];view.owner = self;window.contentView = view
            view.registerForDraggedTypes([.fileURL,.png,.tiff,.string,.URL])
            islandWindow = window
        }
        guard let win = islandWindow,let screen = (panel?.isVisible == true ? panel?.screen : nil) ?? islandWindow?.screen ?? NSScreen.main else { return }
        island.expanded = expanded
        win.appearance = NSApp.appearance
        let area = screen.visibleFrame, w:CGFloat = expanded ? 284 : 42, h:CGFloat = expanded ? 368 : 72
        let rect = NSRect(x:area.maxX-w-8,y:floor(area.midY-h/2),width:w,height:h)
        win.setFrame(rect,display:true);win.orderFrontRegardless()
    }
    func collect(_ clips:[Clip]) {
        guard prefs.bool(forKey:"islandEnabled") else { return }
        island.collect(clips)
        setIsland(true)
        if panel.isVisible { dismiss() }
    }
    func copyIsland(_ clips:[Clip]) {
        guard !clips.isEmpty else {return}
        pendingPaste += 1
        let objects = Self.batches(clips,plain:false,separator:prefs.string(forKey:"separator") ?? "\n").flatMap{$0}
        pb.clearContents()
        island.message = pb.writeObjects(objects) ? "已拷贝" : "拷贝失败，请尝试拖出"
        last = pb.changeCount
    }
    @objc func toggleIsland() { setIsland(!island.expanded) }
    func applicationDidChangeScreenParameters(_ notification:Notification) {
        if islandWindow != nil { setIsland(island.expanded) }
    }
}
