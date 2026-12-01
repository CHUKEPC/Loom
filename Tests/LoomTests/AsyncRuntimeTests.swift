import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class AsyncRuntimeTests: XCTestCase {
    private final class ProbeDelegate: LoomRuntimeDelegate {
        var emitted: [(String, [Value], Bool)] = []
        var flushRequests = 0
        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) { flushRequests += 1 }
        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
            emitted.append((name, args, Thread.isMainThread))
        }
    }

    private func makeLibraries(
        onFetch: @escaping ([Value], LoomCall) -> Void = { _, _ in },
        onSend: @escaping ([Value], LoomCall) -> Void = { _, _ in },
        onConfirm: @escaping ([Value], LoomCall) -> Void = { _, _ in }
    ) -> LoomLibraries {
        let api = LoomLibrary(name: "api", summary: "Test async library.", functions: [
            LoomFunction("fetch", ["id"], kind: .async, access: .public, summary: "Async fetch."),
            LoomFunction("send", ["amount"], kind: .async, access: .user, summary: "Async send."),
            LoomFunction("confirm", ["title", "text"], kind: .async, access: .user, summary: "Async confirm."),
            LoomFunction("missing", [], kind: .async, access: .public, summary: "Unimplemented async."),
        ])
        let libs = LoomLibraries.standard.merged(with: LoomLibraries([api]))
        libs.implementAsync("api.fetch", onFetch)
        libs.implementAsync("api.send", onSend)
        libs.implementAsync("api.confirm", onConfirm)
        return libs
    }

    private func spin(_ seconds: TimeInterval = 0.05, until condition: () -> Bool = { false }) {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
        }
    }

    private func element(_ rt: LoomRuntime, id: String) -> Element? {
        var found: Element?
        func visit(_ e: Element) {
            if e.style.id == id { found = e }
            for c in e.children { visit(c) }
        }
        visit(rt.root)
        return found
    }

    private func tap(_ rt: LoomRuntime, id: String) throws {
        let e = try XCTUnwrap(element(rt, id: id), "no element \(id)")
        rt.perform(action: try XCTUnwrap(e.style.onTap), on: e)
    }

    func testBasicSequentialAwaitAndLocalsPreserved() throws {
        var pending: [(Value, LoomCall)] = []
        let libs = makeLibraries(
            onFetch: { args, call in pending.append((args[0], call)) },
            onConfirm: { args, call in pending.append((args[0], call)) }
        )
        let doc = try Document(data: LoomCompiler.compile("""
        import api
        state items = ["alpha", "beta"]
        state out = ""
        VStack {
            for item, idx in items {
                Button(item) {
                    let captured = item
                    var sum = idx * 10
                    let ok = await api.confirm("Go", captured)
                    if ok {
                        let a = await api.fetch(sum + 1)
                        sum += a
                        let b = await api.fetch(sum + 2)
                        out = "\\(captured):\\(idx):\\(sum):\\(b)"
                    }
                }.id("row_\\(idx)")
            }
        }
        """, libraries: libs, trust: .app).encoded())
        let rt = LoomRuntime(document: doc, libraries: libs, trust: .app)
        _ = rt.flush()

        try tap(rt, id: "row_1")
        XCTAssertEqual(rt.pendingAwaitCount, 1)
        XCTAssertEqual(pending.count, 1)
        pending.removeFirst().1.reply(.bool(true))
        spin(0.5) { pending.count == 1 }
        XCTAssertEqual(pending[0].0, .int(11))

        pending.removeFirst().1.reply(.int(5))
        spin(0.5) { pending.count == 1 }
        XCTAssertEqual(pending[0].0, .int(17))

        pending.removeFirst().1.reply(.int(99))
        spin(0.5) { rt.pendingAwaitCount == 0 && rt.value(of: "out") != .string("") }
        XCTAssertEqual(rt.value(of: "out"), .string("beta:1:15:99"))
    }

    func testTimersInsideAsyncAndExclusiveHandlers() throws {
        final class Entry {
            let fire: () -> Void
            var cancelled = false
            init(fire: @escaping () -> Void) { self.fire = fire }
        }
        var entries: [Entry] = []
        LoomActionTimers.scheduleFactory = { _, _, fire in
            let entry = Entry(fire: fire)
            entries.append(entry)
            return { entry.cancelled = true }
        }
        defer { LoomActionTimers.scheduleFactory = nil }
        var pending: LoomCall?
        let libs = makeLibraries(onFetch: { _, call in pending = call })
        let doc = try LoomCompiler.compile("""
        import api
        state count = 0
        on go() {
            let base = await api.fetch(0)
            let clock = every(0.02) { count += 1000 }
            clock.cancel()
            after(0.02) { count += base }
        }
        exclusive on once(amount) {
            var local = amount
            let timer = after(0.02) { count += local }
            local = 999
        }
        Text("ok")
        """, libraries: libs)
        let rt = LoomRuntime(document: try Document(data: doc.encoded()), libraries: libs, trust: .app)
        XCTAssertTrue(rt.handle("go"))
        try XCTUnwrap(pending).reply(.int(5))
        spin(5) { entries.count >= 2 }
        XCTAssertTrue(rt.handle("once", [.int(30)]))
        XCTAssertEqual(entries.count, 3)
        for entry in entries where !entry.cancelled { entry.fire() }
        XCTAssertEqual(rt.value(of: "count"), .int(35))
        XCTAssertThrowsError(try LoomCompiler.compile("""
        import api
        on go() { after(1) { await api.fetch(1) } }
        Text("ok")
        """, libraries: libs))
    }

    func testExclusiveBranchLocalsLeaveOuterSlotsIntact() throws {
        let doc = try LoomCompiler.compile("""
        state output = []
        exclusive on go(input) {
            var base = input
            if true {
                let branch = 11
                base += branch
            }
            withAnimation(0.1) {
                let animated = 22
                output.append(animated)
            }
            let after = 33
            output.append(base)
            output.append(after)
        }
        Text("ok")
        """)
        let action = doc.actions[Int(try XCTUnwrap(doc.handlers.first?.action))]
        XCTAssertTrue(action.ops.contains { if case .setLocal = $0 { return true }; return false })
        XCTAssertFalse(action.ops.contains { if case .bind = $0 { return true }; return false })
        let rt = LoomRuntime(document: try Document(data: doc.encoded()))
        XCTAssertTrue(rt.handle("go", [.int(1)]))
        XCTAssertEqual(rt.value(of: "output"), .list([.int(22), .int(12), .int(33)]))
    }

    func testDecodedUserContinuationStopsAt255Locals() throws {
        var calls = 0
        let libs = makeLibraries(onFetch: { _, call in
            calls += 1
            call.reply(.null)
        })
        let bind = ActionOp.bind(expr: 0)
        let suspend = ActionOp.awaitHost(function: 0, args: [0], timeout: -1, resultLocal: -1, resume: 1, catchLocal: -1, onError: -1)
        let doc = Document(state: [StateSlot(name: "reached", initial: .int(0))],
                           exprs: [Expr(code: [.push(.int(1))])],
                           actions: [
                               Action(ops: Array(repeating: bind, count: 254) + [suspend], exclusive: true),
                               Action(ops: [bind, .set(slot: 0, expr: 0), bind, suspend])
                           ],
                           nodes: [Node(kind: .text)], functions: ["api.fetch"],
                           handlers: [Handler(name: "go", parameters: 0, action: 0)])
        let rt = LoomRuntime(document: try Document(data: doc.encoded()), libraries: libs, trust: .user)
        for expected in 1...2 {
            XCTAssertTrue(rt.handle("go"))
            spin(0.5) { rt.pendingAwaitCount == 0 }
            XCTAssertEqual(calls, expected)
            XCTAssertEqual(rt.value(of: "reached"), .int(1))
            XCTAssertEqual(rt.pendingAwaitCount, 0)
        }
    }

    func testOperandsBeforeAwaitObserveEarlierState() throws {
        var pending: LoomCall?
        var arguments: [Value] = []
        let libs = makeLibraries(onFetch: { _, call in pending = call }, onConfirm: { args, call in
            arguments = args
            call.reply(.bool(true))
        })
        let doc = try LoomCompiler.compile("""
        import api
        state counter = 0
        state result = nil
        on binary() { result = counter + await api.fetch(0) }
        on list() { result = [counter, await api.fetch(0), counter] }
        on args() { result = await api.confirm(counter, await api.fetch(0)) }
        Text("ok")
        """, libraries: libs)
        let rt = LoomRuntime(document: try Document(data: doc.encoded()), libraries: libs, trust: .app)
        for handler in ["binary", "list", "args"] {
            pending = nil
            rt.set("counter", .int(10))
            XCTAssertTrue(rt.handle(handler))
            let call = try XCTUnwrap(pending)
            rt.set("counter", .int(40))
            call.reply(.int(2))
            spin(0.5) { rt.pendingAwaitCount == 0 }
            switch handler {
            case "binary": XCTAssertEqual(rt.value(of: "result"), .int(12))
            case "list": XCTAssertEqual(rt.value(of: "result"), .list([.int(10), .int(2), .int(40)]))
            default: XCTAssertEqual(arguments, [.int(10), .int(2)])
            }
        }
    }

    func testStateReadsAfterAwaitSeeCurrentState() throws {
        var call: LoomCall?
        let libs = makeLibraries(onFetch: { _, c in call = c })
        let doc = try LoomCompiler.compile("""
        import api
        state counter = 10
        state snapshot = ""
        on run() {
            let before = counter
            let delta = await api.fetch(1)
            snapshot = "\\(before)->\\(counter)+\\(delta)"
        }
        Text(snapshot)
        """, libraries: libs, trust: .app)
        let rt = LoomRuntime(document: doc, libraries: libs, trust: .app)
        XCTAssertTrue(rt.handle("run"))
        XCTAssertEqual(rt.pendingAwaitCount, 1)

        rt.set("counter", .int(42))
        call?.reply(.int(3))
        spin(0.5) { rt.pendingAwaitCount == 0 }
        XCTAssertEqual(rt.value(of: "snapshot"), .string("10->42+3"))
    }

    func testOrderingOfMultipleAwaitsPreservedOnMainThread() throws {
        var calls: [Int: LoomCall] = [:]
        let libs = makeLibraries(onFetch: { args, call in
            if let k = args.first?.asInt { calls[k] = call }
        })
        let doc = try LoomCompiler.compile("""
        import api
        state order = []
        on run(id) {
            let v = await api.fetch(id)
            order.append(v)
        }
        Text("ok")
        """, libraries: libs, trust: .app)
        let rt = LoomRuntime(document: doc, libraries: libs, trust: .app)
        rt.handle("run", [.int(1)])
        rt.handle("run", [.int(2)])
        rt.handle("run", [.int(3)])
        XCTAssertEqual(rt.pendingAwaitCount, 3)

        calls[2]?.reply(.string("second"))
        calls[3]?.reply(.string("third"))
        calls[1]?.reply(.string("first"))
        spin(0.5) { rt.pendingAwaitCount == 0 }
        XCTAssertEqual(rt.value(of: "order"), .list([.string("second"), .string("third"), .string("first")]))
    }

    func testBackgroundQueueReplyResumesOnMainThread() throws {
        let delegate = ProbeDelegate()
        let libs = makeLibraries(onFetch: { args, call in
            DispatchQueue.global(qos: .userInitiated).async {
                call.reply(.string("bg-\(args[0].text)"))
            }
        })
        let doc = try LoomCompiler.compile("""
        import api
        state result = ""
        on go() {
            let v = await api.fetch("hello")
            result = v
            emit("done", v)
        }
        Text(result)
        """, libraries: libs, trust: .app)
        let rt = LoomRuntime(document: doc, libraries: libs, trust: .app)
        rt.delegate = delegate
        rt.handle("go")
        spin(1.0) { !delegate.emitted.isEmpty }
        XCTAssertEqual(rt.value(of: "result"), .string("bg-hello"))
        XCTAssertEqual(delegate.emitted.count, 1)
        XCTAssertEqual(delegate.emitted[0].0, "done")
        XCTAssertEqual(delegate.emitted[0].1, [.string("bg-hello")])
        XCTAssertTrue(delegate.emitted[0].2)
        XCTAssertGreaterThan(delegate.flushRequests, 0)
    }

    func testAwaitInsideIfElseAndNestedForLoops() throws {
        var calls: [(Value, LoomCall)] = []
        let libs = makeLibraries(onFetch: { args, call in
            calls.append((args[0], call))
            DispatchQueue.global().async {
                call.reply(.int((args[0].asInt ?? 0) * 10))
            }
        })
        let doc = try Document(data: LoomCompiler.compile("""
        import api
        state list = [1, 2, 3]
        state trace = []
        on go() {
            for x, i in list {
                if x == 2 {
                    list.append(99)
                    for y in [4, 5] {
                        let v = await api.fetch(x + y)
                        trace.append("nested:\\(i):\\(v)")
                    }
                } else {
                    let v = await api.fetch(x)
                    trace.append("flat:\\(i):\\(v)")
                }
            }
            trace.append("done")
        }
        Text("ok")
        """, libraries: libs, trust: .app).encoded())
        let rt = LoomRuntime(document: doc, libraries: libs, trust: .app)
        rt.handle("go")
        spin(1.0) { rt.value(of: "trace")?.asList?.last == .string("done") }
        XCTAssertEqual(
            rt.value(of: "trace"),
            .list([.string("flat:0:10"), .string("nested:1:60"), .string("nested:1:70"), .string("flat:2:30"), .string("done")])
        )
        XCTAssertEqual(rt.value(of: "list"), .list([.int(1), .int(2), .int(3), .int(99)]))
        XCTAssertEqual(calls.map(\.0), [.int(1), .int(6), .int(7), .int(3)])
    }

    func testTryCatchNestedAndUncaughtAbort() throws {
        let libs = makeLibraries(onFetch: { args, call in
            let n = args[0].asInt ?? 0
            if n < 0 {
                call.fail(.string("boom:\(n)"))
            } else {
                call.reply(.int(n * 2))
            }
        })
        let doc = try LoomCompiler.compile("""
        import api
        state log = []
        on runCaught() {
            try {
                let a = await api.fetch(3)
                log.append(a)
                try {
                    let b = await api.fetch(-1)
                    log.append(b)
                } catch e1 {
                    log.append("inner:" + str(e1))
                    let c = await api.fetch(-2)
                    log.append(c)
                }
                log.append("never")
            } catch e2 {
                log.append("outer:" + str(e2))
            }
            log.append("after")
        }
        on runUncaught() {
            let x = await api.fetch(-9)
            log.append("should-not-run:" + str(x))
        }
        Text("ok")
        """, libraries: libs, trust: .app)
        let rt = LoomRuntime(document: doc, libraries: libs, trust: .app)
        rt.handle("runCaught")
        spin(1.0) { rt.value(of: "log")?.asList?.last == .string("after") }
        XCTAssertEqual(
            rt.value(of: "log"),
            .list([.int(6), .string("inner:boom:-1"), .string("outer:boom:-2"), .string("after")])
        )
        rt.handle("runUncaught")
        spin(0.1)
        XCTAssertEqual(rt.pendingAwaitCount, 0)
        XCTAssertEqual(rt.value(of: "log")?.asList?.count, 4)
    }

    func testCancellationOnCloseAndReplacementDropsLateReplies() throws {
        var held: [LoomCall] = []
        var cancelledIds: [UInt64] = []
        let libs = makeLibraries(onFetch: { _, call in
            call.onCancel { cancelledIds.append(call.id) }
            held.append(call)
        })
        let doc = try LoomCompiler.compile("""
        import api
        state value = "initial"
        on run() {
            try {
                value = await api.fetch(1)
            } catch err {
                value = "err:" + str(err)
            }
        }
        Text(value)
        """, libraries: libs, trust: .app)

        let rt1 = LoomRuntime(document: doc, libraries: libs, trust: .app)
        rt1.handle("run")
        XCTAssertEqual(rt1.pendingAwaitCount, 1)
        let firstCall = try XCTUnwrap(held.first)
        XCTAssertFalse(firstCall.isCancelled)

        rt1.cancelPendingAwaits()
        XCTAssertEqual(rt1.pendingAwaitCount, 0)
        XCTAssertTrue(firstCall.isCancelled)
        XCTAssertEqual(cancelledIds, [firstCall.id])

        firstCall.reply(.string("late"))
        firstCall.fail(.string("lateErr"))
        spin(0.05)
        XCTAssertEqual(rt1.value(of: "value"), .string("initial"))

        rt1.handle("run")
        XCTAssertEqual(rt1.pendingAwaitCount, 1)
        let secondCall = try XCTUnwrap(held.last)
        let rt2 = LoomRuntime(document: doc, libraries: libs, trust: .app)
        rt1.replacement = rt2
        XCTAssertEqual(rt1.pendingAwaitCount, 0)
        XCTAssertTrue(secondCall.isCancelled)
        secondCall.reply(.string("afterReplace"))
        spin(0.05)
        XCTAssertEqual(rt1.value(of: "value"), .string("initial"))
        XCTAssertEqual(rt2.value(of: "value"), .string("initial"))
    }

    func testTimeoutsPerCallDefaultAndNonPositive() throws {
        var heldCall: LoomCall?
        var cancelFired = false
        let libs = makeLibraries(onFetch: { _, call in
            call.onCancel { cancelFired = true }
            heldCall = call
        })
        let doc = try LoomCompiler.compile("""
        import api
        state status = ""
        on runPerCall() {
            try {
                let v = await(timeout: 0.04) api.fetch(1)
                status = "ok:" + str(v)
            } catch err {
                status = "err:" + str(err)
            }
        }
        on runDefault() {
            try {
                let v = await api.fetch(2)
                status = "ok:" + str(v)
            } catch err {
                status = "default:" + str(err)
            }
        }
        on runZero() {
            try {
                let v = await(timeout: 0) api.fetch(3)
                status = "ok:" + str(v)
            } catch err {
                status = "zero:" + str(err)
            }
        }
        Text(status)
        """, libraries: libs, trust: .app)

        let rt = LoomRuntime(document: doc, libraries: libs, trust: .app)
        rt.handle("runPerCall")
        XCTAssertEqual(rt.pendingAwaitCount, 1)
        spin(0.5) { rt.value(of: "status") == .string("err:timeout") }
        XCTAssertEqual(rt.value(of: "status"), .string("err:timeout"))
        XCTAssertEqual(rt.pendingAwaitCount, 0)
        XCTAssertTrue(cancelFired)
        XCTAssertTrue(heldCall?.isCancelled == true)

        heldCall?.reply(.string("tooLate"))
        spin(0.05)
        XCTAssertEqual(rt.value(of: "status"), .string("err:timeout"))

        rt.defaultAwaitTimeout = 0.04
        rt.handle("runDefault")
        spin(0.5) { rt.value(of: "status") == .string("default:timeout") }
        XCTAssertEqual(rt.value(of: "status"), .string("default:timeout"))

        rt.handle("runZero")
        XCTAssertEqual(rt.value(of: "status"), .string("zero:timeout"))
        XCTAssertEqual(rt.pendingAwaitCount, 0)
    }

    func testDoubleReplyIsIgnored() throws {
        var call: LoomCall?
        let libs = makeLibraries(onFetch: { _, c in call = c })
        let doc = try LoomCompiler.compile("""
        import api
        state hits = 0
        state last = ""
        on go() {
            try {
                let v = await api.fetch(1)
                hits += 1
                last = str(v)
            } catch err {
                hits += 100
                last = str(err)
            }
        }
        Text(last)
        """, libraries: libs, trust: .app)
        let rt = LoomRuntime(document: doc, libraries: libs, trust: .app)
        rt.handle("go")
        call?.reply(.string("first"))
        call?.reply(.string("second"))
        call?.fail(.string("lateError"))
        spin(0.1)
        XCTAssertEqual(rt.value(of: "hits"), .int(1))
        XCTAssertEqual(rt.value(of: "last"), .string("first"))
    }

    func testUserAndUntrustedLimitsEnforced() throws {
        var held: [LoomCall] = []
        let libs = makeLibraries(onFetch: { _, call in held.append(call) })
        let doc = try LoomCompiler.compile("""
        import api
        state errors = []
        on start(n) {
            try {
                let _ = await api.fetch(n)
            } catch err {
                errors.append(err)
            }
        }
        Text("ok")
        """, libraries: libs, trust: .untrusted)

        let untrusted = LoomRuntime(document: doc, libraries: libs, trust: .untrusted)
        for i in 0..<10 { untrusted.handle("start", [.int(i)]) }
        XCTAssertEqual(untrusted.pendingAwaitCount, LoomRuntimeLimits.maxPendingAwaits(for: .untrusted))
        XCTAssertEqual(untrusted.value(of: "errors"), .list([.string("limit"), .string("limit")]))
        untrusted.cancelPendingAwaits()

        let userPending = LoomRuntime(document: doc, libraries: libs, trust: .user)
        for i in 0..<34 { userPending.handle("start", [.int(i)]) }
        XCTAssertEqual(userPending.pendingAwaitCount, LoomRuntimeLimits.maxPendingAwaits(for: .user))
        XCTAssertEqual(userPending.value(of: "errors"), .list([.string("limit"), .string("limit")]))
        userPending.cancelPendingAwaits()

        let userRate = LoomRuntime(document: doc, libraries: libs, trust: .user)
        for i in 0..<45 {
            userRate.handle("start", [.int(i)])
            if userRate.pendingAwaitCount >= 20 { userRate.cancelPendingAwaits() }
        }
        let rateErrors = userRate.value(of: "errors")?.asList?.filter { $0 == .string("rate") } ?? []
        XCTAssertEqual(rateErrors.count, 5)
        userRate.cancelPendingAwaits()
    }

    func testExclusiveReentrancyGuardAndReleaseOnAllExitPaths() throws {
        var calls: [LoomCall] = []
        let libs = makeLibraries(onFetch: { _, call in calls.append(call) })
        let doc = try LoomCompiler.compile("""
        import api
        state starts = 0
        state finishes = 0
        exclusive on guarded() {
            starts += 1
            let a = await api.fetch(1)
            let b = await api.fetch(a)
            finishes += b
        }
        on unguarded() {
            starts += 1
            let a = await api.fetch(2)
            finishes += a
        }
        VStack {
            Button("A", exclusive: true) {
                starts += 1
                let v = await api.fetch(10)
                finishes += v
            }.id("btnA")
            Button("B", exclusive: true) {
                starts += 1
                let v = await api.fetch(20)
                finishes += v
            }.id("btnB")
        }
        """, libraries: libs, trust: .app)
        let rt = LoomRuntime(document: doc, libraries: libs, trust: .app)
        _ = rt.flush()

        rt.handle("guarded")
        rt.handle("guarded")
        rt.handle("guarded")
        XCTAssertEqual(rt.value(of: "starts"), .int(1))
        XCTAssertEqual(calls.count, 1)

        calls.removeFirst().reply(.int(3))
        spin(0.5) { calls.count == 1 }
        rt.handle("guarded")
        XCTAssertEqual(rt.value(of: "starts"), .int(1))

        calls.removeFirst().reply(.int(7))
        spin(0.5) { rt.value(of: "finishes") == .int(7) }
        XCTAssertEqual(rt.pendingAwaitCount, 0)

        rt.handle("guarded")
        XCTAssertEqual(rt.value(of: "starts"), .int(2))
        calls.removeFirst().fail(.string("abort"))
        spin(0.1)
        XCTAssertEqual(rt.pendingAwaitCount, 0)

        rt.handle("guarded")
        XCTAssertEqual(rt.value(of: "starts"), .int(3))
        rt.cancelPendingAwaits()
        calls.removeAll()

        try tap(rt, id: "btnA")
        try tap(rt, id: "btnA")
        try tap(rt, id: "btnB")
        XCTAssertEqual(rt.value(of: "starts"), .int(5))
        XCTAssertEqual(calls.count, 2)
        rt.cancelPendingAwaits()
        calls.removeAll()

        rt.handle("unguarded")
        rt.handle("unguarded")
        XCTAssertEqual(rt.value(of: "starts"), .int(7))
        XCTAssertEqual(calls.count, 2)
        rt.cancelPendingAwaits()
    }

    func testWithAnimationPreservedAcrossAwaitResume() throws {
        var call: LoomCall?
        let libs = makeLibraries(onFetch: { _, c in call = c })
        let doc = try LoomCompiler.compile("""
        import api
        state step = 0
        on go() {
            withAnimation(0.3) {
                step = 1
                let v = await api.fetch(1)
                step = v
            }
        }
        Text("\\(step)")
        """, libraries: libs, trust: .app)
        let rt = LoomRuntime(document: doc, libraries: libs, trust: .app)
        _ = rt.flush()
        rt.handle("go")
        let first = rt.flush()
        XCTAssertEqual(first.animation, 0.3, accuracy: 0.001)
        XCTAssertEqual(rt.value(of: "step"), .int(1))

        call?.reply(.int(2))
        spin(0.5) { rt.value(of: "step") == .int(2) }
        let resumed = rt.flush()
        XCTAssertEqual(resumed.animation, 0.3, accuracy: 0.001)
    }

    func testAsyncFuncHelpersAndShortCircuitOperators() throws {
        var called: [Int] = []
        let libs = makeLibraries(onFetch: { args, call in
            let n = args[0].asInt ?? 0
            called.append(n)
            call.reply(n == 0 ? .null : .int(n * 3))
        })
        let doc = try LoomCompiler.compile("""
        import api
        state out = nil
        async func load(x) {
            if x < 0 { return "neg" }
            let a = await api.fetch(x)
            return a ?? -1
        }
        on go() {
            let r1 = false && await api.fetch(100)
            let r2 = true || await api.fetch(200)
            let r3 = "present" ?? await api.fetch(300)
            let r4 = false ? await api.fetch(400) : await api.fetch(4)
            let r5 = await load(-5)
            let r6 = await load(5)
            let r7 = await load(0)
            out = [r1, r2, r3, r4, r5, r6, r7]
        }
        Text("ok")
        """, libraries: libs, trust: .app)
        let rt = LoomRuntime(document: doc, libraries: libs, trust: .app)
        rt.handle("go")
        spin(1.0) { rt.value(of: "out") != .null }
        XCTAssertEqual(called, [4, 5, 0])
        XCTAssertEqual(rt.value(of: "out"), .list([.bool(false), .bool(true), .string("present"), .int(12), .string("neg"), .int(15), .int(-1)]))
    }

    func testNoRuntimeLeakWithPendingAwaitsAndHeldCalls() throws {
        var heldCalls: [LoomCall] = []
        var cancelledCount = 0
        let libs = makeLibraries(onFetch: { _, call in
            call.onCancel { cancelledCount += 1 }
            heldCalls.append(call)
        })
        let doc = try LoomCompiler.compile("""
        import api
        state x = 0
        exclusive on go() {
            x = await api.fetch(1)
        }
        Text("\\(x)")
        """, libraries: libs, trust: .app)

        weak var weakRuntime: LoomRuntime?
        autoreleasepool {
            let rt = LoomRuntime(document: doc, libraries: libs, trust: .app)
            weakRuntime = rt
            rt.handle("go")
            XCTAssertEqual(rt.pendingAwaitCount, 1)
        }
        XCTAssertNil(weakRuntime, "LoomRuntime leaked with pending await")
        XCTAssertEqual(cancelledCount, 1)
        XCTAssertEqual(heldCalls.count, 1)
        XCTAssertTrue(heldCalls[0].isCancelled)
        heldCalls[0].reply(.int(999))
        spin(0.05)
    }

    func testTimeSleepCompletesAndCancels() throws {
        let doc = try LoomCompiler.compile("""
        import time
        state done = false
        state cancelled = false
        on fast() {
            let ok = await time.sleep(25)
            done = ok
        }
        on slow() {
            try {
                let _ = await(timeout: 0.03) time.sleep(5000)
            } catch err {
                cancelled = err == "timeout"
            }
        }
        Text("ok")
        """, libraries: .standard, trust: .untrusted)
        let rt = LoomRuntime(document: doc, libraries: .standard, trust: .untrusted)
        rt.handle("fast")
        spin(0.5) { rt.value(of: "done") == .bool(true) }
        XCTAssertEqual(rt.value(of: "done"), .bool(true))

        rt.handle("slow")
        spin(0.5) { rt.value(of: "cancelled") == .bool(true) }
        XCTAssertEqual(rt.value(of: "cancelled"), .bool(true))
        XCTAssertEqual(rt.pendingAwaitCount, 0)
    }
}
