import Foundation

@main struct ShareSmoke {
    @MainActor static func main() async throws {
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:dir,withIntermediateDirectories:false)
        defer { try? fm.removeItem(at:dir) }
        let tool = dir.appendingPathComponent("fixture")
        let sample = dir.appendingPathComponent("-example file")
        let finish = dir.appendingPathComponent("allow-finish")
        try Data("hello".utf8).write(to:sample)
        let fixture = #"""
        #!/bin/sh
        set -eu
        test -n "$CROC_SECRET"
        test "$HOME" = "$XDG_CONFIG_HOME"
        test -d "$HOME"
        test "$(stat -f %Lp "$HOME")" = 700
        test "$1" = --disable-clipboard
        test "$2" = --ignore-stdin
        test "$3" = --yes
        case "$*" in *"$CROC_SECRET"*) exit 2;; esac
        if [ "$4" = send ]; then
            if [ "$5" = --no-local ]; then
                touch relay-only
                shift
            fi
            test "$5" = --
            test "$6" = "./-example file"
            test -f "$6"
            printf 'progress 45%%\r' >&2
            # Keep progress observable until the test releases the sender.
            attempts=0
            while [ ! -f allow-finish ]; do
                attempts=$((attempts + 1))
                [ "$attempts" -lt 300 ] || exit 4
                sleep .05
            done
        else
            test "$4" = --rename
            echo hello > payload
            case "$CROC_SECRET" in
              1234-failure) echo "relay connection failed" >&2; exit 3;;
              1234-waiting) exec sleep 15;;
              1234-second) sleep .45;;
            esac
        fi
        """#
        try Data(fixture.utf8).write(to:tool)
        try fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:tool.path)
        let share = FileShare()
        share.useFixture(tool)
        func wait(_ description:String, line:UInt = #line, until done:()->Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(10)
            while ContinuousClock.now < deadline {
                if done() { return }
                try await Task.sleep(for:.milliseconds(10))
            }
            fatalError("Timed out waiting for \(description) at line \(line)")
        }
        share.choose([sample,sample])
        precondition(share.files.count == 1 && share.total == 5)
        share.start()
        precondition(!share.code.isEmpty && share.active)
        try await wait("sender progress") { share.percent == 45 }
        try Data().write(to:finish)
        try await wait("sender completion") { !share.active }
        try fm.removeItem(at:finish)
        precondition(share.phase == .done && share.code.isEmpty)
        share.choose([sample])
        try Data("changed".utf8).write(to:sample)
        share.start()
        precondition(share.phase == .failed)
        print("PASS sending, progress, code isolation, deduplication and stale file rejection")
        share.reset()
        share.mode = .receive
        share.destination = dir
        for invalid in ["--help","short","hello\nworld","discard;value"] {
            share.input = invalid
            precondition(!share.valid)
        }
        for value in ["failure","waiting","success"] {
            share.input = "1234-"+value
            share.start()
            precondition(share.input.isEmpty && share.active)
            if value == "waiting" { try await Task.sleep(for:.milliseconds(150)); share.stop() }
            try await wait("receive \(value)") { !share.active }
            let items = try fm.contentsOfDirectory(atPath:dir.path)
            precondition(!items.contains { $0.hasPrefix(".shurongo-receive") })
            if value == "success" {
                let contents = try String(contentsOf:share.received!.appendingPathComponent("payload"),encoding:.utf8)
                precondition(share.phase == .done && contents == "hello\n")
                precondition(getxattr(share.received!.appendingPathComponent("payload").path,"com.apple.quarantine",nil,0,0,XATTR_NOFOLLOW) > 0)
            } else { precondition(share.phase == (value == "waiting" ? .stopped : .failed)) }
            share.reset()
        }
        print("PASS receive validation, private staging, failure, cancellation and completion")
        let center = ShareCenter()
        func send() -> FileShare {
            center.choose([sample])
            let job = center.sender
            job.useFixture(tool)
            center.launch(job)
            return job
        }
        func receive(_ suffix:String) -> FileShare {
            let job = center.receiver
            job.useFixture(tool)
            job.destination = dir
            job.input = "1234-"+suffix
            center.launch(job)
            return job
        }
        let first = send(),second = send()
        let slow = receive("waiting")
        let duplicate = receive("waiting")
        precondition(!duplicate.active && !center.warning.isEmpty)
        let fast = receive("second")
        precondition(center.running.count == 4 && first.code != second.code)
        try await wait("both senders to report progress") { first.percent == 45 && second.percent == 45 }
        precondition(fm.fileExists(atPath:dir.appendingPathComponent("relay-only").path))
        first.stop()
        slow.stop()
        try Data().write(to:finish)
        try await wait("concurrent transfers to finish") { !center.active }
        try fm.removeItem(at:finish)
        precondition(first.phase == .stopped && slow.phase == .stopped)
        precondition(second.phase == .done && fast.phase == .done && fast.received != nil && fast.receivedLabel == "payload")
        precondition(center.recent.count == 4)
        center.clear()
        precondition(center.recent.isEmpty)
        let again = receive("waiting")
        let last = send()
        center.stop()
        try await wait("stop all") { !center.active }
        precondition(again.phase == .stopped && last.phase == .stopped)
        print("PASS simultaneous send and receive, duplicate prevention, isolated stop, stop all and relay fallback")
    }
}
