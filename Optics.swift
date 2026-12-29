import SwiftUI
import AppKit

enum PanelFinish: Int, CaseIterable {
    case liquid, clear, matte
    var title:String {
        switch self {
        case .liquid: return "液态"
        case .clear: return "清透"
        case .matte: return "磨砂"
        }
    }
    var native:Bool {
        if #available(macOS 26.0,*) { return self == .liquid }
        return false
    }
    // The window compositor handles refraction and blur. Adjusting view alpha
    // mixes in sharp detail for the clear finish without removing blur entirely.
    func effectAlpha(_ depth:Double) -> Double {
        guard self == .clear else { return 1 }
        return 0.70 + 0.22 * depth
    }
    func coverage(_ depth:Double) -> Double {
        switch self {
        case .liquid: return native ? 0 : 0.11 + 0.23 * depth
        case .clear: return 0.07 + 0.12 * depth
        case .matte: return 0.21 + 0.26 * depth
        }
    }
}
private struct FinishKey: EnvironmentKey {
    static let defaultValue = PanelFinish.liquid
}
extension EnvironmentValues {
    var panelFinish:PanelFinish {
        get { self[FinishKey.self] }
        set { self[FinishKey.self] = newValue }
    }
}
struct Optics: DynamicProperty {
    @AppStorage("glassDepth") var depth = 0.54
    @AppStorage("glassRim") var rim = 0.65
    @AppStorage("motion") var motion = 1.0
    @Environment(\.selectionColor) var tint
    @Environment(\.panelFinish) var finish
    @Environment(\.accessibilityReduceMotion) var reduced
    @Environment(\.accessibilityReduceTransparency) var solid
    @Environment(\.colorScheme) var scheme
    var dark:Bool { scheme == .dark }
    var animated:Bool { !reduced && motion > 0.01 }
    var duration:Double { motion < 1 ? 0.29 + 0.38 * (1-motion) : 0.29 / motion }
    var spring:Animation? { animated ? .smooth(duration:duration) : nil }
    var ink:Color { Color(white:dark ? 0.97 : 0.098) }
    var labelInk:Color { finish.native && !solid ? .white : detail }
    var detail:Color { Color(white:dark ? 0.88 : 0.212) }
    var base:Color { Color(white:dark ? 0.094 : 0.914) }
    var rest:Color {
        let clearLens = finish.native && !solid
        if !dark { return Color(white:0.987).opacity(clearLens ? 0.34 : 0.49) }
        // The clear lens is brighter than the tinted night materials.
        // Separate tile silhouettes by fill, keeping the perimeter unlined.
        return clearLens ? Color(white:0.065).opacity(0.42) : Color(white:0.275).opacity(0.54)
    }
    // The same opaque plate for cards, filter tabs and previews in both appearances.
    var selected:Color { tint.fill }
    var activeInk:Color { tint.ink }
    var activeDetail:Color { tint.ink.opacity(0.93) }
    static let tileRadius:CGFloat = 14
}

// Keep this view independent of the animated SwiftUI content. Filtering, clipping
// or flattening a native backdrop together with its contents can suppress lensing.
struct WindowMaterial: NSViewRepresentable {
    let finish:PanelFinish
    let radius:CGFloat
    let depth:Double
    var sample = false
    func makeNSView(context:Context) -> NSView {
        if #available(macOS 26.0,*), finish == .liquid {
            let glass = NSGlassEffectView()
            glass.style = .clear
            glass.cornerRadius = radius
            glass.contentView = NSView()
            return glass
        }
        let view = NSVisualEffectView()
        view.blendingMode = sample ? .withinWindow : .behindWindow
        view.material = finish == .matte ? .popover : .hudWindow
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = radius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        return view
    }
    func updateNSView(_ view:NSView, context:Context) {
        if view is NSVisualEffectView {
            view.alphaValue = finish.effectAlpha(depth)
        }
    }
}

private struct Rim: View {
    let radius:CGFloat
    let strength:Double
    private var fx = Optics()
    var body:some View {
        RoundedRectangle(cornerRadius:radius,style:.continuous)
            .strokeBorder(LinearGradient(colors:[.white,.white.opacity(0.27),.white.opacity(0.52)],
                                         startPoint:.top,endPoint:.bottom),lineWidth:0.8)
            .opacity(strength * fx.rim)
    }
}

struct GlassPane: View {
    var radius:CGFloat = 23
    var sample = false
    private var fx = Optics()
    var body:some View {
        let shape = RoundedRectangle(cornerRadius:radius,style:.continuous)
        ZStack {
            if fx.solid {
                shape.fill(fx.base)
            } else {
                WindowMaterial(finish:fx.finish,radius:radius,depth:fx.depth,sample:sample)
                    .id(fx.finish)
                // Native clear glass is the entire backdrop, edge to edge.
                if !fx.finish.native {
                    shape.fill(fx.base.opacity(fx.finish.coverage(fx.depth)))
                }
            }
            shape.strokeBorder(.black.opacity(0.16),lineWidth:0.5)
            Rim(radius:radius,strength:fx.finish == .liquid ? 0.97 : 0.55)
        }.allowsHitTesting(false)
    }
}

struct GlassRest: View {
    var radius:CGFloat = Optics.tileRadius
    var hovered = false
    private var fx = Optics()
    var body:some View {
        let shape = RoundedRectangle(cornerRadius:radius,style:.continuous)
        shape.fill(fx.rest)
            .overlay { if hovered { shape.fill(Color.primary.opacity(0.06)) } }
            .allowsHitTesting(false)
    }
}

struct SelectionPlate:View {
    @AppStorage("beamAngle") private var beamAngle = 315.0
    @AppStorage("beamPower") private var beamPower = 0.42
    var radius:CGFloat = Optics.tileRadius
    private var fx = Optics()
    var body:some View {
        let shape = RoundedRectangle(cornerRadius:radius,style:.continuous)
        shape.fill(fx.selected)
            .background {
                if beamPower > 0 {
                    EdgeBeam(radius:radius,degrees:beamAngle,power:beamPower)
                }
            }
            .shadow(color:.black.opacity(0.15),radius:2,y:1)
            .allowsHitTesting(false)
    }
}

// The same background behind all three samples makes fine lines, color and
// the bend at the perimeter comparable without touching the user's clipboard.
private struct SampleScene:View {
    var body:some View {
        Canvas { context,size in
            let w = size.width, h = size.height
            let box = CGRect(origin:.zero,size:size)
            context.fill(Path(box),with:.linearGradient(Gradient(colors:[
                Color(red:0.16,green:0.29,blue:0.39),Color(red:0.37,green:0.59,blue:0.66)]),
                startPoint:.zero,endPoint:CGPoint(x:w,y:h)))
            var path = Path()
            path.move(to:CGPoint(x:0,y:0.84*h))
            path.addCurve(to:CGPoint(x:w,y:0.18*h),
                          control1:CGPoint(x:w*0.49,y:0.68*h),
                          control2:CGPoint(x:w*0.51,y:0.03*h))
            var land = path
            land.addLine(to:CGPoint(x:w,y:h))
            land.addLine(to:CGPoint(x:0,y:h))
            land.closeSubpath()
            context.fill(land,with:.linearGradient(Gradient(colors:[
                Color(red:0.93,green:0.86,blue:0.75),Color(red:0.72,green:0.61,blue:0.51)]),
                startPoint:CGPoint(x:0,y:h/2),endPoint:CGPoint(x:w,y:h)))
            for i in 1...3 {
                let line = path.applying(CGAffineTransform(translationX:0,y:-CGFloat(i)*5))
                context.stroke(line,with:.color(.white.opacity(0.78)),lineWidth:1)
            }
        }
    }
}
private struct FinishSample:View {
    let selected:Bool
    private var fx = Optics()
    var body:some View {
        VStack(spacing:8) {
            ZStack {
                SampleScene()
                VStack(spacing:5) {
                    HStack(spacing:4) {
                        Image(systemName:"magnifyingglass").font(.system(size:8,weight:.medium))
                        Capsule().frame(width:27,height:2.5)
                        Spacer()
                    }.foregroundStyle(fx.detail).padding(.horizontal,6).frame(height:13)
                    ForEach(0..<2,id:\.self) { n in
                        HStack(spacing:6) {
                            Image(systemName:n == 0 ? "text.alignleft" : "link").font(.system(size:9,weight:.semibold))
                            Capsule().frame(width:n == 0 ? 41 : 29,height:3).opacity(0.66)
                            Spacer(minLength:0)
                        }.foregroundStyle(n == 0 ? fx.activeInk : fx.ink).padding(.horizontal,7).frame(height:19)
                            .background {
                                if n == 0 { SelectionPlate(radius:7) }
                                else { GlassRest(radius:7) }
                            }
                    }
                }.padding(6).frame(width:103)
                    .background { GlassPane(radius:13,sample:true) }
            }.frame(maxWidth:.infinity).frame(height:99)
                .clipShape(RoundedRectangle(cornerRadius:14,style:.continuous))
                .overlay {
                    RoundedRectangle(cornerRadius:14,style:.continuous)
                        .strokeBorder(Color.primary.opacity(selected ? 0.82 : 0.08),lineWidth:selected ? 1.7 : 0.5)
                }
            HStack(spacing:5) {
                Text(fx.finish.title).font(.system(size:12.5,weight:selected ? .semibold : .regular))
                if selected { Image(systemName:"checkmark").font(.system(size:10,weight:.bold)) }
            }.foregroundStyle(selected ? Color.primary : Color.secondary)
        }.contentShape(Rectangle())
    }
}
struct AppearanceView: View {
    @Binding var theme:Int
    @Binding var surface:PanelFinish
    @Binding var selection:SelectionColor
    private var fx = Optics()
    var body:some View {
        VStack(spacing:10) {
            HStack {
                Text("显示模式")
                Picker("显示模式",selection:$theme) {
                    Text("跟随系统").tag(0)
                    Label("白天",systemImage:"sun.max.fill").tag(1)
                    Label("夜晚",systemImage:"moon.stars.fill").tag(2)
                }.labelsHidden().pickerStyle(.segmented).frame(maxWidth:.infinity)
            }
            HStack(spacing:12) {
                ForEach(PanelFinish.allCases,id:\.self) { finish in
                    Button { surface = finish } label:{
                        FinishSample(selected:surface == finish).environment(\.panelFinish,finish)
                    }.buttonStyle(.plain).accessibilityLabel(finish.title)
                        .accessibilityAddTraits(surface == finish ? .isSelected : [])
                }
            }.animation(fx.spring,value:surface)
            Divider()
            SelectionColorRow(color:$selection)
            BeamControls()
            row("外框高光",fx.$rim)
            if surface.native && !fx.solid {
                HStack {
                    Text("玻璃浓度")
                    Spacer()
                    Label("系统原生",systemImage:"macwindow").foregroundStyle(.secondary)
                }
            } else {
                row("玻璃浓度",fx.$depth,disabled:fx.solid)
            }
            HStack {
                Text("动画速度")
                Slider(value:fx.$motion,in:0...1.8,step:0.1).accessibilityLabel("动画速度")
                Text(fx.motion < 0.01 ? "关闭" : String(format:"%.1f×",fx.motion)).monospacedDigit().frame(width:52,alignment:.trailing)
            }.disabled(fx.reduced)
            HStack {
                Text(hint).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("恢复默认") { theme = 0; fx.rim = 0.65; fx.motion = 1; fx.depth = 0.54; surface = .liquid; selection = .graphite; prefs.set(315.0,forKey:"beamAngle"); prefs.set(0.42,forKey:"beamPower") }
            }
        }
    }
    var hint:String {
        if fx.solid { return "系统已开启「降低透明度」，背景保持不透明。" }
        if fx.reduced { return "系统已开启「减弱动态效果」。" }
        switch surface {
        case .liquid:
            if #available(macOS 26.0,*) { return "整块玻璃使用系统透明度，边缘保留折射。" }
            return "此系统使用半透明模糊，原生折射需要 macOS 26 或更新版本。"
        case .clear: return "清透保留更多背景细节，调高浓度可减少干扰。"
        case .matte: return "磨砂柔化背景中的文字和线条，保留色彩。"
        }
    }
    func row(_ name:String,_ binding:Binding<Double>,disabled:Bool = false) -> some View {
        HStack {
            Text(name)
            Slider(value:binding,in:0...1).accessibilityLabel(name)
            Text(disabled ? "不透明" : "\(Int((binding.wrappedValue*100).rounded()))%").monospacedDigit().frame(width:52,alignment:.trailing)
        }.disabled(disabled)
    }
}

// Preserve the system lens and keep contrast local to unbacked glyphs.
private struct GlassLabel:ViewModifier {
    let enabled:Bool
    private var fx = Optics()
    func body(content:Content) -> some View {
        let clearGlass = enabled && fx.finish.native && !fx.solid
        content.shadow(color:.black.opacity(clearGlass ? 0.65 : 0),radius:1.45,y:0.45)
    }
}
extension View {
    func glassLabel(enabled:Bool = true) -> some View { modifier(GlassLabel(enabled:enabled)) }
}
