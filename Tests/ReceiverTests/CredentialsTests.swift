import Foundation
import Testing
@testable import Receiver

struct CredentialsTests {
    func tempStore() -> Credentials {
        let dir = FileManager.default.temporaryDirectory.appending(path: "ma-creds-\(UUID().uuidString)")
        return Credentials(fileURL: dir.appending(path: "credentials.json"))
    }

    @Test func missingFileLoadsAsNil() {
        #expect(tempStore().load() == nil)
    }

    @Test func savedTokensRoundTrip() throws {
        let store = tempStore()
        try store.save(["maToken": "ma", "haToken": "ha"])
        #expect(store.load() == ["maToken": "ma", "haToken": "ha"])
    }

    @Test func fileAndFolderAreUserOnly() throws {
        let store = tempStore()
        try store.save(["maToken": "secret"])
        let fm = FileManager.default
        let filePerms = try fm.attributesOfItem(atPath: store.fileURL.path)[.posixPermissions] as? Int
        let dirPerms = try fm.attributesOfItem(atPath: store.fileURL.deletingLastPathComponent().path)[.posixPermissions] as? Int
        #expect(filePerms == 0o600)
        #expect(dirPerms == 0o700)
    }

    @Test func corruptFileLoadsAsEmptyNotNil() throws {
        let store = tempStore()
        try store.save([:])
        try Data("not json".utf8).write(to: store.fileURL)
        #expect(store.load() == [:])
    }
}

@Suite(.serialized)
struct ProxyGateTests {
    @Test func headerOnlyGoesToThePublicHost() {
        ProxyGate.configure(publicURL: URL(string: "https://ma.example.com"), secret: "s3cret")
        defer { ProxyGate.configure(publicURL: nil, secret: "") }
        #expect(ProxyGate.request(URL(string: "https://ma.example.com/info")!).value(forHTTPHeaderField: "X-MA-Gate") == "s3cret")
        #expect(ProxyGate.request(URL(string: "wss://MA.example.com/ws")!).value(forHTTPHeaderField: "X-MA-Gate") == "s3cret")
        #expect(ProxyGate.request(URL(string: "http://192.168.1.20:8095/info")!).value(forHTTPHeaderField: "X-MA-Gate") == nil)
        #expect(ProxyGate.request(URL(string: "https://i.scdn.co/image/abc")!).value(forHTTPHeaderField: "X-MA-Gate") == nil)
        #expect(ProxyGate.request(URL(string: "https://ha.example.com/api")!).value(forHTTPHeaderField: "X-MA-Gate") == nil)
    }

    @Test func noSecretMeansNoHeader() {
        ProxyGate.configure(publicURL: URL(string: "https://ma.example.com"), secret: "")
        #expect(ProxyGate.request(URL(string: "https://ma.example.com/info")!).value(forHTTPHeaderField: "X-MA-Gate") == nil)
    }

    @Test func generatedSecretsAreLongAndHeaderSafe() {
        let a = ProxyGate.generateSecret(), b = ProxyGate.generateSecret()
        #expect(a != b)
        #expect(a.count >= 43)
        #expect(a.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
    }
}
