//
//  DefaultsSettingsView.swift
//  belvedere
//
//  Which app opens Markdown files and which previews them in Quick Look, and
//  buttons that make Belvedere both. What is shown first, then what can be
//  changed. The system calls are in `MarkdownHandlerSystem.swift`.
//

import SwiftUI

struct DefaultsSettingsView: View {
    @State private var defaultApp: URL?
    /// Nil while checking; `.some(nil)` when the system cannot be asked.
    @State private var quickLook: QuickLookHandlerState??
    @State private var quickLookExtensions: [QuickLookPreviewExtension]?
    @State private var isWorking = false
    @State private var message: Message?

    private struct Message: Equatable {
        let text: String
        let isError: Bool
    }

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    defaultAppLabel
                } label: {
                    Text(L("Default Markdown Application"))
                    // macOS keeps one default per app, not per copy, so a test
                    // build that asks to be the default may find the installed
                    // copy named instead. Only a developer has two copies, so
                    // only a dev build says which one it is.
                    if AboutCopy.isDevelopmentBuild, MarkdownDefaultApp.isOtherCopy(defaultApp), let defaultApp {
                        Text(String(format: L("The copy at %@"), defaultApp.deletingLastPathComponent().path))
                    }
                }
                LabeledContent(L("Quick Look Handler")) {
                    Text(quickLookText)
                        .multilineTextAlignment(.trailing)
                }
                HStack {
                    Spacer()
                    Button(L("Open Quick Look Extensions…")) {
                        Self.openExtensionsSettings()
                    }
                    .fixedSize()
                }
            } header: {
                Text(L("Markdown files"))
            }

            Section {
                HStack(spacing: 12) {
                    Spacer()
                    Button(L("Make Belvedere the Default App")) {
                        run { await makeDefault() }
                    }
                    .fixedSize()
                    .disabled(isWorking || MarkdownDefaultApp.isBelvedere(defaultApp))
                    Button(L("Use Belvedere for Quick Look")) {
                        run { await useForQuickLook() }
                    }
                    .fixedSize()
                    .disabled(isWorking || !canUseForQuickLook)
                    Spacer()
                }
                if let message {
                    Text(message.text)
                        .foregroundStyle(message.isError ? Color.red : Color.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .multilineTextAlignment(.center)
                }
            } footer: {
                Text(L("The default app opens a Markdown file when you double-click it. Using Belvedere for Quick Look turns its preview on and turns off other apps' Markdown previews; Open Quick Look Extensions… turns them back on. A preview of plain text in general is left alone."))
            }
        }
        .formStyle(.grouped)
        .onAppear { refresh() }
        // Coming back from System Settings, or from Finder's Get Info, shows
        // what changed there.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }

    // MARK: Showing

    @ViewBuilder
    private var defaultAppLabel: some View {
        if let defaultApp {
            HStack(spacing: 6) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: defaultApp.path))
                    .resizable()
                    .frame(width: 16, height: 16)
                Text(appName(defaultApp))
            }
            .help(defaultApp.path)
        } else {
            Text(L("No app"))
        }
    }

    private func appName(_ url: URL) -> String {
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    private var quickLookText: String {
        switch quickLook {
        case nil: return L("Checking…")
        case .some(nil): return L("Cannot tell")
        case .some(.some(let state)):
            switch state {
            case .belvedere: return L("Belvedere")
            case .shared(let others):
                return String(format: L("Belvedere or %@"), others.joined(separator: ", "))
            case .off(let others) where others.isEmpty:
                return L("No app (Belvedere's preview is off)")
            case .off(let others):
                return String(format: L("%@ (Belvedere's preview is off)"), others.joined(separator: ", "))
            case .notRegistered:
                return L("Belvedere's preview is not installed")
            }
        }
    }

    private var canUseForQuickLook: Bool {
        guard let quickLookExtensions,
              let changes = QuickLookHandlerPlan.changes(
                for: quickLookExtensions, ownIdentifier: QuickLookExtensionRegistry.ownIdentifier)
        else { return false }
        return !changes.isEmpty
    }

    private func refresh() {
        defaultApp = MarkdownDefaultApp.current
        Task {
            let extensions = await QuickLookExtensionRegistry.previewExtensions()
            show(extensions)
        }
    }

    private func show(_ extensions: [QuickLookPreviewExtension]?) {
        quickLookExtensions = extensions
        quickLook = .some(extensions.map {
            QuickLookHandlerPlan.state(of: $0, ownIdentifier: QuickLookExtensionRegistry.ownIdentifier)
        })
    }

    // MARK: Changing

    private func run(_ work: @escaping () async -> Void) {
        guard !isWorking else { return }
        isWorking = true
        message = nil
        Task {
            await work()
            isWorking = false
        }
    }

    private func makeDefault() async {
        let error = await MarkdownDefaultApp.makeThisAppDefault()
        defaultApp = MarkdownDefaultApp.current
        if let error {
            message = Message(text: String(format: L("The default app was not changed: %@"),
                                           error.localizedDescription), isError: true)
        } else if MarkdownDefaultApp.isBelvedere(defaultApp) {
            message = Message(text: L("Belvedere now opens Markdown files."), isError: false)
        } else {
            message = Message(text: L("The default app was not changed."), isError: true)
        }
    }

    private func useForQuickLook() async {
        let own = QuickLookExtensionRegistry.ownIdentifier
        guard let current = await QuickLookExtensionRegistry.previewExtensions(),
              let changes = QuickLookHandlerPlan.changes(for: current, ownIdentifier: own) else {
            message = Message(text: L("Quick Look could not be changed. Use Open Quick Look Extensions… instead."),
                              isError: true)
            return
        }
        let turnedOff = QuickLookHandlerPlan.appNames(
            of: current.filter { changes[$0.identifier] == .ignore })
        let after = await QuickLookExtensionRegistry.apply(changes)
        show(after)
        guard let after, QuickLookHandlerPlan.state(of: after, ownIdentifier: own) == .belvedere else {
            message = Message(text: L("Quick Look could not be changed. Use Open Quick Look Extensions… instead."),
                              isError: true)
            return
        }
        message = Message(
            text: turnedOff.isEmpty
                ? L("Belvedere now previews Markdown files in Quick Look.")
                : String(format: L("Belvedere now previews Markdown files in Quick Look. Turned off: %@."),
                         turnedOff.joined(separator: ", ")),
            isError: false)
    }

    static func openExtensionsSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}
