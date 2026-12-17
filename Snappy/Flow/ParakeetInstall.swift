import CryptoKit
import Darwin
import Foundation

nonisolated enum ParakeetInstall {
    private static let name = "parakeet-tdt-0.6b-v2-coreml"
    private static let revision = "ee09c569f73759e6d44c9bd16766f477b2b36d39"
    private static let destination = URL.applicationSupportDirectory.appending(path: "Snappy/Models/\(name)", directoryHint: .isDirectory)

    static var detected: URL? {
        [
            destination,
            URL.applicationSupportDirectory.appending(path: "FluidAudio/Models/\(name)", directoryHint: .isDirectory),
        ].first { (try? validate($0)) != nil }
    }

    static func validate(_ url: URL) throws {
        guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        // FluidAudio caches can omit analytics and metadata. Don't read 464 MB of weights on the UI thread.
        for file in manifest where !file.path.contains("/analytics/") && !file.path.hasSuffix("/metadata.json") {
            let local = url.appending(path: file.path)
            try file.checkSize(at: local)
            if !file.path.hasSuffix("/weight.bin") { try file.checkDigest(at: local) }
        }
    }

    @concurrent static func download(progress: @escaping @MainActor @Sendable (Double) -> Void) async throws -> URL {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        return try await install(at: destination, files: manifest, session: session, progress: progress)
    }

    @concurrent static func install(at destination: URL, files: [Artifact], session: URLSession,
                                    progress: @escaping @MainActor @Sendable (Double) -> Void) async throws -> URL {
        try Task.checkCancellation()
        let manager = FileManager.default
        if manager.fileExists(atPath: destination.path) {
            for file in files {
                let local = destination.appending(path: file.path)
                do {
                    try file.checkSize(at: local)
                    try file.checkDigest(at: local)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    throw Failure.conflict(destination)
                }
            }
            await progress(1)
            return destination
        }

        let parent = destination.deletingLastPathComponent()
        let staging = parent.appending(path: ".\(UUID())", directoryHint: .isDirectory)
        try manager.createDirectory(at: parent, withIntermediateDirectories: true)
        try manager.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: staging) }

        let total = files.reduce(0) { $0 + $1.size }
        var completed = 0
        await progress(0)
        for file in files {
            try Task.checkCancellation()
            let local = staging.appending(path: file.path)
            try manager.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
            let temporary = try await fetch(file, session: session) { [completed] bytes in
                progress(Double(completed + bytes) / Double(total))
            }
            defer { try? manager.removeItem(at: temporary) }
            try Task.checkCancellation()
            try file.checkSize(at: temporary)
            try file.checkDigest(at: temporary)
            try manager.moveItem(at: temporary, to: local)
            completed += file.size
            if completed < total { await progress(Double(completed) / Double(total)) }
        }

        try Task.checkCancellation()
        // A concurrent install or a newly created user folder must never be replaced.
        guard renamex_np(staging.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            let code = errno
            if code == EEXIST { throw Failure.conflict(destination) }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        await progress(1)
        return destination
    }

    @MainActor private static func fetch(_ file: Artifact, session: URLSession,
                                         report: @escaping @MainActor @Sendable (Int) -> Void) async throws -> URL {
        let url = URL(string: "https://huggingface.co/FluidInference/\(name)/resolve/\(revision)/\(file.path)")!
        // Async URLSession downloads don't call didWriteData. This session handles one file at a time.
        let monitor = Task {
            var last = 0
            while !Task.isCancelled {
                try await Task.sleep(for: .milliseconds(100))
                guard let task = await session.allTasks.first, !Task.isCancelled else { continue }
                let bytes = Int(task.countOfBytesReceived)
                if bytes > last, bytes < file.size {
                    report(bytes)
                    last = bytes
                }
            }
        }
        defer { monitor.cancel() }
        do {
            let (temporary, response) = try await session.download(from: url)
            let status = (response as? HTTPURLResponse)?.statusCode
            guard status == 200 else {
                try? FileManager.default.removeItem(at: temporary)
                throw Failure.server(status)
            }
            return temporary
        } catch let error as URLError {
            if error.code == .cancelled || Task.isCancelled { throw CancellationError() }
            throw Failure.network(error)
        }
    }

    private enum Failure: LocalizedError {
        case invalid(String), conflict(URL), server(Int?), network(URLError)

        var errorDescription: String? {
            switch self {
            case .invalid(let path):
                "Missing or invalid \(path). Choose the complete Parakeet v2 Core ML folder or download it again."
            case .conflict(let url):
                "An incomplete or different model exists at \(url.path). Move it aside before downloading Parakeet v2."
            case .server(let status):
                "Hugging Face couldn’t serve Parakeet v2\(status.map { " (HTTP \($0))" } ?? ""). Try again later."
            case .network(let error):
                "Parakeet v2 download failed. \(error.localizedDescription) Try again or choose a local model."
            }
        }
    }

    struct Artifact {
        let path: String
        let size: Int
        let sha256: String

        init(_ path: String, _ size: Int, _ sha256: String) {
            self.path = path
            self.size = size
            self.sha256 = sha256
        }

        func checkSize(at url: URL) throws {
            guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isReadableKey]),
                  info.isRegularFile == true, info.isReadable == true, info.fileSize == size
            else { throw Failure.invalid(path) }
        }

        func checkDigest(at url: URL) throws {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var hash = SHA256()
            while let chunk = try handle.read(upToCount: 1 << 20) {
                try Task.checkCancellation()
                hash.update(data: chunk)
            }
            guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == sha256 else {
                throw Failure.invalid(path)
            }
        }
    }

    // NVIDIA Parakeet TDT 0.6B v2, Core ML conversion by FluidInference (CC BY 4.0).
    // https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v2-coreml
    static let manifest: [Artifact] = [
        .init("Decoder.mlmodelc/analytics/coremldata.bin", 243, "46de1a6fe2e49d19a2125bc91acf020df7f2aea84ba821532aade8427a440b05"),
        .init("Decoder.mlmodelc/coremldata.bin", 554, "d200ca07694a347f6d02a3886a062ae839831e094e443222f2e48a14945966a8"),
        .init("Decoder.mlmodelc/metadata.json", 3427, "90a279b822496316458febc0ce761ab05954fadd9d66aa97bea077a35fc8f2b2"),
        .init("Decoder.mlmodelc/model.mil", 13106, "7b95a5a6b672c652000348a67b6d4d92bb8e176b978c6666fe73c28a4d7ec579"),
        .init("Decoder.mlmodelc/weights/weight.bin", 14429952, "27d26890221d82322c1092fd99d7b40578e435d5cf4b83c887c42603caf97aba"),
        .init("Encoder.mlmodelc/analytics/coremldata.bin", 243, "42e638870d73f26b332918a3496ce36793fbb413a81cbd3d16ba01328637a105"),
        .init("Encoder.mlmodelc/coremldata.bin", 485, "4def7aa848599ad0e17a8b9a982edcdbf33cf92e1f4b798de32e2ca0bc74b030"),
        .init("Encoder.mlmodelc/metadata.json", 2926, "58222fbc48c13c49d9715567803cd50cb9c23e4360462e0f8ffcea59a2c73c63"),
        .init("Encoder.mlmodelc/model.mil", 959769, "ed7b19156ca29fa7dfd6891deb9fda4b0e8893f68597c985d135736546a43808"),
        .init("Encoder.mlmodelc/weights/weight.bin", 445187200, "4adc7ad44f9d05e1bffeb2b06d3bb02861a5c7602dff63a6b494aed3bf8a6c3e"),
        .init("JointDecision.mlmodelc/analytics/coremldata.bin", 243, "f1183ba213bb94a918c8d2cad19ab045320618f97f6ca662245b3936d7b090f7"),
        .init("JointDecision.mlmodelc/coremldata.bin", 534, "e2c6752f1c8cf2d3f6f26ec93195c9bfa759ad59edf9f806696a138154f96f11"),
        .init("JointDecision.mlmodelc/metadata.json", 2936, "ba8d309417b9acd4a175fdb15687de6a941db2f5b06666a60e7cf3cc8e2d3c3c"),
        .init("JointDecision.mlmodelc/model.mil", 9722, "93bf82042235127cb81ab537dcae47a1c2e7e242ce4ffdaf772981b45eedc4f0"),
        .init("JointDecision.mlmodelc/weights/weight.bin", 3453388, "ca22a65903a05e64137677da608077578a8606090a598abf4875fa6199aaa19d"),
        .init("Preprocessor.mlmodelc/analytics/coremldata.bin", 243, "03ab3c1327a054c54c07a40325db967ec574f2c91dcc8192bfa44aa561bcf2d8"),
        .init("Preprocessor.mlmodelc/coremldata.bin", 494, "d88ea1fc349459c9e100d6a96688c5b29a1f0d865f544be103001724b986b6d6"),
        .init("Preprocessor.mlmodelc/metadata.json", 2974, "fb16c581ff5e1b962e7cb2181ed892cd32f9f84c12b6e80ff3e089f28e35bcbb"),
        .init("Preprocessor.mlmodelc/model.mil", 27166, "3e06d16fd061294c8a75be68c43a3b1ed1f593d4a9c35249e9cdbccadc59721e"),
        .init("Preprocessor.mlmodelc/weights/weight.bin", 298880, "a5f7df6c7f47147ae9486fe18cc7792f9a44d093ec3c6a11e91ef2dc363c48dc"),
        .init("parakeet_vocab.json", 18762, "57019fe3c745772ca83a1b048a4bb951cd51329504ea33d4d83316b96e279a97"),
    ]
}
