import Foundation

@MainActor func checkActivity() throws {
    let scratch = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at:scratch) }
    let file = scratch.appendingPathComponent("events.json")
    let suite = "activity.tests."+UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite) }
    let log = ActivityLog(file:file,preferences:defaults)
    let host = Host(name:"private-label",address:"private-user@fixture.invalid",port:"2222",keyPath:"/private/private-key")
    let bucket = Location(provider:.s3,account:"private-profile",path:"private-path/",bucket:"test-bucket",endpoint:"https://private-endpoint.invalid",credentials:SessionKeys(access:"private-access",secret:"private-secret",token:"private-token"))
    log.record(.ssh,"Connected",host.logTarget,.success)
    log.record(.files,"Folder listing failed",bucket.logTarget,.failed)
    log.enabled = false
    log.record(.files,"Should be ignored","ignored")
    log.flush()
    let permissions = try fm.attributesOfItem(atPath:file.path)
    precondition(permissions[.posixPermissions] as? Int == 0o600)
    let restored = ActivityLog(file:file,preferences:defaults)
    precondition(!restored.enabled && restored.events.count == 2 && restored.events.last?.target == "fixture.invalid:2222")
    let filtered = restored.events.filter { $0.matches("BUCKET",area:.files,outcome:.failed,since:.distantPast) }
    precondition(filtered.count == 1 && !filtered[0].matches("",area:nil,outcome:nil,since:.distantFuture))
    let exported = try ActivityLog.export(filtered)
    let disk = try Data(contentsOf:file)
    for data in [disk,exported] {
        let string = String(decoding:data,as:UTF8.self)
        precondition(!string.contains("private-") && string.contains("test-bucket"))
    }
    precondition(!String(decoding:exported,as:UTF8.self).contains("fixture.invalid"))
    restored.enabled = true
    restored.record(.ssh,"Connected",host.logTarget,.success)
    restored.clear()
    restored.flush()
    precondition(!fm.fileExists(atPath:file.path) && restored.events.isEmpty)
    let memory = ActivityLog(file:nil)
    for index in 0...ActivityLog.limit { memory.record(.files,"Loaded folder",String(index)) }
    precondition(memory.events.count == ActivityLog.limit && memory.events.last?.target == "1")
    print("PASS activity privacy, permissions, persistence, recording toggle, filters, JSON export, clear and retention")
}
