import SwiftUI

struct PlanPreview:View{
    let nodes:[Step]
    var depths:[Int]{
        var result=[Int]()
        for step in nodes{
            let prev=step.needs.compactMap{result.indices.contains($0) ? result[$0]:nil}
            result.append((prev.max() ?? -1)+1)
        }
        return result
    }
    var body:some View{
        let ranks=depths
        let last=max(1,ranks.max() ?? 1)
        let stages=(ranks.max() ?? 0)+1
        let height:CGFloat=max(48,CGFloat((0...last).map{d in ranks.filter{$0==d}.count}.max() ?? 1)*25)
        HStack(spacing:12){
            VStack(alignment:.leading,spacing:4){
                Text("Run order").font(.callout.weight(.semibold))
                Text("\(nodes.count) steps · \(stages) stages").foregroundStyle(muted).font(.caption)
            }.frame(width:110,alignment:.leading)
            Canvas{ctx,size in
                let points:[CGPoint]=nodes.indices.map{i in
                    let same=ranks.indices.filter{ranks[$0]==ranks[i]}
                    let y=(CGFloat(same.firstIndex(of:i) ?? 0)+0.5)*size.height/CGFloat(same.count)
                    let x=16+CGFloat(ranks[i])*(size.width-32)/CGFloat(last)
                    return CGPoint(x:x,y:y)
                }
                for i in nodes.indices{
                    let end=points[i]
                    for j in nodes[i].needs where points.indices.contains(j){
                        let a=points[j],b=CGPoint(x:end.x-13,y:end.y)
                        var path=Path()
                        path.move(to:CGPoint(x:a.x+11,y:a.y))
                        let mid=(a.x+b.x)/2
                        path.addCurve(to:b,control1:CGPoint(x:mid,y:a.y),control2:CGPoint(x:mid,y:b.y))
                        path.move(to:CGPoint(x:b.x-4,y:b.y-3));path.addLine(to:b)
                        path.addLine(to:CGPoint(x:b.x-4,y:b.y+3))
                        ctx.stroke(path,with:.color(blue.opacity(0.65)),style:StrokeStyle(lineWidth:1.25,lineCap:.round,lineJoin:.round))
                    }
                }
                for i in points.indices{
                    let center=points[i],color=nodes[i].edit ? gold:blue
                    let circle=Path(ellipseIn:CGRect(x:center.x-10,y:center.y-10,width:20,height:20))
                    ctx.fill(circle,with:.color(subtle));ctx.stroke(circle,with:.color(color.opacity(0.55)))
                    ctx.draw(Text(String(i+1)).font(mono(11)).foregroundColor(color),at:center)
                }
            }.frame(height:height).accessibilityLabel("Steps in execution order")
        }.padding(.horizontal,12).padding(.vertical,6).background(studioPanel,in:RoundedRectangle(cornerRadius:8))
    }
}

extension Flow{
    var example:String{
        switch self{
        case .parallel:return "Check coupon rounding and boundary cases.\nTrace the shipping fee rules.\nReview retry delays and suggest limits."
        case .loop:return "Cap coupons at the order subtotal and test the boundary.\nCap retry delays at one minute and test large attempts."
        case .swarm:return "A customer says their discount changed shipping costs. Trace the behavior and propose a safe fix with acceptance criteria."
        case .chat:return "Walk me through how Parcel calculates the total after a discount. Which tests cover it?"
        case .interactive:return "Explain how this project is organized."
        case .shell:return ""
        case .graph:return ""
        }
    }
}

extension Flow {
    var repositoryExample:String{
        switch self{
        case .parallel:return "Trace the main entry points.\nIdentify gaps in the tests.\nSummarize the public API."
        case .loop:return "Add a small regression test for an uncovered edge case."
        case .swarm:return "Review the public API for breaking changes and summarize test coverage."
        case .chat,.interactive:return "Explain the layout of this repository. Where should I start reading?"
        case .graph,.shell:return ""
        }
    }
}
