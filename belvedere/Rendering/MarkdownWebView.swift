//
//  MarkdownWebView.swift
//  belvedere
//

import Cocoa
import os
import WebKit

/// Presents table operations with a real AppKit context menu. The web views
/// only identify the clicked cell and apply the selected command; menu
/// rendering, submenus, keyboard navigation, and accessibility stay native.
/// Explicitly main-actor: the app target isolates everything to the main actor by default, but the Quick Look
/// target compiles this file without that default, and `present(in:)` touches AppKit views.
@MainActor
final class TableContextMenuPresenter: NSObject {
    struct Context {
        let canInsertRowAbove: Bool
        let canDuplicateRow: Bool
        let canDeleteRow: Bool
        let canDeleteColumn: Bool
        let showsDuplicateRow: Bool
    }

    private let context: Context
    private let actionHandler: (String) -> Void

    init(context: Context, actionHandler: @escaping (String) -> Void) {
        self.context = context
        self.actionHandler = actionHandler
    }

    func present(in view: NSView) {
        let menu = NSMenu(title: NSLocalizedString("Table", comment: "Table context menu title"))
        menu.autoenablesItems = false

        let rowItem = NSMenuItem(
            title: NSLocalizedString("Row", comment: "Table context menu submenu"),
            action: nil,
            keyEquivalent: ""
        )
        rowItem.submenu = rowMenu()
        menu.addItem(rowItem)

        let columnItem = NSMenuItem(
            title: NSLocalizedString("Column", comment: "Table context menu submenu"),
            action: nil,
            keyEquivalent: ""
        )
        columnItem.submenu = columnMenu()
        menu.addItem(columnItem)

        guard let window = view.window else { return }
        let windowPoint = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        let viewPoint = view.convert(windowPoint, from: nil)
        menu.popUp(positioning: nil, at: viewPoint, in: view)
    }

    private func rowMenu() -> NSMenu {
        let menu = NSMenu(title: NSLocalizedString("Row", comment: "Table row context menu title"))
        menu.autoenablesItems = false
        menu.addItem(command(NSLocalizedString("Select Row", comment: "Table context menu item"), operation: "selectRow",
                             enabled: context.canDeleteRow))
        menu.addItem(.separator())
        menu.addItem(command(NSLocalizedString("Add Row Above", comment: "Table context menu item"), operation: "insertRowBefore",
                             enabled: context.canInsertRowAbove))
        menu.addItem(command(NSLocalizedString("Add Row Below", comment: "Table context menu item"), operation: "insertRowAfter"))
        if context.showsDuplicateRow {
            menu.addItem(.separator())
            menu.addItem(command(NSLocalizedString("Duplicate Row", comment: "Table context menu item"), operation: "duplicateRow",
                                 enabled: context.canDuplicateRow))
        }
        menu.addItem(.separator())
        menu.addItem(command(NSLocalizedString("Delete Row", comment: "Table context menu item"), operation: "deleteRow",
                             enabled: context.canDeleteRow))
        return menu
    }

    private func columnMenu() -> NSMenu {
        let menu = NSMenu(title: NSLocalizedString("Column", comment: "Table column context menu title"))
        menu.autoenablesItems = false
        menu.addItem(command(NSLocalizedString("Select Column", comment: "Table context menu item"), operation: "selectColumn",
                             enabled: context.canDeleteColumn))
        menu.addItem(.separator())
        menu.addItem(command(NSLocalizedString("Add Column Left", comment: "Table context menu item"), operation: "insertColumnBefore"))
        menu.addItem(command(NSLocalizedString("Add Column Right", comment: "Table context menu item"), operation: "insertColumnAfter"))
        menu.addItem(.separator())
        menu.addItem(command(NSLocalizedString("Delete Column", comment: "Table context menu item"), operation: "deleteColumn",
                             enabled: context.canDeleteColumn))
        return menu
    }

    private func command(_ title: String,
                         operation: String,
                         enabled: Bool = true) -> NSMenuItem {
        let item = NSMenuItem(
            title: title,
            action: #selector(performTableCommand(_:)),
            keyEquivalent: ""
        )
        item.target = self
        item.representedObject = operation
        item.isEnabled = enabled
        return item
    }

    @objc private func performTableCommand(_ sender: NSMenuItem) {
        guard let operation = sender.representedObject as? String else { return }
        actionHandler(operation)
    }
}

extension Logger {
    private nonisolated static let subsystem = Bundle.main.bundleIdentifier ?? "com.altmansoftwaredesign.belvedere"
    nonisolated static let perf = Logger(subsystem: subsystem, category: "perf")
}

enum SearchMode {
    case contains
    case beginsWith
}

struct SourceScrollAnchor {
    /// Fractional one-based source line at the top of the viewport.
    let sourcePosition: CGFloat
    /// CSS-px distance from the viewport top down to the anchor's rendered
    /// top. Nonzero only near the document top, where the viewport sits
    /// inside the page padding and the fractional line alone would restore
    /// the position one padding too low.
    let topGap: CGFloat

    /// Decodes the `{position, gap}` dictionaries produced by the editor's
    /// getScrollAnchor() and the preview's source-anchor script.
    init?(scriptResult: Any?) {
        guard let raw = scriptResult as? [String: Any],
              let position = raw["position"] as? NSNumber else { return nil }
        sourcePosition = CGFloat(truncating: position)
        topGap = (raw["gap"] as? NSNumber).map { CGFloat(truncating: $0) } ?? 0
    }
}

struct FindResult {
    let top: CGFloat?
    let bottom: CGFloat?
    let index: Int
    let total: Int

    static let none = FindResult(top: nil, bottom: nil, index: 0, total: 0)
}

final class MarkdownWebView: NSView, WKNavigationDelegate {

    let webView: WKWebView

    /// Installed by the app's window so a file or folder dropped on the reader
    /// is the window's to handle. See `PreviewWKWebView`.
    func installFileDrop(operation: @escaping (NSDraggingInfo) -> NSDragOperation?,
                         perform: @escaping (NSDraggingInfo) -> Bool?) {
        guard let preview = webView as? PreviewWKWebView else { return }
        preview.fileDropOperation = operation
        preview.performFileDrop = perform
    }
    var heightDidChange: ((CGFloat) -> Void)?
    /// Fires when a display() call has put the fresh article into the DOM —
    /// after the fast-path body swap completes, or after a full page load
    /// finishes. Unlike heightDidChange, this also fires when the new
    /// document happens to lay out at the same height as the old one.
    var contentDidReplace: (() -> Void)?
    var selectedTextDidChange: ((String?) -> Void)?
    /// Whether the reader has selected article text, for Copy as Plain Text.
    private var hasSelectedText = false
    var zoomDidChange: ((CGFloat) -> Void)?
    var fragmentLinkActivated: ((String) -> Void)?
    var pointerDocumentYDidChange: ((CGFloat) -> Void)?
    /// The destination of the link under the pointer, as text for the status
    /// bar, or nil when the pointer is not over a link. Not set in Quick Look,
    /// which has no window to draw the bar in.
    var linkHoverDidChange: ((String?) -> Void)?
    var localMarkdownLinkActivated: ((URL) -> Void)?
    var scrollDidChange: (() -> Void)?
    private let assetScheme = MarkdownAssetScheme()
    private var currentAssetBase: URL?
    /// Wider than the document's folder only when the reader opened a folder
    /// containing it — see `MarkdownAccessPolicy`.
    private var currentContainmentRoot: URL?
    private let messageBridge = HostBridge()

    private struct RendererFingerprint: Equatable {
        let math: Bool
        let mermaid: Bool
        let code: Bool

        /// True if every renderer the new doc needs is already loaded — the
        /// gate for the fast-path innerHTML swap.
        func covers(_ other: RendererFingerprint) -> Bool {
            (!other.math || math)
                && (!other.mermaid || mermaid)
                && (!other.code || code)
        }
    }
    private var loadedFingerprint: RendererFingerprint?
    /// The width this view's page is rendered for. The window sets it: it is the
    /// saved default unless the window has overridden it for itself.
    var contentWidthSetting: ContentWidthSetting = .current
    /// Whether this view's page joins single new lines. The window sets it: the
    /// saved default when the window opened, unless the window has changed it.
    var strictLineBreaks: Bool = StrictLineBreaksSetting.current
    /// Whether the current page has finished loading. False from the moment a
    /// page is discarded until its replacement has loaded.
    private(set) var isPageReady = false
    // Bumped on every display() call so a slower render finishing after a
    // newer one is dropped instead of clobbering the latest article.
    private var renderGeneration: UInt64 = 0
    /// A document as it reached the page: its folder and boundary. `display`
    /// sets `currentAssetBase` and `currentContainmentRoot` at once, before
    /// the render lands, so those can be ahead of what the page shows;
    /// anything that copies the page uses this instead.
    struct AppliedDocument: Equatable {
        let assetBase: URL?
        let containmentRoot: URL?
    }
    /// The last document that reached the page, or nil before the first.
    private(set) var appliedDocument: AppliedDocument?
    /// A full page load in flight, applied when that load finishes.
    private var pendingAppliedDocument: AppliedDocument?
    // Last unzoomed document height reported by the page (CSS pixels). Cached
    // so a pageZoom change can re-fire heightDidChange with the right scale
    // without waiting for JS to post a fresh value (it won't — scrollHeight
    // is invariant under pageZoom).
    private var lastReportedDocumentHeight: CGFloat = 1
    // Last scroll offset reported by the page (CSS pixels) — the only scroll
    // position visible to the host without `webScrollView`.
    private var lastReportedScrollY: CGFloat = 0
    private var zoomDefaultsKey: String?
    private var magnificationStartZoom: CGFloat?
    private var accumulatedMagnification: CGFloat = 0
    private var didMagnifyDuringCurrentGesture = false
    private var isPointerOverMermaidFigure = false
    private var currentMarkdown: String?
    private weak var webScrollView: NSScrollView?
    nonisolated(unsafe) private var scrollBoundsObserver: NSObjectProtocol?

    /// A spare's empty page also loads the math and code renderers, so it
    /// can take most documents without a full page load.
    private let isSpare: Bool

    convenience init(spare: Bool) {
        self.init(frame: .zero, spare: spare)
    }

    override convenience init(frame frameRect: NSRect) {
        self.init(frame: frameRect, spare: false)
    }

    private init(frame frameRect: NSRect, spare: Bool) {
        isSpare = spare
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(assetScheme, forURLScheme: MarkdownAssetScheme.scheme)
        config.userContentController.addUserScript(Self.disableContextMenuScript)
        config.userContentController.add(messageBridge, name: HostBridge.name)
        Self.disableUserInstalledFonts(in: config.preferences)
        webView = PreviewWKWebView(frame: .zero, configuration: config)
        super.init(frame: frameRect)

        messageBridge.owner = self
        webView.setValue(false, forKey: "drawsBackground")
        webView.navigationDelegate = self
        webView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: topAnchor),
            webView.bottomAnchor.constraint(equalTo: bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        DispatchQueue.main.async { [weak self] in
            self?.configureWebKitScrollView()
            self?.warmupVendors()
        }
    }

    deinit {
        if let scrollBoundsObserver {
            NotificationCenter.default.removeObserver(scrollBoundsObserver)
        }
    }

    private static let disableContextMenuScript = WKUserScript(
        source: """
        let pointerFrame = null;
        let pointerY = 0;
        const reportPointer = event => {
            if (!window.mdPreviewPointerTracking || !event.target.closest('article.markdown-body')) return;
            pointerY = event.clientY + window.scrollY;
            if (pointerFrame !== null) return;
            pointerFrame = requestAnimationFrame(() => {
                pointerFrame = null;
                if (!window.mdPreviewPointerTracking) return;
                window.webkit.messageHandlers.mdPreviewHost.postMessage({
                    kind: 'pointerPosition', value: pointerY
                });
            });
        };
        document.addEventListener('pointermove', reportPointer, {passive: true});
        // The link under the pointer, so the window can name where it goes. Only
        // the address is sent; the page's own text for the link is never shown.
        let hoveredLink = null;
        const reportHover = link => {
            if (link === hoveredLink) return;
            hoveredLink = link;
            const host = window.webkit && window.webkit.messageHandlers
                && window.webkit.messageHandlers.mdPreviewHost;
            if (host) host.postMessage({kind: 'linkHover', url: link ? link.href : null});
        };
        document.addEventListener('mouseover', event => {
            const link = event.target.closest && event.target.closest('a[href]');
            reportHover(link && link.closest('article.markdown-body') ? link : null);
        }, {passive: true});
        document.documentElement.addEventListener('mouseleave', () => reportHover(null));
        document.addEventListener('contextmenu', event => {
            const link = event.target.closest('a[href]');
            if (link) {
                event.preventDefault();
                event.stopImmediatePropagation();
                window.webkit.messageHandlers.mdPreviewHost.postMessage({
                    kind: 'linkContextMenu', url: link.href
                });
                return;
            }
            const selection = window.getSelection();
            if (selection && selection.toString().trim().length > 0) return;
            event.preventDefault();
        }, true);
        """,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: true
    )

    /// Warm only the stable preview shell. Plain documents can populate this
    /// ready page immediately, while rich documents deliberately take a fresh
    /// lazy-vendor load so their text paints before KaTeX, Mermaid, or
    /// highlight.js work and the idle page does not retain those runtimes.
    private static let warmupMarkdown = ""

    private func warmupVendors() {
        // Opening a real document during launch takes priority over
        // speculative WebKit work, which otherwise competes with the first
        // Markdown render on cold open.
        guard renderGeneration == 0,
              !isPageReady,
              loadedFingerprint == nil else { return }
        let baseHref = MarkdownAssetResolution.rootBaseHref
        let markdown = Self.warmupMarkdown
        let contentWidth = ContentWidthSetting.current.renderWidth
        let themeOverrides = Self.currentThemeOverrides()
        let markdownFlavor = MarkdownFlavorSetting.current
        let preloadsMathAndCode = isSpare
        let chromeZoom = chromeZoom
        Task { @concurrent [weak self] in
            let rendered = Self.timedRender(label: "warmup",
                                            markdown: markdown,
                                            assetBaseHref: baseHref,
                                            contentWidth: contentWidth,
                                            markdownFlavor: markdownFlavor,
                                            themeOverrides: themeOverrides,
                                            chromeZoom: chromeZoom,
                                            warmup: true,
                                            preloadsMathAndCode: preloadsMathAndCode)
            await self?.applyWarmup(rendered)
        }
    }

    private func applyWarmup(_ rendered: MarkdownHTML.RenderedHTML) {
        // Another display() may have arrived during the off-main render and
        // taken priority over the speculative shell.
        guard renderGeneration == 0,
              !isPageReady,
              loadedFingerprint == nil else { return }
        loadedFingerprint = RendererFingerprint(
            math: rendered.containsMath,
            mermaid: rendered.containsMermaid,
            code: rendered.containsCode
        )
        webView.loadHTMLString(PreviewContentPolicy.applying(to: rendered.html), baseURL: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Reader fonts are all system fonts, and DOMPurify strips page styles,
    /// so pages never need user-installed fonts. Turning them off stops WebKit
    /// registering those fonts with the font service during start-up, which
    /// blocks the main thread (about 30 ms of cold launch).
    private static func disableUserInstalledFonts(in preferences: WKPreferences) {
        let selector = NSSelectorFromString("_setShouldAllowUserInstalledFonts:")
        guard preferences.responds(to: selector) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        let setter = unsafeBitCast(preferences.method(for: selector), to: Setter.self)
        setter(preferences, selector, false)
    }

    /// True once the empty launch page has loaded and no document has been
    /// shown yet, so a new window can adopt this reader as is.
    var isReadyAsSpare: Bool {
        renderGeneration == 0 && isPageReady && superview == nil
    }

    /// True once any `display()` has been requested.
    var hasRequestedDocument: Bool { renderGeneration > 0 }

    private var lastContentProcessReload: Date?
    private var pendingContentProcessReload: DispatchWorkItem?

    override func layout() {
        super.layout()
        configureWebKitScrollView()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        configureWebKitScrollView()
    }

    /// Empties the visible article without unloading the page, so the next
    /// `display()` still hits the fast-path.
    /// Asks the page to report its selection again (see resyncSelectedText).
    func resyncSelectedText() {
        webView.evaluateJavaScript("window.MdPreview?.resyncSelectedText?.()", completionHandler: nil)
    }

    func clearContent() {
        appliedDocument = nil
        pendingAppliedDocument = nil
        guard isPageReady else { return }
        webView.evaluateJavaScript("window.MdPreview && MdPreview.update('');") { _, _ in }
    }

    /// The page `<base>` mirrors the document folder's absolute path so
    /// WebKit can resolve relative links — including `../` into parent
    /// folders — before they reach the scheme handler.
    private var currentBaseHref: String {
        currentAssetBase.map { MarkdownAssetResolution.baseHref(forFolder: $0) }
            ?? MarkdownAssetResolution.rootBaseHref
    }

    /// `containmentRoot` bounds asset loads and link targets. Passed `nil` — as
    /// Quick Look and the warmup page leave it — the document's own folder
    /// bounds them, which is the narrowest answer.
    func display(markdown: String, assetBaseURL: URL?, containmentRoot: URL?) {
        pendingContentProcessReload?.cancel()
        pendingContentProcessReload = nil
        currentMarkdown = markdown
        isPointerOverMermaidFigure = false
        // A different boundary changes which assets resolve, and the fast path
        // below swaps the article body while keeping DOM nodes — an <img> that
        // failed under the old boundary is never requested again. Opening a
        // project folder would then leave its own images broken until the
        // reader switched documents. Reload fully, as a settings change does.
        if containmentRoot != currentContainmentRoot {
            loadedFingerprint = nil
            isPageReady = false
        }
        assetScheme.setBaseURL(assetBaseURL)
        assetScheme.setContainmentRoot(containmentRoot)
        currentAssetBase = assetBaseURL
        currentContainmentRoot = containmentRoot
        let baseHref = currentBaseHref
        renderGeneration &+= 1
        let generation = renderGeneration
        let contentWidth = contentWidthSetting.renderWidth
        let strictLineBreaks = strictLineBreaks
        let markdownFlavor = MarkdownFlavorSetting.current
        let themeOverrides = Self.currentThemeOverrides()
        let chromeZoom = chromeZoom
        Task { @concurrent [weak self] in
            let rendered = Self.timedRender(label: "display",
                                            markdown: markdown,
                                            assetBaseHref: baseHref,
                                            contentWidth: contentWidth,
                                            strictLineBreaks: strictLineBreaks,
                                            markdownFlavor: markdownFlavor,
                                            themeOverrides: themeOverrides,
                                            chromeZoom: chromeZoom)
            #if DEBUG
            let renderFinishedAt = DispatchTime.now().uptimeNanoseconds
            await self?.applyDisplayDebug(
                rendered,
                generation: generation,
                renderFinishedAt: renderFinishedAt
            )
            #else
            await self?.applyDisplay(rendered, generation: generation)
            #endif
        }
    }

    /// Logs Swift-side render duration alongside the JS-side `MdPreviewPerf`
    /// entries, so a single `log stream --predicate 'subsystem ==
    /// "com.altmansoftwaredesign.belvedere"'` shows render → load → first-paint end to end.
    private nonisolated static func timedRender(label: String,
                                                markdown: String,
                                                assetBaseHref: String,
                                                contentWidth: MarkdownHTML.ContentWidth,
                                                strictLineBreaks: Bool = StrictLineBreaksSetting.current,
                                                markdownFlavor: MarkdownFlavor,
                                                themeOverrides: MarkdownHTML.ThemeOverrides? = nil,
                                                chromeZoom: CGFloat,
                                                warmup: Bool = false,
                                                preloadsMathAndCode: Bool = false) -> MarkdownHTML.RenderedHTML {
        let t0 = DispatchTime.now()
        let rendered = MarkdownHTML.render(markdown: markdown,
                                           allowsScroll: true,
                                           assetBaseHref: assetBaseHref,
                                           vendorLoading: .lazy,
                                           contentWidth: contentWidth,
                                           themeOverrides: themeOverrides,
                                           strictLineBreaks: strictLineBreaks,
                                           markdownFlavor: markdownFlavor,
                                           warmup: warmup,
                                           preloadsMathAndCode: preloadsMathAndCode,
                                           pageTopClearance: MarkdownHTML.appPageTopClearance,
                                           chromeZoom: chromeZoom)
        let elapsedMs = Int(
            (Double(DispatchTime.now().uptimeNanoseconds - t0.uptimeNanoseconds)
             / 1_000_000).rounded()
        )
        Logger.perf.debug(
            "[mdp-perf-swift] \(label, privacy: .public) render +\(elapsedMs, privacy: .public)ms (\(markdown.count, privacy: .public) chars)"
        )
        return rendered
    }

    #if DEBUG
    private func applyDisplayDebug(_ rendered: MarkdownHTML.RenderedHTML,
                                   generation: UInt64,
                                   renderFinishedAt: UInt64) {
        let enteredAt = DispatchTime.now().uptimeNanoseconds
        Logger.perf.debug(
            "[mdp-perf-swift] render finish -> MainActor +\(Self.debugMilliseconds(from: renderFinishedAt, to: enteredAt), privacy: .public)ms"
        )
        applyDisplay(rendered, generation: generation)
        let returnedAt = DispatchTime.now().uptimeNanoseconds
        Logger.perf.debug(
            "[mdp-perf-swift] applyDisplay sync +\(Self.debugMilliseconds(from: enteredAt, to: returnedAt), privacy: .public)ms"
        )
    }
    #endif

    private func applyDisplay(_ rendered: MarkdownHTML.RenderedHTML,
                              generation: UInt64) {
        // A newer display() bumped the generation while this render was
        // off-main — drop the stale result so the latest article wins.
        guard generation == renderGeneration else { return }
        let applied = AppliedDocument(assetBase: currentAssetBase,
                                      containmentRoot: currentContainmentRoot)
        let fingerprint = RendererFingerprint(
            math: rendered.containsMath,
            mermaid: rendered.containsMermaid,
            code: rendered.containsCode
        )

        // Fast path: the loaded page already has every renderer the new doc
        // needs — swap the article body via JS instead of reloading the
        // WKWebView. The launch-time shell intentionally has no rich renderers,
        // so a first math/Mermaid/code document gets a progressive lazy load.
        if isPageReady, let loaded = loadedFingerprint, loaded.covers(fingerprint) {
            // The loaded page keeps its original <base> across body swaps —
            // pass the current document's base along so relative links keep
            // resolving against the right folder after switching files.
            webView.callAsyncJavaScript(
                """
                if (!window.MdPreview) return false;
                window.MdPreview.update(articleHTML, { baseHref, source });
                return true;
                """,
                arguments: [
                    "articleHTML": rendered.articleHTML,
                    "baseHref": currentBaseHref,
                    "source": rendered.markdown,
                ],
                in: nil,
                in: .page
            ) { [weak self] _ in
                #if !QUICK_LOOK_EXTENSION
                self?.applyThemeColors()
                #endif
                self?.appliedDocument = applied
                self?.contentDidReplace?()
            }
            return
        }

        // A full page load drops any selection in the old page without a
        // selectionchange, and the new page starts with no selection.
        hasSelectedText = false
        selectedTextDidChange?(nil)

        #if DEBUG
        let loadStartedAt = DispatchTime.now().uptimeNanoseconds
        webView.loadHTMLString(PreviewContentPolicy.applying(to: rendered.html), baseURL: nil)
        let loadReturnedAt = DispatchTime.now().uptimeNanoseconds
        Logger.perf.debug(
            "[mdp-perf-swift] loadHTMLString call +\(Self.debugMilliseconds(from: loadStartedAt, to: loadReturnedAt), privacy: .public)ms"
        )
        #else
        webView.loadHTMLString(PreviewContentPolicy.applying(to: rendered.html), baseURL: nil)
        #endif
        loadedFingerprint = fingerprint
        pendingAppliedDocument = applied
        isPageReady = false
    }

    func reloadPreview() {
        guard let currentMarkdown else { return }
        // Carry the boundary through: dropping it here would narrow an open
        // project back to the document's own folder on the next reload.
        display(markdown: currentMarkdown,
                assetBaseURL: currentAssetBase,
                containmentRoot: currentContainmentRoot)
    }

    /// Full reload (no fast-path) so render-time settings — appearance,
    /// content width — are re-evaluated. The fingerprint reset is
    /// unconditional so a warmup-only page rendered under the old settings
    /// can't be fast-pathed into later.
    func reloadPreviewForSettingChange() {
        discardLoadedPage()
        reloadPreview()
    }

    /// Makes the next `display()` load a full page instead of updating the
    /// loaded one.
    func discardLoadedPage() {
        loadedFingerprint = nil
        isPageReady = false
    }

    /// User theme colors read at render time. The Quick Look extension
    /// compiles this file but not `ThemeColorsSetting` and keeps the default
    /// palette for now.
    private static func currentThemeOverrides() -> MarkdownHTML.ThemeOverrides? {
        #if QUICK_LOOK_EXTENSION
        return nil
        #else
        return ThemeColorsSetting.current.markdownThemeOverrides
        #endif
    }

    #if !QUICK_LOOK_EXTENSION
    /// Rewrites the theme override `<style>` in the loaded page so a color
    /// edited in Settings restyles the preview live, without a reload. Fresh
    /// renders embed the same CSS via `currentThemeOverrides`.
    /// Restyles the loaded page for a reader-layout change without a reload,
    /// the same way `applyThemeColors` handles a color edit.
    func applyReaderLayout() {
        webView.evaluateJavaScript(
            ReaderLayoutSetting.styleUpdateScript(css: ReaderLayoutSetting.current.pageCSS)
        ) { _, _ in }
    }

    func applyThemeColors() {
        let css = Self.currentThemeOverrides()?.css ?? ""
        webView.evaluateJavaScript(
            ThemeColorsSetting.styleUpdateScript(css: css)
        ) { _, _ in }
    }
    #endif

    #if DEBUG
    private nonisolated static func debugMilliseconds(from start: UInt64,
                                                      to end: UInt64) -> Int {
        Int((Double(end - start) / 1_000_000).rounded())
    }
    #endif



    #if !QUICK_LOOK_EXTENSION
    /// Built the first time a reader grants a remote image, so a window that
    /// never grants one never creates a URL session at all.
    private lazy var remoteImageFetcher = RemoteImageFetcher()
    #endif

    /// Explains why an in-folder reference failed to render.
    ///
    /// No grant is involved: the page only asks for references inside the
    /// document's own folder, which the app already tried to read while
    /// rendering. The answer is a reason, never bytes — a file that would have
    /// loaded is reported as "no reason", not quietly substituted, because the
    /// reader asked what went wrong rather than for the image.
    fileprivate func classifyDeferredFailure(token: String, src: String) {
        func answer(_ reason: String?) {
            let value = reason.map { javaScriptStringLiteral($0) } ?? "null"
            webView.evaluateJavaScript(
                "window.MdPreview && MdPreview.explainDeferredFailure(\(javaScriptStringLiteral(token)), \(value));"
            ) { _, _ in }
        }
        // Only a file the scheme handler itself would have served may be
        // examined, judged by the same rule: its boundary, with `..` resolved
        // and symlinks followed. The page's own "is it in the folder?" check is
        // a string prefix, and `..%2F` decodes to a real `..` after it -- a
        // prefix test here once let a document probe any file on disk, and
        // hang the app reading a huge one, without a click.
        guard let url = URL(string: src),
              let base = currentAssetBase
        else { return answer(nil) }
        let boundary = currentContainmentRoot ?? base
        let file: URL?
        if url.scheme == MarkdownAssetScheme.scheme {
            file = MarkdownAssetResolution.fileURL(for: url, containedIn: boundary)
        } else if url.isFileURL,
                  MarkdownAssetResolution.isContained(url.standardizedFileURL, in: boundary) {
            file = url.standardizedFileURL
        } else {
            file = nil
        }
        guard let file else { return answer(nil) }
        answer(DeferredAssetLoader.reasonForInFolderFailure(atPath: file.path)?.rawValue)
    }

    /// Serves one blocked asset after the reader clicked its placeholder (click-to-load).
    ///
    /// This is the only path by which content outside the containment boundary
    /// reaches the page, so it is deliberately narrow. `DeferredAssetLoader`
    /// verifies the bytes really are an image and caps the size; the
    /// result goes back as a `data:` URL, which `img-src` already allows, so
    /// no policy is relaxed to make the click work.
    ///
    /// A remote URL is fetched, and only here. Nothing about a document being
    /// open reaches the network: the CSP still refuses the page's own request,
    /// the placeholder is what the reader sees, and the click is the decision.
    /// One click fetches one image, and nothing is remembered — the next
    /// remote image, from the same host or another, asks again. Quick Look
    /// grants nothing and so never gets here.
    fileprivate func loadDeferredAsset(token: String, src: String) {
        func resolve(_ dataURL: String?, _ refusal: String?) {
            let value = dataURL.map { "'\($0)'" } ?? "null"
            let reason = refusal.map { "'\($0)'" } ?? "null"
            webView.evaluateJavaScript(
                "window.MdPreview && MdPreview.resolveDeferredAsset('\(token)', \(value), \(reason));"
            ) { _, _ in }
        }

        guard let url = URL(string: src) else { return resolve(nil, "unavailable") }

        if RemoteImageRequestPolicy.isEligible(url) {
            #if QUICK_LOOK_EXTENSION
            return resolve(nil, "unavailable")
            #else
            Task {
                switch await self.remoteImageFetcher.image(at: url) {
                case let .loaded(dataURL): resolve(dataURL, nil)
                case let .refused(reason): resolve(nil, reason.rawValue)
                }
            }
            return
            #endif
        }

        // The page sends the URL resolved against its base href; containment
        // refused it, and the click is the grant, so it is resolved here
        // without the boundary.
        guard let path = DeferredAssetLoader.localPath(
            for: url, scheme: MarkdownAssetScheme.scheme
        ) else {
            return resolve(nil, "unavailable")
        }

        switch DeferredAssetLoader.outcome(forFileAt: path) {
        case let .loaded(dataURL):
            resolve(dataURL, nil)
        case let .refused(reason):
            resolve(nil, reason.rawValue)
        }
    }

    fileprivate func didReceiveHostMessage(_ body: Any) {
        guard let dict = body as? [String: Any],
              let kind = dict["kind"] as? String else { return }
        switch kind {
        case "height":
            guard let value = dict["value"] as? NSNumber else { return }
            let raw = ceil(CGFloat(truncating: value))
            lastReportedDocumentHeight = raw
            heightDidChange?(raw * webView.pageZoom)
        case "pointerPosition":
            guard let value = dict["value"] as? NSNumber else { return }
            pointerDocumentYDidChange?(CGFloat(truncating: value))
        #if !QUICK_LOOK_EXTENSION
        case "linkHover":
            guard let handler = linkHoverDidChange else { return }
            guard let raw = dict["url"] as? String, let url = URL(string: raw) else {
                handler(nil)
                return
            }
            handler(LinkDestinationLabel.text(for: url, sameDocumentFragment: sameDocumentFragmentID(from: url)))
        #endif
        case "selectedText":
            guard dict["value"] is String || dict["value"] is NSNull else { return }
            hasSelectedText = dict["value"] is String
            selectedTextDidChange?(dict["value"] as? String)
        case "linkContextMenu":
            guard let raw = dict["url"] as? String, let url = URL(string: raw) else { return }
            showLinkContextMenu(url)
        case "scrollPosition":
            guard let value = dict["value"] as? NSNumber else { return }
            lastReportedScrollY = CGFloat(truncating: value)
            // The native bounds observer fires this in the legacy path.
            if webScrollView == nil { scrollDidChange?() }
        case "log":
            // MdPreviewPerf.log() — debug-only; release builds never post.
            // Routed through os.Logger so `log stream --level=debug
            // --predicate 'subsystem == "com.altmansoftwaredesign.belvedere"'` surfaces them.
            guard let message = dict["message"] as? String else { return }
            Logger.perf.debug("\(message, privacy: .public)")
        case "mermaidHover":
            guard let value = dict["value"] as? NSNumber else { return }
            isPointerOverMermaidFigure = value.boolValue
        #if !QUICK_LOOK_EXTENSION
        case "mermaidPopup":
            presentMermaidPopup(dict)
        case "tablePopup":
            guard let markdown = dict["markdown"] as? String else { return }
            TablePreviewWindow.shared.present(markdown: markdown, title: dict["title"] as? String,
                                              assetBaseURL: currentAssetBase,
                                              containmentRoot: currentContainmentRoot,
                                              relativeTo: window)
        #endif
        case "copyCode":
            guard let text = dict["value"] as? String else { return }
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
        case "classifyDeferredFailure":
            guard let token = dict["token"] as? String,
                  let src = dict["src"] as? String else { return }
            classifyDeferredFailure(token: token, src: src)
        case "loadDeferredAsset":
            guard let token = dict["token"] as? String,
                  let src = dict["src"] as? String else { return }
            loadDeferredAsset(token: token, src: src)
        case "scroll":
            guard let value = dict["value"] as? String else { return }
            switch value {
            case "lineUp":
                performScrollAction(.lineUp)
            case "lineDown":
                performScrollAction(.lineDown)
            case "pageUp":
                performScrollAction(.pageUp)
            case "pageDown":
                performScrollAction(.pageDown)
            default:
                break
            }
        default:
            break
        }
    }

    #if !QUICK_LOOK_EXTENSION
    private func presentMermaidPopup(_ payload: [String: Any]) {
        guard let svg = payload["svg"] as? String, !svg.isEmpty else { return }
        let sectionTitle = payload["sectionTitle"] as? String
        MermaidDiagramPopup.shared.present(
            .init(svgHTML: svg, sectionTitle: sectionTitle),
            relativeTo: window
        )
    }
    #endif

    func find(_ query: String,
              backwards: Bool = false,
              mode: SearchMode = .contains,
              completion: ((FindResult) -> Void)? = nil) {
        highlightMatches(for: query, backwards: backwards, mode: mode, completion: completion)
    }

    /// Flashes the macOS-style "burst" animation over the current match —
    /// a yellow rounded rect that starts large and shrinks down to the match.
    func flashCurrentMatch() {
        let script = """
        (() => {
            const root = document.querySelector('.markdown-body') || document.body;
            const marks = root.querySelectorAll('mark.md-search-highlight');
            const index = window.__mdPreviewSearchIndex;
            if (!Number.isInteger(index) || index < 0 || index >= marks.length) return;
            // Drop any in-flight burst so fast typing doesn't pile elements
            // on the body waiting to fire animationend.
            document.querySelectorAll('.md-search-burst').forEach(b => b.remove());
            const target = marks[index];
            const rect = target.getBoundingClientRect();
            const scrollX = window.scrollX || document.documentElement.scrollLeft || 0;
            const scrollY = window.scrollY || document.documentElement.scrollTop || 0;
            const padX = 6;
            const padY = 4;
            const burst = document.createElement('span');
            burst.className = 'md-search-burst';
            burst.style.left = (rect.left + scrollX - padX) + 'px';
            burst.style.top = (rect.top + scrollY - padY) + 'px';
            burst.style.width = (rect.width + padX * 2) + 'px';
            burst.style.height = (rect.height + padY * 2) + 'px';
            document.body.appendChild(burst);
            burst.addEventListener('animationend', () => burst.remove(), { once: true });
        })();
        """
        webView.evaluateJavaScript(script) { _, _ in }
    }

    // Discrete zoom stops, mirroring Safari's ⌘+/⌘− cadence. Not private:
    // the toolbar popover draws one dot per stop to show where the current
    // text size sits on the scale.
    static let zoomSteps: [CGFloat] = [
        0.5, 0.6, 0.7, 0.8, 0.9, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0
    ]

    /// Which stop `zoom` sits at, for the popover's scale. Values between
    /// stops (a trackpad pinch can leave one) round to the nearest.
    static func zoomStepIndex(for zoom: CGFloat) -> Int {
        zoomSteps.indices.min { abs(zoomSteps[$0] - zoom) < abs(zoomSteps[$1] - zoom) } ?? 0
    }

    var pageZoom: CGFloat { webView.pageZoom }

    func zoomIn() { setPageZoom(nextZoomStep(from: webView.pageZoom, increasing: true)) }
    func zoomOut() { setPageZoom(nextZoomStep(from: webView.pageZoom, increasing: false)) }
    func resetZoom() { setPageZoom(1.0) }

    fileprivate func beginMagnificationZoom() {
        magnificationStartZoom = webView.pageZoom
        accumulatedMagnification = 0
        didMagnifyDuringCurrentGesture = false
    }

    fileprivate var shouldForwardMagnificationToContent: Bool {
        isPointerOverMermaidFigure && magnificationStartZoom == nil
    }

    fileprivate func magnifyPreview(by delta: CGFloat) {
        guard delta.isFinite else { return }
        if magnificationStartZoom == nil {
            beginMagnificationZoom()
        }

        didMagnifyDuringCurrentGesture = true
        accumulatedMagnification += delta
        let scale = max(0.1, 1 + accumulatedMagnification)
        setPageZoom((magnificationStartZoom ?? webView.pageZoom) * scale, persist: false)
    }

    fileprivate func endMagnificationZoom() {
        guard magnificationStartZoom != nil else { return }
        let shouldPersistZoom = didMagnifyDuringCurrentGesture
        magnificationStartZoom = nil
        accumulatedMagnification = 0
        didMagnifyDuringCurrentGesture = false
        if shouldPersistZoom {
            persistPageZoom(webView.pageZoom)
        }
    }

    func enablePersistentZoom(defaultsKey: String) {
        zoomDefaultsKey = defaultsKey
        guard let stored = UserDefaults.standard.object(forKey: defaultsKey) as? NSNumber else { return }
        setPageZoom(CGFloat(truncating: stored), persist: false, notifyHeight: false)
    }

    /// Re-reads the stored zoom after Settings changes it. Unlike
    /// `enablePersistentZoom` this applies the absent-key case too, so picking
    /// the default size — which clears the key — still resets an already-zoomed
    /// window instead of leaving it where it was.
    func applyPersistedZoom() {
        guard let zoomDefaultsKey else { return }
        let stored = UserDefaults.standard.object(forKey: zoomDefaultsKey) as? NSNumber
        setPageZoom(stored.map { CGFloat(truncating: $0) } ?? 1.0, persist: false)
    }

    private func nextZoomStep(from current: CGFloat, increasing: Bool) -> CGFloat {
        let steps = Self.zoomSteps
        if increasing {
            return steps.first(where: { $0 > current + 0.001 }) ?? steps.last!
        } else {
            return steps.last(where: { $0 < current - 0.001 }) ?? steps.first!
        }
    }

    private func setPageZoom(_ value: CGFloat,
                             persist: Bool = true,
                             notifyHeight: Bool = true) {
        let clamped = clampedZoom(value)
        guard abs(webView.pageZoom - clamped) > 0.001 else { return }
        webView.pageZoom = clamped
        updateChromeZoom()
        zoomDidChange?(clamped)
        if persist {
            persistPageZoom(clamped)
        }
        if notifyHeight {
            heightDidChange?(lastReportedDocumentHeight * clamped)
        }
    }

    /// Runs `body` once the page's next paint is on screen. Native changes
    /// that must land together with a web-process relayout (such as a
    /// pageZoom change) wait for this; applied immediately, they show up a
    /// frame before the page catches up. A page-side requestAnimationFrame
    /// round trip still landed a frame early or late, so this uses WebKit's
    /// private presentation-update hook and runs `body` at once without it.
    func afterNextPagePaint(_ body: @escaping () -> Void) {
        let selector = NSSelectorFromString("_doAfterNextPresentationUpdate:")
        guard webView.responds(to: selector) else { body(); return }
        typealias Method = @convention(c) (AnyObject, Selector, @escaping @convention(block) () -> Void) -> Void
        let method = unsafeBitCast(webView.method(for: selector), to: Method.self)
        method(webView, selector, body)
    }

    /// The page zoom the top padding divides by, so the chrome clearance
    /// stays the same size at every zoom. Rendered into each page: set only
    /// after load, the first frame of a zoomed page drew the padding at the
    /// zoomed size and the text jumped when the value arrived.
    private var chromeZoom: CGFloat {
        max(webView.pageZoom, 0.001)
    }

    private func updateChromeZoom() {
        webView.evaluateJavaScript("document.documentElement.style.setProperty('--mdp-chrome-zoom', '\(chromeZoom)')", completionHandler: nil)
    }

    private func clampedZoom(_ value: CGFloat) -> CGFloat {
        guard value.isFinite else { return 1.0 }
        return max(Self.zoomSteps.first!, min(Self.zoomSteps.last!, value))
    }

    private func persistPageZoom(_ value: CGFloat) {
        guard let zoomDefaultsKey else { return }
        if abs(value - 1.0) <= 0.001 {
            UserDefaults.standard.removeObject(forKey: zoomDefaultsKey)
        } else {
            UserDefaults.standard.set(Double(value), forKey: zoomDefaultsKey)
        }
    }

    /// Top offsets in CSS pixels for every `md-heading-N`, in document
    /// order. Index matches `TOCNode.headingID`.
    func collectHeadingOffsets(completion: @escaping ([CGFloat]) -> Void) {
        webView.evaluateJavaScript(Self.headingOffsetsScript) { result, _ in
            guard let raw = result as? [NSNumber] else {
                completion([])
                return
            }
            completion(raw.map { CGFloat(truncating: $0) })
        }
    }

    /// Maps a document-space Y coordinate to a fractional source line using
    /// the rendered source anchors on either side.
    func sourceAnchor(atDocumentY documentY: CGFloat,
                      completion: @escaping (SourceScrollAnchor?) -> Void) {
        let script = """
        (() => {
            const y = \(documentY);
            \(Self.sourceLayoutCollectorScript)
            const layout = collectSourceLayout();
            if (!layout.length) return null;

            // Prefer the smallest rendered block containing the viewport
            // anchor. This selects a list item or paragraph over its parent
            // list/container when source ranges are nested.
            // Above the first block — inside the page padding — no block
            // contains the anchor; report the first block plus the pixel gap
            // so the restore lands at the true viewport, not the block top.
            // collectSourceLayout() returns blocks sorted by top already.
            const topmost = layout[0];
            if (y < topmost.top) {
                return { position: topmost.start, gap: topmost.top - y };
            }

            const containing = layout
                .filter(block => block.top <= y + 0.5 && block.bottom >= y - 0.5)
                .sort((a, b) => a.height - b.height || b.start - a.start)[0];
            if (containing) {
                const progress = Math.min(Math.max(
                    (y - containing.top) / containing.height, 0), 1);
                return {
                    position: containing.start
                        + progress * (containing.effectiveEnd - containing.start),
                    gap: 0
                };
            }

            let previous = layout[0];
            let next = null;
            for (const block of layout) {
                if (block.top <= y + 0.5) previous = block;
                else { next = block; break; }
            }
            if (!next || next.top <= previous.top) {
                return { position: previous.effectiveEnd };
            }
            const progress = Math.min(Math.max(
                (y - previous.top) / (next.top - previous.top), 0), 1);
            return {
                position: previous.start + progress * (next.start - previous.start)
            };
        })();
        """
        webView.evaluateJavaScript(script) { result, _ in
            completion(SourceScrollAnchor(scriptResult: result))
        }
    }

    func sourceOffset(forPosition sourcePosition: CGFloat, completion: @escaping (CGFloat?) -> Void) {
        let script = """
        (() => {
            const requested = \(Double(sourcePosition));
            \(Self.sourceLayoutCollectorScript)
            const layout = collectSourceLayout();
            if (!layout.length) return null;

            const containing = layout
                .filter(block => block.start <= requested
                    && block.effectiveEnd > requested)
                .sort((a, b) =>
                    (a.effectiveEnd - a.start) - (b.effectiveEnd - b.start)
                    || a.height - b.height)[0];
            if (containing) {
                const sourceSpan = containing.effectiveEnd - containing.start;
                const progress = sourceSpan > 0
                    ? Math.min(Math.max((requested - containing.start) / sourceSpan, 0), 1)
                    : 0;
                return containing.top + progress * containing.height;
            }

            const bySource = [...layout].sort((a, b) => a.start - b.start || a.top - b.top);
            let previous = bySource[0];
            let next = null;
            for (const block of bySource) {
                if (block.start <= requested) previous = block;
                else { next = block; break; }
            }
            if (!next || next.start <= previous.start) return previous.bottom;
            const progress = Math.min(Math.max(
                (requested - previous.start) / (next.start - previous.start), 0), 1);
            return previous.top + progress * (next.top - previous.top);
        })();
        """
        webView.evaluateJavaScript(script) { result, _ in
            guard let number = result as? NSNumber else {
                completion(nil)
                return
            }
            completion(CGFloat(truncating: number))
        }
    }

    /// JavaScript declaration shared by both directions of scroll mapping.
    /// It measures content boxes rather than CSS margin boxes and keeps full
    /// source ranges so multiline blocks can be mapped proportionally.
    private static let sourceLayoutCollectorScript = """
    const collectSourceLayout = () => {
        const scrollY = window.scrollY || document.documentElement.scrollTop || 0;
        const blocks = [];
        for (const element of document.querySelectorAll('[data-source-start]')) {
            const start = Number(element.dataset.sourceStart);
            const end = Number(element.dataset.sourceEnd);
            if (!Number.isFinite(start) || !Number.isFinite(end)) continue;
            const rect = element.getBoundingClientRect();
            if (rect.width <= 0 || rect.height <= 0) continue;
            const style = getComputedStyle(element);
            const paddingTop = parseFloat(style.paddingTop) || 0;
            const paddingBottom = parseFloat(style.paddingBottom) || 0;
            const top = rect.top + scrollY + paddingTop;
            const height = Math.max(rect.height - paddingTop - paddingBottom, 1);
            blocks.push({
                start,
                end,
                effectiveEnd: end + 1,
                top,
                bottom: top + height,
                height
            });
        }
        return blocks.sort((a, b) => a.top - b.top || a.start - b.start);
    };
    """

    private static let headingOffsetsScript = """
    (() => {
        const els = document.querySelectorAll('[id^="md-heading-"]');
        const scroll = window.scrollY || document.documentElement.scrollTop || 0;
        return Array.from(els).map(el => el.getBoundingClientRect().top + scroll);
    })();
    """

    func headingOffset(index: Int, completion: @escaping (CGFloat?) -> Void) {
        let script = """
        (() => {
            const el = document.getElementById('md-heading-\(index)');
            if (!el) return null;
            const rect = el.getBoundingClientRect();
            return rect.top + (window.scrollY || document.documentElement.scrollTop || 0);
        })();
        """
        webView.evaluateJavaScript(script) { result, _ in
            if let number = result as? NSNumber {
                completion(self.scaledDocumentOffset(CGFloat(truncating: number)))
            } else {
                completion(nil)
            }
        }
    }

    /// Document-Y offset for a link fragment, found by
    /// `MarkdownHTML.fragmentTargetScript(id:)`.
    func elementOffset(id: String, completion: @escaping (CGFloat?) -> Void) {
        let script = """
        (() => {
            const el = \(MarkdownHTML.fragmentTargetScript(id: id));
            if (!el) return null;
            const rect = el.getBoundingClientRect();
            return rect.top + (window.scrollY || document.documentElement.scrollTop || 0);
        })();
        """
        webView.evaluateJavaScript(script) { result, _ in
            if let number = result as? NSNumber {
                completion(self.scaledDocumentOffset(CGFloat(truncating: number)))
            } else {
                completion(nil)
            }
        }
    }

    private func highlightMatches(for query: String,
                                  backwards: Bool,
                                  mode: SearchMode,
                                  completion: ((FindResult) -> Void)?) {
        let beginsWith = mode == .beginsWith
        let script = """
        (() => {
            const root = document.querySelector('.markdown-body') || document.body;
            const previousQuery = window.__mdPreviewSearchQuery || '';
            const previousBeginsWith = window.__mdPreviewSearchBeginsWith === true;
            const beginsWith = \(beginsWith ? "true" : "false");
            const sameQuery = previousQuery === \(javaScriptStringLiteral(query))
                && previousBeginsWith === beginsWith;

            // Tear down prior highlights, but only normalize() the parents we
            // actually touched — root.normalize() is O(N) over the entire
            // document subtree, which is the dominant stall on big docs.
            const priorMarks = root.querySelectorAll('mark.md-search-highlight');
            if (priorMarks.length > 0) {
                const dirty = new Set();
                priorMarks.forEach((mark) => {
                    const parent = mark.parentNode;
                    if (parent) dirty.add(parent);
                    mark.replaceWith(document.createTextNode(mark.textContent));
                });
                dirty.forEach((parent) => parent.normalize());
            }

            const query = \(javaScriptStringLiteral(query));
            window.__mdPreviewSearchQuery = query;
            window.__mdPreviewSearchBeginsWith = beginsWith;
            if (!query) {
                window.__mdPreviewSearchIndex = -1;
                return { top: null, bottom: null, index: 0, total: 0 };
            }
            const isWordChar = (ch) => /[A-Za-z0-9_]/.test(ch);

            const needle = query.toLocaleLowerCase();
            // checkVisibility() forces layout, and KaTeX/Mermaid pages have
            // many text nodes per parent — cache by parent so we hit it once.
            const visibilityCache = new WeakMap();
            const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {
                acceptNode(node) {
                    const parent = node.parentElement;
                    if (!parent || parent.closest('script, style, textarea, mark.md-search-highlight')) {
                        return NodeFilter.FILTER_REJECT;
                    }
                    // KaTeX/Mermaid stash hidden MathML / source mirrors with
                    // getBoundingClientRect.top===0 — scrolling to those would
                    // jump the doc to the top with nothing visible.
                    let visible = visibilityCache.get(parent);
                    if (visible === undefined) {
                        visible = typeof parent.checkVisibility !== 'function'
                            || parent.checkVisibility();
                        visibilityCache.set(parent, visible);
                    }
                    if (!visible) return NodeFilter.FILTER_REJECT;
                    // Don't double-lowercase here; the inner loop already does
                    // one .toLocaleLowerCase() per node and an .indexOf, which
                    // short-circuits cheaply on non-matching text.
                    return NodeFilter.FILTER_ACCEPT;
                }
            });

            const nodes = [];
            while (walker.nextNode()) { nodes.push(walker.currentNode); }

            const marks = [];
            for (const node of nodes) {
                const text = node.nodeValue;
                const lower = text.toLocaleLowerCase();
                const fragment = document.createDocumentFragment();
                let offset = 0;
                let searchFrom = 0;
                let matchIndex = lower.indexOf(needle, searchFrom);
                let nodeHasMatch = false;

                while (matchIndex !== -1) {
                    const prevChar = matchIndex === 0 ? '' : text[matchIndex - 1];
                    const isBoundary = matchIndex === 0 || !isWordChar(prevChar);

                    if (!beginsWith || isBoundary) {
                        fragment.append(document.createTextNode(text.slice(offset, matchIndex)));

                        const mark = document.createElement('mark');
                        mark.className = 'md-search-highlight';
                        mark.textContent = text.slice(matchIndex, matchIndex + query.length);
                        fragment.append(mark);
                        marks.push(mark);

                        offset = matchIndex + query.length;
                        searchFrom = offset;
                        nodeHasMatch = true;
                    } else {
                        // Skip this match, but keep scanning the same text node.
                        searchFrom = matchIndex + 1;
                    }
                    matchIndex = lower.indexOf(needle, searchFrom);
                }

                if (nodeHasMatch) {
                    fragment.append(document.createTextNode(text.slice(offset)));
                    node.replaceWith(fragment);
                }
            }

            if (marks.length === 0) {
                window.__mdPreviewSearchIndex = -1;
                return { top: null, bottom: null, index: 0, total: 0 };
            }

            const previousIndex = Number.isInteger(window.__mdPreviewSearchIndex)
                ? window.__mdPreviewSearchIndex
                : -1;
            const backwards = \(backwards ? "true" : "false");
            let index;

            if (!sameQuery || previousIndex < 0) {
                index = backwards ? marks.length - 1 : 0;
            } else if (backwards) {
                index = (previousIndex - 1 + marks.length) % marks.length;
            } else {
                index = (previousIndex + 1) % marks.length;
            }

            window.__mdPreviewSearchIndex = index;
            const current = marks[index];
            current.classList.add('md-search-highlight-current');

            // Return document-space bounds so the native host can decide
            // whether the match is already visible before scrolling to it.
            const rect = current.getBoundingClientRect();
            const scrollY = window.scrollY || document.documentElement.scrollTop || 0;
            return {
                top: rect.top + scrollY,
                bottom: rect.bottom + scrollY,
                index: index + 1,
                total: marks.length
            };
        })();
        """
        webView.evaluateJavaScript(script) { result, _ in
            guard let completion else { return }
            let dict = result as? [String: Any]
            let top = (dict?["top"] as? NSNumber).map { self.scaledDocumentOffset(CGFloat(truncating: $0)) }
            let bottom = (dict?["bottom"] as? NSNumber).map { self.scaledDocumentOffset(CGFloat(truncating: $0)) }
            let index = (dict?["index"] as? NSNumber)?.intValue ?? 0
            let total = (dict?["total"] as? NSNumber)?.intValue ?? 0
            completion(FindResult(top: top, bottom: bottom, index: index, total: total))
        }
    }

    private func scaledDocumentOffset(_ cssOffset: CGFloat) -> CGFloat {
        cssOffset * webView.pageZoom
    }

    private func javaScriptStringLiteral(_ string: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [string]),
              let json = String(data: data, encoding: .utf8),
              json.count >= 2 else { return "\"\"" }
        return String(json.dropFirst().dropLast())
    }

    enum ScrollAction {
        case lineUp, lineDown, pageUp, pageDown, top, bottom, previousHeading, nextHeading
    }

    struct ScrollMetrics {
        let position: CGFloat
        let viewportHeight: CGFloat
        let documentHeight: CGFloat
    }

    /// Whether the native scroll geometry has caught up with the height the
    /// page last reported — WebKit resizes its document view a beat after a
    /// content swap, and scrolling before then clamps against the stale
    /// height. Always true on the JS path, which clamps in the web process.
    var isScrollGeometrySynced: Bool {
        guard let scrollView = webScrollView,
              let documentView = scrollView.documentView else {
            return webScrollView == nil
        }
        let expected = lastReportedDocumentHeight * webView.pageZoom
        return abs(documentView.bounds.height - expected) < 2
    }

    var scrollMetrics: ScrollMetrics {
        guard let scrollView = webScrollView else {
            return ScrollMetrics(
                position: lastReportedScrollY * webView.pageZoom,
                viewportHeight: bounds.height,
                documentHeight: max(lastReportedDocumentHeight * webView.pageZoom, bounds.height)
            )
        }
        let clipView = scrollView.contentView
        return ScrollMetrics(
            position: clipView.bounds.origin.y,
            viewportHeight: clipView.bounds.height,
            documentHeight: scrollView.documentView?.bounds.height ?? clipView.bounds.height
        )
    }

    /// Returns true when the action was handled (false while WebKit's internal
    /// scroll view is not available, so the keyDown forwarder falls back to
    /// the standard implementation).
    @discardableResult
    func performScrollAction(_ action: ScrollAction) -> Bool {
        // Heading navigation doesn't need the native scroll view, and
        // nothing downstream handles it — don't fall through.
        if action == .previousHeading {
            scrollToAdjacentHeading(forward: false)
            return true
        }
        if action == .nextHeading {
            scrollToAdjacentHeading(forward: true)
            return true
        }

        guard let scrollView = webScrollView else {
            return performScrollActionViaPage(action)
        }
        let clipView = scrollView.contentView
        let documentHeight = scrollView.documentView?.bounds.height ?? clipView.bounds.height
        let topInset = clipView.contentInsets.top
        let bottomInset = clipView.contentInsets.bottom
        let minY = -topInset
        let maxY = max(documentHeight - clipView.bounds.height + bottomInset, minY)
        let pageDelta = max(clipView.bounds.height * 0.9, 40)
        let lineDelta: CGFloat = 40

        let target: CGFloat
        let duration: TimeInterval
        switch action {
        case .lineUp:
            target = max(minY, min(clipView.bounds.origin.y - lineDelta, maxY))
            duration = 0.08
        case .lineDown:
            target = max(minY, min(clipView.bounds.origin.y + lineDelta, maxY))
            duration = 0.08
        case .pageUp:
            target = max(minY, min(clipView.bounds.origin.y - pageDelta, maxY))
            duration = 0.08
        case .pageDown:
            target = max(minY, min(clipView.bounds.origin.y + pageDelta, maxY))
            duration = 0.08
        case .top:
            target = minY
            duration = 0.2
        case .bottom:
            target = maxY
            duration = 0.2
        case .previousHeading, .nextHeading:
            return true
        }
        animateScroll(to: target, in: scrollView, duration: duration)
        return true
    }

    /// Line/page/top/bottom scrolling for the JS path, mirroring the native
    /// deltas above.
    private func performScrollActionViaPage(_ action: ScrollAction) -> Bool {
        let metrics = scrollMetrics
        let maxY = max(metrics.documentHeight - metrics.viewportHeight, 0)
        let pageDelta = max(metrics.viewportHeight * 0.9, 40)
        let lineDelta: CGFloat = 40

        let target: CGFloat
        let duration: TimeInterval
        switch action {
        case .lineUp:
            target = metrics.position - lineDelta
            duration = 0.08
        case .lineDown:
            target = metrics.position + lineDelta
            duration = 0.08
        case .pageUp:
            target = metrics.position - pageDelta
            duration = 0.08
        case .pageDown:
            target = metrics.position + pageDelta
            duration = 0.08
        case .top:
            target = 0
            duration = 0.2
        case .bottom:
            target = maxY
            duration = 0.2
        case .previousHeading, .nextHeading:
            return true
        }
        scrollDocument(to: max(0, min(target, maxY)), topMargin: 0, duration: duration)
        return true
    }

    func scrollDocument(to y: CGFloat,
                        topMargin: CGFloat = 12,
                        duration: TimeInterval = 0.25) {
        guard let scrollView = webScrollView else {
            let zoom = max(webView.pageZoom, 0.001)
            let cssTop = max((y - topMargin) / zoom, 0)
            let behavior = duration <= 0 ? "instant" : "smooth"
            webView.evaluateJavaScript(
                "window.scrollTo({ top: \(cssTop), behavior: '\(behavior)' });"
            ) { _, _ in }
            return
        }
        let clipView = scrollView.contentView
        let documentHeight = scrollView.documentView?.bounds.height ?? clipView.bounds.height
        let minY = -clipView.contentInsets.top
        let maxY = max(documentHeight - clipView.bounds.height + clipView.contentInsets.bottom, minY)
        let target = max(minY, min(y - clipView.contentInsets.top - topMargin, maxY))
        animateScroll(to: target, in: scrollView, duration: duration)
    }

    private func animateScroll(to y: CGFloat,
                               in scrollView: NSScrollView,
                               duration: TimeInterval) {
        let clipView = scrollView.contentView
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.allowsImplicitAnimation = true
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            clipView.animator().setBoundsOrigin(NSPoint(x: clipView.bounds.origin.x, y: y))
        }
        scrollView.reflectScrolledClipView(clipView)
        scrollView.flashScrollers()
    }

    private func scrollToAdjacentHeading(forward: Bool) {
        let viewportTop = scrollMetrics.position

        webView.evaluateJavaScript(Self.headingOffsetsScript) { [weak self] result, _ in
            guard let self,
                  let raw = result as? [NSNumber] else { return }
            let offsets = raw.map { CGFloat(truncating: $0) }.sorted()
            // Headings we navigate to land at viewportTop + topMargin (12 pt).
            // Forward needs a buffer that clears that parked heading; backward
            // needs to look strictly above the viewport top.
            let zoom = self.webView.pageZoom
            let cssViewportTop = viewportTop / zoom
            let pick: CGFloat? = forward
                ? offsets.first(where: { $0 > cssViewportTop + 16 })
                : offsets.last(where: { $0 < cssViewportTop - 1 })
            guard let headingY = pick else { return }
            self.scrollDocument(to: headingY * zoom, topMargin: 12, duration: 0.2)
        }
    }

    override func scrollLineUp(_ sender: Any?)            { performScrollAction(.lineUp) }
    override func scrollLineDown(_ sender: Any?)          { performScrollAction(.lineDown) }
    override func scrollPageUp(_ sender: Any?)            { performScrollAction(.pageUp) }
    override func scrollPageDown(_ sender: Any?)          { performScrollAction(.pageDown) }
    override func pageUp(_ sender: Any?)                  { performScrollAction(.pageUp) }
    override func pageDown(_ sender: Any?)                { performScrollAction(.pageDown) }
    override func scrollToBeginningOfDocument(_ sender: Any?) { performScrollAction(.top) }
    override func scrollToEndOfDocument(_ sender: Any?)   { performScrollAction(.bottom) }
    override func moveToBeginningOfDocument(_ sender: Any?) { performScrollAction(.top) }
    override func moveToEndOfDocument(_ sender: Any?)     { performScrollAction(.bottom) }
    @objc func mdScrollPreviousHeading(_ sender: Any?) { performScrollAction(.previousHeading) }
    @objc func mdScrollNextHeading(_ sender: Any?)     { performScrollAction(.nextHeading) }

    /// With compositor scrolling an internal WebKit view is first responder:
    /// `keyDown` on the WKWebView subclass never fires, and WebKit claims
    /// ⌥arrows in the key-equivalent pass before the main menu sees them.
    /// Claim heading navigation above WebKit, only while the preview owns
    /// focus so text fields keep their option-arrow editing behavior.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let responder = window?.firstResponder as? NSView,
           responder.isDescendant(of: self),
           let action = Self.headingScrollAction(for: event) {
            performScrollAction(action)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    private static func headingScrollAction(for event: NSEvent) -> ScrollAction? {
        guard event.type == .keyDown,
              event.modifierFlags.contains(.option),
              !event.modifierFlags.contains(.command),
              !event.modifierFlags.contains(.control),
              !event.modifierFlags.contains(.shift),
              let scalar = event.charactersIgnoringModifiers?.unicodeScalars.first
        else { return nil }
        switch Int(scalar.value) {
        case NSUpArrowFunctionKey: return .previousHeading
        case NSDownArrowFunctionKey: return .nextHeading
        default: return nil
        }
    }

    /// Legacy path, slated for removal. Older WKWebView configurations
    /// happen to embed an NSScrollView in the private subview tree; finding
    /// and driving it was never API — an implementation detail this code
    /// borrowed. Modern WebKit composites macOS web content in the UI
    /// process (remote layer tree): the WKWebView hosts only a WKFlippedView
    /// layer-hosting view and no NSScrollView exists — see
    /// Source/WebKit/UIProcess/mac/WebViewImpl.mm
    /// (ENABLE(REMOTE_LAYER_TREE_ON_MAC_BY_DEFAULT)) in
    /// https://github.com/WebKit/WebKit. Observed here: builds with the
    /// macOS 26 SDK get the new architecture, so `webScrollView` stays nil
    /// and every branch guarded on it falls back to the supported route —
    /// WKWebView exposes no scroll API on macOS (`scrollView` is available
    /// on iOS/iPadOS/Catalyst/visionOS only,
    /// https://developer.apple.com/documentation/webkit/wkwebview/scrollview),
    /// so scrolling goes through `evaluateJavaScript` + `Window.scrollTo`
    /// (https://developer.mozilla.org/docs/Web/API/Window/scrollTo) with the
    /// page reporting scroll/height back via `WKScriptMessageHandler`
    /// (https://developer.apple.com/documentation/webkit/wkscriptmessagehandler).
    /// Once releases are built exclusively with the new SDK, `webScrollView`
    /// and these branches can be deleted.
    private func configureWebKitScrollView() {
        guard let scrollView = webView.descendantViews.first(where: { $0 is NSScrollView })
                as? NSScrollView else { return }

        if webScrollView !== scrollView {
            if let scrollBoundsObserver {
                NotificationCenter.default.removeObserver(scrollBoundsObserver)
            }
            scrollBoundsObserver = nil
            webScrollView = scrollView
        }

        let zeroInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.verticalScrollElasticity = .none
        scrollView.horizontalScrollElasticity = .none
        scrollView.contentInsets = zeroInsets
        scrollView.scrollerInsets = zeroInsets
        scrollView.verticalScroller?.isHidden = false
        scrollView.verticalScroller?.alphaValue = 1
        scrollView.horizontalScroller?.isHidden = true
        scrollView.horizontalScroller?.alphaValue = 0

        let clipView = scrollView.contentView
        clipView.automaticallyAdjustsContentInsets = false
        clipView.contentInsets = zeroInsets

        guard scrollBoundsObserver == nil else { return }
        clipView.postsBoundsChangedNotifications = true
        scrollBoundsObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: clipView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scrollDidChange?() }
        }
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url {
            activateLink(url)
            decisionHandler(.cancel)
            return
        }
        let allowed = WebViewNavigationPolicy.allows(
            url: navigationAction.request.url,
            isMainFrame: navigationAction.targetFrame?.isMainFrame ?? true
        )
        decisionHandler(allowed ? .allow : .cancel)
    }

    /// A clicked link is not an asset load: the reader asked for it, so it is
    /// not bounded by `MarkdownAccessPolicy` the way automatic loads are — the
    /// click is the decision, and (for a Markdown target) the destination
    /// gets its own boundary applied fresh, for its own assets. Proposed
    /// upstream this way as part of pluk-inc/markdown-preview#337.
    ///
    /// Layered on top, and not proposed upstream: a local link is handed to
    /// `NSWorkspace.open` only when `LinkTargetPolicy` says its target, with
    /// symlinks resolved, is something the system only displays; anything
    /// else is shown in Finder, in or out of any boundary. An absolute `file:`
    /// link gets the same resolution and the same check;
    /// `ALLOWED_URI_REGEXP` already strips `file:` from sanitized document
    /// HTML, so this is defence in depth for a path that is not reachable
    /// through rendered content today, not a live containment concern.
    private func activateLink(_ url: URL) {
        if let fragment = sameDocumentFragmentID(from: url) {
            fragmentLinkActivated?(fragment)
            return
        }
        let resolved: URL?
        switch url.scheme?.lowercased() {
        case MarkdownAssetScheme.scheme:
            // `/__vendor/` is a reserved namespace served from the app bundle
            // by the scheme handler — never a filesystem path, so clicks on
            // authored vendor links stay inert.
            guard !url.path.hasPrefix(MarkdownAssetScheme.vendorPathPrefix) else { return }
            resolved = MarkdownAssetResolution.candidateFileURL(for: url)
        case "file":
            guard url.host?.isEmpty ?? true, url.path.count > 1 else { return }
            resolved = url.standardizedFileURL
        default:
            NSWorkspace.shared.open(url)
            return
        }
        guard let resolved else { return }
        if Self.isMarkdownDocumentFile(resolved) {
            // The resolver works on the path alone and drops `#section`.
            localMarkdownLinkActivated?(Self.reattachingFragment(of: url, to: resolved))
        } else {
            switch LinkTargetPolicy.disposition(for: resolved) {
            case let .open(target): NSWorkspace.shared.open(target)
            case let .reveal(target): confirmRevealing(target)
            case .missing: NSSound.beep()
            }
        }
    }

    private func showLinkContextMenu(_ source: URL) {
        let target: URL
        if source.scheme == MarkdownAssetScheme.scheme {
            guard !source.path.hasPrefix(MarkdownAssetScheme.vendorPathPrefix),
                  let file = MarkdownAssetResolution.candidateFileURL(for: source) else { return }
            target = Self.reattachingFragment(of: source, to: file)
        } else {
            guard ["https", "http", "mailto", "file"].contains(source.scheme?.lowercased() ?? "") else { return }
            target = source
        }
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, url: URL) {
            let item = NSMenuItem(title: NSLocalizedString(title, comment: "Link context menu"),
                                  action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = url
            menu.addItem(item)
        }
        add("Open Link", #selector(openContextLink(_:)), url: source)
        #if !QUICK_LOOK_EXTENSION
        if target.isFileURL && Self.isMarkdownDocument(target) && sameDocumentFragmentID(from: source) == nil {
            add("Open Link in New Window", #selector(openContextLinkInNewWindow(_:)), url: target)
        }
        #endif
        add("Copy Link", #selector(copyContextLink(_:)), url: target)
        guard let window else { return }
        menu.popUp(positioning: nil, at: convert(window.mouseLocationOutsideOfEventStream, from: nil), in: self)
    }

    @objc private func openContextLink(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        activateLink(url)
    }

    #if !QUICK_LOOK_EXTENSION
    @objc private func openContextLinkInNewWindow(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        (window?.windowController as? DocumentWindowController)?.openInNewWindow(url)
    }
    #endif

    @objc private func copyContextLink(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
    }

    /// A file named by document content that the system might run, install or
    /// hand to another app is shown, never opened.
    private func confirmRevealing(_ target: URL) {
        #if !QUICK_LOOK_EXTENSION
        guard let window else { return }
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = String(
            format: NSLocalizedString("“%@” is shown in Finder, not opened.",
                                      comment: "Revealed link alert title"),
            target.lastPathComponent
        )
        alert.informativeText = NSLocalizedString(
            "A link in a document opens only images, audio, video, PDFs, plain text and folders, and only when the file has not chosen an app of its own. Anything else, including programs, installers and files that start one, is shown in Finder so you can choose what to do with it.",
            comment: "Revealed link alert message"
        )
        alert.addButton(withTitle: NSLocalizedString("Show in Finder", comment: "Revealed link alert button"))
        alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "Revealed link alert button"))
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            NSWorkspace.shared.activateFileViewerSelecting([target])
        }
        #endif
    }

    private static func isMarkdownDocument(_ url: URL) -> Bool {
        ["md", "markdown", "mdown", "mkdn", "mkd", "mdx"].contains(url.pathExtension.lowercased())
    }

    /// A Markdown *file*, not merely something named like one.
    ///
    /// The extension test above is satisfied by a **directory** called
    /// `notes.md`, and opening a directory as a document mounts it as the
    /// window's folder root — which is the one thing that widens what a
    /// document may read. Document content chooses link targets, so it must
    /// not be able to choose that (`DocumentWindowController.onOpenMarkdownLink`
    /// carries the same guard, closer to where the folder root is actually
    /// set — this one covers the decision made here, in `activateLink`, one
    /// step earlier). A path that does not exist stays eligible: following
    /// it fails the way a missing file always has.
    private static func isMarkdownDocumentFile(_ url: URL) -> Bool {
        guard isMarkdownDocument(url) else { return false }
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
        return !(exists && isDirectory.boolValue)
    }

    private static func reattachingFragment(of source: URL, to target: URL) -> URL {
        guard let fragment = source.fragment, !fragment.isEmpty,
              var components = URLComponents(url: target, resolvingAgainstBaseURL: false)
        else { return target }
        components.fragment = fragment
        return components.url ?? target
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // The page is gone, so the next display() must load it again rather
        // than call into it. Load it now so the preview is not left blank,
        // but at most once every few seconds, in case the document itself
        // makes the process stop; a stop inside that window reloads when it
        // ends. A new display() cancels the pending reload.
        discardLoadedPage()
        let interval: TimeInterval = 5
        let wait = lastContentProcessReload.map { interval - Date().timeIntervalSince($0) } ?? 0
        guard wait > 0 else {
            lastContentProcessReload = Date()
            reloadPreview()
            return
        }
        guard pendingContentProcessReload == nil else { return }
        let reload = DispatchWorkItem { [weak self] in
            guard let self else { return }
            pendingContentProcessReload = nil
            lastContentProcessReload = Date()
            reloadPreview()
        }
        pendingContentProcessReload = reload
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: reload)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        configureWebKitScrollView()
        isPageReady = true
        // Only a load started by applyDisplay carries a document; the warmup
        // page finishing late leaves the last applied document as it was.
        if let pendingAppliedDocument {
            appliedDocument = pendingAppliedDocument
            self.pendingAppliedDocument = nil
        }
        updateChromeZoom()
        #if !QUICK_LOOK_EXTENSION
        // A render snapshots the theme before its concurrent pass; if the
        // colors changed mid-flight, the navigation just installed stale
        // CSS. Re-assert the current theme on the fresh page.
        applyThemeColors()
        #endif
        contentDidReplace?()
    }

    private func sameDocumentFragmentID(from url: URL) -> String? {
        guard let fragment = url.fragment?.removingPercentEncoding,
              !fragment.isEmpty,
              url.query == nil else { return nil }

        if url.scheme == nil {
            return fragment
        }
        if url.scheme == "about", url.absoluteString.hasPrefix("about:blank#") {
            return fragment
        }
        if url.scheme == MarkdownAssetScheme.scheme,
           (url.host == nil || url.host == "") {
            // A fragment-only href resolves against the page <base>, which
            // names the document folder — so a URL whose path is the folder
            // itself (or the bare root when there is no folder) points back
            // at this document.
            if url.path.isEmpty || url.path == "/" {
                return fragment
            }
            if let folder = currentAssetBase,
               Self.droppingTrailingSlash(url.path)
                == Self.droppingTrailingSlash(folder.standardizedFileURL.path) {
                return fragment
            }
        }
        return nil
    }

    private static func droppingTrailingSlash(_ path: String) -> String {
        path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
}

private extension NSView {
    var descendantViews: [NSView] {
        subviews + subviews.flatMap(\.descendantViews)
    }
}

extension MarkdownWebView: NSMenuItemValidation {
    /// Writes the selection as text without Markdown, plus its HTML for
    /// rich text fields. A normal copy keeps writing the Markdown source.
    /// The Edit menu reaches it through the responder chain from the
    /// reader's web view; the editor is not inside this view, so the item
    /// is off in edit mode.
    @objc func copyAsPlainText(_ sender: Any?) {
        webView.evaluateJavaScript("window.MdPreview?.plainTextForSelection?.() ?? null") { result, _ in
            guard let copy = result as? [String: Any],
                  let text = copy["text"] as? String, !text.isEmpty else {
                NSSound.beep()
                return
            }
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            if let html = copy["html"] as? String, !html.isEmpty {
                pasteboard.setString(html, forType: .html)
            }
        }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        menuItem.action == #selector(copyAsPlainText(_:)) ? hasSelectedText : true
    }
}

private final class PreviewWKWebView: WKWebView {
    // A file or folder dropped from Finder goes to the app's own drop handling
    // when the window has installed it (`MarkdownWebView.installFileDrop`), so WebKit
    // never sees one to navigate to. Anything else dragged here, and every drop
    // where none is installed (Quick Look), is left to WebKit, whose navigation
    // policy refuses it.
    var fileDropOperation: ((NSDraggingInfo) -> NSDragOperation?)?
    /// nil when the drop is not a file drop.
    var performFileDrop: ((NSDraggingInfo) -> Bool?)?

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        fileDropOperation?(sender) ?? super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        fileDropOperation?(sender) ?? super.draggingUpdated(sender)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let operation = fileDropOperation?(sender) { return operation != [] }
        return super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let handled = performFileDrop?(sender) { return handled }
        return super.performDragOperation(sender)
    }
    // Left clicks in the transparent titlebar strip stay native (window
    // drag) instead of being consumed by WebKit — see ChromeStripClickThrough.
    override func hitTest(_ point: NSPoint) -> NSView? {
        if declinesChromeStripClick(at: point) { return nil }
        return super.hitTest(point)
    }

    override func keyDown(with event: NSEvent) {
        if forwardHeadingKey(event) { return }
        if isStandardScrollKey(event) {
            interpretKeyEvents([event])
            return
        }
        super.keyDown(with: event)
    }

    override func doCommand(by selector: Selector) {
        if performStandardScrollCommand(selector) { return }
        super.doCommand(by: selector)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event)
        menu?.removeWebKitReloadItems()
        return menu
    }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        menu.removeWebKitReloadItems()
        if let owner = superview as? MarkdownWebView {
            let item = NSMenuItem(
                title: NSLocalizedString("Copy as Plain Text", comment: "Copy the selection without Markdown"),
                action: #selector(MarkdownWebView.copyAsPlainText(_:)),
                keyEquivalent: ""
            )
            item.target = owner
            menu.insertAfterWebKitCopy(item)
        }
        super.willOpenMenu(menu, with: event)
    }

    override func reload(_ sender: Any?) {
        (superview as? MarkdownWebView)?.reloadPreview()
    }

    override func beginGesture(with event: NSEvent) {
        guard let owner = superview as? MarkdownWebView else {
            super.beginGesture(with: event)
            return
        }
        if !owner.shouldForwardMagnificationToContent {
            owner.beginMagnificationZoom()
        }
        super.beginGesture(with: event)
    }

    override func magnify(with event: NSEvent) {
        guard let owner = superview as? MarkdownWebView else {
            super.magnify(with: event)
            return
        }
        if owner.shouldForwardMagnificationToContent {
            super.magnify(with: event)
            return
        }
        owner.magnifyPreview(by: event.magnification)
    }

    override func endGesture(with event: NSEvent) {
        (superview as? MarkdownWebView)?.endMagnificationZoom()
        super.endGesture(with: event)
    }

    override func scrollLineUp(_ sender: Any?)            { forwardScrollAction(.lineUp) }
    override func scrollLineDown(_ sender: Any?)          { forwardScrollAction(.lineDown) }
    override func scrollPageUp(_ sender: Any?)            { forwardScrollAction(.pageUp) }
    override func scrollPageDown(_ sender: Any?)          { forwardScrollAction(.pageDown) }
    override func pageUp(_ sender: Any?)                  { forwardScrollAction(.pageUp) }
    override func pageDown(_ sender: Any?)                { forwardScrollAction(.pageDown) }
    override func scrollToBeginningOfDocument(_ sender: Any?) { forwardScrollAction(.top) }
    override func scrollToEndOfDocument(_ sender: Any?)   { forwardScrollAction(.bottom) }
    override func moveToBeginningOfDocument(_ sender: Any?) { forwardScrollAction(.top) }
    override func moveToEndOfDocument(_ sender: Any?)     { forwardScrollAction(.bottom) }

    /// Option-Up/Down is app-specific heading navigation, so it remains outside
    /// AppKit's standard key-binding commands.
    private func forwardHeadingKey(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.option),
              !event.modifierFlags.contains(.command),
              !event.modifierFlags.contains(.control),
              !event.modifierFlags.contains(.shift),
              let scalar = event.charactersIgnoringModifiers?.unicodeScalars.first
        else { return false }

        switch Int(scalar.value) {
        case NSUpArrowFunctionKey:
            return forwardScrollAction(.previousHeading)
        case NSDownArrowFunctionKey:
            return forwardScrollAction(.nextHeading)
        default:
            return false
        }
    }

    private func isStandardScrollKey(_ event: NSEvent) -> Bool {
        guard !event.modifierFlags.contains(.option),
              !event.modifierFlags.contains(.control),
              !event.modifierFlags.contains(.shift),
              let scalar = event.charactersIgnoringModifiers?.unicodeScalars.first
        else { return false }

        switch Int(scalar.value) {
        case NSUpArrowFunctionKey, NSDownArrowFunctionKey,
             NSPageUpFunctionKey, NSPageDownFunctionKey,
             NSHomeFunctionKey, NSEndFunctionKey:
            return true
        default:
            return false
        }
    }

    @discardableResult
    private func performStandardScrollCommand(_ selector: Selector) -> Bool {
        switch selector {
        case #selector(scrollLineUp(_:)):
            return forwardScrollAction(.lineUp)
        case #selector(scrollLineDown(_:)):
            return forwardScrollAction(.lineDown)
        case #selector(scrollPageUp(_:)), #selector(pageUp(_:)):
            return forwardScrollAction(.pageUp)
        case #selector(scrollPageDown(_:)), #selector(pageDown(_:)):
            return forwardScrollAction(.pageDown)
        case #selector(scrollToBeginningOfDocument(_:)),
             #selector(moveToBeginningOfDocument(_:)):
            return forwardScrollAction(.top)
        case #selector(scrollToEndOfDocument(_:)),
             #selector(moveToEndOfDocument(_:)):
            return forwardScrollAction(.bottom)
        default:
            return false
        }
    }

    @discardableResult
    private func forwardScrollAction(_ action: MarkdownWebView.ScrollAction) -> Bool {
        guard let owner = superview as? MarkdownWebView else { return false }
        return owner.performScrollAction(action)
    }

    override func scrollWheel(with event: NSEvent) {
        // WebKit owns both page scrolling and nested horizontal overflow.
        // Keeping the WKWebView viewport-sized lets its tiled backing store
        // stay at the display's native scale for very long documents.
        super.scrollWheel(with: event)
    }
}

private extension NSMenu {
    func removeWebKitReloadItems() {
        for item in items {
            item.submenu?.removeWebKitReloadItems()
        }
        items.removeAll { $0.action == #selector(WKWebView.reload(_:)) }
    }

    /// WebKit's Copy is in the menu only when text is selected, so an item
    /// placed after it shows only then.
    func insertAfterWebKitCopy(_ item: NSMenuItem) {
        guard let index = items.firstIndex(where: {
            $0.identifier?.rawValue == "WKMenuItemIdentifierCopy"
        }) else { return }
        insertItem(item, at: index + 1)
    }
}

// Receives postMessage() calls from the page's host-bridge script. Held weakly
// by the WKUserContentController via this proxy so the MarkdownWebView itself
// is free to deallocate without a retain cycle through the config.
private final class HostBridge: NSObject, WKScriptMessageHandler {
    static let name = "mdPreviewHost"
    weak var owner: MarkdownWebView?

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard message.name == HostBridge.name else { return }
        owner?.didReceiveHostMessage(message.body)
    }
}
