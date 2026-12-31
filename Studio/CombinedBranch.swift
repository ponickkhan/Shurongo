import SwiftUI
extension Session{
    var reviewBase:FileSet{saved.unit?.inherited ?? base}
    var authored:[String]{
        guard let prior=saved.unit?.inherited else{return changed}
        return Set(prior.keys).union(live.keys).filter{prior[$0] != live[$0]}.sorted()
    }
}
extension Hub{
    func combineApproved()async throws{
        try checkScope()
        let stamp=revision,key=runKey
        guard !blocked,currentDecision=="Approved",batch.first?.saved.unit != nil else{throw Issue.message("Approve the current tested revision first.")}
        inBatch=true;defer{inBatch=false;sync()}
        let output=try await combineTasks(baseline,batch.map(\.integrationWork))
        try checkScope()
        guard currentDecision=="Approved",runKey==key,revision==stamp else{throw Issue.message("Inputs changed. Review again.")}
        let desc=try newDescriptor("Combined changes")
        var saved=Saved(info:desc,selected:output.keys.sorted().first{output[$0] != baseline[$0]} ?? firstDocument)
        saved.group=UUID().uuidString
        attach(saved)
        let combined=tabs.last!
        try combined.copyIntoCleanBranch(output)
        combined.record("Combined approved revision",stamp)
        combined.checkpoint("Combined changes")
        reviewing=false;inspecting=false;open(combined)
    }
}
struct ComparisonPair:Identifiable{
    let id=UUID()
    var left,right:Session
    var path:String
}
struct CollisionReview:View{
    let pair:ComparisonPair
    @Environment(\.dismiss) var dismiss
    var body:some View{
        VStack(spacing:0){
            HStack{Text(pair.path).font(.headline);Spacer();Button("Done"){dismiss()}}.padding(18)
            rule()
            HStack(spacing:0){
                pane(pair.left);rule(true);pane(pair.right)
            }
            rule()
            Text("Review both changes. Revisit the plan to sequence edits or fix a task in its own branch.").foregroundStyle(muted).padding(14)
        }.frame(width:888,height:502).background(paper).foregroundStyle(ink)
    }
    func pane(_ s:Session)->some View{
        VStack(alignment:.leading,spacing:0){
            Text(s.saved.info.title).lineLimit(1).padding(14)
            rule()
            CodeView(rows:lines(s.reviewBase[pair.path],s.live[pair.path]),language:SourceSyntax.language(pair.path))
        }.frame(maxWidth:.infinity)
    }
}
