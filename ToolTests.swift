import AppKit
import SwiftUI

extension App {
    func testTools(_ picture:Clip,_ expect:(Bool,String)->Void,_ snapshot:(NSView,String)->Void) {
        func wait(_ seconds:Double) { RunLoop.current.run(until:Date().addingTimeInterval(seconds)) }
        let args = prefs.volatileDomain(forName:UserDefaults.argumentDomain)
        var options = args
        options["pictureStitch"] = true;options["pictureEdit"] = true;options["pictureFiles"] = true
        options["islandEnabled"] = true;options["beamPower"] = 0.75
        prefs.setVolatileDomain(options,forName:UserDefaults.argumentDomain)
        defer { prefs.setVolatileDomain(args,forName:UserDefaults.argumentDomain);setIsland(false) }
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at:tmp) }
        func chart(_ offset:Int,_ height:Int = 360,_ bars:Bool = false,_ flat:Bool = false) -> CGImage {
            let c = CGContext(data:nil,width:320,height:height,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
            for i in 0..<height {
                let t = CGFloat(i+offset)
                let color = flat || (bars && (i < 25 || i >= height-20)) ? CGColor(gray:0.95,alpha:1) :
                    CGColor(red:0.4+0.35*sin(t*1.7),green:0.52+0.43*cos(t*0.6),blue:0.6+0.32*sin(t*0.25),alpha:1)
                c.setFillColor(color); c.fill(CGRect(x:0,y:height-i-1,width:320,height:1))
            }
            return c.makeImage()!
        }
        do {
            let frames = [chart(0),chart(221),chart(439)]
            let smart = try Pictures.join(frames,mode:.smart)
            expect(smart.seams == 2 && smart.image.height == 799,"two exact overlaps")
            func raw(_ image:CGImage) -> Data {
                let c = CGContext(data:nil,width:image.width,height:image.height,bitsPerComponent:8,bytesPerRow:4*image.width,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
                c.draw(image,in:CGRect(x:0,y:0,width:image.width,height:image.height))
                return Data(bytes:c.data!,count:image.width*image.height*4)
            }
            expect(raw(smart.image) == raw(chart(0,799)),"stitched rows match complete source")
            let fixed = try Pictures.join([chart(0,360,true),chart(200,360,true)],mode:.smart)
            expect(fixed.seams == 1 && raw(fixed.image) == raw(chart(0,560,true)),"skip fixed top and bottom")
            // A text-heavy scroll with large blank margins and unequal line lengths.
            let sheet = NSImage(size:NSSize(width:428,height:940),flipped:false) { bounds in
                NSColor.white.setFill();bounds.fill()
                let labels = ["周五下午三点，带上反光板", "沿江步道 · 日落", "图书馆前集合", "相机、三脚架和水", "新建拍摄清单"]
                for n in 0..<22 {
                    let label = String(format:"%02d   ",n+1)+labels[(n*n+n/3)%labels.count]
                    (label as NSString).draw(at:NSPoint(x:22,y:895-n*41),withAttributes:[.font:NSFont.systemFont(ofSize:17),.foregroundColor:NSColor.black])
                }
                return true
            }
            let page = try Pictures.decode(sheet.tiffRepresentation!)
            let top = page.cropping(to:CGRect(x:0,y:0,width:page.width,height:page.height*2/3))!
            let bottom = page.cropping(to:CGRect(x:0,y:page.height/3,width:page.width,height:page.height-page.height/3))!
            let doc = try Pictures.join([top,bottom],mode:.smart)
            expect(doc.seams == 1 && raw(doc.image) == raw(page),"text document with whitespace")
            let flat = chart(0,300,false,true)
            let plain = try Pictures.join([flat,flat],mode:.smart)
            expect(plain.seams == 0 && plain.image.height == 600,"avoid ambiguous blank rows")
            let mixed = try Pictures.join([frames[0],flat],mode:.smart)
            expect(mixed.seams == 0 && mixed.image.height == 660,"unrelated images remain intact")
            let wide = try Pictures.join(frames,mode:.horizontal,gap:8,radius:20)
            let grid = try Pictures.join(frames,mode:.grid,gap:6)
            expect(wide.image.width == 976 && raw(wide.image)[3] == 0,"horizontal layout and transparent rounded corners")
            expect(grid.image.width == 646 && grid.image.height == 726,"grid layout")
            let part = try Pictures.crop(frames[0],CGRect(x:0,y:0.25,width:1,height:0.5))
            expect(raw(part) == raw(chart(90,180)),"crop uses original top-left pixels")
            let png = try Pictures.encode(part)
            let restored = try Pictures.decode(png)
            expect(raw(restored) == raw(part),"PNG roundtrip")
            let jpg = try Pictures.export(wide.image,jpeg:true,limit:12000)
            expect(jpg.starts(with:[255,216]) && jpg.count <= 12000,"JPEG hard size limit")
            let store = DragFiles(base:tmp)
            let first = try Pictures.clip(frames[0],name:"测试")
            let file = try store.urls(first)[0]
            let data = try Data(contentsOf:file)
            expect(data == first.pixels && store.original(file,in:[first])?.id == first.id,"image file drag retains original")
            let converted = try store.urls(picture)[0]
            let convertedData = try Data(contentsOf:converted)
            expect(convertedData.starts(with:[137,80,78,71]),"TIFF drag converts to PNG")
            let text = try store.urls(.string("临时测试"),includeText:true)[0]
            let string = try String(contentsOf:text,encoding:.utf8)
            expect(string == "临时测试","batch drag text file")
            store.clean(now:Date().addingTimeInterval(1900))
            expect(!fm.fileExists(atPath:file.path) && !fm.fileExists(atPath:text.path),"only generated files expire")
            var clips = try frames.map { try Pictures.clip($0,name:"测试") }
            lib.items = clips;lib.reset(manual:true);lib.mark();lib.select(2);lib.mark()
            expect(lib.canStitch && lib.selected.map(\.id) == [clips[0].id,clips[2].id],"ordered marked images")
            let textClip = Clip.string("临时文案")
            clips.append(textClip)
            collect(clips);collect([textClip]);wait(0.35)
            expect(islandWindow?.isVisible == true && island.expanded && island.clips.count == 4,"island accepts mixed clips and skips duplicates")
            if let v = islandWindow?.contentView {
                snapshot(v,"island")
                expect([NSPasteboard.PasteboardType.png,.tiff,.fileURL,.string].allSatisfy(v.registeredDraggedTypes.contains),"island drop formats")
            }
            copyIsland([textClip])
            expect(pb.string(forType:.string) == textClip.text,"island copy on private pasteboard")
            setIsland(false);wait(0.2)
            expect(islandWindow?.frame.width == 42 && island.clips.count == 4,"collapse preserves contents")
            options["islandEnabled"] = false
            prefs.setVolatileDomain(options,forName:UserDefaults.argumentDomain)
            setIsland(false)
            expect(islandWindow == nil && island.clips.isEmpty,"switch off removes island and contents")
            openDesk([picture]);wait(0.6)
            if let v = desk?.contentView {snapshot(v,"desk")}
            expect(desk?.isVisible == true,"picture tools window")
            // Dispatch local mouse events to this window only, then confirm
            // the default action writes the selected area to the private board.
            if let window = desk {
                func track(_ type:NSEvent.EventType,_ x:CGFloat,_ y:CGFloat) {
                    if let event = NSEvent.mouseEvent(with:type,location:NSPoint(x:x,y:y),modifierFlags:[],
                        timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,
                        eventNumber:1,clickCount:1,pressure:1) { window.sendEvent(event) }
                    wait(0.04)
                }
                track(.leftMouseDown,210,380);track(.leftMouseDragged,355,335)
                track(.leftMouseDragged,500,260);track(.leftMouseUp,500,260);wait(0.18)
                if let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],
                    timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,
                    characters:"\r",charactersIgnoringModifiers:"\r",isARepeat:false,keyCode:36) { window.sendEvent(event) }
                wait(0.55)
                let copied = try Clip.read(pb,source:"",bundle:"")?.pixels.map { try Pictures.decode($0) }
                expect(copied.map { (299...307).contains($0.width) && (124...130).contains($0.height) } == true,
                       "drag selection and Return copy cropped pixels")
            }
            let document = try [top,bottom].map { try Pictures.clip($0,name:"文档") }
            openDesk(document);wait(0.7)
            if let v = desk?.contentView {snapshot(v,"join")}
            expect(desk?.isVisible == true,"stitching preview")
            desk?.close()
            let a = EdgeBeam.point(315),b = EdgeBeam.point(135)
            expect(a.x < 0.1 && a.y < 0.1 && b.x > 0.9 && b.y > 0.9,"beam tracks opposite corners")
            // A dark plate makes even a one-pixel white rim easy to detect.
            options["beamPower"] = 0.0
            for rim in [0.0,1.0] {
                options["glassRim"] = rim
                prefs.setVolatileDomain(options,forName:UserDefaults.argumentDomain)
                let test = VStack(spacing:8) {
                    SelectionPlate().frame(width:160,height:40)
                    GlassRest().frame(width:160,height:40)
                }.padding(8).background(Color.black)
                    .environment(\.selectionColor,SelectionColor.graphite).environment(\.colorScheme,.dark)
                let tile = NSHostingView(rootView:test)
                tile.frame = NSRect(x:0,y:0,width:176,height:104)
                tile.layoutSubtreeIfNeeded()
                let bitmap = tile.bitmapImageRepForCachingDisplay(in:tile.bounds)!
                tile.cacheDisplay(in:tile.bounds,to:bitmap)
                for top in [8,56] {
                    let y = top * bitmap.pixelsHigh / 104
                    let bottom = (top+40) * bitmap.pixelsHigh / 104 - 1
                    let values = [y,(y+bottom)/2,bottom].compactMap {
                        bitmap.colorAt(x:bitmap.pixelsWide/2,y:$0)?.redComponent
                    }
                    expect(values.count == 3 && (values.max() ?? 1)-(values.min() ?? 0) < 0.01,
                           "no tile rim at panel strength \(rim), row \(top)")
                }
            }
            for finish in PanelFinish.allCases {
                let bg = finish.native ? 0.26 : 0.14
                let tile = NSHostingView(rootView:GlassRest().frame(width:160,height:40)
                    .padding(12).background(Color(white:bg))
                    .environment(\.panelFinish,finish).environment(\.colorScheme,.dark))
                tile.frame = NSRect(x:0,y:0,width:184,height:64)
                tile.layoutSubtreeIfNeeded()
                let bitmap = tile.bitmapImageRepForCachingDisplay(in:tile.bounds)!
                tile.cacheDisplay(in:tile.bounds,to:bitmap)
                let center = bitmap.colorAt(x:bitmap.pixelsWide/2,y:bitmap.pixelsHigh/2)!.redComponent
                let outside = bitmap.colorAt(x:bitmap.pixelsWide/2,y:bitmap.pixelsHigh/12)!.redComponent
                expect(abs(center-outside) > 0.045,"distinct borderless night tile "+finish.title)
            }
            options["glassRim"] = args["glassRim"]
            var lights = [String:(CGFloat,CGFloat)]()
            let color = SelectionColor(hex:"#F1F0EC")!
            for (n,angle,power) in [("off",315.0,0.0),("left",315.0,1.0),("right",135.0,1.0)] {
                options["beamAngle"] = angle;options["beamPower"] = power
                prefs.setVolatileDomain(options,forName:UserDefaults.argumentDomain)
                let view = SelectionPlate().frame(width:356,height:46).padding(18)
                    .background(Color(white:0.16)).environment(\.selectionColor,color)
                let box = NSHostingView(rootView:view)
                box.frame = NSRect(x:0,y:0,width:392,height:82)
                snapshot(box,"beam-"+n)
                let rep = box.bitmapImageRepForCachingDisplay(in:box.bounds)!
                box.cacheDisplay(in:box.bounds,to:rep)
                let pixels = [0.15,0.5,0.85].compactMap { rep.colorAt(x:Int(Double(rep.pixelsWide)*$0),y:rep.pixelsHigh/2) }
                func brightness(_ x:Double,_ y:Double) -> CGFloat {
                    rep.colorAt(x:Int(Double(rep.pixelsWide)*x),y:Int(Double(rep.pixelsHigh)*y))!.redComponent
                }
                lights[n] = (brightness(0.104,0.195),brightness(0.896,0.805))
                let reference = NSColor(color.fill).usingColorSpace(rep.colorSpace)!
                expect(pixels.count == 3 && pixels.allSatisfy { abs($0.redComponent-reference.redComponent) < 0.01 &&
                    abs($0.blueComponent-reference.blueComponent) < 0.01 && abs($0.greenComponent-reference.greenComponent) < 0.01 },"solid interior "+n)
            }
            if let left = lights["left"],let right = lights["right"],let off = lights["off"] {
                expect(left.0 > off.0+0.03 && right.1 > off.1+0.03 && abs(left.1-off.1) < 0.01 && abs(right.0-off.0) < 0.01,"directional exterior glow switches sides")
            }
            options["beamPower"] = 0.42;options["beamAngle"] = 315.0
            prefs.setVolatileDomain(options,forName:UserDefaults.argumentDomain)
            lib.selectionColor = color; lib.items = [picture,textClip]
            show(true);focusField();wait(0.4)
            snapshot(panel.contentView!,"beam-panel")
            let root = panel.contentView!
            let point = NSPoint(x:155,y:root.isFlipped ? 120 : root.bounds.height-120)
            let hit = root.hitTest(root.convert(point,to:root.superview))
            expect(hit is PullView,"image tile accepts native drag (\(String(describing:hit)))")

            dismiss()
            // A synthetic subject on a plain background for Vision. Do not use user photos.
            let img = NSImage(size:NSSize(width:640,height:480),flipped:false) { rect in
                NSColor.white.setFill();rect.fill()
                NSColor.darkGray.setFill()
                NSBezierPath(ovalIn:NSRect(x:180,y:55,width:285,height:33)).fill()
                NSColor.systemOrange.setFill()
                NSBezierPath(ovalIn:NSRect(x:160,y:70,width:320,height:320)).fill()
                NSColor.systemGreen.setFill()
                NSBezierPath(ovalIn:NSRect(x:320,y:375,width:90,height:42)).fill()
                return true
            }
            do {
                let subject = try Pictures.subject(Pictures.decode(img.tiffRepresentation!))
                let pixels = raw(subject)
                let alpha = stride(from:3,to:pixels.count,by:4)
                expect(alpha.contains(where:{pixels[$0] == 0}) && alpha.contains(where:{pixels[$0] > 240}),"Vision foreground cutout and transparent mask")
            } catch { print("SKIP Vision fixture",error.localizedDescription) }
        } catch { expect(false,"tools "+error.localizedDescription) }
    }
}
