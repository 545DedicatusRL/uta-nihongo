// 唱歌学日语 — macOS 外壳
// 一个原生窗口（系统自带的 WebKit，不需要 Chrome），加上打包在 App 里的 Node.js 跑本地服务。
// 窗口关掉就退出（连同后台服务），不常驻内存。
// 编译：tools/build-app.sh
import AppKit
import WebKit

let PORT = ProcessInfo.processInfo.environment["PORT"].flatMap(Int.init) ?? 3939
let BASE = "http://127.0.0.1:\(PORT)"
let RESTART_CODE: Int32 = 75 // 服务端「原地重启」用的退出码（见 server/index.js）

let resources = Bundle.main.resourceURL!
let appDir = resources.appendingPathComponent("app")
let nodeBin = resources.appendingPathComponent("node")
let dataDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
  .appendingPathComponent("唱歌学日语")

// ---------- 本地 HTTP 小工具 ----------
func request(_ path: String, method: String = "GET", timeout: TimeInterval = 1.5) async -> [String: Any]? {
  var req = URLRequest(url: URL(string: BASE + path)!, timeoutInterval: timeout)
  req.httpMethod = method
  if method != "GET" { req.setValue("application/json", forHTTPHeaderField: "Content-Type"); req.httpBody = Data("{}".utf8) }
  guard let (data, resp) = try? await URLSession.shared.data(for: req),
        (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
  return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
}

// ---------- 后台服务（Node） ----------
final class Server {
  var process: Process?
  var quitting = false
  var onExit: (() -> Void)?

  func start() {
    try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
    let p = Process()
    p.executableURL = nodeBin
    p.arguments = [appDir.appendingPathComponent("server/index.js").path]
    p.currentDirectoryURL = appDir
    var env = ProcessInfo.processInfo.environment
    env["PORT"] = String(PORT)
    env["UTA_DATA"] = dataDir.path
    env["UTA_NO_SHORTCUT"] = "1" // 不在桌面生成图标：App 本身就是入口
    env["UTA_APP"] = "1"
    env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin" + (env["PATH"].map { ":" + $0 } ?? "")
    p.environment = env
    let log = dataDir.appendingPathComponent("app.log")
    if !FileManager.default.fileExists(atPath: log.path) { FileManager.default.createFile(atPath: log.path, contents: nil) }
    if let h = try? FileHandle(forWritingTo: log) { h.seekToEndOfFile(); p.standardOutput = h; p.standardError = h }
    p.terminationHandler = { [weak self] proc in
      DispatchQueue.main.async {
        guard let self, !self.quitting else { return }
        if proc.terminationStatus == RESTART_CODE { self.start() } // 「重启」：换上新代码再起来
        else { self.onExit?() } // 在设置里点了「退出」，或服务出错退出：整个 App 跟着退出
      }
    }
    do { try p.run(); process = p } catch { NSLog("启动服务失败：\(error)"); onExit?() }
  }

  func stop() {
    quitting = true
    guard let p = process, p.isRunning else { return }
    p.terminate()
    let deadline = Date().addingTimeInterval(1.5)
    while p.isRunning && Date() < deadline { usleep(50_000) }
    if p.isRunning { kill(p.processIdentifier, SIGKILL) }
  }
}

// ---------- 窗口 ----------
// 界面铺满整个窗口（标题栏透明、没有单独的一条），所以要自己决定哪里能拖动窗口。
// 网页把「能拖的区域」（顶部栏、窗口最上面一条）和「不能拖的区域」（按钮、打开着的抽屉 / 弹窗）
// 随时报给这边；鼠标按下的那一刻由窗口自己判断（DragWindow.sendEvent），不等网页回话，所以每次都灵。
// 同时给页面加上 mac-app 标记，好给左上角的红黄绿按钮让出位置。
let DRAG_SCRIPT = """
document.documentElement.classList.add('mac-app');
(() => {
  const rect = (el) => { const b = el.getBoundingClientRect(); return [b.left, b.top, b.width, b.height]; };
  const shown = (el) => { const b = el.getBoundingClientRect(); return b.width > 0 && b.height > 0; };
  const CLICKABLE = 'button, a, input, select, textarea, label, [role=button], [contenteditable]';
  let last = '';
  function report() {
    const drag = [[0, 0, innerWidth, 28]];
    const block = [];
    const bar = document.getElementById('topbar');
    if (bar) {
      const cs = getComputedStyle(bar);
      if (cs.pointerEvents !== 'none' && Number(cs.opacity) > 0.05) drag.push(rect(bar));
      // 顶部栏淡出时按钮也算「不能拖」：鼠标移上去它会重新出现，别让刚出现的按钮被当成拖动
      for (const el of bar.querySelectorAll(CLICKABLE)) if (shown(el)) block.push(rect(el));
    }
    for (const el of document.querySelectorAll('.drawer, .modal, .popover, #status ' + CLICKABLE.split(', ').join(', #status '))) {
      if (!el.closest('[hidden]') && shown(el)) block.push(rect(el));
    }
    const msg = JSON.stringify({ drag, block });
    if (msg !== last) { last = msg; window.webkit.messageHandlers.uta.postMessage(msg); }
  }
  setInterval(report, 250);
  addEventListener('resize', report);
  document.addEventListener('DOMContentLoaded', report);
})();
"""

// 主窗口里的网页视图：窗口不在前台时点它，这一下直接算数（点到哪个按钮、哪个输入框就是哪个），不用先点一下把窗口叫到前台
final class MainWebView: WKWebView {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
final class DragWindow: NSWindow {
  var dragRects: [CGRect] = []  // 网页坐标（左上角为原点，单位和 CSS 像素一样）
  var blockRects: [CGRect] = []
  override func sendEvent(_ e: NSEvent) {
    if e.type == .leftMouseDown, let view = contentView, !onWindowButton(e) {
      let p0 = view.convert(e.locationInWindow, from: nil)
      let p = CGPoint(x: p0.x, y: view.isFlipped ? p0.y : view.bounds.height - p0.y)
      if dragRects.contains(where: { $0.contains(p) }) && !blockRects.contains(where: { $0.contains(p) }) {
        if e.clickCount == 2 { zoom(nil) } else { performDrag(with: e) }
        return
      }
    }
    super.sendEvent(e)
  }
  // 左上角的红黄绿按钮（关闭 / 最小化 / 全屏）在「能拖」的那一条里面，点它们时不能当成拖动
  func onWindowButton(_ e: NSEvent) -> Bool {
    [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].contains { type in
      guard let b = standardWindowButton(type), !b.isHidden else { return false }
      return b.convert(b.bounds, to: nil).insetBy(dx: -3, dy: -3).contains(e.locationInWindow)
    }
  }
}

// ---------- 小窗歌词 ----------
// 一个透明、没有边框、浮在所有窗口上面的小窗口，里面是同一个界面的「小窗」版（地址带 ?mini=1，只画两行歌词，见 app.js / style.css）。
// 小窗和主窗口是二选一的：开小窗（资料库的搜索框里输入 WINDOWED 回车，或菜单「窗口 → 小窗歌词」）时主窗口关掉，
// App 留在后台；主窗口一打开（点程序坞图标、小窗上的「主窗口」按钮、菜单），小窗就关掉。
// 鼠标按在小窗上哪里都是拖动（网页收不到点击，小窗只管显示），靠近边缘是调大小。
// 鼠标移到小窗上时右上角出现三个按钮：锁定 / 解锁、回到主窗口、关闭小窗。
final class MiniPanel: NSPanel {
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
  override func sendEvent(_ e: NSEvent) {
    if e.type == .leftMouseDown {
      // 离边缘远的地方：拖动整个小窗。靠边的那一圈留给系统调大小
      if NSRect(origin: .zero, size: frame.size).insetBy(dx: 7, dy: 7).contains(e.locationInWindow) { performDrag(with: e); return }
    }
    if e.type == .rightMouseDown { return } // 不要网页的右键菜单
    super.sendEvent(e)
  }
}
// 那三个按钮自己是另一个小窗口，叠在小窗的右上角：锁定以后小窗整个不接鼠标（鼠标穿过去点下面的东西），
// 按钮要是还在小窗里面就再也点不到了——解不了锁、也关不掉
final class MiniBarPanel: NSPanel {
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}
// 能分清「点一下」和「按住不放」的按钮：点一下照常（松手时触发 action）；按住满 holdSeconds 触发 onHold，松手时不再算点击。
// 小窗上的锁用它：点 = 锁定 / 解锁，长按 = 开 / 关歌词的背景
final class HoldButton: NSButton {
  var onHold: (() -> Void)?
  var holdSeconds: TimeInterval = 0.45
  override func mouseDown(with event: NSEvent) {
    guard let win = window else { return super.mouseDown(with: event) }
    highlight(true)
    var held = false
    let deadline = Date().addingTimeInterval(holdSeconds)
    while true {
      // 等松手；还没算长按时最多等到 deadline
      guard let ev = win.nextEvent(matching: [.leftMouseUp], until: held ? .distantFuture : deadline, inMode: .eventTracking, dequeue: true) else {
        held = true
        highlight(false)
        onHold?()
        continue
      }
      highlight(false)
      if !held, bounds.contains(convert(ev.locationInWindow, from: nil)) { sendAction(action, to: target) }
      break
    }
  }
}

final class AppDelegate: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate, WKScriptMessageHandler {
  var window: DragWindow!
  var web: WKWebView!
  let server = Server()
  // 小窗歌词
  var mini: MiniPanel?
  var miniWeb: WKWebView?
  var miniBar: MiniBarPanel?
  var miniLockButton: NSButton?
  var miniVeilItem: NSMenuItem?
  // 歌词背景：小窗里一直垫着一层深色的半透明底。它压在浅色的东西上是一块看得见的灰底（白底上字才舒服），
  // 压在深色的东西上几乎看不出来——不用去看底下是什么（那要「屏幕录制」权限），效果上就是「浅色背景才有框」。
  // 不想要可以关：长按小窗上的锁，或者菜单「窗口 → 小窗歌词背景」。记在偏好里，默认开
  var miniVeil = UserDefaults.standard.object(forKey: "miniVeil") as? Bool ?? true
  var miniPeekUntil = Date.distantPast // 这个时刻之前不画鼠标悬停时的那圈轮廓：刚切了背景，让人看一眼平时的样子
  var miniItem: NSMenuItem?
  var miniLockItem: NSMenuItem?
  var miniTimer: Timer?
  var miniHover = false
  var miniLocked = false
  var miniFlashUntil = Date.distantPast // 这个时刻之前一直亮着轮廓和按钮（刚打开时）

  func makeConfig() -> WKWebViewConfiguration {
    let config = WKWebViewConfiguration()
    // 高刷新率的屏幕（120Hz 的 MacBook Pro 等）上跟着屏幕的刷新率画：WebKit 默认把页面里的动画限制在 60 帧左右，
    // 歌词滚动、逐字填色都是页面自己一帧一帧画的，同一台机器上就比 Chrome 里（跟着屏幕走）显得卡。
    // 这个开关没有公开的接口，按名字找；找不到（系统版本不同）就算了，照旧 60 帧
    let listSel = NSSelectorFromString("_features"), setSel = NSSelectorFromString("_setEnabled:forFeature:")
    if WKPreferences.responds(to: listSel), config.preferences.responds(to: setSel),
       let feats = (WKPreferences.self as AnyObject).perform(listSel)?.takeUnretainedValue() as? [NSObject] {
      typealias SetFeature = @convention(c) (AnyObject, Selector, Bool, AnyObject) -> Void
      let set = unsafeBitCast(config.preferences.method(for: setSel), to: SetFeature.self)
      for f in feats where (f.value(forKey: "key") as? String) == "PreferPageRenderingUpdatesNear60FPSEnabled" { set(config.preferences, setSel, false, f) }
    }
    return config
  }

  func applicationDidFinishLaunching(_ note: Notification) {
    buildMenu()
    let config = makeConfig()
    config.websiteDataStore = .default() // 界面偏好存在 localStorage 里，要留下来
    config.userContentController.addUserScript(WKUserScript(source: DRAG_SCRIPT, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    config.userContentController.add(self, name: "uta")
    web = MainWebView(frame: .zero, configuration: config)
    // 不接受拖进来的东西：本程序用不到拖放，而 WebKit 在拖动经过页面时会画插入光标
    // （一条竖线，或者带个小方块的横线），拖窗口、拖歌词时偶尔会留在屏幕上，看着像一条紫线
    web.unregisterDraggedTypes()
    web.navigationDelegate = self
    web.uiDelegate = self
    web.setValue(false, forKey: "drawsBackground") // 载入前不闪白
    if #available(macOS 13.3, *) { web.isInspectable = true }

    window = DragWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 780),
                      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                      backing: .buffered, defer: false)
    window.title = "唱歌学日语"
    window.isReleasedWhenClosed = false // 关了以后还要再打开（App 留在后台，见 applicationShouldTerminateAfterLastWindowClosed）
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    window.backgroundColor = NSColor(red: 0.114, green: 0.102, blue: 0.149, alpha: 1) // 和界面的底色一样
    window.minSize = NSSize(width: 640, height: 480)
    // 一条空的工具栏：标题栏因此变高，红黄绿按钮按系统「带工具栏的窗口」的样子摆（更靠里、竖直居中），
    // 正好和界面顶部栏的按钮排成一行。按钮实际在哪由 syncLights 量出来告诉网页
    window.toolbar = NSToolbar(identifier: "main")
    window.toolbarStyle = .unified
    window.titlebarSeparatorStyle = .none
    window.contentView = web
    window.center()
    window.setFrameAutosaveName("main")
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    // 主窗口只要又成了当前窗口（从程序坞里放大回来等），小窗就关掉：两个不同时开着
    NotificationCenter.default.addObserver(forName: NSWindow.didBecomeMainNotification, object: window, queue: .main) { [weak self] _ in self?.closeMini() }
    // 启动时带 --mini：直接把小窗歌词打开（调试用）
    if CommandLine.arguments.contains("--mini") { DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.openMini() } }

    web.loadHTMLString("""
      <html><body style="margin:0;height:100vh;display:grid;place-items:center;background:#1d1a26;color:#bbb;font:15px -apple-system">
      正在启动…</body></html>
      """, baseURL: nil)

    // 全屏单独处理：没有红黄绿按钮，界面照浏览器里的样子铺满（「资料库」回到左上角）。
    // 那条空工具栏全屏时要收起来：留着的话，菜单栏一出现它也跟着出来，成了一条很粗的深色带子，盖住界面的顶部栏
    // （交给系统的「全屏自动藏起工具栏」也是这样，试过了）。
    // 收起 / 放回工具栏时按钮会换位置：没有工具栏时在最左上角，有工具栏时和「资料库」齐平。
    // 退出全屏的动画过程中工具栏还没放回去，按钮待在最左上角，动画放完放回工具栏的一瞬间就跳下来。
    // 所以进出全屏的动画过程中先把三个按钮藏起来，工具栏放回去、按钮到了最终的位置再淡入。
    // 退出时：一开始就让顶部栏先让出位置（免得按钮回来时压在「资料库」上），窗口落定后放回工具栏、重新量位置
    let nc = NotificationCenter.default
    nc.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: window, queue: .main) { [weak self] _ in
      guard let self else { return }
      self.isFull = true
      self.setLights(alpha: 0)
      self.window.toolbar?.isVisible = false
      self.syncLights()
    }
    nc.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: window, queue: .main) { [weak self] _ in
      self?.setLights(alpha: 1) // 全屏时按钮在菜单栏下面那条细条里，鼠标移到屏幕顶上才和菜单栏一起出现
    }
    nc.addObserver(forName: NSWindow.willExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
      guard let self else { return }
      self.isFull = false
      self.setLights(alpha: 0)
      self.syncLights(measure: false)
    }
    nc.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
      guard let self else { return }
      self.isFull = false
      self.setLights(alpha: 0) // 系统在动画里要是把按钮重新显示出来了，这里再藏一次
      self.window.toolbar?.isVisible = true
      self.window.layoutIfNeeded()
      self.syncLights()
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { self.setLights(alpha: 1, fade: 0.28) }
    }
    server.onExit = { NSApp.terminate(nil) }
    Task { await boot() }
  }

  // 把红黄绿按钮的位置告诉网页（--tl-end：最右一个的右边缘；--tl-cy：竖直中线，都从窗口左上角量），
  // 顶部栏据此排在它们右边、同一条中线上。全屏时没有红黄绿按钮，加上 mac-full 标记，顶部栏不再让位。
  // 注意不能把 mac-app 去掉：躲开 WebKit 紫线的那些样式（歌词不用模糊滤镜等）也挂在 mac-app 上，全屏时一样要。
  // 是否全屏自己记（isFull），不看窗口当时的状态：进出全屏的动画过程中窗口的状态还没变过来
  var isFull = false
  // 红黄绿三个按钮一起显示 / 藏起来（fade > 0 时淡入淡出）
  func setLights(alpha: CGFloat, fade: TimeInterval = 0) {
    let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.standardWindowButton($0) }
    if fade > 0 {
      NSAnimationContext.runAnimationGroup { ctx in
        ctx.duration = fade
        for b in buttons { b.animator().alphaValue = alpha }
      }
    } else {
      for b in buttons { b.alphaValue = alpha }
    }
    // 保险：进出全屏没成功（系统不发「已经进入 / 退出」的通知）时，按钮不能一直藏着、工具栏也要回到该在的样子
    if alpha == 0 {
      DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
        guard let self, (self.window.standardWindowButton(.closeButton)?.alphaValue ?? 1) == 0 else { return }
        let full = self.window.styleMask.contains(.fullScreen)
        if !full && self.window.toolbar?.isVisible == false { self.window.toolbar?.isVisible = true }
        self.isFull = full
        self.syncLights()
        self.setLights(alpha: 1, fade: 0.2)
      }
    }
  }
  func syncLights(measure: Bool = true) {
    var js = "document.documentElement.classList.add('mac-app'); document.documentElement.classList.toggle('mac-full', \(isFull));"
    if measure, !isFull, let b = window.standardWindowButton(.zoomButton) {
      let r = b.convert(b.bounds, to: nil)
      let set = { (k: String, v: CGFloat) in "document.documentElement.style.setProperty('\(k)', '\(String(format: "%.1f", v))px');" }
      js += set("--tl-end", r.maxX) + set("--tl-cy", window.frame.height - r.midY)
    }
    web.evaluateJavaScript(js, completionHandler: nil)
  }
  func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { if webView === web { syncLights() } }
  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { if webView === web { syncLights() } else { applyMiniClasses() } }

  // 端口上已经有一份在跑（比如以前从终端启动的）：不是这个 App 里的就让它退出，换成自己的
  func boot() async {
    if let info = await request("/api/info") {
      if (info["root"] as? String) != appDir.path {
        _ = await request("/api/quit", method: "POST")
        for _ in 0..<20 { if await request("/api/info", timeout: 0.3) == nil { break }; try? await Task.sleep(nanoseconds: 200_000_000) }
        await MainActor.run { server.start() }
      }
    } else {
      await MainActor.run { server.start() }
    }
    for _ in 0..<150 { // 最多等 30 秒
      if await request("/api/info", timeout: 0.5) != nil {
        _ = await MainActor.run { web.load(URLRequest(url: URL(string: BASE + "/?app=1")!)) }
        return
      }
      try? await Task.sleep(nanoseconds: 200_000_000)
    }
    _ = await MainActor.run {
      web.loadHTMLString("<body style='background:#1d1a26;color:#ddd;font:15px -apple-system;padding:40px'>本地服务没有启动起来。日志在：\(dataDir.path)/app.log</body>", baseURL: nil)
    }
  }

  // 网页报来的「能拖 / 不能拖」区域（见 DRAG_SCRIPT）
  func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
    guard let text = message.body as? String, let data = text.data(using: .utf8),
          let any = try? JSONSerialization.jsonObject(with: data) else { return }
    if let cmd = (any as? [String: Any])?["cmd"] as? String { // 命令（现在只有一个：开 / 关小窗歌词）
      if cmd == "mini" { toggleMini() }
      return
    }
    guard let obj = any as? [String: [[Double]]] else { return }
    let rects = { (key: String) in (obj[key] ?? []).compactMap { r in r.count == 4 ? CGRect(x: r[0], y: r[1], width: r[2], height: r[3]) : nil } }
    window.dragRects = rects("drag")
    window.blockRects = rects("block")
  }

  // ---------- 小窗歌词 ----------
  @objc func toggleMini() { if let m = mini, m.isVisible { showMain() } else { openMini() } }
  @objc func toggleMiniLock() { if let m = mini, m.isVisible { setMiniLocked(!miniLocked) } }
  @objc func toggleMiniVeil() {
    miniVeil.toggle()
    UserDefaults.standard.set(miniVeil, forKey: "miniVeil")
    // 这时鼠标多半就在小窗上（刚按完锁），悬停的那层底和轮廓会盖住变化：先撤掉一会儿，看得到切完以后平时的样子
    miniPeekUntil = Date().addingTimeInterval(1.6)
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.65) { [weak self] in self?.applyMiniClasses() }
    styleMiniLock()
    applyMiniClasses()
  }
  @objc func closeMiniOnly() { closeMini() } // 小窗上的 ×：只关小窗。主窗口这时是关着的，App 留在后台，点程序坞图标回来
  // 打开主窗口（顺带关掉小窗：两个不同时开着）
  @objc func showMain() {
    closeMini()
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(web)
    // 这时 App 多半不在前台（人在别的 App 里，点的是小窗上的按钮——小窗不会把 App 带到前台）。
    // 新系统上 App 自己要求到前台不一定被答应；没到前台的话主窗口虽然露出来了，却不是当前窗口：
    // 鼠标移到按钮上不变手型，点输入框的头一下也只是把 App 叫到前台。所以再照「打开这个 App」的路子走一遍（和点程序坞图标一样，一定到前台）
    if !NSApp.isActive {
      NSApp.activate(ignoringOtherApps: true)
      let cfg = NSWorkspace.OpenConfiguration()
      cfg.activates = true
      NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: cfg, completionHandler: nil)
    }
  }
  // 点程序坞里的图标：主窗口没开着就打开它
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if !window.isVisible || window.isMiniaturized { if window.isMiniaturized { window.deminiaturize(nil) }; showMain() }
    return true
  }

  func openMini() {
    if mini == nil { buildMini() }
    guard let panel = mini, let w = miniWeb, let bar = miniBar else { return }
    setMiniLocked(false)
    w.load(URLRequest(url: URL(string: BASE + "/?mini=1")!))
    panel.orderFrontRegardless()
    if bar.parent == nil { panel.addChildWindow(bar, ordered: .above) } // 按钮条跟着小窗走、叠在它上面
    placeMiniBar()
    miniItem?.state = .on
    // 刚打开时把小窗的轮廓和按钮亮几秒：这会儿可能还没有歌词，不亮一下不知道它在哪
    miniFlashUntil = Date().addingTimeInterval(4)
    miniTimer?.invalidate()
    let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.pollMiniHover() }
    RunLoop.main.add(t, forMode: .common)
    miniTimer = t
    window.close() // 主窗口关掉（App 不退出，见 applicationShouldTerminateAfterLastWindowClosed）
  }
  func closeMini() {
    guard let panel = mini, panel.isVisible else { return }
    miniTimer?.invalidate(); miniTimer = nil
    setMiniLocked(false)
    miniHover = false
    miniBar?.alphaValue = 0
    panel.orderOut(nil)
    miniWeb?.loadHTMLString("", baseURL: nil) // 页面换成空的：藏起来以后不再连着服务、不再跑动画
    miniItem?.state = .off
  }
  // 锁定：鼠标直接穿过小窗，点到下面的东西（小窗拖不动了）。按钮条是另一个窗口，照样点得到，再点一下锁就解开
  func setMiniLocked(_ on: Bool) {
    miniLocked = on
    mini?.ignoresMouseEvents = on
    miniLockItem?.state = on ? .on : .off
    styleMiniLock()
    applyMiniClasses()
  }
  // 锁这个按钮一眼看得出两样东西：
  //   锁没锁      —— 开着的锁（白）/ 合上的锁（黄）
  //   有没有背景  —— 锁的后面垫着一块圆角的底 / 光一个锁。歌词后面有底，锁后面就有底
  func styleMiniLock() {
    guard let b = miniLockButton else { return }
    b.image = NSImage(systemSymbolName: miniLocked ? "lock.fill" : "lock.open.fill", accessibilityDescription: nil)
    b.contentTintColor = miniLocked ? .systemYellow : .white
    b.layer?.backgroundColor = miniVeil ? NSColor(white: 1, alpha: 0.26).cgColor : NSColor.clear.cgColor
    b.toolTip = (miniLocked ? "已锁定（鼠标穿过歌词）。点一下解锁" : "点一下锁定：鼠标穿过歌词，点得到下面的东西")
      + "\n长按：" + (miniVeil ? "关掉歌词的背景（现在开着）" : "打开歌词的背景（现在关着）")
    miniVeilItem?.state = miniVeil ? .on : .off
  }
  // 鼠标在不在小窗上：自己每 0.1 秒看一眼鼠标的位置。不靠窗口的鼠标事件——锁定以后小窗收不到任何鼠标事件
  func pollMiniHover() {
    guard let panel = mini, panel.isVisible else { return }
    let on = NSMouseInRect(NSEvent.mouseLocation, panel.frame, false) || Date() < miniFlashUntil
    if on != miniHover { setMiniHover(on) }
  }
  func setMiniHover(_ on: Bool) {
    miniHover = on
    miniBar?.ignoresMouseEvents = !on // 看不见的时候别挡着下面
    NSAnimationContext.runAnimationGroup { ctx in ctx.duration = 0.2; miniBar?.animator().alphaValue = on ? 1 : 0 }
    applyMiniClasses()
  }
  // 告诉小窗里的页面两件事（见 style.css 的 html.mini）：
  //   hover —— 垫底色、描一圈边：鼠标在小窗上而且没锁定时才要（锁定了拖不了，只亮按钮）
  //   veil  —— 歌词背景开着：一直垫着那层深色的底（不描边）
  func applyMiniClasses() {
    let hover = miniHover && !miniLocked && Date() >= miniPeekUntil
    miniWeb?.evaluateJavaScript("document.documentElement.classList.toggle('hover', \(hover)); document.documentElement.classList.toggle('veil', \(miniVeil))", completionHandler: nil)
  }
  func placeMiniBar() {
    guard let panel = mini, let bar = miniBar else { return }
    let f = panel.frame, s = bar.frame.size
    bar.setFrameOrigin(NSPoint(x: f.maxX - s.width - 10, y: f.maxY - s.height - 8))
  }
  func buildMini() {
    let size = NSSize(width: 860, height: 200)
    let vis = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
    let panel = MiniPanel(contentRect: NSRect(x: vis.midX - size.width / 2, y: vis.minY + 80, width: size.width, height: size.height),
                          styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.level = .floating
    panel.isFloatingPanel = true
    panel.hidesOnDeactivate = false // 切到别的 App 时照样留着（面板默认会跟着藏起来）
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary] // 每个桌面都有，别的 App 全屏时也在
    panel.minSize = NSSize(width: 360, height: 96)
    panel.isReleasedWhenClosed = false

    let w = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: makeConfig())
    w.setValue(false, forKey: "drawsBackground") // 网页自己不铺底色：页面透明的地方就是透明的
    w.unregisterDraggedTypes()
    w.navigationDelegate = self // 页面载入好以后要把 hover 的状态再告诉它一遍（见 didFinish）
    panel.contentView = w
    panel.setFrameAutosaveName("mini") // 记住上次摆在哪、多大

    // 按钮条：锁定 / 解锁、回到主窗口、关闭小窗
    func button(_ symbol: String, _ tip: String, _ action: Selector, _ x: CGFloat) -> NSButton {
      let b = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: tip) ?? NSImage(), target: self, action: action)
      b.isBordered = false
      b.contentTintColor = .white
      b.toolTip = tip
      b.frame = NSRect(x: x, y: 2, width: 28, height: 24)
      return b
    }
    let barSize = NSSize(width: 100, height: 28)
    let bar = MiniBarPanel(contentRect: NSRect(origin: .zero, size: barSize), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    bar.isOpaque = false
    bar.backgroundColor = .clear
    bar.hasShadow = false
    bar.level = .floating
    bar.isFloatingPanel = true
    bar.hidesOnDeactivate = false
    bar.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    bar.isReleasedWhenClosed = false
    bar.alphaValue = 0
    bar.ignoresMouseEvents = true
    let pill = NSView(frame: NSRect(origin: .zero, size: barSize))
    pill.wantsLayer = true
    pill.layer?.backgroundColor = NSColor(white: 0, alpha: 0.62).cgColor
    pill.layer?.cornerRadius = 14
    // 锁：点一下锁定 / 解锁，长按开 / 关歌词背景（样子见 styleMiniLock）
    let lock = HoldButton(image: NSImage(systemSymbolName: "lock.open.fill", accessibilityDescription: nil) ?? NSImage(), target: self, action: #selector(toggleMiniLock))
    lock.isBordered = false
    lock.frame = NSRect(x: 7, y: 3, width: 28, height: 22)
    lock.wantsLayer = true
    lock.layer?.cornerRadius = 7
    lock.onHold = { [weak self] in self?.toggleMiniVeil() }
    pill.addSubview(lock)
    pill.addSubview(button("macwindow", "回到主窗口（小窗关掉）", #selector(showMain), 36))
    pill.addSubview(button("xmark", "关闭小窗歌词（App 留在后台，点程序坞图标回来）", #selector(closeMiniOnly), 64))
    bar.contentView = pill

    mini = panel; miniWeb = w; miniBar = bar; miniLockButton = lock
    styleMiniLock()
    let nc = NotificationCenter.default
    nc.addObserver(forName: NSWindow.didResizeNotification, object: panel, queue: .main) { [weak self] _ in self?.placeMiniBar() }
  }

  // 主窗口关了不退出：App 留在后台（服务照常跑，小窗歌词照常显示），点程序坞图标再把主窗口打开；要退出按 ⌘Q
  func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { false }
  func applicationWillTerminate(_ note: Notification) { server.stop() }

  // 页面里的 window.close()（退出程序时）
  func webViewDidClose(_ webView: WKWebView) { window.close() }

  // 本机以外的链接（词典网站等）交给默认浏览器打开
  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    if action.shouldPerformDownload { return decisionHandler(.download) }
    if let url = action.request.url, let host = url.host, !["127.0.0.1", "localhost"].contains(host) {
      NSWorkspace.shared.open(url)
      return decisionHandler(.cancel)
    }
    decisionHandler(.allow)
  }
  func webView(_ webView: WKWebView, createWebViewWith c: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
    if let url = action.request.url { NSWorkspace.shared.open(url) }
    return nil
  }
  // 「导出 CSV」这类下载：存到「下载」文件夹并在访达里选中
  func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
    let disp = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
    decisionHandler(disp.lowercased().contains("attachment") || !response.canShowMIMEType ? .download : .allow)
  }
  func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }
  func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self }
  var lastDownload: URL?
  func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
    let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
    let name = suggestedFilename as NSString
    var url = dir.appendingPathComponent(suggestedFilename)
    var n = 2
    while FileManager.default.fileExists(atPath: url.path) {
      url = dir.appendingPathComponent("\(name.deletingPathExtension) \(n).\(name.pathExtension)"); n += 1
    }
    lastDownload = url
    completionHandler(url)
  }
  func downloadDidFinish(_ download: WKDownload) {
    if let u = lastDownload { NSWorkspace.shared.activateFileViewerSelecting([u]) }
  }

  // ---------- 菜单：退出、复制粘贴、重新载入、全屏 ----------
  @objc func reload() { web.reload() }
  func buildMenu() {
    let main = NSMenu()
    func sub(_ title: String, _ items: [NSMenuItem]) {
      let m = NSMenu(title: title); items.forEach(m.addItem)
      let it = NSMenuItem(); it.submenu = m; main.addItem(it)
    }
    func item(_ t: String, _ a: Selector?, _ k: String, _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
      let i = NSMenuItem(title: t, action: a, keyEquivalent: k); i.keyEquivalentModifierMask = mods; return i
    }
    sub("唱歌学日语", [
      item("隐藏唱歌学日语", #selector(NSApplication.hide(_:)), "h"),
      .separator(),
      item("退出唱歌学日语", #selector(NSApplication.terminate(_:)), "q"),
    ])
    sub("编辑", [
      item("撤销", Selector(("undo:")), "z"),
      item("重做", Selector(("redo:")), "z", [.command, .shift]),
      .separator(),
      item("剪切", #selector(NSText.cut(_:)), "x"),
      item("拷贝", #selector(NSText.copy(_:)), "c"),
      item("粘贴", #selector(NSText.paste(_:)), "v"),
      item("全选", #selector(NSText.selectAll(_:)), "a"),
    ])
    let reloadItem = item("重新载入", #selector(reload), "r"); reloadItem.target = self
    sub("显示", [reloadItem, item("进入全屏幕", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])])
    let mainItem = item("主窗口", #selector(showMain), "0"); mainItem.target = self
    let miniToggle = item("小窗歌词", #selector(toggleMini), "l", [.command, .shift]); miniToggle.target = self
    let miniLock = item("锁定小窗歌词（鼠标穿过）", #selector(toggleMiniLock), "l", [.command, .option]); miniLock.target = self
    let miniVeilMenu = item("小窗歌词背景（浅色背景上垫一层底）", #selector(toggleMiniVeil), ""); miniVeilMenu.target = self
    miniVeilMenu.state = miniVeil ? .on : .off
    miniItem = miniToggle; miniLockItem = miniLock; miniVeilItem = miniVeilMenu
    sub("窗口", [
      item("最小化", #selector(NSWindow.performMiniaturize(_:)), "m"),
      item("关闭", #selector(NSWindow.performClose(_:)), "w"),
      .separator(),
      mainItem, miniToggle, miniLock, miniVeilMenu,
    ])
    NSApp.mainMenu = main
  }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
