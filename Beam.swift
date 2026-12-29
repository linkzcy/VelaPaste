import SwiftUI

// Bearing of the source, clockwise from the top. Mapping to the unit
// rectangle keeps 45° on a corner for both wide rows and compact tiles.
struct EdgeBeam: View {
    let radius:CGFloat
    let degrees:Double
    let power:Double
    static func point(_ degrees:Double) -> UnitPoint {
        let a = degrees * .pi/180
        let x = sin(a),y = -cos(a)
        let f = 0.46/max(abs(x),abs(y))
        return UnitPoint(x:0.5+x*f,y:0.5+y*f)
    }
    var body:some View {
        // Draw into a generously inset canvas. Blurring a SwiftUI stroke
        // directly can clip the penumbra to its rectangular drawing bounds.
        Canvas { context,size in
            let rect = CGRect(origin:.zero,size:size).insetBy(dx:14,dy:14)
            guard rect.width > 0,rect.height > 0 else { return }
            let p = Self.point(degrees)
            let point = CGPoint(x:rect.minX+rect.width*p.x,y:rect.minY+rect.height*p.y)
            let length = min(rect.width*0.56,rect.height*1.75)
            let path = RoundedRectangle(cornerRadius:radius,style:.continuous).path(in:rect)
            let reach = min(11,rect.height*0.29)
            // Only a diffuse halo sits behind the opaque tile. No bright outline.
            for i in (1...18).reversed() {
                let t = CGFloat(i)/18
                let color = Color.white.opacity((1-t)*(1-t)*0.15)
                let wash = Gradient(colors:[color,color.opacity(0.48),.clear])
                context.stroke(path,with:.radialGradient(wash,center:point,startRadius:0,endRadius:length),lineWidth:2*reach*t)
            }
        }.padding(-14).opacity(power).allowsHitTesting(false)

    }
}
struct BeamControls:View {
    @Environment(\.colorScheme) private var scheme
    @AppStorage("beamAngle") var angle = 315.0
    @AppStorage("beamPower") var intensity = 0.42
    var body:some View {
        HStack(spacing:12) {
            VStack(spacing:8) {
                HStack {
                    Text("光源方向")
                    Slider(value:Binding(get:{angle},set:{ angle = $0.rounded() }),in:0...360).accessibilityLabel("光源方向")
                    Image(systemName:"arrow.up").rotationEffect(.degrees(angle)).font(.caption.weight(.semibold))
                    Text("\(Int(angle))°").monospacedDigit().frame(width:38,alignment:.trailing)
                }
                HStack {
                    Text("光照强度")
                    Slider(value:Binding(get:{intensity},set:{ intensity = ($0*100).rounded()/100 }),in:0...1).accessibilityLabel("光照强度")
                    Text(intensity == 0 ? "关闭" : "\(Int((intensity*100).rounded()))%").monospacedDigit().frame(width:54,alignment:.trailing)
                }
            }
            ZStack {
                RoundedRectangle(cornerRadius:12).fill(Color(white:scheme == .dark ? 0.24 : 0.855))
                SelectionPlate(radius:9).padding(.horizontal,12).padding(.vertical,14)
                Text("已选中").font(.callout.weight(.medium)).foregroundStyle(ink)
            }.frame(width:106,height:58)
        }
    }
    @Environment(\.selectionColor) private var tint
    private var ink:Color { tint.ink }
}
