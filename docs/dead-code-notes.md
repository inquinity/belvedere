# Dead-code notes

Why findings are accepted in `docs/dead-code-baseline.txt`. The baseline itself is written and read by outskirts
(`scripts/outskirts.sh --write-baseline`) and is not edited by hand; the reasoning lives here, dated, in prose.
A new finding fails `just dead-code`: investigate it like a failing test (CLAUDE.md, "Trace what new state actually
reaches").

The notes below were moved here word for word from the header of the hand-written baseline used with Periphery
(generated 2026-09-29, against the upstream 0.0.63 merge). Add a note for each sync round that baselines something
that is not obviously a false positive.

## Caveats of the scan

(Written for the old hand-kept baseline; "these lines" now means the entries outskirts keeps in the baseline.)

Generated 2026-09-29 against the upstream 0.0.63 merge. Each line here
is a known, already-reviewed finding, not something to fix on sight.

A new run reporting exactly these lines is clean. A NEW line not in this
file is what the check exists to catch — investigate it before merging
(see CLAUDE.md, "Trace what new state actually
reaches"). A line that DISAPPEARS is welcome; delete it from here.

Caveat: this scans only the belvedere Xcode scheme. A declaration used
solely by tests/swift-tests (the symlinked SPM test package — see
QuickLookFirstResponderPolicy.rationale below) reads as unused here even
though it is genuinely load-bearing; check that package before removing
anything this flags.

## Reviewed findings

### Reviewed at the 0.0.62 merge
- FileSearchMatcher rank/init(relativePath:)/score and
  ThemeColorsSetting.isCustomized are used only by tests/swift-tests.

### Reviewed at the 0.0.63 merge
- ReaderRenderSettings.fingerprint was read only by the reopen-snapshot code
  Belvedere removed; the file is upstream's and kept untouched.
- EscapingHTMLFormatter's MarkdownTableEdit / TaskCheckboxSource helpers are
  dead upstream too, left behind by upstream's read-only reading view.

### Reviewed at the export rewrite (2026-11-17, upstream GH-476)
- DocumentExportSession.printCompletion and the export panel's
  printInfoObservers are assigned only to keep the print callback object and
  the key-value observations alive while the panel is open.
- DocumentExportSession's didRun(_:success:contextInfo:) takes the parameters
  AppKit's selector requires; the old export file's copy of it was removed.

### Reviewed at the third upstream round (2026-11-19)
- toggleSourceModeFromBar(_:) and toggleSourceModeFromContextMenu(_:) are
  @objc target-action methods; AppKit passes the sender the selector names.

### First outskirts scan (2026-11-30)
- outskirts replaced Periphery and wrote the baseline itself: 45 entries, against 47 lines in the hand-written one.
  Every note above still explains the entries it names. outskirts also reports unused parameters and imports,
  which Periphery did not; the `sender` parameters of target-action methods are the same `@objc` case as the
  third upstream round above.

## Warnings

A release build has no compiler warnings (*Cleanup before release* in `docs/RELEASING.md`). What stays, and why:

### 2026-12-09
- `appintentsmetadataprocessor: warning: Metadata extraction skipped, no AppIntents.framework dependency found`,
  once per target, in every Xcode 27 build. Belvedere has no App Intents, so there is nothing to extract and the
  tool says so. It comes from Xcode's build phase, not from our code, and a project setting that silenced it
  would be a build-configuration change for no gain. Accepted; re-check if Xcode changes the wording or the
  project gains an App Intent.
