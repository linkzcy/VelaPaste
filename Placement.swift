import AppKit
import ApplicationServices

// AX screen coordinates start at the primary display's top left. Keep zero-width carets.
struct InsertionTarget {
    var caret: CGRect?
    var field: CGRect?
    var window: CGRect?
    static func cocoa(_ rect:CGRect, primaryTop:CGFloat) -> CGRect {
        CGRect(x:rect.minX,y:primaryTop-rect.maxY,width:rect.width,height:rect.height)
    }
    static func panelFrame(near anchor:CGRect?, in visible:CGRect) -> CGRect {
        let area = visible.insetBy(dx:8,dy:8)
        let w = min(408,area.width), h = min(474,area.height)
        func box(_ x:CGFloat,_ y:CGFloat) -> CGRect {
            CGRect(x:min(max(x.rounded(),area.minX),area.maxX-w),
                   y:min(max(y.rounded(),area.minY),area.maxY-h),width:w,height:h)
        }
        guard let rect = anchor else { return box(area.midX-w/2,area.midY-h/2) }
        let gap:CGFloat = 10
        let x = rect.minX - 18
        if rect.minY-gap-h >= area.minY { return box(x,rect.minY-gap-h) }
        if rect.maxY+gap+h <= area.maxY { return box(x,rect.maxY+gap) }
        let sideY = rect.midY - h*0.65
        if rect.maxX+gap+w <= area.maxX { return box(rect.maxX+gap,sideY) }
        if rect.minX-gap-w >= area.minX { return box(rect.minX-gap-w,sideY) }
        // Wide editor bounds can span the screen. Prefer a shorter panel to hiding the input.
        let bottom = rect.minY-gap-area.minY, top = area.maxY-rect.maxY-gap
        if max(bottom,top) >= 230 {
            let r = box(x,area.minY)
            return CGRect(x:r.minX,y:bottom >= top ? area.minY : rect.maxY+gap,width:w,height:min(h,max(bottom,top)))
        }
        return box(x,bottom > top ? area.minY : area.maxY-h)
    }
    func position(on screens:[NSScreen]) -> CGRect? {
        guard let primary = screens.first else { return nil }
        let top = primary.frame.maxY
        let bounds = window.map { Self.cocoa($0,primaryTop:top) }
        for candidate in [caret,field].compactMap({$0}) {
            let rect = Self.cocoa(candidate,primaryTop:top)
            let point = CGPoint(x:rect.midX,y:rect.midY)
            guard let screen = screens.first(where:{$0.frame.insetBy(dx:-1,dy:-1).contains(point)}) else { continue }
            if let bounds, !bounds.insetBy(dx:-12,dy:-12).contains(point) { continue }
            return Self.panelFrame(near:rect,in:screen.visibleFrame)
        }
        if let bounds {
            func overlap(_ screen:NSScreen)->CGFloat {
                let r = screen.visibleFrame.intersection(bounds)
                return r.isNull ? 0 : r.width*r.height
            }
            if let screen = screens.max(by:{overlap($0)<overlap($1)}), overlap(screen) > 0 {
                let shown = screen.visibleFrame.intersection(bounds)
                let center = CGRect(x:shown.midX,y:shown.midY,width:0,height:0)
                return Self.panelFrame(near:nil,in:screen.visibleFrame).offsetToCenter(center.origin,in:screen.visibleFrame)
            }
        }
        return Self.panelFrame(near:nil,in:(NSScreen.main ?? primary).visibleFrame)
    }
}
private extension CGRect {
    func offsetToCenter(_ point:CGPoint,in screen:CGRect) -> CGRect {
        CGRect(x:max(screen.minX+8,min(point.x-width/2,screen.maxX-width-8)).rounded(),
               y:max(screen.minY+8,min(point.y-height/2,screen.maxY-height-8)).rounded(),width:width,height:height)
    }
}

// Query geometry only. Never request the focused editor's text or selected string.
struct CaretQuery {
    private let deadline = ProcessInfo.processInfo.systemUptime + 0.135
    private func read(_ e:AXUIElement,_ name:String,_ arg:CFTypeRef? = nil) -> CFTypeRef? {
        guard ProcessInfo.processInfo.systemUptime < deadline else { return nil }
        var v:CFTypeRef?
        let result:AXError
        if let arg { result = AXUIElementCopyParameterizedAttributeValue(e,name as CFString,arg,&v) }
        else { result = AXUIElementCopyAttributeValue(e,name as CFString,&v) }
        return result == .success ? v : nil
    }
    private func element(_ e:AXUIElement,_ name:String) -> AXUIElement? {
        guard let v = read(e,name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        let node = v as! AXUIElement
        AXUIElementSetMessagingTimeout(node,0.04)
        return node
    }
    private func value(_ raw:CFTypeRef?,_ type:AXValueType) -> AXValue? {
        guard let raw, CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        let v = raw as! AXValue
        return AXValueGetType(v) == type ? v : nil
    }
    private func frame(_ e:AXUIElement) -> CGRect? {
        guard let p = value(read(e,"AXPosition"),.cgPoint),let s = value(read(e,"AXSize"),.cgSize) else { return nil }
        var pos = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p,.cgPoint,&pos), AXValueGetValue(s,.cgSize,&size),
              pos.x.isFinite,pos.y.isFinite,size.width > 0,size.height > 0 else { return nil }
        return CGRect(origin:pos,size:size)
    }
    private func rect(_ result:CFTypeRef?) -> CGRect? {
        var box = CGRect.zero
        guard let v = value(result,.cgRect), AXValueGetValue(v,.cgRect,&box),
              !box.isNull, box.minX.isFinite,box.minY.isFinite,box.height >= 2,box.height < 180,box.width < 1600 else { return nil }
        return box
    }
    private func caret(_ e:AXUIElement) -> CGRect? {
        func bounds(_ start:Int,_ count:Int) -> CGRect? {
            var range = CFRange(location:start,length:count)
            guard let param = AXValueCreate(.cfRange,&range) else { return nil }
            return rect(read(e,"AXBoundsForRange",param))
        }
        if let r = value(read(e,"AXSelectedTextRange"),.cfRange) {
            var selection = CFRange()
            if AXValueGetValue(r,.cfRange,&selection), selection.location >= 0, selection.location < Int.max/2 {
                let i = selection.location
                // AppKit may report the empty range one line above its actual baseline.
                // Keep the insertion x (also correct for RTL) and use a glyph for the line box.
                let empty = bounds(i,0).flatMap { $0.width < 80 ? $0 : nil }
                if let next = bounds(i,1) {
                    let x = empty?.minX ?? next.minX
                    if abs(next.minX-x) < 3 || abs(next.maxX-x) < 3 || empty == nil {
                        return CGRect(x:x,y:next.minY,width:1,height:next.height)
                    }
                }
                if i > 0, let last = bounds(i-1,1) {
                    if let empty {
                        if abs(last.maxX-empty.minX) < 3 || abs(last.minX-empty.minX) < 3 {
                            return CGRect(x:empty.minX,y:last.minY,width:1,height:last.height)
                        }
                        if last.width >= 80 && abs(empty.minY-last.minY) < 2 && empty.minX < last.minX {
                            return empty.offsetBy(dx:0,dy:empty.height)
                        }
                    } else if last.width < 160 {
                        return CGRect(x:last.maxX,y:last.minY,width:1,height:last.height)
                    }
                }
                if let empty { return empty }
            }
        }
        if let marker = read(e,"AXSelectedTextMarkerRange"), let b = rect(read(e,"AXBoundsForTextMarkerRange",marker)) {
            return CGRect(x:b.minX,y:b.minY,width:1,height:b.height)
        }
        return nil
    }
    func locate(pid:pid_t) -> InsertionTarget {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.04)
        var result = InsertionTarget()
        if let focus = element(app,"AXFocusedUIElement") {
            result.caret = caret(focus)
            let role = read(focus,"AXRole") as? String ?? ""
            if ["AXTextField","AXTextArea","AXComboBox","AXSearchField"].contains(role) {
                result.field = frame(focus)
                if let box = result.field, let c = result.caret,
                   c.maxY <= box.minY+1, c.maxY >= box.minY-c.height {
                    result.caret = c.offsetBy(dx:0,dy:c.height)
                }
            }
            if result.caret == nil, let child = element(focus,"AXFocusedUIElement"), !CFEqual(child,focus) {
                result.caret = caret(child)
            }
        }
        if let window = element(app,"AXFocusedWindow") { result.window = frame(window) }
        return result
    }
}
