import SwiftUI

struct Batch:View{
    @EnvironmentObject var hub:Hub
    @State var client=agentNames.first(where:{program($0) != nil}) ?? "Codex"
    @State var mode=Flow.chat
    @State var ask=false
    @State var allowParallelEdits=false
    @State var chatMode=ChatMode.agent
    @State var text=""
    @State var count=3
    @State var nodes=[Step(prompt:""),Step(prompt:""),Step(prompt:"",needs:[0,1]),Step(prompt:"",needs:[2]),Step(prompt:"",needs:[3])]
    @State var attachments=[Attachment]()
    @State var warning=""
    @State var hover:Flow?
    @FocusState var writing:Bool
    var target:String{mode == .shell ? "Terminal":client}
    var steps:[Step]{
        if mode == .graph{return Array(nodes.prefix(count))}
        let prompt=text.trimmingCharacters(in:.whitespacesAndNewlines)
        if mode == .swarm{return Step.swarm(prompt)}
        if mode == .parallel || mode == .loop{return prompt.split(separator:"\n").map{Step(prompt:String($0).trimmingCharacters(in:.whitespaces),edit:mode == .loop || (mode == .parallel && allowParallelEdits))}}
        return [Step(prompt:prompt)]
    }
    var valid:Bool{
        if mode != .graph && text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{return false}
        if mode == .swarm && text.utf8.count>4000{return false}
        return Step.valid(steps) && (mode != .parallel || steps.count>1) && (mode != .graph || steps.contains{!$0.needs.isEmpty})
            && hub.connected(target) && !hub.checking && !hub.chatting && (mode.allowsFiles || attachments.isEmpty)
    }
    var action:String{
        switch mode{
        case .shell:return "Open terminal"
        case .interactive:return "Start "+client
        case .loop:return "Start loop"
        case .swarm:return "Start swarm"
        case .parallel:return "Start tasks"
        case .graph:return steps.contains(where:{$0.edit}) ? "Review file access…":"Run graph"
        case .chat:return "Start chat"
        }
    }
    var summary:String{
        if mode == .chat{return chatMode.rawValue+" · "+chatMode.detail}
        if mode == .loop{return "Up to \(steps.count*2) calls may edit files and run generated Python tests in isolated Docker containers. Each failed test gets one retry."}
        if mode == .interactive{return "Continue in the provider terminal with its own permissions."}
        let editable=steps.filter{$0.edit}.count
        return "\(steps.count) requests · \(editable) allowed to edit. "+(mode == .graph || mode == .swarm ? "Earlier replies go to the selected dependent steps.":"")
    }
    var rail:some View{
        VStack(alignment:.leading,spacing:5){
            Text("WORKFLOW").font(.system(size:10,weight:.semibold)).tracking(1.1).foregroundStyle(muted).padding(.horizontal,10).padding(.bottom,7)
            ForEach(Flow.allCases){flow in
                if flow == .interactive{rule().padding(.vertical,9)}
                Button{mode=flow}label:{
                    HStack(spacing:10){
                        symbol(flow.icon,15).frame(width:20).foregroundStyle(mode==flow ? blue:muted)
                        Text(flow == .interactive ? "AI terminal":flow == .shell ? "Local shell":flow.rawValue).lineLimit(1).fontWeight(mode==flow ? .semibold:.regular);Spacer()
                    }.frame(height:35).padding(.horizontal,10)
                    .background(mode==flow ? subtle:hover==flow ? edge:.clear,in:RoundedRectangle(cornerRadius:7))
                    .overlay(alignment:.leading){if mode==flow{Capsule().fill(blue).frame(width:2,height:16)}}
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).onHover{if $0{hover=flow}else if hover==flow{hover=nil}}
                .accessibilityAddTraits(mode==flow ? .isSelected:[])
            }
            Spacer()
            if hub.project==nil{Button{hub.dispatch(practiceTasks,client:"Practice",automatic:true)}label:{
                Label("Offline practice",systemImage:"play.circle").font(.callout.weight(.medium))
            }.buttonStyle(.plain).foregroundStyle(blue).disabled(hub.checking || hub.chatting)
            Text("5 scripted tasks with Docker tests. No AI.").font(.caption).lineSpacing(2).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)}
        }.padding(16).frame(width:178).background(side)
    }
    var providers:some View{
        HStack(spacing:21){
            ForEach(agentNames,id:\.self){name in
                Button{client=name}label:{
                    HStack(spacing:7){
                        ClientMark(kind:name,size:18)
                        Text(name).font(.system(size:13,weight:.semibold))
                    }.frame(height:42).opacity(client==name ? 1:0.62)
                     .overlay(alignment:.bottom){if client==name{Capsule().fill(ink).frame(height:2)}}.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(client==name ? .isSelected:[])
            }
            Spacer()
            AccountControl(name:client).id(client)
        }.overlay(alignment:.bottom){rule()}
    }
    var graph:some View{
        VStack(alignment:.leading,spacing:8){
            HStack{
                Text("Steps").font(.headline)
                Stepper("\(count)",value:$count,in:2...5).fixedSize().padding(.leading,5)
                Spacer()
                Tool("wand.and.stars","Plan from a goal…"){goToPlan(nil)}.buttonStyle(.plain).foregroundStyle(blue)
                Tool("text.badge.plus","Use example"){count=3;nodes[0]=Step(prompt:"Trace the main public API.");nodes[1]=Step(prompt:"Find gaps in the test suite.");nodes[2]=Step(prompt:"Combine both findings into acceptance criteria.",needs:[0,1])}.buttonStyle(.plain).foregroundStyle(blue).disabled(nodes.contains{!$0.prompt.isEmpty})
            }
            ScrollView{
                VStack(alignment:.leading,spacing:3){
                    ForEach(0..<count,id:\.self){i in
                        HStack(alignment:.top,spacing:10){
                            Text("\(i+1)").font(mono(12)).foregroundStyle(blue).frame(width:22,height:22).background(subtle,in:Circle())
                            VStack(alignment:.leading,spacing:3){
                                TextField("Describe step \(i+1)",text:$nodes[i].prompt,axis:.vertical).textFieldStyle(.plain).lineLimit(1...3).padding(.vertical,1)
                                HStack(spacing:6){
                                    Text(i==0 ? "Runs first":"After").foregroundStyle(muted)
                                    ForEach(0..<i,id:\.self){j in
                                        let on=nodes[i].needs.contains(j)
                                        Button{if on{nodes[i].needs.removeAll{$0==j}}else{nodes[i].needs.append(j)}}label:{
                                            Text("\(j+1)").font(mono(11)).frame(width:23,height:21).foregroundStyle(on ? paper:muted).background(on ? blue:subtle,in:RoundedRectangle(cornerRadius:5))
                                        }.buttonStyle(.plain).help("Wait for step \(j+1)").accessibilityAddTraits(on ? .isSelected:[])
                                    }
                                    Spacer()
                                    Toggle("Allow edits",isOn:$nodes[i].edit).toggleStyle(.checkbox)
                                }.font(.callout)
                            }
                        }.padding(.vertical,2)
                        rule()
                    }
                }
            }.frame(height:attachments.isEmpty ? 187:163)
            PlanPreview(nodes:steps).frame(maxHeight:86)
        }
    }
    var prompt:some View{
        let many=mode == .parallel || mode == .loop
        return VStack(alignment:.leading,spacing:9){
            HStack{
                Text(mode == .shell ? "Session name":many ? "One task per line":"Prompt").font(.headline)
                Spacer()
                if mode != .shell && text.isEmpty{Tool("text.badge.plus","Use example"){text=hub.project==nil ? mode.example:mode.repositoryExample}.buttonStyle(.plain).foregroundStyle(blue).font(.callout)}
                if many{Text("\(steps.count) / 5").font(mono()).foregroundStyle(steps.count > 5 ? gold:muted)}
            }
            ZStack(alignment:.topLeading){
                if text.isEmpty{
                    Text(mode == .shell ? "Name your terminal":many ? "Trace the entry points\nReview the test coverage" : mode == .swarm ? "What should the reviewers investigate?" : "What would you like \(client) to do?").foregroundStyle(muted).padding(.leading,5).allowsHitTesting(false)
                }
                TextEditor(text:$text).focused($writing).font(.system(size:14)).scrollContentBackground(.hidden).frame(minHeight:76,maxHeight:125)
            }.padding(11).background(studioPanel,in:RoundedRectangle(cornerRadius:9))
             .overlay(RoundedRectangle(cornerRadius:9).stroke(writing ? blue.opacity(0.48):edge))
            if mode == .parallel{Toggle("Allow edits in each branch",isOn:$allowParallelEdits).toggleStyle(.checkbox)}
            if mode == .swarm{
                HStack(spacing:8){symbol("arrow.triangle.branch");Text("Implementation  ·  Risks  ·  Tests");symbol("arrow.right",11);Text("Recommendation").fontWeight(.medium).foregroundStyle(blue)}.font(.callout).foregroundStyle(muted)
            }
            if mode == .parallel && steps.count<2{Text("Enter two to five independent tasks.").font(.callout).foregroundStyle(muted)}
        }
    }
    var body:some View{
        VStack(spacing:0){
            HStack(spacing:10){
                Text("New session").font(.system(size:17,weight:.semibold))
                rule(true).frame(height:16)
                Text(hub.projectName).lineLimit(1).foregroundStyle(muted)
                Spacer()
                Label(hub.projectBranch,systemImage:"arrow.triangle.branch").font(mono(12)).foregroundStyle(muted)
                Text(hub.projectLabel).font(.callout).foregroundStyle(muted)
            }.padding(.horizontal,22).frame(height:55)
            rule()
            HStack(spacing:0){
                rail;rule(true)
                VStack(alignment:.leading,spacing:12){
                    if mode != .shell{providers}
                    HStack{
                        if mode == .chat{ModeControl(mode:$chatMode)}
                        else{Text(mode.title).font(.system(size:16,weight:.semibold))}
                        Spacer()
                        if mode != .shell && mode != .interactive{ModelControls(provider:client).id(client).frame(maxWidth:222)}
                    }.padding(.top,5)
                    Text(mode == .chat ? chatMode.detail:mode.detail).lineSpacing(2).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
                    if mode == .graph{graph}else{prompt}
                    if mode.allowsFiles || !attachments.isEmpty{
                        AttachTray(items:$attachments,warning:$warning)
                        if mode.allowsFiles{
                            HStack{
                                AttachButton(items:$attachments,warning:$warning)
                                Text(attachments.isEmpty ? "Drop files here or attach code, PDFs and images":steps.count>1 ? "Shared with every step in this run":"For this request only").foregroundStyle(muted).font(.callout)
                            }
                        }else{Text("Remove attachments to open a terminal.").foregroundStyle(gold)}
                    }
                    Spacer(minLength:0)
                    if steps.contains(where:{$0.prompt.utf8.count>4400}){Text("Shorten each prompt to 4 KB.").foregroundStyle(gold)}
                    if hub.chatting || hub.checking{Text("Finish active checks and prompts before starting a run.").foregroundStyle(muted).font(.callout)}
                    HStack{
                        if hub.inBatch{ProgressView().controlSize(.small)}
                        else if !hub.connected(target){Text("Check \(target) sign-in above.").font(.callout).foregroundStyle(gold)}
                        else if mode == .graph && !steps.contains(where:{!$0.needs.isEmpty}){Text("Choose a dependency under After.").font(.callout).foregroundStyle(muted)}
                        Spacer()
                        Tool("xmark","Cancel"){hub.creating=false}.keyboardShortcut(.cancelAction)
                        Tool(mode == .shell ? "terminal":"arrow.up",action,primary:true){
                            if mode == .graph && steps.contains(where:{$0.edit}){
                                goToPlan(FeaturePlan(tasks:steps.enumerated().map{i,step in
                                    WorkSpec(id:i+1,prompt:step.prompt,files:[],needs:step.needs.map{$0+1},criteria:"",contract:"")
                                }))
                            }else if mode == .shell{launch()}else{ask=true}
                        }.buttonStyle(.borderedProminent).disabled(!valid)
                    }
                }.padding(.horizontal,23).padding(.top,6).padding(.bottom,19).frame(maxWidth:.infinity).acceptFiles($attachments,$warning,enabled:mode.allowsFiles)
            }
        }.onAppear{if hub.project != nil{chatMode = .ask}}.frame(width:752,height:615).background(paper).foregroundStyle(ink).disabled(hub.inBatch).interactiveDismissDisabled(hub.inBatch)
        .alert("Start \(mode.rawValue) with \(client)?",isPresented:$ask){
            Button("Cancel",role:.cancel){}
            Button("Start"){if valid{
                if mode == .chat && !hub.settings.trusted.contains(target){hub.settings.trusted.append(target)}
                launch()
            }}
        }message:{Text(summary+"\n\(client) may receive prompts, code and selected files and use paid quota. Studio keeps prompts and replies on this Mac."+(attachments.isEmpty ? "":" All steps receive these files, including retries.")+attachments.notice+(mode == .chat ? " Future messages in this project use its permissions. Attachments still ask each time.":""))}
    }
    func goToPlan(_ seed:FeaturePlan?){
        guard attachments.isEmpty else{warning="Remove attachments first. Feature plans use indexed project files.";return}
        let name=client
        hub.creating=false
        DispatchQueue.main.asyncAfter(deadline:.now()+0.35){hub.beginPlan(seed,provider:name)}
    }
    func launch(){
        hub.dispatch(steps.map(\.prompt),client:target,automatic:mode == .loop,conversation:mode == .chat,attachments:attachments,flow:mode,steps:steps,chatMode:chatMode)
    }
}
