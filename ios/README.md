# 唱歌学日语 · iOS 版（试做）

只支持 Apple Music（iOS 不允许一个 App 读别的 App 在播什么）。只能装到真机上用：模拟器里没有「音乐」App。

## 怎么做的

界面和「服务端」都是 Mac 版的原样代码，在一个网页视图里跑；`server/` 和 `public/` **一行没改**。

- `web/`：Mac 版的服务端是 Node 程序，iOS 上没有 Node。这里把它用到的 Node 能力垫上（`web/node/`），
  把只有 Mac 才有的几个模块换成替身（`web/stubs/`、`web/player.js`）。哪个换哪个写在 `web/inject.html` 的映射表里。
- `App/`：Swift 外壳。只做网页做不了的三件事：读「音乐」App 的播放状态、替网页发网络请求、读写数据文件。
- `dev-server.mjs`：在电脑的浏览器里跑网页那一半（顶替 Swift 外壳），改完先在这里看。
- `copy-web.sh`：Xcode 编译时把 `public/`、`server/`、分词词典、`web/` 拷进 App。

**改 `server/` 时要留意**：用到了以前没用过的 Node 能力（新的 `node:` 模块、`fs` 的新函数……），iOS 版要在 `web/node/` 里补上，
不然 iOS 版启动时会在屏幕上报错。改完用开发服务器跑一下就知道。

## 在电脑上调试网页那一半

```bash
node ios/dev-server.mjs
```

打开 <http://localhost:3940>。这里不连播放器，在浏览器控制台里喂假的播放状态：

```js
window.__utaPlayerState({ running: true, state: 'playing', pos: 30, pid: 'X1', ts: Date.now(),
  track: { pid: 'X1', name: '春日影', artist: 'MyGO!!!!!', album: '迷跡波', duration: 249 } })
```

## 装到 iPhone 上

1. 项目根目录要先装过依赖（`npm install`，分词词典在里面）。
2. 用 Xcode 打开 `ios/UtaNihongo.xcodeproj`。
3. Xcode → Settings → Accounts 登录 Apple ID；点左边的工程 → Signing & Capabilities，Team 选自己。
   提示 Bundle Identifier 被占用的话，把它改成别的（随便加几个字母）。
4. iPhone 用数据线连上电脑，手机上点「信任」；手机的 设置 → 隐私与安全性 → 开发者模式 打开（会重启一次）。
5. Xcode 顶上选这台 iPhone，点运行。第一次装好后要在手机的 设置 → 通用 → VPN 与设备管理 里信任自己的开发者证书。
6. 打开 App，允许访问媒体资料库，然后在「音乐」里放一首歌。

免费的开发者账号装上去的 App 7 天后过期，过期后重新点一次运行即可，数据不会丢。
