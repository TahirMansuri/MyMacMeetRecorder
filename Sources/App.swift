// The small window, the menu bar item, and what the buttons do.

import AppKit
import AVFoundation
import ScreenCaptureKit
import SwiftUI

@main
struct RecorderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ObservedObject private var model = Model.shared

    var body: some Scene {
        Window("My Mac Meet Recorder", id: "main") { MainView(model: model) }
            .windowResizability(.contentSize)
            .commands { CommandGroup(replacing: .newItem) {} }
        MenuBarExtra {
            RecorderMenu(model: model)
        } label: {
            if model.phase == .recording {
                Image(systemName: "record.circle.fill")
                Text(clock(model.status.seconds))
            } else {
                Image(systemName: "record.circle")
            }
        }
    }
}

struct RecorderMenu: View {
    @ObservedObject var model: Model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if model.phase == .recording {
            Button("Stop Recording") { model.stop() }
        } else {
            Button("Start Recording") { model.start() }.disabled(model.phase != .idle)
        }
        Button("Open Window") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        Button("Show Recordings") { model.openFolder() }
        Divider()
        Button("Quit") { NSApp.terminate(nil) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { return false }

    /// Quitting during a recording finishes the file first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        return MainActor.assumeIsolated {
            let model = Model.shared
            guard model.phase != .idle else { return .terminateNow }
            model.afterEnd = { sender.reply(toApplicationShouldTerminate: true) }
            model.stop()
            return .terminateLater
        }
    }
}

func clock(_ seconds: Double) -> String {
    let whole = max(0, Int(seconds))
    return whole >= 3600 ? String(format: "%d:%02d:%02d", whole / 3600, whole / 60 % 60, whole % 60)
        : String(format: "%02d:%02d", whole / 60, whole % 60)
}

func sizeText(_ bytes: Int64) -> String { return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

struct Recording: Identifiable, Equatable {
    let url: URL
    let date: Date
    let bytes: Int64
    var id: URL { return url }
}

@MainActor
final class Model: ObservableObject {
    static let shared = Model()
    enum Phase { case idle, starting, recording, stopping }
    struct Choice: Identifiable, Hashable {
        let target: RecordingOptions.Target
        let title: String
        var id: RecordingOptions.Target { return target }
    }

    @Published private(set) var phase = Phase.idle
    @Published private(set) var status = RecordingStatus()
    @Published private(set) var message: String?
    @Published private(set) var screens: [Choice] = []
    @Published private(set) var windows: [Choice] = []
    @Published private(set) var microphones: [(id: String, name: String)] = []
    @Published private(set) var recordings: [Recording] = []
    @Published private(set) var canRecordScreen = CGPreflightScreenCaptureAccess()
    @Published private(set) var quietMicrophone = false
    @Published private(set) var quietMeeting = false
    @Published var target: RecordingOptions.Target = .display(CGMainDisplayID())
    /// "none", "" for the Mac's own choice, or a device.
    @Published var microphone: String { didSet { store.set(microphone, forKey: "microphone") } }
    @Published var quality: Quality { didSet { store.set(quality.rawValue, forKey: "quality") } }
    @Published var compatible: Bool { didSet { store.set(compatible, forKey: "compatible") } }
    @Published var folder: URL {
        didSet {
            store.set(folder.path, forKey: "folder")
            refreshRecordings()
        }
    }
    var afterEnd: (() -> Void)?

    private let store = UserDefaults.standard
    private var recorder: Recorder?
    private var activity: NSObjectProtocol?
    private var heardMicrophone = 0.0       // the second at which each was last heard
    private var heardMeeting = 0.0

    private init() {
        microphone = store.string(forKey: "microphone") ?? ""
        quality = store.string(forKey: "quality").flatMap(Quality.init) ?? .small
        compatible = store.bool(forKey: "compatible")
        folder = store.string(forKey: "folder").map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/Meetings", isDirectory: true)
        refresh()
        refreshRecordings()
    }

    // MARK: What can be recorded

    func refresh() {
        let types: [AVCaptureDevice.DeviceType] = [.microphone, .external]
        microphones = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .audio, position: .unspecified)
            .devices.map { ($0.uniqueID, $0.localizedName) }
        screens = NSScreen.screens.compactMap { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return nil }
            return Choice(target: .display(id), title: NSScreen.screens.count == 1 ? "Whole screen" : "Screen: \(screen.localizedName)")
        }
        canRecordScreen = CGPreflightScreenCaptureAccess()
        guard canRecordScreen else { return }
        Task {
            guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else { return }
            let own = ProcessInfo.processInfo.processIdentifier
            windows = content.windows.filter {
                $0.windowLayer == 0 && $0.frame.width > 200 && $0.frame.height > 150 && !($0.title ?? "").isEmpty
                    && $0.owningApplication.map { $0.processID != own } ?? false
            }
            .map { Choice(target: .window($0.windowID), title: "\($0.owningApplication?.applicationName ?? "App"): \(($0.title ?? "").prefix(60))") }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            if phase == .idle, case .window = target, !windows.contains(where: { $0.target == target }) {
                target = .display(CGMainDisplayID())
            }
        }
    }

    func refreshRecordings() {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .creationDateKey]
        let list = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)) ?? []
        recordings = list.filter { $0.pathExtension.lowercased() == "mp4" }.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
            return Recording(url: url, date: values.creationDate ?? .distantPast, bytes: Int64(values.fileSize ?? 0))
        }
        .sorted { $0.date > $1.date }
    }

    // MARK: Recording

    func start() {
        guard phase == .idle else { return }
        message = nil
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            canRecordScreen = false
            message = "Allow Screen Recording first, then open the app again."
            return
        }
        phase = .starting
        Task {
            var useMicrophone = microphone != "none"
            if useMicrophone, await !AVCaptureDevice.requestAccess(for: .audio) {
                useMicrophone = false
                message = "Your voice is not being recorded. Allow the microphone in System Settings > Privacy & Security."
            }
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let file = newFile()
                if let free = Recorder.freeSpace(file), free < 2_000_000_000 {
                    throw RecorderError("Less than 2 GB is free on this disk. Make some room first.")
                }
                let recorder = Recorder(RecordingOptions(target: target, microphone: useMicrophone ? microphone : nil,
                                                         quality: quality, compatible: compatible, file: file))
                recorder.onStatus = { [weak self] status in MainActor.assumeIsolated { self?.show(status) } }
                recorder.onEnd = { [weak self] url, problem in MainActor.assumeIsolated { self?.ended(url, problem) } }
                try await recorder.start()
                self.recorder = recorder
                (heardMicrophone, heardMeeting, quietMicrophone, quietMeeting) = (0, 0, false, false)
                status = RecordingStatus()
                activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled, .idleSystemSleepDisabled],
                                                                 reason: "Recording a meeting")
                phase = .recording
                if afterEnd != nil { stop() }           // the user quit in the meantime
            } catch {
                phase = .idle
                message = error.localizedDescription
                afterEnd?()
            }
        }
    }

    private func newFile() -> URL {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return folder.appendingPathComponent("Meeting \(format.string(from: Date())).mp4")
    }

    private func show(_ new: RecordingStatus) {
        guard phase == .recording else { return }
        status = new
        if new.microphoneLevel > 0.01 { heardMicrophone = new.seconds }
        if new.meetingLevel > 0.003 { heardMeeting = new.seconds }
        quietMicrophone = microphone != "none" && new.seconds - heardMicrophone > 30
        quietMeeting = new.seconds - heardMeeting > 30
    }

    func stop() {
        guard phase == .recording else { return }
        phase = .stopping
        recorder?.stop()
    }

    private func ended(_ url: URL?, _ problem: String?) {
        if let activity = activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        recorder = nil
        phase = .idle
        message = problem ?? url.map { "Saved “\($0.lastPathComponent)”." }
        refreshRecordings()
        afterEnd?()
    }

    // MARK: Files

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.message = "Choose where recordings are saved"
        if panel.runModal() == .OK, let url = panel.url { folder = url }
    }

    func openFolder() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }
}

// MARK: - The window

struct MainView: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if model.phase == .idle || model.phase == .starting { setup } else { running }
            if let message = model.message {
                Text(message).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if model.phase == .idle, !model.recordings.isEmpty { recent }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear { model.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if model.phase == .idle {
                model.refresh()
                model.refreshRecordings()
            }
        }
    }

    @ViewBuilder private var setup: some View {
        if !model.canRecordScreen {
            VStack(alignment: .leading, spacing: 8) {
                Text("Allow Screen Recording").font(.headline)
                Text("macOS needs your permission before an app can record the screen and the sound of a meeting. Turn it on, then open this app again.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Open Privacy Settings") {
                    _ = CGRequestScreenCaptureAccess()      // puts the app in that list
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.14)))
        }
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                Text("Record")
                Picker("Record", selection: $model.target) {
                    ForEach(model.screens) { Text($0.title).tag($0.target) }
                    if !model.windows.isEmpty {
                        Divider()
                        ForEach(model.windows) { Text($0.title).tag($0.target) }
                    }
                }
            }
            GridRow {
                Text("Microphone")
                Picker("Microphone", selection: $model.microphone) {
                    Text("Same as the Mac").tag("")
                    ForEach(model.microphones, id: \.id) { Text($0.name).tag($0.id) }
                    if !["", "none"].contains(model.microphone), !model.microphones.contains(where: { $0.id == model.microphone }) {
                        Text("Not connected (uses the Mac's)").tag(model.microphone)
                    }
                    Divider()
                    Text("Do not record my voice").tag("none")
                }
            }
            GridRow {
                Text("Quality")
                VStack(alignment: .leading, spacing: 4) {
                    Picker("Quality", selection: $model.quality) {
                        Text("Small file").tag(Quality.small)
                        Text("Medium").tag(Quality.medium)
                        Text("Best picture").tag(Quality.better)
                    }
                    .pickerStyle(.segmented)
                    Text("1080p, up to about \(sizeText(model.quality.bytesPerHour(compatible: model.compatible))) an hour")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            GridRow {
                Text("Save in")
                HStack {
                    Text(model.folder.lastPathComponent).lineLimit(1).truncationMode(.middle).help(model.folder.path)
                    Spacer()
                    Button("Change…") { model.chooseFolder() }
                }
            }
            GridRow {
                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                Toggle(isOn: $model.compatible) { EmptyView() }
                    .accessibilityLabel("Play on older Windows PCs")
                    .overlay(alignment: .leading) {
                        Text("Play on older Windows PCs (larger file)").font(.callout).fixedSize().padding(.leading, 22)
                            .onTapGesture { model.compatible.toggle() }
                    }
            }
        }
        .labelsHidden()
        Button { model.start() } label: {
            Label(model.phase == .starting ? "Starting…" : "Start Recording", systemImage: "record.circle")
                .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        .tint(.red)
        .disabled(model.phase == .starting)
        .keyboardShortcut(.defaultAction)
        Text("Tell everyone in the meeting that you are recording. Use headphones, or the others will echo in your microphone.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var running: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "record.circle.fill").foregroundStyle(.red)
            Text(clock(model.status.seconds)).font(.system(size: 34, weight: .medium).monospacedDigit())
            Spacer()
            Text(sizeText(model.status.bytes)).foregroundStyle(.secondary).monospacedDigit()
        }
        VStack(alignment: .leading, spacing: 10) {
            LevelRow(title: "Meeting", symbol: "speaker.wave.2.fill", level: model.status.meetingLevel,
                     warning: model.quietMeeting ? "No sound from the meeting for a while." : nil)
            if model.microphone != "none" {
                LevelRow(title: "You", symbol: "mic.fill", level: model.status.microphoneLevel,
                         warning: model.quietMicrophone ? "Nothing heard from your microphone for a while." : nil)
            }
        }
        Button { model.stop() } label: {
            Label(model.phase == .stopping ? "Saving…" : "Stop and Save", systemImage: "stop.fill")
                .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        .disabled(model.phase == .stopping)
        .keyboardShortcut(.defaultAction)
    }

    private var recent: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Recordings").font(.headline)
                Spacer()
                Button("Show All") { model.openFolder() }.buttonStyle(.link)
            }
            ForEach(model.recordings.prefix(4)) { recording in
                Button { NSWorkspace.shared.open(recording.url) } label: {
                    HStack {
                        Image(systemName: "play.circle")
                        Text(recording.url.deletingPathExtension().lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(sizeText(recording.bytes)).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([recording.url]) }
                }
            }
        }
    }
}

struct LevelRow: View {
    let title: String
    let symbol: String
    let level: Float
    let warning: String?

    var body: some View {
        // Hearing works in decibels: this shows -50 dB to 0 dB.
        let part = CGFloat(level > 0 ? min(1, max(0, (20 * log10f(level) + 50) / 50)) : 0)
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 20)
                Text(title).frame(width: 60, alignment: .leading)
                GeometryReader { space in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color(nsColor: .quaternaryLabelColor))
                        Capsule().fill(Color.green).frame(width: space.size.width * part)
                    }
                }
                .frame(height: 8)
                .accessibilityHidden(true)
            }
            if let warning = warning { Text(warning).font(.caption).foregroundStyle(.orange) }
        }
        .accessibilityElement(children: .combine)
    }
}
