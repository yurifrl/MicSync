import AppKit
import KeyboardShortcuts
import SwiftUI

// Settings window content. Sections: Behavior, Shortcuts, About. All UI in
// code; the recorder is KeyboardShortcuts' standard capture control.
struct SettingsView: View {
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject private var gamepad = GamePadMonitor.shared

    var body: some View {
        Form {
            Section("Behavior") {
                Toggle("Show HUD popup", isOn: $viewModel.hudEnabled)
                Toggle("Play sound on change", isOn: $viewModel.soundEnabled)
                Toggle("Debug console", isOn: $viewModel.debugEnabled)
                Toggle("Launch at Login", isOn: Binding(
                    get: { viewModel.launchAtLogin },
                    set: { viewModel.launchAtLogin = $0 }
                ))
            }

            Section("Shortcuts") {
                shortcutRow("Toggle Mic", name: .toggleMic, pad: "toggle")
                shortcutRow("Mute", name: .muteMic, pad: "mute")
                shortcutRow("Unmute", name: .unmuteMic, pad: "unmute")
                shortcutRow("Push to Talk", name: .pushToTalk, pad: "ptt")
                gamepadStatus
            }

            Section("Chrome Extension") {
                extensionRow
            }

            Section("Remote Control") {
                Toggle("Allow remote control over LAN", isOn: $viewModel.remoteEnabled)
                if viewModel.remoteEnabled {
                    remoteDetails
                } else {
                    Text("Let a phone mute/unmute your mic from the same network. Off by default: this opens a local network port.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Section("About") {
                aboutBlock
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
    }

    // Token + QR, shown only while the listener is enabled.
    @ViewBuilder
    private var remoteDetails: some View {
        let url = viewModel.pairingURL
        VStack(alignment: .leading, spacing: 6) {
            Text("Pairing URL")
                .font(.caption)
                .foregroundColor(.secondary)
            HStack(spacing: 8) {
                Text(url ?? "Generating…")
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .truncationMode(.middle)
                if url != nil {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(url ?? "", forType: .string)
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .help("Copy pairing URL")
                }
            }
            if let qr = QRCodeImage(url: url) {
                qr
            }
            HStack {
                Button("Regenerate Token") { viewModel.regenerateToken() }
                Text("Invalidates the old pairing URL.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func shortcutRow(
        _ label: String,
        name: KeyboardShortcuts.Name,
        pad action: String
    ) -> some View {
        HStack {
            Text(label)
            Spacer()
            InputRecorder(viewModel: viewModel, name: name, action: action)
        }
    }

    // One recorder per action: click it, then press a keyboard shortcut or a
    // pad button — whichever arrives first gets recorded. The row holds one
    // of each (shown side by side), so recording a key leaves the pad button
    // alone and vice versa; ✕ clears both.
    private struct InputRecorder: View {
        @ObservedObject var viewModel: SettingsViewModel
        let name: KeyboardShortcuts.Name
        let action: String

        @State private var keyMonitor: Any?
        @State private var hotkeysWereEnabled = true

        private var recording: Bool { viewModel.recordingAction == action }
        private var shortcut: KeyboardShortcuts.Shortcut? { KeyboardShortcuts.getShortcut(for: name) }
        private var padLabel: String? { GamePadMonitor.label(for: action) }
        private var bound: Bool { shortcut != nil || padLabel != nil }

        var body: some View {
            HStack(spacing: 6) {
                Button(action: toggle) {
                    Text(title)
                        .font(.callout)
                        .lineLimit(1)
                        .frame(minWidth: 108)
                        .padding(.vertical, 5)
                        .padding(.horizontal, 10)
                }
                .buttonStyle(.bordered)
                .tint(recording ? .accentColor : nil)
                .help("Click, then press a keyboard shortcut or a gamepad button")

                if bound && !recording {
                    Button(action: clear) {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain)
                    .foregroundColor(.secondary)
                    .help("Clear this action's shortcuts (key and pad)")
                }
            }
            .onChange(of: recording) { now in
                if now { begin() } else { end() }
            }
            .onDisappear { if recording { viewModel.recordingAction = nil } }
        }

        private var title: String {
            if recording { return "Press key or pad…" }
            let parts = [shortcut?.description, padLabel].compactMap { $0 }
            return parts.isEmpty ? "Record" : parts.joined(separator: "  ·  ")
        }

        private func toggle() {
            viewModel.recordingAction = recording ? nil : action
        }

        private func clear() {
            KeyboardShortcuts.setShortcut(nil, for: name)
            GamePadMonitor.bind(nil, for: action)
        }

        // Both sources listen at once; the first input wins and ends the
        // session, which is what retires the other listener.
        private func begin() {
            hotkeysWereEnabled = KeyboardShortcuts.isEnabled
            KeyboardShortcuts.isEnabled = false
            GamePadMonitor.shared.beginCapture(action)
            GamePadMonitor.shared.onCapture = { capturedAction, _ in
                guard capturedAction == action else { return }
                viewModel.recordingAction = nil
            }
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
                guard viewModel.recordingAction == action else { return event }
                if event.keyCode == 53 { // Escape cancels.
                    viewModel.recordingAction = nil
                    return nil
                }
                guard let captured = KeyboardShortcuts.Shortcut(event: event) else { return nil }
                KeyboardShortcuts.setShortcut(captured, for: name)
                viewModel.recordingAction = nil
                return nil
            }
        }

        private func end() {
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            keyMonitor = nil
            // Only the owner tears down the pad session — another recorder
            // may have armed it during this same update.
            if GamePadMonitor.shared.capturingAction == action {
                GamePadMonitor.shared.cancelCapture()
                GamePadMonitor.shared.onCapture = nil
            }
            // Same for hotkeys: resume only once nobody is recording.
            if viewModel.recordingAction == nil {
                KeyboardShortcuts.isEnabled = hotkeysWereEnabled
            }
        }
    }

    @ViewBuilder
    private var gamepadStatus: some View {
        if let name = gamepad.connectedName {
            Text("Gamepad: \(name). Click a recorder and press a key or a gamepad button.")
                .font(.caption)
                .foregroundColor(.secondary)
                .padding(.vertical, 2)
        } else {
            Text("No gamepad connected — keyboard shortcuts still record.")
                .font(.caption)
                .foregroundColor(.secondary)
                .padding(.vertical, 2)
        }
    }

    // Install path for the Meet bridge. The store listing is the one-click
    // route; the repo's extension-v* releases carry the same ZIP for an
    // unpacked install, and work while the listing is still under review.
    //
    // The store item ID is fixed at first upload, so this URL is final even
    // while the page 404s. The releases query filters to extension-v* tags,
    // so it never lists app downloads.
    private static let storeURL = URL(
        string: "https://chromewebstore.google.com/detail/pfecpbaocofllejacmafjojleinmbmad"
    )!
    private static let releasesURL = URL(
        string: "https://github.com/yurifrl/MicSync/releases?q=extension-v&expanded=true"
    )!

    private var extensionRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("MicSync Bridge")
                Spacer()
                Button("Install from Chrome Web Store") {
                    NSWorkspace.shared.open(Self.storeURL)
                }
            }
            Text("Lets this app drive Google Meet. Install it once in Chrome; it connects on its own.")
                .font(.caption)
                .foregroundColor(.secondary)
            Link("Or install the ZIP from GitHub", destination: Self.releasesURL)
                .font(.caption)
        }
        .padding(.vertical, 2)
    }

    // Pairing QR via CoreImage's CIQRCodeGenerator — no dependencies.
    private struct QRCodeImage: View {
        let url: String

        init?(url: String?) {
            guard let url, !url.isEmpty else { return nil }
            self.url = url
        }

        var body: some View {
            if let image = Self.generate(url) {
                Image(decorative: image, scale: 1.0)
                    .resizable()
                    .interpolation(.none)
                    .scaledToFit()
                    .frame(width: 132, height: 132)
            } else {
                Text("QR unavailable")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }

        private static func generate(_ text: String) -> CGImage? {
            let filter = CIFilter(name: "CIQRCodeGenerator")
            filter?.setValue(Data(text.utf8), forKey: "inputMessage")
            filter?.setValue("M", forKey: "inputCorrectionLevel")
            guard let output = filter?.outputImage else { return nil }
            let scaled = output.transformed(
                by: CGAffineTransform(scaleX: 8, y: 8)
            )
            let context = CIContext()
            return context.createCGImage(scaled, from: scaled.extent)
        }
    }

    private var aboutBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text("MicSync").font(.headline)
                Text(versionString).foregroundColor(.secondary)
            }
            Text("Syncs mute state across Google Meet (Chrome) and Slack huddles.")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(.vertical, 2)
    }

    private var versionString: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "–"
        return "\(short) (\(build))"
    }
}
