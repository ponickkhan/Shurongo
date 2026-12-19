import Foundation

@main struct FolderSmoke {
    static func main() throws {
        let scratch = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:scratch,withIntermediateDirectories:false)
        defer { try? fm.removeItem(at:scratch) }
        func folder(_ name:String) throws -> Location {
            let url = scratch.appendingPathComponent(name)
            try fm.createDirectory(at:url,withIntermediateDirectories:false)
            return Location(path:url.path)
        }
        func rejects(_ block:() throws -> Void) {
            do { try block(); fatalError("Unsafe transfer accepted") } catch {}
        }
        var remote = try folder("server")
        remote.provider = .sftp
        remote.account = "fixture.invalid"
        let mac = try folder("Mac"), inbox = try folder("Inbox")
        let root = Entry("Project",true)
        let tree = mac.entering(root.name)
        try mac.makeFolder(root.name)
        try tree.makeFolder("Empty")
        try tree.makeFolder("Data")
        let body = Data(repeating:0x42,count:90_123)
        try body.write(to:URL(fileURLWithPath:tree.child("Data/test.txt")))
        try Data().write(to:URL(fileURLWithPath:tree.child("test.txt")))
        try Data([1]).write(to:URL(fileURLWithPath:tree.child(".env")))
        try fm.createSymbolicLink(atPath:tree.child("loop"),withDestinationPath:tree.path)
        let drop = try FinderBatch([URL(fileURLWithPath:tree.path)],allowFolders:true)
        precondition(drop.files == [root])
        rejects { _ = try FinderBatch([URL(fileURLWithPath:tree.child("loop"))],allowFolders:true) }
        let upload = try FolderManifest.scan(drop.files,from:drop.source,to:remote,control:ListingControl())
        precondition(upload.jobs.count == 5 && upload.folders == 3 && upload.bytes == body.count && upload.excluded == 2)
        precondition(Set(upload.jobs.map(\.id)).count == 5)
        precondition(!fm.fileExists(atPath:remote.child("Project")))
        let session = try SFTP(remote)
        for job in upload.jobs { try job.execute(from:mac,to:remote,session:session) }
        let remoteTree = remote.entering("Project")
        try fm.createSymbolicLink(atPath:remoteTree.child("link"),withDestinationPath:tree.path)
        let download = try FolderManifest.scan([root],from:remote,to:inbox,control:ListingControl())
        precondition(download.excluded == 1 && download.jobs.count == 5)
        for job in download.jobs { try job.execute(from:remote,to:inbox,session:session) }
        let result = inbox.entering("Project")
        let local = try Data(contentsOf:URL(fileURLWithPath:result.child("Data/test.txt")))
        precondition(local == body && LocalVersion(result.child("test.txt"))?.size == 0)
        precondition(fm.fileExists(atPath:result.child("Empty")))
        precondition(getxattr(result.path,"com.apple.quarantine",nil,0,0,XATTR_NOFOLLOW) > 0)
        print("PASS nested OpenSSH SFTP upload and download, empty folder, zero bytes, Finder, links and quarantine")
        let duplicate = try FolderManifest.scan([root],from:remote,to:inbox,control:ListingControl())
        precondition(duplicate.conflicts == 1 && duplicate.jobs.allSatisfy { $0.root.name == "Project copy" })
        let skipped = try FolderManifest.scan([root],from:remote,to:inbox,skipExisting:true,control:ListingControl())
        precondition(skipped.jobs.isEmpty && skipped.excluded == 1)
        let hidden = try FolderManifest.scan([root],from:mac,to:inbox,includeHidden:true,control:ListingControl())
        precondition(hidden.jobs.contains { $0.displayPath == "Project copy/.env" })
        rejects { _ = try FolderManifest.scan([root],from:mac,to:tree,control:ListingControl()) }
        let token = ListingControl()
        rejects {
            _ = try FolderManifest.scan([root],from:mac,to:inbox,control:token) { location in
                if location == tree { token.cancel() }
                return try location.list()
            }
        }
        precondition(!fm.fileExists(atPath:inbox.child("Project copy")))
        try fm.removeItem(atPath:result.child("Data"))
        try fm.createSymbolicLink(atPath:result.child("Data"),withDestinationPath:inbox.path)
        let job = download.jobs.first { $0.displayPath == "Project/Data/test.txt" }!
        rejects { try job.execute(from:remote,to:inbox,session:session) }
        precondition(!fm.fileExists(atPath:inbox.child("test.txt")))
        print("PASS conflict choices, dotfiles, cancelled review, recursive destination and replaced parent")
        let cloud = try Location.s3("s3://example-bucket/Team/",credentials:SessionKeys(access:"fixture-id",secret:"fixture-only"))
        var pages = 0
        let client = try S3Client(cloud) { request,_ in
            let query = URLComponents(url:request.url!,resolvingAgainstBaseURL:false)!.queryItems!
            let prefix = query.first { $0.name == "prefix" }!.value!
            pages += 1
            let xml:String
            if prefix == "Team/Project/Empty/" { xml = "<Contents><Key>\(prefix)</Key><Size>0</Size></Contents>" }
            else if query.contains(URLQueryItem(name:"continuation-token",value:"next")) {
                xml = "<Contents><Key>\(prefix)file</Key><Size>17</Size></Contents>"
            } else {
                xml = "<CommonPrefixes><Prefix>\(prefix)Empty/</Prefix></CommonPrefixes><NextContinuationToken>next</NextContinuationToken>"
            }
            return AWSReply(status:200,data:Data("<ListBucketResult>\(xml)</ListBucketResult>".utf8),region:nil,tag:nil)
        }
        let cloudPlan = try FolderManifest.scan([root],from:cloud,to:inbox,control:ListingControl()) {
            $0.provider == .local ? [] : try client.list($0.path)
        }
        precondition(cloudPlan.jobs.count == 3 && cloudPlan.bytes == 17 && pages == 3)
        let putPlan = try FolderManifest.scan([root],from:mac,to:cloud,control:ListingControl()) {
            $0.provider == .s3 ? [] : try $0.list()
        }
        precondition(putPlan.jobs.map(\.displayPath).contains("Project/Data/test.txt") && putPlan.folders == 3)
        for names in [[".."],["a/b"],["A","a"],["café","cafe\u{301}"]] {
            rejects {
                _ = try FolderManifest.scan([root],from:cloud,to:inbox,control:ListingControl()) {
                    $0.provider == .local ? [] : names.map { Entry($0,false) }
                }
            }
        }
        print("PASS paginated S3 review, marker, upload plan, unsafe names, case and Unicode collisions")
        var endpoint = cloud
        endpoint.endpoint = "https://folders.invalid"
        var objects = [String:Data]()
        S3Client.fixtureTransport = { request,output in
            let key = String(request.url!.absoluteString.dropFirst("https://folders.invalid/example-bucket/".count))
            if request.httpMethod == "PUT" {
                precondition(request.value(forHTTPHeaderField:"If-None-Match") == "*" && objects[key] == nil)
                objects[key] = request.httpBody ?? Data()
            } else if let output,let payload = objects[key] {
                try payload.write(to:output)
            } else { fatalError("Unexpected S3 request") }
            return AWSReply(status:200,data:Data(),region:nil,tag:nil)
        }
        defer { S3Client.fixtureTransport = nil }
        for job in putPlan.jobs { try job.execute(from:mac,to:endpoint) }
        precondition(objects["Team/Project/Empty/"] == Data() && objects["Team/Project/Data/test.txt"] == body)
        let restore = try folder("Restored")
        for job in putPlan.jobs { try job.execute(from:endpoint,to:restore) }
        let restored = try Data(contentsOf:URL(fileURLWithPath:restore.child("Project/Data/test.txt")))
        precondition(restored == body && fm.fileExists(atPath:restore.child("Project/Empty")))
        print("PASS signed S3 fixture PUT and GET with relative keys, empty markers and byte comparison")
    }
}
