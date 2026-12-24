import LookseeCore
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

final class SettingsWindow {
    private let window: NSWindow

    init(model: AppModel) {
        let host = NSHostingController(rootView: SettingsView().environment(model))
        host.sizingOptions = .preferredContentSize
        window = NSWindow(contentViewController: host)
        window.title = "Looksee Settings"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
    }

    func show() {
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}

private struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var isChoosing = false
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                let progress = model.progress
                LabeledContent("Ready to search") {
                    Text(progress.phase == .glancing ? "\(progress.done.formatted()) of \(progress.total.formatted()) images"
                        : model.hasSeenEverything ? "All \(model.records.count.formatted()) images" : "Finding images").monospacedDigit()
                }
                if progress.phase == .glancing {
                    ProgressView(value: Double(progress.done), total: Double(max(1, progress.total))).tint(Color.marker)
                }
                if progress.phase == .describing || progress.phase == .reading {
                    LabeledContent("Extra detail") { Text(progress.sentence(timeLeft: model.timeLeft) ?? "").monospacedDigit() }
                    ProgressView(value: Double(progress.done), total: Double(max(1, progress.total))).tint(Color.marker)
                    Text("You can already search everything. Looksee is also reading small text and writing a short description of each image, which makes results more precise. It pauses on battery.")
                        .foregroundStyle(.secondary)
                }
                if model.describer == .turnedOff {
                    Text("Turn on Apple Intelligence in System Settings for more precise results.").foregroundStyle(.secondary)
                }
            }
            Section("Look for images in") {
                ForEach($model.places) { $place in
                    Toggle(place.name, isOn: $place.isOn).help(place.path)
                }
                Button("Add Folder…") { isChoosing = true }
            }
            Section {
                LabeledContent("Open from anywhere", value: HotKey.label)
                Toggle("Open at login", isOn: $opensAtLogin)
            } footer: {
                Text("Everything stays on this Mac.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: model.places.map(\.isOn)) { model.startLooking() }
        .onChange(of: opensAtLogin) {
            do {
                if opensAtLogin { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                opensAtLogin = SMAppService.mainApp.status == .enabled
            }
        }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.folder], allowsMultipleSelection: true) { result in
            for folder in (try? result.get()) ?? [] { model.add(folder) }
        }
    }
}

extension Indexer.Progress {
    func sentence(timeLeft: Duration?) -> String? {
        let count = "\(done.formatted()) of \(total.formatted())"
        let ending = switch pause {
        case .savingPower: ", paused to save power"
        case .onBattery: ", continues when plugged in"
        case nil: timeLeft.map { ", \($0.roughly.lowercased()) left" } ?? ""
        }
        return switch phase {
        case .idle: nil
        case .looking: "Finding images"
        case .glancing: "\(count) images ready to search\(ending)"
        case .reading, .describing: "\(count)\(ending)"
        }
    }
}
