import SwiftUI

struct WorkspaceFilter:View {
    let hint:String
    @Binding var text:String
    var submit:()->Void
    @FocusState private var focused:Bool
    var body:some View {
        HStack(spacing:8) {
            Image(systemName:"magnifyingglass").foregroundStyle(Ink.quiet)
            TextField(hint,text:$text).textFieldStyle(.plain).focused($focused).onSubmit(submit)
            if !text.isEmpty {
                RowAction("Clear search","xmark.circle.fill",size:20) { text = ""; focused = true }
            }
        }.padding(.horizontal,10).frame(height:34).surface(9,color:Ink.field)
            .task { await Task.yield(); focused = true }
    }
}

struct SessionNavigator:View {
    @EnvironmentObject private var tabs:Tabs
    @State private var filter = ""
    @State private var index = 0
    private var matches:[Session] {
        let query = filter.trimmingCharacters(in:.whitespacesAndNewlines)
        return tabs.sessions.filter { pane in
            query.isEmpty || [pane.title,pane.processLabel,pane.displayFolder ?? "",pane.label]
                .contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }
    private func choose(_ session:Session?) {
        tabs.browsingTerminals = false
        guard let session else { return }
        DispatchQueue.main.async {
            guard tabs.isForeground,!tabs.browsingTerminals else { return }
            tabs.selectTerminal(session)
        }
    }
    private func entry(_ session:Session,highlighted:Bool) -> some View {
        let current = tabs.search.selectedPane === session
        return Button { choose(session) } label: {
            HStack(spacing:10) {
                Image(systemName:session.host == nil ? "terminal" : "lock")
                    .font(.system(size:14,weight:.medium)).foregroundStyle(Ink.symbol).frame(width:20)
                VStack(alignment:.leading,spacing:3) {
                    Text(verbatim:session.processLabel).font(.system(size:13,weight:.medium))
                    Text(verbatim:session.displayFolder ?? session.title.safeDisplay).font(.system(size:12))
                        .foregroundStyle(Ink.quiet)
                }.lineLimit(1).truncationMode(.middle)
                Spacer(minLength:4)
                if session.layout.environment == .production { EnvironmentMark(value:.production) }
                if session.phase != .connected { Text(session.label).font(.caption).foregroundStyle(Ink.quiet) }
                if current { Image(systemName:"checkmark").foregroundStyle(Ink.mint) }
            }.padding(.horizontal,10).frame(height:48).contentShape(Rectangle())
        }.buttonStyle(SidebarStyle()).background(highlighted ? Ink.highlight : .clear,in:RoundedRectangle(cornerRadius:8))
    }
    var body:some View {
        let items = matches
        ZStack(alignment:.topTrailing) {
            Color.clear.contentShape(Rectangle()).onTapGesture { choose(tabs.search.selectedPane) }
            VStack(alignment:.leading,spacing:8) {
                WorkspaceFilter(hint:"Find an open terminal",text:$filter) {
                    let results = matches
                    if results.indices.contains(index) { choose(results[index]) }
                }.onChange(of:filter) { _,_ in index = 0 }
                 .onKeyPress(.downArrow) { index = min(index+1,max(0,items.count-1)); return .handled }
                 .onKeyPress(.upArrow) { index = max(0,index-1); return .handled }
                 .onExitCommand { choose(tabs.search.selectedPane) }
                if items.isEmpty { Text("No matching terminals").foregroundStyle(Ink.quiet).padding(10) }
                else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(spacing:2) {
                                ForEach(Array(items.enumerated()),id:\.element.id) { offset,pane in
                                    entry(pane,highlighted:index == offset)
                                }
                            }
                        }.frame(height:CGFloat(min(items.count,6))*50).scrollBounceBehavior(.basedOnSize)
                            .onChange(of:index) { _,value in if items.indices.contains(value) { proxy.scrollTo(items[value].id) } }
                            .onChange(of:filter) { _,_ in if let first = items.first { proxy.scrollTo(first.id,anchor:.top) } }
                    }
                }
            }.padding(10).frame(width:342).background(Ink.panel)
                .clipShape(RoundedRectangle(cornerRadius:14,style:.continuous))
                .overlay(RoundedRectangle(cornerRadius:14,style:.continuous).strokeBorder(Ink.line))
                .shadow(color:.black.opacity(0.23),radius:13,y:6)
                .padding(.top,51).padding(.trailing,92)
        }.ignoresSafeArea(.container,edges:.top)
    }
}

@MainActor extension Tabs {
    func arrange(_ session:Session,stack:Bool) {
        guard sessions.contains(where:{$0 === session}),isForeground else { return }
        if partner(session) != nil {
            if expandedPane { toggleExpandedPane() }
            changePersistentSplit(session,axis:stack ? "down" : "right")
            stacked = stack
            selectTerminal(session)
        } else {
            // Never clone SSH credentials, remote cwd hints, or a command.
            if session.block != nil {
                persistentShell(beside:session,stack:stack)
                return
            }
            let before = sessions.count
            let local = session.host == nil && session.dormant == nil
            open(path:local ? session.shellFolder ?? session.directory : nil,
                 beside:session,studio:local ? session.studio : nil)
            guard sessions.count == before+1,let created = partner(session) else { return }
            stacked = stack
            selectTerminal(created)
        }
    }
}

struct PaneTools:View {
    @EnvironmentObject private var tabs:Tabs
    @ObservedObject var session:Session
    let narrow:Bool
    private var split:Bool { tabs.partner(session) != nil }
    private var side:String { split ? "Arrange side by side" : "Split right with a new local shell" }
    private var stack:String { split ? "Stack vertically" : "Split below with a new local shell" }
    private var expand:String { tabs.expandedPane ? "Restore split" : "Maximize pane" }
    private func separate() {
        tabs.placePane(session,over:session,tab:true,expecting:.separate)
    }
    private func maximize() {
        tabs.selectTerminal(session)
        tabs.toggleExpandedPane()
    }
    private var buttons:some View {
        HStack(spacing:1) {
            RowAction(side,"rectangle.split.2x1",size:26) { tabs.arrange(session,stack:false) }
                .disabled(split && !tabs.stacked && !tabs.expandedPane)
            RowAction(stack,"rectangle.split.1x2",size:26) { tabs.arrange(session,stack:true) }
                .disabled(split && tabs.stacked && !tabs.expandedPane)
            if split {
                RowAction("Separate into tabs","rectangle.on.rectangle",size:26,action:separate)
                RowAction(expand,tabs.expandedPane ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",size:26,action:maximize)
            }
        }
    }
    var body:some View {
        HStack(spacing:1) {
            if narrow {
                Menu {
                    Button(side) { tabs.arrange(session,stack:false) }
                    Button(stack) { tabs.arrange(session,stack:true) }
                    if split {
                        Button("Separate into tabs",action:separate)
                        Button(expand,action:maximize)
                    }
                } label: { Image(systemName:"ellipsis").frame(width:23,height:26) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("Pane layout").help("Pane layout")
            } else { buttons }
            RowAction(session.projectPane == nil ? "Close terminal" : "Disconnect project terminal","xmark",size:25) {
                if session.closed { tabs.close(session) } else { tabs.closingTerminal = session }
            }
        }
    }
}
