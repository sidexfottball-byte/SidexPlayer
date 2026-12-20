import SwiftUI
import WebKit

struct FilmRiseList: View {
    private let films = [("Контракт","The Contract","57YMa7kaZCA"),("Страховщик","Autómata","AdxL9r3Wx_g")]
    var body: some View {
        List {
            Section {
                ForEach(films, id: \.2) { title, original, id in
                    NavigationLink { FilmRiseScreen(title:title, videoID:id) } label: {
                        VStack(alignment:.leading,spacing:4) { Text(title).font(.headline); Text(original).foregroundStyle(.secondary) }
                    }
                }
            } header: { Text("FilmRise Movies · YouTube") } footer: {
                Text("Это отдельная подборка официальных публикаций. Правообладатель может ограничить просмотр или встраивание в твоей стране. История основного каталога на YouTube не переносится.")
            }
        }.navigationTitle("Проверить FilmRise").navigationBarTitleDisplayMode(.inline)
    }
}
private struct FilmRiseScreen: View {
    let title: String, videoID: String
    @State private var failure: String?
    @State private var revision = 0
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                Text("FilmRise Movies / YouTube").font(.caption.bold()).foregroundStyle(.mint)
                Tube(videoID: videoID) { msg in failure = msg }.id(revision)
                   .frame(maxWidth:.infinity).frame(height:250)
                if let message = failure {
                    Text(message).font(.callout).foregroundStyle(.secondary)
                    Button("Загрузить ещё раз") { failure = nil; revision += 1 }
                } else { Text("Нажми ▶ внутри плеера. Доступность определяет YouTube.").font(.footnote).foregroundStyle(.secondary) }
            }.padding()
        }.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}
private struct Tube: UIViewRepresentable {
    let videoID: String
    let report: (String) -> Void
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        let report: (String) -> Void
        init(_ report: @escaping (String)->Void) { self.report = report }
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let n = message.body as? Int else { return }
            switch n {
            case 101,150: report("Правообладатель не разрешил воспроизвести это видео здесь.")
            case 100: report("Видео недоступно: его мог скрыть или удалить издатель.")
            case 153: report("YouTube не принял идентификатор приложения.")
            default: report("YouTube не смог воспроизвести фильм (код \(n)). Возможны ограничения региона, возраста или сети.")
            }
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { if (error as NSError).code != NSURLErrorCancelled { report("Нет соединения с YouTube.") } }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { if (error as NSError).code != NSURLErrorCancelled { report("Не удалось загрузить официальный плеер.") } }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { report("Плеер был остановлен системой.") }
    }
    func makeCoordinator()->Coordinator { Coordinator(report) }
    func makeUIView(context: Context)->WKWebView {
        let cfg = WKWebViewConfiguration(); cfg.allowsInlineMediaPlayback = true
        cfg.userContentController.add(context.coordinator,name:"playbackIssue")
        let view = WKWebView(frame:.zero,configuration:cfg);view.navigationDelegate = context.coordinator
        guard let appID = Bundle.main.bundleIdentifier?.lowercased(), let origin = URL(string:"https://"+appID),
              videoID.count == 11, videoID.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return view }
        let doc = """
        <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="referrer" content="strict-origin-when-cross-origin">
        <style>*{box-sizing:border-box}html,body,#player{background:black;margin:0;width:100%;height:100%;border:0}</style><div id="player"></div>
        <script>
        var ready=false;function fail(n){window.webkit.messageHandlers.playbackIssue.postMessage(n)}
        function onYouTubeIframeAPIReady(){new YT.Player('player',{width:'100%',height:'100%',videoId:'\(videoID)',playerVars:{playsinline:1,origin:'\(origin.absoluteString)'},events:{onReady:function(){ready=true},onError:function(e){ready=true;fail(e.data)}}})}
        setTimeout(function(){if(!ready)fail(0)},30000);
        </script><script src="https://www.youtube.com/iframe_api" onerror="fail(0)"></script>
        """
        view.loadHTMLString(doc,baseURL:origin);return view
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.userContentController.removeScriptMessageHandler(forName:"playbackIssue")
        webView.navigationDelegate = nil; webView.stopLoading()
    }
}
