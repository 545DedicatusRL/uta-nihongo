// 唱歌学日语 iOS 版的外壳：整个界面是一个网页视图，网页里跑的就是 Mac 版的界面和「服务端」代码。
// 这里（原生）只负责网页自己做不了的三件事，见 WebHost.swift / Player.swift：
//   1. 读「音乐」App 正在播什么、播到哪，控制播放
//   2. 替网页发网络请求（歌词、词典）
//   3. 读写 App 自己的数据文件
import SwiftUI

@main
struct UtaApp: App {
    var body: some Scene {
        WindowGroup {
            WebView()
                .ignoresSafeArea()
                .background(Color(red: 0.114, green: 0.102, blue: 0.149)) // 和网页的底色一样，载入前不闪白
                .statusBarHidden(false)
                .preferredColorScheme(.dark)
                .onAppear { UIApplication.shared.isIdleTimerDisabled = true } // 看歌词时不自动锁屏
        }
    }
}

struct WebView: UIViewRepresentable {
    func makeCoordinator() -> WebHost { WebHost() }
    func makeUIView(context: Context) -> UIView { context.coordinator.webView }
    func updateUIView(_ view: UIView, context: Context) {}
}
