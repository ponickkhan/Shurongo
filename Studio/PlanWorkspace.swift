import SwiftUI
import AppKit

struct SpecEditor:View{
    @Binding var spec:WorkSpec
    @State private var paths=""
    @State private var reads=""
    func pathsFrom(_ raw:String)->[String]{raw.split(separator:",").map{String($0).trimmingCharacters(in:.whitespaces)}.filter{!$0.isEmpty}}
    var body:some View{
        VStack(alignment:.leading,spacing:11){
            Text("Step \(spec.id)").font(.headline)
            TextField("Task",text:$spec.prompt,axis:.vertical).lineLimit(2...4)
            Text("Can edit · leave blank for read-only").foregroundStyle(muted)
            TextField("Paths separated by commas",text:$paths,axis:.vertical).font(mono()).lineLimit(1...3)
                .onChange(of:paths){_,value in spec.files=pathsFrom(value)}
            Text("Read for context").foregroundStyle(muted)
            TextField("Optional input paths",text:$reads,axis:.vertical).font(mono()).lineLimit(1...2)
                .onChange(of:reads){_,value in spec.reads=pathsFrom(value)}
            Text("Interface").foregroundStyle(muted)
            TextField("What the next task can rely on",text:$spec.contract,axis:.vertical).lineLimit(1...3)
            Text("Acceptance criteria").foregroundStyle(muted)
            TextField("Observable behavior to verify",text:$spec.criteria,axis:.vertical).lineLimit(2...4)
            if spec.id>1{
                HStack{
                    Text("Wait for").foregroundStyle(muted)
                    ForEach(1..<spec.id,id:\.self){i in
                        Toggle("\(i)",isOn:Binding(get:{spec.needs.contains(i)},set:{yes in
                            spec.needs.removeAll{$0==i};if yes{spec.needs.append(i)}
                        })).toggleStyle(.checkbox)
                    }
                }
            }
        }.onAppear{paths=spec.files.joined(separator:", ");reads=spec.reads.joined(separator:", ")}
        .textFieldStyle(.roundedBorder).font(.callout)
    }
}
struct FeaturePlanner:View{
    @EnvironmentObject var hub:Hub
    @Environment(\.dismiss) private var dismiss
    @State var provider="Codex"
    @State var goal=""
    @State var plan=FeaturePlan(tasks:[])
    @State var reviewer=false
    @State var selected=0
    @State var map:CodeMap?
    @State var warning=""
    @State var ask=false
    @State var confirm=false
    @State var busy=false
    @State var previous=[Session]()
    @State var generation=UUID()
    @State var notes=""
    var other:String{provider=="Codex" ? "Claude Code":"Codex"}
    var checked:FeaturePlan?{try? plan.checked(hub.baseline)}
    var validGoal:Bool{!goal.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && goal.utf8.count<=4400}
    var runnable:Bool{validGoal && checked != nil && hub.connected(provider) && (!reviewer || hub.connected(other)) && !busy}
    var body:some View{
        VStack(spacing:0){
            HStack(spacing:12){
                symbol("point.3.connected.trianglepath.dotted",19).foregroundStyle(blue)
                Text("Plan a feature").font(.system(size:17,weight:.semibold))
                Text(hub.projectName).lineLimit(1).foregroundStyle(muted)
                Spacer()
                Picker("Provider",selection:$provider){ForEach(agentNames,id:\.self){Text($0)}}.labelsHidden().fixedSize().disabled(busy)
                AccountControl(name:provider).id(provider)
            }.padding(.horizontal,21).frame(height:56)
            rule()
            HStack(spacing:0){
                VStack(alignment:.leading,spacing:13){
                    HStack{
                        Text("Goal").font(.headline)
                        Spacer()
                        if goal.isEmpty && hub.project?.name.lowercased()=="colorama"{
                            Tool("text.badge.plus","Load example"){goal=exampleFeature;plan=FeaturePlan(tasks:sampleSteps)}.buttonStyle(.plain).foregroundStyle(blue)
                        }
                    }
                    TextField("Describe the behavior you want to ship…",text:$goal,axis:.vertical).lineLimit(3...5).textFieldStyle(.plain).font(.system(size:14)).padding(11).background(subtle,in:RoundedRectangle(cornerRadius:10))
                    HStack{
                        if let map{
                            Text("\(map.entries.count) files  ·  \(map.entries.values.filter{$0.kind.hasSuffix("AST")}.count) AST  ·  \(map.entries.values.reduce(0){$0+$1.symbols.count}) symbols").foregroundStyle(muted).font(.callout)
                        }
                        Spacer()
                        Tool(plan.tasks.isEmpty ? "wand.and.stars":"arrow.clockwise",plan.tasks.isEmpty ? "Draft plan":"Replan",primary:plan.tasks.isEmpty){ask=true}.disabled(!validGoal || !hub.connected(provider) || map==nil || busy)
                    }
                    DisclosureGroup("Project notes"){
                        TextField("Decisions and constraints for future plans",text:$notes,axis:.vertical).lineLimit(2...3).textFieldStyle(.roundedBorder)
                    }.font(.callout)
                    rule()
                    HStack{
                        Text("Tasks").font(.headline);Spacer()
                        Tool("minus","Remove last task"){plan.tasks.removeLast();selected=max(0,plan.tasks.count-1)}.disabled(plan.tasks.isEmpty)
                        Tool("plus","Add task"){selected=plan.tasks.count;plan.tasks.append(WorkSpec(id:selected+1,prompt:"",files:[],criteria:"",contract:""))}.disabled(plan.tasks.count>=5)
                    }
                    ScrollView{
                        VStack(spacing:4){
                            ForEach(plan.tasks.indices,id:\.self){i in
                                Button{selected=i}label:{
                                    HStack(spacing:10){
                                        Text("\(i+1)").font(mono(12)).foregroundStyle(blue)
                                        VStack(alignment:.leading,spacing:4){
                                            Text(plan.tasks[i].prompt.isEmpty ? "Untitled task":plan.tasks[i].prompt).lineLimit(1).fontWeight(.medium)
                                            Text(taskSummary(i)).font(.caption).foregroundStyle(muted)
                                        };Spacer()
                                    }.padding(9).background(i==selected ? subtle:.clear,in:RoundedRectangle(cornerRadius:7)).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }.padding(19).frame(width:345).background(side).disabled(busy)
                rule(true)
                VStack(alignment:.leading,spacing:13){
                    if plan.tasks.indices.contains(selected){
                        ScrollView{
                            SpecEditor(spec:$plan.tasks[selected]).id("\(generation)-\(selected)").padding(.trailing,4)
                        }
                        if let checked{
                            PlanPreview(nodes:checked.tasks.map(\.step))
                            if plan.tasks != checked.tasks{Text("Shared paths added dependencies automatically.").foregroundStyle(gold).font(.callout)}
                        }else{
                            Text(problem).font(.callout).foregroundStyle(gold)
                        }
                    }else{
                        Spacer()
                        VStack(spacing:13){
                            symbol("arrow.triangle.branch",32,.regular).foregroundStyle(muted)
                            Text("Review the plan before work starts").font(.headline)
                            Text("Draft up to five tasks or add one manually. Each worker gets a separate branch. Dependent tasks start with verified code from their parents.").foregroundStyle(muted).multilineTextAlignment(.center).lineSpacing(3)
                        }.padding(22)
                        Spacer()
                    }
                    Toggle("Independent review by "+other,isOn:$reviewer).toggleStyle(.checkbox).onChange(of:reviewer){_,on in if on{hub.refreshAccount(other)}}
                    if reviewer && !hub.connected(other){AccountControl(name:other).id(other)}
                }.disabled(busy).padding(20).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            }
            rule()
            HStack{
                if busy{ProgressView().controlSize(.small)}
                Text(warning.isEmpty ? (busy ? "Preparing the plan…":"Automatic checks · 3 parallel tasks · 1 repair per task"):warning).lineLimit(2).foregroundStyle(warning.isEmpty ? muted:gold).font(.callout).help(warning)
                Spacer()
                Tool(busy ? "stop.fill":"xmark",busy ? "Stop":"Cancel"){if busy{hub.planningSession?.cancelRequest();hub.stopLoop()}else{dismiss()}}.keyboardShortcut(.cancelAction)
                Tool("play.fill",previous.isEmpty ? "Run plan":"Run remaining",primary:true){confirm=true}.disabled(!runnable)
            }.padding(.horizontal,19).frame(height:57)
        }.frame(width:820,height:640).foregroundStyle(ink).background(paper).interactiveDismissDisabled(busy)
        .task{
            if notes.isEmpty{notes=hub.settings.projectNotes ?? ""}
            do{map=try await mapProject(hub.baseline,goal)}catch{warning=error.localizedDescription}
        }
        .alert("Draft with "+provider+"?",isPresented:$ask){
            Button("Cancel",role:.cancel){}
            Button("Draft plan"){draft()}
        }message:{Text("Send this goal, project notes, repository map and supported guidance files to "+provider+". This replaces the current plan and uses provider quota. No edits run yet.")}
        .alert("Start on isolated branches?",isPresented:$confirm){
            Button("Cancel",role:.cancel){}
            Button("Start"){start()}
        }message:{Text("Up to \(plan.tasks.count*2) worker requests"+(reviewer ? " and a review by "+other:"")+". Providers receive the project notes, task descriptions and relevant code. Studio saves these notes for the project, runs isolated tests and passes verified changes to dependent tasks. The source checkout stays unchanged.")}
    }
    func taskSummary(_ i:Int)->String{
        let spec=checked?.tasks[i] ?? plan.tasks[i]
        let order=spec.needs.isEmpty ? "Independent":"After "+spec.needs.map{String($0)}.joined(separator:", ")
        return order+"  ·  "+String(spec.files.count)+" writable"
    }
    var problem:String{do{_=try plan.checked(hub.baseline);return ""}catch{return error.localizedDescription}}
    func draft(){
        busy=true;warning=""
        Task{
            defer{busy=false}
            do{
                let current=try await mapProject(hub.baseline,goal)
                plan=try await hub.makePlan(goal+"\nProject notes: "+String(notes.prefix(2500)),provider,current);selected=0;generation=UUID()
            }catch{warning=error.localizedDescription}
        }
    }
    func start(){
        guard let checked,runnable else{return}
        hub.settings.projectNotes=String(notes.prefix(2500))
        hub.sync()
        busy=true;warning=""
        let prior=previous
        Task{
            defer{busy=false}
            do{try await hub.runFeature(checked,goal:goal,provider:provider,reviewer:reviewer ? other:nil,previous:prior)}
            catch{warning=error.localizedDescription;if !hub.planOpen && !hub.creating{hub.error=warning}}
        }
    }
}

extension Hub{
    func beginPlan(_ seed:FeaturePlan?=nil,retry:Bool=false,provider:String?=nil){
        planSeed=seed;planRetry=retry;planProvider=provider ?? active?.provider ?? "Codex";planOpen=true
    }
    var planner:some View{
        let prior=planRetry ? batch:[]
        let unit=prior.first?.saved.unit
        let seed=planSeed ?? FeaturePlan(tasks:prior.compactMap{$0.saved.unit?.spec})
        return FeaturePlanner(provider:unit?.provider ?? planProvider,goal:unit?.goal ?? (testing && seed.tasks==sampleSteps ? exampleFeature:""),plan:seed,reviewer:unit?.reviewer != nil,previous:prior).environmentObject(self)
    }
}
