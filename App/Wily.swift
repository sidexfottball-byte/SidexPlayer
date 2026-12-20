import AVKit
import SwiftUI
import WebKit
import MediaPlayer
import AVFoundation
import Network

@MainActor final class CinemaOrientation: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name:nil,sessionRole:session.role)
        config.delegateClass = ShortcutScene.self
        return config
    }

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
    @Environment(\.accessibilityReduceMotion) private var reduced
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
            CinemaOverlay(tools:client.tools)
            if intro {
                CinemaIntro().transition(reduced ? .opacity : .opacity.combined(with:.scale(scale:1.04))).allowsHitTesting(false)
            }
        }
        .animation(.easeInOut(duration:reduced ? 0.1 : 0.24),value:client.issue != nil)
        .animation(.easeOut(duration:0.16),value:client.busy)
        .statusBarHidden(intro || client.playing)
         .persistentSystemOverlays(client.playing ? .hidden : .automatic)
         .task {
            try? await Task.sleep(nanoseconds:1_180_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration:reduced ? 0.12 : 0.33)) { intro = false }
         }
         .onChange(of:phase) { value in
            client.tools.phase(value)
            if value == .active && !client.libraryVisible { CinemaOrientation.playback(client.playing) }
         }
         .onReceive(NotificationCenter.default.publisher(for:.cinemaShortcut)) { item in
            if let action = item.object as? String { client.shortcut(action) }
         }
         .onAppear { if let action = ShortcutScene.pending { ShortcutScene.pending = nil; client.shortcut(action) } }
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

private enum WilyDisplayMode: String, CaseIterable {
    case fit, height, fill, original
    var label: String {
        switch self {
        case .fit: return "Уместить"
        case .height: return "По высоте"
        case .fill: return "Заполнить"
        case .original: return "Как у Wily"
        }
    }
}


private enum WilyDisplayReason: String {
    case waiting, systemFullscreen, webFullscreen, pictureInPicture, nativeControls, geometry, clipped

    var message: String {
        switch self {
        case .waiting: return "SIDEX пока не видит отдельное видео Wily в этом окне."
        case .systemFullscreen: return "Системный полноэкранный плеер управляется iPhone. Выйди из него штатной кнопкой плеера."
        case .webFullscreen: return "Wily открыло отдельный полноэкранный режим. Выйди из него кнопкой Wily и вернись к просмотру внутри приложения."
        case .pictureInPicture: return "Сначала верни видео из режима «Картинка в картинке»."
        case .nativeControls: return "Размер этого видео сейчас задаёт встроенный плеер. Его кнопки SIDEX не заменяет."
        case .geometry: return "Это видео не занимает управляемую область окна SIDEX."
        case .clipped: return "Разметка Wily не позволяет безопасно применить выбранный размер. Диагностика доступна."
        }
    }
}

// Only this WKWebView reports a different bottom inset while playing inline.
// Never assign UIScrollView's policy: even assigning the previous value pins
// the policy, preventing WebKit from following the next page's viewport-fit.
@MainActor private final class WilyWebView: WKWebView {
    var inlineLandscapeLayout = false {
        didSet {
            guard inlineLandscapeLayout != oldValue else { return }
            setNeedsLayout()
            layoutIfNeeded()
        }
    }

    var extendsInlineLandscapeBottom: Bool {
        guard inlineLandscapeLayout,
              window?.windowScene?.interfaceOrientation.isLandscape == true else { return false }
        if #available(iOS 16.0, *), fullscreenState != .notInFullscreen { return false }
        return true
    }

    override var safeAreaInsets: UIEdgeInsets {
        var insets = super.safeAreaInsets
        if extendsInlineLandscapeBottom { insets.bottom = 0 }
        return insets
    }
}

@MainActor private final class VideoBridge: NSObject, WKScriptMessageHandler {
    weak var owner: WilyClient?
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame else { return }
        if message.name == "cinemaNotice", let value = message.body as? String {
            owner?.tools.notice(value)
        } else if message.name == "cinemaMode", let active = message.body as? Bool {
            owner?.setPlayback(active)
        } else if message.name == "cinemaInline", let active = message.body as? Bool {
            owner?.setInlineLayout(active)
        } else if message.name == "cinemaSize",
                  let body = message.body as? [String:Any], let raw = body["mode"] as? String {
            owner?.setDisplayMode(WilyDisplayMode(rawValue:raw), shift:body["shift"] as? Int ?? 0,
                                  unavailable:body["unavailable"] as? Bool == true,
                                  reason:(body["reason"] as? String).flatMap { WilyDisplayReason(rawValue:$0) })
        }
    }
}

@MainActor private final class WilyClient: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    let web: WilyWebView
    let tools = CinemaTools()
    private let home = URL(string:"https://wily-app.com/")!
    @Published var busy = true
    @Published var playing = false
    @Published var libraryVisible = false
    @Published var issue: String?
    @Published private(set) var displayMode: WilyDisplayMode?
    @Published private(set) var displayReason: WilyDisplayReason? = .waiting
    @Published private(set) var displayShift = 0
    @Published private(set) var unavailableDisplay = false
    var canResizeVideo: Bool { playing && displayMode != nil && !unavailableDisplay }
    var displayMenuMessage: String {
        if !canResizeVideo { return (displayReason ?? .waiting).message }
        if displayShift > 0 { return "Сдвиг вниз: \(displayShift) пт. Сверху может появиться поле." }
        return "«Уместить» сохраняет весь кадр. Заполнение и сдвиг могут обрезать края."
    }
    private var deadline: Task<Void,Never>?
    private var started = false

    private static let events = """
    (() => {
      let current = null, reported = false, checkTimer, watcher;
      const landscape = ['https://wily-app.com', 'https://wily.to'].includes(location.origin)
        ? window.matchMedia('(orientation: landscape)') : null;
      const inlineOrientation = landscape || window.matchMedia('(orientation: landscape)');
      const viewportTag = () => document.head?.querySelector('meta[name=viewport i]');
      const viewportCount = () => document.head?.querySelectorAll?.('meta[name=viewport i]').length ?? (viewportTag() ? 1 : 0);
      const isFit = value => value.split('=')[0].trim().toLowerCase() === 'viewport-fit';
      const directivesOf = text => text.split(/[,;]/).map(value => value.trim()).filter(Boolean);
      let inlineLandscape = false;
      const documentFullscreen = () => document.fullscreenElement || document.webkitFullscreenElement;
      // Prefer Wily's own tab switch so the page keeps its state.
      window.sidexHomeSwipe = () => {
        if (reported || current || handoff || documentFullscreen() || document.pictureInPictureElement ||
            document.hidden || document.querySelector('dialog[open],[role="dialog"][aria-modal="true"]')) return 'blocked';
        const focus = document.activeElement;
        if (focus?.isContentEditable || focus?.matches('input,textarea,select')) return 'blocked';
        for (const v of document.querySelectorAll('video')) {
          if (v.webkitDisplayingFullscreen || (v.currentSrc && !v.ended && !v.muted &&
              v.getClientRects().length && (!v.paused || v.currentTime > 0))) return 'blocked';
        }
        const shown = el => {
          const r = el.getBoundingClientRect();
          return r.width > 0 && r.height > 0 && r.top < window.innerHeight && r.bottom > 0 &&
                 r.left < window.innerWidth && r.right > 0 && getComputedStyle(el).visibility !== 'hidden';
        };
        const items = document.querySelectorAll('nav a,nav button,[role="navigation"] a,[role="tab"],[role="button"],a[href],button,flt-semantics');
        for (const el of items) {
          const name = (el.getAttribute('aria-label') || el.getAttribute('title') || el.textContent || '').trim().toLowerCase();
          if (!['главная','на главную','главная страница','home'].includes(name) || !shown(el) || el.disabled) continue;
          if (!el.closest('nav,[role="tablist"],[role="navigation"],footer') &&
              el.getBoundingClientRect().top < window.innerHeight * 0.68) continue;
          if (el.getAttribute('aria-selected')==='true' || el.getAttribute('aria-current')==='page') return 'already';
          el.click(); return 'tab';
        }
        const path = ((location.pathname || '') + (location.hash || '')).toLowerCase();
        if (['/catalog','/catalogue','/search','/profile','/favorites','/collections','/library'].some(s=>path.includes(s))) return 'root';
        if (document.querySelector('flutter-view,flt-glass-pane') && !document.querySelector('input[type="password"]')) return 'canvas';
        return 'back';
      };
      const updateInlineLayout = () => {
        const active = Boolean(reported && current?.isConnected && inlineOrientation.matches &&
          !documentFullscreen() && !current.webkitDisplayingFullscreen &&
          !['fullscreen', 'picture-in-picture'].includes(current.webkitPresentationMode));
        if (active === inlineLandscape) return;
        inlineLandscape = active;
        window.webkit.messageHandlers.cinemaInline?.postMessage(active);
      };
      inlineOrientation.addEventListener('change', updateInlineLayout);
      let requestedMode = 'fit', displayedMode = null, sizeUnavailable = false, sizingFrame = 0, styledVideo = null;
      let requestedShift = 0, displayedShift = 0, sizingReason = '';
      const publishSize = (mode, unavailable = false, shift = 0, reason = '') => {
        if (mode === displayedMode && unavailable === sizeUnavailable && shift === displayedShift && reason === sizingReason) return;
        sizingReason = reason;
        displayedShift = shift;
        displayedMode = mode;
        sizeUnavailable = unavailable;
        window.webkit.messageHandlers.cinemaSize?.postMessage({mode: mode || '', unavailable, shift, reason});
      };
      const restoreVideo = () => {
        if (!styledVideo) return;
        const { video, values } = styledVideo;
        styledVideo = null;
        for (const [key, before, priority, value] of values) {
          if (video.style.getPropertyValue(key) !== value ||
              video.style.getPropertyPriority(key) !== 'important') continue;
          if (before) video.style.setProperty(key, before, priority);
          else video.style.removeProperty(key);
        }
      };
      const styleVideo = (video, properties) => {
        const values = [];
        for (const [key, value] of Object.entries(properties)) {
          values.push([key, video.style.getPropertyValue(key), video.style.getPropertyPriority(key), value]);
          video.style.setProperty(key, value, 'important');
          values[values.length - 1][3] = video.style.getPropertyValue(key);
        }
        styledVideo = { video, values };
      };
      const intrinsicFrame = (mode, sw, sh, width, height) => {
        const scale = mode === 'height' ? height / sh
          : mode === 'fill' ? Math.max(width / sw, height / sh)
          : Math.min(width / sw, height / sh);
        const w = sw * scale, h = sh * scale;
        return { x: (width - w) / 2, y: (height - h) / 2, w, h };
      };
      const px = value => value.toFixed(3) + 'px';
      const hasTransform = css => [css.transform, css.scale, css.rotate, css.translate].some(value => value && value !== 'none');
      const setVideoSize = () => {
        restoreVideo();
        const video = current;
        if (!landscape?.matches) { publishSize(null); return; }
        if (documentFullscreen()) { publishSize(null, false, 0, 'webFullscreen'); return; }
        if (video?.webkitDisplayingFullscreen || video?.webkitPresentationMode === 'fullscreen') {
          publishSize(null, false, 0, 'systemFullscreen'); return;
        }
        if (video?.webkitPresentationMode === 'picture-in-picture') {
          publishSize(null, false, 0, 'pictureInPicture'); return;
        }
        if (!reported || !video?.isConnected || !video.videoWidth || !video.videoHeight) {
          publishSize(null, false, 0, 'waiting'); return;
        }
        if (video.controls) { publishSize(null, false, 0, 'nativeControls'); return; }
        const rect = video.getBoundingClientRect();
        const width = window.innerWidth, height = window.innerHeight;
        if (!width || !height || rect.width < width * 0.4 || rect.height < height * 0.4 ||
            Math.min(width, rect.right) <= Math.max(0, rect.left) ||
            Math.min(height, rect.bottom) <= Math.max(0, rect.top) ||
            Math.abs((window.visualViewport?.scale || 1) - 1) > 0.05 ||
            getComputedStyle(video).visibility !== 'visible') {
          publishSize(null, false, 0, 'geometry');
          return;
        }
        if (requestedMode === 'original') {
          publishSize('original');
          return;
        }
        const css = getComputedStyle(video);
        const plainBox = video.offsetWidth === video.clientWidth && video.offsetHeight === video.clientHeight &&
          ['paddingTop', 'paddingLeft', 'paddingBottom', 'paddingRight', 'marginTop', 'marginLeft', 'marginBottom', 'marginRight']
            .every(p => parseFloat(css[p]) === 0);
        const sx = video.videoWidth, sy = video.videoHeight;
        const target = intrinsicFrame(requestedMode, sx, sy, width, height);
        target.y += requestedShift;
        const visible = {
          left: Math.max(0, target.x), top: Math.max(0, target.y),
          right: Math.min(width, target.x + target.w), bottom: Math.min(height, target.y + target.h)
        };
        let clipped = false, movesFixedParent = false, transformed = hasTransform(css), masked = false;
        for (let parent = video.parentElement; parent && parent !== document.documentElement; parent = parent.parentElement) {
          const ps = getComputedStyle(parent);
          if (hasTransform(ps)) transformed = true;
          if (hasTransform(ps) || ps.perspective !== 'none' || ps.filter !== 'none' ||
              (ps.backdropFilter && ps.backdropFilter !== 'none') ||
              /layout|paint|strict|content/.test(ps.contain) ||
              /transform|filter|perspective|contain/.test(ps.willChange)) movesFixedParent = true;
          if (ps.clipPath !== 'none' || (ps.maskImage && ps.maskImage !== 'none')) masked = true;
          if (ps.overflowX === 'visible' && ps.overflowY === 'visible') continue;
          const clip = parent.getBoundingClientRect();
          const left = clip.left + parent.clientLeft, top = clip.top + parent.clientTop;
          if ((ps.overflowX !== 'visible' && (visible.left < left - 1 || visible.right > left + parent.clientWidth + 1)) ||
              (ps.overflowY !== 'visible' && (visible.top < top - 1 || visible.bottom > top + parent.clientHeight + 1))) clipped = true;
        }

        // If a web layout clips a short player box, a positioned video can use
        // the viewport directly without reparenting it or moving its controls.
        if (clipped && plainBox && !movesFixedParent && !masked && ['absolute', 'fixed'].includes(css.position)) {
          styleVideo(video, {
            position: 'fixed', left: px(target.x), top: px(target.y), right: 'auto', bottom: 'auto',
            width: px(target.w), height: px(target.h), 'min-width': '0px', 'min-height': '0px',
            'max-width': 'none', 'max-height': 'none',
            'object-fit': 'contain', 'object-position': 'center', transform: 'none',
            translate: 'none', scale: 'none', rotate: 'none'
          });
          const measured = video.getBoundingClientRect();
          if (Math.abs(measured.x - target.x) <= 1 && Math.abs(measured.y - target.y) <= 1 &&
              Math.abs(measured.width - target.w) <= 1 && Math.abs(measured.height - target.h) <= 1) {
            publishSize(requestedMode, false, requestedShift);
            return;
          }
          restoreVideo();
        } else if (!clipped && plainBox && !transformed && !masked) {
          const base = intrinsicFrame('fit', sx, sy, rect.width, rect.height);
          const factor = target.w / base.w;
          const dx = (width - rect.width) / 2 - rect.left;
          const dy = (height - rect.height) / 2 - rect.top + requestedShift;
          styleVideo(video, {
            'object-fit': 'contain', 'object-position': 'center', 'transform-origin': '50% 50%',
            transform: 'translate(' + px(dx) + ', ' + px(dy) + ') scale(' + factor.toFixed(6) + ')'
          });
          publishSize(requestedMode, false, requestedShift);
          return;
        }
        if (displayedMode) publishSize('original', true, 0, 'clipped');
        else publishSize(null, false, 0, 'clipped');
      };
      const scheduleSize = () => {
        if (!landscape || sizingFrame || !window.requestAnimationFrame) return;
        sizingFrame = window.requestAnimationFrame(() => { sizingFrame = 0; setVideoSize(); });
      };
      if (landscape) {
        window.addEventListener('resize', scheduleSize);
        window.visualViewport?.addEventListener('resize', scheduleSize);
        landscape.addEventListener('change', scheduleSize);
        document.addEventListener('resize', event => { if (event.target === current) scheduleSize(); }, true);
        window.sidexCinemaSize = mode => {
          if (!['fit', 'height', 'fill', 'original'].includes(mode) || !displayedMode) return;
          requestedMode = mode;
          if (mode === 'original') requestedShift = 0;
          scheduleSize();
        };
        window.sidexCinemaGeometry = () => {
          const video = current;
          const rect = video?.getBoundingClientRect();
          let clipBottom = window.innerHeight;
          for (let node = video?.parentElement; node && node !== document.documentElement; node = node.parentElement) {
            if (getComputedStyle(node).overflowY !== 'visible') {
              clipBottom = Math.min(clipBottom, node.getBoundingClientRect().top + node.clientTop + node.clientHeight);
            }
          }
          const viewportMetaCount = viewportCount();
          const fits = directivesOf(viewportTag()?.getAttribute('content') ?? '').filter(isFit);
          const viewportFit = fits[0]?.split('=')[1]?.trim().toLowerCase() ?? 'auto';
          let cssSafeLeft, cssSafeRight, cssSafeBottom;
          if (document.body) {
            const probe = document.createElement('span');
            Object.assign(probe.style, {
              position:'fixed', visibility:'hidden', pointerEvents:'none', width:'0px', height:'0px',
              paddingLeft:'env(safe-area-inset-left, 0px)', paddingRight:'env(safe-area-inset-right, 0px)',
              paddingBottom:'env(safe-area-inset-bottom, 0px)'
            });
            document.body.appendChild(probe);
            const css = getComputedStyle(probe);
            cssSafeLeft = parseFloat(css.paddingLeft);
            cssSafeRight = parseFloat(css.paddingRight);
            cssSafeBottom = parseFloat(css.paddingBottom);
            probe.remove();
          }
          return {
            viewportMetaCount, viewportFit, cssSafeLeft, cssSafeRight, cssSafeBottom,
            documentFullscreen: Boolean(documentFullscreen()),
            width: window.innerWidth, height: window.innerHeight,
            visibleHeight: window.visualViewport?.height || window.innerHeight,
            visibleTop: window.visualViewport?.offsetTop || 0,
            videoX: rect?.x, videoY: rect?.y, videoWidth: rect?.width, videoHeight: rect?.height,
            sourceWidth: video?.videoWidth, sourceHeight: video?.videoHeight, clipBottom
          };
        };
        window.sidexCinemaShift = step => {
          if (!['fit', 'height', 'fill'].includes(displayedMode) || ![-4, 0, 4].includes(step)) return;
          const shift = step === 0 ? 0 : Math.max(0, Math.min(24, requestedShift + step));
          if (requestedShift === shift) return;
          requestedShift = shift;
          scheduleSize();
        };
      }
      const send = enabled => {
        if (enabled === reported) return;
        reported = enabled;
        window.webkit.messageHandlers.cinemaMode.postMessage(enabled);
        updateInlineLayout();
        scheduleSize();
      };
      let boosted = null, savedSpeed = 1, sleeping = false, sleepAlarm = 0;
      let stalled = false, stalledAt = 0, stallVideo = null, retryJob = 0, retried = false;
      const notice = text => window.webkit.messageHandlers.cinemaNotice?.postMessage(text);
      const releaseSpeed = () => {
        if (boosted) { boosted.playbackRate = savedSpeed; boosted = null; }
      };
      const seek = step => {
        if (!current || !Number.isFinite(current.duration)) return false;
        current.currentTime = Math.max(0, Math.min(current.duration - 0.1, current.currentTime + step));
        return true;
      };
      const rest = () => {
        clearTimeout(sleepAlarm); sleepAlarm = 0; sleeping = false;
        if (handoff) handoff.resume = false;
        resetPiP(); releaseSpeed(); stalled = false; current?.pause(); notice('sleep');
      };
      const recover = () => {
        const v = current;
        if (!stalled || !v || v !== stallVideo || v.paused || v.ended || !v.isConnected || retried) return;
        if (Math.abs(v.currentTime - stalledAt) > 0.7 || v.readyState >= 3) return;
        retried = true;
        if (v.seekable?.length && stalledAt >= v.seekable.start(0) && stalledAt < v.seekable.end(v.seekable.length-1)) {
          v.currentTime = stalledAt;
        }
        v.play().catch(()=>{});
      };
      const buffering = e => {
        if (e.target !== current || !current || current.paused || stalled) return;
        stalled = true; stalledAt = current.currentTime; stallVideo = current;
        clearTimeout(retryJob); retryJob = setTimeout(recover, 4200);
      };
      for (const kind of ['waiting','stalled']) document.addEventListener(kind, buffering, true);
      window.addEventListener('online', recover);
      let blockNextUntil = 0;
      const resumeByUser = () => { blockNextUntil = 0; };
      for (const kind of ['pointerdown','keydown','touchstart'])
        document.addEventListener(kind,resumeByUser,{capture:true,passive:true});
      document.addEventListener('play', e => {
        if (blockNextUntil > Date.now() && e.target instanceof HTMLVideoElement && !e.target.muted)
          e.target.pause();
      }, true);
      document.addEventListener('ended', e => {
        if (current && e.target === current && sleeping) {
          blockNextUntil = Date.now() + 5000;
          rest();
        }
      }, true);
      // Keep short-lived video candidates in this document only. Never log signed URLs.
      let qualityVideo = null, qualitySources = [], qualityError = null, handoff = null;
      const direct = s => typeof s === 'string' && s.startsWith('https://') && s.length <= 2048;
      // HLS.js may attach a blob to the video. Only consider media resources
      // already reported by this page. Don't intercept requests or read headers.
      let recentLists = [], lastDash = -Infinity, lastChunk = -Infinity, floorTime = 0;
      const clock = () => window.performance?.now?.() ?? Date.now();
      const clearLists = () => {
        recentLists = []; floorTime = clock(); lastDash = lastChunk = -Infinity;
      };
      const recordList = entry => {
        const name = entry.name;
        if (!direct(name) || !['fetch','xmlhttprequest','video','other'].includes(entry.initiatorType) ||
            entry.startTime < floorTime || entry.responseStatus >= 400) return;
        const path = name.split('?')[0].split('#')[0].toLowerCase();
        const type = (entry.contentType || '').toLowerCase();
        if (path.endsWith('.mpd') || type.includes('dash+xml')) { lastDash=entry.startTime; return; }
        if (path.endsWith('.m4s') || path.endsWith('.ts')) { lastChunk=entry.startTime; return; }
        if (!path.endsWith('.m3u8') && !type.includes('mpegurl') && !path.endsWith('.mp4')) return;
        if (path.endsWith('.mp4') && !['fetch','xmlhttprequest'].includes(entry.initiatorType)) return;
        const score = (path.includes('master') || path.includes('multivariant') ? 4 : 0) +
          (['2160','3840','4k','uhd'].some(x=>path.includes(x)) ? 8 : 0) +
          (path.endsWith('.mp4') ? 0 : 1);
        recentLists = [{name,at:entry.startTime,score},...recentLists.filter(x=>x.name!==name)].slice(0,20);
      };
      let observing = false;
      if (landscape && window.PerformanceObserver) {
        try {
          const observer = new window.PerformanceObserver(batch=>batch.getEntries().forEach(recordList));
          observer.observe({entryTypes:['resource']}); observing = true;
        } catch (_) {}
      }
      window.addEventListener('pagehide',clearLists);
      window.addEventListener('popstate',clearLists);
      const mediaLists = () => {
        if (!landscape) return [];
        const now = clock();
        if (!observing) window.performance?.getEntriesByType?.('resource')?.slice(-250).forEach(recordList);
        recentLists = recentLists.filter(x=>now-x.at<90000);
        return recentLists.slice().sort((a,b)=>b.score-a.score || b.at-a.at).map(x=>x.name);
      };
      const rememberQuality = v => {
        if (!v || v !== current) return;
        if (qualityVideo !== v) {
          qualityVideo = v; qualitySources = []; qualityError = null;
        }
        const src = v.currentSrc || v.src;
        if (direct(src)) qualitySources = [{src,at:Date.now()},...qualitySources.filter(x=>x.src!==src)].slice(0,3);
      };
      for (const kind of ['loadstart','loadedmetadata','error','resize']) {
        document.addEventListener(kind, e=>{
          if (!current || e.target !== current) return;
          rememberQuality(current);
          if (kind === 'error') qualityError = {code:current.error?.code || 0,at:Date.now()};
        },true);
      }
      window.sidexQuality = () => {
        const v = current;
        if (!v?.isConnected || v.ended) return null;
        rememberQuality(v);
        const src = v.currentSrc || v.src || '';
        const candidates = new Set();
        if (direct(src)) candidates.add(src);
        for (const tag of v.querySelectorAll?.('source') || []) {
          if (direct(tag.src)) candidates.add(tag.src);
        }
        for (const x of qualitySources) if (Date.now()-x.at < 45000) candidates.add(x.src);
        const isBlob = src.startsWith('blob:');
        const lists = isBlob && !v.mediaKeys ? mediaLists() : [];
        const protectedMedia = !!(v.mediaKeys || v.webkitKeys);
        const codecs = ['hvc1.1.6.L153.B0','hvc1.2.4.L153.B0','av01.0.12M.08'];
        return {
          width:v.videoWidth || 0,height:v.videoHeight || 0,
          duration:Number.isFinite(v.duration) ? v.duration : 0,
          kind:src.startsWith('blob:') ? 'blob' : direct(src) ? 'https' : 'other',
          error:qualityError && Date.now()-qualityError.at < 45000 ? qualityError.code : -1,
          codecs:codecs.map(c=>!!v.canPlayType?.('video/mp4; codecs="'+c+'"')),
          protectedMedia, dash:clock()-lastDash<90000, chunks:clock()-lastChunk<90000,
          lists:protectedMedia ? [] : lists.slice(0,6),
          urls:protectedMedia ? [] : [...candidates].slice(0,4)
        };
      };
      // Inspect a bounded text manifest only on request, with the page's ordinary fetch policy.
      window.sidexManifest = async raw => {
        const info = window.sidexQuality();
        if (!info || info.protectedMedia || ![...info.urls,...info.lists].includes(raw) ||
            raw.split('?')[0].toLowerCase().endsWith('.mp4')) return {};
        const abort = new AbortController();
        const timer = setTimeout(()=>abort.abort(),3500);
        try {
          const response = await window.fetch(raw,{signal:abort.signal,cache:'default'});
          if (!response.ok) return {http:response.status};
          if (!response.body?.getReader) return {};
          const reader = response.body.getReader(), decoder = new TextDecoder();
          let text = '', bytes = 0;
          while (true) {
            const {done,value} = await reader.read();
            if (done) break;
            bytes += value.byteLength;
            if (bytes > 1048576) return {oversize:true};
            text += decoder.decode(value,{stream:true});
            if (text.length > 10 && !text.trimStart().startsWith('#EXTM3U')) return {};
          }
          text += decoder.decode();
          if (!text.trimStart().startsWith('#EXTM3U')) return {};
          const lines = text.split(String.fromCharCode(10)).map(x=>x.trim());
          if (lines.some(x=>x.startsWith('#EXT-X-SESSION-KEY:') ||
                (x.startsWith('#EXT-X-KEY:') && !x.includes('METHOD=NONE')))) return {encrypted:true};
          if (lines.some(x=>x.startsWith('#EXTINF:'))) {
            const vod = lines.includes('#EXT-X-ENDLIST');
            return {vod,media:vod ? text : '',base:response.url || raw,
                    mapped:lines.some(x=>x.startsWith('#EXT-X-MAP:'))};
          }
          let width = 0, height = 0, fixed = '';
          for (let i=0;i<lines.length-1;i++) {
            const line=lines[i];
            if (!line.startsWith('#EXT-X-STREAM-INF:')) continue;
            const dims = line.match(/RESOLUTION=([0-9]{2,5})x([0-9]{2,5})/i);
            if (!dims) continue;
            const w=Number(dims[1]), h=Number(dims[2]);
            if (w>width) {width=w; height=h;}
            // Keep the master when it references separate audio renditions.
            if (fixed || w<3840 || h<1440 || line.includes('AUDIO=') ||
                !lines[i+1] || lines[i+1].startsWith('#')) continue;
            const base = new URL(response.url || raw), child = new URL(lines[i+1],base);
            if (child.origin===base.origin && !child.username && !child.password &&
                direct(child.href) && child.pathname.toLowerCase().endsWith('.m3u8')) fixed=child.href;
          }
          return {width,height,fixed,master:width>=3840 ? text : '',base:response.url || raw};
        } catch (_) { return {readFailed:true}; }
        finally { clearTimeout(timer); abort.abort(); }
      };
      window.sidexHandoff = (command,seconds=0) => {
        const v = current;
        if (command === 'take') {
          if (!v?.isConnected || v.ended || handoff || inPiP(v)) return null;
          handoff = {video:v,src:v.currentSrc,resume:!v.paused};
          v.pause();
          return Number.isFinite(v.currentTime) ? v.currentTime : 0;
        }
        const h = handoff; handoff = null;
        if (!h || h.video!==v || !v?.isConnected || v.currentSrc!==h.src || v.ended) return false;
        if (seconds > 0 && seconds < v.duration) v.currentTime=seconds;
        if (h.resume && !document.hidden) v.play().catch(()=>{});
        return true;
      };
      let pipAttempt = null;
      document.addEventListener('touchstart', e => {
        if (inlineLandscape && e.touches?.length === 1) notice('pipReveal');
      }, {capture:true, passive:true});
      const inPiP = v => !!v && (v.webkitPresentationMode === 'picture-in-picture' ||
                                document.pictureInPictureElement === v);
      const resetPiP = () => {
        if (pipAttempt) clearTimeout(pipAttempt.timer);
        pipAttempt = null;
      };
      const confirmPiP = v => {
        if (v !== current || !inPiP(v)) return false;
        resetPiP(); notice('pipOpen'); return true;
      };
      const enterPiP = () => {
        const v = current;
        if (!v?.isConnected || v.ended || v.disablePictureInPicture) {
          notice(v?.disablePictureInPicture ? 'pipDisabled' : 'pipMissing'); return false;
        }
        if (confirmPiP(v)) return true;
        if (pipAttempt) return false;
        const attempt = {timer:0};
        pipAttempt = attempt;
        notice('pipRequest');
        const fail = err => {
          if (pipAttempt !== attempt || confirmPiP(v)) return;
          resetPiP();
          notice(err?.name === 'NotAllowedError' ? 'pipDenied' : 'pipFailed');
        };
        const standard = () => {
          if (pipAttempt !== attempt || confirmPiP(v)) return false;
          if (!v.requestPictureInPicture || document.hidden) { fail(); return false; }
          try {
            attempt.timer = setTimeout(fail,1500);
            v.requestPictureInPicture().then(()=>confirmPiP(v),fail);
            return true;
          } catch (err) { fail(err); return false; }
        };
        try {
          if (v.webkitSupportsPresentationMode?.('picture-in-picture')) {
            attempt.timer = setTimeout(standard,550);
            v.webkitSetPresentationMode('picture-in-picture');
            return true;
          }
        } catch (_) { clearTimeout(attempt.timer); }
        return standard();
      };
      document.addEventListener('enterpictureinpicture',e=>confirmPiP(e.target),true);
      window.sidexTransport = (action, n = 0) => {
        if (action === 'normal') { releaseSpeed(); return true; }
        if (action === 'timer') {
          clearTimeout(sleepAlarm); sleepAlarm = 0; sleeping = n === -1;
          if (n > 0) sleepAlarm = setTimeout(rest, n * 60000);
          return true;
        }
        if (action === 'network') {
          if (stalled) { retried = false; clearTimeout(retryJob); retryJob = setTimeout(recover, 900); }
          return true;
        }
        const v = current;
        if (!v || !v.isConnected) return false;
        if (action === 'pause') { rest(); return true; }
        if (action === 'seek') return seek(n);
        if (action === 'fast' && !v.paused && !boosted) {
          savedSpeed = v.playbackRate; boosted = v; v.playbackRate = 2; return true;
        }
        if (action === 'pip') return enterPiP();
        return false;
      };
      const controls = () => {
        const session = window.navigator?.mediaSession;
        if (!session) return;
        const actions = {
          play:()=>current?.play().catch(()=>{}), pause:()=>{ current?.pause(); },
          seekbackward:()=>seek(-10), seekforward:()=>seek(10),
          seekto:info=>{ if (current && Number.isFinite(info.seekTime)) seek(info.seekTime-current.currentTime); }
        };
        for (const [k,v] of Object.entries(actions)) {
          try { session.setActionHandler(k,current ? v : null); } catch (_) {}
        }
      };
      const stop = () => {
        releaseSpeed(); stalled = false; stallVideo = null; clearTimeout(retryJob);
        clearTimeout(checkTimer);
        if (watcher) watcher.disconnect();
        qualityVideo = null; qualitySources = []; qualityError = null; handoff = null;
        resetPiP(); current = null; controls(); requestedMode = "fit"; requestedShift = 0; restoreVideo(); publishSize(null); send(false);
      };
      const start = video => {
        if (!(video instanceof HTMLVideoElement)) return;
        const full = video.webkitDisplayingFullscreen || documentFullscreen();
        if (!full && (video.muted || video.videoWidth < video.videoHeight ||
            (Number.isFinite(video.duration) && video.duration < 180))) return;
        const changed = current !== video;
        if (changed) {
          resetPiP(); releaseSpeed(); stalled = false; retried = false; stallVideo = null; clearTimeout(retryJob); }
        current = video; clearTimeout(checkTimer); checkTimer = null;
        if (!changed && reported) return;
        rememberQuality(video); controls(); send(true);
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
      document.addEventListener('playing', e => {
        if (e.target === stallVideo) {
          stalled = false; retried = false; stallVideo = null; clearTimeout(retryJob);
        }
      },true);
      for (const type of ['playing','webkitbeginfullscreen','volumechange','loadedmetadata']) {
        document.addEventListener(type, e => {
          const v = e.target;
          if (type === 'webkitbeginfullscreen' || !v.paused) start(v);
          if (type === 'webkitbeginfullscreen') { updateInlineLayout(); scheduleSize(); }
        },true);
      }
      for (const type of ['ended','emptied','pause','webkitendfullscreen','webkitpresentationmodechanged']) {
        document.addEventListener(type,e => {
          if (type === 'webkitpresentationmodechanged' && !current && e.target.webkitPresentationMode === 'inline' && !e.target.paused) start(e.target);
          if (e.target !== current) return;
          if (type === 'ended') clearLists();
          if (type === 'ended' || type === 'emptied') { resetPiP(); }
          if (type === 'pause') { releaseSpeed(); stalled = false; clearTimeout(retryJob); }
          if (type === 'webkitpresentationmodechanged') {
            updateInlineLayout();
            if (!confirmPiP(current) && current.webkitPresentationMode === 'inline') resetPiP();
          }
          scheduleSize();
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
        const f = documentFullscreen();
        if (f) start(f.querySelector('video') || f); else stop();
        updateInlineLayout();
      });
      document.addEventListener('webkitfullscreenchange', updateInlineLayout);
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
        config.userContentController.add(bridge, name:"cinemaNotice")
        config.userContentController.add(bridge, name:"cinemaMode")
        config.userContentController.add(bridge, name:"cinemaInline")
        config.userContentController.add(bridge, name:"cinemaSize")
        config.userContentController.addUserScript(WKUserScript(source:Self.events,injectionTime:.atDocumentStart,forMainFrameOnly:true))
        web = WilyWebView(frame:.zero,configuration:config)
        super.init()
        bridge.owner = self
        web.navigationDelegate = self
        web.uiDelegate = self
        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.backgroundColor = .black
        web.allowsBackForwardNavigationGestures = false
        let gesture = UILongPressGestureRecognizer(target:self,action:#selector(hold(_:)))
        gesture.numberOfTouchesRequired = 2
        gesture.minimumPressDuration = 0.8
        gesture.cancelsTouchesInView = false
        web.addGestureRecognizer(gesture)
        tools.connect(self)
    }
    @objc private func hold(_ gesture:UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        if playing { tools.openMenu() } else { showLibrary() }
    }
    func shortcut(_ action:String) {
        if action == "library" { showLibrary() }
        if action == "preferences" { tools.openMenu() }
    }
    func showLibrary() {
        web.pauseAllMediaPlayback(completionHandler:nil)
        setPlayback(false)
        libraryVisible = true
    }
    func resizeVideo(_ mode: WilyDisplayMode) {
        guard canResizeVideo else { return }
        web.evaluateJavaScript("window.sidexCinemaSize?.('\(mode.rawValue)')", completionHandler:nil)
    }
    func shiftVideo(by step: Int) {
        guard canResizeVideo, [-4,0,4].contains(step) else { return }
        web.evaluateJavaScript("window.sidexCinemaShift?.(\(step))", completionHandler:nil)
    }
    func setInlineLayout(_ active: Bool) {
        if !active {
            tools.hidePiPButton()
            web.inlineLandscapeLayout = false
            return
        }
        guard playing, !libraryVisible else { return }
#if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["SIDEX_ROTATION_VIDEO"] != nil {
            web.inlineLandscapeLayout = true
            tools.revealPiPButton()
            return
        }
#endif
        guard web.url?.scheme == "https",
              let host = web.url?.host, ["wily-app.com", "wily.to"].contains(host) else { return }
        web.inlineLandscapeLayout = true
        tools.revealPiPButton()
    }
    func readDisplayGeometry(_ completed: @escaping (String) -> Void) {
        let native: String
        if let window = web.window {
            let frame = web.convert(web.bounds,to:window)
            let gap = max(0,window.bounds.maxY - frame.maxY)
            let scroll = web.scrollView
            let trim = scroll.adjustedContentInset
            let explicit = scroll.contentInset
            let policy: String
            switch scroll.contentInsetAdjustmentBehavior {
            case .automatic: policy = "auto"
            case .always: policy = "always"
            case .never: policy = "never"
            case .scrollableAxes: policy = "scrollable"
            @unknown default: policy = "?"
            }
            let fullscreen: String
            if #available(iOS 16.0, *) { fullscreen = web.fullscreenState == .notInFullscreen ? "нет" : "да" }
            else { fullscreen = "—" }
            native = "Окно \(Int(window.bounds.width))×\(Int(window.bounds.height)); WebView \(Int(frame.width))×\(Int(frame.height)) пт\nДо низа \(Int(gap.rounded())); safe Н \(Int(window.safeAreaInsets.bottom)); WK (Л/П/Н) \(Int(trim.left))/\(Int(trim.right))/\(Int(trim.bottom)) пт\nWK inset \(policy), явный низ \(Int(explicit.bottom)); fullscreen \(fullscreen); до края \(web.extendsInlineLandscapeBottom ? "да" : "нет")"
        } else { native = "Видео не находится в окне приложения." }
        let mode = canResizeVideo ? displayMode?.label ?? "Не определён" : "Диагностика"
        let shift = displayShift
        let reason = displayReason?.message
        web.evaluateJavaScript("window.sidexCinemaGeometry?.()") { value, _ in
            guard let metrics = value as? [String:Any] else {
                completed(([native, "Веб-геометрия недоступна."] + (reason.map { [$0] } ?? [])).joined(separator:"\n"))
                return
            }
            func number(_ key: String) -> String {
                guard let number = metrics[key] as? NSNumber, number.doubleValue.isFinite,
                      abs(number.doubleValue) < 100_000 else { return "—" }
                return String(format:"%.0f",number.doubleValue)
            }
            let declaredFit = metrics["viewportFit"] as? String ?? "—"
            let fit = ["auto","cover","contain"].contains(declaredFit) ? declaredFit : "другой"
            let domFull = metrics["documentFullscreen"] as? Bool == true ? "да" : "нет"
            let viewport = "Веб \(number("width"))×\(number("height")); видимая высота \(number("visibleHeight"))\nMeta \(fit) (\(number("viewportMetaCount"))); DOM fullscreen \(domFull)\nCSS safe (Л/П/Н) \(number("cssSafeLeft"))/\(number("cssSafeRight"))/\(number("cssSafeBottom"))"
            let clip = "Низ обрезающего блока \(number("clipBottom")) CSS пкс"
            let video = "Видео: (\(number("videoX")), \(number("videoY"))) \(number("videoWidth"))×\(number("videoHeight")) CSS пкс\nКадр \(number("sourceWidth"))×\(number("sourceHeight")) пкс"
            completed(([native, viewport, clip, video, "Режим: \(mode). Сдвиг: \(shift) пт."] + (reason.map { [$0] } ?? [])).joined(separator:"\n"))
        }
    }
    func setDisplayMode(_ mode: WilyDisplayMode?, shift: Int = 0, unavailable: Bool, reason: WilyDisplayReason? = nil) {
        let safeShift = min(24,max(0,shift))
        if displayMode != mode { displayMode = mode }
        if displayShift != safeShift { displayShift = safeShift }
        if unavailableDisplay != unavailable { unavailableDisplay = unavailable }
        if displayReason != reason { displayReason = reason }
    }
    func setPlayback(_ active: Bool) {
        guard active != playing, !active || !libraryVisible else { return }
        playing = active
        tools.playback(active)
        if !active {
            tools.hidePiPButton()
            web.inlineLandscapeLayout = false
            setDisplayMode(nil, unavailable:false)
        }
        CinemaOrientation.playback(active)
#if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["SIDEX_ROTATION_VIDEO"] != nil {
            Task { [weak self] in
                try? await Task.sleep(nanoseconds:1_500_000_000)
                guard let self, self.playing == active, let scene = self.web.window?.windowScene else { return }
                await self.recordRotationFixture(active, scene:scene)
                if active { await self.finishRotationFixtureAfterCapture() }
            }
        }
#endif
    }
#if DEBUG && targetEnvironment(simulator)
    private func recordRotationFixture(_ active: Bool, scene: UIWindowScene) async {
        if active, let window = web.window {
            tools.hidePiPButton()
            _ = try? await web.evaluateJavaScript("""
              (()=>{const event = new Event('touchstart',{bubbles:true});
                Object.defineProperty(event,'touches',{value:[{}]});
                document.querySelector('video').dispatchEvent(event);
              })()
              """)
            try? await Task.sleep(nanoseconds:500_000_000)
            let shot = UIGraphicsImageRenderer(bounds:window.bounds).image { _ in
                window.drawHierarchy(in:window.bounds,afterScreenUpdates:true)
            }
            let folder = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
            try? shot.pngData()?.write(to:folder.appendingPathComponent("pip-touch.png"))
        }
        let orientationOK = active ? scene.interfaceOrientation.isLandscape : scene.interfaceOrientation.isPortrait
        let dir = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
        let html = "(function(){ var m=document.querySelector('meta[name=viewport]'); return [innerWidth,innerHeight,m && m.content]; })()"
        let shape = (try? await web.evaluateJavaScript(html)) as? [Any] ?? []
        guard playing == active, shape.count == 3 else { return }
        let width = (shape[0] as? NSNumber)?.doubleValue ?? 0
        let height = (shape[1] as? NSNumber)?.doubleValue ?? 0
        let viewportOK = shape[2] as? String == "width=device-width,initial-scale=1,viewport-fit=auto"
        let inset = web.scrollView.adjustedContentInset
        let windowInsets = web.window?.safeAreaInsets ?? .zero
        let maskOn = web.extendsInlineLandscapeBottom
        let layoutOK = active
            ? maskOn && windowInsets.bottom > 8 && abs(inset.bottom) < 1 &&
                abs(height-Double(web.bounds.height-inset.top)) <= 2 &&
                abs(width-Double(web.bounds.width-inset.left-inset.right)) <= 2 &&
                abs(inset.left-windowInsets.left) <= 2 && abs(inset.right-windowInsets.right) <= 2
            : !maskOn && !web.inlineLandscapeLayout && abs(inset.bottom-web.safeAreaInsets.bottom) <= 2 &&
                web.bounds.height > web.bounds.width && height > width
        let text = "\(orientationOK && layoutOK && viewportOK ? "PASS" : "FAIL") Wily inline landscape=\(active) mask=\(maskOn) web=\(width)×\(height) frame=\(web.bounds.size) windowInsets=\(windowInsets) adjusted=\(inset) autoMeta=\(viewportOK)"
        let navTest = """
        (() => {
          const nav = document.createElement('nav');
          nav.style.cssText = 'position:fixed;left:8px;top:8px;z-index:50000';
          const home = document.createElement('button');
          home.textContent = 'Главная';
          nav.appendChild(home); document.body.appendChild(nav);
          let clicks = 0;
          home.onclick = () => clicks++;
          const decision = window.sidexHomeSwipe();
          nav.remove();
          return decision + '-' + clicks;
        })()
        """
        let nav = (try? await web.evaluateJavaScript(navTest)) as? String ?? "failed"
        let navOK = nav == (active ? "blocked-0" : "tab-1")
        let navReport = (navOK ? "PASS" : "FAIL") + " home swipe " + nav
        try? (text + "\n" + navReport).write(to:dir.appendingPathComponent(active ? "landscape.txt" : "portrait.txt"),atomically:true,encoding:.utf8)
    }

    private func finishRotationFixtureAfterCapture() async {
        let signal = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("finish-landscape.txt")
        for _ in 0..<120 {
            guard playing else { return }
            if FileManager.default.fileExists(atPath:signal.path) {
                try? FileManager.default.removeItem(at:signal)
                break
            }
            try? await Task.sleep(nanoseconds:200_000_000)
        }
        let quality = UltraCheck()
        quality.inspect(web)
        for _ in 0..<90 {
            if !quality.busy { break }
            try? await Task.sleep(nanoseconds:100_000_000)
        }
        let dir = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
        let result = !quality.busy && !quality.available && quality.report.contains("Максимум из проверенных") ? "PASS" : "CHECK"
        try? ("\(result) quality probe: " + quality.report).write(to:dir.appendingPathComponent("quality.txt"),atomically:true,encoding:.utf8)
        quality.cancel()
        if let raw = ProcessInfo.processInfo.environment["SIDEX_UHD_SAMPLE"], let url = SiteAddress.https(raw) {
            let sample = await UltraCheck().sample(url)
            try? sample.write(to:dir.appendingPathComponent("uhd.txt"),atomically:true,encoding:.utf8)
        }
        try? await web.evaluateJavaScript("window.sidexFinishRotationFixture?.()")
    }
#endif
    func start() {
        guard !started else { return }
        started = true
#if DEBUG && targetEnvironment(simulator)
        if let source = ProcessInfo.processInfo.environment["SIDEX_ROTATION_VIDEO"],
           let url = DirectSource.parse(source), url.host == "archive.org" {
            web.loadHTMLString("""
            <meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=auto">
            <body style="margin:0;background:black"><video style="width:100%;height:100%" autoplay playsinline src="\(url.absoluteString)"></video>
            <div aria-hidden="true" style="position:fixed;left:0;right:0;bottom:0;height:5px;background:#ff8a00;pointer-events:none"></div>
            <script>window.sidexFinishRotationFixture=()=>{const v=document.querySelector('video');v?.pause();v?.remove();document.body.style.background='#142332'}</script>
            """,baseURL:nil)
            return
        }
#endif
        web.load(URLRequest(url:home,cachePolicy:.useProtocolCachePolicy,timeoutInterval:30))
    }
    func returnHome() {
        guard !playing, !libraryVisible, allowed(web.url) else { return }
        if let page = web.backForwardList.backList.last(where: { $0.url == home }) {
            web.go(to:page)
        } else {
            web.load(URLRequest(url:home,cachePolicy:.useProtocolCachePolicy,timeoutInterval:30))
        }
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

private extension Notification.Name {
    static let cinemaShortcut = Notification.Name("SIDEX.quickAction")
}

@MainActor final class ShortcutScene: NSObject, UIWindowSceneDelegate {
    static var pending: String?
    func scene(_ scene:UIScene,willConnectTo session:UISceneSession,options connectionOptions:UIScene.ConnectionOptions) {
        Self.pending = connectionOptions.shortcutItem?.type
    }
    func windowScene(_ windowScene:UIWindowScene,performActionFor item:UIApplicationShortcutItem,
                     completionHandler:@escaping (Bool)->Void) {
        NotificationCenter.default.post(name:.cinemaShortcut,object:item.type)
        completionHandler(true)
    }
}

@MainActor private final class CinemaTools: NSObject, ObservableObject, UIGestureRecognizerDelegate {
    weak var client: WilyClient?
    @Published var pipStatus = ""
    @Published private(set) var pipButtonVisible = false
    private var pipHideTask: Task<Void,Never>?
    @Published var menu = false
    @Published var locked = false
    @Published var hint = ""
    @Published var symbol = ""
    @Published var level: Double?
    @Published var endOfEpisode = false
    @Published var deadline: Date?
    @Published var active = false
    @Published var gestures = !UserDefaults.standard.bool(forKey:"cinema.disableGestures") {
        didSet { UserDefaults.standard.set(!gestures,forKey:"cinema.disableGestures") }
    }
    @Published var haptics = !UserDefaults.standard.bool(forKey:"cinema.disableHaptics") {
        didSet { UserDefaults.standard.set(!haptics,forKey:"cinema.disableHaptics") }
    }
    private var dismissHint: Task<Void,Never>?
    private var sleepJob: Task<Void,Never>?
    private var monitor: NWPathMonitor?
    private var previousPath: String?
    private var brightness: CGFloat?
    private var left = false
    private var initial: CGFloat = 0
    private var fast = false
    private let volume = MPVolumeView(frame:CGRect(x:0,y:0,width:160,height:40))
    private var slider: UISlider? { volume.subviews.compactMap { $0 as? UISlider }.first }
    private let pan = UIPanGestureRecognizer()
    private let pinch = UIPinchGestureRecognizer()
    private let hold = UILongPressGestureRecognizer()
    private let taps = UITapGestureRecognizer()
    private let feedback = UIImpactFeedbackGenerator(style:.light)

    private let homeEdge = UIScreenEdgePanGestureRecognizer()
    private let forwardEdge = UIScreenEdgePanGestureRecognizer()
    @Published private(set) var edgeProgress: CGFloat = 0
    private var changingTab = false

    private var mayNavigate: Bool {
        guard let client, !client.playing, !active, !menu, !locked, !client.libraryVisible,
              !client.busy, client.issue == nil, !UIAccessibility.isVoiceOverRunning,
              client.web.window?.windowScene?.interfaceOrientation.isPortrait == true,
              client.web.fullscreenState == .notInFullscreen else { return false }
        return true
    }

    private func edgeSwipe(_ edge:UIScreenEdgePanGestureRecognizer) {
        guard let web = client?.web else { return }
        let sign:CGFloat = edge === homeEdge ? 1 : -1
        let delta = edge.translation(in:web)
        let dx = delta.x * sign
        if edge.state == .began || edge.state == .changed {
            if edge === homeEdge { edgeProgress = min(1,max(0,dx/74)) }
            return
        }
        withAnimation(.easeOut(duration:0.16)) { edgeProgress = 0 }
        let speed = sign * edge.velocity(in:web).x
        guard edge.state == .ended, mayNavigate, !changingTab,
              dx > abs(delta.y)*1.35, speed > -120,
              dx >= 74 || (dx >= 32 && speed > 550) else { return }
        if edge === forwardEdge {
            if web.canGoForward { web.goForward() }
            return
        }
        changingTab = true
        web.evaluateJavaScript("window.sidexHomeSwipe?.()") { [weak self,weak web] answer,_ in
            guard let self, let web else { return }
            self.changingTab = false
            guard self.mayNavigate, let result = answer as? String else { return }
            switch result {
            case "tab": break
            case "root": self.client?.returnHome()
            case "canvas", "back":
                if web.canGoBack { web.goBack() }
                else if result == "canvas" { self.client?.returnHome() }
                else { return }
            default: return
            }
            self.pulse()
        }
    }

    func connect(_ client: WilyClient) {
        self.client = client
        volume.showsRouteButton = false
        volume.isUserInteractionEnabled = false
        volume.alpha = 0.001
        volume.isAccessibilityElement = false
        volume.accessibilityElementsHidden = true
        client.web.addSubview(volume)
        pan.maximumNumberOfTouches = 1
        hold.minimumPressDuration = 0.42
        hold.allowableMovement = 14
        taps.numberOfTapsRequired = 2
        homeEdge.edges = .left
        forwardEdge.edges = .right
        for edge in [homeEdge,forwardEdge] {
            edge.maximumNumberOfTouches = 1
        }
        for g in [pan,pinch,hold,taps,homeEdge,forwardEdge] as [UIGestureRecognizer] {
            g.delegate = self
            g.cancelsTouchesInView = true
            g.delaysTouchesBegan = false
            g.delaysTouchesEnded = false
            g.addTarget(self,action:#selector(handle(_:)))
            client.web.addGestureRecognizer(g)
        }
        client.web.scrollView.panGestureRecognizer.require(toFail:homeEdge)
        client.web.scrollView.panGestureRecognizer.require(toFail:forwardEdge)
    }

    private func send(_ action:String, _ value:Int = 0, success:String = "", icon:String = "") {
        client?.web.evaluateJavaScript("window.sidexTransport?.('\(action)',\(value))") { [weak self] result, _ in
            guard let self, self.active, !success.isEmpty else { return }
            if action == "fast" && !self.fast { return }
            if result as? Bool == true { self.show(success,icon,pinned:action == "fast") }
            else { self.show("Недоступно для этого видео","info.circle") }
        }
    }
    func gestureRecognizerShouldBegin(_ gestureRecognizer:UIGestureRecognizer) -> Bool {
        if let edge = gestureRecognizer as? UIScreenEdgePanGestureRecognizer {
            guard mayNavigate, !changingTab, let web = client?.web else { return false }
            let v = edge.velocity(in:web)
            let sign:CGFloat = edge === homeEdge ? 1 : -1
            return (edge === homeEdge || web.canGoForward) && sign * v.x > abs(v.y)*1.3
        }
        guard active, gestures, !menu, !locked, !UIAccessibility.isVoiceOverRunning,
              let web = client?.web, web.inlineLandscapeLayout, web.bounds.width > web.bounds.height else { return false }
        let p = gestureRecognizer.location(in:web)
        let x = p.x / web.bounds.width, y = p.y / web.bounds.height
        guard y > 0.19 && y < 0.77 && x > 0.055 && x < 0.945 else { return false }
        if gestureRecognizer === pinch { return client?.canResizeVideo == true }
        if gestureRecognizer === pan {
            let v = pan.velocity(in:web)
            return (x < 0.33 || x > 0.67) && abs(v.y) > 1.6 * abs(v.x)
        }
        if gestureRecognizer === taps { return x < 0.38 || x > 0.62 }
        return true
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        gestureRecognizer === hold || gestureRecognizer === pinch
    }
    private func pulse() {
        if haptics { feedback.impactOccurred(intensity:0.65) }
    }
    @objc private func handle(_ gesture:UIGestureRecognizer) {
        if let edge = gesture as? UIScreenEdgePanGestureRecognizer { edgeSwipe(edge); return }
        guard let web = client?.web else { return }
        let state = gesture.state
        if gesture === hold {
            if state == .began {
                fast = true; pulse()
                send("fast",success:"2×",icon:"forward.fill")
            } else if [.ended,.failed,.cancelled].contains(state) { finishSpeed() }
        } else if gesture === taps && state == .ended {
            let rewind = taps.location(in:web).x < web.bounds.midX
            pulse()
            send("seek",rewind ? -10 : 10,success:rewind ? "−10 с" : "+10 с",icon:rewind ? "gobackward.10" : "goforward.10")
        } else if gesture === pinch && state == .ended && abs(pinch.scale-1) > 0.1 {
            let mode: WilyDisplayMode = pinch.scale > 1 ? .fill : .fit
            client?.resizeVideo(mode)
            pulse(); show(mode.label,"arrow.up.left.and.arrow.down.right")
        } else if gesture === pan {
            if state == .began {
                left = pan.location(in:web).x < web.bounds.midX
                initial = left ? UIScreen.main.brightness : CGFloat(AVAudioSession.sharedInstance().outputVolume)
                if left && brightness == nil { brightness = initial }
                pulse()
            }
            if state == .began || state == .changed {
                let fraction = initial - pan.translation(in:web).y / max(1,web.bounds.height * 0.68)
                let value = min(1,max(left ? 0.03 : 0,fraction))
                if left { UIScreen.main.brightness = value }
                else if let slider, slider.isEnabled {
                    slider.setValue(Float(value),animated:false)
                    slider.sendActions(for:.valueChanged)
                } else { show("Используй кнопки громкости","speaker.wave.2"); return }
                let percent = Int((value * 100).rounded())
                if hint != "\(percent)%" {
                    show("\(percent)%",left ? "sun.max.fill" : "speaker.wave.2.fill",pinned:true,amount:Double(value))
                }
            } else { hideSoon() }
        }
    }
    private func finishSpeed() {
        if fast { fast = false; send("normal"); hideSoon() }
    }
    func show(_ title:String,_ icon:String,pinned:Bool = false,amount:Double? = nil) {
        dismissHint?.cancel()
        symbol = icon; level = amount; hint = title
        if !pinned { hideSoon() }
    }
    private func hideSoon() {
        dismissHint?.cancel()
        dismissHint = Task { [weak self] in
            try? await Task.sleep(nanoseconds:950_000_000)
            guard !Task.isCancelled else { return }
            self?.hint = ""
        }
    }
    func openMenu() { finishSpeed(); pulse(); menu = true }
    func lock(_ value:Bool) { locked = value; menu = false; pulse() }
    func hidePiPButton() {
        pipHideTask?.cancel()
        pipButtonVisible = false
    }
    func revealPiPButton() {
        guard active, !locked, !menu, client?.web.inlineLandscapeLayout == true else { return }
        pipHideTask?.cancel()
        pipButtonVisible = true
        guard !UIAccessibility.isVoiceOverRunning else { return }
        pipHideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds:4_000_000_000)
            guard !Task.isCancelled else { return }
            self?.pipButtonVisible = false
        }
    }
    func pip() {
        hidePiPButton()
        menu = false
        pulse()
        send("pip")
    }
    func timer(_ minutes:Int) {
        sleepJob?.cancel()
        endOfEpisode = minutes == -1
        deadline = minutes > 0 ? Date().addingTimeInterval(Double(minutes*60)) : nil
        send("timer",minutes)
        if minutes > 0 {
            sleepJob = Task { [weak self] in
                try? await Task.sleep(nanoseconds:UInt64(minutes) * 60_000_000_000)
                guard !Task.isCancelled, self?.deadline != nil else { return }
                self?.send("pause")
                self?.notice("sleep")
            }
        }
    }
    func notice(_ value:String) {
        if value == "pipReveal" { revealPiPButton(); return }
        if value == "sleep" {
            sleepJob?.cancel(); deadline = nil; endOfEpisode = false; locked = false
            client?.web.pauseAllMediaPlayback(completionHandler:nil)
            show("Таймер сна","moon.fill")
        } else {
            switch value {
            case "pipRequest": pipStatus = "Запрос отправлен, открытие не подтверждено"
            case "pipOpen": pipStatus = "Открытие подтверждено"
            case "pipDisabled": pipStatus = "Для видео отключён мини-плеер"
            case "pipMissing": pipStatus = "Нет активного видео"
            case "pipDenied": pipStatus = "WebKit отклонил запрос"
            case "pipFailed": pipStatus = "Плеер не подтвердил открытие"
            default: return
            }
            if value == "pipOpen" && UIApplication.shared.applicationState == .active {
                show("Мини-плеер","pip.enter")
            } else if ["pipDisabled","pipDenied","pipFailed","pipMissing"].contains(value) && UIApplication.shared.applicationState == .active {
                show(pipStatus,"pip")
            }
        }
    }
    func phase(_ phase:ScenePhase) {
        if phase == .active { revealPiPButton() } else { hidePiPButton() }
        if phase != .active { finishSpeed(); restoreBrightness() }
        else if let deadline, Date() >= deadline { send("pause"); notice("sleep") }
    }
    private func restoreBrightness() {
        if let brightness { UIScreen.main.brightness = brightness; self.brightness = nil }
    }
    func playback(_ playing:Bool) {
        active = playing
        edgeProgress = 0
        homeEdge.isEnabled = !playing
        forwardEdge.isEnabled = !playing
        monitor?.cancel(); monitor = nil; previousPath = nil
        if !playing {
            finishSpeed(); restoreBrightness()
            locked = false; hint = ""
            if endOfEpisode { timer(0) }
            return
        }
        try? AVAudioSession.sharedInstance().setCategory(.playback,mode:.moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        let pathMonitor = NWPathMonitor()
        monitor = pathMonitor
        pathMonitor.pathUpdateHandler = { [weak self,weak pathMonitor] path in
            let key = path.status != .satisfied ? "offline" : (path.usesInterfaceType(.wifi) ? "wifi" : "other")
            Task { @MainActor in
                guard let self, let pathMonitor, self.monitor === pathMonitor else { return }
                if let previous = self.previousPath, previous != key, key != "offline" { self.send("network") }
                self.previousPath = key
            }
        }
        pathMonitor.start(queue:DispatchQueue(label:"studio.sidex.network"))
    }
}

private struct CinemaOverlay: View {
    @ObservedObject var tools: CinemaTools
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var revealUnlock = false
    @State private var unlockTask: Task<Void,Never>?
    private var transition: AnyTransition {
        reduced ? .opacity : .scale(scale:0.91).combined(with:.opacity)
    }
    private func reveal() {
        revealUnlock = true
        unlockTask?.cancel()
        unlockTask = Task {
            try? await Task.sleep(nanoseconds:2700_000_000)
            if !Task.isCancelled { revealUnlock = false }
        }
    }
    var body: some View {
        ZStack {
            if tools.edgeProgress > 0 && !tools.active {
                Image(systemName:"chevron.left").font(.headline.weight(.bold)).foregroundStyle(.white)
                    .frame(width:40,height:40).background(.ultraThinMaterial,in:Circle())
                    .offset(x:reduced ? 8 : -36+tools.edgeProgress*52)
                    .opacity(Double(tools.edgeProgress))
                    .frame(maxWidth:.infinity,alignment:.leading)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            if tools.pipButtonVisible && tools.active && !tools.locked && !tools.menu {
                Button { tools.pip() } label: {
                    Image(systemName:"pip.enter")
                        .font(.system(size:21,weight:.semibold))
                        .foregroundStyle(.white)
                        .frame(width:46,height:46)
                        .background(.black.opacity(0.58),in:Circle())
                        .overlay(Circle().stroke(.white.opacity(0.2),lineWidth:1))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Картинка в картинке")
                .accessibilityIdentifier("sidex-pip")
                .padding(.top,12).padding(.trailing,66)
                .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topTrailing)
                .transition(transition)
            }
            if tools.locked {
                Color.black.opacity(0.001).ignoresSafeArea().contentShape(Rectangle())
                    .onTapGesture { reveal() }.onLongPressGesture { tools.lock(false) }
                    .accessibilityLabel("Экран заблокирован").accessibilityAction { tools.lock(false) }
                if revealUnlock {
                    Button { tools.lock(false) } label: {
                        Label("Разблокировать",systemImage:"lock.open.fill")
                            .padding().background(.ultraThinMaterial,in:Capsule())
                    }.tint(.white).transition(transition)
                }
            }
            if !tools.hint.isEmpty && !tools.locked {
                HStack(spacing:10) {
                    Image(systemName:tools.symbol)
                    if let level = tools.level {
                        ProgressView(value:level).frame(width:90).tint(.white)
                    }
                    Text(tools.hint).monospacedDigit()
                }.font(.subheadline.bold()).padding(.horizontal,18).padding(.vertical,12)
                    .background(.ultraThinMaterial,in:Capsule())
                    .overlay(Capsule().stroke(.white.opacity(0.15),lineWidth:0.5))
                    .allowsHitTesting(false).transition(transition)
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
         .animation(reduced ? .easeOut(duration:0.12) : .spring(response:0.31,dampingFraction:0.86),value:tools.hint.isEmpty)
         .animation(.easeInOut(duration:0.18),value:revealUnlock)
         .animation(.easeOut(duration:0.2),value:tools.pipButtonVisible)
         .onChange(of:tools.locked) { value in if value { reveal() } else { revealUnlock = false } }
         .sheet(isPresented:$tools.menu) { CinemaPreferences(tools:tools).presentationDragIndicator(.visible) }
    }
}

private struct CinemaPreferences: View {
    @ObservedObject var tools: CinemaTools
    var body: some View {
        NavigationStack {
            List {
                if tools.active {
                    Section {
                        Button { tools.lock(true) } label: { Label("Заблокировать касания",systemImage:"lock.fill") }
                        Button { tools.pip() } label: { Label("Картинка в картинке",systemImage:"pip.enter") }
                    }
                }
                if tools.active { UltraPanel(tools:tools) }
                if !tools.pipStatus.isEmpty {
                    Section("Последний запуск мини-плеера") { Text(tools.pipStatus).font(.footnote) }
                }
                Section("Таймер сна") {
                    if let deadline = tools.deadline { Text("Пауза в \(deadline,style:.time)") }
                    if tools.endOfEpisode { Text("До конца текущего видео") }
                    HStack {
                        ForEach([15,30,60],id:\.self) { m in
                            Button("\(m) мин") { tools.timer(m) }.buttonStyle(.bordered)
                        }
                    }
                    if tools.active { Button("До конца серии") { tools.timer(-1) } }
                    if tools.deadline != nil || tools.endOfEpisode { Button("Отключить",role:.destructive) { tools.timer(0) } }
                }
                Section {
                    Toggle("Жесты плеера",isOn:$tools.gestures)
                    Toggle("Тактильный отклик",isOn:$tools.haptics)
                } footer: {
                    Text("В плеере Wily проведи вверх или вниз слева для яркости, справа для громкости. Двойной тап сбоку перематывает на 10 секунд. Удержание ускоряет до 2×. Разведи пальцы для заполнения экрана. Сведи, чтобы вернуть весь кадр.")
                }
            }.scrollContentBackground(.hidden).background(.ultraThinMaterial)
             .navigationTitle("SIDEX Cinema").navigationBarTitleDisplayMode(.inline)
             .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Готово") { tools.menu = false } } }
        }.tint(.mint).preferredColorScheme(.dark)
    }
}


// Expose only the UHD renditions of a clear master playlist. AVFoundation
// still fetches the original media, subtitle and audio playlists over HTTPS.
private final class UHDMaster: NSObject, AVAssetResourceLoaderDelegate {
    private let payload: Data
    private let address = URL(string:"sidex-uhd://local/\(UUID().uuidString)/master.m3u8")!
    private let queue = DispatchQueue(label:"studio.sidex.uhd.master")
    init?(_ text:String, base:URL, mediaPlaylist:Bool = false) {
        guard text.utf8.count <= 1048576, text.hasPrefix("#EXTM3U"),
              !text.contains("#EXT-X-SESSION-KEY:"), !text.contains("#EXT-X-KEY:"),
              !text.contains("#EXT-X-DEFINE:"), !text.contains("#EXT-X-CONTENT-STEERING:") else { return nil }
        func resolve(_ raw:String) -> String? {
            guard let url = URL(string:raw,relativeTo:base)?.absoluteURL,
                  SiteAddress.https(url.absoluteString) != nil else { return nil }
            return url.absoluteString
        }
        if mediaPlaylist {
            guard text.contains("#EXT-X-ENDLIST"), text.contains("#EXTINF:"),
                  !text.contains("#EXT-X-STREAM-INF:"), !text.contains("#EXT-X-I-FRAMES-ONLY"),
                  !text.contains("#EXT-X-PART:"), !text.contains("#EXT-X-PRELOAD-HINT:") else { return nil }
        }
        var result = ["#EXTM3U"], pending:String?, found = false
        for line in text.components(separatedBy:.newlines) {
            let tag = line.trimmingCharacters(in:.whitespaces)
            if tag.isEmpty || tag == "#EXTM3U" { continue }
            if mediaPlaylist {
                if tag.hasPrefix("#EXT-X-MAP:") {
                    guard let marker = tag.range(of:"URI=\""),
                          let end = tag[marker.upperBound...].firstIndex(of:"\""),
                          let absolute = resolve(String(tag[marker.upperBound..<end])) else { return nil }
                    var value = tag
                    value.replaceSubrange(marker.upperBound..<end,with:absolute)
                    result.append(value)
                } else if tag.hasPrefix("#") {
                    if tag.contains("URI=") { return nil }
                    result.append(tag)
                } else {
                    guard let absolute = resolve(tag) else { return nil }
                    result.append(absolute)
                    found = true
                }
                continue
            }
            if tag.hasPrefix("#EXT-X-STREAM-INF:") {
                pending = tag
            } else if tag.hasPrefix("#EXT-X-MEDIA:") {
                var value = tag
                if let marker = tag.range(of:"URI=\"") {
                    let begin = marker.upperBound
                    guard let end = tag[begin...].firstIndex(of:"\""),
                          let raw = resolve(String(tag[begin..<end])) else { return nil }
                    value.replaceSubrange(begin..<end,with:raw)
                }
                result.append(value)
            } else if tag.hasPrefix("#EXT-X-VERSION:") || tag == "#EXT-X-INDEPENDENT-SEGMENTS" {
                result.append(tag)
            } else if !tag.hasPrefix("#") {
                guard let attributes = pending else { return nil }
                pending = nil
                guard let marker = attributes.range(of:"RESOLUTION=") else { continue }
                let dims = attributes[marker.upperBound...].prefix { $0 != "," }.split(separator:"x")
                guard dims.count == 2, let w = Int(dims[0]),let h = Int(dims[1]),
                      w >= 3840, h >= 1440, let media = resolve(tag) else { continue }
                result += [attributes,media]
                found = true
            }
        }
        guard found else { return nil }
        payload = Data((result.joined(separator:"\n")+"\n").utf8)
        super.init()
    }

#if DEBUG && targetEnvironment(simulator)
    var sampleVariant: URL? {
        String(decoding:payload,as:UTF8.self).components(separatedBy:.newlines)
            .first(where:{ $0.hasPrefix("https://") }).flatMap { URL(string:$0) }
    }
#endif
    func makeAsset() -> AVURLAsset {
        let asset = AVURLAsset(url:address)
        asset.resourceLoader.setDelegate(self,queue:queue)
        return asset
    }

    func resourceLoader(_ resourceLoader:AVAssetResourceLoader,shouldWaitForLoadingOfRequestedResource request:AVAssetResourceLoadingRequest) -> Bool {
        guard request.request.url == address else { return false }
        if let info = request.contentInformationRequest {
            info.contentType = "public.m3u-playlist"
            info.contentLength = Int64(payload.count)
            info.isByteRangeAccessSupported = true
        }
        if let data = request.dataRequest {
            let start = Int(data.currentOffset)
            guard start >= 0 && start <= payload.count else { return false }
            let length = data.requestsAllDataToEndOfResource ? payload.count-start : min(payload.count-start,data.requestedLength)
            guard length >= 0 else { return false }
            data.respond(with:payload.subdata(in:start..<(start+length)))
        }
        request.finishLoading()
        return true
    }
}

// Validate the media dimensions before interrupting the web player.
@MainActor private final class UltraCheck: ObservableObject {
    @Published var report = ""
    @Published var busy = false
    @Published var session: UltraSession?
    private var probe: Task<Void,Never>?
    private var watchdog: Task<Void,Never>?
    private var asset: AVURLAsset?
    private var ticket = UUID()
    private var source: URL?
    private var parent: URL?
    private var selectedMaster: UHDMaster?
    private var checkedDuration = 0.0
    private struct Result {
        var label: String
        var size: CGSize = .zero
        var playable = false
        var adaptive = false
    }

    private func test(_ url:URL, match:Bool, key:UUID, master:UHDMaster? = nil) async -> Result {
        let media = master?.makeAsset() ?? AVURLAsset(url:url)
        asset = media
        let item = AVPlayerItem(asset:media)
        item.preferredForwardBufferDuration = 1
        let player = AVPlayer()
        player.isMuted = true
        player.replaceCurrentItem(with:item)
        defer { player.replaceCurrentItem(with:nil) }
        let start = ProcessInfo.processInfo.systemUptime
        func elapsed() -> Double { ProcessInfo.processInfo.systemUptime - start }
        func failure() -> Result {
            let events = item.errorLog()?.events ?? []
            if let http = events.reversed().map({$0.errorStatusCode}).first(where:{(400...599).contains($0)}) {
                return Result(label:"HTTP \(http)")
            }
            var error = (item.error ?? player.error) as NSError?
            var codes = [Int]()
            for _ in 0..<5 {
                guard let e = error else { break }
                if !codes.contains(e.code) { codes.append(e.code) }
                error = e.userInfo[NSUnderlyingErrorKey] as? NSError
            }
            if let code = events.last?.errorStatusCode, code != 0 && !codes.contains(code) { codes.append(code) }
            guard !codes.isEmpty else { return Result(label:"нет ответа за 8 с") }
            let reason: String
            switch codes.last {
            case -11828: reason = "формат не распознан"
            case -11833: reason = "нет декодера"
            case -11835: reason = "защищённое видео"
            case -1001: reason = "тайм-аут сети"
            case -1009: reason = "соединение отсутствует"
            case -1003,-1004: reason = "сервер недоступен"
            case -1200,-1202: reason = "ошибка TLS"
            default: reason = "AVPlayer"
            }
            return Result(label:reason + " (" + codes.map{ String($0) }.joined(separator:" → ") + ")")
        }
        let limit = Task {
            try? await Task.sleep(nanoseconds:8_000_000_000)
            if !Task.isCancelled { media.cancelLoading() }
        }
        defer { limit.cancel() }
        while item.status == .unknown && elapsed() < 8 && ticket == key && !Task.isCancelled {
            try? await Task.sleep(nanoseconds:120_000_000)
        }
        guard ticket == key, !Task.isCancelled, item.status == .readyToPlay else { return failure() }
        var duration = item.duration.seconds
        if !duration.isFinite, let d = try? await media.load(.duration) { duration = d.seconds }
        if match && (!duration.isFinite || checkedDuration < 180) { return Result(label:"неизвестная длительность") }
        if checkedDuration > 0 && duration.isFinite && abs(duration-checkedDuration)>5 {
            return Result(label:"другая длительность")
        }
        let variants = (try? await media.load(.variants)) ?? []
        var sizes = variants.compactMap { $0.videoAttributes?.presentationSize }
        func hasAudio() -> Bool { item.tracks.contains { $0.assetTrack?.mediaType == .audio } }
        if sizes.isEmpty && item.presentationSize.width == 0,
           let track = try? await media.loadTracks(withMediaType:.video).first,
           let size = try? await track.load(.naturalSize) { sizes.append(size) }
        while sizes.isEmpty && item.presentationSize.width == 0 && elapsed() < 5 &&
              ticket == key && !Task.isCancelled && item.status == .readyToPlay {
            try? await Task.sleep(nanoseconds:120_000_000)
        }
        sizes.append(item.presentationSize)
        if item.status == .failed { return failure() }
        guard let size = sizes.filter({ $0.width > 0 && $0.height > 0 && $0.width < 65536 && $0.height < 65536 })
                .max(by:{ $0.width < $1.width }) else {
            return Result(label:hasAudio() ? "только звук" : "размер видео не определён")
        }
        let dims = "\(Int(size.width))×\(Int(size.height))"
        if size.width < 3840 || size.height < 1440 { return Result(label:dims,size:size) }
        if !hasAudio() {
            let group = try? await media.loadMediaSelectionGroup(for:.audible)
            let audio = try? await media.loadTracks(withMediaType:.audio)
            if !hasAudio() && group?.options.isEmpty != false && audio?.isEmpty != false {
                return Result(label:dims + " · звук не подтверждён",size:size)
            }
        }
        return Result(label:dims + " · есть звук",size:size,playable:true,adaptive:variants.count>1)
    }

#if DEBUG && targetEnvironment(simulator)
    func sample(_ url:URL) async -> String {
        guard let (data,response) = try? await URLSession.shared.data(for:URLRequest(url:url,timeoutInterval:6)),
              let master = UHDMaster(String(decoding:data,as:UTF8.self),base:response.url ?? url) else {
            return "CHECK Apple UHD playlist unavailable"
        }
        defer { withExtendedLifetime(master) {} }
        let result = await test(url,match:false,key:ticket,master:master)
        var message = (result.playable ? "PASS" : "CHECK") + " Apple UHD master " + result.label
        if let branch = master.sampleVariant,
           let (child,origin) = try? await URLSession.shared.data(for:URLRequest(url:branch,timeoutInterval:6)),
           let media = UHDMaster(String(decoding:child,as:UTF8.self),base:origin.url ?? branch,mediaPlaylist:true) {
            let single = await test(branch,match:false,key:ticket,master:media)
            message += " · VOD " + single.label
        } else { message += " · VOD unavailable" }
        let player = AVPlayer(playerItem:AVPlayerItem(asset:master.makeAsset()))
        player.isMuted = true
        player.play()
        defer { player.pause() }
        for _ in 0..<90 {
            if let item = player.currentItem, item.status == .failed {
                return message + " · error " + String((item.error as NSError?)?.code ?? 0)
            }
            if let item = player.currentItem, player.currentTime().seconds > 1 && item.presentationSize.width>0 {
                message += " · playback \(Int(item.presentationSize.width))×\(Int(item.presentationSize.height))"
                return message
            }
            try? await Task.sleep(nanoseconds:120_000_000)
        }
        return message + " · no playback"
    }
#endif
    private func manifest(_ url:URL, web:WKWebView) async -> [String:Any] {
        guard url.pathExtension.lowercased() != "mp4" else { return [:] }
        let value = try? await web.callAsyncJavaScript("return await window.sidexManifest(raw)",
            arguments:["raw":url.absoluteString],in:nil,in:.page)
        return value as? [String:Any] ?? [:]
    }


    func cancel() {
        ticket = UUID()
        probe?.cancel(); watchdog?.cancel(); asset?.cancelLoading()
        asset = nil; busy = false
    }

    private func read(_ web: WKWebView) async -> [String:Any]? {
        (try? await web.evaluateJavaScript("window.sidexQuality?.()")) as? [String:Any]
    }

    private func candidates(_ info:[String:Any]) -> [URL] {
        guard info["protectedMedia"] as? Bool != true else { return [] }
        var result = [URL]()
        let direct = info["urls"] as? [String] ?? []
        let lists = info["lists"] as? [String] ?? []
        for raw in Array(direct.prefix(4)) + Array(lists.prefix(6)) {
            guard let url = SiteAddress.https(raw), !result.contains(url) else { continue }
            result.append(url)
            if result.count == 6 { break }
        }
        return result
    }

    func inspect(_ web: WKWebView) {
        cancel()
        busy = true; report = "Проверяю видео…"; source = nil
        let key = ticket
        watchdog = Task { [weak self] in
            try? await Task.sleep(nanoseconds:36_000_000_000)
            guard !Task.isCancelled, let self, self.ticket == key else { return }
            self.cancel()
            self.report += "\nВремя проверки истекло. Можно повторить."
        }
        probe = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.ticket == key { self.busy = false; self.watchdog?.cancel(); self.asset = nil }
            }
            let data = await self.read(web)
            guard self.ticket == key else { return }
            guard let info = data else { self.report = "Сначала запусти фильм в Wily."; return }
            let width = info["width"] as? Int ?? 0, height = info["height"] as? Int ?? 0
            self.checkedDuration = info["duration"] as? Double ?? 0
            let blob = (info["kind"] as? String) == "blob"
            let flags = info["codecs"] as? [Bool] ?? []
            let names = zip(["HEVC","HEVC 10 бит","AV1"],flags).compactMap { $0.1 ? $0.0 : nil }
            var detail = "Кадр Wily  \(width)×\(height)" + (blob ? " · blob" : "")
            detail += "\nWebKit заявляет поддержку — " + (names.isEmpty ? "нет данных" : names.joined(separator:", "))
            switch info["error"] as? Int ?? -1 {
            case 1: detail += "\nЗагрузка прервана"
            case 2: detail += "\nОшибка сети"
            case 3: detail += "\nОшибка декодирования"
            case 4: detail += "\nИсточник или формат не поддерживается"
            default: break
            }
            if info["protectedMedia"] as? Bool == true {
                self.report = detail + "\nЗащищённое видео. Используй плеер Wily."; return
            }
            if blob {
                let count = (info["lists"] as? [String] ?? []).count
                detail += "\nHLS и MP4 за 90 с — \(count)"
                if info["dash"] as? Bool == true { detail += " · замечен DASH" }
                if info["chunks"] as? Bool == true { detail += " · есть фрагменты" }
            }
            let urls = self.candidates(info)
            guard !urls.isEmpty else {
                self.report = detail + (blob ? "\nНе вижу подходящего плейлиста. Выбери 4K в Wily и сразу повтори проверку." : "\nНет доступной прямой HTTPS-ссылки.")
                return
            }
            var best = CGSize.zero
            for (index,url) in urls.enumerated() {
                guard self.ticket == key else { return }
                self.report = detail + "\nПроверяю источник \(index+1) из \(urls.count)…"
                let list = await self.manifest(url,web:web)
                guard self.ticket == key else { return }
                let row = "\n№\(index+1) "
                if list["encrypted"] as? Bool == true { detail += row + "шифрованный HLS"; continue }
                var header = url.pathExtension.lowercased() == "mp4" ? "MP4 · " : ""
                if let vod = list["vod"] as? Bool {
                    header = !vod ? "HLS live · " : (list["mapped"] as? Bool == true ? "HLS fMP4 · " : "HLS VOD · ")
                } else if list["readFailed"] as? Bool == true { header = "WebKit не прочитал список · " }
                else if list["oversize"] as? Bool == true { header = "список > 1 МБ · " }
                if let w = list["width"] as? Int, let h = list["height"] as? Int, w>0 {
                    header = "HLS до \(w)×\(h) · "
                } else if let code = list["http"] as? Int { header = "HTTP \(code) · " }
                var attempts: [(URL,UHDMaster?)] = [(url,nil)]
                if let raw = list["fixed"] as? String, let fixed = SiteAddress.https(raw), fixed != url {
                    attempts.insert((fixed,nil),at:0)
                }
                if let text = list["master"] as? String, let raw = list["base"] as? String,
                   let base = SiteAddress.https(raw), let filtered = UHDMaster(text,base:base) {
                    attempts.insert((url,filtered),at:0)
                }
                if let text = list["media"] as? String, let raw = list["base"] as? String,
                   let base = SiteAddress.https(raw), let copy = UHDMaster(text,base:base,mediaPlaylist:true) {
                    attempts.append((url,copy))
                }
                var labels = [String]()
                for (attempt,master) in attempts {
                    let result = await self.test(attempt,match:blob,key:key,master:master)
                    guard self.ticket == key else { return }
                    if !labels.contains(result.label) { labels.append(result.label) }
                    if master == nil && attempt == url && result.size.width > 0 && !result.playable {
                        if result.size.width > best.width { best = result.size }
                        break
                    }
                    if result.size.width > best.width { best = result.size }
                    if result.playable {
                        self.selectedMaster = master
                        self.source = attempt
                        self.parent = url
                        self.report = detail + row + header + result.label +
                            (master != nil ? "\nТолько UHD · звук из исходного плейлиста" : result.adaptive ? "\nКачество HLS зависит от сети." : "\nДоступна отдельная дорожка UHD.")
                        return
                    }
                }
                detail += row + header + labels.joined(separator:" / ")
                self.report = detail
            }
            if best.width > 0 { detail += "\nМаксимум из проверенных — \(Int(best.width))×\(Int(best.height))" }
            self.report = detail + "\nПоток 4K со звуком не подтверждён."
        }
    }

    var available: Bool { source != nil && !busy }
    func open(_ web:WKWebView) async {
        guard let source, let parent, !busy, session == nil else { return }
        busy = true
        defer { busy = false }
        let key = ticket
        guard let info = await read(web), ticket == key, candidates(info).contains(parent),
              abs((info["duration"] as? Double ?? 0)-checkedDuration)<5,
              let seconds = (try? await web.evaluateJavaScript("window.sidexHandoff('take')")) as? Double else {
            report = "Поток изменился. Повтори проверку."; self.source = nil; return
        }
        if ticket != key {
            web.evaluateJavaScript("window.sidexHandoff('return')",completionHandler:nil)
            return
        }
        session = UltraSession(url:source,offset:seconds,web:web,master:selectedMaster)
    }
}

@MainActor private final class UltraSession: Identifiable {
    let id = UUID()
    let player: AVPlayer
    private weak var web: WKWebView?
    let offset: Double
    private let master: UHDMaster?
    init(url:URL,offset:Double,web:WKWebView,master:UHDMaster?) {
        self.master = master
        self.web = web; self.offset = offset
        player = AVPlayer(playerItem:AVPlayerItem(asset:master?.makeAsset() ?? AVURLAsset(url:url)))
    }
    func finish() {
        let t = player.currentTime().seconds
        player.pause()
        let seconds = t.isFinite && t > 0 && player.currentItem?.status == .readyToPlay ? t : offset
        web?.evaluateJavaScript("window.sidexHandoff?.('return',\(seconds))",completionHandler:nil)
        web = nil
    }
}

private struct UltraPlayer: View {
    let session: UltraSession
    @Environment(\.dismiss) private var dismiss
    @State private var status = "Загружаю видео…"
    var body: some View {
        VStack(spacing:0) {
            HStack {
                Button("Назад в Wily") { dismiss() }
                Spacer()
                Text(status).font(.footnote.monospacedDigit())
            }.padding(.horizontal).frame(height:42)
            VideoPlayer(player:session.player)
        }.background(Color.black.ignoresSafeArea())
        .task {
            let player = session.player
            var started = false, ticks = 0
            while !Task.isCancelled {
                guard let item = player.currentItem, item.status != .failed else {
                    status = "Источник недоступен"; return
                }
                if !started && item.status == .readyToPlay {
                    started = true
                    if session.offset > 0 { _ = await player.seek(to:CMTime(seconds:session.offset,preferredTimescale:600)) }
                    guard !Task.isCancelled else { return }
                    player.play()
                }
                let size = item.presentationSize
                if size.width > 0 && size.height > 0 {
                    status = "AVPlayer  \(Int(size.width))×\(Int(size.height))"
                } else if ticks >= 30 { status = "Нет кадра. Можно вернуться в Wily" }
                ticks += 1
                try? await Task.sleep(nanoseconds:500_000_000)
            }
        }
        .onDisappear { session.finish() }
    }
}

private struct UltraPanel: View {
    @ObservedObject var tools: CinemaTools
    @StateObject private var check = UltraCheck()
    var body: some View {
        Section("4K · Проверка потока") {
            if tools.deadline != nil || tools.endOfEpisode { Text("Для открытия в AVPlayer отключи таймер сна.").font(.footnote) }
            if check.busy {
                HStack { ProgressView(); Button("Отменить") { check.cancel() } }
            } else {
                Button("Проверить 4K") { if let web = tools.client?.web { check.inspect(web) } }
            }
            if !check.report.isEmpty { Text(check.report).font(.footnote).textSelection(.enabled) }
            if check.available && tools.deadline == nil && !tools.endOfEpisode {
                Button("Открыть в AVPlayer") {
                    if let web = tools.client?.web { Task { await check.open(web) } }
                }
            }
        }
        .onChange(of:tools.deadline) { value in
            if value == nil { check.session?.player.pause() }
        }
        .fullScreenCover(item:$check.session) { session in UltraPlayer(session:session) }
        .onDisappear { if check.session == nil { check.cancel() } }
    }
}
