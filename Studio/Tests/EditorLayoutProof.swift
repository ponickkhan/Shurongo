import Foundation

@main struct EditorLayoutProof {
    static func main() throws {
        var state=EditorLayout()
        state.open("src/a.swift",mode:.source,preview:true)
        state.open("test/a.swift",mode:.source,preview:true)
        precondition(state.groups[0].tabs.count==1)
        state.keep("test/a.swift")
        state.open("src/a.swift",mode:.source,preview:true)
        state.pin("src/a.swift",in:0)
        state.open("README.md",mode:.reading,preview:true)
        state.groups[0].tabs[1].position.location=22
        state.split(.right,path:"src/a.swift",mode:.source)
        state.move("test/a.swift",from:0,to:1,at:0)
        precondition(state.current?.position.location==22)
        state.move("src/a.swift",from:0,to:1,at:99)
        precondition(state.groups[1].tabs.map(\.path)==["src/a.swift","test/a.swift"])
        precondition(state.groups[1].tabs[0].pinned)
        state.relocate("src",to:"code")
        precondition(state.current?.path=="code/a.swift")
        state.close("README.md",in:0)
        precondition(state.groups.count==1 && state.active==0)
        state.reopen()
        precondition(state.current?.mode == .reading)
        state.split(.below,path:"code/a.swift",mode:.head)
        let restored=try JSONDecoder().decode(EditorLayout.self,from:JSONEncoder().encode(state))
        precondition(restored==state && restored.axis == .below)
        state.join()
        precondition(state.current?.mode == .head && state.paths.count==3)
        print("PASS preview, duplicate basenames, pin boundary, group transfer, moves, cursor, Markdown, close, reopen, restoration and join")

        // Exercise a deterministic sequence, including moves that empty a group.
        var seed:UInt64=2317
        func pick(_ n:Int)->Int{
            seed=seed &* 6364136223846793005 &+ 1
            return Int(seed >> 32) % n
        }
        for _ in 0..<4000 {
            let i=pick(state.groups.count),group=state.groups[i]
            let p=group.tabs.isEmpty ? "a":group.tabs[pick(group.tabs.count)].path
            switch pick(8){
            case 0,1:state.open("file-\(pick(20))",mode:.source,preview:pick(2)==1,group:i)
            case 2:state.move(p,from:i,to:pick(state.groups.count),at:pick(20))
            case 3:state.split(.below,path:p,mode:.source)
            case 4:state.close(p,in:i)
            case 5:state.pin(p,in:i)
            case 6:state.join()
            default:state.reopen()
            }
            precondition(state.groups.indices.contains(state.active))
            for pane in state.groups {
                precondition(pane.tabs.isEmpty ? pane.selected.isEmpty : pane.current != nil)
                precondition(Set(pane.tabs.map(\.path)).count==pane.tabs.count)
                precondition(pane.tabs.filter(\.preview).count<=1)
                precondition(pane.tabs.filter(\.pinned).count==pane.pinCount)
                precondition(pane.tabs.allSatisfy{!$0.preview || !$0.pinned})
            }
        }
        let draft=EditorDraft(original:"e\u{301}",text:"saved")
        precondition(draft.conflicts(with:nil) && draft.conflicts(with:"é") && !draft.conflicts(with:"e\u{301}"))
        print("PASS 4,000 tab operations and byte-exact conflict checks")
    }
}
