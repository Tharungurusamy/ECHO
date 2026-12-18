import SwiftUI
@preconcurrency import WebKit

/// Sandboxed local `WKWebView` preview for generated `.html`/`.htm` games and web apps (`V2.5`).
struct WorkspaceWebPreviewView: NSViewRepresentable {
    let filePath: String
    let revision: Int

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        loadTargetFile(into: webView, coordinator: context.coordinator)
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        if context.coordinator.lastLoadedPath != filePath || context.coordinator.lastLoadedRevision != revision {
            loadTargetFile(into: nsView, coordinator: context.coordinator)
        }
    }

    private func loadTargetFile(into webView: WKWebView, coordinator: Coordinator) {
        let fileURL = URL(fileURLWithPath: filePath).resolvingSymlinksInPath().standardizedFileURL
        let projectDir = fileURL.deletingLastPathComponent()
        coordinator.allowedProjectDirectory = projectDir
        coordinator.lastLoadedPath = filePath
        coordinator.lastLoadedRevision = revision
        guard WorkspaceWebPreviewPolicy.isAllowedNavigation(url: fileURL, projectDirectory: projectDir) else {
            return
        }
        webView.loadFileURL(fileURL, allowingReadAccessTo: projectDir)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        var allowedProjectDirectory: URL?
        var lastLoadedPath: String?
        var lastLoadedRevision: Int = -1

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
        ) {
            guard navigationAction.targetFrame != nil,
                  let targetURL = navigationAction.request.url,
                  let allowedProjectDirectory else {
                decisionHandler(.cancel)
                return
            }
            let allowed = WorkspaceWebPreviewPolicy.isAllowedNavigation(
                url: targetURL,
                projectDirectory: allowedProjectDirectory
            )
            decisionHandler(allowed ? .allow : .cancel)
        }
    }
}
