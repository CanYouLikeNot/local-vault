import XCTest
@testable import VaultCore

final class OwnerCheckTests: XCTestCase {
    func testPrivatePairInvitationOnlyAllowsLiveCanonicalSetupLinks() {
        let now=Date(), deadline=now.addingTimeInterval(180)
        let sample="https://test-machine.example.ts.net:9843/#pair."+String(repeating:"b",count:43)
        XCTAssertEqual(PairInvitation.link(sample,expires:deadline,now:now)?.absoluteString,sample)
        XCTAssertNil(PairInvitation.link(sample,expires:deadline,now:deadline))
        XCTAssertNil(PairInvitation.link(sample,expires:now.addingTimeInterval(400),now:now))
        for value in [sample+"x",String(sample.dropLast()),sample+"\n","file:///tmp/demo",
                      sample.replacingOccurrences(of:"pair.",with:"request."),
                      sample.replacingOccurrences(of:"https:",with:"http:"),
                      sample.replacingOccurrences(of:":9843",with:":443"),
                      sample.replacingOccurrences(of:"example.ts.net",with:"example.ts.net.evil.test"),
                      sample.replacingOccurrences(of:"test-machine",with:"name@host"),
                      sample.replacingOccurrences(of:"/#",with:"/?x=1#")] {
            XCTAssertNil(PairInvitation.link(value,expires:deadline,now:now))
        }
    }

    @MainActor func testTimeoutRemainsResponsiveAndLateSuccessIsDiscarded() async {
        let gate = OwnerCheck()
        let blocked = DispatchSemaphore(value: 0)
        let timeout = expectation(description: "timeout")
        let returned = expectation(description: "late worker")
        var replies = 0
        gate.start(timeout: 0.08, work: { _ in
            _ = blocked.wait(timeout: .now() + 3)
            returned.fulfill()
            return "late"
        }) { result in
            replies += 1
            guard case .failure(VaultFailure.timedOut) = result else { XCTFail("unexpected completion"); return }
            timeout.fulfill()
        }
        XCTAssertTrue(gate.running)
        await fulfillment(of: [timeout], timeout: 2)
        XCTAssertFalse(gate.running)
        let retried = expectation(description: "fresh request")
        gate.start(timeout: 2, work: { _ in
            blocked.signal()
            Thread.sleep(forTimeInterval: 0.05)
            return "fresh"
        }) { result in
            XCTAssertEqual(try? result.get(),"fresh")
            retried.fulfill()
        }
        await fulfillment(of: [returned, retried], timeout: 3)
        XCTAssertEqual(replies,1)
        XCTAssertFalse(gate.running)
    }
    @MainActor func testCancelTwiceAndConcurrentStartNeverCommits() async throws {
        let gate = OwnerCheck()
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let returned = expectation(description:"discarded")
        let blocked = DispatchSemaphore(value:0)
        var cancellations = 0
        gate.start(work: { _ in
            _ = blocked.wait(timeout:.now()+2)
            returned.fulfill()
            return Data("fictional".utf8)
        }) { result in
            if case .success(let value) = result { try? PrivateFiles.write(value,to:temp,createOnly:true) }
            if case .failure(VaultFailure.cancelled) = result { cancellations += 1 }
        }
        gate.start(work:{ _ in XCTFail("concurrent worker") }) { result in
            guard case .failure(VaultFailure.unavailable) = result else { XCTFail(); return }
        }
        gate.cancel();gate.cancel()
        blocked.signal()
        await fulfillment(of:[returned],timeout:3)
        try await Task.sleep(nanoseconds:50_000_000)
        XCTAssertFalse(FileManager.default.fileExists(atPath:temp.path))
        XCTAssertEqual(cancellations,1)
        XCTAssertFalse(gate.running)
    }
    @MainActor func testBlockedStoreHasNoVerifier() throws {
        let store=Store(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        XCTAssertThrowsError(try store.verifier("Unit test"))
        XCTAssertFalse(store.exists)
        XCTAssertFalse(store.unlocked)
    }
}
