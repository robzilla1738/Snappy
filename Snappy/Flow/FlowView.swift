import SwiftUI

/// The recording stays out of the way while the browser keeps keyboard focus.
struct FlowBar: View {
    let model: AppModel
    private var flow: FlowSession { model.flow }

    var body: some View {
        HStack(spacing: 10) {
            if let last = flow.draft.shots.last {
                Button(action: model.markUpLatest) {
                    CaptureImage(capture: last.capture(in: flow.directory), maxPixelSize: 160)
                        .frame(width: 56, height: 36)
                        .clipShape(.rect(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help("Mark up the latest screenshot")
            }
            VStack(alignment: .leading, spacing: 2) {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    HStack(spacing: 5) {
                        Image(systemName: flow.phase == .paused ? "pause.fill" : "mic.fill")
                            .foregroundStyle(flow.phase == .paused ? Color.secondary : .red)
                        Text(flow.phase == .paused ? "Paused" : FlowDraft.timestamp(flow.elapsed))
                            .monospacedDigit()
                    }
                    .font(.callout.weight(.medium))
                }
                Text("\(flow.draft.shots.count) captures")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(minWidth: 62, alignment: .leading)
            Button("Capture Area", systemImage: "camera.viewfinder", action: model.captureArea)
                .help("Capture an area · Space selects a window")
            Button("Mark Up", systemImage: "pencil.tip", action: model.markUpLatest)
                .disabled(flow.draft.shots.isEmpty)
                .help("Mark up the latest capture")
            Button(flow.phase == .paused ? "Resume" : "Pause", systemImage: flow.phase == .paused ? "play.fill" : "pause.fill",
                   action: flow.togglePause)
                .help(flow.phase == .paused ? "Resume microphone" : "Pause microphone")
            Button("Finish", action: model.finishFlow)
                .buttonStyle(.glassProminent)
                .help("Stop recording and review the session")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.glass)
        .padding(10)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
    }
}

struct FlowView: View {
    let model: AppModel
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var confirmingDiscard = false
    @State private var confirmingSave = false
    @State private var creatingFolder = false
    @State private var newFolder = ""
    @State private var options = SpeechOptions()
    private var flow: FlowSession { model.flow }

    var body: some View {
        ZStack {
            if let id = flow.editing, let shot = flow.draft.shots.first(where: { $0.id == id }) {
                MarkupEditor(url: shot.capture(in: flow.directory).url) { url in
                    flow.replaceMarkup(for: id, with: url)
                    endMarkup()
                } onCancel: {
                    endMarkup()
                }
                .id(id)
                .toolbar {
                    if flow.isCapturing {
                        ToolbarItem {
                            Button(flow.phase == .paused ? "Resume Mic" : "Pause Mic",
                                   systemImage: flow.phase == .paused ? "mic.slash" : "mic.fill",
                                   action: flow.togglePause)
                                .labelStyle(.titleAndIcon)
                        }
                    }
                }
            } else {
                switch flow.phase {
                case .idle, .requesting: setup
                case .recording, .paused: FlowBar(model: model)
                case .finishing, .transcribing:
                    VStack(spacing: 16) {
                        ProgressView()
                        Text(flow.phase == .finishing ? "Finishing captures…" : "Transcribing your walkthrough…")
                        if flow.phase == .transcribing {
                            Button("Stop Transcription", action: flow.cancelTranscription)
                        }
                    }
                case .review, .saving: review.disabled(flow.phase == .saving)
                }
            }
        }
        .frame(minWidth: 640, maxWidth: .infinity, minHeight: 480, maxHeight: .infinity)
        .onDisappear {
            flow.editing = nil
            options.token = ""
            flow.persist()
            model.windowDidClose()
        }
        .alert("New Folder", isPresented: $creatingFolder) {
            TextField("Folder name", text: $newFolder)
            Button("Cancel", role: .cancel) {}
            Button("Create") {
                model.attempt {
                    let url = try model.library.createFolder(named: newFolder)
                    model.preferences.folderName = url.lastPathComponent
                }
            }
            .disabled(newFolder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private var setup: some View {
        @Bindable var flow = flow
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Start a Flow").font(.largeTitle.weight(.semibold))
                Text("Talk as you browse. Capture a region or press Space to pick a window. Review your screenshots and narration together before saving.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                TextField("Session title (optional)", text: $flow.draft.title)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.large)
                folderPicker
                SpeechOptionsView(options: options)
                Toggle("Open markup after each screenshot", isOn: $flow.autoMarkup)
                if let message = flow.message { notice(message) }
                HStack {
                    Spacer()
                    Button("Cancel") { dismissWindow(id: "flow") }
                    Button("Start Recording", systemImage: "mic.fill") {
                        do {
                            let source = try options.source()
                            Task {
                                do {
                                    try await model.startFlow(using: source)
                                    if flow.isCapturing { dismissWindow(id: "flow") }
                                } catch { flow.message = error.localizedDescription }
                            }
                        } catch { flow.message = error.localizedDescription }
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(options.downloading || model.library.folders.isEmpty)
                }
            }
            .frame(maxWidth: 520, alignment: .leading)
            .padding(32)
            .frame(maxWidth: .infinity)
        }
        .disabled(flow.phase == .requesting)
    }

    private var folderPicker: some View {
        @Bindable var preferences = model.preferences
        return HStack {
            Picker("Save to", selection: $preferences.folderName) {
                ForEach(model.library.folders) { folder in Text(folder.path).tag(folder.path) }
            }
            .lineLimit(1)
            Button("New Folder", systemImage: "folder.badge.plus") {
                newFolder = ""
                creatingFolder = true
            }
            .labelStyle(.iconOnly)
            .help("New folder")
        }
    }

    private var review: some View {
        @Bindable var flow = flow
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                TextField("Session title", text: $flow.draft.title)
                    .font(.title.weight(.semibold))
                    .textFieldStyle(.plain)
                if let message = flow.message { notice(message) }
                if !flow.draft.transcribed && flow.hasAudio {
                    DisclosureGroup("Retry transcription") {
                        VStack(alignment: .leading, spacing: 12) {
                            SpeechOptionsView(options: options)
                            Button("Transcribe Recording") {
                                do { flow.transcribe(using: try options.source()) }
                                catch { flow.message = error.localizedDescription }
                            }
                            .disabled(options.downloading)
                        }
                        .padding(.top, 8)
                    }
                }
                TextField("Overview or feedback for all captures", text: $flow.draft.overview, axis: .vertical)
                    .textFieldStyle(.plain)
                ForEach($flow.draft.shots) { $shot in
                    let capture = shot.capture(in: flow.directory)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(capture.caption).font(.callout.weight(.medium)).lineLimit(2)
                            Spacer()
                            Button("Mark Up", systemImage: "pencil.tip") { flow.editing = shot.id }
                            Button("Remove", systemImage: "trash", role: .destructive) {
                                let id = shot.id
                                if !shot.feedback.isEmpty {
                                    flow.draft.overview = [flow.draft.overview, shot.feedback].filter { !$0.isEmpty }.joined(separator: "\n\n")
                                }
                                flow.draft.shots.removeAll { $0.id == id }
                            }
                            .labelStyle(.iconOnly)
                            .help("Remove screenshot and keep its narration in the overview")
                        }
                        CaptureImage(capture: capture, maxPixelSize: 1400)
                            .frame(height: 240)
                            .clipShape(.rect(cornerRadius: 10))
                        TextField("Feedback for this screenshot", text: $shot.feedback, axis: .vertical)
                            .textFieldStyle(.plain)
                        CaptureContext(capture: capture, text: $shot.context)
                    }
                }
            }
            .frame(maxWidth: 740, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 12) {
                Button("Discard…", role: .destructive) { confirmingDiscard = true }
                    .confirmationDialog("Discard this session and recording?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
                        Button("Discard Session", role: .destructive) {
                            model.attempt {
                                try flow.discard()
                                dismissWindow(id: "flow")
                            }
                        }
                    }
                Spacer()
                folderPicker.frame(maxWidth: 300)
                Button("Save Session") {
                    if flow.draft.transcribed { save() } else { confirmingSave = true }
                }
                .buttonStyle(.glassProminent)
                .disabled((flow.draft.shots.isEmpty && flow.draft.text.isEmpty) || options.downloading || model.library.folders.isEmpty)
                .confirmationDialog("Save without a transcript? This removes the original audio.", isPresented: $confirmingSave, titleVisibility: .visible) {
                    Button("Save Without Transcript", action: save)
                }
            }
            .padding(16)
            .background(.bar)
        }
    }

    private func notice(_ message: String) -> some View {
        Label(message, systemImage: "info.circle")
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func endMarkup() {
        flow.editing = nil
        if flow.isCapturing { dismissWindow(id: "flow") }
    }

    private func save() {
        Task {
            do {
                model.tray.savedNote = try await flow.save(in: model.library, folder: model.preferences.folderName)
                dismissWindow(id: "flow")
            } catch { flow.message = error.localizedDescription }
        }
    }
}
