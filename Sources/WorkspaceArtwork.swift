import SwiftUI

// Draw the rail and directory marks from the same 24pt masters. Keep the
// identifying detail on its own layer so increased contrast can lift it.
struct WorkspaceMark: View {
    let name:String
    let selected:Bool
    let size:CGFloat
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var drawing:(Path,Path)? {
        var outline = Path(), detail = Path()
        func line(_ points:[CGPoint]) -> Path { Path { $0.addLines(points) } }
        func box(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ radius:CGFloat) -> Path {
            Path(roundedRect:CGRect(x:x,y:y,width:w,height:h),cornerRadius:radius)
        }
        func oval(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat) -> Path {
            Path(ellipseIn:CGRect(x:x,y:y,width:w,height:h))
        }
        func point(_ x:CGFloat,_ y:CGFloat) -> CGPoint { CGPoint(x:x,y:y) }
        switch name {
        case "arrow.left.arrow.right":
            outline.addPath(oval(2,4,5,5))
            detail.addPath(oval(17,15,5,5))
            outline.move(to:point(7,6.5))
            outline.addLine(to:point(16.5,6.5))
            outline.addCurve(to:point(16.5,12),control1:point(20.4,6.5),control2:point(20.4,12))
            outline.addLine(to:point(7.5,12))
            outline.addCurve(to:point(7.5,17.5),control1:point(3.6,12),control2:point(3.6,17.5))
            outline.addLine(to:point(17,17.5))
        case "terminal":
            outline = box(2,4,20,16,3.5)
            detail = line([point(6,9),point(9,12),point(6,15)])
            detail.addPath(line([point(12,15),point(17,15)]))
        case "folder":
            outline.move(to:point(2,10))
            outline.addLine(to:point(2,6))
            outline.addQuadCurve(to:point(4,4),control:point(2,4))
            for end in [point(9,4),point(12,7),point(19,7)] { outline.addLine(to:end) }
            outline.addQuadCurve(to:point(22,10),control:point(22,7))
            detail = box(2,10,20,10,2.5)
        case "rectangle.stack","square.stack.3d.up":
            outline = line([point(2,8),point(12,3),point(22,8),point(12,13)])
            outline.closeSubpath()
            detail = line([point(2,12),point(12,17),point(22,12)])
            detail.addPath(line([point(2,16),point(12,21),point(22,16)]))
        case "rectangle.connected.to.line.below","server.rack":
            for y:CGFloat in [4,14] {
                outline.addPath(box(2,y,20,6,2))
                detail.addPath(line([point(6,y+3),point(8,y+3)]))
                detail.addPath(line([point(17,y+3),point(17.5,y+3)]))
            }
        case "cylinder.split.1x2":
            outline = oval(4,3,16,6)
            outline.move(to:point(4,6))
            outline.addLine(to:point(4,18))
            outline.addCurve(to:point(20,18),control1:point(4,22),control2:point(20,22))
            outline.addLine(to:point(20,6))
            detail.move(to:point(4,12))
            detail.addCurve(to:point(20,12),control1:point(4,16),control2:point(20,16))
        case "network":
            outline = line([point(10.5,7),point(6,15)])
            outline.addPath(line([point(13.5,7),point(18,15)]))
            outline.addPath(line([point(8,18),point(16,18)]))
            detail = oval(9,2,6,6)
            detail.addPath(oval(2,15,6,6))
            detail.addPath(oval(16,15,6,6))
        case "globe":
            outline = oval(2,2,20,20)
            detail = oval(7.5,2,9,20)
            detail.addPath(line([point(2,12),point(22,12)]))
        case "list.bullet.rectangle":
            outline = box(3,3,18,18,3)
            for y:CGFloat in [8,12,16] {
                detail.addPath(line([point(7,y),point(7.2,y)]))
                detail.addPath(line([point(10.5,y),point(17,y)]))
            }
        case "waveform.path.ecg":
            outline = box(2,4,20,16,3.5)
            detail = line([point(5,12),point(8,12),point(10,8),point(13,16),point(15,12),point(19,12)])
        case "square.and.arrow.up":
            outline.move(to:point(7,10))
            outline.addLine(to:point(5,10))
            outline.addQuadCurve(to:point(3,12),control:point(3,10))
            outline.addLine(to:point(3,18))
            outline.addQuadCurve(to:point(6,21),control:point(3,21))
            outline.addLine(to:point(18,21))
            outline.addQuadCurve(to:point(21,18),control:point(21,21))
            outline.addLine(to:point(21,12))
            outline.addQuadCurve(to:point(19,10),control:point(21,10))
            outline.addLine(to:point(17,10))
            detail = line([point(8,6),point(12,2),point(16,6)])
            detail.addPath(line([point(12,2),point(12,15)]))
        case "person.crop.circle":
            outline = oval(2,2,20,20)
            detail = oval(9,6,6,6)
            detail.move(to:point(5.5,19))
            detail.addCurve(to:point(18.5,19),control1:point(6,13),control2:point(18,13))
        case "rectangle.grid.2x2":
            outline = box(3,3,7,7,2)
            outline.addPath(box(14,14,7,7,2))
            detail = box(3,14,7,7,2)
            detail.addPath(box(14,3,7,7,2))
        case "cpu":
            outline = box(5,5,14,14,3)
            detail = box(9,9,6,6,1)
            for n:CGFloat in [9,15] {
                outline.addPath(line([point(n,2),point(n,5)]))
                outline.addPath(line([point(n,19),point(n,22)]))
                outline.addPath(line([point(2,n),point(5,n)]))
                outline.addPath(line([point(19,n),point(22,n)]))
            }
        case "checkmark.shield":
            outline = line([point(3,5.5),point(12,2),point(21,5.5)])
            outline.addCurve(to:point(12,22),control1:point(21,15),control2:point(20,17))
            outline.addCurve(to:point(3,5.5),control1:point(4,17),control2:point(3,15))
            detail = line([point(8,12),point(11,15),point(16,9)])
        case "key":
            // One silhouette so the bow and blade remain joined at 18–20 pt.
            outline.move(to:point(12.35,9.5))
            outline.addCurve(to:point(1.5,12),control1:point(9.65,4.1),control2:point(1.5,6))
            outline.addCurve(to:point(12.35,14.5),control1:point(1.5,18),control2:point(9.65,19.9))
            for end in [point(14.5,14.5),point(16.25,12.75),point(18,14.5),
                        point(20,14.5),point(22.5,12),point(20,9.5)] {
                outline.addLine(to:end)
            }
            outline.closeSubpath()
            detail = line([point(5.75,12),point(6.2,12)])
        default: return nil
        }
        return (outline,detail)
    }

    var body:some View {
        let tint = selected ? Ink.mint : Ink.symbol
        let stroke = StrokeStyle(lineWidth:contrast == .increased ? 2.3 : 1.8,lineCap:.round,lineJoin:.round)
        Group {
            if let (body,detail) = drawing {
                ZStack {
                    body.stroke(tint,style:stroke)
                    detail.stroke(selected ? Ink.mint : Ink.quiet,style:stroke)
                }.frame(width:24,height:24).scaleEffect(size/24)
            } else {
                Image(systemName:name).symbolRenderingMode(.hierarchical)
                    .font(.system(size:size*0.78,weight:.regular)).foregroundStyle(tint)
            }
        }.frame(width:size,height:size)
            .animation(reduceMotion ? nil : .easeOut(duration:0.16),value:selected)
            .accessibilityHidden(true)
    }
}
