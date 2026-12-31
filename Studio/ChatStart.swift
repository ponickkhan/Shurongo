import SwiftUI

// The three sheets echo the worktree stack, drawn at the current display scale.
struct ChatMark:View{
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @State private var unfolded=false
    @State private var hovered=false
    var spread:CGFloat{reduceMotion ? 1 : hovered ? 1.26 : unfolded ? 1:0.5}
    func sheet(_ back:Bool)->some View{
        RoundedRectangle(cornerRadius:10,style:.continuous)
            .fill(LinearGradient(colors:back ? [studioHighlight,side]:[studioHighlight,studioPanel],startPoint:.topLeading,endPoint:.bottomTrailing))
            .overlay(RoundedRectangle(cornerRadius:10,style:.continuous).strokeBorder(LinearGradient(colors:[ink.opacity(back ? 0.23:0.42),ink.opacity(0.07)],startPoint:.top,endPoint:.bottom)))
            .shadow(color:.black.opacity(StudioPalette.current.light ? 0.10:0.28),radius:4,y:3)
    }
    var body:some View{
        ZStack{
            ForEach([-1,1],id:\.self){n in
                sheet(true).frame(width:43,height:48)
                    .rotationEffect(.degrees(Double(n)*16*spread))
                    .offset(x:CGFloat(n)*16*spread,y:3)
            }
            sheet(false).frame(width:46,height:53)
                .overlay{
                    Canvas{context,_ in
                        for (y,width) in [(11,15),(17,26),(23,21)]{
                            let rect=CGRect(x:10,y:y,width:width,height:2)
                            context.fill(Path(roundedRect:rect,cornerRadius:1),with:.color(ink.opacity(0.23)))
                        }
                    }
                    symbol("chevron.left.forwardslash.chevron.right",16,.semibold).foregroundStyle(blue).offset(y:11)
                }.offset(y: -3*spread)
        }.frame(width:100,height:74).accessibilityHidden(true)
        .onHover{hovered=$0}.onAppear{unfolded=true}
        .animation(reduceMotion ? nil:.spring(response:0.43,dampingFraction:0.8),value:spread)
    }
}
struct StartAction:View {
    var icon,title:String
    let act:()->Void
    @State private var hovered=false
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    var body:some View{
        Button(action:act){
            HStack(spacing:11){
                symbol(icon,14,.medium).foregroundStyle(hovered ? blue:muted).frame(width:18)
                Text(verbatim:title).font(.system(size:13,weight:.medium)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength:2)
                symbol("arrow.down.left",11,.medium).foregroundStyle(hovered ? ink:muted.opacity(0.64)).offset(x:hovered ? -2:0,y:hovered ? 1:0)
            }.padding(.horizontal,12).frame(height:40).contentShape(Rectangle())
            .background(hovered ? ink.opacity(0.065):Color.clear,in:RoundedRectangle(cornerRadius:9))
        }.buttonStyle(.plain).onHover{hovered=$0}.animation(reduceMotion ? nil:.easeOut(duration:0.14),value:hovered)
    }
}
struct ChatStart:View{
    @EnvironmentObject var hub:Hub
    @ObservedObject var s:Session
    var blocked:Bool
    let choose:(String)->Void
    let account:()->Void
    var title:String{
        if s.interactive{return s.client+" terminal"}
        if s.saved.info.title=="Workspace"{return "Explore "+hub.projectName}
        return s.saved.info.title
    }
    var body:some View{
        GeometryReader{bounds in
            ScrollView{
                VStack(spacing:0){
                    Spacer(minLength:12)
                    ChatMark()
                    Text(verbatim:title).font(.system(size:20,weight:.semibold)).tracking(-0.45)
                        .lineLimit(2).truncationMode(.middle).multilineTextAlignment(.center).padding(.top,13)
                    HStack(spacing:6){
                        Text(verbatim:s.currentBranch).font(mono(11.5)).lineLimit(1).truncationMode(.middle)
                    }.foregroundStyle(muted).help(s.currentBranch).padding(.top,6)
                    if let brief=s.saved.brief{
                        Text(verbatim:brief).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal:false,vertical:true).padding(.top,20)
                    }
                    if !s.interactive{
                        if [.login,.missing,.unsafe,.retry].contains(hub.status(s.provider)){
                            Button{account()}label:{Label(hub.status(s.provider) == .login ? "Sign in to "+s.provider:"Set up "+s.provider,systemImage:"person.crop.circle")}
                                .controlSize(.large).padding(.top,24)
                            Text("Your draft stays here while you connect.").foregroundStyle(muted).font(.callout).padding(.top,10)
                        }else{
                            VStack(spacing:1){
                                if s.live[s.file] != nil{
                                    StartAction(icon:"doc.text",title:"Explain "+s.file.leaf){choose("Explain what "+s.file+" does and where it is used.")}
                                }
                                if s.changed.isEmpty{
                                    StartAction(icon:"point.3.connected.trianglepath.dotted",title:"Map the repository"){choose("Show me the entry points and how the main modules fit together.")}
                                }else{
                                    StartAction(icon:"arrow.left.arrow.right",title:"Review my changes"){choose("Review the changes in this task for bugs and regressions.")}
                                }
                                StartAction(icon:"testtube.2",title:"Find gaps in the tests"){choose("Which edge cases are missing tests? Suggest one small test to add.")}
                            }.disabled(blocked || !s.question.isEmpty).padding(.top,22).frame(maxWidth:286)
                        }
                    }
                    Spacer(minLength:22)
                }.padding(.horizontal,20).frame(maxWidth:.infinity,minHeight:bounds.size.height)
            }
        }
    }
}
