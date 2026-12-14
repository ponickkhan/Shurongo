import SwiftUI

enum ProbeTarget {
    case ssh(Host)
    case files(Location,password:String,savedID:UUID?)
    var label:String {
        switch self {
        case .ssh(let host): return host.endpointID.trimmingCharacters(in:CharacterSet(charactersIn:":"))
        case .files(let location,_,_): return location.label
        }
    }
}

struct TestConnectionButton:View {
    let target:() throws -> ProbeTarget
    @State private var presented = false
    var body:some View {
        Button("Test connection") { presented = true }
            .buttonStyle(ActionStyle(primary:false))
            .sheet(isPresented:$presented) { ConnectionTest(target:target) }
    }
}

private struct ConnectionTest:View {
    @Environment(\.dismiss) private var dismiss
    let target:() throws -> ProbeTarget
    @State private var link:FileLink?
    @State private var control = ListingControl()
    @State private var label = ""
    @State private var status = "Checking settings…"
    @State private var finished = false
    @State private var failed = false
    @State private var attempt = UUID()

    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            Text("Test connection").font(.title2.bold())
            if !label.isEmpty { Text(label).lineLimit(2).truncationMode(.middle).foregroundStyle(Ink.quiet) }
            if let run = link?.run, run.phase == .starting && run.needsReply {
                ScrollView { SSHStatus(run:run,compact:true).id(run.id) }.frame(height:200)
            } else {
                HStack(alignment:.top,spacing:10) {
                    if finished {
                        Image(systemName:failed ? "exclamationmark.circle" : "checkmark.circle.fill")
                            .foregroundStyle(failed ? Ink.warning : Ink.live)
                    } else { ProgressView().controlSize(.small) }
                    Text(status).fixedSize(horizontal:false,vertical:true).lineLimit(8).textSelection(.enabled)
                }
            }
            HStack {
                if failed { Button("Try again") { attempt = UUID() } }
                Spacer()
                Button(finished ? "Done" : "Cancel") { dismiss() }.buttonStyle(ActionStyle(primary:finished))
                    .keyboardShortcut(.cancelAction)
            }
        }.padding(24).frame(width:450).formSurface()
        .task(id:attempt) { await check() }
        .onDisappear { control.cancel(); link?.run.stop() }
    }

    @MainActor private func check() async {
        let listing = ListingControl()
        control = listing
        failed = false
        finished = false
        defer { link?.run.stop(); link = nil; listing.cancel(); finished = true }
        do {
            let destination = try target()
            label = destination.label
            switch destination {
            case .ssh(let host):
                try await authenticate(FileLink(host))
                status = "SSH login succeeded. No shell or tunnel was opened."
            case .files(var location,let password,let savedID):
                if location.provider == .s3 {
                    status = "Checking listing access…"
                    let request = location
                    try await Task.detached {
                        var storage = request
                        if let savedID { storage.credentials = try VaultKeychain.read(savedID,for:storage) }
                        try S3Client(storage,control:listing.network).checkFolder(storage.path)
                    }.value
                    status = "S3 accepted the listing request."
                } else {
                    let host = Host(address:location.account,port:location.sftpPort.map(String.init) ?? "",identityID:location.identityID)
                    let secret = try savedID.map { try SFTPKeychain.read($0,host:host) } ?? password
                    let session = try FileLink(host,auth:location.passwordLogin == true ? .password(nil) : .ssh,password:secret)
                    try await authenticate(session)
                    location.fileLink = session
                    status = "Opening the SFTP folder…"
                    let folder = location
                    try await Task.detached { try SFTP(folder,listing:listing).checkFolder(folder.path) }.value
                    status = "SFTP login succeeded and the folder opened."
                }
            }
        } catch {
            failed = true
            status = String(error.localizedDescription.suffix(800))
        }
    }
    @MainActor private func authenticate(_ session:FileLink) async throws {
        link = session
        status = "Signing in…"
        while session.run.phase == .starting { try await Task.sleep(for:.milliseconds(100)) }
        try Task.checkCancellation()
        guard session.run.phase == .running else {
            throw Failure(session.run.message.isEmpty ? "Sign-in cancelled." : session.run.message)
        }
    }
}
