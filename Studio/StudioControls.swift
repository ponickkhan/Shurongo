import SwiftUI

struct ModelControls:View{
    @EnvironmentObject var hub:Hub
    let provider:String
    var session:Session?=nil
    var selection:Selection{session.map{hub.selection($0,provider)} ?? hub.settings.defaults[provider] ?? Selection()}
    var options:[Choice]{hub.catalogs[provider] ?? []}
    var current:Choice?{options.first{$0.id==selection.model}}
    func save(_ new:Selection){
        if let session{
            var values=session.saved.choices ?? [:];values[provider]=new;session.saved.choices=values
        }else{hub.settings.defaults[provider]=new}
        hub.sync()
    }
    var body:some View{
        HStack(spacing:9){
            Menu{
                if !options.contains(where:{$0.id.isEmpty}){Button("Default"){save(Selection())}}
                ForEach(options){m in Button{save(Selection(model:m.id))}label:{
                    if selection.model==m.id{Label(m.label,systemImage:"checkmark")}else{Text(m.label)}
                }}
                Divider()
                Button("Refresh models"){hub.catalogs[provider]=nil;hub.discover(provider)}
            }label:{
                Text(selection.model.isEmpty ? (provider=="Codex" ? "Codex default":"Claude default"):(current?.label ?? selection.model)).lineLimit(1).truncationMode(.middle)
            }.menuStyle(.borderlessButton).help("Model for the next turn · "+(current?.label ?? "Provider default"))
            Menu{
                Button("Automatic effort"){save(Selection(model:selection.model))}
                if current?.levels.isEmpty != false{
                    Divider()
                    Text("Choose a model with effort controls")
                    ForEach(options.filter{!$0.levels.isEmpty}){model in
                        Menu(model.label){
                            ForEach(model.levels,id:\.self){level in
                                Button(level.capitalized){save(Selection(model:model.id,effort:level))}
                            }
                        }
                    }
                }
                ForEach(current?.levels ?? [],id:\.self){value in Button{save(Selection(model:selection.model,effort:value))}label:{
                    if value==selection.effort{Label(value.capitalized,systemImage:"checkmark")}else{Text(value.capitalized)}
                }}
            }label:{Text(selection.effort.isEmpty ? "Auto effort":selection.effort.capitalized+" effort")}
            .menuStyle(.borderlessButton).fixedSize().help("Reasoning effort for the next turn")
        }.font(.callout).task(id:provider){if !testing{hub.discover(provider)}}
    }
}
struct ModeControl:View{
    @Binding var mode:ChatMode
    var body:some View{
        Menu{
            ForEach(ChatMode.allCases,id:\.self){m in
                Button{mode=m}label:{Label(m.rawValue+"  ·  "+m.detail,systemImage:mode==m ? "checkmark":m.icon)}
            }
        }label:{Label(mode.rawValue,systemImage:mode.icon)}.menuStyle(.borderlessButton).fixedSize().help(mode.detail)
    }
}
struct PermissionsPanel:View{
    @EnvironmentObject var hub:Hub
    @Environment(\.dismiss) var dismiss
    @State private var settings=Settings()
    var body:some View{
        VStack(alignment:.leading,spacing:13){
            HStack{Text("Project permissions").font(.title2.bold());Spacer();Text(hub.projectName).lineLimit(1).foregroundStyle(muted)}
            Text("Applies to managed chat for both providers. Ask mode only reads. Assist holds each edit for you.").foregroundStyle(muted).lineSpacing(2)
            ForEach(Capability.allCases,id:\.self){key in
                if key == .read || key == .test || key == .stage{rule()}
                HStack{
                    Text(key.rawValue);Spacer()
                    Picker(key.rawValue,selection:Binding(get:{settings.rules[key.rawValue] ?? key.standard},set:{settings.rules[key.rawValue]=$0})){
                        ForEach(Consent.allCases,id:\.self){a in Text(a.rawValue).tag(a)}
                    }.labelsHidden().pickerStyle(.segmented).frame(width:218)
                }
            }
            rule()
            Text("Commands run on a disposable copy without network access. Package downloads, host commands and production access are unavailable. Interactive terminals use their own permissions.").foregroundStyle(muted).font(.callout).lineSpacing(2)
            HStack{
                Tool("arrow.counterclockwise","Reset"){settings.rules=[:];settings.trusted=[]}
                Spacer();Tool("xmark","Cancel"){dismiss()}.keyboardShortcut(.cancelAction)
                Tool("checkmark","Save",primary:true){hub.settings=settings;hub.sync();dismiss()}.keyboardShortcut(.defaultAction).disabled(hub.blocked && (hub.chatting || hub.inBatch || hub.checking))
            }
        }.padding(23).frame(width:500).background(paper).foregroundStyle(ink).onAppear{settings=hub.settings}
    }
}
struct ProposedChanges:View{
    @EnvironmentObject var hub:Hub
    @ObservedObject var s:Session
    @State var all=false
    func handle(_ p:FileProposal,_ choice:Bool,_ index:Int?=nil){
        do{try hub.resolve(p,part:index,accept:choice)}catch{hub.error=error.localizedDescription}
    }
    var body:some View{
        if let p=s.proposal{
            VStack(spacing:0){
                HStack(spacing:8){
                    Menu{
                        ForEach(s.proposals){item in Button(item.path){s.selectProposal(item.id)}}
                    }label:{Text(p.path).lineLimit(1).truncationMode(.middle)}.menuStyle(.borderlessButton)
                    Text("\(s.proposals.count)").font(mono(11)).foregroundStyle(muted)
                    Spacer()
                    Button("Reject"){handle(p,false)}
                    Button(p.kind == .delete ? "Trash":"Accept"){handle(p,true)}.buttonStyle(.borderedProminent)
                    Menu{
                        Button("Accept all proposals…"){all=true}
                        Button("Reject all proposals"){for item in s.proposals{handle(item,false)}}
                    }label:{symbol("ellipsis.circle",15)}.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    Tool("xmark","Return to editor"){s.showProposal=false}
                }.padding(.horizontal,11).frame(height:48)
                rule()
                if s.live[p.path] != p.before{Text("File changed on disk. Reject and request a fresh edit.").foregroundStyle(gold).padding(8)}
                ScrollView{
                    LazyVStack(alignment:.leading,spacing:0){
                        let pieces=p.pieces
                        ForEach(pieces){piece in
                            if piece.differs{
                                HStack{
                                    Text(p.kind == .create ? "New file":p.kind == .delete ? "Deletion":"Suggested change").foregroundStyle(muted)
                                    Spacer()
                                    if p.kind == .edit{
                                        Button("Reject section"){handle(p,false,piece.index)}
                                        Button("Accept section"){handle(p,true,piece.index)}
                                    }
                                }.font(.callout).padding(9).background(subtle)
                                if !piece.old.isEmpty{block(piece.old,coral)}
                                if !piece.new.isEmpty{block(piece.new,teal)}
                            }else{block(piece.old,nil)}
                        }
                    }
                }
            }.background(paper).disabled(s.speaking)
            .alert("Accept \(s.proposals.count) file changes?",isPresented:$all){
                Button("Cancel",role:.cancel){}
                Button("Accept all"){
                    do{
                        for item in s.proposals{try hub.resolve(item,accept:true)}
                    }catch{hub.error=error.localizedDescription}
                }
            }message:{Text("This includes \(s.proposals.filter{$0.kind == .delete}.count) moves to Trash. Studio stops at any conflict and keeps remaining proposals.")}
        }
    }
    func block(_ value:String,_ tint:Color?)->some View{
        Text(verbatim:value.hasSuffix("\n") ? String(value.dropLast()):value).font(mono(12.5)).foregroundStyle(tint ?? ink).textSelection(.enabled).padding(10).frame(maxWidth:.infinity,alignment:.leading).background(tint?.opacity(0.10) ?? .clear)
    }
}
