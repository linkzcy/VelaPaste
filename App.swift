import AppKit
import SwiftUI
import ApplicationServices

let tag: Int64 = 0x535449455650
private let callback: CGEventTapCallBack = { _, type, event, info in
    let app = Unmanaged<App>.fromOpaque(info!).takeUnretainedValue()
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        app.dismiss()
        app.gesture.reset(clearKeys:true)
        if let tap = app.tap { CGEvent.tapEnable(tap:tap,enable:true) }
    } else if event.getIntegerValueField(.eventSourceUserData) != tag && app.handle(type,event) {
        return nil
    }
    return Unmanaged.passUnretained(event)
}

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    let lib = Library()
    var gesture = Gesture()
    var tap:CFMachPort?
    var runSource:CFRunLoopSource?
    var panel:FloatingPanel!
    weak var field:NSTextField?
    var settings:NSWindow?
    var desk:NSWindow?
    let island = IslandState()
    var islandWindow:NSPanel?
    var status:NSStatusItem!
    var last = -1
    var timer:Timer?
    var holdTimer:Timer?
    var check = 0
    var wasPaused = false
    var iconName = ""
    var target:NSRunningApplication?
    var previous:NSRunningApplication?
    var local:Any?
    var mouse:Any?
    var serial = 0
    var pendingPaste = 0
    var test = false
    var testEffects = [String]()
    var pb:NSPasteboard = .general
    func applicationDidFinishLaunching(_ notification:Notification) {
        prefs.register(defaults:["hold":0.32,"limit":100,"groupClips":true,"glassDepth":0.54,"glassRim":0.65,"motion":1.0,"surface":0,"days":30,"separator":"\n","stay":false,"excluded":""])
        prefs.register(defaults:["pictureFiles":true,"pictureEdit":true,"pictureStitch":true,"islandEnabled":false,
                                 "beamAngle":315.0,"beamPower":0.42])
        NSApp.setActivationPolicy(.accessory)
        applyTheme(prefs.integer(forKey:"theme"),save:false)
        if CommandLine.arguments.contains("--test") {
            test = true
            var args = prefs.volatileDomain(forName:UserDefaults.argumentDomain)
            args["stay"] = false; args["hold"] = 0.21; args["groupClips"] = true; args["motion"] = 1.0
            args["beamPower"] = 0.0;args["islandEnabled"] = false
            prefs.setVolatileDomain(args,forName:UserDefaults.argumentDomain)
            pb = NSPasteboard.withUniqueName()
            createPanel()
            _ = Timer.scheduledTimer(withTimeInterval:0.04,repeats:false) { _ in self.runTests() }
            return
        }
        if NSRunningApplication.runningApplications(withBundleIdentifier:"local.shitie.Paste").contains(where:{$0.processIdentifier != getpid()}) { NSApp.terminate(nil); return }
        let saved = prefs.integer(forKey:"limit")
        if retentionCount(saved) != saved { prefs.set(retentionCount(saved),forKey:"limit") }
        status = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        status.button?.toolTip = "VelaPaste · 剪贴板历史"
        let menu = NSMenu()
        menu.delegate = self; status.menu = menu
        lib.openVault()
        createPanel()
        DragFiles.shared.clean()
        setIsland(false)
        previous = external()
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(self,selector:#selector(activated(_:)),name:NSWorkspace.didActivateApplicationNotification,object:nil)
        nc.addObserver(self,selector:#selector(sleeping),name:NSWorkspace.willSleepNotification,object:nil)
        nc.addObserver(self,selector:#selector(sleeping),name:NSWorkspace.sessionDidResignActiveNotification,object:nil)
        nc.addObserver(self,selector:#selector(sleeping),name:NSWorkspace.activeSpaceDidChangeNotification,object:nil)
        local = NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.leftMouseDown,.rightMouseDown]) { [weak self] event in
            guard let self, self.panel.isVisible else { return event }
            if event.type != .keyDown {
                if event.window === self.panel {
                    if event.type == .rightMouseDown || event.locationInWindow.y > self.panel.frame.height - 46 { self.latch() }
                } else if event.window === self.settings { self.dismiss() }
                return event
            }
            return self.localKey(event) ? nil : event
        }
        mouse = NSEvent.addGlobalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown,.otherMouseDown]) { [weak self] _ in
            if self?.panel.isVisible == true { self?.dismiss() }
        }
        sync()
        // Start with subsequent user copies. Do not collect the clipboard from before launch.
        last = pb.changeCount
        let t = Timer(timeInterval:0.24,repeats:true) { [weak self] _ in self?.tick() }
        t.tolerance = 0.04; timer = t; RunLoop.main.add(t,forMode:.common)
        if !prefs.bool(forKey:"welcomed") || !lib.hasAccess {
            showSettings()
            prefs.set(true,forKey:"welcomed")
        }
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool { showSettings(); return true }
    func applicationWillTerminate(_ notification:Notification) {
        disableTap()
        lib.io.sync {}
    }
    func external() -> NSRunningApplication? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else { return nil }
        return app
    }
    @objc func activated(_ n:Notification) {
        guard let a = external() else { return }
        previous = a
        if (panel.isVisible || gesture.phase != .idle) && target?.processIdentifier != a.processIdentifier { dismiss() }
    }
    @objc func sleeping() { dismiss(); gesture.reset(clearKeys:true); pendingPaste += 1 }
    func tick() {
        check += 1
        if check % 6 == 0 { sync() }
        if check % 1250 == 0 { DragFiles.shared.clean() }
        if check % 15000 == 0 { lib.trim() }
        if !lib.paused && !panel.isVisible { autoreleasepool { poll() } }
    }
    func excluded(_ bundle:String,_ source:String) -> Bool {
        let names = (prefs.string(forKey:"excluded") ?? "").components(separatedBy:CharacterSet(charactersIn:",，\n")).map { $0.trimmingCharacters(in:.whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty }
        return names.contains(bundle.lowercased()) || names.contains(source.lowercased())
    }
    func poll() {
        let stamp = pb.changeCount
        guard stamp != last else { return }
        last = stamp
        let app = external()
        let source = app?.localizedName ?? "Mac"
        let bundle = app?.bundleIdentifier ?? ""
        guard !excluded(bundle,source) else { return }
        if #available(macOS 15.4,*), pb.accessBehavior == .alwaysDeny {
            lib.status = "剪贴板访问被拒绝，请在系统设置中允许 VelaPaste"; return
        }
        if let clip = Clip.read(pb,source:source,bundle:bundle), stamp == pb.changeCount {
            if lib.status.hasPrefix("剪贴板访问") { lib.status = "" }
            lib.add(clip)
        }
    }
    func sync() {
        let trusted = AXIsProcessTrusted()
        if lib.hasAccess != trusted { lib.hasAccess = trusted }
        if lib.paused || wasPaused { last = pb.changeCount }; wasPaused = lib.paused
        if !trusted || lib.paused {
            if tap != nil { dismiss(); disableTap() }
        } else if tap == nil {
            let mask = [CGEventType.keyDown,.keyUp,.flagsChanged].reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
            tap = CGEvent.tapCreate(tap:.cgSessionEventTap,place:.headInsertEventTap,options:.defaultTap,eventsOfInterest:mask,callback:callback,userInfo:Unmanaged.passUnretained(self).toOpaque())
            if let tap {
                runSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault,tap,0)
                CFRunLoopAddSource(CFRunLoopGetMain(),runSource,.commonModes)
                CGEvent.tapEnable(tap:tap,enable:true)
                if lib.status.hasPrefix("快捷键") { lib.status = "" }
            } else {
                lib.hasAccess = false; lib.status = "快捷键未启用，请重新授权或重启 VelaPaste"
            }
        }
        let icon = lib.paused ? "pause.circle" : "doc.on.clipboard"
        if iconName != icon {
            iconName = icon
            let img = NSImage(systemSymbolName:icon,accessibilityDescription:"VelaPaste")
            img?.isTemplate = true; status.button?.image = img
        }
    }
    func disableTap() {
        if let tap { CGEvent.tapEnable(tap:tap,enable:false); CFMachPortInvalidate(tap) }
        if let runSource { CFRunLoopRemoveSource(CFRunLoopGetMain(),runSource,.commonModes) }
        tap = nil; runSource = nil
        gesture.reset(clearKeys:true)
    }
    @objc func requestAccess() {
        let opt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opt)
        if let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
    func menuNeedsUpdate(_ menu:NSMenu) {
        menu.removeAllItems()
        func add(_ name:String,_ action:Selector?,_ key:String = "") {
            let item = NSMenuItem(title:name,action:action,keyEquivalent:key)
            item.target = self
            menu.addItem(item)
        }
        add("VelaPaste  ·  \(lib.items.count) 条记录",nil)
        if !lib.hasAccess { add("开启辅助功能…",#selector(requestAccess)) }
        menu.addItem(.separator())
        add("打开剪贴板",#selector(openManual))
        if prefs.bool(forKey:"islandEnabled") { add(island.expanded ? "收起收藏岛" : "展开收藏岛",#selector(toggleIsland)) }
        add(lib.paused ? "恢复记录和快捷键" : "暂停记录和快捷键",#selector(pause))
        add("设置与使用说明…",#selector(showSettings),",")
        menu.addItem(.separator())
        add("退出 VelaPaste",#selector(quit),"q")
    }
    @objc func quit() { NSApp.terminate(nil) }
    @objc func pause() { lib.paused.toggle(); last = pb.changeCount; sync() }
    func applyTheme(_ choice:Int,save:Bool = true) {
        let mode = (0...2).contains(choice) ? choice : 0
        let appearance:NSAppearance? = mode == 0 ? nil : NSAppearance(named:mode == 1 ? .aqua : .darkAqua)
        if save && !test { prefs.set(mode,forKey:"theme") }
        NSApp.appearance = appearance
        panel?.appearance = appearance
        settings?.appearance = appearance
        desk?.appearance = appearance;islandWindow?.appearance = appearance
        lib.theme = mode
    }
    @objc func showSettings() {
        dismiss()
        if settings == nil {
            let win = PreferencesWindow(contentRect:NSRect(x:0,y:0,width:516,height:652),styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
            win.appearance = NSApp.appearance
            win.isReleasedWhenClosed = false
            win.title = "VelaPaste"; win.titlebarAppearsTransparent = true; win.titleVisibility = .hidden
            win.contentView = NSHostingView(rootView:SettingsView(host:self,lib:lib))
            win.center(); settings = win
        }
        NSApp.activate(ignoringOtherApps:true)
        settings?.makeKeyAndOrderFront(nil)
    }
    func createPanel() {
        panel = FloatingPanel(contentRect:NSRect(x:0,y:0,width:408,height:474),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.appearance = NSApp.appearance
        panel.isFloatingPanel = true; panel.becomesKeyOnlyIfNeeded = true
        panel.level = .popUpMenu; panel.isOpaque = false; panel.backgroundColor = .clear
        panel.isReleasedWhenClosed = false; panel.hasShadow = true; panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle,.transient]
        panel.animationBehavior = .none
        let content = NSHostingView(rootView:PickerView(lib:lib,host:self))
        content.sizingOptions = []
        panel.contentView = content
    }
    private var lookup = 0
    private var placement:InsertionTarget?
    private var activeLookup:Int?
    private let locatorQueue = DispatchQueue(label:"local.shitie.caret",qos:.userInteractive)
    private func preparePlacement(manual:Bool) {
        lookup &+= 1
        let ticket = lookup
        placement = nil
        activeLookup = nil
        guard !test, lib.hasAccess, let pid = target?.processIdentifier else { return }
        let delay = manual ? 0 : max(0,prefs.double(forKey:"hold") - 0.15)
        // Overlap the accessibility request with the hold interval, outside the event tap.
        DispatchQueue.main.asyncAfter(deadline:.now()+delay) { [weak self] in
            guard let self, ticket == self.lookup, manual || self.gesture.phase == .waiting else { return }
            self.locatorQueue.async {
                let position = CaretQuery().locate(pid:pid)
                DispatchQueue.main.async {
                    guard ticket == self.lookup, self.target?.processIdentifier == pid else { return }
                    self.placement = position
                    if self.activeLookup == ticket, self.panel.isVisible,let frame = position.position(on:NSScreen.screens) {
                        self.panel.setFrame(frame,display:true)
                        self.activeLookup = nil
                    }
                }
            }
        }
    }
    @objc func openManual() {
        target = external() ?? previous
        preparePlacement(manual:true)
        let ticket = lookup
        DispatchQueue.main.asyncAfter(deadline:.now()+0.045) { [weak self] in
            guard let self, ticket == self.lookup else { return }
            self.show(true)
            self.focusField()
        }
    }
    func show(_ manual:Bool) {
        serial += 1
        field?.stringValue = ""
        lib.reset(manual:manual)
        activeLookup = placement == nil ? lookup : nil
        if let rect = (placement ?? InsertionTarget()).position(on:NSScreen.screens) {
            panel.setFrame(rect,display:true)
        }
        lib.opening &+= 1
        // Settle the window state before the first frame. In stay mode only
        // the first responder changes on release, never the glass material.
        if !manual { panel.makeFirstResponder(nil) }
        panel.orderFrontRegardless()
        if let islandWindow {
            setIsland(false)
            if islandWindow.frame.intersects(panel.frame),let screen = panel.screen {
                let area = screen.visibleFrame
                islandWindow.setFrameOrigin(NSPoint(x:area.minX+8,y:islandWindow.frame.minY))
            }
        }
        if !manual && (lib.surface.native || prefs.bool(forKey:"stay")) {
            panel.makeKey()
        }
        panel.invalidateShadow()
    }
    func latch() {
        holdTimer?.invalidate()
        gesture.reset()
        if !lib.manual { lib.manual = true }
    }
    func focusField() {
        latch()
        if !panel.isKeyWindow { panel.makeKey() }
        if let field { panel.makeFirstResponder(field); field.selectText(nil) }
    }
    func dismiss() {
        lookup &+= 1; activeLookup = nil; placement = nil
        serial += 1
        holdTimer?.invalidate()
        gesture.reset()
        panel?.orderOut(nil)
        if islandWindow != nil && !island.expanded { setIsland(false) }
        lib.runningOCR = false
    }
    func localKey(_ event:NSEvent) -> Bool {
        guard lib.manual else { return false }
        if let editor = field?.currentEditor() as? NSTextView, editor.hasMarkedText() { return false }
        let cmd = event.modifierFlags.contains(.command)
        switch event.keyCode {
        case 53: dismiss()
        case 36,76: finish(plain:event.modifierFlags.contains(.shift))
        case 125: lib.select(lib.index+1)
        case 126: lib.select(lib.index-1)
        case 48: lib.cycle(event.modifierFlags.contains(.shift) ? -1 : 1)
        case 35 where cmd: lib.pin()
        case 51 where cmd: lib.remove()
        case 49 where cmd: lib.mark()
        case 3 where cmd: focusField()
        case 9 where cmd: field?.currentEditor()?.paste(nil)
        case 0 where cmd: field?.selectText(nil)
        case 8 where cmd: (field?.currentEditor() as? NSTextView)?.copy(nil)
        case 7 where cmd: (field?.currentEditor() as? NSTextView)?.cut(nil)
        default: return false
        }
        return true
    }
    func handle(_ type:CGEventType,_ e:CGEvent) -> Bool {
        let key = Int(e.getIntegerValueField(.keyboardEventKeycode))
        let flags = e.flags
        let cmd = flags.contains(.maskCommand)
        if type == .flagsChanged {
            if !cmd && gesture.phase != .idle {
                holdTimer?.invalidate()
                let pending = gesture.pendingStep
                let action = gesture.releaseCommand()
                if let pending { lib.select(lib.index+pending) }
                if action == .paste && prefs.bool(forKey:"stay") { focusField() }
                else { perform(action) }
            }
            return false
        }
        if type == .keyUp {
            let a = gesture.up(key)
            if a != .pass && key == 9 { holdTimer?.invalidate() }
            perform(a)
            return a != .pass
        }
        if gesture.isConsumed(key) && e.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return true }
        if gesture.phase == .idle {
            guard cmd && key == 9 && !(panel.isVisible && lib.manual) else { return false }
            if !test {
                guard let app = external(), !excluded(app.bundleIdentifier ?? "",app.localizedName ?? "") else { return false }
                target = app
            }
        }
        let a = gesture.down(key,cmd:cmd,shift:flags.contains(.maskShift),other:!flags.intersection([.maskAlternate,.maskControl]).isEmpty,repeated:e.getIntegerValueField(.keyboardEventAutorepeat) != 0)
        perform(a)
        return a != .pass && !(a == .cancel && key != 53)
    }
    func perform(_ a:Gesture.Action) {
        switch a {
        case .pass,.eat: break
        case .arm:
            if gesture.phase == .waiting { preparePlacement(manual:false) }
            holdTimer?.invalidate()
            let t = Timer(timeInterval:prefs.double(forKey:"hold"),repeats:false) { [weak self] _ in
                guard let self else { return }
                let next = self.gesture.timeout()
                self.perform(next)
            }
            holdTimer = t; RunLoop.main.add(t,forMode:.common)
        case .ordinaryPaste: lookup &+= 1; placement = nil; sendV(to:target)
        case .open:
            if !test && !lib.paused { poll() }
            show(false)
        case .next(let n): lib.select(lib.index+n)
        case .mark: lib.mark()
        case .paste: finish()
        case .plain: finish(plain:true)
        case .copy: finish(copy:true)
        case .cancel: dismiss()
        case .pin: lib.pin()
        case .remove: lib.remove()
        case .preview: lib.preview.toggle(); lib.transform = -1
        case .search: lib.preview = false; lib.transform = -1; focusField()
        case .transform: transform()
        case .filter(let n): lib.cycle(n)
        }
    }
    func transform() {
        if lib.current?.kind == .image { ocr() } else { lib.convert() }
    }
    func ocr() {
        guard let item = lib.current, item.kind == .image, !lib.runningOCR else { return }
        focusField()
        lib.runningOCR = true
        let generation = serial
        DispatchQueue.global(qos:.userInitiated).async {
            let recognized = try? item.recognize()
            DispatchQueue.main.async {
                guard generation == self.serial else { return }
                self.lib.runningOCR = false
                guard let recognized, !recognized.isEmpty else { self.lib.flash("未识别到文字"); return }
                let clip = Clip.string(recognized,source:"图片识字")
                self.lib.add(clip)
                self.field?.stringValue = ""
                self.lib.reset(manual:true)
                self.lib.preview = true
            }
        }
    }
    func sendV(to app:NSRunningApplication?) {
        if test { testEffects.append("paste"); return }
        guard let app, !app.isTerminated, external()?.processIdentifier == app.processIdentifier else { return }
        let source = CGEventSource(stateID:.privateState)
        for down in [true,false] {
            guard let e = CGEvent(keyboardEventSource:source,virtualKey:9,keyDown:down) else { continue }
            e.flags = .maskCommand
            e.setIntegerValueField(.eventSourceUserData,value:tag)
            e.post(tap:.cgSessionEventTap)
        }
    }
    static func batches(_ clips:[Clip],plain:Bool,separator:String) -> [[NSPasteboardWriting]] {
        let asText = clips.allSatisfy { $0.kind != .image && (plain || $0.kind != .file) }
        if asText && clips.count > 1 { return [[clips.map(\.text).joined(separator:separator) as NSString]] }
        if !plain && clips.allSatisfy({$0.kind == .file}) { return [clips.flatMap { $0.pasteObjects() }] }
        return clips.map { $0.pasteObjects(plain:plain) }
    }
    func finish(copy:Bool = false,plain:Bool = false) {
        guard !lib.runningOCR else { return }
        let clips = lib.selected
        let app = target
        dismiss()
        guard !clips.isEmpty else { return }
        let batches = Self.batches(clips,plain:plain,separator:prefs.string(forKey:"separator") ?? "\n")
        pendingPaste += 1
        let generation = pendingPaste
        let canPost = !copy && (test || (lib.hasAccess && !lib.paused && app != nil))
        if canPost, let app, external() == nil { app.activate() }
        func paste(_ i:Int) {
            guard generation == self.pendingPaste else { return }
            if i > 0 && (self.last != self.pb.changeCount || self.external()?.processIdentifier != app?.processIdentifier) { return }
            self.pb.clearContents()
            let ok = self.pb.writeObjects(canPost ? batches[i] : batches.flatMap { $0 })
            self.last = self.pb.changeCount
            guard ok, canPost else { return }
            DispatchQueue.main.asyncAfter(deadline:.now() + (i == 0 ? 0.075 : 0.04)) {
                guard generation == self.pendingPaste, self.pb.changeCount == self.last else { return }
                self.sendV(to:app)
                if i+1 < batches.count { DispatchQueue.main.asyncAfter(deadline:.now()+0.26) { paste(i+1) } }
            }
        }
        paste(0)
    }
}
