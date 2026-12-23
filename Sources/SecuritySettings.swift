#if OLONGHON_WORKSPACE
import SwiftUI

struct SecuritySettings:View {
    @ObservedObject var channels=SecurityChannels.shared
    var library=ProjectStore.shared
    @State private var selected=SecurityChannel.telegram

    var body:some View {
        let projects=library.ordered
        let project=library.find(channels.project) ?? projects.first
        VStack(spacing:0) {
            HStack {
                Label("Security Watch",systemImage:"shield").font(.headline)
                Spacer()
                if let project {
                    Picker("Project",selection:Binding(get:{project.id},set:{channels.project=$0})) {
                        ForEach(projects) { item in Text(item.name).tag(item.id) }
                    }.frame(maxWidth:330)
                }
            }.padding(.horizontal,22).frame(height:58)
            Divider()
            if let project {
                HStack(spacing:0) {
                    VStack(alignment:.leading,spacing:5) {
                        ForEach(SecurityChannel.allCases,id:\.self) { channel in
                            let key=ChannelKey(project:project.id,channel:channel)
                            let active=channels.enabled[key]
                            Button { selected=channel } label:{
                                HStack(spacing:10) {
                                    Image(systemName:channel.symbol).frame(width:19).foregroundStyle(selected==channel ? Ink.mint : Ink.quiet)
                                    VStack(alignment:.leading,spacing:3) {
                                        Text(channel.rawValue).fontWeight(.medium)
                                        Text(channels.failed.contains(key) ? "Check delivery" : active==nil ? "Not set up" : active==true ? "On" : "Paused")
                                            .font(.caption).foregroundStyle(channels.failed.contains(key) ? Ink.warning : active==true ? Ink.live : Ink.quiet)
                                    }
                                    Spacer()
                                }.padding(10).contentShape(Rectangle())
                            }.buttonStyle(.plain).background(selected==channel ? Ink.highlight : .clear,in:RoundedRectangle(cornerRadius:8))
                        }
                        Spacer()
                        Text("Applies to watched servers in this project. Mac alerts have their own switch in Security.")
                            .foregroundStyle(Ink.quiet).font(.callout).fixedSize(horizontal:false,vertical:true).padding(8)
                    }.padding(12).frame(width:182).background(Ink.rail)
                    Divider()
                    let key=ChannelKey(project:project.id,channel:selected)
                    DestinationEditor(channels:channels,key:key).id(key)
                }
            } else {
                ContentUnavailableView("Save a project first",systemImage:"rectangle.stack",
                    description:Text("Choose which project’s alerts to send to your phone."))
            }
        }.frame(width:762,height:614).background(Ink.canvas).foregroundStyle(Ink.white).tint(Ink.accent)
            .preferredColorScheme(Appearance.shared.theme.isLight ? .light : .dark)
    }
}

private struct DestinationEditor:View {
    @ObservedObject var channels:SecurityChannels
    let key:ChannelKey
    @State private var draft:SecurityDestination
    @State private var original:SecurityDestination?
    @State private var testing=false
    @State private var problem=false
    @State private var note=""
    private enum PendingChange { case pause,save }
    @State private var pendingChange:PendingChange?
    @State private var removing=false
    @State private var showQueue=false
    @State private var inaccessible=false
    init(channels:SecurityChannels,key:ChannelKey) {
        self.channels=channels
        self.key=key
        _draft=State(initialValue:SecurityDestination(key))
    }
    private var active:Bool? { channels.enabled[key] }
    private var changed:Bool { original != draft }

    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    HStack {
                        Text(key.channel.rawValue).font(.title2.weight(.semibold))
                        Spacer()
                        if active==true {
                            Button("Pause alerts") { requestChange(.pause) }
                        }
                    }
                    if inaccessible {
                        Button("Retry Keychain access") { load() }
                    } else {
                        fields
                        Divider()
                        HStack {
                            Text("Security and metric alerts").font(.headline)
                            Spacer()
                            Button("Select all") { draft.filters=Set(AlertFilter.allCases) }
                                .buttonStyle(.link).disabled(draft.filters.count==AlertFilter.allCases.count)
                        }
                        LazyVGrid(columns:[GridItem(.flexible(),alignment:.leading),GridItem(.flexible(),alignment:.leading)],
                                  alignment:.leading,spacing:10) {
                            ForEach(AlertFilter.allCases,id:\.self) { type in
                                Toggle(type.title,isOn:Binding(get:{draft.filters.contains(type)},set:{ on in
                                    if on { draft.filters.insert(type) } else { draft.filters.remove(type) }
                                })).toggleStyle(.checkbox)
                            }
                        }
                        field("Alert label") { TextField("Optional, e.g. Storefront",text:$draft.label) }
                        Text("Saved in Keychain. These filters apply to security and metrics. Choose outage and recovery channels in External availability. Update scheduled checks separately on each server.")
                            .font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
                    }
                }.disabled(testing).padding(.horizontal,22).padding(.vertical,18).frame(maxWidth:.infinity,alignment:.leading)
            }
            Divider()
            VStack(alignment:.leading,spacing:10) {
                if let count=channels.queues[key]?.count,count>0 {
                    Button("Delivery queue · \(count) pending") { showQueue=true }.buttonStyle(.link)
                    Text("Pausing or changing this destination cancels pending messages.").font(.caption).foregroundStyle(Ink.quiet)
                }
                let hint=note.isEmpty ? (channels.status[key] ?? "") : note
                if !hint.isEmpty {
                    Text(hint).font(.callout).foregroundStyle((note.isEmpty ? channels.failed.contains(key) : problem) ? Ink.warning : Ink.quiet)
                        .fixedSize(horizontal:false,vertical:true)
                }
                HStack {
                    if active != nil {
                        Button("Remove…",role:.destructive) { removing=true }
                            .confirmationDialog("Remove this destination, its credentials and pending alerts from this Mac?",isPresented:$removing) {
                                Button("Remove destination",role:.destructive) {
                                    do { try channels.remove(key); load(); report("Destination removed.") }
                                    catch { report(DeliveryFailure.credentials.message,true) }
                                }
                            }
                    }
                    Spacer()
                    if testing { ProgressView().controlSize(.small) }
                    Button("Send test") { test() }.disabled(inaccessible)
                    Button(active==true ? "Save changes" : active==false && !changed ? "Resume alerts" : "Save & enable") {
                        guard validate() else { return }
                        requestChange(.save)
                    }.keyboardShortcut(.defaultAction).disabled(inaccessible || (active==true && !changed))
                }.disabled(testing)
            }.padding(.horizontal,22).padding(.vertical,14)
        }.sheet(isPresented:$showQueue) { DeliveryQueueView(channels:channels,key:key) }
        .confirmationDialog("Clear pending alerts on this Mac?",
            isPresented:Binding(get:{ pendingChange != nil },set:{ if !$0 { pendingChange=nil } }),presenting:pendingChange) { action in
                Button(action == .pause ? "Pause and clear queue" : "Save and clear queue",role:.destructive) { apply(action) }
                Button("Cancel",role:.cancel) {}
            } message:{ _ in
                Text("Queued alerts for this channel will be lost. Messages already sent may still arrive. Scheduled checks on servers keep their own settings.")
            }
        .onAppear { load() }
            .onChange(of:draft) { _,_ in if !inaccessible { note="" } }
    }
    private func requestChange(_ action:PendingChange) {
        if channels.queues[key]?.isEmpty==false { pendingChange=action }
        else { apply(action) }
    }
    private func apply(_ action:PendingChange) {
        if action == .pause {
            channels.pause(key)
            report("Paused on this Mac. Server checks continue independently.")
            return
        }
        do {
            try channels.save(draft,active:true)
            original=draft
            report("Saved on this Mac. Reapply changes to existing server checks in Security.")
        } catch is WatchStore.Problem { report("Couldn’t save the delivery queue. Check local storage.",true) }
        catch { report(DeliveryFailure.credentials.message,true) }
    }
    private func field<V:View>(_ title:String,@ViewBuilder content:()->V)->some View {
        HStack {
            Text(title).frame(width:104,alignment:.leading)
            content().accessibilityLabel(title)
        }
    }
    @ViewBuilder private var fields:some View {
        switch key.channel {
        case .telegram:
            Text("Start a chat with your bot. Paste the entire token from @BotFather, including the colon. Chat ID is the separate number for your conversation or group.")
                .font(.callout).foregroundStyle(Ink.quiet)
            field("Bot token") { SecureField("Token from BotFather",text:$draft.token).labelsHidden() }
            field("Chat ID") { TextField("Numeric ID or @channel",text:$draft.recipient).labelsHidden() }
        case .ntfy:
            Text("Subscribe in the ntfy app using this server and topic. Allow lock screen alerts, then lock your phone before sending a test. Anyone with a public topic name can read it.")
                .font(.callout).foregroundStyle(Ink.quiet)
            field("Server") { TextField("https://ntfy.sh",text:address).labelsHidden() }
            field("Topic") { SecureField("Topic name",text:$draft.recipient).labelsHidden() }
            token
        case .webhook:
            Text("Send a JSON POST to your HTTPS receiver. It can forward selected alerts to a phone or team channel.")
                .font(.callout).foregroundStyle(Ink.quiet)
            field("Webhook URL") { SecureField("https://…",text:address).labelsHidden() }
            token
        }
    }
    // Editing a destination must never transfer its bearer token to a new host.
    private var address:Binding<String> {
        Binding(get:{ draft.endpoint },set:{ value in
            if value != draft.endpoint { draft.token=""; draft.endpoint=value }
        })
    }
    private var token:some View {
        field("Bearer token") { SecureField("Optional",text:$draft.token).labelsHidden() }
    }
    private func report(_ text:String,_ error:Bool=false) { note=text; problem=error }
    private func load() {
        do {
            draft=try channels.load(key)
            original=active==nil ? nil : draft
            inaccessible=false
            note=""
        } catch { inaccessible=true; report(DeliveryFailure.credentials.message,true) }
    }
    private func validate()->Bool {
        if let error=draft.validation { report(error,true); return false }
        return true
    }
    private func test() {
        guard validate() else { return }
        testing=true
        let route=draft
        Task {
            defer { testing=false }
            do { try await channels.test(route); report("Test accepted by "+key.channel.rawValue+" at "+Date.now.formatted(date:.omitted,time:.standard)+". Check your phone or receiver to confirm arrival.") }
            catch { report((error as? DeliveryFailure ?? .connection).message,true) }
        }
    }
}
#endif
