import Foundation
import Testing

struct ParakeetInstallTests {
    private let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private var destination: URL { root.appending(path: "model", directoryHint: .isDirectory) }
    private let digest = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" // abc

    @Test func manifestPinsOnlyTheV2Pipeline() {
        let files = ParakeetInstall.manifest
        let bundles = ["Preprocessor", "Encoder", "Decoder", "JointDecision"]
        let components = ["analytics/coremldata.bin", "coremldata.bin", "metadata.json", "model.mil", "weights/weight.bin"]
        let paths = bundles.flatMap { name in components.map { "\(name).mlmodelc/\($0)" } } + ["parakeet_vocab.json"]
        #expect(files.map(\.path).sorted() == paths.sorted())
        #expect(files.reduce(0) { $0 + $1.size } == 464_413_247)
        #expect(files.allSatisfy { $0.sha256.count == 64 && $0.sha256.allSatisfy(\.isHexDigit) })
    }

    @Test func validationRejectsRemoteURLsAndIncompleteFolders() throws {
        #expect(throws: CocoaError.self) { try ParakeetInstall.validate(URL(string: "https://example.invalid")!) }
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["Preprocessor", "Encoder", "Decoder", "JointDecision"] {
            try FileManager.default.createDirectory(at: root.appending(path: "\(name).mlmodelc"), withIntermediateDirectories: true)
        }
        try Data("{}".utf8).write(to: root.appending(path: "parakeet_vocab.json"))
        #expect(throws: (any Error).self) { try ParakeetInstall.validate(root) }
    }

    @Test func publishesOnlyVerifiedFilesAndReusesAnExistingInstall() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        var values: [Double] = []
        let url = try await install { fraction in
            values.append(fraction)
            #expect(FileManager.default.fileExists(atPath: destination.path) == (fraction == 1))
        }
        #expect(url == destination)
        #expect(values == [0, 0.5, 1])
        #expect(try Data(contentsOf: url.appending(path: "weights/weight.bin")) == Data("abc".utf8))
        values.removeAll()
        _ = try await install { values.append($0) }
        #expect(values == [1])
    }

    @Test(arguments: ["corrupt", "truncated", "unavailable"])
    func rejectsBadDownloadsWithoutPublishingOrLeavingStaging(_ response: String) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        await #expect(throws: (any Error).self) {
            try await install(last: response) { #expect($0 < 1) }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    @Test func cancellationDiscardsPartiallyVerifiedDownload() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let task = Task {
            try await install { fraction in
                if fraction == 0.5 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    @Test func neverReplacesAnExistingFolderEvenIfItAppearsDuringTransfer() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        await #expect(throws: (any Error).self) {
            try await install { fraction in
                if fraction == 0.5 {
                    try? FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
                }
            }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
        let userFile = destination.appending(path: "keep")
        try Data("mine".utf8).write(to: userFile)
        await #expect(throws: (any Error).self) { try await install { _ in Issue.record("Unexpected download") } }
        #expect(try Data(contentsOf: userFile) == Data("mine".utf8))
    }

    private func install(last: String = "weights/weight.bin",
                         progress: @escaping @MainActor @Sendable (Double) -> Void) async throws -> URL {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ModelResponse.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        return try await ParakeetInstall.install(at: destination, files: [
            .init("graph", 3, digest),
            .init(last, 3, digest),
        ], session: session, progress: progress)
    }
}

private nonisolated final class ModelResponse: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let status = url.lastPathComponent == "unavailable" ? 503 : 200
        let body = switch url.lastPathComponent {
        case "corrupt": "xyz"
        case "truncated": "ab"
        default: "abc"
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
