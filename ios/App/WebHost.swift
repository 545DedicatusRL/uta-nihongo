// 网页视图和它背后的「原生」能力。电脑上调试时由 ios/dev-server.mjs 顶替这个文件，两边的接口一样
//（改了一边记得改另一边）。
//
// 网页从 uta://app/ 载入，所有地址都由这里接住：
//   /                 public/index.html，<head> 后面插进 ios/inject.html
//   /…                public/ 里的文件
//   /core/server/…    server/ 里的文件（原样，当浏览器模块用）
//   /core/node_modules/kuromoji/…   分词库和词典
//   /ios/…            ios/web/ 里的文件（Node 的替身）
//   /__fs/data/<路径>  读数据目录里的文件；?stat=1 问大小，?list=1 列目录
//   /api/artwork      正在播的这首歌的封面
// 网页调用原生（window.webkit.messageHandlers.uta）：net、fsWrite、fsDelete、player、hans、log
import UIKit
import WebKit

final class WebHost: NSObject, WKURLSchemeHandler, WKScriptMessageHandlerWithReply, WKNavigationDelegate {
    private static let scheme = "uta"
    private static let home = URL(string: "uta://app/")!

    private(set) var webView: WKWebView!
    private let player = Player()
    private let webRoot = Bundle.main.resourceURL!.appendingPathComponent("web", isDirectory: true)
    private let dataRoot: URL
    private let session: URLSession
    private let fm = FileManager.default

    override init() {
        dataRoot = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("data", isDirectory: true)
        try? FileManager.default.createDirectory(at: dataRoot, withIntermediateDirectories: true)
        // 歌词、词典的请求：不带、不存 Cookie（和 Mac 版用 Node 发的一样）
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        session = URLSession(configuration: cfg)
        super.init()

        let conf = WKWebViewConfiguration()
        conf.setURLSchemeHandler(self, forURLScheme: Self.scheme)
        conf.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "uta")
        conf.allowsInlineMediaPlayback = true
        Self.unlockFrameRate(conf.preferences)
        webView = WKWebView(frame: .zero, configuration: conf)
        webView.navigationDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = UIColor(red: 0.114, green: 0.102, blue: 0.149, alpha: 1)
        webView.scrollView.backgroundColor = webView.backgroundColor
        webView.scrollView.contentInsetAdjustmentBehavior = .never // 让开刘海的事交给网页自己的样式（ios.css）
        webView.scrollView.bounces = false
        webView.scrollView.isScrollEnabled = false // 页面本身不滚，滚的是里面的歌词
        webView.allowsLinkPreview = false
        webView.isInspectable = true // 连上电脑后可以用 Safari 的「开发」菜单看这个页面的控制台

        player.onState = { [weak self] json in
            self?.webView.evaluateJavaScript("window.__utaPlayerState&&window.__utaPlayerState(\(json))", completionHandler: nil)
        }
        webView.load(URLRequest(url: Self.home))
    }

    /// 网页视图默认把页面的刷新（逐字填充、换句动画靠它）限制在每秒 60 次左右，在 120Hz 的屏幕上看着不够顺。
    /// 这个限制是网页内核的一个内部开关，没有公开的设置项，只能按名字找到它关掉（找不到就算了，照旧 60）。
    /// 另外还要在 Info.plist 里写上 CADisableMinimumFrameDurationOnPhone，iPhone 才肯给 App 高于 60 的刷新率。
    private static func unlockFrameRate(_ prefs: WKPreferences) {
        let list = Selector(("_features")), set = Selector(("_setEnabled:forFeature:"))
        guard WKPreferences.responds(to: list), prefs.responds(to: set),
              let features = (WKPreferences.self as AnyObject).perform(list)?.takeUnretainedValue() as? [NSObject] else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool, AnyObject) -> Void
        guard let imp = prefs.method(for: set) else { return }
        let call = unsafeBitCast(imp, to: Setter.self)
        for f in features where (f.value(forKey: "key") as? String) == "PreferPageRenderingUpdatesNear60FPSEnabled" {
            call(prefs, set, false, f)
            NSLog("[uta] 已解除 60 帧的限制")
        }
    }

    // MARK: - 地址 → 文件

    private static let mime: [String: String] = [
        "html": "text/html; charset=utf-8", "js": "text/javascript; charset=utf-8", "mjs": "text/javascript; charset=utf-8",
        "css": "text/css; charset=utf-8", "json": "application/json", "svg": "image/svg+xml", "png": "image/png",
        "jpg": "image/jpeg", "woff2": "font/woff2",
    ]

    private func respond(_ task: WKURLSchemeTask, _ status: Int, _ type: String, _ body: Data) {
        let headers = ["Content-Type": type, "Content-Length": String(body.count), "Cache-Control": "no-store"]
        guard let res = HTTPURLResponse(url: task.request.url ?? Self.home, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers) else { return }
        task.didReceive(res)
        task.didReceive(body)
        task.didFinish()
    }
    private func json(_ task: WKURLSchemeTask, _ status: Int, _ obj: Any) {
        respond(task, status, "application/json; charset=utf-8", (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{}".utf8))
    }

    /// root 下面的 rel；跑到 root 外面去的（../）不给
    /// （自己检查每一段，不靠系统「整理路径」再比较：那样对还不存在的文件和已有的目录整理出来的写法可能不一样——
    ///  /private/var 和 /var——结果是新文件一律写不进去）
    private func inside(_ root: URL, _ rel: String) -> URL? {
        var file = root
        for part in rel.split(separator: "/") where part != "." {
            if part == ".." || part.contains("\0") { return nil }
            file.appendPathComponent(String(part))
        }
        return file
    }
    /// 网页那边的数据路径（/data/…）→ App 数据目录里的文件
    private func dataFile(_ path: String) -> URL? {
        guard path == "/data" || path.hasPrefix("/data/") else { return nil }
        return inside(dataRoot, String(path.dropFirst(5)))
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return json(task, 400, ["error": "bad request"]) }
        let path = url.path.isEmpty ? "/" : url.path
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let has = { (name: String) in query.contains { $0.name == name } }

        if path.hasPrefix("/__fs/") {
            var isDir: ObjCBool = false
            guard let file = dataFile(String(path.dropFirst(5))), fm.fileExists(atPath: file.path, isDirectory: &isDir) else { return json(task, 404, ["error": "not found"]) }
            if has("stat") {
                let attr = try? fm.attributesOfItem(atPath: file.path)
                let mtime = (attr?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
                return json(task, 200, ["size": (attr?[.size] as? NSNumber)?.intValue ?? 0, "dir": isDir.boolValue, "mtime": mtime * 1000])
            }
            if has("list") {
                guard isDir.boolValue else { return json(task, 404, ["error": "not a directory"]) }
                return json(task, 200, (try? fm.contentsOfDirectory(atPath: file.path)) ?? [])
            }
            guard !isDir.boolValue, let data = try? Data(contentsOf: file) else { return json(task, 404, ["error": "not a file"]) }
            return respond(task, 200, "text/plain; charset=utf-8", data)
        }
        if path == "/api/artwork" {
            guard has("current"), let data = player.artwork() else { return json(task, 404, ["error": "no artwork"]) }
            return respond(task, 200, "image/jpeg", data)
        }
        if path.hasPrefix("/api/") { return json(task, 404, ["error": "not here"]) }
        if path == "/fonts/noto-sans-jp.css" { return respond(task, 200, "text/css; charset=utf-8", Data()) } // 用系统自带的日文字体
        if path == "/" || path == "/index.html" {
            guard let html = try? String(contentsOf: webRoot.appendingPathComponent("public/index.html"), encoding: .utf8),
                  let inject = try? String(contentsOf: webRoot.appendingPathComponent("ios/inject.html"), encoding: .utf8) else { return json(task, 500, ["error": "missing index.html"]) }
            let page = html.replacingOccurrences(of: "<head>", with: "<head>\n" + inject, options: [], range: html.range(of: "<head>"))
            return respond(task, 200, Self.mime["html"]!, Data(page.utf8))
        }
        let mounts: [(String, String)] = [("/core/server/", "server"), ("/core/node_modules/kuromoji/", "kuromoji"), ("/ios/", "ios"), ("/", "public")]
        for (prefix, dir) in mounts where path.hasPrefix(prefix) {
            if let file = inside(webRoot.appendingPathComponent(dir, isDirectory: true), String(path.dropFirst(prefix.count))),
               let data = try? Data(contentsOf: file) {
                return respond(task, 200, Self.mime[file.pathExtension.lowercased()] ?? "application/octet-stream", data)
            }
            break
        }
        respond(task, 404, "text/plain", Data("Not found".utf8))
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

    // MARK: - 网页调用原生

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        // 只听自己那个页面的（这里能替它向任何网站发请求、写文件）
        guard message.frameInfo.isMainFrame, message.frameInfo.securityOrigin.protocol == Self.scheme,
              let body = message.body as? [String: Any], let name = body["name"] as? String else { return replyHandler(nil, "refused") }
        let p = body["payload"] as? [String: Any] ?? [:]
        switch name {
        case "net":
            net(p, replyHandler)
        case "fsWrite":
            guard let file = dataFile(p["path"] as? String ?? ""), let text = p["text"] as? String else { return replyHandler(nil, "bad path") }
            do {
                try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(text.utf8).write(to: file, options: .atomic)
                replyHandler(["ok": true], nil)
            } catch { replyHandler(nil, error.localizedDescription) }
        case "fsDelete":
            if let file = dataFile(p["path"] as? String ?? "") { try? fm.removeItem(at: file) }
            replyHandler(["ok": true], nil)
        case "player":
            let cmd = p["cmd"] as? String ?? ""
            if cmd == "watch" { player.watch() } else { player.command(cmd, p["a"] as? String ?? "") }
            replyHandler(["ok": true], nil)
        case "hans": // 繁体 → 简体，用系统自带的转换（Mac 版也是）
            let text = p["text"] as? String ?? ""
            replyHandler(["text": text.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? text], nil)
        case "log":
            NSLog("[uta] %@", p["msg"] as? String ?? "")
            replyHandler(["ok": true], nil)
        default:
            replyHandler(nil, "unknown: \(name)")
        }
    }

    /// 替网页发一个网络请求，回 { status, headers, body（base64）}；发不出去回 { error }
    private func net(_ p: [String: Any], _ reply: @escaping (Any?, String?) -> Void) {
        guard let url = URL(string: p["url"] as? String ?? ""), url.scheme == "https" || url.scheme == "http" else { return reply(["error": "bad url"], nil) }
        var req = URLRequest(url: url)
        req.httpMethod = p["method"] as? String ?? "GET"
        for (k, v) in p["headers"] as? [String: String] ?? [:] { req.setValue(v, forHTTPHeaderField: k) }
        if let body = p["body"] as? String, !body.isEmpty, req.httpMethod != "GET" { req.httpBody = Data(body.utf8) }
        session.dataTask(with: req) { data, res, err in
            DispatchQueue.main.async {
                guard let http = res as? HTTPURLResponse else { return reply(["error": err?.localizedDescription ?? "network error"], nil) }
                reply([
                    "status": http.statusCode,
                    "headers": ["content-type": http.value(forHTTPHeaderField: "Content-Type") ?? ""],
                    "body": (data ?? Data()).base64EncodedString(),
                ] as [String: Any], nil)
            }
        }.resume()
    }

    // MARK: - 页面跳转

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { return decisionHandler(.cancel) }
        if url.scheme == Self.scheme || url.scheme == "about" || url.scheme == "blob" { return decisionHandler(.allow) }
        // 界面里指向外面的链接：交给系统（Safari）打开，不在这个网页视图里开
        if action.navigationType == .linkActivated, url.scheme == "https" || url.scheme == "http" { UIApplication.shared.open(url) }
        decisionHandler(.cancel)
    }

    /// 网页进程被系统回收了（内存紧张、在后台放了很久）：重新载入
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.load(URLRequest(url: Self.home)) }
}
