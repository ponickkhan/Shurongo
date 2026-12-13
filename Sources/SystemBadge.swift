import SwiftUI

struct SystemBadge:View {
    let system:HostOS?
    var body:some View {
        Group {
            switch system {
            case nil: Image(systemName:"terminal")
            case .mac: Image(systemName:"apple.logo")
            case .windows:
                Grid(horizontalSpacing:2,verticalSpacing:2) {
                    ForEach(0..<2,id:\.self) { _ in
                        GridRow { Rectangle(); Rectangle() }
                    }
                }.frame(width:20,height:20)
            case .ubuntu:
                ZStack {
                    ForEach(0..<3,id:\.self) { i in
                        Group {
                            Circle().trim(from:0.038,to:0.295).stroke(lineWidth:3).frame(width:16,height:16)
                            Circle().frame(width:5,height:5).offset(x:10)
                        }.rotationEffect(.degrees(180+120*Double(i)))
                    }
                }
            case .debian:
                Path { p in
                    p.move(to:CGPoint(x:13,y:24))
                    p.addCurve(to:CGPoint(x:13,y:2),control1:CGPoint(x:1,y:21),control2:CGPoint(x:-2,y:2))
                    p.addCurve(to:CGPoint(x:14,y:17),control1:CGPoint(x:25,y:2),control2:CGPoint(x:24,y:17))
                    p.addCurve(to:CGPoint(x:15,y:9),control1:CGPoint(x:8,y:17),control2:CGPoint(x:8,y:9))
                }.stroke(style:StrokeStyle(lineWidth:2.2,lineCap:.round)).frame(width:24,height:24)
            case .amazon: Image(systemName:"cloud.fill")
            case .alpine,.rocky: Image(systemName:"mountain.2.fill")
            case .freebsd,.openbsd,.rhel,.centos,.fedora,.arch:
                Text(code).font(.system(size:14,weight:.bold,design:.rounded))
            case .linux:
                ZStack {
                    Capsule().frame(width:14,height:21)
                    Ellipse().fill(Ink.panel).frame(width:10,height:11).offset(y:4)
                    HStack(spacing:2) { Circle(); Circle() }.foregroundStyle(Ink.panel).frame(width:7,height:3).offset(y:-5)
                    Capsule().frame(width:22,height:3).offset(y:10)
                }
            }
        }.frame(width:26,height:26).accessibilityLabel(system?.rawValue ?? "SSH")
    }
    private var code:String {
        switch system {
        case .freebsd: return "FB"
        case .openbsd: return "OB"
        case .rhel: return "RH"
        case .centos: return "C"
        case .fedora: return "f"
        default: return "A"
        }
    }
}
