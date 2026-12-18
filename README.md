# MacRemoteDockAutoShow

macOS 菜单栏小工具（约 100 KB，零依赖）：当本机被远程控制（RustDesk / ToDesk / UU远程）时，临时关闭 Dock 自动隐藏，让对方能看到 Dock；会话结束后自动恢复你的原设置。

## 为什么需要它

如果你平时习惯隐藏 Dock（小屏幕笔记本上，Dock 常驻会占掉一截本就有限的纵向空间），那么用手机远程控制这台 Mac 时会遇到一个尴尬：**手机上没有 ⌘Tab、没有 Spotlight 快捷键，切换应用基本只能靠点 Dock——而 Dock 恰恰是藏起来的**。每次切换都要先把鼠标甩到屏幕底部拉出 Dock，点完还得等它收回去，又慢又容易误触。

这个工具自动解决这个矛盾：

- **平时**：Dock 保持你设置的自动隐藏，屏幕空间一点不浪费
- **被远程控制时**：检测到 RustDesk / ToDesk / UU远程 接入，Dock 自动常显，手机端随点随用
- **会话结束**：约 5 秒内自动恢复隐藏，无需任何人工操作

无主窗口、无 Dock 图标，常驻系统右上角状态栏。

## 功能

- **RustDesk 检测**：解析 `~/Library/Logs/RustDesk/server/` 日志中 `Connection opened / closed` 事件配对，统计活跃被控会话（含 12 小时新鲜度过滤，防服务重启导致的残留误判）
- **ToDesk 检测**：被控时 ToDesk 会拉起 `ToDesk_Session` 进程（新版 ToDesk 日志为加密 .xlog，进程存活是最可靠信号）
- **UU远程 检测**：会话日志为加密 .slog，采用滚动大小采样——空闲时进程只 touch 文件（size 不变），被控时画面/输入流会让日志持续增长，24 秒窗口内增长超 512B 即判定会话活跃
- 三源并行：任一软件被控即触发；一源结束其他源仍在时保持 Dock 常显，全部结束才恢复
- 恢复前双重确认（防日志/进程抖动），App 退出时自动恢复设置不留残留
- 图标状态：灰色空心显示器 = 空闲；红色实心 = 正在被控
- 菜单：分源实时状态 / 暂停监控 (⌘P) / 登录时启动 (⌘L，自动管理 LaunchAgent) / 查看日志 / 退出 (⌘Q)

## 编译

需要 macOS 13+ 与 Xcode Command Line Tools（`xcode-select --install`）：

```bash
swiftc -O -o MacRemoteDockAutoShow MacRemoteDockAutoShow.swift -framework AppKit
```

## 打包为 App（可选）

```bash
mkdir -p MacRemoteDockAutoShow.app/Contents/MacOS MacRemoteDockAutoShow.app/Contents/Resources
cp MacRemoteDockAutoShow MacRemoteDockAutoShow.app/Contents/MacOS/
cp Info.template.plist MacRemoteDockAutoShow.app/Contents/Info.plist   # 见下方说明
```

`Info.plist` 关键项：`LSUIElement=true`（纯菜单栏应用）、`CFBundleIdentifier=com.zhenhappy.macremotedockautoshow`。

或者直接编译后裸跑二进制，效果相同（只是启动台里没有 app 图标）：

```bash
./MacRemoteDockAutoShow &
```

## 安装使用

1. 运行后出现在状态栏右上角
2. 菜单里勾选「登录时启动」，之后开机自动运行
3. 正常使用 RustDesk / ToDesk / UU远程 即可，被控时状态栏图标变红、Dock 自动显示；对方断开约 5 秒后恢复

## 数据文件

| 文件 | 用途 |
|---|---|
| `~/.local/state/macremotedockautoshow.log` | 触发/恢复记录 |
| `~/.macremotedockautoshow-state` | 被控期间保存的用户原始 autohide 设置（临时文件） |
| `~/Library/LaunchAgents/com.zhenhappy.macremotedockautoshow.plist` | 登录自启（由 App 内菜单管理） |

## 卸载

菜单「退出」即可停止运行；若开启过登录自启，先在菜单里取消勾选，或手动：

```bash
launchctl bootout gui/$(id -u)/com.zhenhappy.macremotedockautoshow 2>/dev/null
rm ~/Library/LaunchAgents/com.zhenhappy.macremotedockautoshow.plist
rm -rf /Applications/MacRemoteDockAutoShow.app
rm ~/.macremotedockautoshow-state ~/.local/state/macremotedockautoshow.log 2>/dev/null
```

## 下载安装

到 [Releases](https://github.com/zhenhappy/MacRemoteDockAutoShow/releases) 下载对应架构的 zip（Intel 芯片选 `x64`，Apple Silicon 选 `arm64`），解压后拖进 `/Applications` 即可。

> 二进制未做代码签名/公证，首次打开若提示「无法验证开发者」，在 app 上右键 → 打开，或到 系统设置 → 隐私与安全性 里点「仍要打开」。

## 许可

MIT
