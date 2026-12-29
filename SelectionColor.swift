import AppKit
import SwiftUI

struct SelectionColor: Equatable {
    static let graphite = SelectionColor(rgb:0x555555)
    static let key = "selectionHex"
    private let rgb:Int
    private init(rgb:Int) { self.rgb = rgb }
    init?(hex:String) {
        var s = hex.trimmingCharacters(in:.whitespacesAndNewlines)
        if s.first == "#" { s.removeFirst() }
        guard s.utf8.count == 6, s.allSatisfy({ $0.isASCII && $0.isHexDigit }),
              let value = Int(s,radix:16) else { return nil }
        rgb = value
    }
    init?(color:Color) {
        guard let c = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        func byte(_ n:CGFloat)->Int { Int((min(1,max(0,n))*255).rounded()) }
        rgb = byte(c.redComponent)<<16 | byte(c.greenComponent)<<8 | byte(c.blueComponent)
    }
    var hex:String { String(format:"#%06X",rgb) }
    private func channel(_ shift:Int) -> Double { Double((rgb >> shift) & 255)/255 }
    var fill:Color { Color(.sRGB,red:channel(16),green:channel(8),blue:channel(0)) }
    // Pick the higher contrast foreground in linear sRGB, including midtones.
    var darkText:Bool {
        func linear(_ v:Double)->Double { v <= 0.04045 ? v/12.92 : pow((v+0.055)/1.055,2.4) }
        let luminance = 0.2126*linear(channel(16)) + 0.7152*linear(channel(8)) + 0.0722*linear(channel(0))
        return (luminance+0.05)/0.05 > 1.05/(luminance+0.05)
    }
    var ink:Color { darkText ? .black : .white }
}
private struct SelectionKey: EnvironmentKey {
    static let defaultValue = SelectionColor.graphite
}
extension EnvironmentValues {
    var selectionColor:SelectionColor {
        get { self[SelectionKey.self] }
        set { self[SelectionKey.self] = newValue }
    }
}

struct SelectionColorRow:View {
    @Binding var color:SelectionColor
    @State private var draft:String?
    @FocusState private var editing:Bool
    var body:some View {
        HStack(spacing:10) {
            Text("选中颜色")
            ColorPicker("选中颜色",selection:Binding(get:{ color.fill },set:{ picked in
                if let value = SelectionColor(color:picked) { draft = nil; color = value }
            }),supportsOpacity:false).labelsHidden().help("打开系统调色盘")
            TextField("#RRGGBB",text:Binding(get:{ draft ?? color.hex },set:{ text in
                draft = text
                if let value = SelectionColor(hex:text) { color = value }
            }))
            .font(.system(size:13,design:.monospaced)).frame(width:100)
            .focused($editing).accessibilityLabel("十六进制颜色")
            .onSubmit { if let draft, SelectionColor(hex:draft) != nil { self.draft = nil } }
            .onChange(of:editing) { _,active in if !active { draft = nil } }
            if let draft, SelectionColor(hex:draft) == nil {
                Text("请输入 6 位色号").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text("示例 Aa").font(.system(size:12,weight:.medium)).foregroundStyle(color.ink)
                .padding(.horizontal,13).frame(height:26).background(color.fill,in:Capsule())
                .overlay(Capsule().strokeBorder(.primary.opacity(0.12),lineWidth:0.5))
            Button { draft = nil; color = .graphite } label: {
                Image(systemName:"arrow.counterclockwise")
            }.buttonStyle(.plain).help("恢复石墨灰").accessibilityLabel("恢复石墨灰")
        }
    }
}

// The menu-bar app has no Edit menu to dispatch standard field shortcuts.
final class PreferencesWindow:NSWindow {
    override func performKeyEquivalent(with event:NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command,.option,.shift,.control]) == .command,
           let editor = firstResponder as? NSTextView {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "a": editor.selectAll(nil)
            case "c": editor.copy(nil)
            case "x": editor.cut(nil)
            case "v": editor.pasteAsPlainText(nil)
            default: return super.performKeyEquivalent(with:event)
            }
            return true
        }
        return super.performKeyEquivalent(with:event)
    }
}
