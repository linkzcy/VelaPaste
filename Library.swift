import AppKit
import Combine

let prefs = UserDefaults.standard
struct ClipStrip: Identifiable {
    let id:UUID
    let kind:Kind
    let range:Range<Int>
    static func make(_ rows:[Clip], grouped:Bool) -> [ClipStrip] {
        var result = [ClipStrip]()
        var i = 0
        while i < rows.count {
            let first = rows[i]
            var end = i+1
            if grouped {
                while end < rows.count && rows[end].kind == first.kind { end += 1 }
            }
            result.append(ClipStrip(id:first.id,kind:first.kind,range:i..<end))
            i = end
        }
        return result
    }
}
func retentionCount(_ input:Int) -> Int { min(100,max(10,input)) }

final class Library: ObservableObject {
    @Published var selectionColor = SelectionColor(hex:prefs.string(forKey:SelectionColor.key) ?? "") ?? .graphite
    @Published var surface = PanelFinish(rawValue:prefs.integer(forKey:"surface")) ?? .liquid
    @Published var items = [Clip]()
    @Published var rows = [Clip]()
    @Published var index = 0
    @Published var expanded = Set<UUID>()
    @Published var opening = 0
    @Published var settingsTab = 0
    @Published var theme = 0
    @Published var marks = [UUID]()
    @Published var category = Category.all
    @Published var query = ""
    @Published var preview = false
    @Published var transform = -1
    @Published var status = ""
    @Published var notice = ""
    @Published var manual = false
    @Published var runningOCR = false
    @Published var hasAccess = false
    @Published var paused = false
    var current: Clip? { rows.indices.contains(index) ? rows[index] : nil }
    var variant: (String,String)? {
        guard transform >= 0, let options = current?.transforms, options.indices.contains(transform) else { return nil }
        return options[transform]
    }
    var canStitch:Bool { marks.count > 1 && selected.allSatisfy { $0.kind == .image } }
    var selected: [Clip] {
        if !marks.isEmpty { return marks.compactMap { id in items.first { $0.id == id } } }
        if let value = variant { return [.string(value.1)] }
        if let current { return [current] }
        return []
    }
    var vault: Vault?
    let io = DispatchQueue(label:"local.shitie.storage",qos:.utility)
    var alertToken = 0
    let cache = NSCache<NSUUID,NSImage>()
    init() { cache.countLimit = 40; cache.totalCostLimit = 20*1024*1024 }
    func openVault() {
        do {
            let store = try Vault(FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Shitie"))
            vault = store
            items = try store.load()
            trim()
        } catch { status = "本地历史读取失败，请检查储存空间与目录权限" }
    }
    func write(_ operation: @escaping (Vault) throws -> Void) {
        guard let vault else { return }
        io.async {
            do { try operation(vault) }
            catch { DispatchQueue.main.async { self.status = "本地历史写入失败，请检查剩余空间" } }
        }
    }
    func add(_ value: Clip) {
        var clip = value
        if let i = items.firstIndex(where: { $0.matches(value) }) {
            let old = items.remove(at:i)
            clip.id = old.id; clip.pinned = old.pinned
        }
        items.insert(clip,at:0)
        write { [clip] in try $0.save(clip) }
        trim()
    }
    func trim() {
        var count = 0, bytes = 0
        let limit = retentionCount(prefs.integer(forKey:"limit"))
        let days = prefs.integer(forKey:"days")
        let cut = Date().addingTimeInterval(-Double(days)*86400)
        var expired = [UUID]()
        items.removeAll { item in
            guard !item.pinned else { return false }
            if (days > 0 && item.date < cut) || count >= limit || bytes + item.size > 128*1024*1024 {
                expired.append(item.id)
                return true
            }
            count += 1; bytes += item.size
            return false
        }
        if !expired.isEmpty { write { [expired] store in for id in expired { try store.remove(id) } } }
    }
    func clear(unpinnedOnly: Bool) {
        let ids = items.filter { !unpinnedOnly || !$0.pinned }.map(\.id)
        items.removeAll { !unpinnedOnly || !$0.pinned }
        write { store in for id in ids { try store.remove(id) } }
        cache.removeAllObjects()
        reset(manual:true)
    }
    func reset(manual: Bool) {
        expanded.removeAll(); query = ""; category = .all; marks = []; self.manual = manual
        notice = ""; refresh()
    }
    func refresh(keeping id:UUID? = nil, fallback:Int = 0) {
        let search = query.trimmingCharacters(in:.whitespacesAndNewlines)
        rows = items.filter { clip in
            (category == .all || (category == .pinned && clip.pinned) || category.rawValue == clip.kind.rawValue) &&
            (search.isEmpty || clip.text.localizedCaseInsensitiveContains(search) || clip.source.localizedCaseInsensitiveContains(search))
        }
        index = rows.firstIndex { $0.id == id } ?? min(fallback,max(0,rows.count-1))
        transform = -1; preview = false
        marks.removeAll { id in !items.contains { $0.id == id } }
    }
    func select(_ n:Int) {
        guard !rows.isEmpty else { return }
        let next = (n + rows.count) % rows.count
        if next != index { index = next }
        transform = -1
    }
    func filter(_ c:Category) {
        category = c; refresh()
    }
    func cycle(_ n:Int) {
        let all = Category.allCases
        filter(all[((all.firstIndex(of:category) ?? 0) + n + all.count) % all.count])
    }
    func pin() {
        guard let id = current?.id, let i = items.firstIndex(where:{ $0.id == id }) else { return }
        items[i].pinned.toggle()
        let updated = items[i]
        write { try $0.save(updated) }
        refresh(keeping:id,fallback:index)
        flash(updated.pinned ? "已置顶 · 不会自动清理" : "已取消置顶")
    }
    func remove() {
        guard let item = current else { return }
        guard !item.pinned else { flash("请先按 P 取消置顶"); return }
        items.removeAll { $0.id == item.id }
        write { try $0.remove(item.id) }
        refresh(fallback:index)
    }
    func mark() {
        guard let id = current?.id else { return }
        transform = -1
        if let i = marks.firstIndex(of:id) { marks.remove(at:i) } else { marks.append(id) }
    }
    func convert() {
        guard let item = current else { return }
        guard marks.isEmpty else { flash("请先取消多选"); return }
        let n = item.transforms.count
        transform = transform + 1 < n ? transform + 1 : -1
        preview = transform >= 0
    }
    func flash(_ text:String) {
        alertToken += 1
        notice = text
        DispatchQueue.main.asyncAfter(deadline:.now()+1.6) { [alertToken] in
            if self.alertToken == alertToken { self.notice = "" }
        }
    }
    func thumb(_ clip:Clip) -> NSImage? {
        if let img = cache.object(forKey:clip.id as NSUUID) { return img }
        let result = clip.thumbnail(360)
        if let result { cache.setObject(result,forKey:clip.id as NSUUID,cost:360*360*4) }
        return result
    }
}
