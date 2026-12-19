#if OLONGHON_LAB || OLONGHON_WORKSPACE
import AppKit
import Darwin

enum LabError: Error { case client, invalid, launch, service }

private struct LabTarget: Codable, Equatable {
    let Project, Kind, ID, Revision, Capability: String
    static let restart = LabTarget(Project:"north",Kind:"worker",ID:"sync",Revision:"r1",Capability:"worker.restart")
    static let scope = [
        LabTarget(Project:"north", Kind:"server", ID:"app", Revision:"r1", Capability:"server.health"),
        LabTarget(Project:"north", Kind:"log", ID:"sync-errors", Revision:"r2", Capability:"logs.search"),
        LabTarget(Project:"north", Kind:"view", ID:"diagnostics", Revision:"r3", Capability:"jobs.history")
    ]
}
private struct LabRequest: Decodable {
    let ID: Int
    let Scope: [LabTarget]?
    let Target: LabTarget?
    let Authorize: LabTarget?
    let Key: String?
}
private struct LabBinding: Encodable { let Actor, Client, Project, Revision: String }
struct RecoveryGrant: Encodable {
    let Run, Health, Restart: String
    let Confirmed: Bool
}
private struct LabReply: Encodable {
    let ID: Int
    let Approved: Bool
    let Binding: LabBinding?
    let Rows: [[String:String]]?
    var Capabilities: [String]?
    var Recovery: RecoveryGrant?
}

#if OLONGHON_LAB
@main
#endif
enum InvestigationLab {
    #if OLONGHON_LAB
    @MainActor static func main() {
        signal(SIGPIPE, SIG_IGN)
        let args = CommandLine.arguments
        #if OLONGHON_DIALOG_TEST
        guard args.count == 4, ["test-allow","test-deny"].contains(args[3]) else { exit(2) }
        #else
        guard args.count == 3 else { exit(2) }
        #endif
        guard args[1] == "--investigate", args[2].hasPrefix("/"),
              let client = try? InvestigationClient.current() else {
            fputs("Shurongo requires a verified Claude Code or Codex parent.\n",stderr)
            exit(3)
        }
        let folder = URL(fileURLWithPath:args[2], isDirectory:true)
        // A launch consumes a fresh directory. Never reopen a previous session.
        guard mkdir(folder.path, 0o700) == 0 else { exit(4) }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let project = Project(name:"North · disposable lab")
        let gate = SessionGate()
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.screensDidSleepNotification] {
            workspace.addObserver(forName:name, object:nil, queue:.main) { _ in gate.end() }
        }
        DistributedNotificationCenter.default().addObserver(forName:NSNotification.Name("com.apple.screenIsLocked"),
            object:nil, queue:.main) { _ in gate.end() }
        let accepted = InvestigationApproval.present(client, project:project, folder:folder)
        let decision = ["client":client.kind.rawValue, "decision":accepted ? "allowed":"denied",
                        "project":project.id.uuidString, "verification":"signed-parent"]
        do { try JSONEncoder().encode(decision).write(to:folder.appendingPathComponent("decision.json"),options:.withoutOverwriting) }
        catch { exit(4) }
        guard accepted, gate.live else { exit(5) }

        signal(SIGTERM, SIG_IGN)
        let termination = DispatchSource.makeSignalSource(signal:SIGTERM, queue:.global())
        termination.setEventHandler { gate.end() }
        termination.resume()
        let timer = Timer.scheduledTimer(withTimeInterval:0.5, repeats:true) { _ in
            if getppid() != client.pid { gate.end() }
        }
        DispatchQueue.global().async {
            do {
                try run(project, client, folder, gate)
                exit(0)
            } catch {
                fputs("Shurongo investigation stopped.\n",stderr)
                exit(6)
            }
        }
        withExtendedLifetime((termination,timer)) { app.run() }
        gate.end()
    }

    #endif
    static func run(_ chosen:Project, _ client:InvestigationClient, _ folder:URL, _ gate:SessionGate,
                    transport:Int32? = nil, capabilities:[String]? = nil, recovery: RecoveryGrant? = nil,
                    authorize: ((String)->Bool)? = nil, progress: @escaping (String) -> Void = { _ in }) throws {
        guard gate.live, try client.revalidate() else { throw LabError.client }
        let names = capabilities ?? LabTarget.scope.map(\.Capability)
        guard authorize == nil || (recovery == nil && capabilities != nil), !names.isEmpty, Set(names).count == names.count,
              (recovery == nil ? Set(names).isSubset(of:Set(LabTarget.scope.map(\.Capability))) : names == ["server.health","worker.restart"]),
              (transport == nil) == (capabilities == nil) else { throw LabError.invalid }
        let service = try InvestigationService()
        defer { try? service.finish(folder) }
        var project = Project(id:chosen.id,name:"North · disposable lab")
        let revision = try service.start(project:&project,recovery:recovery != nil)
        let binding = LabBinding(Actor:"uid-\(client.uid)", Client:client.label,
                                 Project:project.id.uuidString, Revision:revision)
        var pair = [Int32](repeating:-1,count:2)
        guard socketpair(AF_UNIX,SOCK_STREAM,0,&pair) == 0 else { throw LabError.launch }
        defer { gate.end(); close(pair[0]) }
        let child: pid_t
        do {
            defer { close(pair[1]) }
            try gate.attach(pair[0])
            child = try launch(pair[1],folder.appendingPathComponent("audit").path,transport,recovery != nil,authorize != nil)
        }
        var status: Int32 = 0
        do {
            try serve(pair[0],service,client,project,binding,gate,folder,capabilities,recovery,authorize,progress)
        } catch {
            gate.end()
            kill(child,SIGTERM)
            waitpid(child,&status,0)
            throw error
        }
        guard waitpid(child,&status,0) == child, status == 0 else { throw LabError.invalid }
    }

    private static func serve(_ fd:Int32, _ service:InvestigationService, _ client:InvestigationClient,
                              _ project:Project, _ binding:LabBinding, _ gate:SessionGate, _ folder:URL, _ capabilities:[String]?, _ recovery:RecoveryGrant?,
                              _ authorize:((String)->Bool)?, _ progress:(String)->Void) throws {
        let channel = FileHandle(fileDescriptor:fd,closeOnDealloc:false)
        var frame = Data()
        var buffer = [UInt8](repeating:0,count:4096)
        var remaining = Set(capabilities ?? LabTarget.scope.map(\.Capability))
        let steps = ["worker.preflight","worker.restart","worker.verify"]
        var pending: LabTarget?
        var pinnedKey: String?
        var id = 1
        while true {
            let n = Darwin.read(fd,&buffer,4096)
            if n == 0 { break }
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { throw LabError.invalid }
            frame.append(contentsOf:buffer.prefix(n))
            guard frame.count <= 8192 else { throw LabError.invalid }
            guard frame.last == 10 else { continue }
            let request = try JSONDecoder().decode(LabRequest.self,from:frame)
            frame.removeAll(keepingCapacity:true)
            guard gate.live, request.ID == id, try client.revalidate() else { throw LabError.client }
            guard request.Authorize == nil || (id > 1 && authorize != nil && request.Target == nil) else { throw LabError.invalid }
            let reply: LabReply
            if id == 1 {
                guard request.Scope == (recovery == nil ? LabTarget.scope : [.restart]), request.Target == nil, request.Key == nil else { throw LabError.invalid }
                reply = LabReply(ID:id,Approved:true,Binding:binding,Rows:nil,Capabilities:capabilities,Recovery:recovery)
            } else if recovery != nil {
                guard steps.indices.contains(id-2), let key = request.Key,
                      pinnedKey == nil || key == pinnedKey, request.Scope == nil, let t = request.Target,
                      t.Project == binding.Project, t.Revision == binding.Revision, t.ID == "sync",
                      t.Kind == "worker", t.Capability == steps[id-2] else { throw LabError.invalid }
                pinnedKey = key
                // Recheck project, permissions, revocation and client identity before every dispatch.
                progress("before." + t.Capability)
                guard gate.live, try client.revalidate() else { throw LabError.client }
                let rows: [[String:String]]
                do {
                    rows = try service.recover(t.Capability,key:key,project:project,gate:gate)
                    #if OLONGHON_WORKSPACE && OLONGHON_DIALOG_TEST
                    if t.Capability == "worker.restart",
                       DispatchQueue.main.sync(execute:{ WorkspaceTest.trial.name == "restart-lost-reply" }) {
                        throw LabError.service
                    }
                    #endif
                } catch {
                    guard t.Capability == "worker.restart", gate.live else { throw error }
                    // The operation may have reached the appliance. Allow readback only.
                    progress("worker.unknown")
                    reply = LabReply(ID:id,Approved:false,Binding:nil,Rows:[["dispatch":"unknown"]])
                    try send(reply,gate,client,channel)
                    id += 1
                    continue
                }
                switch t.Capability {
                case "worker.preflight":
                    guard rows == [["worker":"offline","starts":"0"]] else { throw LabError.invalid }
                case "worker.restart":
                    guard rows == [["dispatch":"accepted"]] else { throw LabError.invalid }
                default:
                    guard rows == [["worker":"online","starts":"1","probes":"2","key":key]] else { throw LabError.invalid }
                    try service.finish(folder)
                }
                progress(t.Capability)
                reply = LabReply(ID:id,Approved:false,Binding:nil,Rows:rows)
            } else {
                guard request.Key == nil, request.Scope == nil, let t = request.Authorize ?? request.Target, remaining.contains(t.Capability),
                      t.Project == binding.Project, t.Revision == binding.Revision,
                      LabTarget.scope.contains(where:{ $0.Kind == t.Kind && $0.ID == t.ID && $0.Capability == t.Capability })
                else { throw LabError.invalid }
                if let authorize, request.Authorize != nil {
                    guard pending == nil else { throw LabError.invalid }
                    let allowed = authorize(t.Capability)
                    if allowed { pending = t } else { remaining.removeAll() }
                    try send(LabReply(ID:id,Approved:allowed,Binding:nil,Rows:nil),gate,client,channel)
                    id += 1
                    continue
                }
                guard authorize == nil || pending == t else { throw LabError.invalid }
                pending = nil
                remaining.remove(t.Capability)
                let rows = try service.read(t.Capability,project:project,gate:gate)
                progress(t.Capability)
                // Finish before delivery. Some clients terminate the entire process
                // group immediately after receiving the last permitted result.
                if remaining.isEmpty { try service.finish(folder) }
                reply = LabReply(ID:id,Approved:false,Binding:nil,Rows:rows)
            }
            try send(reply,gate,client,channel)
            id += 1
        }
        guard id > 1, frame.isEmpty else { throw LabError.invalid }
    }

    private static func send(_ reply:LabReply,_ gate:SessionGate,_ client:InvestigationClient,_ channel:FileHandle) throws {
        guard gate.live, try client.revalidate() else { throw LabError.client }
        var data = try JSONEncoder().encode(reply)
        data.append(10)
        try gate.deliver(data,to:channel)
    }

    static func launch(_ socket: Int32, _ audit: String, _ transport:Int32?, _ recovery:Bool, _ dynamic:Bool, workflow:Bool = false) throws -> pid_t {
        guard let helper = Bundle.main.url(forAuxiliaryExecutable: workflow ? "olonghon-mcp" : "policy-mcp") else { throw LabError.launch }
        var actions: posix_spawn_file_actions_t?
        var attr: posix_spawnattr_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { throw LabError.launch }
        defer { posix_spawn_file_actions_destroy(&actions) }
        guard posix_spawnattr_init(&attr) == 0 else { throw LabError.launch }
        defer { posix_spawnattr_destroy(&attr) }
        guard posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT)) == 0,
              posix_spawn_file_actions_adddup2(&actions, transport ?? 0, 0) == 0,
              posix_spawn_file_actions_adddup2(&actions, transport ?? 1, 1) == 0,
              posix_spawn_file_actions_addinherit_np(&actions, 2) == 0,
              posix_spawn_file_actions_adddup2(&actions, socket, 3) == 0 else { throw LabError.launch }
        var child: pid_t = 0
        let args: [UnsafeMutablePointer<CChar>?] = workflow ? [strdup(helper.path),strdup(transport == nil ? "chat" : "host"),nil] : [strdup(helper.path), strdup(dynamic ? "shurongo-dynamic" : recovery ? "shurongo-recovery" : transport == nil ? "shurongo-lab" : "shurongo-scoped"), strdup(audit), nil]
        defer { for arg in args { free(arg) } }
        let environment: [UnsafeMutablePointer<CChar>?] = [nil]
        guard posix_spawn(&child, helper.path, &actions, &attr, args, environment) == 0 else { throw LabError.launch }
        return child
    }

}

final class SessionGate: @unchecked Sendable {
    private let lock = NSLock()
    private var socket: Int32?
    private var ended = false
    var live: Bool { lock.withLock { !ended } }
    func attach(_ fd:Int32) throws {
        try lock.withLock {
            guard !ended else { throw LabError.invalid }
            socket = fd
        }
    }
    // Revocation and the start of an SSH request share a single boundary.
    func dispatch(_ process: Process) throws {
        try lock.withLock {
            guard !ended, socket != nil else { throw LabError.invalid }
            try process.run()
        }
    }
    func deliver(_ data:Data, to channel:FileHandle) throws {
        try lock.withLock {
            guard !ended, socket == channel.fileDescriptor else { throw LabError.invalid }
            try channel.write(contentsOf:data)
        }
    }
    func end() {
        lock.withLock {
            ended = true
            if let fd = socket { shutdown(fd,SHUT_RDWR); socket = nil }
        }
    }
}
#endif
