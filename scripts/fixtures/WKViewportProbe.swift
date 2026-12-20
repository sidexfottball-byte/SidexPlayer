import UIKit
import WebKit

@main
final class ProbeAppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name:"Probe Scene", sessionRole:session.role)
        config.delegateClass = ProbeSceneDelegate.self
        return config
    }
}

final class ProbeSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene:scene)
        window.rootViewController = ProbeController()
        self.window = window
        window.makeKeyAndVisible()
    }
}

// Laboratory comparison only. No changes to the production app or any remote
// page. This allows checking if layout uses the public WKWebView safe-area getter.
final class ProbeWebView: WKWebView {
    var maskBottom = false
    override var safeAreaInsets: UIEdgeInsets {
        var result = super.safeAreaInsets
        if maskBottom { result.bottom = 0 }
        return result
    }
}

private struct Box: Codable {
    let x,y,w,h: Double
    init(_ rect: CGRect) {
        x = Double(rect.minX); y = Double(rect.minY)
        w = Double(rect.width); h = Double(rect.height)
    }
}
private struct Insets: Codable {
    let l,r,t,b: Double
    init(_ value: UIEdgeInsets) {
        l = Double(value.left); r = Double(value.right)
        t = Double(value.top); b = Double(value.bottom)
    }
}
private struct Page: Codable {
    let w,h,visible,scale,cssBottom: Double
    let token: String
    let hits: Int
    let media,exit,gear: DOMBox
}
private struct DOMBox: Codable { let x,y,w,h: Double }
private struct Step: Codable {
    let name: String
    let orientation: String
    let window,host,web: Box
    let safe,webSafe,adjusted,explicit: Insets
    let policy: Int
    let page: Page
    let controlsInsideSafeArea: Bool
    let appExitInsideSafeArea: Bool
    let inPageExitResponded: Bool
}
private struct Report: Codable {
    let os: String
    let steps: [Step]
    let baselineReproduced, maskedBottomExpanded, maskedBottomRestored: Bool
    let neverExpanded, neverSafeSidesExpanded, neverRestored: Bool
    let restoringEnumPreservedLaterMetaChoice, portraitRestored, samePageDuringComparisons: Bool
}

final class ProbeController: UIViewController, WKNavigationDelegate {
    private var web = ProbeWebView(frame:.zero, configuration:WKWebViewConfiguration())
    private let nativeExit = UIButton(type:.system)
    private var landscapeOnly = true
    private var useSafeSides = false
    private var alreadyStarted = false
    private var token = ""
    private var navigation: CheckedContinuation<Void, Error>?
    private var samples = [Step]()
    private var nativeHits = 0
    private let documents = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { landscapeOnly ? .landscapeRight : .portrait }
    override var preferredInterfaceOrientationForPresentation: UIInterfaceOrientation { landscapeOnly ? .landscapeRight : .portrait }
    override var prefersStatusBarHidden: Bool { true }
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        installCurrentWebView()
        nativeExit.translatesAutoresizingMaskIntoConstraints = false
        nativeExit.setTitle("Закрыть · test", for:.normal)
        nativeExit.setTitleColor(.white,for:.normal)
        nativeExit.backgroundColor = UIColor(red:0.16,green:0.08,blue:0.6,alpha:1)
        nativeExit.addTarget(self,action:#selector(nativeExitPressed),for:.touchUpInside)
        view.addSubview(nativeExit)
        NSLayoutConstraint.activate([
            nativeExit.centerXAnchor.constraint(equalTo:view.centerXAnchor),
            nativeExit.bottomAnchor.constraint(equalTo:view.safeAreaLayoutGuide.bottomAnchor,constant:-4),
            nativeExit.widthAnchor.constraint(equalToConstant:122),
            nativeExit.heightAnchor.constraint(equalToConstant:44)
        ])
    }
    private func installCurrentWebView() {
        web.navigationDelegate = self
        web.isOpaque = false
        web.backgroundColor = .black
        view.insertSubview(web,at:0)
    }
    @objc private func nativeExitPressed() { nativeHits += 1 }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        var bounds = view.bounds
        if useSafeSides {
            let safe = view.safeAreaInsets
            bounds = bounds.inset(by:UIEdgeInsets(top:0,left:safe.left,bottom:0,right:safe.right))
        }
        web.frame = bounds
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !alreadyStarted else { return }
        alreadyStarted = true
        Task { @MainActor in
            do { try await run() }
            catch { write(String(describing:error), to:"probe-error.txt") }
        }
    }
    private func wait(_ ms: UInt64) async {
        try? await Task.sleep(nanoseconds:ms * 1_000_000)
    }
    private func write(_ value: String, to: String) {
        try? value.write(to:documents.appendingPathComponent(to),atomically:true,encoding:.utf8)
    }
    private func writeJSON<T: Encodable>(_ value: T, to: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        try encoder.encode(value).write(to:documents.appendingPathComponent(to), options:.atomic)
    }
    private func requestOrientation(_ landscape: Bool) async throws {
        landscapeOnly = landscape
        guard let scene = view.window?.windowScene else { throw ProbeError.noWindow }
        setNeedsUpdateOfSupportedInterfaceOrientations()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations:landscape ? .landscapeRight : .portrait)) { error in
            NSLog("Probe orientation request: %@", String(describing:error))
        }
        for _ in 0..<24 {
            if scene.interfaceOrientation.isLandscape == landscape { return }
            await wait(125)
        }
        throw ProbeError.orientation
    }
    private func load(cover: Bool) async throws {
        token = UUID().uuidString
        let fit = cover ? ", viewport-fit=cover" : ", viewport-fit=auto"
        let html = """
        <!doctype html><meta name="viewport" content="width=device-width, initial-scale=1\(fit)">
        <style>
        html,body { margin:0; width:100%; height:100%; overflow:hidden; background:#000; }
        #media { position:fixed; inset:0; background:#157753; }
        #last { position:absolute; bottom:0; left:0; right:0; height:5px; background:#ff8a00; }
        button { position:fixed; min-width:62px; min-height:44px; color:#fff; background:#202020; }
        #exit { left:18px; bottom:24px; } #gear { right:16px; top:24px; }
        </style>
        <div id="media"><span id="last"></span></div><button id="exit">Exit</button><button id="gear">Gear</button>
        <script>
        let count = 0;
        document.getElementById('exit').addEventListener('click', () => count++);
        const read = id => {
          const r = document.getElementById(id).getBoundingClientRect();
          return {x:r.x,y:r.y,w:r.width,h:r.height};
        };
        window.probe = act => {
          if (act) document.getElementById('exit').click();
          const p=document.createElement('span');
          p.style.paddingBottom='env(safe-area-inset-bottom, 0px)';
          p.style.position='fixed'; p.style.visibility='hidden';
          document.body.appendChild(p);
          const cssBottom=parseFloat(getComputedStyle(p).paddingBottom);
          p.remove();
          return JSON.stringify({w:innerWidth,h:innerHeight,visible:visualViewport.height,scale:visualViewport.scale,
            cssBottom,token:'\(token)',hits:count,media:read('media'),exit:read('exit'),gear:read('gear')});
        };
        </script>
        """
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void,Error>) in
            navigation = continuation
            web.loadHTMLString(html,baseURL:nil)
        }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        defer { self.navigation = nil }
        self.navigation?.resume()
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        defer { self.navigation = nil }
        self.navigation?.resume(throwing:error)
    }
    func webView(_ webView: WKWebView,didFailProvisionalNavigation navigation: WKNavigation!,withError error: Error) {
        defer { self.navigation = nil }
        self.navigation?.resume(throwing:error)
    }
    private func page(click: Bool) async throws -> Page {
        guard let raw = try await web.evaluateJavaScript("window.probe(\(click))") as? String,
              let data = raw.data(using:.utf8) else { throw ProbeError.page }
        return try JSONDecoder().decode(Page.self,from:data)
    }
    private func measure(_ name: String) async throws -> Step {
        view.setNeedsLayout()
        view.layoutIfNeeded()
        web.setNeedsLayout()
        web.layoutIfNeeded()
        await wait(450)
        guard let window = view.window else { throw ProbeError.noWindow }
        let before = try await page(click:false)
        let page = try await page(click:true)
        let rect = web.convert(web.bounds,to:window)
        let safe = window.safeAreaInsets
        let inset = web.scrollView.adjustedContentInset
        let allowed = window.bounds.inset(by:safe).insetBy(dx:-1,dy:-1)
        func map(_ r: DOMBox) -> CGRect {
            CGRect(x:rect.minX + inset.left + CGFloat(r.x), y:rect.minY + inset.top + CGFloat(r.y),
                   width:CGFloat(r.w),height:CGFloat(r.h))
        }
        let nativeBefore = nativeHits
        nativeExit.sendActions(for:.touchUpInside)
        let step = Step(name:name,orientation:window.windowScene?.interfaceOrientation.isLandscape == true ? "landscape" : "portrait",
                        window:Box(window.bounds),host:Box(view.bounds),web:Box(rect),
                        safe:Insets(safe),webSafe:Insets(web.safeAreaInsets),adjusted:Insets(inset),
                        explicit:Insets(web.scrollView.contentInset),policy:web.scrollView.contentInsetAdjustmentBehavior.rawValue,
                        page:page,controlsInsideSafeArea:allowed.contains(map(page.exit)) && allowed.contains(map(page.gear)),
                        appExitInsideSafeArea:nativeHits == nativeBefore+1 &&
                            allowed.contains(nativeExit.convert(nativeExit.bounds,to:window)),
                        inPageExitResponded:page.hits == before.hits+1)
        samples.append(step)
        try writeJSON(samples,to:"probe-steps.json")
        write(name,to:"probe-stage.txt")
        for _ in 0..<28 {
            let ack = (try? String(contentsOf:documents.appendingPathComponent("probe-ack.txt"),encoding:.utf8))?
                .trimmingCharacters(in:.whitespacesAndNewlines)
            if ack == name { break }
            await wait(100)
        }
        return step
    }
    private func run() async throws {
        try await requestOrientation(true)
        try await load(cover:false)
        let base = try await measure("01-landscape-auto")
        // A: no scroll behavior assignment, just hide the bottom safe-area
        // inset from this WEB view. The containing root and its native exit stay safe.
        web.maskBottom = true
        let masked = try await measure("02-web-bottom-mask")
        web.maskBottom = false
        let unmasked = try await measure("03-web-bottom-restored")

        // B: documented scroll-view adjustment control, then isolate the web
        // content to side safe areas to retain horizontally reachable controls.
        let originalPolicy = web.scrollView.contentInsetAdjustmentBehavior
        web.scrollView.contentInsetAdjustmentBehavior = .never
        let never = try await measure("04-scroll-never")
        useSafeSides = true
        let neverSides = try await measure("05-scroll-never-safe-sides")
        useSafeSides = false
        web.scrollView.contentInsetAdjustmentBehavior = originalPolicy
        let restored = try await measure("06-scroll-restored")

        try await requestOrientation(false)
        let samePortrait = try await measure("07-same-view-portrait")
        try await requestOrientation(true)

        // Check a subsequent author-cover page: setting the same enum back may
        // not restore WebKit's original control of future pages' inset policy.
        try await load(cover:true)
        let afterRestore = try await measure("08-after-restore-cover")
        web.removeFromSuperview()
        web = ProbeWebView(frame:.zero, configuration:WKWebViewConfiguration())
        installCurrentWebView()
        try await load(cover:true)
        let fresh = try await measure("09-fresh-cover")
        try await requestOrientation(false)
        try await load(cover:false)
        let portrait = try await measure("10-fresh-portrait-auto")

        func close(_ a: Double, _ b: Double) -> Bool { abs(a-b) <= 2 }
        func returned(_ sample: Step) -> Bool {
            close(sample.page.h,base.page.h) && close(sample.page.w,base.page.w) &&
            close(sample.adjusted.b,base.adjusted.b) && sample.policy == base.policy
        }
        let report = Report(os:UIDevice.current.systemVersion, steps:samples,
            baselineReproduced:base.orientation == "landscape" && base.safe.b >= 8 &&
                base.safe.l + base.safe.r >= 32 && close(base.window.h,base.web.h) &&
                close(base.page.h,base.web.h-base.adjusted.b-base.adjusted.t) &&
                close(base.adjusted.b,base.safe.b) && close(base.page.w,base.web.w-base.adjusted.l-base.adjusted.r),
            maskedBottomExpanded:close(masked.page.h,base.web.h-base.adjusted.t) && close(masked.page.w,base.page.w),
            maskedBottomRestored:returned(unmasked),
            neverExpanded:close(never.page.h,base.window.h) && close(never.page.w,base.window.w),
            neverSafeSidesExpanded:close(neverSides.page.h,base.window.h) && close(neverSides.page.w,base.page.w) &&
                neverSides.controlsInsideSafeArea && neverSides.appExitInsideSafeArea && neverSides.inPageExitResponded,
            neverRestored:returned(restored),
            restoringEnumPreservedLaterMetaChoice:afterRestore.policy == fresh.policy &&
                close(afterRestore.page.h,fresh.page.h) && close(afterRestore.page.w,fresh.page.w),
            portraitRestored:samePortrait.orientation == "portrait" && portrait.window.h > portrait.window.w &&
                close(samePortrait.page.h,portrait.page.h) && close(samePortrait.page.w,portrait.page.w) &&
                close(samePortrait.adjusted.b,portrait.adjusted.b) &&
                close(portrait.page.h,portrait.web.h-portrait.adjusted.b-portrait.adjusted.t),
            samePageDuringComparisons:[masked,unmasked,never,neverSides,restored].allSatisfy {
                $0.page.token == base.page.token && $0.inPageExitResponded
            })
        try writeJSON(report,to:"probe-result.json")
    }
    private enum ProbeError: Error { case noWindow, orientation, page }
}
