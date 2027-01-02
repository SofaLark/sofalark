import XCTest
@testable import SofalarkCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@MainActor private final class Memory: AccountVault { var token: String?; var cache: Data?; var linked = false }

/// The app's half of the sign-in against the real server code. Needs `node server/test/serve.js` and ACCOUNT_TEST=1.
@MainActor final class AccountTests: XCTestCase {
    private var up = true
    private func fetch(_ s: String) async throws -> String { String(decoding: try await go(URLRequest(url: URL(string: s)!)).0, as: UTF8.self) }
    private func go(_ r: URLRequest) async throws -> (Data, Int) {
        guard up else { throw URLError(.notConnectedToInternet) }
        return try await withCheckedThrowingContinuation { c in
            URLSession.shared.dataTask(with: r) { d, a, e in
                if let e = e { c.resume(throwing: e) } else { c.resume(returning: (d ?? Data(), (a as? HTTPURLResponse)?.statusCode ?? 0)) }
            }.resume()
        }
    }
    private func phone(_ v: Memory, _ name: String = "iPhone", id: String = UUID().uuidString) -> Account {
        Account(base: URL(string: "http://127.0.0.1:8788")!, device: id, name: name, vault: v) { try await self.go($0) }
    }
    private func code(_ email: String) async throws -> String {
        let all = try JSONSerialization.jsonObject(with: Data(try await fetch("http://127.0.0.1:8788/test/mail").utf8)) as! [[String: String]]
        return String(all.last { $0["to"] == email }!["subject"]!.prefix(6))
    }
    private func signIn(_ a: Account, _ email: String, receipt: String? = nil) async throws {
        try await a.sendCode(to: email); try await a.signIn(email: email, code: try await code(email), receipt: receipt)
    }
    private func buy(_ n: Int) async throws -> String { try await fetch("http://127.0.0.1:8789/buy?n=\(n)") }

    override func setUp() async throws { try XCTSkipIf(ProcessInfo.processInfo.environment["ACCOUNT_TEST"] == nil, "no server") }

    func testBuyerSharesAndTakesBack() async throws {
        let n = Int.random(in: 1...1_000_000_000), mail = "buyer\(n)@example.com", r = try await buy(n), v = Memory(), a = phone(v)
        XCTAssertFalse(a.allows(bought: true)) // not signed in: the iCloud list decides, not this
        try await signIn(a, mail, receipt: r)
        XCTAssertEqual(a.state?.state, .active); XCTAssertTrue(a.state!.owner); XCTAssertTrue(v.linked); XCTAssertTrue(a.allows(bought: true))

        XCTAssertEqual(a.state?.admin, true); XCTAssertEqual(a.state?.members, [])
        let friend = "friend\(n)@example.com", fv = Memory(), f = phone(fv)
        do { try await a.add(member: mail); XCTFail() } catch { XCTAssertEqual(error as? AccountError, .said("self")) }
        try await a.add(member: friend); XCTAssertEqual(a.state?.members?.first?.joined, false)
        try await signIn(f, friend)
        XCTAssertTrue(f.allows(bought: false)); XCTAssertEqual(f.state?.devices.map(\.name), ["iPhone (2)"]); XCTAssertEqual(f.state?.used, 2); XCTAssertNotNil(f.state?.plan); XCTAssertFalse(fv.linked)
        await a.refresh(receipt: nil); XCTAssertEqual(a.state?.devices.last?.who, friend); XCTAssertEqual(a.state?.members?.first?.devices, 1)
        do { try await f.remove(a.state!.devices[0].id); XCTFail("a friend can't") } catch { XCTAssertEqual(error as? AccountError, .said("gone")) }
        do { try await f.add(member: "x\(n)@example.com"); XCTFail("a friend can't") } catch { XCTAssertEqual(error as? AccountError, .said("member")) }
        XCTAssertTrue(f.signedIn)

        up = false // no internet: stays on, for a month
        await f.refresh(receipt: nil)
        XCTAssertTrue(f.allows(bought: false)); XCTAssertFalse(f.allows(bought: false, now: Date().addingTimeInterval(31 * 86_400)))
        XCTAssertTrue(a.allows(bought: true, now: Date().addingTimeInterval(400 * 86_400)))
        let again = phone(fv); XCTAssertTrue(again.allows(bought: false)) // and after a restart
        up = true

        await a.refresh(receipt: r)
        try await a.remove(a.state!.devices.first { !$0.me }!.id)
        await f.refresh(receipt: nil)
        XCTAssertFalse(f.signedIn); XCTAssertFalse(f.allows(bought: false)); XCTAssertNil(fv.token)
        try await signIn(f, friend); XCTAssertTrue(f.allows(bought: false)) // still on the plan
        try await a.remove(member: a.state!.members![0].id)
        await f.refresh(receipt: nil); XCTAssertEqual(f.state?.state, .nopro); XCTAssertFalse(f.allows(bought: false))
        try await a.add(member: friend); await f.refresh(receipt: nil); XCTAssertNotNil(f.state?.invite)
        try await f.join(); XCTAssertTrue(f.allows(bought: false)); try await f.leave(); XCTAssertFalse(f.allows(bought: false))
    }

    func testExtraScreens() async throws {
        let n = Int.random(in: 1...1_000_000_000), v = Memory(), a = phone(v), friend = "pal\(n)@example.com", f = phone(Memory())
        try await signIn(a, "more\(n)@example.com", receipt: try await buy(n))
        XCTAssertEqual(a.state?.limit, 5); XCTAssertEqual(a.state?.screens, 5)
        let two = try await fetch("http://127.0.0.1:8789/screens?n=\(n + 1)&count=2")
        up = false; do { try await a.addScreens(two); XCTFail() } catch { XCTAssertEqual(error as? AccountError, .offline) }; up = true
        try await a.addScreens(two); XCTAssertEqual(a.state?.limit, 7); XCTAssertEqual(a.state?.screens, 3); XCTAssertEqual(a.state?.most, 6)
        try await a.addScreens(two); XCTAssertEqual(a.state?.limit, 7)
        try await a.add(member: friend); try await signIn(f, friend); XCTAssertEqual(f.state?.limit, 7); XCTAssertNil(f.state?.screens)
        do { try await f.addScreens(try await fetch("http://127.0.0.1:8789/screens?n=\(n + 2)&count=1")); XCTFail() } catch { XCTAssertEqual(error as? AccountError, .said("member")) }
        do { try await a.addScreens(try await buy(n + 3)); XCTFail() } catch { XCTAssertEqual(error as? AccountError, .said("receipt")) }
        XCTAssertEqual(phone(v).state?.limit, 7) // remembered
    }

    func testBuyersOtherPhonesNeedNoTyping() async throws {
        let n = Int.random(in: 1...1_000_000_000), r = try await buy(n), v = Memory(), a = phone(v)
        try await signIn(a, "b\(n)@example.com", receipt: r)
        let w = Memory(), b = phone(w)
        await b.refresh(receipt: r); XCTAssertFalse(b.signedIn) // the iCloud mark isn't there yet: nothing is sent
        w.linked = true
        // several starts at once must not trip over each other
        await withTaskGroup(of: Void.self) { g in for _ in 0..<4 { g.addTask { await b.refresh(receipt: r) } } }
        XCTAssertTrue(b.allows(bought: true)); XCTAssertEqual(b.state?.devices.count, 2)
        try await b.remove(b.state!.devices.first { $0.me }!.id)
        XCTAssertEqual(b.state?.state, .removed); XCTAssertFalse(b.allows(bought: true))
        await b.refresh(receipt: r); XCTAssertFalse(b.allows(bought: true))
        try await b.useHere(); XCTAssertTrue(b.allows(bought: true))
        try await a.delete()
        XCTAssertFalse(a.signedIn); XCTAssertFalse(v.linked)
        await b.refresh(receipt: r); XCTAssertFalse(b.signedIn); XCTAssertFalse(w.linked) // back to the iCloud list
    }

    func testPurchaseUsedWithAnotherEmail() async throws {
        let n = Int.random(in: 1...1_000_000_000), r = try await buy(n), a = phone(Memory()), b = phone(Memory())
        try await signIn(a, "one\(n)@example.com", receipt: r)
        try await signIn(b, "two\(n)@example.com", receipt: r)
        XCTAssertEqual(b.state?.state, .nopro); XCTAssertEqual(b.elsewhere?.hasSuffix("@example.com"), true); XCTAssertTrue(b.allows(bought: true)) // who paid isn't locked out
        try await b.move(receipt: r)
        XCTAssertNil(b.elsewhere); XCTAssertEqual(b.state?.state, .active)
        await a.refresh(receipt: nil); XCTAssertEqual(a.state?.state, .nopro)
    }

    func testManagingWithACodeAndRefund() async throws {
        let n = Int.random(in: 1...1_000_000_000), mail = "m\(n)@example.com", r = try await buy(n), a = phone(Memory()), f = phone(Memory())
        try await signIn(a, mail, receipt: r); try await signIn(f, mail)
        try await f.sendManageCode()
        do { try await f.manage(code: "abc"); XCTFail() } catch { XCTAssertEqual(error as? AccountError, .said("code")) }
        try await f.manage(code: try await code(mail)); XCTAssertTrue(f.state!.manage)
        try await f.rename(f.state!.devices[0].id, "Kitchen"); XCTAssertEqual(f.state?.devices[0].name, "Kitchen")
        _ = try await fetch("http://127.0.0.1:8789/refund?n=\(n)")
        await f.refresh(receipt: nil); XCTAssertEqual(f.state?.state, .nopro); XCTAssertFalse(f.allows(bought: false))
        try await f.signOut(); XCTAssertFalse(f.signedIn)
    }

    func testStrangeAnswersDontSignOut() async throws {
        let n = Int.random(in: 1...1_000_000_000), v = Memory()
        try await signIn(phone(v), "s\(n)@example.com", receipt: try await buy(n))
        for (body, status) in [("<html>Sign in to this Wi-Fi</html>", 200), ("<html>Unauthorized</html>", 401), ("", 502), (#"{"error":"server"}"#, 500), ("[]", 200)] {
            let a = Account(base: URL(string: "http://x")!, device: "d", name: "n", vault: v) { _ in (Data(body.utf8), status) }
            await a.refresh(receipt: nil)
            XCTAssertTrue(a.signedIn, body); XCTAssertTrue(a.allows(bought: false), body)
        }
    }

    func testProfilesAndSync() async throws {
        let n = Int.random(in: 1...1_000_000_000), mail = "sync\(n)@example.com", r = try await buy(n)
        let v = Memory(), a = phone(v)
        try await signIn(a, mail, receipt: r)
        XCTAssertEqual(a.state?.state, .active)
        XCTAssertEqual(try await a.profiles().count, 0)
        let ps = try await a.addProfile(name: "Owen"); XCTAssertEqual(ps.map(\.name), ["Owen"])
        let owen = ps[0].id
        let items = [SyncItem(item: "m1", fav: true, place: 120, seen: 10, at: 10),
                     SyncItem(item: "c9", fav: true, kind: "live", seen: 5, at: 5)]
        let back = try await a.sync(profile: owen, source: "fp1", items: items)
        XCTAssertEqual(Set(back.items.map(\.item)), ["m1", "c9"])
        XCTAssertEqual(back.items.first { $0.item == "m1" }?.place, 120)

        // a second device on the same account sees the same profile and pulls the same items
        let b = phone(Memory(), "iPad")
        try await signIn(b, mail)
        XCTAssertEqual(try await b.profiles().map(\.name), ["Owen"])
        XCTAssertEqual(Set(try await b.sync(profile: owen, source: "fp1", items: []).items.map(\.item)), ["m1", "c9"])

        XCTAssertEqual(try await a.renameProfile(owen, to: "Owen H").first?.name, "Owen H")
        XCTAssertEqual(try await a.removeProfile(owen).count, 0)
    }
}
