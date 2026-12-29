import AppKit
import UniformTypeIdentifiers

extension Pictures {
    static func export(_ image:CGImage,jpeg:Bool,limit:Int) throws -> Data {
        if !jpeg { return try encode(image) }
        var current = image
        for _ in 0..<9 {
            let best = try encode(current,jpegQuality:0.94)
            if limit == 0 || best.count <= limit { return best }
            let smallest = try encode(current,jpegQuality:0.52)
            if smallest.count <= limit {
                var data = smallest, low = 0.52, high = 0.94
                for _ in 0..<6 {
                    let quality = (low+high)/2
                    let test = try encode(current,jpegQuality:quality)
                    if test.count > limit { high = quality } else { low = quality; data = test }
                }
                return data
            }
            let scale = min(0.88,0.94*sqrt(Double(limit)/Double(smallest.count)))
            let w = max(1,Int(Double(current.width)*scale)),h = max(1,Int(Double(current.height)*scale))
            guard let context = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
                space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { break }
            context.interpolationQuality = .high
            context.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
            guard let scaled = context.makeImage() else { break }
            current = scaled
        }
        throw PictureError("无法满足文件大小限制，请提高上限。")
    }
    static func png(_ clip:Clip) throws -> Data {
        guard let data = clip.pixels else { throw PictureError("没有图片数据") }
        if data.starts(with:[137,80,78,71,13,10,26,10]) { return data }
        return try encode(decode(data))
    }
    static func clip(_ image:CGImage,name:String) throws -> Clip {
        let data = try encode(image)
        guard data.count <= 32*1024*1024 else { throw PictureError("图片超过 32 MB，请改用存储文件。") }
        return Clip(source:name,bundle:"local.shitie.Paste",kind:.image,text:"图片  \(image.width) × \(image.height)",pixels:data)
    }
}

// Only generated files go in this private folder. External file URLs are
// passed through untouched. Keep a grace period for asynchronous uploads.
final class DragFiles {
    static let shared = DragFiles()
    let folder:URL
    private var images:[URL:UUID] = [:]
    init(base:URL = FileManager.default.temporaryDirectory) {
        folder = base.appendingPathComponent("local.shitie.Paste-Drag",isDirectory:true)
    }
    func put(_ data:Data,ext:String,id:UUID? = nil) throws -> URL {
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let file = folder.appendingPathComponent("VelaPaste-\(UUID().uuidString).\(ext)")
        try data.write(to:file,options:.withoutOverwriting)
        if let id { images[file] = id }
        return file
    }
    func original(_ url:URL,in clips:[Clip]) -> Clip? {
        guard let id = images[url] else { return nil }
        return clips.first { $0.id == id }
    }
    func clean(now:Date = Date()) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.contentModificationDateKey]) else { return }
        for file in files where file.lastPathComponent.hasPrefix("VelaPaste-") {
            guard let date = try? file.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate,
                  now.timeIntervalSince(date) >= 1800 else { continue }
            try? fm.removeItem(at:file)
            images.removeValue(forKey:file)
        }
    }
    func urls(_ clip:Clip,includeText:Bool = false) throws -> [URL] {
        switch clip.kind {
        case .image: return [try put(Pictures.png(clip),ext:"png",id:clip.id)]
        case .file:
            guard !clip.paths.isEmpty,clip.paths.allSatisfy({FileManager.default.fileExists(atPath:$0)}) else { throw PictureError("原文件已移动或删除") }
            return clip.paths.map { URL(fileURLWithPath:$0) }
        default: return includeText ? [try put(Data(clip.text.utf8),ext:"txt")] : []
        }
    }
}

extension App {
    func savePicture(_ data:Data,jpeg:Bool,from window:NSWindow?,completion:@escaping (String)->Void) {
        let save = NSSavePanel()
        save.allowedContentTypes = [jpeg ? .jpeg : .png]
        save.canCreateDirectories = true
        save.nameFieldStringValue = jpeg ? "VelaPaste.jpg" : "VelaPaste.png"
        let done:(NSApplication.ModalResponse)->Void = { response in
            guard response == .OK,let url = save.url else { return }
            do { try data.write(to:url,options:.atomic); completion("已存储 "+url.lastPathComponent) }
            catch { completion(error.localizedDescription) }
        }
        if let window { save.beginSheetModal(for:window,completionHandler:done) }
        else { NSApp.activate(ignoringOtherApps:true); save.begin(completionHandler:done) }
    }
    func copyResult(_ clip:Clip) -> Bool {
        pendingPaste += 1
        pb.clearContents()
        guard pb.writeObjects(clip.pasteObjects()) else { return false }
        last = pb.changeCount
        if !lib.paused { lib.add(clip) }
        return true
    }
}
