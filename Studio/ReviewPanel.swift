import SwiftUI
import AppKit

private func reviewCount(_ count:Int, _ singular:String, _ plural:String) -> String {
    "\(count) " + (count == 1 ? singular : plural)
}

struct ReviewPanel:View{
    private var branches:String { reviewCount(hub.batch.count,"branch","branches") }
    private var filesChanged:String { reviewCount(hub.fileCount,"file","files") }
    private var edits:String { reviewCount(hub.editCount,"change","changes") }
    @EnvironmentObject var hub:Hub
    @State private var taskID=""
    @State private var file=""
    @State private var testID=""
    @State private var selected:UUID?
    @State private var comparison:Snapshot?
    @State private var restore:Snapshot?
    @State private var copied=false
    @State private var approve=false
    @State private var revisionToApprove=""
    @State private var recovery=false
    @State private var run=false
    @State private var title=""
    @State private var save=false
    @State private var tabHover:Int?
    var task:Session{hub.batch.first{$0.id==taskID} ?? hub.batch.first{$0.id==hub.focus} ?? hub.batch.first!}
    let pages=[("Changes","doc.text.magnifyingglass"),("Timeline","clock.arrow.circlepath"),("Tests","testtube.2"),("Infrastructure","server.rack"),("Decision","checkmark.seal")]
    var ev:Evidence?{hub.book.history.first{$0.id==selected} ?? hub.book.history.first}
    var body:some View{
        VStack(spacing:0){
            HStack(spacing:12){
                Text("Review").font(.title2.bold())
                rule(true).frame(height:17)
                Text(hub.projectName).lineLimit(1).foregroundStyle(muted)
                Text(String(hub.revision.prefix(9))).font(mono(11)).foregroundStyle(muted).textSelection(.enabled)
                Spacer()
                if hub.checking{ProgressView().controlSize(.small);Text("Running checks…").foregroundStyle(muted)}
                else{Tool("testtube.2","Run checks",primary:true){run=true}.disabled(hub.blocked)}
                Tool("xmark","Done"){hub.reviewing=false}.keyboardShortcut(.cancelAction)
            }.padding(.horizontal,22).frame(height:58)
            HStack(spacing:23){
                ForEach(pages.indices,id:\.self){i in
                    let active=hub.reviewPage==i
                    Button{hub.reviewPage=i}label:{
                        HStack(spacing:7){
                            symbol(pages[i].1,14);Text(pages[i].0).fontWeight(.medium)
                            if i==0 && hub.fileCount>0{Text("\(hub.fileCount)").font(.caption.monospacedDigit()).foregroundStyle(muted)}
                            if i==2,let result=hub.outcome{Circle().fill(result.limited || hub.batch.contains{$0.dirty} ? gold:result.ok ? teal:coral).frame(width:6,height:6)}
                        }.foregroundStyle(active || tabHover==i ? ink:muted).frame(height:39).contentShape(Rectangle())
                        .overlay(alignment:.bottom){if active{Capsule().fill(blue).frame(height:2)}}
                    }.buttonStyle(.plain).onHover{if $0{tabHover=i}else if tabHover==i{tabHover=nil}}
                }
                Spacer()
            }.padding(.horizontal,22)
            rule()
            Group{
                switch hub.reviewPage{
                case 1:timeline
                case 2:tests
                case 3:infra
                case 4:ScrollView{decision.frame(maxWidth:.infinity)}
                default:changes
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            rule()
            HStack{
                symbol("arrow.triangle.branch",12);Text(branches)
                Text("·");Text(filesChanged)
                Spacer()
                Text(hub.currentDecision).foregroundStyle(hub.currentDecision=="Approved" ? teal:muted)
                Button{hub.reviewPage=4}label:{symbol("chevron.right",11)}.buttonStyle(.plain).help("Review decision")
            }.font(.callout).foregroundStyle(muted).padding(.horizontal,22).frame(height:37).background(side)
        }.frame(width:956,height:614).background(paper).foregroundStyle(ink)
        .alert("Run isolated checks?",isPresented:$run){
            Button("Cancel",role:.cancel){}
            Button("Run checks"){selected=nil;testID="";hub.reviewPage=2;hub.validate()}
        }message:{Text("Studio parses saved web files locally. PHP lint and executable tests run in isolated containers without network or host folders. Each branch, combined changes and original tests are checked.")}
        .alert("Restore on a new branch?",isPresented:Binding(get:{restore != nil},set:{if !$0{restore=nil}}),presenting:restore){snap in
            Button("Cancel",role:.cancel){}
            Button("Create branch"){do{try hub.fork(snap)}catch{hub.error=error.localizedDescription}}
        }message:{_ in Text("Studio creates a separate session from the saved text files. Existing files, sessions and Git history stay intact.")}
        .alert("Create checkpoint",isPresented:$save){
            TextField("Checkpoint name",text:$title)
            Button("Cancel",role:.cancel){}
            Button("Save"){task.checkpoint(title.isEmpty ? "Manual checkpoint":String(title.prefix(80)));title=""}
        }message:{Text("Save supported text files from \(task.currentBranch). Studio keeps the last 20 checkpoints per task.")}
        .alert("Rehearse local recovery?",isPresented:$recovery){
            Button("Cancel",role:.cancel){}
            Button("Start rehearsal"){hub.rehearse()}
        }message:{Text("Start one disposable local web service, check HTTP, restart it, verify a new start time and HTTP 200, then remove it. No project code, host folders or published ports.")}
        .alert("Approve this revision locally?",isPresented:$approve){
            Button("Cancel",role:.cancel){}
            Button("Approve revision"){do{try hub.decide(true,confirming:revisionToApprove)}catch{hub.error=error.localizedDescription}}
        }message:{Text((hub.outcome?.limited==true ? (hub.outcome?.statusText ?? "")+". Check test coverage before approving.\n\n":"")+"This covers \(filesChanged) across \(branches), including changes hidden by filters. \(hub.pendingReview) \(hub.pendingReview == 1 ? "change has" : "changes have") no individual review mark. No files will be marked, merged or deployed.")}
    }
    var changes:some View{
        ReviewFiles(taskID:$taskID,file:$file,comparison:$comparison)
    }
    var selector:some View{
        Menu(task.saved.info.title){
            ForEach(hub.batch){s in Button(s.saved.info.title){taskID=s.id;comparison=nil;file=""}}
        }.menuStyle(.borderlessButton).fixedSize()
    }
    var timeline:some View{
        HStack(alignment:.top,spacing:0){
            VStack(alignment:.leading,spacing:12){
                HStack{selector;Spacer();Tool("plus","Save checkpoint"){save=true}.disabled(hub.blocked)}
                Text("Checkpoints").font(.headline)
                ScrollView{
                    VStack(alignment:.leading,spacing:10){
                        if (task.saved.points ?? []).isEmpty{Text("Save a starting point before editing.").foregroundStyle(muted)}
                        ForEach((task.saved.points ?? []).reversed()){point in
                            Button{comparison=point;file=""}label:{
                                HStack{symbol("bookmark",13).foregroundStyle(blue)
                                    VStack(alignment:.leading){Text(point.title).lineLimit(1);Text(point.at,style:.time).font(.caption).foregroundStyle(muted)}
                                    Spacer()
                                }.padding(9).background(comparison?.id==point.id ? subtle:.clear,in:RoundedRectangle(cornerRadius:7)).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }
                Button("Save checkpoint…"){save=true}.disabled(hub.blocked)
            }.padding(17).frame(width:255).background(side)
            rule(true)
            if let snap=comparison{
                let keys=Set(snap.content.keys).union(task.live.keys).filter{snap.content[$0] != task.live[$0]}.sorted()
                let target=keys.contains(file) ? file:keys.first ?? ""
                VStack(spacing:0){
                    HStack{
                        Button("Timeline"){comparison=nil}
                        if !keys.isEmpty{Menu(target){ForEach(keys,id:\.self){key in Button(key){file=key}}}.fixedSize().menuStyle(.borderlessButton)}
                        Spacer();Button("Restore as new branch…"){restore=snap}.disabled(hub.blocked)
                    }.padding(14)
                    rule()
                    if target.isEmpty{ContentUnavailableView("No edits since this checkpoint",systemImage:"equal.circle")}
                    else{CodeView(rows:lines(snap.content[target],task.live[target]),language:SourceSyntax.language(target)).id(target)}
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }else{
                ScrollView{
                    LazyVStack(alignment:.leading,spacing:0){
                        Text("Activity on "+task.currentBranch).font(.headline).padding(.bottom,14)
                        ForEach(Array(task.saved.activity.enumerated()),id:\.offset){_,entry in
                            HStack(spacing:12){
                                Text(entry.time,style:.time).font(.caption.monospacedDigit()).foregroundStyle(muted).frame(width:92,alignment:.leading)
                                ZStack{Rectangle().fill(edge).frame(width:1);Circle().fill(entry.action.contains("failed") ? coral:blue).frame(width:6,height:6)}.frame(height:38)
                                Text(entry.action).fontWeight(.medium)
                                Text(verbatim:entry.path).lineLimit(1).truncationMode(.middle).foregroundStyle(muted)
                                Spacer()
                            }.help(entry.path)
                        }
                        if task.saved.activity.isEmpty{Text("No recorded activity on this task yet.").foregroundStyle(muted)}
                    }.padding(21)
                }
            }
        }
    }
    var tests:some View{
        HStack(spacing:0){
            VStack(alignment:.leading,spacing:10){
                Text("Check history").font(.headline)
                if let result=ev{
                    Menu{
                        ForEach(hub.book.history){r in Button(String(r.revision.prefix(9))+" · "+r.at.formatted()){selected=r.id;testID=""}}
                    }label:{Text(String(result.revision.prefix(9))+" · "+result.at.formatted(date:.omitted,time:.standard))}.menuStyle(.borderlessButton).fixedSize()
                    rule()
                    ScrollView{
                        VStack(spacing:4){
                            ForEach(hub.batch){s in
                                if let c=result.output.checks[s.id]{testRow(s.id,s.saved.info.title,c.ok,c.tests,c.scope)}
                            }
                            rule()
                            testRow("","Combined changes",result.output.ok,result.output.tests,result.output.scope)
                            if let r=result.output.regression{testRow("base","Original checks",r.ok,r.tests,r.scope)}
                        }
                    }
                }else{Text("Results appear after your first run.").foregroundStyle(muted);Spacer()}
            }.padding(18).frame(width:268).background(side)
            rule(true)
            if let item=ev{
                let output=item.output
                let check=testID=="base" ? output.regression:output.checks[testID]
                let scope=testID.isEmpty ? output.scope:check?.scope
                let ok=check?.ok ?? output.ok
                let limited=ok && scope?.staticOnly==true
                let log=check?.log ?? output.log
                VStack(alignment:.leading,spacing:13){
                    if hub.batch.contains(where:{$0.dirty}){Label("Unsaved edits are excluded from these results",systemImage:"pencil").foregroundStyle(gold)}
                    else if item.revision != hub.revision || hub.outcome==nil || item.id != hub.book.history.first?.id{Label("Historical result · run checks for current evidence",systemImage:"clock").foregroundStyle(gold)}
                    Label(limited ? "Static checks only":ok ? "Passed":"Needs attention",
                          systemImage:limited ? "doc.text.magnifyingglass":ok ? "checkmark.circle.fill":"exclamationmark.triangle.fill")
                        .font(.title3.weight(.semibold)).foregroundStyle(limited ? gold:ok ? teal:coral)
                    if let scope,!scope.detail.isEmpty {Text(scope.detail).font(.callout).foregroundStyle(ink)}
                    if testID.isEmpty && !output.pair.isEmpty{
                        Text("Reproduced with "+output.pair.compactMap{hub.named($0)?.saved.info.title}.joined(separator:" + ")).foregroundStyle(ink)
                    }
                    if let seconds=check?.elapsed ?? output.elapsed{
                        let container=testID.isEmpty ? output.container:check?.container
                        let detail=container.map{"Docker · "+$0+" · Container verified by Olonghon"} ?? (ok ? "Local static checks only":"No completed container check")
                        Text(String(format:"%.2f s",seconds)+"  ·  "+detail).font(.callout).foregroundStyle(muted)
                    }
                    rule()
                    ScrollView{Text(verbatim:log).font(mono(12)).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)}
                }.padding(21).frame(maxWidth:.infinity,alignment:.leading)
            }else{ContentUnavailableView(hub.checking ? "Running isolated checks":"No checks yet",systemImage:"testtube.2",description:Text("Each task runs separately before the combined and original suites."))}
        }
    }
    func testRow(_ id:String,_ name:String,_ ok:Bool,_ count:Int?,_ scope:CheckScope?)->some View{
        let limited=ok && scope?.staticOnly==true
        return Button{testID=id}label:{
            HStack{symbol(limited ? "doc.text.magnifyingglass":ok ? "checkmark.circle.fill":"xmark.circle.fill",13).foregroundStyle(limited ? gold:ok ? teal:coral)
                Text(name).lineLimit(1).fontWeight(id==testID ? .semibold:.regular)
                Spacer(minLength:4)
                if limited {Text("Static").font(.caption).foregroundStyle(gold)}
            }.padding(9).background(id==testID ? blue.opacity(0.12):.clear,in:RoundedRectangle(cornerRadius:7)).contentShape(Rectangle())
        }.buttonStyle(.plain)
        .help(scope?.detail ?? count.map{"\($0) checks"} ?? name)
        .accessibilityValue(limited ? "Static checks only":ok ? "Passed":"Failed")
        .accessibilityAddTraits(id==testID ? .isSelected:[])
    }
    var infra:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:15){
                Label("Local Docker",systemImage:"shippingbox").font(.title2.bold())
                Text("Studio creates disposable containers with no external network, published ports, host mounts or Docker socket. Olonghon verifies the container identity and limits before Studio starts it.").foregroundStyle(muted).lineSpacing(3)
                rule()
                ForEach(["Tests and recovery only|Command-line agents and interactive shells still run on your Mac.","Execution limits|Non-root · 1 CPU · 256 MB · 48 processes · read-only root","Local Docker images|python:3.12-slim for Python · shurongo-studio-web:1 for PHP and JS tests","Access|One short-lived Olonghon read grant per check. A different target is denied."],id:\.self){pair in
                    let parts=pair.components(separatedBy:"|")
                    HStack(alignment:.top){Text(parts[0]).fontWeight(.medium).frame(width:185,alignment:.leading);Text(parts[1]).foregroundStyle(muted)}
                }
                rule()
                HStack{Text("Restart and verify a temporary web service").font(.headline);Spacer()
                    if hub.rehearsing{ProgressView().controlSize(.small)}
                    Tool("arrow.clockwise.circle","Rehearse recovery…"){recovery=true}.disabled(hub.blocked)
                }
                ForEach(hub.book.rehearsals,id:\.before){r in
                    VStack(alignment:.leading,spacing:6){
                        Label("HTTP 200 → restart → HTTP 200 · container removed",systemImage:"checkmark.circle.fill").foregroundStyle(teal)
                        Text("Changed target denied · "+r.container+" · "+String(format:"%.2f s",r.elapsed)).font(.callout)
                        Text(r.before+" → "+r.after).font(mono(11)).foregroundStyle(muted)
                    }.padding(.vertical,5)
                }
            }.frame(maxWidth:740,alignment:.leading).padding(29)
        }.frame(maxWidth:.infinity)
    }
    var decision:some View{
        VStack(alignment:.leading,spacing:16){
            Text(hub.currentDecision=="Approved" ? "Revision approved":"Review this revision").font(.title2.weight(.semibold))
            TextField("What behavior must this change preserve?",text:Binding(get:{hub.book.objective},set:{if hub.book.objective != $0{hub.book.objective=$0;hub.book.accepted=nil;hub.sync()}})).textFieldStyle(.roundedBorder)
            rule()
            Text("\(filesChanged) across \(branches) · \(edits)").foregroundStyle(muted)
            if let output=hub.outcome {
                Label(output.statusText,systemImage:output.limited ? "doc.text.magnifyingglass":output.ok ? "checkmark.circle":"exclamationmark.triangle")
                    .foregroundStyle(output.limited ? gold:output.ok ? teal:coral)
                if let detail=output.scope?.detail,!detail.isEmpty {Text(detail).font(.callout).foregroundStyle(muted)}
            } else {Label("Run checks on this revision",systemImage:"circle").foregroundStyle(muted)}
            if let unit=hub.batch.last?.saved.unit,let review=unit.review{
                DisclosureGroup(unit.reviewID==hub.revision ? "Independent review · "+(unit.reviewer ?? ""):"Previous review · revision changed"){
                    ChatAnswer(raw:review).padding(.vertical,10)
                }
            }
            Text("Reviewer note").font(.headline)
            TextEditor(text:Binding(get:{hub.book.note},set:{if hub.book.note != $0{hub.book.note=$0;hub.sync()}})).scrollContentBackground(.hidden).padding(9).frame(height:85).background(subtle,in:RoundedRectangle(cornerRadius:8))
            Text("Approval applies only to this revision. Individual file marks are optional.").font(.callout).foregroundStyle(muted)
            HStack{
                Button(copied ? "Copied":"Copy summary"){do{try hub.checkScope()}catch{hub.error=error.localizedDescription;return};NSPasteboard.general.clearContents();NSPasteboard.general.setString(hub.summary(),forType:.string);copied=true}.disabled(hub.checking || hub.batch.contains{$0.dirty})
                Spacer()
                if hub.batch.first?.saved.unit != nil && hub.currentDecision=="Approved"{
                    Button("Create combined branch"){
                        Task{do{try await hub.combineApproved()}catch{hub.error=error.localizedDescription}}
                    }.disabled(hub.blocked)
                }
                Button("Request changes"){try? hub.decide(false)}.disabled(hub.blocked)
                Button(hub.currentDecision=="Approved" ? "Approved":"Approve revision…"){revisionToApprove=hub.revision;approve=true}.disabled(!hub.canAccept || hub.currentDecision=="Approved")
            }
        }.frame(maxWidth:650).padding(22)
    }
}
