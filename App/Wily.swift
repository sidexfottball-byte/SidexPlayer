import SwiftUI
import WebKit

@MainActor final class CinemaOrientation: NSObject, UIApplicationDelegate {
    static var mask: UIInterfaceOrientationMask = .portrait

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.mask
    }

    static func playback(_ playing: Bool) {
        let wanted: UIInterfaceOrientationMask = playing ? .landscape : .portrait
        mask = wanted
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            where scene.activationState == .foregroundActive || scene.activationState == .foregroundInactive {
            for window in scene.windows where window.isKeyWindow {
                var controller = window.rootViewController
                while let current = controller {
                    current.setNeedsUpdateOfSupportedInterfaceOrientations()
                    controller = current.presentedViewController
                }
            }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations:wanted)) { _ in
                // Keep both manual landscape directions available when iOS declines rotation.
                Task { @MainActor in
                    guard playing, mask == .landscape else { return }
                    mask = .allButUpsideDown
                    scene.windows.first(where: { $0.isKeyWindow })?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
                }
            }
        }
    }
}

private struct CinemaIntro: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var reveal = false
    @State private var lettering = false
    @State private var shine = false
    var body: some View {
        ZStack {
            Color(red:0.035,green:0.03,blue:0.06)
            RadialGradient(colors:[Color.red.opacity(0.19),.clear],center:.center,startRadius:0,endRadius:215)
                .opacity(reveal ? 1 : 0)
            VStack(spacing:18) {
                Image("CinemaMark").resizable().scaledToFit().frame(width:124,height:124)
                    .overlay {
                        LinearGradient(colors:[.clear,.white.opacity(0.68),.clear],startPoint:.leading,endPoint:.trailing)
                            .frame(width:56,height:200).rotationEffect(.degrees(22)).offset(x:shine ? 137 : -137)
                            .mask(Image("CinemaMark").resizable().scaledToFit().frame(width:124,height:124))
                    }
                    .scaleEffect(reveal || reduced ? 1 : 0.62)
                    .rotationEffect(.degrees(reveal || reduced ? 0 : -14))
                    .opacity(reveal ? 1 : 0)
                VStack(spacing:4) {
                    Text("SIDEX").tracking(5).padding(.leading,5).font(.system(size:34,weight:.black,design:.rounded))
                    Text("CINEMA").tracking(7).padding(.leading,7).font(.system(size:13,weight:.semibold)).foregroundStyle(.white.opacity(0.78))
                }.opacity(lettering ? 1 : 0).offset(y:lettering || reduced ? 0 : 10)
            }
        }.ignoresSafeArea().onAppear {
            withAnimation(reduced ? .easeIn(duration:0.15) : .spring(response:0.54,dampingFraction:0.78)) { reveal = true }
            withAnimation(.easeOut(duration:0.32).delay(reduced ? 0 : 0.2)) { lettering = true }
            if !reduced { withAnimation(.easeInOut(duration:0.55).delay(0.38)) { shine = true } }
        }
    }
}

struct PlayerHome: View {
    @EnvironmentObject private var library: Library
    @Environment(\.scenePhase) private var phase
    @State private var intro = true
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
        ZStack {
            Color.black.ignoresSafeArea()
            WilySurface(client:client)
                .ignoresSafeArea(.container,edges:client.playing ? .all : [])
            if let error = client.issue {
                VStack(spacing:20) {
                    Image(systemName:"wifi.exclamationmark").font(.largeTitle)
                    Text(error).multilineTextAlignment(.center)
                    Button("Повторить") { client.reload() }.buttonStyle(.borderedProminent).tint(.red)
                    Button("Медиатека") { client.showLibrary() }
                }.padding(28).frame(maxWidth:.infinity,maxHeight:.infinity).background(Color.black)
            } else if client.busy && !intro {
                ProgressView().tint(.white).allowsHitTesting(false)
            }
            if intro { CinemaIntro().transition(.opacity).allowsHitTesting(false) }
        }.statusBarHidden(intro || client.playing)
         .persistentSystemOverlays(client.playing ? .hidden : .automatic)
         .task {
            try? await Task.sleep(nanoseconds:1_180_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration:0.25)) { intro = false }
         }
         .onChange(of:phase) { value in
            if value == .active && !client.libraryVisible { CinemaOrientation.playback(client.playing) }
         }
         .sheet(isPresented:$client.libraryVisible) {
            CinemaRoot().environmentObject(library).presentationDragIndicator(.visible)
         }
    }
}

private struct WilySurface: UIViewRepresentable {
    let client: WilyClient
    func makeUIView(context: Context) -> WKWebView {
        client.start()
        return client.web
    }
    func updateUIView(_ view:WKWebView, context:Context) {}
}

@MainActor private final class VideoBridge: NSObject, WKScriptMessageHandler {
    weak var owner: WilyClient?
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let active = message.body as? Bool else { return }
        owner?.setPlayback(active)
    }
}

@MainActor private final class WilyClient: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    let web: WKWebView
    private let home = URL(string:"https://wily-app.com/")!
    @Published var busy = true
    @Published var playing = false
    @Published var libraryVisible = false
    @Published var issue: String?
    private var deadline: Task<Void,Never>?
    private var started = false

    private static let events = """
    (() => {
      let current = null, reported = false, checkTimer, watcher;
      // SwiftUI expands the WKWebView's frame; WebKit otherwise still fits
      // the page inside the iPhone's safe area. Expand only the playing
      // landscape viewport, without altering the video's fit or controls.
      const landscape = ['https://wily-app.com', 'https://wily.to'].includes(location.origin)
        ? window.matchMedia('(orientation: landscape)') : null;
      let viewportOverride = null;
      const updateViewport = () => {
        if (!landscape) return;
        if (!reported || !landscape.matches) {
          if (!viewportOverride) return;
          const { meta, before, expanded } = viewportOverride;
          if (meta.getAttribute('content') === expanded) meta.setAttribute('content', before);
          viewportOverride = null;
          return;
        }
        if (viewportOverride) return;
        const meta = document.head?.querySelector('meta[name=viewport i]');
        const before = meta?.getAttribute('content');
        if (!before) return;
        const directives = before.split(/[,;]/).map(value => value.trim()).filter(Boolean);
        const isFit = value => value.split('=')[0].trim().toLowerCase() === 'viewport-fit';
        if (directives.filter(isFit).length === 1 &&
            directives.find(isFit).split('=')[1]?.trim().toLowerCase() === 'cover') return;
        const expanded = [...directives.filter(value => !isFit(value)), 'viewport-fit=cover'].join(', ');
        viewportOverride = { meta, before, expanded };
        meta.setAttribute('content', expanded);
      };
      landscape?.addEventListener('change', updateViewport);
      const send = enabled => {
        if (enabled === reported) return;
        reported = enabled;
        window.webkit.messageHandlers.cinemaMode.postMessage(enabled);
        updateViewport();
      };
      const stop = () => {
        clearTimeout(checkTimer);
        if (watcher) watcher.disconnect();
        current = null; send(false);
      };
      const start = video => {
        if (!(video instanceof HTMLVideoElement)) return;
        const full = video.webkitDisplayingFullscreen || document.fullscreenElement;
        if (!full && (video.muted || video.videoWidth < video.videoHeight ||
            (Number.isFinite(video.duration) && video.duration < 180))) return;
        current = video; clearTimeout(checkTimer); checkTimer = null; send(true);
        if (!watcher) watcher = new MutationObserver(() => {
          if (current && !checkTimer && !current.isConnected) schedule();
        });
        watcher.observe(document.documentElement, {subtree:true, childList:true});
      };
      const schedule = () => {
        clearTimeout(checkTimer);
        checkTimer = setTimeout(() => {
          checkTimer = null;
          if (!current || !current.isConnected || current.ended ||
              current.webkitPresentationMode === 'picture-in-picture' ||
              (current.paused && (!current.currentSrc || !current.getClientRects().length))) stop();
        }, 700);
      };
      for (const type of ['playing','webkitbeginfullscreen','volumechange','loadedmetadata']) {
        document.addEventListener(type, e => {
          const v = e.target;
          if (type === 'webkitbeginfullscreen' || !v.paused) start(v);
        },true);
      }
      for (const type of ['ended','emptied','pause','webkitendfullscreen','webkitpresentationmodechanged']) {
        document.addEventListener(type,e => {
          if (e.target !== current) return;
          if (type === 'webkitendfullscreen') stop();
          else if (type === 'pause') {
            schedule();
            const paused = current;
            setTimeout(() => {
              if (current === paused && paused.paused && (!paused.isConnected ||
                  !paused.getClientRects().length || !paused.currentSrc)) stop();
            }, 2000);
          } else schedule();
        },true);
      }
      document.addEventListener('fullscreenchange', () => {
        const f = document.fullscreenElement;
        if (f) start(f.querySelector('video') || f); else stop();
      });
      window.addEventListener('pagehide',stop);
      window.addEventListener('popstate',() => { if (current && current.paused) stop(); });
    })();
    """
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
        let bridge = VideoBridge()
        config.userContentController.add(bridge, name:"cinemaMode")
        config.userContentController.addUserScript(WKUserScript(source:Self.events,injectionTime:.atDocumentStart,forMainFrameOnly:true))
        web = WKWebView(frame:.zero,configuration:config)
        super.init()
        bridge.owner = self
        web.navigationDelegate = self
        web.uiDelegate = self
        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.backgroundColor = .black
        web.allowsBackForwardNavigationGestures = true
        let gesture = UILongPressGestureRecognizer(target:self,action:#selector(hold(_:)))
        gesture.numberOfTouchesRequired = 2
        gesture.minimumPressDuration = 0.8
        gesture.cancelsTouchesInView = false
        web.addGestureRecognizer(gesture)
    }
    @objc private func hold(_ gesture:UILongPressGestureRecognizer) {
        if gesture.state == .began && !playing { showLibrary() }
    }
    func showLibrary() {
        web.pauseAllMediaPlayback(completionHandler:nil)
        setPlayback(false)
        libraryVisible = true
    }
    func setPlayback(_ active: Bool) {
        guard active != playing, !active || !libraryVisible else { return }
        playing = active
        CinemaOrientation.playback(active)
#if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["SIDEX_ROTATION_VIDEO"] != nil {
            Task { [weak self] in
                try? await Task.sleep(nanoseconds:1_500_000_000)
                guard let self, self.playing == active, let scene = self.web.window?.windowScene else { return }
                let ok = active ? scene.interfaceOrientation.isLandscape : scene.interfaceOrientation.isPortrait
                let dir = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
                try? (ok ? "PASS" : "FAIL").write(to:dir.appendingPathComponent(active ? "landscape.txt" : "portrait.txt"),atomically:true,encoding:.utf8)
            }
        }
#endif
    }
    func start() {
        guard !started else { return }
        started = true
#if DEBUG && targetEnvironment(simulator)
        if let source = ProcessInfo.processInfo.environment["SIDEX_ROTATION_VIDEO"],
           let url = DirectSource.parse(source), url.host == "archive.org" {
            web.loadHTMLString("""
            <meta name="viewport" content="width=device-width,initial-scale=1">
            <body style="margin:0;background:black"><video style="width:100%;height:100%" autoplay playsinline src="\(url.absoluteString)"></video>
            <script>const v=document.querySelector('video');v.addEventListener('playing',()=>setTimeout(()=>{v.pause();v.remove();document.body.style.background='#142332'},9000),{once:true})</script>
            """,baseURL:nil)
            return
        }
#endif
        web.load(URLRequest(url:home,cachePolicy:.useProtocolCachePolicy,timeoutInterval:30))
    }
    func reload() {
        setPlayback(false)
        issue = nil
        busy = true
        web.load(URLRequest(url:home,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:30))
    }
    private func allowed(_ url:URL?) -> Bool {
        guard let url, url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return ["wily-app.com","wily.to"].contains { host == $0 || host.hasSuffix("." + $0) }
    }
    func webView(_ webView:WKWebView, decidePolicyFor action:WKNavigationAction, decisionHandler:@escaping (WKNavigationActionPolicy)->Void) {
        guard action.targetFrame?.isMainFrame != false else { decisionHandler(.allow); return }
        if action.request.url?.absoluteString == "about:blank" { decisionHandler(.allow); return }
        guard allowed(action.request.url) else { decisionHandler(.cancel); return }
        if action.targetFrame == nil {
            decisionHandler(.cancel)
            webView.load(action.request)
        } else { decisionHandler(.allow) }
    }
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation:WKNavigation!) {
        setPlayback(false)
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
