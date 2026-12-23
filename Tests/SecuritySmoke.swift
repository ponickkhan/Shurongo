import Foundation

extension ProjectSmoke {
    @MainActor static func checkSecurity() {
        let first=String(repeating:"a",count:64), second=String(repeating:"b",count:64)
        func sample(_ fields:String)->SecuritySnapshot {
            SecuritySnapshot(Data("S1 \(fields)\n".utf8))!
        }
        let clean=sample("4 0 0 0 640 \(first) absent")
        let risk=sample("5 1 0 1 644 \(second) \(second)")
        let unknown=sample("- - - - - - -")
        for invalid in ["S1 0 0 0 0 640 - -\nextra\n","S1 502 0 1 0 640 - -\n",
                        "S1 0 0 0 -1 777 - -\n","S1 0 0 0 0 889 - -\n","S1 0 0 0 0 640 SECRET -\n"] {
            precondition(SecuritySnapshot(Data(invalid.utf8))==nil)
        }
        var history=SecurityHistory()
        precondition(history.observe(clean).isEmpty && history.gaps==0 && !history.changed)
        precondition(history.observe(risk).count==6 && history.changed)
        precondition(history.observe(risk).isEmpty)
        precondition(history.observe(nil).count==1 && history.failed)
        precondition(history.observe(nil).isEmpty)
        history.acceptChanges()
        precondition(history.observe(risk).isEmpty && history.changed)
        precondition(history.observe(unknown).count==6 && history.gaps==6)
        precondition(history.observe(unknown).isEmpty)
        precondition(history.observe(risk).isEmpty && history.changed)
        history.acceptChanges()
        precondition(!history.changed && history.findings.count==4)
        precondition(history.observe(clean).count==2)
        history.acceptChanges()
        precondition(history.observe(risk).count==6)
        var partial=SecurityHistory()
        precondition(partial.observe(sample("0 0 1 0 640 - -")).count==4 && partial.gaps==4)
        precondition(partial.observe(sample("8 - 1 0 640 - absent")).count==1 && partial.gaps==2)
        print("PASS security thresholds, deduplication, rearming, incomplete readings and reference changes")

        func wait(_ condition:()->Bool) {
            let deadline=Date().addingTimeInterval(4)
            while !condition() && Date()<deadline { RunLoop.main.run(until:Date().addingTimeInterval(0.01)) }
            precondition(condition())
        }
        let project=UUID()
        let one=ResourceHost(host:Host(name:"sample"),env:.local,route:"first")
        let two=ResourceHost(host:Host(name:"other"),env:.local,route:"other")
        let watch=SecurityWatch { _,target,_ in
            target.route=="changed" ? .changed : .result(target.id==one.id ? clean : risk)
        }
        precondition(!watch.alerts && watch.servers.isEmpty)
        var notifications=[UUID]()
        watch.testNotice={ id,body in
            precondition(!body.contains("sample") && !body.contains("other"))
            notifications.append(id)
        }
        watch.start(one,project:project,interval:nil)
        wait { watch.servers[one.id]?.busy==false }
        precondition(watch.servers[one.id]?.next==nil)
        watch.start(one,project:project,interval:60)
        watch.start(two,project:project,interval:300)
        wait { watch.servers[one.id]?.next != nil && watch.servers[two.id]?.next != nil }
        precondition(watch.servers[one.id]?.needsReview==false && watch.servers[two.id]?.needsReview==true)
        precondition(notifications==[two.id])
        watch.stop(two.id)
        watch.start(two,project:project,interval:300)
        wait { watch.servers[two.id]?.next != nil }
        precondition(notifications==[two.id])
        watch.stop(one.id)
        precondition(watch.servers[one.id]?.next==nil && watch.servers[two.id]?.interval==300)
        watch.start(.init(host:one.host,env:.local,route:"changed"),project:project,interval:60)
        wait { watch.servers[one.id]==nil }
        precondition(notifications==[two.id,one.id])
        watch.close()
        watch.start(one,project:project,interval:60)
        precondition(watch.servers.isEmpty)
        let late=SecurityWatch { _,_,_ in .result(risk) }
        late.start(one,project:project,interval:60)
        late.stop(one.id)
        RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        precondition(late.servers[one.id]?.history.date==nil)
        let registry=SecurityBackground(showMenu:false)
        let main=UUID(), other=UUID()
        let session=registry.attach(project,owner:main) { SecurityWatch { _,_,_ in .result(clean) } }
        session.start(one,project:project,interval:60)
        session.start(two,project:project,interval:nil)
        wait { session.servers[one.id]?.next != nil && session.servers[two.id]?.busy==false }
        let date=session.servers[one.id]?.history.date
        precondition(registry.attach(project,owner:other) === session && !registry.isLast(project))
        registry.detach(project,owner:main,windowClosed:false)
        precondition(registry.isLast(project) && registry.running)
        registry.detach(project,owner:other,windowClosed:true)
        precondition(session.watching && registry.hasWatch(project) && session.servers[two.id]==nil)
        let restored=registry.attach(project,owner:main)
        precondition(restored === session && restored.servers[one.id]?.history.date==date)
        registry.detach(project,owner:main,windowClosed:false)
        precondition(!registry.running && !session.watching && session.servers.isEmpty)
        let detached=registry.attach(project,owner:other) { SecurityWatch { _,_,_ in .result(clean) } }
        detached.start(one,project:project,interval:60)
        registry.detach(project,owner:other,windowClosed:true)
        detached.stop(one.id)
        wait { detached.servers.isEmpty }
        precondition(!registry.running && registry.attach(project,owner:main) !== detached)
        registry.quit()
        print("PASS background security watch survives window close, shares one session, reattaches, stops and clears on explicit closure")
        print("PASS security one-shot, independent watches, route changes, cancellation and workspace shutdown")
    }
}
