import Foundation

// Keep paths as components until the provider joins them. Every directory in
// the manifest is created exclusively before any of its children can run.
struct FolderManifest {
    let jobs:[CopyItem]
    let conflicts:Int
    let excluded:Int
    let bytes:Int64
    let unknownSizes:Int
    let folders:Int

    static func scan(_ roots:[Entry],from source:Location,to destination:Location,
                     reserved:[Entry] = [],includeHidden:Bool = false,skipExisting:Bool = false,
                     control:ListingControl,listing:((Location) throws -> [Entry])? = nil) throws -> FolderManifest {
        try control.network.checkpoint()
        guard source.acceptsFiles,destination.acceptsFiles else { throw Failure("Open an S3 bucket first.") }
        guard source.provider == .local || destination.provider == .local else {
            throw Failure("Choose a folder on this Mac for one side of the transfer.")
        }
        control.reviewingTree = true
        let remote = source.provider == .sftp ? source : destination
        let session = remote.provider == .sftp ? try SFTP(remote,listing:control) : nil
        func list(_ location:Location) throws -> [Entry] {
            if let listing { return try listing(location) }
            return try location.list(control:control,hidden:includeHidden || location == destination,session:session)
        }
        func folded(_ name:String) -> String {
            name.precomposedStringWithCanonicalMapping.folding(options:.caseInsensitive,locale:Locale(identifier:"en_US_POSIX"))
        }
        let taken = Set((try list(destination) + reserved).map { folded($0.name) })
        control.excluded = 0
        var names = taken.union(roots.map { folded($0.name) })
        var conflicts = 0, excluded = 0, unknown = 0, bytes:Int64 = 0
        var directories = [CopyItem](), files = [CopyItem]()
        func append(_ rows:[Entry],parents:[String],targets:[String]) throws {
            guard parents.count <= 128 else { throw Failure("This folder is too deep. Select a smaller subtree.") }
            var siblings = Set<String>()
            let dest = targets.reduce(destination) { $0.entering($1) }
            for row in rows {
                try control.network.checkpoint()
                try validateName(row.name)
                if !includeHidden && !parents.isEmpty && row.name.hasPrefix(".") {
                    excluded += 1
                    continue
                }
                guard siblings.insert(folded(row.name)).inserted else {
                    throw Failure("Two items map to the same name, “\(row.name.safeDisplay)”. Rename one before copying.")
                }
                var name = row.name
                if parents.isEmpty && taken.contains(folded(name)) {
                    conflicts += 1
                    if skipExisting { excluded += 1; continue }
                    let ext = row.folder ? "" : (name as NSString).pathExtension
                    let base = ext.isEmpty ? name : (name as NSString).deletingPathExtension
                    var index = 1
                    repeat {
                        name = base + (index == 1 ? " copy" : " copy \(index)") + (ext.isEmpty ? "" : "." + ext)
                        index += 1
                    } while names.contains(folded(name))
                    names.insert(folded(name))
                }
                if row.folder { try dest.validateFolder(name,allowHidden:true) }
                if dest.provider == .s3 && dest.child(name).utf8.count > 1024 { throw Failure("An S3 key exceeds 1,024 bytes.") }
                if dest.provider == .local && (name.utf8.count > NAME_MAX || dest.child(name).utf8.count >= PATH_MAX) {
                    throw Failure("A path is too long for this Mac. Choose a shorter destination.")
                }
                guard files.count + directories.count < 100_000 else {
                    throw Failure("Review up to 100,000 items at once. Select fewer folders.")
                }
                let job = CopyItem(entry:row,target:name,sourceParents:parents,targetParents:targets)
                if row.folder { directories.append(job) }
                else {
                    if let size = row.size {
                        guard size >= 0,size <= Int64.max - bytes else { throw Failure("Invalid transfer size.") }
                        bytes += size
                    } else { unknown += 1 }
                    files.append(job)
                }
            }
        }
        try append(roots,parents:[],targets:[])
        var index = 0
        while index < directories.count {
            try control.network.checkpoint()
            let job = directories[index]
            let path = job.sourceParents + [job.entry.name]
            let folder = try source.checkedFolder(path,session:session)
            if path.count == 1, source.provider == .local, destination.provider == .local {
                let root = URL(fileURLWithPath:folder.path).resolvingSymlinksInPath().pathComponents
                let target = URL(fileURLWithPath:destination.path).resolvingSymlinksInPath().pathComponents
                guard !target.starts(with:root,by:{ folded($0) == folded($1) }) else {
                    throw Failure("Choose a destination outside the source folder.")
                }
            }
            try append(list(folder),parents:path,targets:job.path)
            index += 1
        }
        try control.network.checkpoint()
        return FolderManifest(jobs:directories + files,conflicts:conflicts,excluded:excluded + control.excluded,
                              bytes:bytes,unknownSizes:unknown,folders:directories.count)
    }
}

extension Location {
    func checkedFolder(_ components:[String],session:SFTP?) throws -> Location {
        var next = self
        for name in components {
            try validateName(name)
            next = next.entering(name)
            switch provider {
            case .local:
                var info = stat()
                guard lstat(next.path,&info) == 0, info.st_mode & S_IFMT == S_IFDIR else {
                    throw Failure("A folder changed or became a symbolic link. Review it again.")
                }
            case .sftp:
                guard let session else { throw Failure("Reconnect the SFTP session.") }
                try session.requireKind(next.path,folder:true)
            case .s3: break
            }
        }
        return next
    }
}

extension CopyItem {
    func execute(from source:Location,to destination:Location,session:SFTP? = nil,lanes:Int = 4,
                 control:DownloadControl? = nil,progress:@escaping (Int64)->Void = { _ in }) throws {
        try control?.checkpoint()
        let from = try source.checkedFolder(sourceParents,session:session)
        let to = try destination.checkedFolder(targetParents,session:session)
        if entry.folder {
            try to.makeFolder(target,allowHidden:true,session:session)
            if source.provider != .local && to.provider == .local {
                try RemoteFile.quarantine(URL(fileURLWithPath:to.child(target),isDirectory:true))
            }
        } else {
            if source.provider == .sftp { try session?.requireKind(from.child(entry.name),folder:false) }
            try from.copy(entry,to:to,as:target,lanes:lanes,replacing:replacing,control:control,session:session,progress:progress)
        }
    }
}
