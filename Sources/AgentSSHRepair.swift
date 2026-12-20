#if OLONGHON_WORKSPACE
import SwiftUI

struct AgentSSHProblem: Equatable, Identifiable {
    let link: ProjectLink
    let host: Host?
    let reason: String
    var id: UUID { link.id }
    var title: String { host?.title ?? link.name }

    static func requirements(_ host:Host, identities:Set<UUID>) -> [String] {
        var reasons = [String]()
        if host.environment == nil { reasons.append("Choose an environment.") }
        if let id = host.identityID {
            if !identities.contains(id) { reasons.append("The saved SSH key was removed. Choose another key.") }
        } else if host.keyPath?.isEmpty != false {
            reasons.append("Choose an SSH key that works without a prompt.")
        } else if let path = host.keyPath, (try? SSHIdentity.fileOptions(path)) == nil {
            reasons.append("Choose a valid SSH key file.")
        }
        if host.forwarding != nil { reasons.append("Port forwarding is attached. Remove it or choose another host in the project.") }
        if (try? checkHost(host.address)) == nil { reasons.append("Correct the SSH address.") }
        if !host.port.isEmpty && (UInt16(host.port) ?? 0) == 0 { reasons.append("Use a port from 1 to 65535.") }
        return reasons
    }
}

struct AgentSSHRepairs: View {
    let project:Project
    let problems:[AgentSSHProblem]
    @EnvironmentObject private var tabs:Tabs
    @ObservedObject private var model = WorkspaceInvestigation.shared
    private struct Edit:Identifiable {
        let problem:AgentSSHProblem
        let project:Project
        var id:UUID { problem.id }
    }
    @State private var repair:Edit?

    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            ForEach(problems) { problem in
                HStack(alignment:.top,spacing:10) {
                    Image(systemName:"exclamationmark.circle").foregroundStyle(Ink.warning).padding(.top,2)
                    VStack(alignment:.leading,spacing:4) {
                        Text(problem.title).fontWeight(.medium).lineLimit(2)
                        Text(problem.reason).font(.callout).foregroundStyle(Ink.quiet)
                            .fixedSize(horizontal:false,vertical:true)
                    }
                    Spacer(minLength:0)
                    Button(problem.host == nil ? "Edit project…" : "Fix connection…") {
                        if problem.host == nil { tabs.editingProject = project }
                        else { repair = Edit(problem:problem,project:project) }
                    }.buttonStyle(AgentButtonStyle(quiet:true)).fixedSize()
                        .accessibilityLabel("Fix SSH connection for "+problem.title)
                }.padding(12)
                if problem.id != problems.last?.id { Divider() }
            }
        }.directoryPanel().disabled(model.busy)
            .sheet(item:$repair) { edit in
                if let host = edit.problem.host {
                    HostEditor(draft:host,existing:true,copying:false,groups:Array(Set(Host.saved().map(\.group))).sorted(),
                               agentRepair:true) { updated in
                        guard !model.busy else { throw Failure("Wait for the current agent request to finish.") }
                        let next = try tabs.projectStore.repairAgentSSH(edit.problem,project:edit.project,updated:updated)
                        tabs.applyOpeningLayout(next)
                        ActivityLog.shared.record(.hosts,"Updated project SSH connection",updated.logTarget,.success)
                    }.environmentObject(tabs)
                }
            }
    }
}
#endif
