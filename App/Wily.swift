import SwiftUI
import WebKit

struct PlayerHome: View {
    @EnvironmentObject private var library: Library
    @State private var sidex = false
    @StateObject private var client = WilyClient()

    var body: some View {
#if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["SIDEX_TEST_FEED"] != nil {
            CinemaRoot()
        } else { home }
#else
        home
#endif
    }

    private var home: some View {
        VStack(spacing:0) {
            HStack {
                if sidex {
                    Button { sidex = false } label: { Label("Wily", systemImage:"chevron.left") }
                    Spacer()
                    Text("SIDEX Кино").foregroundStyle(.secondary)
                } else {
                    Button { client.back() } label: {
                        Image(systemName:"chevron.left").frame(width:36,height:40)
                    }.disabled(!client.canBack).accessibilityLabel("Назад")
                    Text("Wily").font(.headline)
                    Spacer()
                    Button { client.reload() } label: {
                        Image(systemName:"arrow.clockwise").frame(width:38,height:40)
                    }.accessibilityLabel("Обновить")
                    Button {
                        client.web.pauseAllMediaPlayback(completionHandler:nil)
                        sidex = true
                    } label: { Label("SIDEX",systemImage:"film") }
                }
            }.font(.subheadline.bold()).padding(.horizontal,14).frame(height:44)
            if sidex { CinemaRoot().environmentObject(library) }
            else {
                ZStack {
                    WilySurface(client:client)
                    if let error = client.issue {
                        VStack(spacing:16) {
                            Image(systemName:"wifi.exclamationmark").font(.largeTitle)
                            Text(error).multilineTextAlignment(.center)
                            Button("Повторить") { client.reload() }.buttonStyle(.borderedProminent)
                        }.padding(28).frame(maxWidth:.infinity,maxHeight:.infinity).background(Color.black)
                    } else if client.busy {
                        ProgressView("Загружаем Wily…").padding(20)
                            .background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:18))
                            .allowsHitTesting(false)
                    }
                }
            }
        }.background(Color.black.ignoresSafeArea()).tint(.white)
    }
}

private struct WilySurface: UIViewRepresentable {
    let client: WilyClient
    func makeUIView(context: Context) -> WKWebView {
        if client.web.url == nil { client.reload() }
        return client.web
    }
    func updateUIView(_ view:WKWebView, context:Context) {}
}

@MainActor private final class WilyClient: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    let web: WKWebView
    private let home = URL(string:"https://wily-app.com/")!
    @Published var busy = true
    @Published var canBack = false
    @Published var issue: String?
    private var observation: NSKeyValueObservation?
    private var deadline: Task<Void,Never>?

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        config.allowsAirPlayForMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        if #available(iOS 16.0, *) { config.preferences.isElementFullscreenEnabled = true }
        // Communicate the installed, standalone presentation only to the official client.
        let presentation = """
        if (location.origin === 'https://wily-app.com') {
          try { Object.defineProperty(navigator,'standalone',{get:()=>true,configurable:true}); } catch (_) {}
        }
        """
        config.userContentController.addUserScript(WKUserScript(source:presentation,injectionTime:.atDocumentStart,forMainFrameOnly:true))
        web = WKWebView(frame:.zero,configuration:config)
        super.init()
        web.navigationDelegate = self
        web.uiDelegate = self
        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.backgroundColor = .black
        web.allowsBackForwardNavigationGestures = true
        observation = web.observe(\.canGoBack,options:[.new]) { [weak self] _, _ in
            Task { @MainActor in
                guard let self else { return }
                self.canBack = self.web.canGoBack
            }
        }
    }

    func reload() {
        issue = nil
        busy = true
        web.load(URLRequest(url:home,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:30))
    }
    func back() { if web.canGoBack { web.goBack() } }
    private func allowed(_ url:URL?) -> Bool {
        guard let url, url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return ["wily-app.com","wily.to"].contains { host == $0 || host.hasSuffix("." + $0) }
    }
    func webView(_ webView:WKWebView, decidePolicyFor action:WKNavigationAction, decisionHandler:@escaping (WKNavigationActionPolicy)->Void) {
        guard action.targetFrame?.isMainFrame != false else { decisionHandler(.allow); return }
        guard allowed(action.request.url) else { decisionHandler(.cancel); return }
        if action.targetFrame == nil {
            decisionHandler(.cancel)
            webView.load(action.request)
        } else { decisionHandler(.allow) }
    }
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation:WKNavigation!) {
        busy = true; issue = nil
        deadline?.cancel()
        deadline = Task { [weak self] in
            try? await Task.sleep(nanoseconds:35_000_000_000)
            guard !Task.isCancelled, let self, self.busy else { return }
            self.busy = false
            self.issue = "Сервер Wily долго не отвечает. Можно повторить или открыть SIDEX."
            self.web.stopLoading()
        }
    }
    func webView(_ webView:WKWebView, didFinish navigation:WKNavigation!) {
        deadline?.cancel()
        busy = false; issue = nil
    }
    private func failed(_ error: Error) {
        guard (error as NSError).code != NSURLErrorCancelled else { return }
        deadline?.cancel()
        busy = false; issue = "Не удалось открыть Wily. " + error.localizedDescription
    }
    func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error) { failed(error) }
    func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error) { failed(error) }
    func webViewWebContentProcessDidTerminate(_ webView:WKWebView) { reload() }
}
