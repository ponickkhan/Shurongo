import SwiftUI

struct FolderReview:View {
    @State var plan:TransferPlan
    let queued:Bool
    let reserved:(Location)->[Entry]
    let confirm:(TransferPlan,[CopyItem])->Void
    @Environment(\.dismiss) private var dismiss
    @State private var includeHidden = false
    @State private var skip = false
    @State private var scan:ListingControl?
    @State private var result:FolderManifest?
    @State private var issue:String?

    @MainActor private func review() {
        scan?.cancel()
        let token = ListingControl(), route = plan
        let names = reserved(route.to), hidden = includeHidden, skipping = skip
        scan = token
        result = nil
        issue = nil
        Task {
            defer { if scan === token { scan = nil } }
            do {
                let manifest = try await Task.detached(priority:.userInitiated) {
                    try FolderManifest.scan(route.items,from:route.from,to:route.to,reserved:names,
                                            includeHidden:hidden,skipExisting:skipping,control:token)
                }.value
                guard scan === token else { return }
                result = manifest
            } catch {
                if scan === token { issue = error.localizedDescription }
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath:plan.to.path)
        guard panel.runModal() == .OK,let url = panel.url else { return }
        plan.to = Location(path:url.path)
        skip = false
        review()
    }

    var body:some View {
        let title = plan.verb + (plan.items.count == 1 ? " folder" : " \(plan.items.count) items")
        let size = result.map { ($0.unknownSizes == 0 ? "" : "At least ") + formattedBytes($0.bytes) }
        VStack(alignment:.leading,spacing:14) {
            TransferSummary(plan:plan,title:title,size:size,changeFolder:plan.verb == "Download" ? chooseFolder : nil)
            if let result {
                VStack(spacing:8) {
                    HStack {
                        let files = result.jobs.count - result.folders
                        Text("\(files) \(files == 1 ? "file" : "files")  ·  \(result.folders) \(result.folders == 1 ? "folder" : "folders")")
                        Spacer()
                        if result.excluded > 0 { Text("\(result.excluded) skipped").foregroundStyle(Ink.quiet) }
                    }.font(.callout.weight(.medium)).monospacedDigit()
                    TransferPreview(jobs:result.jobs)
                }
                if result.conflicts > 0 {
                    HStack {
                        Text("\(result.conflicts) already at destination")
                        Spacer()
                        ChoiceStrip("Existing items",$skip,[false,true]) { $0 ? "Skip existing" : "Keep both" }
                            .frame(width:222).onChange(of:skip) { _,_ in review() }
                    }.help("Keeping both renames matching folders. Skipping a folder skips its contents.")
                }
            } else if let issue {
                Text(issue.safeDisplay).foregroundStyle(Ink.warning).fixedSize(horizontal:false,vertical:true)
                Button("Try again",action:review)
            } else {
                HStack(spacing:10) {
                    ProgressView().controlSize(.small)
                    Text("Checking folders and file sizes…").foregroundStyle(Ink.quiet)
                }.frame(maxWidth:.infinity,minHeight:124).surface(11)
            }
            Divider()
            HStack(spacing:10) {
                Toggle("Include hidden items",isOn:$includeHidden).toggleStyle(.checkbox)
                    .help("Include dotfiles such as .env and .git. Links are always skipped.")
                    .onChange(of:includeHidden) { _,_ in review() }
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(ActionStyle(primary:false)).keyboardShortcut(.cancelAction)
                Button(queued ? "Add to queue" : plan.verb) {
                    guard let result,!result.jobs.isEmpty else { return }
                    dismiss()
                    confirm(plan,result.jobs)
                }.buttonStyle(ActionStyle()).keyboardShortcut(.defaultAction).disabled(result?.jobs.isEmpty != false)
            }
            if includeHidden && plan.from.provider == .local {
                Label("Check for private files such as .env before sending.",systemImage:"eye")
                    .font(.callout).foregroundStyle(Ink.warning)
            }
        }.padding(22).frame(width:528).formSurface()
        .onAppear { review() }
        .onDisappear { scan?.cancel(); scan = nil }
    }
}
