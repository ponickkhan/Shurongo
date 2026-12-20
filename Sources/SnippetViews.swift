import SwiftUI

struct SnippetEditor: View {
    let original: Snippet
    let creating: Bool
    @Binding var stored: Data
    let cancel: () -> Void
    let finished: (Snippet?) -> Void
    @State private var draft: Snippet
    @State private var deleting = false
    @State private var error: String?
    @FocusState private var naming: Bool

    init(item:Snippet, creating:Bool, stored:Binding<Data>, cancel:@escaping () -> Void, finished:@escaping (Snippet?) -> Void) {
        original=item
        self.creating=creating
        _stored=stored
        self.cancel=cancel
        self.finished=finished
        _draft=State(initialValue:item)
    }

    private var validation: String? {
        guard Snippet.allowed(draft.name), draft.name.count <= 80 else { return "Choose a name of up to 80 characters." }
        do { _ = try SnippetTemplate(draft); return nil }
        catch { return error.localizedDescription }
    }

    private func save(delete:Bool = false) {
        guard var items=Snippet.library(stored) else { error="Couldn’t read your snippets."; return }
        var item=draft
        item.name=item.name.trimmingCharacters(in:.whitespaces)
        if creating {
            items.append(item)
        } else {
            guard let index=items.firstIndex(where:{ $0.id == original.id }),
                  items[index].command == original.command, items[index].name == original.name,
                  items[index].usesVariables == original.usesVariables else {
                error="This snippet changed in another window. Reopen it before editing."
                return
            }
            if delete { items.remove(at:index) } else { items[index]=item }
        }
        guard let data=try? JSONEncoder().encode(items) else { error="Couldn’t save changes."; return }
        stored=data
        finished(delete ? nil : item)
    }

    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text(creating ? "New snippet" : "Edit snippet").font(.title2.weight(.semibold))
            VStack(alignment:.leading,spacing:6) {
                Text("Name").fontWeight(.medium)
                TextField("Recent service logs",text:$draft.name).focused($naming)
            }
            VStack(alignment:.leading,spacing:6) {
                Text("Command").fontWeight(.medium)
                TextField("journalctl -u {{service}} -n {{lines:number}}",text:$draft.command,axis:.vertical)
                    .font(.system(.body,design:.monospaced)).lineLimit(2...4)
                    .onChange(of:draft.command) { before,after in
                        if !before.contains("{{") && after.contains("{{") { draft.usesVariables=true }
                    }
            }
            Toggle("Fill in variables before inserting",isOn:Binding(get:{draft.usesVariables == true},set:{draft.usesVariables=$0}))
            VStack(alignment:.leading,spacing:5) {
                Text("Use {{service}} for text or {{lines:number}} for digits. Leave spaces around each variable. Shurongo adds the shell quotes.")
                Text("{{@host}}, {{@project}} and {{@environment}} use the selected terminal.")
            }.font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
            if let message=error ?? (draft.name.isEmpty || draft.command.isEmpty ? nil : validation) {
                Text(message).foregroundStyle(Ink.warning).font(.callout).fixedSize(horizontal:false,vertical:true)
            }
            Spacer(minLength:0)
            Text("Templates are saved in plain text on this Mac. Keep passwords and tokens out.")
                .foregroundStyle(Ink.quiet).font(.callout)
            Divider()
            HStack {
                if !creating {
                    Button("Delete…",role:.destructive) { deleting=true }
                }
                Spacer()
                Button("Cancel",action:cancel).keyboardShortcut(.cancelAction)
                Button("Save & preview") { save() }.keyboardShortcut("s").buttonStyle(.borderedProminent).disabled(validation != nil)
            }
        }.padding(22).autocorrectionDisabled().textFieldStyle(.roundedBorder).onAppear { naming=true }
            .alert("Delete this snippet?",isPresented:$deleting) {
                Button("Cancel",role:.cancel) {}
                Button("Delete",role:.destructive) { save(delete:true) }
            } message:{ Text("Remove “\(original.name)” from this Mac?") }
    }
}

struct SnippetReview: View {
    let item: Snippet
    let back: () -> Void
    let edit: () -> Void
    let connect: () -> Void
    @EnvironmentObject private var tabs: Tabs
    @State private var values = [String:String]()
    @State private var target: SnippetTarget?
    @State private var initialized = false
    @State private var failed = false
    @FocusState private var focused: String?

    private var targets: [SnippetTarget] { tabs.sessions.compactMap { SnippetTarget.live($0,in:tabs) } }

    private func choose(_ choice:SnippetTarget) {
        target=choice
        failed=false
    }

    private var destination:some View {
        let available=targets
        return VStack(alignment:.leading,spacing:7) {
            HStack {
                Text("Terminal").fontWeight(.medium)
                Spacer()
                Text(tabs.workspaceTitle).foregroundStyle(Ink.quiet).lineLimit(1)
            }
            HStack(spacing:10) {
                if !available.isEmpty {
                    Menu {
                        ForEach(available) { row in
                            Button { choose(row) } label:{
                                Text(verbatim:[row.label,row.environment?.rawValue ?? "Unlabeled",row.endpoint].joined(separator:" · "))
                            }
                        }
                    } label:{
                        Text(verbatim:target?.label ?? "Choose a connected terminal…").lineLimit(1)
                    }.frame(maxWidth:270)
                }
                if let target {
                    if let env=target.environment { EnvironmentMark(value:env) }
                    else { Text("Unlabeled").foregroundStyle(Ink.quiet) }
                }
                Spacer(minLength:0)
                Button(available.isEmpty ? "Open a terminal…" : "Other host…",action:connect)
                    .help("Choose a connection, then reopen the snippet. Filled values will be cleared.")
            }
            if let target {
                Text(verbatim:target.endpoint).font(.system(.callout,design:.monospaced))
                    .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
            } else if available.isEmpty {
                Text("Connect first, then reopen this snippet with ⌘K. Nothing is queued.").foregroundStyle(Ink.quiet)
            }
        }
    }

    private func input(_ field:SnippetTemplate.Field) -> some View {
        HStack(spacing:12) {
            Text(verbatim:field.name).frame(width:134,alignment:.leading).lineLimit(1).help(field.name)
            TextField(field.number ? "Digits only" : "Text",text:Binding(
                get:{ values[field.name] ?? "" },
                set:{ values[field.name]=$0 }
            )).autocorrectionDisabled().textFieldStyle(.roundedBorder).focused($focused,equals:field.name)
                .accessibilityLabel(field.name).accessibilityIdentifier("snippet.input."+field.name)
        }
    }

    var body:some View {
        let parsed=Result { try SnippetTemplate(item) }
        let fields=(try? parsed.get().inputs) ?? []
        let preview=parsed.flatMap { template in Result { try template.render(values,context:target?.context ?? [:]) } }
        let command=try? preview.get()
        let stale=failed || (target != nil && target?.resolve(in:tabs) == nil)
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:12) {
                Button(action:back) { Image(systemName:"chevron.left") }
                    .keyboardShortcut(.cancelAction).accessibilityLabel("Back to commands")
                Text(verbatim:item.name).font(.title3.weight(.semibold)).lineLimit(1).help(item.name)
                Spacer()
                Button("Edit…",action:edit)
            }.padding(.horizontal,20).frame(height:55)
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    destination
                    if !fields.isEmpty {
                        Divider()
                        VStack(alignment:.leading,spacing:9) {
                            Text("Variables").fontWeight(.medium)
                            ForEach(fields) { field in input(field) }
                        }
                    }
                    VStack(alignment:.leading,spacing:7) {
                        Text(command == nil ? "Template" : "Command preview").fontWeight(.medium)
                        Text(verbatim:command ?? item.command)
                            .font(.system(size:14,design:.monospaced)).lineSpacing(3)
                            .textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                            .padding(12).frame(maxWidth:.infinity,alignment:.leading)
                            .background(Ink.panel,in:RoundedRectangle(cornerRadius:8))
                            .overlay { RoundedRectangle(cornerRadius:8).strokeBorder(Ink.line) }
                        if case .failure(let error)=preview {
                            Text(error.localizedDescription).foregroundStyle(Ink.quiet).font(.callout)
                        }
                    }
                }.padding(.horizontal,22).padding(.vertical,16)
            }
            Divider()
            HStack(spacing:18) {
                Text(stale ? "The terminal changed or disconnected. Choose the destination again." :
                        "Check for an empty shell prompt. Press Return in the terminal to run the command.")
                    .font(.callout).foregroundStyle(stale ? Ink.warning : Ink.quiet).fixedSize(horizontal:false,vertical:true)
                Spacer(minLength:0)
                Button("Insert into terminal") {
                    guard let target,let command else { return }
                    failed = !tabs.stageSnippet(command,for:target)
                }.keyboardShortcut(.return,modifiers:.command).buttonStyle(.borderedProminent)
                    .disabled(command == nil || target == nil || stale)
                    .accessibilityIdentifier("snippet.insert")
            }.padding(.horizontal,22).padding(.vertical,14)
        }.onAppear {
            guard !initialized else { return }
            initialized=true
            if let pane=tabs.search.selectedPane { target=SnippetTarget.live(pane,in:tabs) }
            focused=fields.first?.name
        }
    }
}
