//
//  DocumentWindowController+EditSession.swift
//  belvedere
//
//  The edit session engine: commit, conflicts, table edits, persistence.
//

import Cocoa
import UniformTypeIdentifiers

extension DocumentWindowController {
    func enterEditMode(autofocus: Bool = false) {
        guard allowsEditingCurrentFile() else { return }
        guard let split = mainSplit, !split.isEditingDocument,
              let markdown = editorDraftMarkdown ?? currentMarkdown else {
            NSSound.beep()
            return
        }

        split.updateInspectorSelection(nil)

        // Edit the complete source. Frontmatter is stripped only by the
        // read-only renderer; the editor must expose and preserve it.
        let editor = split.enterEditMode(
            markdown: markdown,
            assetBaseURL: currentFileURL?.deletingLastPathComponent(),
            containmentRoot: currentContainmentRoot,
            autofocus: autofocus
        )
        editor.cancelRequested = { [weak self] in
            self?.requestExitEditMode()
        }
        editor.contentDidChange = { [weak self] in
            self?.editorChangeRevision += 1
            self?.hasUnsavedEditorChanges = true
            self?.stopAutoSaveTimer()
            self?.startAutoSaveTimerIfNeeded()
        }
        editor.formattingDidChange = { [weak self] heading, commands, selection in
            self?.updateFormattingSelection(heading: heading, commands: commands)
            self?.mainSplit?.updateInspectorSelection(selection)
        }
        editor.pasteImageRequested = { [weak self] from, to in
            self?.pasteImage(at: from, replacing: to)
        }
        editor.imageClicked = { [weak self] url in
            self?.renameImage(at: url)
        }
        if editorBaselineMarkdown == nil {
            editorBaselineMarkdown = currentMarkdown
            editorChangeRevision = 0
            hasUnsavedEditorChanges = false
        }
        showEditAccessory()
        updateEditToolbarItem()
    }

    /// Switches to preview without resolving the editing session. The preview
    /// renders the in-memory source, while the disk baseline is kept for a
    /// later Save or close decision.
    func previewPendingEdits() {
        guard let split = mainSplit, let editor = split.editorViewController else { return }
        editor.fetchMarkdown { [weak self] markdown in
            guard let self, let markdown else {
                NSSound.beep()
                return
            }
            self.editorDraftMarkdown = markdown
            self.currentMarkdown = markdown
            self.hasUnsavedEditorChanges = markdown != self.editorBaselineMarkdown
            if !self.hasUnsavedEditorChanges {
                self.editorDraftMarkdown = nil
                self.editorBaselineMarkdown = nil
            }
            if let url = self.currentFileURL {
                self.markdownDocument?.replaceContents(markdown: markdown, fileURL: url)
            } else {
                self.markdownDocument?.replaceContents(markdown: markdown)
            }
            // exitEditMode(rerender: true) renders the pending markdown once
            // the editor's scroll anchor has been captured; rendering here as
            // well raced the anchor hand-off and re-laid the preview out
            // twice, which showed as jitter during the mode switch. The
            // formatting accessory likewise stays mounted until the overlay
            // is hidden — removing it earlier reflows the content area in
            // the middle of the visibility swap.
            self.exitEditMode(rerender: true,
                              preserveUnsavedChanges: true,
                              hidesAccessoryAfterSwap: true) {}
        }
    }

    /// Leaving edit mode from the toolbar, ⌘E or Escape in the editor. With
    /// unsaved changes this asks whether to save them, keep them as a draft,
    /// or revert them -- unless the reader has turned the prompt off, in which
    /// case the edits stay pending exactly as they did before the prompt.
    /// Closing, navigating away and quitting keep their own decision in
    /// resolveUnsavedEdits.
    func requestExitEditMode() {
        guard let editor = mainSplit?.editorViewController,
              documentWindow.attachedSheet == nil else { return }
        // Let a save that is already running finish first, as
        // resolveUnsavedEdits does, rather than comparing against a baseline
        // that is about to move.
        if isEditorCommitInFlight {
            commitEdits(exitAfter: false) { [weak self] success in
                guard success else { return }
                self?.requestExitEditMode()
            }
            return
        }
        editor.fetchMarkdown { [weak self] markdown in
            guard let self else { return }
            guard let markdown else {
                NSSound.beep()
                return
            }
            guard EditExitPolicy.needsExitPrompt(
                currentSource: markdown,
                savedSource: self.editorBaselineMarkdown,
                exitsSilently: EditExitPolicy.exitsSilently
            ) else {
                self.previewPendingEdits()
                return
            }
            self.presentExitEditModePrompt()
        }
    }

    private func presentExitEditModePrompt() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = NSLocalizedString(
            "Do you want to save your changes?",
            comment: "Unsaved changes alert title"
        )
        let fileName = currentFileURL?.lastPathComponent
            ?? NSLocalizedString("this document", comment: "Fallback document name in alerts")
        alert.informativeText = String(
            format: NSLocalizedString(
                "Continue keeps your changes to %@ without saving them, so you can save later. Revert… discards them.",
                comment: "Leave edit mode alert message"
            ),
            fileName
        )
        for choice in EditExitPolicy.exitButtonOrder {
            let button = alert.addButton(withTitle: exitChoiceTitle(choice))
            if choice == EditExitPolicy.escapeChoice {
                button.keyEquivalent = "\u{1b}"
            }
        }
        alert.beginSheetModal(for: documentWindow) { [weak self] response in
            guard let self else { return }
            let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
            switch EditExitPolicy.exitChoice(forButtonAt: index) {
            case .save:
                self.commitEdits(exitAfter: true) { [weak self] success in
                    if success { self?.dismissEditChrome() }
                }
            case .continueUnsaved:
                self.previewPendingEdits()
            case .revert:
                self.confirmRevertingEdits { [weak self] in
                    self?.exitEditModeWithoutSaving { [weak self] in
                        self?.dismissEditChrome()
                    }
                }
            }
        }
    }

    private func exitChoiceTitle(_ choice: EditExitPolicy.ExitChoice) -> String {
        switch choice {
        case .save:
            return NSLocalizedString("Save", comment: "Alert button")
        case .continueUnsaved:
            return NSLocalizedString("Continue", comment: "Leave edit mode alert button")
        case .revert:
            return NSLocalizedString("Revert…", comment: "Leave edit mode alert button")
        }
    }

    /// Reverting discards edits that cannot be recovered, so it gets its own
    /// confirmation. Cancel, on Escape, leaves everything as it was. Shared by
    /// the leave-edit-mode prompt's Revert… and File › Revert to Saved, which
    /// differ only in what happens afterwards.
    private func confirmRevertingEdits(then revert: @escaping () -> Void) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        let fileName = currentFileURL?.lastPathComponent
            ?? NSLocalizedString("this document", comment: "Fallback document name in alerts")
        alert.messageText = String(
            format: NSLocalizedString(
                "Revert to the last saved version of %@?",
                comment: "Revert confirmation title"
            ),
            fileName
        )
        alert.informativeText = NSLocalizedString(
            "Your unsaved changes will be lost. You can’t undo this action.",
            comment: "Revert confirmation message"
        )
        alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "Alert button"))
        let revertButton = alert.addButton(withTitle: NSLocalizedString("Revert", comment: "Revert confirmation button"))
        revertButton.hasDestructiveAction = true
        alert.beginSheetModal(for: documentWindow) { response in
            guard response == .alertSecondButtonReturn else { return }
            revert()
        }
    }

    /// File › Save As… (⇧⌘S): write the current source to a file chosen in a
    /// save panel, then follow that file. Available for any open document,
    /// changed or not.
    @IBAction func saveDocumentAs(_ sender: Any?) {
        guard EditExitPolicy.isSaveAsCommandEnabled(hasDocument: canToggleEditMode) else {
            NSSound.beep()
            return
        }
        pendingCommitSavesAs = true
        commitEdits(exitAfter: false)
    }

    /// File › Revert to Saved (⌘R): go back to the version on disk, after the
    /// same confirmation the leave-edit-mode prompt uses. While editing, the
    /// saved version is loaded into the editor and editing continues; outside
    /// edit mode the kept draft is dropped. With nothing unsaved there is
    /// nothing to confirm: the file is simply re-read. Only for a document
    /// with a file on disk.
    @IBAction func revertDocumentToSaved(_ sender: Any?) {
        guard EditExitPolicy.isRevertCommandEnabled(hasFile: currentFileURL != nil),
              !isEditorCommitInFlight,
              documentWindow.attachedSheet == nil else {
            NSSound.beep()
            return
        }
        if isEditing, let editor = mainSplit?.editorViewController {
            // The flag that tracks unsaved edits can lag a keystroke behind
            // the editor, so ask the editor: a just-typed edit must be
            // confirmed, not discarded.
            editor.fetchMarkdown { [weak self] local in
                guard let self, self.documentWindow.attachedSheet == nil,
                      !self.isEditorCommitInFlight else { return }
                let baseline = self.editorBaselineMarkdown ?? self.currentMarkdown
                let edited = self.hasUnsavedEditorChanges || (local != nil && local != baseline)
                self.revert(confirming: edited)
            }
        } else {
            revert(confirming: hasUnsavedEditorChanges)
        }
    }

    private func revert(confirming hasUnsavedChanges: Bool) {
        guard EditExitPolicy.revertNeedsConfirmation(hasUnsavedChanges: hasUnsavedChanges) else {
            revertToSavedVersion()
            return
        }
        confirmRevertingEdits { [weak self] in
            self?.revertToSavedVersion()
        }
    }

    private func revertToSavedVersion() {
        guard let url = currentFileURL,
              let saved = try? String(contentsOf: url, encoding: .utf8) else {
            NSSound.beep()
            return
        }
        adoptExternalMarkdown(saved,
                              editor: isEditing ? mainSplit?.editorViewController : nil,
                              exitAfter: false)
    }

    /// Writes through a save panel: the only way to save an untitled
    /// document, and what Save As… does for one that already has a file.
    private func saveMarkdownThroughPanel(
        _ text: String,
        completion: @escaping (EditedMarkdownSaveResult) -> Void
    ) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.allowsOtherFileTypes = false
        panel.canCreateDirectories = true
        if let existing = currentFileURL {
            panel.directoryURL = existing.deletingLastPathComponent()
            panel.nameFieldStringValue = existing.lastPathComponent
        } else {
            panel.nameFieldStringValue = "Untitled.md"
            panel.message = NSLocalizedString(
                "Choose a name and location for the new Markdown file.",
                comment: "New Markdown file panel prompt"
            )
        }
        panel.prompt = NSLocalizedString("Save", comment: "Untitled Markdown file save panel button")
        panel.beginSheetModal(for: documentWindow) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else {
                completion(.cancelled)
                return
            }
            guard !AppBundleWriteGuard.isInsideAppBundle(url) else {
                self.presentBundleWriteRefusal(AppBundleWriteGuard.WriteRefused())
                completion(.cancelled)
                return
            }
            guard self.write(text, to: url) else {
                completion(.cancelled)
                return
            }
            if self.currentFileURL != nil {
                // Save As…: the window follows the new file, and the one it
                // came from stays exactly as it was on disk.
                self.currentMarkdown = text
                self.handleRename(to: url)
                completion(.saved)
                return
            }

            self.currentFileURL = url
            self.documentWindow.title = url.lastPathComponent
            self.markdownDocument?.replaceContents(markdown: text, fileURL: url)
            self.mainSplit?.openFileURLDidChange(url, markdown: text)
            self.resetAutoSaveFeedback()
            self.refreshOpenWithItem()
            self.refreshOpenInLLMItem()
            self.refreshOpenActionsItem()
            self.updateEditToolbarItem()
            self.startWatching(url)
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
            completion(.saved)
        }
    }

    func requestEndEditing(
        keepAccessoryMounted: Bool = false,
        completion: ((Bool) -> Void)? = nil
    ) {
        let finish: (Bool) -> Void = { [weak self] success in
            if success, !keepAccessoryMounted {
                self?.dismissEditChrome()
            }
            completion?(success)
        }
        resolveUnsavedEdits { [weak self] resolution in
            guard let self else {
                finish(false)
                return
            }
            switch resolution {
            case .save:
                self.commitEdits(exitAfter: true, completion: finish)
            case .discard:
                self.exitEditModeWithoutSaving {
                    finish(true)
                }
            case .cancel:
                finish(false)
            }
        }
    }

    private func resolveUnsavedEdits(
        completion: @escaping (UnsavedEditResolution) -> Void
    ) {
        guard hasUnsavedEditorChanges || isEditorCommitInFlight else {
            completion(.discard)
            return
        }

        // If an explicit ⌘S is already running, let that request finish
        // instead of presenting a second decision on top of it.
        if isEditorCommitInFlight {
            commitEdits(exitAfter: false) { success in
                completion(success ? .discard : .cancel)
            }
            return
        }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = NSLocalizedString(
            "Do you want to save your changes?",
            comment: "Unsaved changes alert title"
        )
        let fileName = currentFileURL?.lastPathComponent
            ?? NSLocalizedString("this document", comment: "Fallback document name in alerts")
        alert.informativeText = String(
            format: NSLocalizedString(
                "Your changes to %@ will be lost if you don’t save them.",
                comment: "Unsaved changes alert message"
            ),
            fileName
        )
        alert.addButton(withTitle: NSLocalizedString("Save", comment: "Alert button"))
        alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "Alert button"))
        alert.addButton(withTitle: NSLocalizedString("Don’t Save", comment: "Alert button"))
        alert.beginSheetModal(for: documentWindow) { response in
            switch response {
            case .alertFirstButtonReturn:
                completion(.save)
            case .alertThirdButtonReturn:
                completion(.discard)
            default:
                completion(.cancel)
            }
        }
    }

    private func exitEditModeWithoutSaving(completion: @escaping () -> Void) {
        var shouldRerender = false
        if let baseline = editorBaselineMarkdown {
            currentMarkdown = baseline
            if let url = currentFileURL {
                markdownDocument?.replaceContents(markdown: baseline, fileURL: url)
            }
            shouldRerender = true
        }
        if case let .modified(externalMarkdown) = diskFileState(
            for: currentFileURL,
            expectedMarkdown: editorBaselineMarkdown ?? currentMarkdown
        ) {
            currentMarkdown = externalMarkdown
            if let url = currentFileURL {
                markdownDocument?.replaceContents(markdown: externalMarkdown, fileURL: url)
            }
            shouldRerender = true
        }
        editorDraftMarkdown = nil
        editorBaselineMarkdown = nil
        hasUnsavedEditorChanges = false
        exitEditMode(rerender: shouldRerender, completion: completion)
    }

    /// Serializes the editor, writes the file if the content changed, and
    /// optionally returns to the preview. Stays in edit mode when the save
    /// fails so no edits are lost. `completion(false)` means the commit
    /// did not go through.
    func commitEdits(exitAfter: Bool, completion: ((Bool) -> Void)? = nil) {
        pendingCommitShouldExit = pendingCommitShouldExit || exitAfter
        if let completion {
            pendingCommitCompletions.append(completion)
        }
        guard !isEditorCommitInFlight else {
            pendingEditorCommitRequested = true
            return
        }
        performPendingEditorCommit()
    }

    private func performPendingEditorCommit() {
        let exitAfter = pendingCommitShouldExit
        pendingCommitShouldExit = false
        let savesAs = pendingCommitSavesAs
        pendingCommitSavesAs = false
        guard let split = mainSplit else {
            finishEditorCommit(success: false)
            return
        }
        // Out of edit mode the source is the kept draft -- or, for Save As…
        // with nothing changed, the document as it stands.
        if !isEditing, let body = editorDraftMarkdown ?? (savesAs ? currentMarkdown : nil) {
            performPendingEditorCommit(body: body, editor: nil, exitAfter: exitAfter,
                                       savesAs: savesAs)
            return
        }
        guard let editor = split.editorViewController else {
            finishEditorCommit(success: true)
            return
        }
        let revision = editorChangeRevision
        isEditorCommitInFlight = true
        editor.fetchMarkdown { [weak self] body in
            guard let self else {
                return
            }
            guard let body else {
                NSSound.beep()
                self.finishEditorCommit(success: false)
                return
            }
            self.performPendingEditorCommit(body: body, editor: editor,
                                            revision: revision, exitAfter: exitAfter,
                                            savesAs: savesAs)
        }
    }

    private func performPendingEditorCommit(body: String,
                                            editor: EditorViewController?,
                                            revision: Int? = nil,
                                            exitAfter: Bool,
                                            savesAs: Bool = false) {
        isEditorCommitInFlight = true
        if currentFileURL == nil || savesAs {
            saveMarkdownThroughPanel(body) { result in
                self.handleEditedMarkdownSaveResult(result,
                                                    body: body,
                                                    editor: editor,
                                                    revision: revision,
                                                    exitAfter: exitAfter)
            }
            return
        }

        let baseline = editorBaselineMarkdown ?? currentMarkdown
        let diskState = diskFileState(for: currentFileURL,
                                      expectedMarkdown: baseline)
        let hasLocalChanges = body != baseline

        if !hasLocalChanges, case let .modified(externalMarkdown) = diskState {
            // Nothing local needs preserving, so adopt the newer disk
            // version without presenting a needless conflict dialog.
            adoptExternalMarkdown(externalMarkdown,
                                  editor: editor,
                                  exitAfter: exitAfter)
            return
        }

        guard hasUnsavedEditorChanges, hasLocalChanges else {
            if revision == nil || revision == editorChangeRevision {
                hasUnsavedEditorChanges = false
            }
            switch diskState {
            case .unchanged:
                completeSuccessfulEditorCommit(exitAfter: exitAfter,
                                               rerender: false)
            case .modified:
                // Handled above.
                break
            case .missing, .unreadable:
                saveEditedMarkdown(body, diskState: diskState) { result in
                    self.handleEditedMarkdownSaveResult(result,
                                                        body: body,
                                                        editor: editor,
                                                        revision: revision,
                                                        exitAfter: exitAfter)
                }
            }
            return
        }
        saveEditedMarkdown(body, diskState: diskState) { result in
            self.handleEditedMarkdownSaveResult(result,
                                                body: body,
                                                editor: editor,
                                                revision: revision,
                                                exitAfter: exitAfter)
        }
    }

    private func handleEditedMarkdownSaveResult(_ result: EditedMarkdownSaveResult,
                                                body: String,
                                                editor: EditorViewController?,
                                                revision: Int?,
                                                exitAfter: Bool) {
        switch result {
        case .saved:
            currentMarkdown = body
            if let url = currentFileURL {
                markdownDocument?.replaceContents(markdown: body, fileURL: url)
            }
            editorDraftMarkdown = nil
            editorBaselineMarkdown = isEditing && !exitAfter ? body : nil
            if revision == nil || revision == editorChangeRevision {
                hasUnsavedEditorChanges = false
            }
            completeSuccessfulEditorCommit(exitAfter: exitAfter, rerender: true)
        case let .reloaded(externalMarkdown):
            adoptExternalMarkdown(externalMarkdown,
                                  editor: editor,
                                  exitAfter: exitAfter)
        case .cancelled:
            finishEditorCommit(success: false)
        }
    }

    func adoptExternalMarkdown(_ markdown: String,
                              editor: EditorViewController?,
                              exitAfter: Bool) {
        currentMarkdown = markdown
        editorDraftMarkdown = nil
        editorBaselineMarkdown = isEditing && !exitAfter ? markdown : nil
        editorChangeRevision = 0
        hasUnsavedEditorChanges = false
        if let url = currentFileURL {
            markdownDocument?.replaceContents(markdown: markdown, fileURL: url)
            if !exitAfter {
                displayCurrentDocument(text: markdown, fileURL: url)
            }
        }
        if !exitAfter {
            editor?.load(
                markdown: markdown,
                assetBaseURL: currentFileURL?.deletingLastPathComponent(),
                containmentRoot: currentContainmentRoot
            )
        }
        completeSuccessfulEditorCommit(exitAfter: exitAfter, rerender: true)
    }

    private func completeSuccessfulEditorCommit(exitAfter: Bool, rerender: Bool) {
        if hasUnsavedEditorChanges {
            if exitAfter {
                pendingCommitShouldExit = true
            }
            finishEditorCommit(success: true)
            return
        }
        guard exitAfter else {
            finishEditorCommit(success: true)
            return
        }
        exitEditMode(rerender: rerender) { [weak self] in
            self?.finishEditorCommit(success: true)
        }
    }

    private func finishEditorCommit(success: Bool) {
        isEditorCommitInFlight = false
        if pendingEditorCommitRequested {
            pendingEditorCommitRequested = false
            isPerformingAutomaticSave = false
            performPendingEditorCommit()
            return
        }
        if success,
           pendingCommitShouldExit
            || (hasUnsavedEditorChanges && !isPerformingAutomaticSave) {
            startAutoSaveTimerIfNeeded()
            performPendingEditorCommit()
            return
        }

        if hasUnsavedEditorChanges {
            startAutoSaveTimerIfNeeded()
        } else {
            stopAutoSaveTimer()
        }

        pendingEditorCommitRequested = false
        pendingCommitShouldExit = false
        let completions = pendingCommitCompletions
        pendingCommitCompletions.removeAll()
        for completion in completions {
            completion(success)
        }
    }

    private func exitEditMode(rerender: Bool,
                              preserveUnsavedChanges: Bool = false,
                              hidesAccessoryAfterSwap: Bool = false,
                              completion: @escaping () -> Void) {
        guard let split = mainSplit else {
            completion()
            return
        }
        split.updateInspectorSelection(nil)
        split.editorViewController?.contentDidChange = nil
        split.editorViewController?.formattingDidChange = nil
        split.editorViewController?.cancelRequested = nil
        split.editorViewController?.pasteImageRequested = nil
        split.editorViewController?.imageClicked = nil
        documentWindow.makeFirstResponder(nil)
        let overlayHidden: @MainActor () -> Void = { [weak self] in
            if hidesAccessoryAfterSwap { self?.dismissEditChrome() }
            else { self?.updateEditToolbarItem() }
        }
        split.exitEditMode(waitForPreviewRender: rerender,
                           renderPreview: { [weak self] in
            guard rerender, let self, let markdown = self.currentMarkdown else { return }
            self.displayCurrentDocument(text: markdown, fileURL: self.currentFileURL)
        }, overlayHidden: overlayHidden) { [weak self] in
            guard let self else {
                completion()
                return
            }
            if !preserveUnsavedChanges {
                self.hasUnsavedEditorChanges = false
            }
            if self.editBar == nil {
                self.updateEditToolbarItem()
            }
            // The Inspector dropped the reader's selection on entry; a reader
            // that was not re-rendered still shows it.
            split.resyncReaderSelection()
            completion()
        }
    }

    // MARK: - The open file changed on disk

    /// Called by the file watcher. The file is reloaded without asking unless
    /// there are unsaved edits, in which case the reader decides what to keep.
    func handleDiskChange(of url: URL) {
        guard currentFileURL == url, !isEditorCommitInFlight,
              documentWindow.attachedSheet == nil else { return }
        let disk = try? String(contentsOf: url, encoding: .utf8)
        if isEditing, let editor = mainSplit?.editorViewController {
            // The editor's own text is the truth about unsaved edits; the
            // flag that tracks them can lag a keystroke behind.
            editor.fetchMarkdown { [weak self] local in
                guard let self else { return }
                if local == nil, self.hasUnsavedEditorChanges { return }
                self.applyDiskChange(disk: disk, local: local, url: url)
            }
        } else {
            applyDiskChange(disk: disk, local: editorDraftMarkdown, url: url)
        }
    }

    private func applyDiskChange(disk: String?, local: String?, url: URL) {
        guard currentFileURL == url, !isEditorCommitInFlight,
              documentWindow.attachedSheet == nil else { return }
        let lastSaved = editorBaselineMarkdown ?? currentMarkdown
        let action = DiskChangePolicy.action(disk: disk, lastSaved: lastSaved,
                                             local: local, isEditing: isEditing)
        switch action {
        case .ignore:
            break
        case .reloadPreview:
            if editorDraftMarkdown != nil || editorBaselineMarkdown != nil, let disk {
                adoptExternalMarkdown(disk, editor: nil, exitAfter: false)
            } else {
                loadFile(at: url, silentOnFailure: true)
            }
        case .reloadEditor:
            guard let disk else { return }
            adoptExternalMarkdown(disk, editor: mainSplit?.editorViewController, exitAfter: false)
        case .askWhatToDo:
            guard let disk, let local, disk != declinedDiskMarkdown else { return }
            presentDiskChangedWhileEditing(localMarkdown: local, diskMarkdown: disk, fileURL: url)
        }
    }

    /// Unsaved edits and a file that changed under them: keep neither version
    /// by accident. Save As… is the default because it loses nothing.
    private func presentDiskChangedWhileEditing(localMarkdown: String,
                                                diskMarkdown: String,
                                                fileURL: URL) {
        stopAutoSaveTimer()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(
            format: NSLocalizedString("“%@” changed on disk", comment: "Changed on disk alert title"),
            fileURL.lastPathComponent
        )
        alert.informativeText = NSLocalizedString(
            "Another app changed this file while you have unsaved edits. Your edits are still here, and nothing is lost until you choose.",
            comment: "Changed on disk alert message"
        )
        alert.addButton(withTitle: NSLocalizedString("Save As…", comment: "Changed on disk alert button"))
        alert.addButton(withTitle: NSLocalizedString("Overwrite", comment: "Changed on disk alert button"))
        let discard = alert.addButton(withTitle: NSLocalizedString("Discard My Edits", comment: "Changed on disk alert button"))
        discard.hasDestructiveAction = true
        alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "Alert button"))
        let editor = isEditing ? mainSplit?.editorViewController : nil
        let revision = editorChangeRevision
        alert.beginSheetModal(for: documentWindow) { [weak self] response in
            guard let self else { return }
            switch response {
            case .alertFirstButtonReturn:
                // Writes my edits to a new file and follows it; the file
                // that changed keeps the other app's version.
                self.isEditorCommitInFlight = true
                self.saveMarkdownThroughPanel(localMarkdown) { result in
                    self.handleEditedMarkdownSaveResult(result, body: localMarkdown, editor: editor,
                                                        revision: revision, exitAfter: false)
                }
            case .alertSecondButtonReturn:
                self.isEditorCommitInFlight = true
                self.persistEditedMarkdown(localMarkdown, to: fileURL) { result in
                    self.handleEditedMarkdownSaveResult(result, body: localMarkdown, editor: editor,
                                                        revision: revision, exitAfter: false)
                }
            case .alertThirdButtonReturn:
                // Read again: the file may have changed once more while the
                // sheet was open.
                guard let latest = try? String(contentsOf: fileURL, encoding: .utf8) else {
                    NSSound.beep()
                    return
                }
                self.adoptExternalMarkdown(latest, editor: editor, exitAfter: false)
            default:
                self.declinedDiskMarkdown = diskMarkdown
                self.startAutoSaveTimerIfNeeded()
            }
        }
    }

    func diskFileState(for url: URL?, expectedMarkdown: String?) -> DiskFileState {
        guard let url, let expectedMarkdown else { return .unreadable }
        do {
            let diskMarkdown = try String(contentsOf: url, encoding: .utf8)
            return diskMarkdown == expectedMarkdown ? .unchanged : .modified(diskMarkdown)
        } catch {
            return FileManager.default.fileExists(atPath: url.path) ? .unreadable : .missing
        }
    }

    func saveEditedMarkdown(_ text: String,
                            diskState: DiskFileState,
                            completion: @escaping (EditedMarkdownSaveResult) -> Void) {
        guard let url = currentFileURL else {
            completion(.cancelled)
            return
        }
        if isPerformingAutomaticSave {
            guard case .unchanged = diskState else {
                completion(.cancelled)
                return
            }
        }
        switch diskState {
        case .unchanged:
            persistEditedMarkdown(text, to: url, completion: completion)
        case let .modified(externalMarkdown):
            presentExternalEditConflict(localMarkdown: text,
                                        externalMarkdown: externalMarkdown,
                                        fileURL: url,
                                        completion: completion)
        case .missing:
            presentUnavailableFileConflict(localMarkdown: text,
                                           fileURL: url,
                                           reason: NSLocalizedString(
                                               "The file was removed while it was open.",
                                               comment: "Unavailable file conflict reason"
                                           ),
                                           overwriteTitle: NSLocalizedString(
                                               "Recreate File",
                                               comment: "Unavailable file conflict button"
                                           ),
                                           completion: completion)
        case .unreadable:
            presentUnavailableFileConflict(localMarkdown: text,
                                           fileURL: url,
                                           reason: NSLocalizedString(
                                               "The file could not be read to verify that it is unchanged.",
                                               comment: "Unavailable file conflict reason"
                                           ),
                                           overwriteTitle: NSLocalizedString(
                                               "Save Anyway",
                                               comment: "Unavailable file conflict button"
                                           ),
                                           completion: completion)
        }
    }

    func rerenderCurrentPreview() {
        guard let url = currentFileURL, let markdown = currentMarkdown else { return }
        displayCurrentDocument(text: markdown, fileURL: url)
    }

    private func presentExternalEditConflict(
        localMarkdown: String,
        externalMarkdown: String,
        fileURL: URL,
        completion: @escaping (EditedMarkdownSaveResult) -> Void
    ) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = NSLocalizedString(
            "This document changed on disk",
            comment: "External edit conflict alert title"
        )
        alert.informativeText = String(
            format: NSLocalizedString(
                "Another app changed %@. Cancel keeps your changes unsaved. Choose which version to keep.",
                comment: "External edit conflict alert message"
            ),
            fileURL.lastPathComponent
        )
        alert.addButton(withTitle: NSLocalizedString("Keep My Changes", comment: "Conflict alert button"))
        alert.addButton(withTitle: NSLocalizedString("Reload from Disk", comment: "Conflict alert button"))
        alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "Alert button"))
        alert.beginSheetModal(for: documentWindow) { [weak self] response in
            guard let self else {
                completion(.cancelled)
                return
            }
            switch response {
            case .alertFirstButtonReturn:
                self.persistEditedMarkdown(localMarkdown, to: fileURL, completion: completion)
            case .alertSecondButtonReturn:
                // The sheet may remain open while another editor writes
                // again. Reload the latest bytes instead of the snapshot
                // captured when the conflict was first detected.
                if let latestMarkdown = try? String(contentsOf: fileURL, encoding: .utf8) {
                    completion(.reloaded(latestMarkdown))
                } else {
                    completion(.reloaded(externalMarkdown))
                }
            default:
                completion(.cancelled)
            }
        }
    }

    private func presentUnavailableFileConflict(
        localMarkdown: String,
        fileURL: URL,
        reason: String,
        overwriteTitle: String,
        completion: @escaping (EditedMarkdownSaveResult) -> Void
    ) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = NSLocalizedString(
            "Unable to verify the document on disk",
            comment: "Unavailable file conflict alert title"
        )
        alert.informativeText = String(
            format: NSLocalizedString(
                "%@ Cancel keeps your changes unsaved.",
                comment: "Unavailable file conflict alert message"
            ),
            reason
        )
        alert.addButton(withTitle: overwriteTitle)
        alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "Alert button"))
        alert.beginSheetModal(for: documentWindow) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else {
                completion(.cancelled)
                return
            }
            self.persistEditedMarkdown(localMarkdown, to: fileURL, completion: completion)
        }
    }

    private func persistEditedMarkdown(
        _ text: String,
        to url: URL,
        completion: @escaping (EditedMarkdownSaveResult) -> Void
    ) {
        // Not the permission panel below: that would present a refusal as a
        // sandbox problem the reader could fix by choosing the file again.
        guard !AppBundleWriteGuard.isInsideAppBundle(url) else {
            presentBundleWriteRefusal(AppBundleWriteGuard.WriteRefused())
            completion(.cancelled)
            return
        }
        if write(text, to: url) {
            completion(.saved)
            return
        }
        guard !isPerformingAutomaticSave else {
            completion(.cancelled)
            return
        }
        // Sandbox denied the write — the file came in through the read-only
        // filesystem exception (folder navigator) rather than a user-selected
        // grant. A save panel pointed at the same file converts the user's
        // confirmation into a read-write grant.
        let panel = NSSavePanel()
        panel.directoryURL = url.deletingLastPathComponent()
        panel.nameFieldStringValue = url.lastPathComponent
        panel.message = NSLocalizedString(
            "Markdown Preview needs your permission to save this file.",
            comment: "Save panel permission message"
        )
        panel.beginSheetModal(for: documentWindow) { [weak self] response in
            guard let self, response == .OK, let chosen = panel.url else {
                completion(.cancelled)
                return
            }
            let ok = self.write(text, to: chosen)
            if ok, chosen.standardizedFileURL != url.standardizedFileURL {
                // Saved under a different name — follow the new file.
                self.handleRename(to: chosen)
            }
            completion(ok ? .saved : .cancelled)
        }
    }

    private func write(_ text: String, to url: URL) -> Bool {
        // The last backstop: no path reaches the app bundle's files from here.
        guard !AppBundleWriteGuard.isInsideAppBundle(url) else { return false }
        // Atomic first (safe against partial writes); a file-scoped sandbox
        // grant can deny the temp-file rename, so fall back to in-place.
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return true
        } catch {
            do {
                try text.write(to: url, atomically: false, encoding: .utf8)
                return true
            } catch {
                return false
            }
        }
    }
}
