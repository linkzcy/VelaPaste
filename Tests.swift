import AppKit
import SwiftUI

// --test uses a private pasteboard, generated samples and no global event tap.
extension App {
    func runTests() {
        var checks = 0, failures = 0
        func expect(_ ok:Bool,_ note:String) {
            checks += 1
            if !ok { failures += 1 }
            print(ok ? "PASS" : "FAIL",note)
        }
        func wait(_ seconds:Double) { RunLoop.current.run(until:Date().addingTimeInterval(seconds)) }
        @discardableResult func key(_ k:Int,_ down:Bool = true,_ flags:CGEventFlags = .maskCommand,repeatKey:Bool = false) -> Bool {
            let event = CGEvent(keyboardEventSource:nil,virtualKey:CGKeyCode(k),keyDown:down)!
            event.flags = flags
            if repeatKey { event.setIntegerValueField(.keyboardEventAutorepeat,value:1) }
            return handle(k == 55 ? .flagsChanged : down ? .keyDown : .keyUp,event)
        }
        func release() { key(55,false,[]) }
        func hold() { key(9); wait(prefs.double(forKey:"hold")+0.09); key(9,false) }
        func tapV(_ flags:CGEventFlags = .maskCommand) { key(9,true,flags); key(9,false,flags) }
        let dest = URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
        func snapshot(_ v:NSView,_ name:String) {
            v.layoutSubtreeIfNeeded()
            guard let b = v.bitmapImageRepForCachingDisplay(in:v.bounds) else { return }
            v.cacheDisplay(in:v.bounds,to:b)
            try? b.representation(using:.png,properties:[:])?.write(to:dest.appendingPathComponent(name+".png"))
        }
        let dir = dest.appendingPathComponent("test-"+UUID().uuidString)
        do {
            let store = try Vault(dir)
            let value = Clip.string("测试本地存储")
            try store.save(value)
            let raw = try Data(contentsOf:store.path(value.id))
            expect(raw.range(of:Data(value.text.utf8)) == nil,"encoded history")
            let fresh = try Vault(dir).load()
            expect(fresh.first?.matches(value) == true,"reopen history")
            try store.remove(value.id)
            let after = try store.load()
            expect(after.isEmpty,"remove on disk")
            try FileManager.default.removeItem(at:dir)
        } catch { expect(false,"storage \(error)") }
        func roundtrip(_ c:Clip) -> Clip? {
            pb.clearContents(); pb.writeObjects(c.pasteObjects())
            return Clip.read(pb,source:c.source,bundle:c.bundle)
        }
        var rich = Clip.string("项目计划")
        rich.rich = Data("{\\rtf1 test}".utf8)
        expect(roundtrip(rich)?.matches(rich) == true,"RTF and Unicode")
        let link = Clip.string("https://www.apple.com.cn/mac/",source:"Safari")
        expect(roundtrip(link)?.kind == .link,"link")
        let paths = [dest.path+"/拍摄清单.pdf",dest.path+"/分镜稿.pages"]
        let files = Clip(source:"访达",bundle:"com.apple.finder",kind:.file,text:paths.joined(separator:"\n"),paths:paths)
        expect(roundtrip(files)?.paths == paths,"ordered file URLs")
        let p = NSPasteboardItem()
        p.setString("private",forType:.string)
        p.setString("",forType:.init("org.nspasteboard.ConcealedType"))
        pb.clearContents(); pb.writeObjects([p])
        expect(Clip.read(pb,source:"test",bundle:"sample") == nil,"concealed")
        pb.clearContents(); pb.setString("private",forType:.string)
        expect(Clip.read(pb,source:"test",bundle:"com.agilebits.onepassword7") == nil,"password manager")
        let sample = NSImage(size:NSSize(width:720,height:240),flipped:false) { frame in
            NSColor.white.setFill(); frame.fill()
            ("VelaPaste 2026" as NSString).draw(at:NSPoint(x:44,y:90),withAttributes:[.font:NSFont.systemFont(ofSize:68),.foregroundColor:NSColor.black])
            return true
        }
        let picture = Clip(source:"截屏",bundle:"sample",kind:.image,text:"图片  720 × 240",pixels:sample.tiffRepresentation)
        expect(roundtrip(picture)?.thumbnail(100) != nil,"image transfer")
        do { let result = try picture.recognize(); expect(result.contains("2026"),"OCR \(result)") }
        catch { expect(false,"OCR \(error)") }
        let one = Clip.string("周五下午三点，摄影棚见。",source:"信息")
        let two = Clip.string("把这两段放进同一份笔记里",source:"备忘录")
        let three = Clip.string("沿江步道 · 日落前半小时",source:"备忘录")
        for (i,var item) in [one,link,two,files,three,picture,Clip.string("新建一个空白文档",source:"文本编辑")].enumerated().reversed() {
            item.date = Date().addingTimeInterval(-Double([16,120,240,510,720,1060,1500][i]))
            item.pinned = i == 1
            lib.add(item)
        }
        expect(lib.items.count == 7,"capture")
        lib.reset(manual:false)
        lib.filter(.pinned); expect(lib.rows.count == 1,"pins")
        lib.filter(.all); lib.query = "笔记"; lib.refresh()
        expect(lib.rows.count == 1 && lib.current?.id == two.id,"search Chinese")
        lib.reset(manual:false)
        expect(!key(9,true,[.maskShift,.maskCommand]) && !key(9,false),"preserve command shift V")
        expect(!key(9,true,[]) && !key(9,false,[]),"normal V")
        tapV(); release()
        expect(!panel.isVisible && testEffects.count == 1,"short press once")
        key(9); release()
        expect(key(9,true,[],repeatKey:true),"no stray V repeat after release")
        key(9,false,[])
        expect(testEffects.count == 2,"release command first")
        lib.hasAccess = true
        hold()
        expect(panel.isVisible && lib.current?.id == one.id && lib.marks.isEmpty,"hold opens without marking")
        tapV(); expect(lib.current?.id == link.id,"advance")
        tapV([.maskCommand,.maskShift]); expect(lib.current?.id == one.id,"reverse")
        tapV([.maskCommand,.maskShift]); expect(lib.index == 6,"wrap")
        tapV()
        key(9); key(9,true,.maskCommand,repeatKey:true); wait(prefs.double(forKey:"hold")+0.07); key(9,false)
        expect(lib.marks == [one.id] && lib.index == 0,"hold and repeat mark once")
        tapV();tapV();hold()
        expect(lib.marks == [one.id,two.id],"multiple marks")
        wait(0.14)
        snapshot(panel.contentView!,"marked")
        release()
        wait(0.18)
        expect(!panel.isVisible && pb.string(forType:.string) == [one.text,two.text].joined(separator:prefs.string(forKey:"separator")!),"ordered multiple paste")
        expect(testEffects.count == 3,"dispatch only once")
        hold(); tapV(); wait(0.16)
        snapshot(panel.contentView!,"panel")
        key(53); key(53,false); release()
        expect(!panel.isVisible && testEffects.count == 3,"escape cancels")
        hold(); key(9);release();key(9,false,[]);wait(0.15)
        expect(pb.string(forType:.string) == link.text && testEffects.count == 4,"last V still held on release")
        hold(); key(3);key(3,false);release();wait(0.1)
        expect(panel.isVisible && lib.manual && self.field?.currentEditor() != nil,"F enters search")
        dismiss()
        hold(); key(35); key(35,false)
        expect(lib.current?.pinned == true,"pin shortcut")
        key(51); key(51,false)
        expect(lib.items.count == 7,"protect pinned item")
        key(35); key(35,false)
        key(49); key(49,false)
        expect(lib.preview,"space preview")
        key(49); key(49,false)
        key(7); key(7,false)
        expect(lib.variant?.0 == "纯文本","transform text")
        key(53);key(53,false);release()
        hold(); hold(); hold()
        expect(lib.marks.isEmpty && lib.index == 0,"unmark on hold")
        key(51);key(51,false)
        expect(lib.items.count == 6 && lib.index == 0,"delete")
        key(53);key(53,false);release()
        let items = App.batches([one,picture,files],plain:false,separator:" ")
        expect(items.count == 3 && items.last?.count == 2,"mixed clipboard batches")
        expect(App.batches([one,two],plain:true,separator:" ")[0][0] as? String == one.text+" "+two.text,"text separator")
        let frame = NSRect(x:-1440,y:100,width:1440,height:876)
        for pt in [NSPoint(x:-1439,y:974),NSPoint(x:-1,y:102),NSPoint(x:-720,y:812)] {
            let caret = CGRect(origin:pt,size:CGSize(width:0,height:17))
            let placed = InsertionTarget.panelFrame(near:caret,in:frame)
            expect(frame.contains(placed),"popup inside display")
            expect(!placed.intersects(caret.insetBy(dx:-1,dy:0)),"popup avoids caret")
        }
        let flipped = InsertionTarget.cocoa(CGRect(x:-720,y:-70,width:0,height:18),primaryTop:900)
        expect(flipped == CGRect(x:-720,y:952,width:0,height:18),"zero-width AX caret on second display")
        let broad = CGRect(x:0,y:0,width:1440,height:900)
        for (k,pt) in [CGPoint(x:200,y:740),CGPoint(x:760,y:15),CGPoint(x:600,y:460),CGPoint(x:1340,y:460)].enumerated() {
            let caret = CGRect(origin:pt,size:CGSize(width:0,height:17))
            let pop = InsertionTarget.panelFrame(near:caret,in:broad)
            let distances = [caret.minY-pop.maxY,pop.minY-caret.maxY,pop.minX-caret.maxX,caret.minX-pop.maxX]
            expect(abs(distances[k]-10)<0.5 && broad.contains(pop),"caret gap on side \(k)")
        }
        let field = CGRect(x:35,y:420,width:580,height:36)
        let panelRect = InsertionTarget.panelFrame(near:field,in:CGRect(x:0,y:0,width:730,height:810))
        expect(!field.intersects(panelRect),"wide field stays visible on small display")
        let longClip = Clip.string("一二三四五六七八九十甲乙丙丁")
        expect(longClip.summaryTitle(maximum:12) == "一二三四五六七八九十甲乙…" && longClip.text.hasSuffix("丙丁"),"truncate preview only")
        expect(retentionCount(-12) == 10 && retentionCount(9) == 10, "retention minimum")
        expect(retentionCount(101) == 100 && retentionCount(300) == 100, "retention maximum")
        expect((10...100).allSatisfy { retentionCount($0) == $0 }, "all 91 slider values")
        let testLib = Library()
        var pinned = Clip.string("置顶")
        pinned.pinned = true
        testLib.items = [pinned] + (0..<110).map { Clip.string(String($0)) }
        testLib.trim()
        expect(testLib.items.count == retentionCount(prefs.integer(forKey:"limit")) + 1 && testLib.items.first?.pinned == true,"trim individual clips excluding pins")
        func artwork(_ n:Int) -> Clip {
            let im = NSImage(size:NSSize(width:560,height:330),flipped:false) { bounds in
                let colors:[[NSColor]] = [[.systemIndigo,.systemPink,.systemOrange],[.systemBlue,.systemTeal,.systemMint],[.systemOrange,.systemRed,.systemPurple]]
                NSGradient(colors:colors[n])!.draw(in:bounds,angle:-64)
                NSColor.white.withAlphaComponent(0.85).setFill()
                NSBezierPath(ovalIn:NSRect(x:320-n*86,y:140+n*17,width:96,height:96)).fill()
                for j in 0...3 {
                    let path = NSBezierPath()
                    let y = CGFloat(130-j*38)
                    path.move(to:NSPoint(x:0,y:y))
                    path.curve(to:NSPoint(x:560,y:y+26),controlPoint1:NSPoint(x:160,y:y+CGFloat(n-1)*160),controlPoint2:NSPoint(x:360,y:y-CGFloat(n-1)*210))
                    path.line(to:NSPoint(x:560,y:0)); path.line(to:.zero); path.close()
                    NSColor(srgbRed:0.025,green:0.04,blue:0.25,alpha:0.33).setFill()
                    path.fill()
                }
                return true
            }
            return Clip(source:"预览",bundle:"test",kind:.image,text:"图片  560 × 330",pixels:im.tiffRepresentation)
        }
        let pics = (0...2).map(artwork)
        var demo = [one,three,two] + pics + [link,files]
        for i in demo.indices { demo[i].date = Date().addingTimeInterval(-Double(60*i)) }
        lib.items = demo
        hold()
        expect(ClipStrip.make(lib.rows,grouped:true).map(\.range.count) == [3,3,1,1],"three texts and three images in two strips")
        expect(ClipStrip.make([one,two,pics[0],pics[1]],grouped:true).map(\.range.count) == [2,2],"pairs in two strips")
        expect(ClipStrip.make(lib.rows,grouped:false).count == demo.count,"optional ungrouped display")
        hold(); tapV(); hold()
        expect(lib.selected.map(\.id) == [one.id,three.id],"mark independently inside strip")
        wait(0.55); snapshot(panel.contentView!,"strips")
        release(); wait(0.18)
        expect(pb.string(forType:.string) == [one.text,three.text].joined(separator:prefs.string(forKey:"separator")!),"ordered paste from strip")
        hold(); for _ in 0..<4 { tapV() }; hold(); tapV(); hold()
        expect(lib.selected.map(\.id) == [pics[1].id,pics[2].id],"independent image marks")
        wait(0.55); snapshot(panel.contentView!,"images")
        key(53); key(53,false); release()
        lib.items = (1...12).map { Clip.string("拷贝内容 \($0)") }
        hold(); for _ in 0..<9 { tapV() }
        wait(0.48); snapshot(panel.contentView!,"long")
        expect(abs(panel.frame.height-474) < 1,"stable height for one strip")
        expect(lib.current?.text == "拷贝内容 10","keyboard scrolling to tenth slot")
        lib.expanded.insert(lib.rows[0].id)
        wait(0.5); snapshot(panel.contentView!,"expanded")
        expect(abs(panel.frame.height-474) < 1,"stable height for expanded strip")
        expect(lib.index == 9,"expand preserves highlight")
        tapV()
        expect(lib.index == 10,"advance in expanded list")
        tapV([.maskCommand,.maskShift])
        expect(lib.index == 9,"reverse in expanded list")
        key(53); key(53,false); release()
        lib.items = [one,two]
        hold(); wait(0.34)
        expect(abs(panel.frame.height-474) < 1,"stable height after reopen")
        key(49); key(49,false); wait(0.4)
        expect(abs(panel.frame.height-474) < 1,"stable preview height")
        key(49); key(49,false); wait(0.4)
        expect(abs(panel.frame.height-474) < 1,"stable list height after preview")
        key(53); key(53,false); release()
        lib.items = demo
        let initialTint = lib.selectionColor
        lib.selectionColor = .graphite
        let sky = SelectionColor(hex:"#66CCFF")!
        expect(sky.hex == "#66CCFF" && SelectionColor(hex:" 66ccff ") == sky,"same hex with or without #")
        expect(["#FFF","12345G","", "##66CCFF", "#66CCFF12","+01234"].allSatisfy { SelectionColor(hex:$0) == nil },"reject invalid values")
        expect(sky.darkText && !SelectionColor.graphite.darkText,"automatic foreground")
        for literal in ["#FF0000","#00FF00","#0000FF","#000000","#FFFFFF","#66CCFF","#55031E"] {
            let tint = SelectionColor(hex:literal)!
            expect(SelectionColor(color:tint.fill) == tint,"picker sRGB roundtrip "+literal)
        }
        let initialTheme = lib.theme
        let initialFinish = lib.surface
        lib.surface = .liquid
        for d in [0.0,0.5,1.0] {
            expect((PanelFinish.liquid.native ? PanelFinish.liquid.coverage(d) == 0 : PanelFinish.clear.coverage(d) < PanelFinish.liquid.coverage(d)) &&
                   PanelFinish.liquid.coverage(d) < PanelFinish.matte.coverage(d) &&
                   PanelFinish.matte.coverage(d) < 1,"translucent finishes at depth \(d)")
            expect(abs(PanelFinish.clear.effectAlpha(d) - (0.70 + 0.22 * d)) < 0.0001 &&
                   PanelFinish.matte.effectAlpha(d) == 1,"held glass strength at \(d)")
        }
        func containsView(_ root:NSView,matching predicate:(NSView)->Bool) -> Bool {
            predicate(root) || root.subviews.contains { containsView($0,matching:predicate) }
        }
        func checkMaterial(_ finish:PanelFinish,_ label:String) {
            // cacheDisplay doesn't capture the WindowServer's refracted backdrop.
            // Verify the live system views themselves, including after F.
            if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency { return }
            let root = panel.contentView!
            if #available(macOS 26.0,*), finish == .liquid {
                expect(containsView(root) { view in
                    guard let glass = view as? NSGlassEffectView else { return false }
                    return glass.style == .clear && glass.bounds.width > 400 && glass.cornerRadius > 20
                },"native lens "+label)
                expect(!containsView(root) { view in
                    guard let effect = view as? NSVisualEffectView else { return false }
                    return effect.blendingMode == .behindWindow && effect.bounds.height > 460 && effect.bounds.width > 400
                },"no secondary center material "+label)
            } else {
                expect(containsView(root) { view in
                    guard let effect = view as? NSVisualEffectView, effect.bounds.width > 400 else { return false }
                    let material:NSVisualEffectView.Material = finish == .matte ? .popover : .hudWindow
                    return effect.blendingMode == .behindWindow && effect.material == material &&
                        effect.state == .active &&
                        abs(effect.alphaValue - finish.effectAlpha(prefs.double(forKey:"glassDepth"))) < 0.001
                },"backdrop "+label)
            }
        }
        var plates = [CGFloat]()
        func checkPlate(_ file:String) {
            snapshot(panel.contentView!,file)
            guard let data = try? Data(contentsOf:dest.appendingPathComponent(file+".png")),
                  let image = NSBitmapImageRep(data:data) else { expect(false,"missing "+file); return }
            // Inspect encoded neutral RGB samples directly. colorAt returns calibrated
            // RGB for cached AppKit PNGs even when a Display P3 profile is attached.
            func point(_ x:Double,_ y:Double) -> NSColor? {
                image.colorAt(x:Int(Double(image.pixelsWide)*x),y:Int(Double(image.pixelsHigh)*y))
            }
            let fill = [point(0.403,0.314),point(0.597,0.314),point(0.55,0.348),point(0.043,0.137)].compactMap{$0}
            expect(fill.count == 4 && fill.allSatisfy {
                $0.alphaComponent > 0.99 && abs($0.redComponent-1/3) < 0.012 &&
                abs($0.redComponent-$0.greenComponent) < 0.01 && abs($0.redComponent-$0.blueComponent) < 0.01
            },"graphite card and tab "+file)
            plates.append(contentsOf:fill.map(\.redComponent))

        }
        for (mode,name) in [(1,"day"),(2,"night")] {
            applyTheme(mode)
            let targetMode:NSAppearance.Name = mode == 1 ? .aqua : .darkAqua
            expect(panel.effectiveAppearance.bestMatch(from:[.aqua,.darkAqua]) == targetMode,"panel mode " + name)
            for finish in PanelFinish.allCases {
                lib.surface = finish
                hold(); tapV(); wait(0.38)
                let original = panel.frame
                let tag = name+"-"+String(finish.rawValue)
                expect(!lib.manual && self.field?.currentEditor() == nil,"browse without editor "+tag)
                if #available(macOS 26.0,*), finish == .liquid {
                    // A locked session does not grant key status to any of our windows.
                    if panel.occlusionState.contains(.visible) {
                        expect(panel.isKeyWindow,"key window "+tag)
                    } else {
                        print("SKIP key window while occluded",tag)
                    }
                    expect(panel.styleMask.contains(.nonactivatingPanel),"nonactivating panel "+tag)
                }
                checkMaterial(finish,tag)
                checkPlate(tag)
                lib.selectionColor = sky
                wait(0.18)
                snapshot(panel.contentView!,tag+"-custom")
                let custom = try? Data(contentsOf:dest.appendingPathComponent(tag+"-custom.png"))
                if let custom, let image = NSBitmapImageRep(data:custom) {
                    let fills = [(0.403,0.314),(0.043,0.137)].compactMap { x,y in
                        image.colorAt(x:Int(Double(image.pixelsWide)*x),y:Int(Double(image.pixelsHigh)*y))
                    }
                    let reference = NSColor(srgbRed:0.4,green:0.8,blue:1,alpha:1).usingColorSpace(image.colorSpace)!
                    expect(fills.count == 2 && fills.allSatisfy {
                        abs($0.redComponent-reference.redComponent)<0.012 &&
                        abs($0.greenComponent-reference.greenComponent)<0.012 &&
                        abs($0.blueComponent-reference.blueComponent)<0.012
                    },"custom selection in tab and card "+tag)
                } else { expect(false,"missing custom color snapshot") }
                lib.selectionColor = .graphite
                key(3);key(3,false);release()
                wait(0.31)
                expect(panel.isVisible && lib.manual && self.field?.currentEditor() != nil,"search focused "+tag)
                expect(original == panel.frame && lib.current?.id == three.id,"F keeps location and selection "+tag)
                checkMaterial(finish,tag+"-search")
                checkPlate(tag+"-search")
                lib.select(2); wait(0.31); lib.select(1); wait(0.35)
                checkPlate(tag+"-reverse")
                if let editor = self.field?.currentEditor() as? NSTextView {
                    editor.insertText("摄影棚",replacementRange:editor.selectedRange())
                }
                wait(0.18)
                expect(lib.query == "摄影棚" && lib.rows.count == 1 && lib.current?.id == one.id,"Chinese input after F "+tag)
                snapshot(panel.contentView!,tag+"-query")
                dismiss()
            }
        }
        expect(plates.count == 72 && (plates.max() ?? 1) - (plates.min() ?? 0) < 0.012,
               "same selection across all finishes, appearances, tabs and directions")
        // Exercise Command-up directly. F resets the gesture before Command-up,
        // so the search tests above don't cover the stay preference.
        let arguments = prefs.volatileDomain(forName:UserDefaults.argumentDomain)
        var stayArguments = arguments
        stayArguments["stay"] = true
        prefs.setVolatileDomain(stayArguments,forName:UserDefaults.argumentDomain)
        func glassSamples() -> [NSColor] {
            let v = panel.contentView!
            v.layoutSubtreeIfNeeded()
            guard let image = v.bitmapImageRepForCachingDisplay(in:v.bounds) else { return [] }
            v.cacheDisplay(in:v.bounds,to:image)
            // Sample the search row, tabs, both former dividers, list margin and footer.
            return [(0.60,0.059),(0.86,0.137),(0.67,86.0/474),(0.012,0.5),
                    (0.67,436.0/474),(0.68,0.96)].compactMap { x,y in
                image.colorAt(x:Int(Double(image.pixelsWide)*x),y:Int(Double(image.pixelsHigh)*y))
            }
        }
        for mode in [1,2] {
            applyTheme(mode)
            for finish in PanelFinish.allCases {
                lib.surface = finish
                let tag = "stay \(mode)-\(finish.rawValue)"
                let changes = pb.changeCount
                hold(); tapV(); wait(0.4)
                let before = glassSamples()
                let frame = panel.frame
                let wasKey = panel.isKeyWindow
                expect(!lib.manual && self.field?.currentEditor() == nil,"no premature editing "+tag)
                checkMaterial(finish,tag+" held")
                release(); wait(0.4)
                let after = glassSamples()
                expect(panel.isVisible && panel.frame == frame && lib.manual && lib.current?.id == three.id &&
                       pb.changeCount == changes,"release keeps window and selection without pasting "+tag)
                expect(panel.isKeyWindow == wasKey && self.field?.currentEditor() != nil,"stable focus "+tag)
                checkMaterial(finish,tag+" released")
                expect(before.count == 6 && before == after,"stable field and bars "+tag)
                expect(after.count == 6 && after.allSatisfy { $0 == after.first },
                       "single backdrop across header, list and footer "+tag)
                dismiss()
            }
        }
        prefs.setVolatileDomain(arguments,forName:UserDefaults.argumentDomain)
        lib.cycle(1)
        expect(lib.category == .pinned,"advance category")
        lib.cycle(-1)
        expect(lib.category == .all,"reverse category")
        lib.surface = .liquid
        lib.selectionColor = sky
        applyTheme(0)
        expect(NSApp.appearance == nil && panel.appearance == nil,"follow system appearance")
        lib.hasAccess = true
        testTools(picture,expect,snapshot)
        showSettings(); wait(0.23)
        for (tab,name) in [(0,"settings"),(3,"appearance"),(2,"retention"),(1,"controls"),(4,"tools")] {
            lib.settingsTab = tab; wait(0.38); snapshot(settings!.contentView!,name)
            if tab == 3 {
                for (theme,style) in [(1,"day"),(2,"night")] {
                    applyTheme(theme); wait(0.4)
                    expect(settings?.effectiveAppearance.bestMatch(from:[.aqua,.darkAqua]) == (theme == 1 ? .aqua : .darkAqua),"settings mode "+style)
                    snapshot(settings!.contentView!,"appearance-"+style)
                    let swatch = NSHostingView(rootView:BeamControls().frame(width:450,height:58))
                    swatch.appearance = settings!.effectiveAppearance
                    swatch.frame = NSRect(x:0,y:0,width:450,height:58)
                    swatch.layoutSubtreeIfNeeded()
                    let bitmap = swatch.bitmapImageRepForCachingDisplay(in:swatch.bounds)!
                    swatch.cacheDisplay(in:swatch.bounds,to:bitmap)
                    let ground = bitmap.colorAt(x:bitmap.pixelsWide*397/450,y:bitmap.pixelsHigh*6/58)!.redComponent
                    expect(theme == 1 ? ground > 0.77 : ground < 0.32,"beam preview matches "+style)
                }
                applyTheme(initialTheme)
            }
        }
        lib.surface = initialFinish
        lib.selectionColor = initialTint
        settings?.orderOut(nil)
        pb.releaseGlobally()
        print("RESULT \(checks-failures)/\(checks)")
        fflush(stdout)
        exit(failures == 0 ? 0 : 1)
    }
}
