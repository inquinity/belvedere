//
//  GeneralSettingsView.swift
//  belvedere
//

import SwiftUI

// MARK: - General

struct GeneralSettingsView: View {
    @AppStorage("belvedere.outlineFollowsPointer") private var outlineFollowsPointer = false
    /// Stored negated and read here only for display; the toggle writes
    /// through `SpareReaderSetting` and tells the pool. See there.
    @AppStorage(SpareReaderSetting.disabledDefaultsKey) private var spareReaderDisabled = false
    @Bindable private var model = SettingsModel.shared
    @State private var quickLookStatus: QuickLookExtensionStatus?
    @State private var copiedRepairCommands = false
    @State private var isCheckingQuickLook = false

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    TextSizePicker(selection: $model.textSize)
                } label: {
                    Text(L("Text size"))
                    Text(L("Size of rendered Markdown in document windows."))
                }

                // Upstream's "Strict line breaks" toggle, as a choice between two
                // named behaviours: "strict" read as the opposite of what it did.
                // Same stored Bool, so no migration and Quick Look is unchanged.
                LabeledContent {
                    HStack(spacing: 6) {
                        Picker(L("Single new lines"), selection: $model.strictLineBreaks) {
                            ForEach(SingleNewLineStyle.allCases, id: \.self) { style in
                                Text(style.title).tag(style.joinsLines)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .fixedSize()

                        InfoPopoverButton(accessibilityLabel: L("About single new lines")) {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(SingleNewLineStyle.allCases, id: \.self) { style in
                                    Text(style.title).bold()
                                        + Text(": ")
                                        + Text(style.explanation)
                                }
                                Text(L("Either way, a blank line starts a new paragraph, and two trailing spaces or a backslash at the end of a line force a break. Applies to the reading view and Quick Look."))
                            }
                        }
                    }
                } label: {
                    Text(L("Single new lines"))
                    Text(L("How a single new line in the source is shown."))
                }
                Text(L("New windows and tabs open with this. An open window keeps its own; change one from View ▸ Single New Lines, which is not saved."))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                LabeledContent {
                    HStack(spacing: 6) {
                        Picker(L("Markdown flavor"), selection: $model.markdownFlavor) {
                            ForEach(MarkdownFlavor.allCases, id: \.self) { flavor in
                                Text(flavor.title).tag(flavor)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .fixedSize()

                        InfoPopoverButton(accessibilityLabel: L("About Markdown flavors")) {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(MarkdownFlavor.allCases, id: \.self) { flavor in
                                    Text(flavor.title).bold()
                                        + Text(": ")
                                        + Text(flavor.explanation)
                                }
                                Text(L("A callout is a quotation that starts with a tag such as > [!NOTE]. Choose GitHub to see a file as GitHub will show it. Applies to open documents, the editor's next session and Quick Look."))
                            }
                        }
                    }
                } label: {
                    Text(L("Markdown flavor"))
                    Text(L("Which callouts are shown as callouts."))
                }

                LabeledContent {
                    HStack(spacing: 6) {
                        Toggle(L("Highlight outline section under the pointer"), isOn: $outlineFollowsPointer)
                            .labelsHidden()

                        InfoPopoverButton(accessibilityLabel: L("About outline highlighting")) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(L("Off")).bold()
                                    + Text(": ")
                                    + Text(L("the outline highlights the section you have scrolled to."))
                                Text(L("On")).bold()
                                    + Text(": ")
                                    + Text(L("it highlights the section under the mouse pointer as you move over the document. It keeps that section when the pointer is somewhere else, and changes again when the pointer moves back over the document."))
                            }
                        }
                    }
                } label: {
                    Text(L("Highlight outline section under the pointer"))
                    Text(L("Which section the outline marks as you read."))
                }

                Picker(L("Default content width"), selection: $model.contentWidth) {
                    ForEach(ContentWidthSetting.allCases, id: \.self) { setting in
                        Text(setting.title).tag(setting)
                    }
                }
                Text(model.contentWidth.explanation + " "
                     + L("New windows and tabs open with this width. Open windows keep theirs; change one from View ▸ Content Width, which is not saved."))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Picker(L("Text alignment"), selection: $model.textAlignment) {
                    ForEach(TextAlignmentSetting.allCases, id: \.self) { setting in
                        Text(setting.title).tag(setting)
                    }
                }
                Text(L("Alignment applies to prose in reading view and Quick Look. Automatic follows the document. Code, tables and explicit HTML alignment are preserved."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text(L("Reading"))
            } footer: {
                Text(L("Text size also applies to Quick Look previews. Zooming a document window with ⌘+ and ⌘− changes it too. Fonts and reading layout live in Appearance settings."))
            }

            Section {
                Toggle(isOn: $model.isAlwaysOnTop) {
                    Text(L("Always on Top"))
                    Text(L("Keeps every Markdown Preview window in front of other apps, including windows you open later. A window in full screen is left alone until it comes back out."))
                }

                Toggle(isOn: $model.opensMarkdownLinksInNewWindows) {
                    Text(L("Open Markdown links in new windows"))
                    Text(L("Clicking a link to another Markdown file opens it in a separate window. Turn this off to open it in the current window."))
                }

                Toggle(isOn: $model.opensDocumentsInTabs) {
                    Text(L("Open documents in tabs"))
                    Text(L("A file opened from Finder joins the front window as a tab instead of getting one of its own — Open in New Window still opens a window."))
                }

                Toggle(isOn: Binding(get: { !spareReaderDisabled },
                                     set: { isEnabled in
                                         SpareReaderSetting.write(isEnabled, to: .standard)
                                         SpareReaderPool.shared.settingDidChange()
                                     })) {
                    Text(L("Optimize renderer performance"))
                    Text(L("While a document is open, keep a reader ready so the next document opens faster. Turn this off to save the memory it uses: one extra page process."))
                }
            } header: {
                Text(L("Windows"))
            }

            Section {
                LabeledContent {
                    Picker("", selection: $model.autoSaveIntervalMinutes) {
                        Text(L("Never")).tag(AutoSaveSetting.disabledMinutes)
                        Text(L("30 seconds")).tag(AutoSaveSetting.thirtySeconds)
                        Text(L("1 minute")).tag(1)
                        ForEach([5, 10, 15, 30, 60], id: \.self) { minutes in
                            Text(String(format: L("%d minutes"), minutes))
                                .tag(minutes)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                } label: {
                    Text(L("Automatic saving"))
                    Text(L("Save edited documents periodically."))
                }
                Toggle(isOn: $model.exitsEditModeSilently) {
                    Text(L("Leave edit mode without asking to save"))
                    Text(L("Unsaved changes stay in the window until you save or close it."))
                }
            } header: {
                Text(L("Editing"))
            } footer: {
                Text(L("Automatic saving runs while a document has unsaved edits."))
            }

            Section {
                if model.openTargets.isEmpty {
                    LabeledContent(L("Open documents in")) {
                        Text(L("No apps available")).foregroundStyle(.secondary)
                    }
                } else {
                    Picker(L("Open documents in"), selection: $model.openTargetID) {
                        aiAppItems
                        editorItems
                    }
                }
            } header: {
                Text(L("Hand-off"))
            } footer: {
                Text(L("The app the Open button in the document toolbar uses first. Its menu still offers every other installed app."))
            }

            Section {
                LabeledContent(L("Belvedere's Quick Look extension")) {
                    Text(quickLookStatusText)
                        .foregroundStyle(quickLookStatus == .enabled ? Color.secondary : Color.primary)
                }
                HStack {
                    Button(L("Open Quick Look Extensions…")) {
                        Self.openExtensionsSettings()
                    }
                    Button(copiedRepairCommands ? L("Copied") : L("Copy Repair Commands")) {
                        let pasteboard = NSPasteboard.general
                        pasteboard.clearContents()
                        pasteboard.setString(
                            QuickLookExtensionStatus.repairCommands(
                                appPath: Bundle.main.bundleURL.path,
                                identifier: QuickLookExtensionStatus.extensionIdentifier),
                            forType: .string)
                        copiedRepairCommands = true
                    }
                    Button(L("Check Again")) { refreshQuickLookStatus() }
                }
            } header: {
                Text(L("Quick Look"))
            } footer: {
                Text(L("If a space-bar preview of a Markdown file shows plain text, another app's extension may be handling it. Turn Belvedere's on in System Settings, or paste the repair commands into Terminal, which re-register it and reset Quick Look. Belvedere never runs them itself."))
            }

            // The "Command line tools -> Install..." section is removed in this
            // fork. M3 orphaned the CLI installer: the menu item and the
            // apple-events entitlement went, and the `markdown-preview` binary
            // is no longer bundled -- but this button survived and still called
            // into the installer. It could not succeed, and its only failure
            // path is an NSLog, so the button did nothing at all, silently,
            // while its footer promised three commands on the user's PATH.
            //
            // The installer code itself stays (see docs/FORK-NOTES.md, "There
            // is deliberately dead code in this fork") -- this removes the last
            // reachable caller, not the code behind it.
        }
        .formStyle(.grouped)
        .onAppear {
            model.refreshFromExternalSources()
            model.reloadOpenTargets()
            refreshQuickLookStatus()
        }
    }

    private var quickLookStatusText: String {
        switch quickLookStatus {
        case .enabled: return L("On")
        case .disabled: return L("Off")
        case .notRegistered: return L("Not registered")
        case .unknown: return L("Cannot tell")
        case nil: return L("Checking…")
        }
    }

    private func refreshQuickLookStatus() {
        guard !isCheckingQuickLook else { return }
        isCheckingQuickLook = true
        quickLookStatus = nil
        Task.detached {
            let status = QuickLookExtensionStatus.current()
            await MainActor.run {
                quickLookStatus = status
                isCheckingQuickLook = false
            }
        }
    }

    private static func openExtensionsSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    @ViewBuilder
    private var aiAppItems: some View {
        let apps = model.openTargets.filter(\.isAIApp)
        if !apps.isEmpty {
            Section(L("AI apps")) {
                ForEach(apps) { choice in
                    openTargetRow(choice)
                }
            }
        }
    }

    @ViewBuilder
    private var editorItems: some View {
        let editors = model.openTargets.filter { !$0.isAIApp }
        if !editors.isEmpty {
            Section(L("Editors")) {
                ForEach(editors) { choice in
                    openTargetRow(choice)
                }
            }
        }
    }

    private func openTargetRow(_ choice: OpenTargetChoice) -> some View {
        HStack {
            Image(nsImage: choice.icon)
            Text(choice.title)
        }
        .tag(choice.id)
    }
}
