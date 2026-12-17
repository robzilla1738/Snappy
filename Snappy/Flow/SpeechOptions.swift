import SwiftUI

@Observable final class SpeechOptions {
    var usesEndpoint: Bool
    var address: String
    var model: String
    var timestamps: Bool
    var token = ""
    var directory: URL?
    var downloading = false
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        usesEndpoint = defaults.bool(forKey: "flow.endpoint.enabled")
        address = defaults.string(forKey: "flow.endpoint.url") ?? ""
        model = defaults.string(forKey: "flow.endpoint.model") ?? "whisper-1"
        timestamps = defaults.object(forKey: "flow.endpoint.timestamps") as? Bool ?? true
        if let path = defaults.string(forKey: "flow.model"),
           FileManager.default.fileExists(atPath: path) {
            directory = URL(filePath: path, directoryHint: .isDirectory)
        } else {
            directory = ParakeetInstall.detected
        }
    }

    func source() throws -> SpeechSource {
        let source: SpeechSource
        if usesEndpoint {
            let endpoint = try TranscriptionEndpoint(address: address, model: model, token: token, timestamps: timestamps)
            defaults.set(endpoint.url.absoluteString, forKey: "flow.endpoint.url")
            defaults.set(endpoint.model, forKey: "flow.endpoint.model")
            defaults.set(timestamps, forKey: "flow.endpoint.timestamps")
            source = .endpoint(endpoint)
        } else {
            guard let directory else { throw FlowError.missingModel }
            do {
                try ParakeetInstall.validate(directory)
            } catch {
                self.directory = nil
                defaults.removeObject(forKey: "flow.model")
                throw error
            }
            defaults.set(directory.path, forKey: "flow.model")
            source = .parakeet(directory)
        }
        defaults.set(usesEndpoint, forKey: "flow.endpoint.enabled")
        return source
    }
}

struct SpeechOptionsView: View {
    @Bindable var options: SpeechOptions
    @State private var progress: Double = 0
    @State private var choosing = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Transcription", selection: $options.usesEndpoint) {
                Text("On This Mac").tag(false)
                Text("Custom Endpoint").tag(true)
            }
            .pickerStyle(.segmented)
            .disabled(options.downloading)
            .onChange(of: options.usesEndpoint) { errorMessage = nil }
            if options.usesEndpoint {
                TextField("https://…/v1/audio/transcriptions", text: $options.address)
                    .accessibilityLabel("Transcription endpoint")
                    .onChange(of: options.address) { options.token = "" }
                HStack {
                    TextField("Model", text: $options.model)
                    SecureField("Bearer token (optional)", text: $options.token)
                }
                Toggle("Request timestamps (verbose JSON)", isOn: $options.timestamps)
                Text("When you finish, Snappy sends audio only to this OpenAI-compatible endpoint. Tokens are not saved. Without timestamps, speech goes in the overview.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                HStack {
                    Label("Parakeet v2 · English", systemImage: "waveform")
                        .font(.headline)
                    Spacer()
                    if options.downloading {
                        ProgressView(value: progress).frame(width: 120)
                        Button("Cancel") { options.downloading = false }
                    } else {
                        Button("Choose Folder…") { choosing = true }
                        if options.directory == nil {
                            Button("Download") {
                                progress = 0
                                errorMessage = nil
                                options.downloading = true
                            }
                        }
                    }
                }
                if let directory = options.directory {
                    Text((directory.path as NSString).abbreviatingWithTildeInPath)
                        .lineLimit(1).truncationMode(.middle).help(directory.path)
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Download the model (464 MB) or choose its folder. Transcription runs offline.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Text("NVIDIA Parakeet · [Core ML by FluidInference](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v2-coreml) · [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("Your recording stays in a local draft until you save or discard. Only screenshots and text go into the saved note.")
                .font(.callout).foregroundStyle(.secondary)
            if let errorMessage { Text(errorMessage).foregroundStyle(.red) }
        }
        .textFieldStyle(.roundedBorder)
        .padding(16)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            do {
                let directory = try result.get()
                try ParakeetInstall.validate(directory)
                options.directory = directory
                errorMessage = nil
            } catch { errorMessage = error.localizedDescription }
        }
        .task(id: options.downloading) {
            guard options.downloading else { return }
            do {
                options.directory = try await ParakeetInstall.download { progress = $0 }
            } catch {
                if !Task.isCancelled { errorMessage = error.localizedDescription }
            }
            options.downloading = false
        }
    }
}
