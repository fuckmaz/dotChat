import Foundation
import Testing
@testable import DotChatCore

private func fakeHelper(_ body: String) throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dotchat-rpc-test-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appendingPathComponent("codex-fixture")
    try ("#!/usr/bin/python3\nimport sys,json,time,os,base64\n" + body).write(to: url, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    return url
}

@Suite("Codex authentication IPC", .serialized)
struct CodexRPCTests {
    @Test func fragmentedShortResponsesArriveWithoutFillingPipe() async throws {
        let executable = try fakeHelper("""
        for line in sys.stdin:
            request=json.loads(line)
            if 'id' not in request: continue
            payload=json.dumps({'id':request['id'],'result':{'fixture':True}})+'\\n'
            sys.stdout.write(payload[:9]);sys.stdout.flush();time.sleep(.02)
            sys.stdout.write(payload[9:]);sys.stdout.flush()
        """)
        // Framing is the assertion here; allow cold hosted-runner process startup.
        // The separate deadline test still enforces a short timeout.
        let rpc = CodexRPCClient(executable: executable, requestTimeout: .seconds(10))
        try await rpc.start()
        let response = try await rpc.request(method: "fixture", params: [:])
        #expect(response["fixture"].bool == true)
        await rpc.stop()
        try FileManager.default.removeItem(at: executable.deletingLastPathComponent())
    }
    @Test func processExitFailsPendingRequest() async throws {
        let executable = try fakeHelper("for line in sys.stdin:\n    sys.exit(0)\n")
        let rpc = CodexRPCClient(executable: executable, requestTimeout: .seconds(2))
        try await rpc.start()
        await #expect(throws: (any Error).self) { _ = try await rpc.request(method: "fixture", params: [:]) }
        await rpc.stop()
        try FileManager.default.removeItem(at: executable.deletingLastPathComponent())
    }
    @Test func malformedRPCResponseFailsClosed() async throws {
        let executable = try fakeHelper("for line in sys.stdin:\n    print('malformed-json',flush=True)\n")
        let rpc = CodexRPCClient(executable: executable, requestTimeout: .seconds(2))
        try await rpc.start()
        do {
            _ = try await rpc.request(method: "fixture", params: [:])
            Issue.record("Expected malformed protocol failure")
        } catch DotChatError.incompatibleCodex { }
        await rpc.stop()
        try FileManager.default.removeItem(at: executable.deletingLastPathComponent())
    }
    @Test func deadlineStopsUnresponsiveOwnedHelper() async throws {
        let executable = try fakeHelper("for line in sys.stdin:\n    time.sleep(10)\n")
        let rpc = CodexRPCClient(executable: executable, requestTimeout: .milliseconds(150))
        try await rpc.start()
        await #expect(throws: (any Error).self) { _ = try await rpc.request(method: "fixture", params: [:]) }
        #expect(await rpc.isRunning == false)
        await rpc.stop()
        try FileManager.default.removeItem(at: executable.deletingLastPathComponent())
    }
    @Test func brokerReopensExitedHelperOnReconnect() async throws {
        let executable = try fakeHelper("""
        marker=os.path.join(os.path.dirname(__file__),'starts')
        try: count=int(open(marker).read())+1
        except: count=1
        open(marker,'w').write(str(count))
        claim={'https://api.openai.com/auth':{'chatgpt_account_id':'fixture-account','chatgpt_user_id':'fixture-viewer'}}
        token='fixture.'+base64.urlsafe_b64encode(json.dumps(claim).encode()).decode().rstrip('=')+'.fixture'
        for line in sys.stdin:
            request=json.loads(line)
            if 'id' not in request: continue
            method=request['method']
            result={} if method=='initialize' else {'authMethod':'chatgpt','authToken':token,'requiresOpenaiAuth':True}
            print(json.dumps({'id':request['id'],'result':result}),flush=True)
            if method=='getAuthStatus' and count==1: sys.exit(0)
        """)
        let broker = CodexAuthBroker(executablePath: executable.path)
        let first = try await broker.credential(refresh: false)
        #expect(first.identity.accountID == "fixture-account")
        try await Task.sleep(for: .milliseconds(150))
        let second = try await broker.credential(refresh: false)
        #expect(second.identity == first.identity)
        let count = try String(contentsOf: executable.deletingLastPathComponent().appendingPathComponent("starts"), encoding: .utf8)
        #expect(count == "2")
        await broker.close()
        try FileManager.default.removeItem(at: executable.deletingLastPathComponent())
    }
}
