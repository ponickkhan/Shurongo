import SwiftUI
import AppKit

extension Hub {
    func named(_ id:String)->Session?{tabs.first{$0.id==id}}
    func allows(_ parent:Session,for child:Session)->Bool{
        var visited:Set<String>=[child.id]
        var item:Session?=parent
        while let task=item{
            guard visited.insert(task.id).inserted else{return false}
            item=task.saved.after.flatMap(named)
        }
        return true
    }
}
struct TaskRow:View {
    @EnvironmentObject var hub:Hub
    @ObservedObject var s:Session
    var body:some View{
        let parent=s.saved.after.flatMap(hub.named)
        let result=hub.outcome?.checks[s.id]
        HStack(spacing:10){
            Button{hub.open(s);hub.inspecting=false}label:{
                VStack(alignment:.leading,spacing:4){
                    Text(s.saved.info.title).fontWeight(.medium).lineLimit(1)
                    Text(s.currentBranch).font(mono(11)).foregroundStyle(muted).lineLimit(1)
                }.frame(width:135,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Open task")
            Text(s.online ? s.client : (s.saved.stage ?? "Idle")).lineLimit(1).minimumScaleFactor(0.8).font(.callout).foregroundStyle(s.online ? teal:muted).frame(width:70,alignment:.leading)
            Text("\(s.authored.count)").monospacedDigit().frame(width:40)
            if let ids=s.saved.upstream{
                let names=ids.compactMap{key -> String? in
                    if let number=hub.named(key)?.saved.unit?.spec.id{return "Step "+String(number)}
                    return hub.named(key)?.saved.info.title
                }.joined(separator:", ")
                Text(ids.isEmpty ? "Independent":names).font(.callout).lineLimit(1).frame(width:155,alignment:.leading).help(names)
            }else{Menu {
                Button("Independent"){s.saved.after=nil;hub.sync()}
                ForEach(hub.batch.filter{hub.allows($0,for:s)}){other in
                    Button("After "+other.saved.info.title){s.saved.after=other.id;hub.sync()}
                }
            }label:{Text(parent.map{"After "+$0.saved.info.title} ?? "Independent").lineLimit(1)}
            .menuStyle(.borderlessButton).frame(width:155).disabled(hub.checking || hub.inBatch || hub.chatting)}
            Spacer()
            if let result{
                Label(result.ok ? "Passed":"Check",systemImage:result.ok ? "checkmark.circle.fill":"exclamationmark.circle.fill")
                    .font(.callout).foregroundStyle(result.ok ? teal:gold).fixedSize().help(result.log)
            }else{Text("—").foregroundStyle(muted)}
        }.frame(height:57)
    }
}
struct Tasks:View{
    @EnvironmentObject var hub:Hub
    @State var comparing:ComparisonPair?
    @State var showLog=false
    @State var confirm=false
    var body:some View{
        VStack(spacing:0){
            HStack(spacing:12){
                symbol("arrow.triangle.branch",20).foregroundStyle(teal)
                Text(hub.batch.first?.saved.flow?.rawValue ?? "Tasks").font(.title2.bold())
                Text("\(hub.projectName)  /  \(hub.batch.count) tasks").foregroundStyle(muted)
                Spacer()
                if hub.checking || hub.loopGroup != nil{ProgressView().controlSize(.small)}
                if hub.batch.first?.saved.unit != nil && !hub.blocked{
                    Tool("point.3.connected.trianglepath.dotted","Revisit plan"){
                        hub.inspecting=false
                        DispatchQueue.main.asyncAfter(deadline:.now()+0.35){hub.beginPlan(retry:true)}
                    }
                }
                if hub.loopGroup != nil{Tool("stop.fill","Stop"){hub.stopLoop()}.disabled(hub.stopping)}
                else{Tool("plus","New run"){hub.inspecting=false;DispatchQueue.main.asyncAfter(deadline:.now()+0.4){hub.creating=true}}}
                Button(hub.checking ? "Checking…":"Run checks"){confirm=true}.disabled(hub.checking || hub.inBatch || hub.chatting)
                Tool("xmark","Done"){hub.inspecting=false}.keyboardShortcut(.cancelAction)
            }.padding(20)
            rule()
            HStack(alignment:.top,spacing:0){
                VStack(alignment:.leading,spacing:0){
                    HStack(spacing:10){
                        Text("Task").frame(width:135,alignment:.leading)
                        Text("Status").frame(width:70,alignment:.leading)
                        Text("Files").frame(width:40)
                        Text(hub.batch.first?.saved.upstream==nil ? "Test order":"Receives from")
                        Spacer();Text("Result")
                    }.font(.callout.weight(.medium)).foregroundStyle(muted).padding(.bottom,10)
                    rule()
                    ScrollView{
                        VStack(spacing:0){
                            ForEach(hub.batch){s in TaskRow(s:s);rule()}
                        }
                    }
                    Text(hub.phase.isEmpty ? (hub.batch.first?.saved.upstream==nil ? "Test order applies to checks only. Select a task to review its code.":hub.batch.first?.saved.unit==nil ? "Read-only steps share reports.":"Dependent tasks receive verified code. Revisit the plan to rerun changed tasks.") : hub.phase).font(.callout).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true).padding(.top,12)
                }.padding(20).frame(width:570)
                rule(true)
                ScrollView{
                    VStack(alignment:.leading,spacing:14){
                        if hub.batch.first?.saved.upstream != nil{
                            if let unit=hub.batch.first?.saved.unit{
                                Text(unit.goal).font(.headline).lineLimit(4)
                                PlanPreview(nodes:hub.batch.compactMap{$0.saved.unit?.spec.step})
                            }
                            Text("Run details").font(.headline)
                            ForEach(hub.batch){task in
                                Button{open(task,"")}label:{
                                    HStack{Text(task.saved.info.title).lineLimit(1);Spacer();Text(task.saved.stage ?? "Waiting").font(.callout).foregroundStyle(task.saved.stage=="Complete" ? teal:muted)}
                                }.buttonStyle(.plain)
                                if let unit=task.saved.unit{
                                    DisclosureGroup(unit.reused ? "Reused verified result":"Checks · \(unit.attempts) of 2 attempts"){
                                        VStack(alignment:.leading,spacing:6){
                                            Text(unit.spec.files.joined(separator:", ")).font(mono(11))
                                            Text(unit.spec.criteria)
                                            Text(unit.spec.contract).foregroundStyle(muted)
                                            Text(verbatim:unit.report).font(mono(11)).textSelection(.enabled)
                                        }.frame(maxWidth:.infinity,alignment:.leading)
                                    }.font(.callout)
                                    if unit.review != nil{Text(unit.reviewID==hub.revision ? "Independent review in chat":"Review is stale").foregroundStyle(unit.reviewID==hub.revision ? teal:gold)}
                                }
                            }
                            rule()
                        }
                        Text("Combined changes").font(.headline)
                        if let outcome=hub.outcome{
                            let failed=hub.batch.first{outcome.checks[$0.id]?.ok==false}
                            let details=failed.flatMap{outcome.checks[$0.id]?.log} ?? outcome.log
                            let failure=details.components(separatedBy:"\n").first{$0.contains("Error:") || $0.hasPrefix("Merge conflict") || $0.hasPrefix("Conflicts with")}
                            Label(outcome.ok ? "Checks passed":failed != nil ? "Task failed":outcome.pair.isEmpty ? "Check failed":"Failed together",systemImage:outcome.ok ? "checkmark.circle":"exclamationmark.triangle").font(.system(size:16,weight:.semibold)).foregroundStyle(outcome.ok ? teal:coral)
                            if !outcome.pair.isEmpty{Text("Reproduced with these tasks alone").font(.callout).foregroundStyle(muted)}
                            ForEach(hub.batch.filter{outcome.pair.contains($0.id) || $0.id==failed?.id}){s in
                                Button{open(s,details)}label:{HStack{Text(s.saved.info.title);Spacer();symbol("arrow.up.right",11)}.contentShape(Rectangle())}.buttonStyle(.plain).foregroundStyle(blue)
                            }
                            if let failure{Text(failure).font(mono(12)).textSelection(.enabled).foregroundStyle(coral)}
                            DisclosureGroup("Test output",isExpanded:$showLog){
                                Text(details).font(mono(11)).textSelection(.enabled).padding(.top,5)
                            }.font(.callout)
                        }else{
                            Text(hub.checking ? "Testing each task, then checking the combination…":"Try the changes together in a temporary Git repository. Your branches stay untouched.").foregroundStyle(muted).lineSpacing(3)
                        }
                        rule().padding(.vertical,4)
                        if !hub.claims.isEmpty{
                            Text("Reserved for editing").font(.headline)
                            ForEach(hub.claims.keys.sorted(),id:\.self){path in
                                if let owner=hub.claims[path].flatMap(hub.named){
                                    Button{hub.open(owner);hub.inspecting=false}label:{
                                        VStack(alignment:.leading,spacing:4){
                                            Text(path).font(mono(11)).lineLimit(2)
                                            Text(owner.saved.info.title).foregroundStyle(blue)
                                        }
                                    }.buttonStyle(.plain)
                                }
                            }
                            Text("Release from the owning terminal with ./task-status release").font(.caption).foregroundStyle(muted)
                            rule()
                        }
                        let retries=hub.batch.filter{$0.saved.activity.contains(where:{$0.action=="Retrying"})}
                        if !retries.isEmpty{
                            Text("Retried once").font(.headline)
                            ForEach(retries){task in
                                Button(task.saved.info.title){task.activity=true;hub.open(task);hub.inspecting=false}.buttonStyle(.plain).foregroundStyle(blue)
                                if let detail=task.saved.activity.first(where:{$0.action=="Test failure"})?.path.components(separatedBy:"\n").first(where:{$0.contains("Error:")}){
                                    Text(detail).font(mono(11)).foregroundStyle(muted)
                                }
                            }
                            rule()
                        }
                        Text("Shared files").font(.headline)
                        if hub.batch.allSatisfy({(hub.scores[$0.id] ?? []).isEmpty}){Text("No common paths").foregroundStyle(muted)}
                        ForEach(hub.batch){s in
                            ForEach((hub.scores[s.id] ?? []).filter{$0.other>s.id},id:\.self){o in
                                VStack(alignment:.leading,spacing:6){
                                    Text(o.path).font(mono(12)).lineLimit(2)
                                    Text(o.kind).font(.callout).foregroundStyle(gold)
                                    if let other=hub.named(o.other){
                                        Tool("rectangle.split.2x1","Compare side by side"){comparing=ComparisonPair(left:s,right:other,path:o.path)}.controlSize(.small)
                                        ForEach([s,other]){item in
                                            Button(item.saved.info.title){open(item,o.path)}.buttonStyle(.plain).foregroundStyle(blue)
                                        }
                                    }
                                }
                            }
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(20)
                }.background(paper)
            }
            rule()
            HStack{symbol("terminal",13);if let task=hub.batch.first,task.client=="Practice"{
                Text("Offline practice · Scripted edits, real Git and tests").foregroundStyle(teal)
            }else if let project=hub.project{Text("Local copy · "+project.caption)}else{Text("Check active edits from your terminal with");Text("./task-status").font(mono()).foregroundStyle(teal)};Spacer()}.foregroundStyle(muted).padding(16)
        }.frame(width:900,height:564).background(side).foregroundStyle(ink)
        .sheet(item:$comparing){pair in CollisionReview(pair:pair)}
        .alert("Run tests in isolated containers?",isPresented:$confirm){
            Button("Cancel",role:.cancel){}
            Button("Run checks"){showLog=false;hub.validate()}
        }message:{Text("Run saved Python tests in disposable local Docker containers with Olonghon checks. No project changes will be merged.")}
    }
    func open(_ s:Session,_ detail:String){
        hub.open(s)
        if let name=s.changed.first(where:{detail.contains($0)}),!s.dirty{s.select(name)}
        hub.inspecting=false
    }
}
