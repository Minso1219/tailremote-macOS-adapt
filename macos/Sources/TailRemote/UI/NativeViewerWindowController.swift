import AppKit
import ApplicationServices
import WebKit

@MainActor
final class NativeViewerManager: NSObject, WKDownloadDelegate {
    static let shared = NativeViewerManager()
    private var viewers: [String: NativeViewerWindowController] = [:]

    private var downloadDestinations: [WKDownload: URL] = [:]

    private override init() {}

    @discardableResult
    func open(
        peerID: String,
        peerName: String,
        url: URL,
        onOpenExternalBrowser: @escaping (URL, String) -> Void
    ) -> Bool {
        let key = peerID.isEmpty ? (url.host ?? url.absoluteString) : peerID
        if let viewer = viewers[key] {
            viewer.update(peerName: peerName, url: url)
            viewer.focus()
            return true
        }
        let viewer = NativeViewerWindowController(
            peerName: peerName,
            url: url,
            onOpenExternalBrowser: onOpenExternalBrowser,
            onClose: { [weak self] in self?.viewers.removeValue(forKey: key) }
        )
        viewers[key] = viewer
        viewer.focus()
        return false
    }

    func download(
        _ download: WKDownload, decideDestinationUsing response: URLResponse,
        suggestedFilename: String, completionHandler: @escaping (URL?) -> Void
    ) {
        let files = FileManager.default
        guard let directory = files.urls(for: .downloadsDirectory, in: .userDomainMask).first else {
            completionHandler(nil)
            return
        }
        let name = (suggestedFilename as NSString).lastPathComponent
        let filename = ["", ".", "..", "/"].contains(name) ? "download" : name
        let original = directory.appendingPathComponent(filename)
        let stem = original.deletingPathExtension().lastPathComponent
        var destination = original
        var suffix = 2
        while files.fileExists(atPath: destination.path) || downloadDestinations.values.contains(destination) {
            destination = directory.appendingPathComponent("\(stem) \(suffix)")
            if !original.pathExtension.isEmpty {
                destination.appendPathExtension(original.pathExtension)
            }
            suffix += 1
        }
        downloadDestinations[download] = destination
        completionHandler(destination)
    }

    func downloadDidFinish(_ download: WKDownload) {
        downloadDestinations.removeValue(forKey: download)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloadDestinations.removeValue(forKey: download)
    }
}

@MainActor
final class NativeViewerWindowController: NSWindowController, NSWindowDelegate, WKNavigationDelegate,
    WKUIDelegate, NSToolbarDelegate
{
    private static let captureItem = NSToolbarItem.Identifier("viewer.capture")
    private static let browserItem = NSToolbarItem.Identifier("viewer.browser")

    private let webView: WKWebView
    private let interceptor = ViewerShortcutInterceptor()
    private let captureButton = NSButton()
    private let browserButton = NSButton()
    private let onOpenExternalBrowser: (URL, String) -> Void
    private let onClose: () -> Void
    private var fullscreenObservation: NSKeyValueObservation?
    private var activityToken: NSObjectProtocol?
    private var peerName: String
    private var currentURL: URL
    private var captureRequested = false
    private var windowedCapture = false
    private var windowFullscreen = false
    private var fullscreen = false
    private var closing = false

    init(
        peerName: String,
        url: URL,
        onOpenExternalBrowser: @escaping (URL, String) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.peerName = peerName
        currentURL = url
        self.onOpenExternalBrowser = onOpenExternalBrowser
        self.onClose = onClose

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.preferences.isElementFullscreenEnabled = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.userContentController.addUserScript(
            WKUserScript(
                source: "window.__macRemoteNativeViewer = true;",
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true
            )
        )
        webView = WKWebView(frame: .zero, configuration: configuration)
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .latencyCritical],
            reason: "Active MacRemote native viewer session"
        )

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init(window: window)
        window.delegate = self
        window.title = peerName
        window.contentMinSize = NSSize(width: 640, height: 420)
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.isReleasedWhenClosed = false
        window.contentView = webView
        window.initialFirstResponder = webView
        window.center()

        webView.allowsBackForwardNavigationGestures = false
        webView.navigationDelegate = self
        webView.uiDelegate = self

        interceptor.shouldIntercept = { [weak self] in self?.viewerHasFocus == true }
        interceptor.onToggleCapture = { [weak self] in self?.toggleCapture() }
        interceptor.onKey = { [weak self] down, code, modifiers, isRepeat in
            let action = down ? "down" : "up"
            self?.webView.evaluateJavaScript(
                "window.__macRemoteNativeInput?.injectKey('\(action)', '\(code)', \(modifiers), \(isRepeat))",
                completionHandler: nil
            )
        }
        interceptor.onModifiersChanged = { [weak self] modifiers in
            self?.webView.evaluateJavaScript(
                "window.__macRemoteNativeInput?.syncModifiers(\(modifiers))", completionHandler: nil
            )
        }
        interceptor.onTapDisabled = { [weak self] in self?.releaseRemoteInput() }

        captureButton.setButtonType(.toggle)
        captureButton.target = self
        captureButton.action = #selector(toggleCapture)
        browserButton.target = self
        browserButton.action = #selector(openExternalBrowser)
        for button in [captureButton, browserButton] {
            button.bezelStyle = .texturedRounded
            button.controlSize = .small
        }
        refreshToolbar()
        let toolbar = NSToolbar(identifier: "TailRemote.NativeViewer")
        toolbar.displayMode = .iconOnly
        toolbar.delegate = self
        window.toolbarStyle = .unifiedCompact
        window.toolbar = toolbar

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(appDidResignActive), name: NSApplication.didResignActiveNotification, object: NSApp)
        center.addObserver(self, selector: #selector(viewerFocusChanged), name: NSApplication.didBecomeActiveNotification, object: NSApp)
        center.addObserver(self, selector: #selector(viewerWindowFocusChanged(_:)), name: NSWindow.didBecomeKeyNotification, object: nil)
        center.addObserver(self, selector: #selector(viewerWindowFocusChanged(_:)), name: NSWindow.didResignKeyNotification, object: nil)
        center.addObserver(self, selector: #selector(refreshToolbar), name: AppLanguage.didChangeNotification, object: nil)
        // WebKit hosts element fullscreen in its own window.
        fullscreenObservation = webView.observe(\.fullscreenState, options: [.new]) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.updateFullscreenMode() }
        }
        webView.load(URLRequest(url: url))
    }

    required init?(coder: NSCoder) { nil }

    func update(peerName: String, url: URL) {
        self.peerName = peerName
        window?.title = peerName
        guard currentURL != url else { return }
        releaseRemoteInput()
        currentURL = url
        webView.load(URLRequest(url: url))
    }

    func focus() {
        NSApp.activate(ignoringOtherApps: true)
        let viewerWindow = webView.window ?? window
        if viewerWindow?.isMiniaturized == true { viewerWindow?.deminiaturize(nil) }
        viewerWindow?.makeKeyAndOrderFront(nil)
        viewerFocusChanged()
    }

    private var viewerHasFocus: Bool {
        !closing && NSApp.isActive && webView.window?.isKeyWindow == true
    }

    @objc private func viewerWindowFocusChanged(_ notification: Notification) {
        guard let changedWindow = notification.object as? NSWindow,
              changedWindow !== window, changedWindow === webView.window else { return }
        if notification.name == NSWindow.didResignKeyNotification {
            suspendCapture()
        } else {
            viewerFocusChanged()
        }
    }

    @objc private func viewerFocusChanged() {
        guard viewerHasFocus else { return }
        // A focused viewer with permission keeps the escape hatch available while capture is off.
        let trusted = AXIsProcessTrusted()
        let tapAvailable = trusted && interceptor.start()
        if captureRequested && !tapAvailable {
            captureRequested = false
            presentCaptureAlert(needsPermission: !trusted)
        }
        interceptor.isCaptureActive = captureRequested && tapAvailable
        refreshToolbar()
    }

    @objc private func appDidResignActive() {
        suspendCapture()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        viewerFocusChanged()
    }

    func windowDidResignKey(_ notification: Notification) {
        suspendCapture()
    }

    private func suspendCapture() {
        interceptor.stop()
        releaseRemoteInput()
        refreshToolbar()
    }

    @objc private func toggleCapture() {
        setCapture(!captureRequested, requestPermission: true)
    }

    private func setCapture(_ enabled: Bool, requestPermission: Bool = false) {
        captureRequested = enabled
        if !enabled {
            interceptor.isCaptureActive = false
            releaseRemoteInput()
        } else if !AXIsProcessTrusted() {
            captureRequested = false
            if requestPermission { _ = PlatformPermissions.request("control") }
            presentCaptureAlert(needsPermission: true)
        }
        viewerFocusChanged()
        refreshToolbar()
    }

    private func presentCaptureAlert(needsPermission: Bool) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = AppLanguage.t(needsPermission ? "viewer.permissionTitle" : "viewer.captureUnavailable")
        if needsPermission {
            alert.informativeText = AppLanguage.t("viewer.permissionBody")
            alert.addButton(withTitle: AppLanguage.t("viewer.openAccessibility"))
            alert.addButton(withTitle: AppLanguage.t("perm.resetRelaunch"))
        }
        alert.addButton(withTitle: AppLanguage.t(needsPermission ? "lan.cancel" : "update.ok"))
        NonModalAlert.present(alert, tag: "viewer-shortcut-capture", onResponse: { response in
            if needsPermission && response == .alertFirstButtonReturn {
                _ = PlatformPermissions.request("control")
            } else if needsPermission && response == .alertSecondButtonReturn {
                PlatformPermissions.resetAndRelaunch()
            }
        })
    }

    private func releaseRemoteInput() {
        webView.evaluateJavaScript("window.__macRemoteNativeInput?.releaseAll()", completionHandler: nil)
    }

    func window(
        _ window: NSWindow,
        willUseFullScreenPresentationOptions proposedOptions: NSApplication.PresentationOptions
    ) -> NSApplication.PresentationOptions {
        [.fullScreen, .autoHideMenuBar, .autoHideToolbar]
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        window?.toolbar?.isVisible = false
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        windowFullscreen = true
        window?.toolbar?.isVisible = false
        updateFullscreenMode()
    }

    func windowWillExitFullScreen(_ notification: Notification) {
        window?.toolbar?.isVisible = true
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        windowFullscreen = false
        window?.toolbar?.isVisible = true
        updateFullscreenMode()
    }

    private func updateFullscreenMode() {
        guard !closing else { return }
        let state = webView.fullscreenState
        let isFullscreen = windowFullscreen || state == .inFullscreen || (fullscreen && state == .exitingFullscreen)
        guard isFullscreen != fullscreen else { return }
        fullscreen = isFullscreen
        if isFullscreen {
            windowedCapture = captureRequested
            setCapture(true)
        } else {
            releaseRemoteInput()
            setCapture(windowedCapture)
        }
    }

    func windowWillClose(_ notification: Notification) {
        closing = true
        if let token = activityToken {
            ProcessInfo.processInfo.endActivity(token)
            activityToken = nil
        }
        interceptor.stop()
        releaseRemoteInput()
        NotificationCenter.default.removeObserver(self)
        fullscreenObservation?.invalidate()
        fullscreenObservation = nil
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.stopLoading()
        window?.toolbar?.delegate = nil
        window?.delegate = nil
        onClose()
        DispatchQueue.main.async { [weak closingWindow = window] in
            let hasVisibleMainWindow = NSApp.windows.contains {
                $0 !== closingWindow && $0.isVisible && $0.canBecomeMain && !($0 is NSPanel)
            }
            if !hasVisibleMainWindow { NSApp.setActivationPolicy(.accessory) }
        }
    }

    @objc private func refreshToolbar() {
        let active = interceptor.isCaptureActive
        captureButton.title = AppLanguage.t(active ? "viewer.captureOn" : "viewer.captureOff")
        captureButton.state = active ? .on : .off
        captureButton.toolTip = AppLanguage.t("viewer.captureTooltip")
        captureButton.sizeToFit()
        browserButton.title = AppLanguage.t("viewer.openBrowser")
        browserButton.toolTip = AppLanguage.t("viewer.openBrowserTooltip")
        browserButton.sizeToFit()
        for item in window?.toolbar?.items ?? [] {
            updateToolbarItem(item)
        }
    }

    @objc private func openExternalBrowser() {
        onOpenExternalBrowser(currentURL, peerName)
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.captureItem, Self.browserItem]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarAllowedItemIdentifiers(toolbar)
    }

    func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        guard toolbarAllowedItemIdentifiers(toolbar).contains(identifier) else { return nil }
        let item = NSToolbarItem(itemIdentifier: identifier)
        let button = identifier == Self.captureItem ? captureButton : browserButton
        item.view = button
        item.target = self
        item.action = button.action
        updateToolbarItem(item)
        return item
    }

    private func updateToolbarItem(_ item: NSToolbarItem) {
        guard let button = item.view as? NSButton else { return }
        item.label = button.title
        item.paletteLabel = button.title
        item.toolTip = button.toolTip
    }

    func webView(
        _ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void
    ) {
        guard let parent = webView.window else {
            completionHandler(nil)
            return
        }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = !parameters.allowsDirectories
        panel.beginSheetModal(for: parent) { response in
            completionHandler(response == .OK ? panel.urls : nil)
        }
    }

    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            openExternalLink(url)
        }
        return nil
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard action.targetFrame?.isMainFrame == true, let url = action.request.url else {
            decisionHandler(.allow)
            return
        }
        if url.scheme == currentURL.scheme, url.host == currentURL.host, url.port == currentURL.port {
            decisionHandler(action.shouldPerformDownload ? .download : .allow)
        } else {
            if action.navigationType == .linkActivated { openExternalLink(url) }
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = NativeViewerManager.shared
    }

    private func openExternalLink(_ url: URL) {
        if ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") {
            NSWorkspace.shared.open(url)
        }
    }
}
