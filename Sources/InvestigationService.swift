#if OLONGHON_LAB || OLONGHON_WORKSPACE
import Foundation
import CryptoKit

// All resources are freshly created for this one approval. Never load a saved
// ProjectCatalog, SSH agent, user ssh_config, password or Keychain item.
final class InvestigationService {
    let folder: URL
    let server = Process()
    private let input = Pipe(), output = Pipe()
    private var catalog: ProjectCatalog?
    private var link: ProjectLink?
    private var key = Data(), known = Data()
    private var hosts: String { folder.appendingPathComponent("known_hosts").path }
    private var identity: String { folder.appendingPathComponent("identity").path }

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("shurongo-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions:0o700])
    }
    private var recovery = false
    func start(project: inout Project, recovery: Bool = false) throws -> String {
        guard let executable = Bundle.main.url(forAuxiliaryExecutable: "lab-ssh") else { throw LabError.launch }
        server.executableURL = executable
        self.recovery = recovery
        server.arguments = [folder.path] + (recovery ? ["--recovery"] : [])
        server.environment = [:]
        server.standardInput = input
        server.standardOutput = output
        server.standardError = FileHandle.nullDevice
        try server.run()
        var port = Data()
        let handle = output.fileHandleForReading
        var descriptor = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
        guard poll(&descriptor, 1, 5000) > 0 else { throw LabError.service }
        while let byte = try handle.read(upToCount: 1)?.first, byte != 10 {
            port.append(byte)
            guard port.count <= 5 else { throw LabError.service }
        }
        guard let p = UInt16(String(decoding: port, as: UTF8.self)), p > 1023 else { throw LabError.service }
        let host = Host(name: "North lab", address:"investigator@127.0.0.1", port:String(p),
                        keyPath:identity, environment:.local)
        let snapshot = ProjectLink.ssh(host)
        link = snapshot
        catalog = ProjectCatalog(hosts:[host], files:[], tunnels:[])
        project.terminals = [.ssh(snapshot)]
        key = try SSHIdentity.digest(identity)
        known = try SSHIdentity.digest(hosts)
        guard project.valid else { throw LabError.invalid }
        return SHA256.hash(data:snapshot.fingerprint + key + known).map { String(format:"%02x", $0) }.joined()
    }

    func read(_ operation: String, project: Project, gate:SessionGate? = nil) throws -> [[String:String]] {
        guard !recovery, ["server.health","logs.search","jobs.history"].contains(operation) else { throw LabError.invalid }
        return try perform(operation,project:project,gate:gate)
    }

    func recover(_ step:String, key:String, project:Project, gate:SessionGate) throws -> [[String:String]] {
        guard recovery, ["worker.preflight","worker.restart","worker.verify"].contains(step),
              key.utf8.count == 64, key.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else { throw LabError.invalid }
        return try perform(step == "worker.restart" ? step+" "+key : step,project:project,gate:gate)
    }

    private func perform(_ operation:String, project:Project, gate:SessionGate? = nil) throws -> [[String:String]] {
        guard server.isRunning, let link, project.terminals == [.ssh(link)],
              let host = catalog?.host(link), host.environment == .local,
              host.address == "investigator@127.0.0.1", host.forwarding == nil,
              try SSHIdentity.digest(identity) == key, try SSHIdentity.digest(hosts) == known else {
            throw LabError.invalid
        }
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath:"/usr/bin/ssh")
        process.environment = ["SSH_ASKPASS_REQUIRE":"never","LC_ALL":"C"]
        process.arguments = ["-F","/dev/null","-T","-n","-oBatchMode=yes","-oIdentityAgent=none",
            "-oConnectTimeout=2","-oStrictHostKeyChecking=yes","-oGlobalKnownHostsFile=/dev/null",
            "-oUserKnownHostsFile=" + hosts,"-oUpdateHostKeys=no","-oClearAllForwardings=yes",
            "-oForwardAgent=no","-oControlMaster=no","-oPasswordAuthentication=no",
            "-oKbdInteractiveAuthentication=no","-oPreferredAuthentications=publickey",
            "-p",host.port] + (try SSHIdentity.fileOptions(identity)) + [host.address, operation]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        if let gate { try gate.dispatch(process) } else { try process.run() }
        DispatchQueue.global().asyncAfter(deadline:.now()+2.5) {
            if process.isRunning { process.terminate() }
        }
        defer { if process.isRunning { process.terminate() } }
        let data = try pipe.fileHandleForReading.read(upToCount:4097) ?? Data()
        guard data.count <= 4096 else { throw LabError.invalid }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw LabError.service }
        return try JSONDecoder().decode([[String:String]].self, from:data)
    }

    private var closed = false
    func finish(_ results: URL) throws {
        guard !closed else { return }
        closed = true
        let reads = try close()
        guard !FileManager.default.fileExists(atPath:folder.path) else { throw LabError.service }
        try JSONEncoder().encode(reads).write(to:results.appendingPathComponent("ssh-reads.json"),options:.atomic)
    }
    private func close() throws -> [String] {
        defer { try? FileManager.default.removeItem(at:folder) }
        try? input.fileHandleForWriting.close()
        guard server.processIdentifier > 0 else { return [] }
        if server.isRunning {
            DispatchQueue.global().asyncAfter(deadline:.now()+1) { [server] in
                if server.isRunning { server.terminate() }
            }
        }
        server.waitUntilExit()
        let data = try output.fileHandleForReading.readToEnd() ?? Data()
        guard server.terminationStatus == 0 else { throw LabError.service }
        return String(decoding:data,as:UTF8.self).split(separator:"\n").map(String.init)
    }
}
#endif
