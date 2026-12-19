import SwiftUI

// Present the single Software Update window from any active workspace, even with the sidebar hidden.
struct AutomaticUpdates:ViewModifier {
    @Environment(\.openWindow) private var openWindow

    func body(content:Content) -> some View {
        content
            .onAppear { check() }
            .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in check() }
            .onReceive(Timer.publish(every:60,on:.main,in:.common).autoconnect()) { _ in check() }
    }

    @MainActor private func check() {
        #if OLONGHON_WORKSPACE
        return
        #else
        let updates = UpdateCenter.shared
        let install = UpdateInstaller.shared
        guard NSApp.isActive,updates.automatic,!install.running,install.ready == nil else { return }
        Task { @MainActor in
            await updates.check()
            // A failed download must not prevent discovery of a later release.
            if !updates.failed,!updates.checking,install.failure != nil,updates.latest != install.target {
                install.discard()
            }
            guard NSApp.isActive,NSApp.modalWindow == nil,NSApp.keyWindow?.attachedSheet == nil,
                  NSApp.keyWindow?.sheetParent == nil,install.target == nil,
                  updates.claimPrompt() else { return }
            openWindow(id:"updates")
        }
        #endif
    }
}

struct UpdateNotice:View {
    @ObservedObject private var updates = UpdateCenter.shared
    @ObservedObject private var install = UpdateInstaller.shared
    @Environment(\.openWindow) private var openWindow

    private var title:String {
        if install.ready != nil { return "Ready to install" }
        if install.running { return "Updating…" }
        if install.failure != nil { return "Update interrupted" }
        return "Update available"
    }
    var body:some View {
        if let version = install.target ?? updates.notice {
            Button { openWindow(id:"updates") } label: {
                HStack(spacing:9) {
                    if install.running {
                        ProgressView(value:install.progress).progressViewStyle(.circular).controlSize(.small).frame(width:20)
                    } else {
                        Image(systemName:install.ready == nil ? "arrow.down.circle" : "checkmark.circle")
                            .font(.system(size:16)).frame(width:20)
                    }
                    Text(title).font(.system(size:13,weight:.medium)).lineLimit(1)
                    Spacer(minLength:0)
                    Image(systemName:"chevron.right").font(.caption)
                }.padding(.horizontal,11).frame(height:34).contentShape(Rectangle())
            }.buttonStyle(SidebarStyle()).foregroundStyle(Ink.mint)
                .background(Ink.highlight,in:RoundedRectangle(cornerRadius:9))
                .padding(.top,6).help("Review "+version.label)
        }
    }
}

struct UpdatePanel:View {
    @ObservedObject var updates = UpdateCenter.shared
    @ObservedObject var install = UpdateInstaller.shared
    @Environment(\.dismiss) private var dismiss
    private var brew:Bool { BrewUpdate.prefix != nil }
    private var available:ReleaseVersion? { install.target ?? updates.latest }
    private var canInstall:Bool { brew || install.publicKey != nil }
    private var title:String {
        if install.running { return "Preparing update" }
        if install.ready != nil { return "Ready to install" }
        if install.failure != nil { return "Update interrupted" }
        if updates.checking { return "Checking for updates…" }
        if updates.failed { return "Couldn’t check for updates" }
        if available != nil { return "Update available" }
        return updates.checked == nil ? "Software Update" : "You’re up to date"
    }

    var body:some View {
        VStack(alignment:.leading,spacing:18) {
            HStack(spacing:14) {
                Image(nsImage:NSApplication.shared.applicationIconImage).resizable().interpolation(.high)
                    .frame(width:60,height:60).accessibilityHidden(true)
                VStack(alignment:.leading,spacing:5) {
                    Text(title).font(.system(size:22,weight:.semibold)).tracking(-0.5)
                    HStack(spacing:7) {
                        Text(updates.installed?.label ?? "Development build")
                        if let version = available,!updates.checking,!updates.failed {
                            Image(systemName:"arrow.right").font(.caption)
                            Text(version.label).foregroundStyle(Ink.mint).fontWeight(.semibold)
                        }
                    }.font(.system(size:13)).foregroundStyle(Ink.quiet)
                }
                Spacer()
            }
            if install.running {
                download
            } else if let ready = install.ready {
                readyToInstall(ready)
            } else if let message = install.failure {
                VStack(alignment:.leading,spacing:12) {
                    Label(message,systemImage:"exclamationmark.circle").foregroundStyle(Ink.warning)
                    if brew { manualUpgrade }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(16).surface(12,color:Ink.panel)
                if let target = install.target { actions(target,retry:true) }
            } else if updates.checking {
                ProgressView().progressViewStyle(.linear)
            } else if let reason = updates.failure {
                checkFailure(reason)
            } else if let version = available {
                releaseNotes(version)
                if canInstall {
                    Text("Update Now downloads in the background. You choose when to restart.")
                        .font(.callout).foregroundStyle(Ink.quiet)
                } else {
                    Text("This development build can’t verify in-app updates. Download the official build from GitHub.")
                        .font(.callout).foregroundStyle(Ink.quiet)
                }
                actions(version,retry:false)
            } else {
                Text(updates.checked == nil ? "Check GitHub for the latest release of Shurongo." : "You have the latest release available for this Mac.")
                    .foregroundStyle(Ink.quiet)
            }
            if !install.running && install.ready == nil {
                Divider()
                settings
            }
        }.fixedSize(horizontal:false,vertical:true).padding(25).frame(width:530)
            .background(Ink.canvas).foregroundStyle(Ink.white).tint(Ink.accent)
            .preferredColorScheme(Appearance.shared.theme.isLight ? .light : .dark)
            .onChange(of:available,initial:true) { _,version in
                if let version { updates.presented(version) }
            }
    }

    private func releaseNotes(_ version:ReleaseVersion) -> some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {
                Text("What’s new").font(.system(size:15,weight:.semibold))
                Spacer()
                if let size = version.archiveBytes {
                    Text(ByteCountFormatter.string(fromByteCount:size,countStyle:.file)).font(.callout).foregroundStyle(Ink.quiet)
                }
                Link("Release notes ↗",destination:version.page).font(.callout)
            }
            if version.notes.isEmpty {
                Text("The release summary is unavailable. View the full notes on GitHub.").foregroundStyle(Ink.quiet)
            } else {
                ScrollView {
                    VStack(alignment:.leading,spacing:10) {
                        ForEach(version.notes.indices,id:\.self) { i in
                            HStack(alignment:.firstTextBaseline,spacing:10) {
                                Text("•").foregroundStyle(Ink.mint)
                                Text(verbatim:version.notes[i]).lineSpacing(2).fixedSize(horizontal:false,vertical:true)
                                    .frame(maxWidth:.infinity,alignment:.leading)
                            }
                        }
                    }.padding(.trailing,5).textSelection(.enabled)
                }.frame(maxHeight:195).scrollBounceBehavior(.basedOnSize)
            }
        }.padding(17).surface(12,color:Ink.panel)
    }

    private func actions(_ version:ReleaseVersion,retry:Bool) -> some View {
        HStack(spacing:10) {
            if retry {
                Button("Dismiss") { install.discard(); dismiss() }.buttonStyle(.plain)
            } else if updates.notice != nil {
                Button("Skip Version") { updates.skip(); dismiss() }.buttonStyle(.plain).foregroundStyle(Ink.quiet)
                    .help("Hide this version until a newer release is available")
            }
            Spacer()
            if !retry && updates.automatic && updates.notice != nil {
                Button("Remind Me Later") { updates.remind(); dismiss() }
                    .buttonStyle(ActionStyle(primary:false)).keyboardShortcut(.cancelAction)
                    .help("Ask again in 24 hours")
            } else if !retry {
                Button("Close") { dismiss() }.buttonStyle(ActionStyle(primary:false)).keyboardShortcut(.cancelAction)
            }
            if canInstall {
                Button(retry ? "Try Again" : "Update Now") { install.prepare(version) }
                    .buttonStyle(ActionStyle()).keyboardShortcut(.defaultAction)
            } else {
                Link("Download on GitHub",destination:version.page).buttonStyle(ActionStyle())
            }
        }
    }

    private var download:some View {
        VStack(alignment:.leading,spacing:14) {
            VStack(alignment:.leading,spacing:11) {
                HStack {
                    Text(install.step).font(.headline)
                    Spacer()
                    if let progress = install.progress {
                        Text(progress.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit()
                    } else if brew {
                        Text(install.stage == .fetch ? "Step 2 of 2" : "Step 1 of 2").font(.callout).foregroundStyle(Ink.quiet)
                    }
                }
                ProgressView(value:install.progress).progressViewStyle(.linear)
                if install.received > 0,install.stage == .downloading {
                    let received = ByteCountFormatter.string(fromByteCount:install.received,countStyle:.file)
                    let total = install.expected.map { ByteCountFormatter.string(fromByteCount:$0,countStyle:.file) }
                    Text(received+(total.map { " of "+$0 } ?? "")).font(.callout).foregroundStyle(Ink.quiet).monospacedDigit()
                }
            }.padding(17).surface(12,color:Ink.panel)
            Text("Keep Shurongo open. You can return to this window from the sidebar.")
                .foregroundStyle(Ink.quiet)
            HStack {
                Button("Cancel Download") { install.cancel() }.buttonStyle(.plain).foregroundStyle(Ink.quiet)
                Spacer()
                Button("Keep Working") { dismiss() }.buttonStyle(ActionStyle(primary:false)).keyboardShortcut(.cancelAction)
            }
        }
    }

    private func readyToInstall(_ version:ReleaseVersion) -> some View {
        TimelineView(.periodic(from:.now,by:1)) { _ in
            let blockers = AppDelegate.restartBlockers
            VStack(alignment:.leading,spacing:18) {
                VStack(alignment:.leading,spacing:10) {
                    Label("Shurongo "+version.label+" verified",systemImage:"checkmark.circle.fill")
                        .font(.headline).foregroundStyle(Ink.live)
                    if blockers.isEmpty {
                        Text("Shurongo will close, install the update and reopen.").foregroundStyle(Ink.quiet)
                    } else {
                        Text("Before restarting").font(.headline)
                        ForEach(blockers,id:\.self) { reason in
                            Label(reason,systemImage:"circle").foregroundStyle(Ink.quiet)
                        }
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(17).surface(12,color:Ink.panel)
                HStack(spacing:10) {
                    Button("Discard Download") { install.discard() }.buttonStyle(.plain).foregroundStyle(Ink.quiet)
                    Spacer()
                    Button("Later") { dismiss() }.buttonStyle(ActionStyle(primary:false)).keyboardShortcut(.cancelAction)
                    Button("Install & Restart") {
                        AppDelegate.upgradeOnQuit = true
                        NSApp.terminate(nil)
                    }.buttonStyle(ActionStyle()).disabled(!blockers.isEmpty)
                }
            }
        }
    }

    private func checkFailure(_ reason:String) -> some View {
        VStack(alignment:.leading,spacing:11) {
            Text(reason).fixedSize(horizontal:false,vertical:true)
            if updates.automatic,let next = updates.retryAt {
                Text("Automatic retry after "+next.formatted(date:.omitted,time:.shortened)+" while Shurongo is active.")
                    .font(.callout).foregroundStyle(Ink.quiet)
            }
            if brew { manualUpgrade }
            Link("View releases on GitHub ↗",destination:ReleaseRequest.releases)
        }.frame(maxWidth:.infinity,alignment:.leading).padding(16).surface(12,color:Ink.panel)
    }

    private var manualUpgrade:some View {
        let command = "brew upgrade --cask ponickkhan/tap/shurongo"
        return VStack(alignment:.leading,spacing:7) {
            Text("To update manually, quit Shurongo and run this in Terminal.").font(.callout).foregroundStyle(Ink.quiet)
            HStack {
                Text(verbatim:command).font(.system(size:12,design:.monospaced)).textSelection(.enabled)
                Spacer(minLength:4)
                CopyValueButton(value:command,label:"Copy command",iconOnly:true)
            }.padding(.horizontal,10).padding(.vertical,4).background(Ink.canvas,in:RoundedRectangle(cornerRadius:8))
        }
    }

    private var settings:some View {
        HStack(spacing:10) {
            Toggle("Check automatically",isOn:$updates.automatic).labelsHidden().toggleStyle(.switch).controlSize(.small)
            VStack(alignment:.leading,spacing:3) {
                Text("Check automatically").font(.system(size:13,weight:.medium))
                Text(updates.automatic ? "Daily while Shurongo is active" : "Manual checks only").font(.caption).foregroundStyle(Ink.quiet)
            }
            Spacer()
            if updates.failed || available == nil {
                Button(updates.failed ? "Try Again" : "Check Now") { Task { await updates.check(manual:true) } }
                    .buttonStyle(ActionStyle(primary:!updates.checking)).disabled(updates.checking || updates.installed == nil)
            } else if let checked = updates.checked {
                Text("Checked "+checked.formatted(.relative(presentation:.named))).font(.caption).foregroundStyle(Ink.quiet)
            }
        }
    }
}
