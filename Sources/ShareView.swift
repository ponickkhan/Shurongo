import SwiftUI
import AppKit

struct ShareBadge:View {
    @ObservedObject var share:ShareCenter
    var body:some View {
        if share.active {
            Text(String(share.running.count)).font(.caption.bold().monospacedDigit()).foregroundStyle(Ink.mint)
                .accessibilityLabel("\(share.running.count) active transfers")
        }
    }
}

struct ShareView:View {
    @ObservedObject var share:ShareCenter
    @AppStorage("share.cards") private var cards = false
    @State private var confirmStop = false
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:22) {
                HStack {
                    Text("Share").pageTitle()
                    Spacer()
                    Label("Both devices must stay online",systemImage:"link")
                        .font(.callout).foregroundStyle(Ink.quiet)
                }
                if share.sender.executable == nil {
                    Label("The sharing helper is missing. Reinstall the complete app to use Share.",systemImage:"exclamationmark.triangle")
                        .foregroundStyle(Ink.warning).padding().surface()
                } else {
                    HStack(alignment:.top,spacing:16) {
                        ShareSend(draft:share.sender,center:share)
                        ShareReceive(draft:share.receiver,center:share)
                    }
                }
                VStack(alignment:.leading,spacing:10) {
                    HStack {
                        Text("Transfers").font(.system(size:17,weight:.semibold))
                        DirectoryLayout(cards:$cards)
                        if share.active {
                            Text("\(share.running.count) active").font(.callout).foregroundStyle(Ink.mint)
                        }
                        Spacer()
                        if share.running.count > 1 {
                            Button("Stop all…") { confirmStop = true }.buttonStyle(.plain).foregroundStyle(Ink.quiet)
                        }
                    }.frame(height:26)
                    if share.active {
                        jobs(share.running)
                    } else if share.recent.isEmpty {
                        HStack(spacing:16) {
                            Image(systemName:"arrow.left.arrow.right").font(.system(size:19,weight:.medium))
                                .frame(width:42,height:42).background(Ink.subtle,in:Circle())
                            VStack(alignment:.leading,spacing:5) {
                                Text("No transfers yet").font(.headline).foregroundStyle(Ink.white)
                                Text("Send and receive at the same time. Each transfer has its own code.").font(.callout)
                            }
                        }.foregroundStyle(Ink.quiet).frame(maxWidth:.infinity).padding(.vertical,32).surface(14,color:Ink.bar)
                    } else {
                        jobs(share.recent)
                        clearHistory
                    }
                }
                if share.active && !share.recent.isEmpty {
                    VStack(spacing:10) {
                        HStack {
                            Text("Recent").font(.system(size:16,weight:.semibold))
                            Spacer()
                            clearHistory
                        }
                        jobs(share.recent)
                    }
                }
            }.frame(maxWidth:1020).padding(28).frame(maxWidth:.infinity)
        }.alert("Stop all active shares?",isPresented:$confirmStop) {
            Button("Keep running",role:.cancel) {}
            Button("Stop all",role:.destructive) { share.stop() }
        } message: { Text("Unfinished downloads will be discarded. Completed files will stay on your Mac.") }
    }
    private var clearHistory:some View {
        Button("Clear recent") { share.clear() }.buttonStyle(.plain).foregroundStyle(Ink.quiet)
            .font(.callout).help("Clear the list without deleting any files")
    }
    @ViewBuilder private func jobs(_ list:[FileShare]) -> some View {
        if cards {
            LazyVGrid(columns:directoryColumns(true,minimum:330),spacing:14) {
                ForEach(list) { job in ShareRow(job:job,center:share,card:true).directoryPanel() }
            }
        } else {
        VStack(spacing:0) {
            ForEach(list) { job in
                if job !== list.first { Divider().padding(.leading,64) }
                ShareRow(job:job,center:share)
            }
        }.surface(14,color:Ink.bar)
        }
    }
}

private struct ShareHeading:View {
    let title:String
    let symbol:String
    var body:some View {
        HStack(spacing:10) {
            Image(systemName:symbol).font(.system(size:16,weight:.medium)).foregroundStyle(Ink.mint)
            Text(title).font(.system(size:17,weight:.semibold))
            Spacer()
        }.frame(height:26)
    }
}

private struct ShareSend:View {
    @ObservedObject var draft:FileShare
    let center:ShareCenter
    @State private var targeted = false
    private func pick() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.prompt = "Choose files"
        if panel.runModal() == .OK { draft.choose(panel.urls) }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                ShareHeading(title:"Send",symbol:"arrow.up.right")
                if !draft.files.isEmpty {
                    Button("Change…",action:pick).buttonStyle(.plain).foregroundStyle(Ink.mint)
                }
            }
            Group {
                if draft.files.isEmpty {
                    Button(action:pick) {
                        VStack(spacing:7) {
                            Image(systemName:"doc.on.doc").font(.system(size:23,weight:.light)).foregroundStyle(Ink.mint)
                            Text("Drop files here").font(.system(size:15,weight:.medium))
                            Text("or choose from Finder").font(.callout).foregroundStyle(Ink.quiet)
                        }.frame(maxWidth:.infinity,maxHeight:.infinity).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                } else {
                    ScrollView {
                        LazyVStack(spacing:0) {
                            ForEach(Array(draft.files.enumerated()),id:\.element) { index,url in
                                HStack(spacing:8) {
                                    Image(systemName:"doc").foregroundStyle(Ink.quiet)
                                    Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle).help(url.lastPathComponent)
                                    Spacer()
                                    Button { draft.remove(index) } label: { Image(systemName:"xmark.circle.fill") }
                                        .buttonStyle(.plain).foregroundStyle(Ink.quiet).help("Remove from selection")
                                }.frame(height:31)
                            }
                        }.padding(.horizontal,12).padding(.vertical,5)
                    }
                }
            }.frame(maxWidth:.infinity).frame(height:105)
            .background(targeted ? Ink.highlight : Ink.field,in:RoundedRectangle(cornerRadius:10))
            .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(targeted ? Ink.mint : Ink.quiet.opacity(0.38),style:StrokeStyle(lineWidth:1,dash:[5,4])).allowsHitTesting(false))
            .dropDestination(for:URL.self) { urls,_ in
                draft.choose(urls)
                return !draft.files.isEmpty
            } isTargeted: { targeted = $0 }
            HStack {
                if draft.files.isEmpty {
                    Text("Share your code privately.").font(.callout).foregroundStyle(Ink.quiet)
                } else {
                    Text("\(draft.files.count) \(draft.files.count == 1 ? "file" : "files") · "+formattedBytes(draft.total))
                        .font(.callout).foregroundStyle(Ink.quiet)
                }
                Spacer()
                Button(draft.files.isEmpty ? "Choose files…" : "Create code") {
                    if draft.files.isEmpty { pick() } else { center.launch(draft) }
                }.buttonStyle(ActionStyle(primary:!draft.files.isEmpty)).fixedSize()
            }
            if !draft.message.isEmpty { Text(draft.message).font(.callout).foregroundStyle(Ink.warning) }
        }.padding(18).frame(maxWidth:.infinity).surface(15,color:Ink.bar)
    }
}

private struct ShareReceive:View {
    @ObservedObject var draft:FileShare
    let center:ShareCenter
    @FocusState private var focused:Bool
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            ShareHeading(title:"Receive",symbol:"arrow.down.left")
            VStack(spacing:9) {
                HStack {
                    TextField("Enter transfer code",text:$draft.input).textFieldStyle(.plain)
                        .font(.system(size:14,design:.monospaced)).focused($focused)
                        .onSubmit { if draft.valid { center.launch(draft) } }
                        .onChange(of:draft.input) { _,_ in center.warning = "" }
                    Button("Paste") {
                        draft.input = NSPasteboard.general.string(forType:.string)?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
                        focused = true
                    }.buttonStyle(.plain).foregroundStyle(Ink.mint)
                }.padding(.horizontal,12).frame(height:48).surface(10,color:Ink.field)
                .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(focused ? Ink.mint : .clear).allowsHitTesting(false))
                Button {
                    let panel = NSOpenPanel()
                    panel.canChooseFiles = false
                    panel.canChooseDirectories = true
                    panel.canCreateDirectories = true
                    panel.directoryURL = draft.destination
                    panel.prompt = "Save here"
                    if panel.runModal() == .OK,let url = panel.url { draft.destination = url }
                } label: {
                    HStack(spacing:8) {
                        Image(systemName:"folder").foregroundStyle(Ink.quiet)
                        Text("Save to").foregroundStyle(Ink.quiet)
                        Text(draft.destination.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Image(systemName:"chevron.up.chevron.down").font(.caption).foregroundStyle(Ink.quiet)
                    }.padding(.horizontal,12).frame(height:48).surface(10,color:Ink.field).contentShape(Rectangle())
                }.buttonStyle(.plain).help(draft.destination.path)
            }
            HStack {
                Text("Only use trusted codes.").font(.callout).foregroundStyle(Ink.quiet)
                Spacer()
                Button("Download") { center.launch(draft) }.buttonStyle(ActionStyle()).disabled(!draft.valid)
                    .help("Accept all files in a new folder")
            }
            if !center.warning.isEmpty || !draft.message.isEmpty {
                Text(center.warning.isEmpty ? draft.message : center.warning).font(.callout).foregroundStyle(Ink.warning)
            } else if !draft.phrase.isEmpty && !draft.valid {
                Text("Paste only the code, without a command or link.").font(.callout).foregroundStyle(Ink.warning)
            }
        }.padding(18).frame(maxWidth:.infinity).surface(15,color:Ink.bar)
    }
}

private struct ShareRow:View {
    @ObservedObject var job:FileShare
    let center:ShareCenter
    var card = false
    @State private var revealed = false
    @State private var copied = false
    private var sending:Bool { job.mode == .send }
    private var title:String {
        if job.received != nil { return job.receivedLabel }
        if !sending { return "Download #\(job.number)" }
        return job.files.count == 1 ? job.files[0].lastPathComponent : "\(job.files.count) files"
    }
    private var status:String {
        switch job.phase {
        case .waiting: return sending ? "Waiting for receiver" : "Finding sender"
        case .transferring: return sending ? "Sending" : "Downloading"
        case .stopping: return "Stopping…"
        case .stopped: return "Stopped"
        case .failed: return "Failed"
        case .done: return sending ? "Sent" : "Saved"
        case .ready: return "Ready"
        }
    }
    var body:some View {
        let layout = card ? AnyLayout(VStackLayout(alignment:.leading,spacing:10)) : AnyLayout(HStackLayout(spacing:14))
        layout {
            HStack(spacing:14) {
            Image(systemName:sending ? "arrow.up.right" : "arrow.down.left")
                .font(.system(size:15,weight:.semibold)).frame(width:34,height:34)
                .foregroundStyle(job.active ? Ink.mint : Ink.quiet).background(Ink.field,in:Circle())
            VStack(alignment:.leading,spacing:6) {
                Text(title).font(.system(size:14,weight:.medium)).lineLimit(1).truncationMode(.middle)
                HStack(spacing:6) {
                    Text(status).foregroundStyle(job.phase == .failed ? Ink.warning : job.active ? Ink.mint : Ink.quiet)
                    Text("·")
                    Text(sending ? formattedBytes(job.total) : job.destination.lastPathComponent)
                        .lineLimit(1).truncationMode(.middle).help(sending ? title : job.destination.path)
                    if let value = job.percent {
                        Text("·  \(value)% of file").monospacedDigit()
                    }
                }.font(.callout).foregroundStyle(Ink.quiet)
                if let value = job.percent { ProgressView(value:Double(value),total:100).tint(Ink.mint).controlSize(.small) }
                if job.phase == .failed {
                    Text(job.message).font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
            }
            if job.phase == .waiting && sending {
                HStack(spacing:9) {
                    Text(revealed ? job.code : String(job.code.prefix(4))+"-•••••-•••••-•••••")
                        .font(.system(size:12,design:.monospaced)).foregroundStyle(Ink.quiet)
                    Button { revealed.toggle() } label: { Image(systemName:revealed ? "eye.slash" : "eye") }
                        .buttonStyle(.plain).help(revealed ? "Hide code" : "Show code")
                    Button {
                        let board = NSPasteboard.general
                        board.clearContents()
                        copied = board.setString(job.code,forType:.string)
                    } label: { Label(copied ? "Copied" : "Copy code",systemImage:copied ? "checkmark" : "doc.on.doc") }
                        .buttonStyle(ActionStyle(primary:false))
                        .task(id:copied) {
                            guard copied else { return }
                            try? await Task.sleep(for:.seconds(2))
                            copied = false
                        }
                }.fixedSize(horizontal:!card,vertical:true)
            }
            if job.active {
                Button { job.stop() } label: { Image(systemName:"stop.circle").font(.system(size:18)).frame(width:30,height:32) }
                    .buttonStyle(.plain).foregroundStyle(Ink.quiet).disabled(job.phase == .stopping)
                    .help("Stop this transfer").accessibilityLabel("Stop "+title)
            } else if let url = job.received {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }.buttonStyle(ActionStyle(primary:false))
            } else if sending {
                Button("Send again") { center.choose(job.files) }.buttonStyle(ActionStyle(primary:false))
                    .help("Review these files and create a new code")
            }
        }.padding(.horizontal,16).padding(.vertical,14)
    }
}
