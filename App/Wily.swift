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

private struct WilyDisplayControlTiming: Equatable {
    let landscape: Bool
    let controlsAvailable: Bool
    let playing: Bool
    let pinned: Bool
    let reveal: UInt

    var canAutoHide: Bool { landscape && controlsAvailable && playing && !pinned }
    func showsButton(_ revealed: Bool) -> Bool {
        landscape && controlsAvailable && (revealed || !canAutoHide)
    }
}

struct PlayerHome: View {
    @EnvironmentObject private var library: Library
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var chooseDisplay = false
    @State private var showDisplayGeometry = false
    @State private var displayControlsRevealed = true
    @State private var displayGeometry = ""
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
        }
        // A transparent overlay only positions the native button; the tap
        // that reveals it is simultaneous on WKWebView, not intercepted here.
        .overlay(alignment:.bottom) {
            GeometryReader { geometry in
                let timing = WilyDisplayControlTiming(
                    landscape:geometry.size.width > geometry.size.height,
                    controlsAvailable:!intro && !client.libraryVisible,
                    playing:client.playing,
                    pinned:voiceOver || chooseDisplay || showDisplayGeometry,
                    reveal:client.displayReveal)
                ZStack(alignment:.bottom) {
                    Color.clear.allowsHitTesting(false).accessibilityHidden(true)
                    if timing.showsButton(displayControlsRevealed) {
                        Button { chooseDisplay = true } label: {
                            Label("Размер SIDEX",systemImage:"arrow.up.left.and.arrow.down.right")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal,13)
                                .frame(minHeight:44)
                                .foregroundStyle(.white)
                                .background(.black.opacity(0.82),in:Capsule())
                                .overlay(Capsule().strokeBorder(.white.opacity(0.36),lineWidth:1))
                        }.buttonStyle(.plain)
                         .accessibilityIdentifier("wily-sidex-display")
                         .accessibilityValue(client.displayMode?.label ?? "Диагностика")
                         .padding(.bottom,max(6,geometry.safeAreaInsets.bottom + 5))
                         .transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : .easeInOut(duration:0.18),value:displayControlsRevealed)
                .task(id:timing) {
                    guard !Task.isCancelled else { return }
                    displayControlsRevealed = true
                    guard timing.canAutoHide else { return }
                    do { try await Task.sleep(nanoseconds:3_500_000_000) }
                    catch { return }
                    guard !Task.isCancelled else { return }
                    displayControlsRevealed = false
                }
            }
        }
        .statusBarHidden(intro || client.playing)
         .persistentSystemOverlays(client.playing ? .hidden : .automatic)
         .task {
            try? await Task.sleep(nanoseconds:1_180_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration:0.25)) { intro = false }
         }
         .onChange(of:phase) { value in
            if value == .active && !client.libraryVisible { CinemaOrientation.playback(client.playing) }
         }
         .confirmationDialog("Размер видео SIDEX",isPresented:$chooseDisplay,titleVisibility:.visible) {
            if client.canResizeVideo {
                ForEach(WilyDisplayMode.allCases,id:\.self) { mode in
                    Button(mode == client.displayMode ? "✓ " + mode.label : mode.label) { client.resizeVideo(mode) }
                }
            }
            if client.canResizeVideo, let mode = client.displayMode, mode != .original {
                if client.displayShift < 24 {
                    Button("Сдвинуть кадр ниже (+4 пт)") { client.shiftVideo(by:4) }
                }
                if client.displayShift > 0 {
                    Button("Сдвинуть кадр выше (−4 пт)") { client.shiftVideo(by:-4) }
                    Button("Сбросить сдвиг") { client.shiftVideo(by:0) }
                }
            }
            Button("Проверить границы видео") {
                client.readDisplayGeometry { geometry in
                    displayGeometry = geometry
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds:350_000_000)
                        if !client.libraryVisible { showDisplayGeometry = true }
                    }
                }
            }
            Button("Отмена",role:.cancel) {}
         } message: {
            Text(client.displayMenuMessage)
         }
         .alert("Границы видео",isPresented:$showDisplayGeometry) {
            Button("Закрыть",role:.cancel) {}
         } message: { Text(displayGeometry) }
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
        if message.name == "cinemaMode", let active = message.body as? Bool {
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

@MainActor private final class WilyClient: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, UIGestureRecognizerDelegate {
    let web: WilyWebView
    private let home = URL(string:"https://wily-app.com/")!
    @Published var busy = true
    @Published var playing = false
    @Published var libraryVisible = false
    @Published var issue: String?
    @Published private(set) var displayMode: WilyDisplayMode?
    @Published private(set) var displayReason: WilyDisplayReason? = .waiting
    @Published private(set) var displayShift = 0
    @Published private(set) var unavailableDisplay = false
    @Published private(set) var displayReveal: UInt = 0
    var canResizeVideo: Bool { playing && displayMode != nil && !unavailableDisplay }
    var displayMenuMessage: String {
        if !canResizeVideo { return (displayReason ?? .waiting).message }
        if displayShift > 0 { return "Сдвиг вниз: \(displayShift) пт. Сверху может появиться поле." }
        return "«Уместить» сохраняет весь кадр. Заполнение и сдвиг могут обрезать края."
    }
    private var deadline: Task<Void,Never>?
    private var started = false
    private lazy var displayTap: UITapGestureRecognizer = {
        let tap = UITapGestureRecognizer(target:self,action:#selector(revealDisplayControls(_:)))
        tap.cancelsTouchesInView = false
        tap.delaysTouchesBegan = false
        tap.delaysTouchesEnded = false
        tap.delegate = self
        return tap
    }()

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
      const stop = () => {
        clearTimeout(checkTimer);
        if (watcher) watcher.disconnect();
        current = null; requestedMode = "fit"; requestedShift = 0; restoreVideo(); publishSize(null); send(false);
      };
      const start = video => {
        if (!(video instanceof HTMLVideoElement)) return;
        const full = video.webkitDisplayingFullscreen || documentFullscreen();
        if (!full && (video.muted || video.videoWidth < video.videoHeight ||
            (Number.isFinite(video.duration) && video.duration < 180))) return;
        current = video; clearTimeout(checkTimer); checkTimer = null; send(true); updateInlineLayout(); scheduleSize();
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
          if (type === 'webkitpresentationmodechanged') updateInlineLayout();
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
        web.allowsBackForwardNavigationGestures = true
        let gesture = UILongPressGestureRecognizer(target:self,action:#selector(hold(_:)))
        gesture.numberOfTouchesRequired = 2
        gesture.minimumPressDuration = 0.8
        gesture.cancelsTouchesInView = false
        web.addGestureRecognizer(gesture)
        web.addGestureRecognizer(displayTap)
    }
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === displayTap else { return true }
        return playing && !libraryVisible && web.window?.windowScene?.interfaceOrientation.isLandscape == true
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        gestureRecognizer === displayTap || otherGestureRecognizer === displayTap
    }
    @objc private func revealDisplayControls(_ tap: UITapGestureRecognizer) {
        guard tap.state == .ended, gestureRecognizerShouldBegin(tap) else { return }
        displayReveal &+= 1
    }
    @objc private func hold(_ gesture:UILongPressGestureRecognizer) {
        if gesture.state == .began && !playing { showLibrary() }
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
            web.inlineLandscapeLayout = false
            return
        }
        guard playing, !libraryVisible else { return }
#if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["SIDEX_ROTATION_VIDEO"] != nil {
            web.inlineLandscapeLayout = true
            return
        }
#endif
        guard web.url?.scheme == "https",
              let host = web.url?.host, ["wily-app.com", "wily.to"].contains(host) else { return }
        web.inlineLandscapeLayout = true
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
        displayMode = mode
        displayShift = min(24,max(0,shift))
        unavailableDisplay = unavailable
        displayReason = reason
    }
    func setPlayback(_ active: Bool) {
        guard active != playing, !active || !libraryVisible else { return }
        playing = active
        if !active {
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
        try? text.write(to:dir.appendingPathComponent(active ? "landscape.txt" : "portrait.txt"),atomically:true,encoding:.utf8)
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
