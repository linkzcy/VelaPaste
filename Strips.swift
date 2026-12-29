import SwiftUI

private struct Cell: Identifiable {
    let n:Int
    let clip:Clip
    var id:UUID { clip.id }
}
private struct ClipTile: View {
    @ObservedObject var lib:Library
    let host:App
    let cell:Cell
    let compact:Bool
    let lens:Namespace.ID
    @State private var hovering = false
    @AppStorage("islandEnabled") private var island = false
    @AppStorage("pictureFiles") private var files = true
    @AppStorage("pictureEdit") private var edit = true
    @AppStorage("pictureStitch") private var stitch = true
    private var fx = Optics()
    var clip:Clip { cell.clip }
    var n:Int { cell.n }
    var active:Bool { n == lib.index }
    var rank:Int? { lib.marks.firstIndex(of:clip.id) }
    var title:String { clip.summaryTitle(maximum:compact ? 12 : 22) }
    var body:some View {
        ZStack(alignment:.topTrailing) {
            Button {
                lib.select(n); host.finish()
            } label:{
                Group {
                    if compact { card } else { line }
                }.frame(maxWidth:.infinity,maxHeight:.infinity).contentShape(Rectangle())
            }.buttonStyle(.plain)
            HStack(spacing:3) {
                if !compact && (hovering || clip.pinned) {
                    Button { lib.select(n); lib.pin() } label:{
                        Image(systemName:clip.pinned ? "pin.fill" : "pin").frame(width:21,height:23)
                    }.buttonStyle(.plain).help("置顶或取消置顶")
                } else if compact && clip.pinned && rank == nil && !hovering {
                    Image(systemName:"pin.fill").font(.caption2).frame(width:20,height:20).background(.thinMaterial,in:Circle()).foregroundStyle(.primary)
                }
                if rank != nil || hovering {
                    Button { lib.select(n); lib.mark() } label:{
                        ZStack {
                            Circle().fill(active ? fx.activeInk : fx.ink)
                            if let rank {
                                Text("\(rank+1)").font(.system(size:10,weight:.semibold)).monospacedDigit()
                                    .contentTransition(.numericText())
                            } else { Image(systemName:"plus").font(.system(size:10,weight:.bold)) }
                        }.foregroundStyle(active ? fx.selected : fx.base).frame(width:17,height:17)
                    }.buttonStyle(.plain).help("标记或取消").transition(.scale(scale:0.45).combined(with:.opacity))
                } else if active && !compact {
                    Image(systemName:"return").font(.system(size:12,weight:.semibold)).frame(width:17,height:17)
                }
            }.padding(.trailing,compact ? 6 : 11).padding(.top,compact ? 7 : 13)
        }
        .foregroundStyle(active ? fx.activeInk : fx.ink)
        .frame(height:compact ? 52 : 46)
        .background {
            ZStack {
                GlassRest(hovered:hovering)
                if active { SelectionPlate().matchedGeometryEffect(id:"focus",in:lens) }
            }
        }
        .overlay(alignment:.bottomTrailing) {
            if compact && active && lib.marks.isEmpty {
                Image(systemName:"return").font(.system(size:9,weight:.semibold))
                    .foregroundStyle(fx.activeDetail).padding(.trailing,10).padding(.bottom,11)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .overlay {
            if island || (files && clip.kind == .image) {
                PullArea(clips:[clip],begin:{ host.latch() },failed:{ lib.flash($0) }) {
                    lib.select(n);host.finish()
                }.padding(.trailing,compact ? 28 : 56)
            }
        }
        .animation(fx.spring,value:hovering).animation(fx.spring,value:rank)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("粘贴此项") { lib.marks = []; lib.select(n); host.finish() }
            Button("仅拷贝") { lib.marks = []; lib.select(n); host.finish(copy:true) }
            Button("预览") { lib.select(n); lib.preview = true }
            if clip.kind == .image && (edit || files) {
                Button(edit ? "局部复制与抠图…" : "图片另存为…") { host.openDesk([clip]) }
            }
            if stitch && lib.canStitch { Button("拼接已标记图片…") { host.openDesk(lib.selected) } }
            if island {
                Button("加入收藏岛") { host.collect([clip]) }
                if !lib.marks.isEmpty { Button("已标记项加入收藏岛") { host.collect(lib.selected) } }
            }
            Button("标记或取消") { lib.select(n); lib.mark() }
            Button(clip.pinned ? "取消置顶" : "置顶") { lib.select(n); lib.pin() }
            if clip.kind == .image { Button("识别图片文字") { lib.select(n); host.ocr() } }
            else { Button("作为纯文本粘贴") { lib.marks = []; lib.select(n); host.finish(plain:true) } }
            Divider()
            Button("删除") { lib.select(n); lib.remove() }.disabled(clip.pinned)
        }
    }
    var line:some View {
        HStack(spacing:11) {
            Group {
                if let img = lib.thumb(clip) { Image(nsImage:img).resizable().scaledToFit() }
                else {
                    ZStack {
                        Circle().fill(active ? fx.activeInk.opacity(0.09) : fx.ink.opacity(0.065))
                        Image(systemName:clip.kind.symbol).font(.system(size:13,weight:.medium)).foregroundStyle(active ? fx.activeInk : fx.ink)
                    }
                }
            }.frame(width:29,height:29)
            VStack(alignment:.leading,spacing:2) {
                Text(verbatim:title).font(.system(size:12.5,weight:.medium)).lineLimit(1)
                Text(clip.source + "  ·  " + clip.age).font(.system(size:10.5)).lineLimit(1)
                    .foregroundStyle(active ? fx.activeDetail : fx.detail)
            }
            Spacer(minLength:0)
        }.padding(.leading,11).padding(.trailing,60)
    }
    @ViewBuilder var card:some View {
        if let image = lib.thumb(clip) {
            Image(nsImage:image).resizable().scaledToFit()
                .frame(maxWidth:78,maxHeight:38)
                .padding(.horizontal,4)
        } else {
            VStack(alignment:.leading,spacing:3) {
                Text(verbatim:title).font(.system(size:12,weight:.medium)).lineLimit(1)
                    .truncationMode(.tail).frame(maxWidth:.infinity,alignment:.leading)
                    .padding(.trailing,hovering || clip.pinned || rank != nil ? 16 : 0)
                Text(clip.age).font(.system(size:10)).foregroundStyle(active ? fx.activeDetail : fx.detail)
            }.padding(.horizontal,10)
        }
    }
}

private struct Strip: View {
    @ObservedObject var lib:Library
    let host:App
    let group:ClipStrip
    let cells:[Cell]
    let lens:Namespace.ID
    private var fx = Optics()
    @State private var start = 0
    @AppStorage("pictureStitch") private var stitch = true
    var expanded:Bool { lib.expanded.contains(group.id) }
    var offset:Int { min(start,max(0,cells.count-3)) }
    var body:some View {
        VStack(spacing:6) {
            if cells.count > 1 {
                HStack(spacing:6) {
                    Button {
                        withAnimation(fx.spring) {
                            if expanded { lib.expanded.remove(group.id) }
                            else { lib.expanded.insert(group.id) }
                        }
                    } label:{
                        HStack(spacing:5) {
                            Image(systemName:group.kind.symbol).foregroundStyle(fx.labelInk)
                            Text(group.kind.rawValue)
                            Text("\(cells.count)").font(.system(size:10.5)).monospacedDigit()
                            Image(systemName:"chevron.right").font(.system(size:9,weight:.bold)).rotationEffect(.degrees(expanded ? 90 : 0))
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).help(expanded ? "收起" : "展开查看完整列表")
                    Spacer()
                    if stitch && group.kind == .image && cells.count <= 20 {
                        Button { host.openDesk(cells.map(\.clip).reversed()) } label: {
                            Label("拼接",systemImage:"rectangle.on.rectangle").font(.caption)
                        }.buttonStyle(.plain).help("按拷贝时间从早到晚拼接整组")
                    }
                    if !expanded && cells.count > 3 {
                        Button { lib.select(group.range.lowerBound + max(0,offset-1)) } label:{Image(systemName:"chevron.left").frame(width:20,height:19)}
                            .buttonStyle(.plain).disabled(offset == 0)
                        Text("\(offset+1)–\(offset+3)").monospacedDigit()
                        Button { lib.select(group.range.lowerBound + min(cells.count-1,offset+3)) } label:{Image(systemName:"chevron.right").frame(width:20,height:19)}
                            .buttonStyle(.plain).disabled(offset+3 >= cells.count)
                    }
                }.font(.system(size:11.5,weight:.medium)).foregroundStyle(fx.labelInk).glassLabel().frame(height:18).padding(.horizontal,9)
            }
            if cells.count > 1 && !expanded {
                HStack(spacing:6) {
                    ForEach(Array(cells.dropFirst(offset).prefix(3))) { cell in
                        ClipTile(lib:lib,host:host,cell:cell,compact:true,lens:lens)
                            .frame(width:cells.count == 2 ? 191 : 125.33)
                            .transition(.opacity.combined(with:.scale(scale:0.97)))
                    }
                }.frame(maxWidth:.infinity)
            } else {
                ForEach(cells) { cell in
                    ClipTile(lib:lib,host:host,cell:cell,compact:false,lens:lens).id(cell.id)
                }
            }
        }
        .onChange(of:lib.index,initial:true){ _,n in
            guard group.range.contains(n) else { return }
            let local = n - group.range.lowerBound
            let next = max(0,min(local,max(offset,local-2)))
            if start != next { withAnimation(fx.spring) { start = next } }
        }
        .onChange(of:group.range) { _,_ in
            start = group.range.contains(lib.index) ? max(0,lib.index-group.range.lowerBound-2) : 0
        }
    }
}
struct HistoryView: View {
    @ObservedObject var lib:Library
    let host:App
    @Namespace private var lens
    private var fx = Optics()
    @AppStorage("groupClips") var grouped = true
    var body:some View {
        let groups = ClipStrip.make(lib.rows,grouped:grouped)
        let active = groups.first { $0.range.contains(lib.index) }
        let anchor = active.map { lib.expanded.contains($0.id) ? AnyHashable(lib.current?.id ?? $0.id) : AnyHashable($0.id.uuidString) }
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing:8) {
                    ForEach(groups) { group in
                        let cells = group.range.compactMap { n in lib.rows.indices.contains(n) ? Cell(n:n,clip:lib.rows[n]) : nil }
                        Strip(lib:lib,host:host,group:group,cells:cells,lens:lens)
                            .id(group.id.uuidString)
                    }
                }.padding(.horizontal,10).padding(.vertical,10)
                    .animation(fx.spring,value:lib.index)
                    .animation(fx.spring,value:lib.marks)
            }
            .onChange(of:anchor,initial:true) { old,value in
                if let value {
                    withAnimation(old == nil ? nil : fx.spring) { proxy.scrollTo(value) }
                }
            }
        }
    }
}
