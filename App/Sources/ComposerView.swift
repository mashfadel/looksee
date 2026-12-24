import LookseeCore
import SwiftUI

/// One piece of glass. It starts as a search field and opens downward when there is something to show.
struct ComposerView: View {
    static let width: CGFloat = 780
    static let tallest: CGFloat = 640
    static let fieldHeight: CGFloat = 60

    let openSettings: () -> Void
    let dismiss: () -> Void
    @Environment(AppModel.self) private var model
    @State private var layout = WallLayout()

    private let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
    private let footerHeight: CGFloat = 64
    private let padding: CGFloat = 14

    var body: some View {
        VStack(spacing: 0) {
            if model.needsWelcome {
                WelcomeView()
            } else {
                SearchField().frame(height: Self.fieldHeight)
                if StatusView.isNeeded(model) { StatusView(openSettings: openSettings).transition(.opacity) }
                if let record = model.selected, !model.shown.isEmpty {
                    results
                    FooterView(record: record, dismiss: dismiss).frame(height: footerHeight)
                } else if model.isSearching {
                    SearchingView().transition(.opacity)
                }
            }
        }
        .frame(width: Self.width)
        .clipShape(shape)
        .glassEffect(.regular, in: shape)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { model.glassHeight = $0 }
        .shadow(color: .black.opacity(0.22), radius: 28, y: 14)
        .scaleEffect(model.isPresented ? 1 : 0.97, anchor: .top)
        .opacity(model.isPresented ? 1 : 0)
        .animation(.easeOut(duration: 0.15), value: model.isPresented)
        .padding(ComposerPanel.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .onChange(of: model.shown, initial: true) { arrange() }
        .animation(.spring(duration: 0.42, bounce: 0.1), value: model.isSearching)
        .animation(.smooth, value: model.hasSeenEverything)
    }

    private var results: some View {
        ZStack {
            WallView(layout: layout, size: CGSize(width: Self.width, height: resultsHeight), padding: padding)
                .opacity(model.isEnlarged ? 0 : 1)
            if model.isEnlarged, let record = model.selected {
                LargeView(record: record)
                    .padding(.horizontal, padding)
                    .padding(.top, 2)
                    .transition(.opacity.combined(with: .scale(0.94)))
            }
        }
        .frame(width: Self.width, height: resultsHeight)
        .clipped()
        .transition(.opacity)
    }

    private var resultsHeight: CGFloat {
        let most = min(model.availableHeight, Self.tallest) - Self.fieldHeight - footerHeight
            - (StatusView.isNeeded(model) ? StatusView.height : 0)
        return model.isEnlarged ? most : min(most, layout.height + padding)
    }

    private func arrange() {
        // A few results get more room each than a whole library does.
        let count = model.shown.count
        let rowHeight: CGFloat = count <= 2 ? 300 : count <= 6 ? 200 : 150
        layout = WallLayout(
            ratios: model.shown.map { model.records[$0]?.aspectRatio ?? 1.6 },
            width: Self.width - padding * 2, rowHeight: rowHeight, spacing: 8
        )
        model.layout = layout
    }
}

private struct SearchField: View {
    @Environment(AppModel.self) private var model
    @FocusState private var isFocused: Bool

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 14) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(model.isAnswering ? Color.marker : .secondary)
                .symbolEffect(.breathe, isActive: model.isAnswering)
            ZStack(alignment: .leading) {
                if model.text.isEmpty { Suggestion() }
                TextField("", text: $model.text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 23))
                    .focused($isFocused)
                    .accessibilityLabel("Describe the image")
            }
        }
        .padding(.horizontal, 22)
        .contentShape(.rect)
        .onTapGesture { isFocused = true }
        .onChange(of: model.focusRequests, initial: true) {
            isFocused = true
            Task { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) }
        }
    }
}

/// Placeholder text that rotates through examples, to show that plain descriptions work.
private struct Suggestion: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var index = 0
    private let examples = [
        "Describe an image", "Boarding pass to Lisbon", "That pasta recipe", "Wifi password", "Error in the terminal",
        "Red shoes from last month",
    ]

    var body: some View {
        ZStack(alignment: .leading) {
            Text(examples[index])
                .font(.system(size: 23))
                .foregroundStyle(.primary.opacity(0.42))
                .id(index)
                .transition(.asymmetric(
                    insertion: .offset(y: 10).combined(with: .opacity), removal: .offset(y: -10).combined(with: .opacity)
                ))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: model.isPresented) {
            index = 0
            guard model.isPresented, !reduceMotion else { return }
            while true {
                do { try await Task.sleep(for: .seconds(3.5)) } catch { return }
                withAnimation(.smooth(duration: 0.4)) { index = (index + 1) % examples.count }
            }
        }
    }
}

/// What the selected image is, and what you can do with it.
private struct FooterView: View {
    let record: ImageRecord
    let dismiss: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(record.summary.isEmpty ? record.fileName : record.summary)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .help(record.summary)
                Text("\(record.created.formatted(date: .abbreviated, time: .shortened)) in \(record.url.deletingLastPathComponent().lastPathComponent)")
                    .font(.system(size: 12))
                    .foregroundStyle(.primary.opacity(0.65))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(model.copied == .image ? "Copied" : "Copy", systemImage: model.copied == .image ? "checkmark" : "doc.on.doc") {
                model.copyImage(record)
            }
            .help("Copy the image (⌘C)")
            if !record.lines.isEmpty {
                Button(model.copied == .text ? "Copied" : "Copy Text", systemImage: model.copied == .text ? "checkmark" : "text.viewfinder") {
                    model.copyText(record)
                }
                .help("Copy the text in the image (⌥⌘C)")
            }
            Button("Show in Finder", systemImage: "folder") {
                Actions.reveal(record)
                dismiss()
            }
            .labelStyle(EvenIcon())
            .help("Show in Finder (⌘R)")
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .labelStyle(EvenLabel())
        .padding(.leading, 22)
        .padding(.trailing, 14)
    }

    // Symbols differ in height, which would make each button a slightly different size.
    private struct EvenLabel: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 6) {
                configuration.icon.frame(height: 16)
                configuration.title
            }
            .frame(height: 18)
        }
    }

    private struct EvenIcon: LabelStyle {
        func makeBody(configuration: Configuration) -> some View { configuration.icon.frame(height: 18) }
    }
}

/// First run. Lives in the same glass as everything else.
private struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isLit = false

    var body: some View {
        HStack(spacing: 34) {
            LogoMark(isLit: isLit).frame(width: 104)
            VStack(alignment: .leading, spacing: 6) {
                Text("Describe it, find it").font(.system(size: 28, weight: .semibold))
                Text("Type what was in a picture or screenshot and Looksee brings it up.\nPress \(HotKey.label) from any app.")
                    .font(.system(size: 15))
                    .foregroundStyle(.primary.opacity(0.7))
                HStack(spacing: 10) {
                    Button { model.start(everything: true) } label: {
                        Text("Search All My Images").foregroundStyle(.black).padding(.horizontal, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.marker)
                    Button { model.start(everything: false) } label: { Text("Just Screenshots").padding(.horizontal, 6) }
                        .buttonStyle(.bordered)
                }
                .buttonBorderShape(.capsule)
                .controlSize(.extraLarge)
                .padding(.top, 12)
                Text("Images are read on this Mac and never leave it. macOS will ask about each folder.")
                    .font(.system(size: 12))
                    .foregroundStyle(.primary.opacity(0.7))
                    .padding(.top, 8)
            }
            Spacer(minLength: 0)
        }
        .padding(36)
        .onAppear { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.7).delay(0.6)) { isLit = true } }
    }
}
