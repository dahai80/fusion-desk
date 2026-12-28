# fusion-desk（中文说明）

[![License](https://img.shields.io/badge/License-Apache_2.0-blue.svg)](LICENSE)
[![Release](https://img.shields.io/badge/Release-v0.4.3-0f172a)](https://github.com/dahai80/fusion-desk/releases)

**本地优先远程桌面，仅走 Headscale/WireGuard 私有网络 — 零公网端口、默认失败关闭（fail-closed）。用浏览器或手机直接操控已登录的 macOS 桌面。**

> English documentation: [README.md](README.md)。

fusion-desk 是 **[Fusion 100% 本地优先 AI 生态](https://github.com/dahai80)** 的远程操控入口：在手机上以**只读**模式监看长时间运行的本地模型训练或 coding-agent 会话，需要时随时用完整键鼠介入 — 不建虚拟副屏、不新增用户会话、不暴露任何公网端口。

## 为什么选 fusion-desk？

- **直连已登录桌面，零额外开销**：直接观察和操控机器已登录的物理桌面控制台 — 不建第二个虚拟显示器，不新开用户会话。
- **仅私有网络，零云端中继**：全部访问走既有 Headscale/WireGuard 专网。中继仅监听回环（`127.0.0.1`）；fusion-desk 不开任何公网端口，不依赖任何第三方服务器。
- **默认失败关闭**：强制 HTTPS、随机可撤销的内存会话、严格的证书与中继指纹锁定（拒绝 TOFU）、拒绝通配符监听、密码绝不写入二维码、可选断开即锁屏。
- **为 AI 训练与 CLI 工作流而生**：*只读 / 远程桌面* 即时切换，五档画质会话内热切（Data saver 到 Original），移动端键栏提供 `Esc`、`Tab` 与原子化 `Shift+Tab`（用于远程 CLI 权限模式切换）。
- **Apache 2.0 许可**：宽松、可商用。基于 MIT 协议的 Airhand 源码加固改造并全面品牌化，见 [`third_party/NOTICE`](third_party/NOTICE)。

## 界面预览

桌面端浏览器控制台：

![fusion-desk 控制台主页](docs/screenshots/console-home.png)

手机端（Android Chrome 布局）：

![fusion-desk 手机端控制台](docs/screenshots/console-mobile.png)

*截图展示控制台界面；Android/iOS/Windows 真机上的实时会话截图将随真机验收矩阵推进陆续补充。*

## 与同类工具对比

以下各工具在各自领域都很强。fusion-desk 有意以「大而全」换取宽松的 Apache 2.0 许可、私有网络上的严格 fail-closed 安全，以及本地 AI 工作流的人机工学。

| 维度 | fusion-desk | CrossDesk | TailRemote | RustDesk |
|---|---|---|---|---|
| 许可证 | **Apache 2.0**（宽松） | AGPL-3.0 | AGPL-3.0 | AGPL-3.0（+ 付费 Server Pro） |
| 网络模型 | 仅私有网络（Headscale/WireGuard）；中继仅回环；零公网端口 | 公网或自建信令；直连 LAN 模式 | 基于 Tailscale/LAN 的 P2P（亦支持 Headscale、NetBird、ZeroTier、自定义 WireGuard） | 公网或自建 `hbbs`/`hbbr` 中继 |
| 传输安全 | 强制 HTTPS，严格证书/中继指纹锁定（拒绝 TOFU） | 加密会话；ID + 密码 | WireGuard 传输；Tailscale HTTPS 证书 | 端到端加密；直连 IP 模式不加密 |
| 浏览器控制端 | 内置加固 Web 控制台 | 内置 Web 客户端 | 内置（WebRTC，最高 120 fps） | Web 控制台需付费 Server Pro |
| 鸿蒙客户端 | 第一方 Flutter fork（开发中） | 无 | 无 | 社区移植（非官方） |
| 桌面会话模型 | 直连已登录桌面 | 物理桌面 | 原生 ~0.5 MB 宿主程序直传已登录桌面 | 物理桌面、无人值守、登录界面 |
| 侧重点 | 本地 AI 训练监看 + 远程 CLI 操作；Fusion 生态一员 | Rust 跨平台远控；面向 AI Agent 的 MCP 服务端 | 极小宿主体积、120 fps HEVC WebRTC、跑分优先 | TeamViewer 替代品、IT 运维管理 |
| 成熟度 | 0.4.x；macOS 宿主已投产，Linux/Windows 宿主与原生客户端推进中 | 跨平台发布 | macOS/Windows/Linux 宿主与 iPad/Android/桌面/Steam Deck 客户端已发布 | 非常成熟，社区庞大 |

如何选择：

- **fusion-desk** — 你想要可自由审计或嵌入的 Apache 2.0 代码库、拒绝公网中继/TOFU/通配符监听、在 Headscale/WireGuard 上以只读模式监看本地 AI 训练，或需要通往原生鸿蒙控制的路径。
- **CrossDesk** — 你想要 Rust 实现的 P2P 远控，并带 MCP 服务端让 AI Agent 驱动会话。
- **TailRemote** — 你想要最小的宿主体积（~0.5 MB）与基于 Tailscale 的 120 fps HEVC 串流，且 AGPL-3.0 可接受。
- **RustDesk** — 你需要久经考验的 TeamViewer 替代品，含文件传输与设备群管理。

## 平台支持

下表反映当前实际验证状态；只有真机验证通过后才会声明生产可用。

| 层 | macOS (Apple Silicon) | Linux (x86_64) | Windows | 鸿蒙 / Android / iOS |
|---|---|---|---|---|
| 宿主（`fusion-desk-host`） | **生产**（0.4.x） | 实验（musl 可编译；真机验收待完成） | 实验（mingw 可编译；真机验收待完成） | — |
| 浏览器控制台（`web-ui`） | **已验证**（Chrome） | 预期可用（Chrome/Edge） | 预期可用（Chrome/Edge） | 预期可用（Android Chrome、iOS Safari、鸿蒙浏览器） |
| 原生应用（`app/`，Flutter） | — | — | — | 开发中；见[原生移动控制端](#原生移动控制端开发中) |

## 架构

所有远程流量都在你的 WireGuard/Headscale 私有网内终结。内嵌中继被封装为仅回环监听，端到端强制严格 TLS 与指纹锁定：

```mermaid
flowchart LR
  C["浏览器 / 原生客户端\n(Web · Android · iOS · 鸿蒙)"] -->|"仅私有网络\n(Headscale / WireGuard)"| W["fusion-desk-web\nHTTPS · 认证 · 证书锁定"]
  W -->|"127.0.0.1 回环"| R["fusion-desk-relay\n固定版本中继封装"]
  R --> H["fusion-desk-host\n已登录桌面"]
```

| 组件 | 职责 |
|---|---|
| `fusion-desk-host` | 无头桌面控制台服务（屏幕采集、输入注入、配对） |
| `fusion-desk-relay` | 仅回环监听的中继封装（内嵌固定版本的服务端） |
| `fusion-desk-web` | 加固的 HTTPS 浏览器控制台（认证、会话、安全响应头） |
| `web-ui` | fusion-desk 浏览器界面（React/Tailwind，深色模式） |
| `app/` | 共享 Flutter 控制端，Android/iOS 原生硬件解码（开发中，未发布） |

## 安装

### 方式 A — macOS 安装包（推荐）

从 [GitHub Releases](https://github.com/dahai80/fusion-desk/releases) 下载 `fusion-desk-<version>.pkg`，先清除隔离属性（当前未签名），再安装：

```bash
# 清除 Gatekeeper 隔离标记
xattr -d com.apple.quarantine ~/Downloads/fusion-desk-*.pkg
# 然后双击安装，或直接命令行安装（跳过 Gatekeeper 提示）：
sudo installer -pkg ~/Downloads/fusion-desk-*.pkg -target /
```

不用终端的替代路径：系统设置 → 隐私与安全性 → 在弹出阻止对话框后点"仍要打开"。

安装器将二进制放入 `/opt/fusion-desk`，把运行时 home 复制到 `~/.fusion-desk`，并注册用户 LaunchAgent（`com.fusion.desk.{host,relay,web}`）。除下次登录外不会自动启动；见下文「首次运行」。

### 方式 B — macOS 源码构建

需要 Rust（stable，aarch64）与 Node/Bun（Web UI）：

```bash
git clone https://github.com/dahai80/fusion-desk.git
cd fusion-desk
bash scripts/build.sh              # 二进制 + Web UI
bash scripts/package-macos.sh      # 带版本号的 tarball
bash scripts/install-local.sh build/fusion-desk-*.tar.gz
```

### 方式 C — Linux（Ubuntu，x86_64）— 实验性

Linux 宿主支持可编译，但**尚未在真实机器上验证**；验收完成前请视为实验性。

```bash
bash scripts/build-linux.sh        # musl 静态二进制（需 musl 工具链）
bash scripts/package-linux.sh      # 含 systemd 用户单元的 tarball
bash scripts/install-linux-local.sh build/fusion-desk-*-linux-x86_64.tar.gz
# 一次性 root 步骤（X11 会话环境导入），然后：
sudo cp ~/.fusion-desk/share/systemd/95fusion-desk-import /etc/X11/Xsession.d/
systemctl --user enable --now fusion-desk-relay.service fusion-desk-web.service
systemctl --user start fusion-desk-host.service   # 在 X11 会话内执行
```

### 方式 D — Windows — 实验性

Windows 宿主支持可编译（mingw 交叉检查），但**尚未在真实机器上验证**。

```powershell
# 在 macOS/Linux 交叉或本地构建：
bash scripts/build-windows.sh
# 在 Windows 机器上，普通 PowerShell 中：
powershell -ExecutionPolicy Bypass -File packaging\windows\install.ps1 -Pkg fusion-desk-*.tar.gz
```

`install.ps1` 注册登录计划任务（`FusionDeskHost` 崩溃后不自动重启；`FusionDeskRelay`/`FusionDeskWeb` 自动重启）。

## 首次运行

### 1. 配置宿主

复制配置示例并填写：

```bash
mkdir -p ~/.fusion-desk/etc
cp ~/.fusion-desk/share/config/*.example.toml ~/.fusion-desk/etc/
# 编辑 etc/host.toml、etc/relay.toml、etc/web.toml
```

宿主首次启动时生成 6 位控制码与配对密钥；密钥只存在 `~/.fusion-desk`，永不同步。

### 2. 启动服务（macOS）

```bash
bash ~/.fusion-desk/bin/start.sh start relay web
# 宿主运行在你的 GUI 会话中：
launchctl load ~/Library/LaunchAgents/com.fusion.desk.host.plist
launchctl start com.fusion.desk.host
```

### 3. 信任 Web 证书

在每个控制设备上安装并信任 Web TLS 证书。见 [docs/certificate-enrollment.md](docs/certificate-enrollment.md)。

### 4. 连接

在手机或另一台电脑的 Chrome 中打开 `https://<宿主网格IP>:<web端口>`，用 `web.toml` 中的用户名（默认 `admin`）和 Web 密码登录，输入宿主 6 位控制码，选择画质档位。

## 日常使用

- **旁观**：打开控制台，选 *View only*，只看不碰会话。
- **介入**：选 *Remote desktop* 获得完整键鼠；会话走专网，网格可达之处皆可操作。
- **画质档位（会话内热切）**：*Balanced*（1080p·30fps·4 Mbps）适合监看；需要读小字用 *HD* 或 *Original*；弱网用 *Data saver*。另有分辨率上限与自适应码率；切换即时生效，无需重连。
- **触控** — 点按即可单击。放大后单指滑动可平移，双指捏合可缩放，双击恢复适配。浏览器里按住至圆环出现，拖动选中一段文字，松手点「复制」或「粘贴」。只选一个词时，长按松手后点「选择文字」。
- **输入** — 在开启辅助功能权限的 Mac 上点按可编辑字段，或点工具栏键盘按钮。组字中的文本留在本地（带下划线），确认后才发送；密码与未确认字段脱敏显示。
- **剪贴板** — Mac 已授权辅助功能时，点按可编辑位置可以选择文字或在光标处粘贴。原生客户端还可长按半秒直接选词。复制和粘贴使用远端编辑器的快捷键，访问本机剪贴板需要系统允许。浏览器关闭剪贴板同步时，快捷键使用远端剪贴板。每次最多传输 1 MiB 的 UTF-8 文本。新版主机确认写入后，客户端按顺序发送粘贴和等候中的按键。旧版主机只能确认请求已排队。
- **直连终端**：不传完整桌面直接 shell 进宿主（默认关闭；在 `host.toml` 中开启）。
- **会话结束**：关闭标签页即结束会话；宿主可配置断开即锁屏（`lock_on_end`）。

### Web 账户与会话

登录表单支持浏览器密码管理器。「记住此设备」默认开启：会话最长保留 7 天，用户名预填 30 天 — 共享设备请取消勾选。登出会清除两个 cookie。Web 服务会话保存在内存中，重启服务需重新登录。

在 **Settings → General → Web account** 中选 **Change password**（15–128 字符）。保存后所有浏览器立即登出，宿主配对码不受影响。见[恢复与升级](docs/operations.md#web-account)。

## 原生移动控制端（开发中）

**浏览器控制台仍是生产路径**。并行地，共享 Flutter 控制端（`app/`，原生硬件视频解码）正在为 **Android**、**iOS** 与**鸿蒙**开发：

- **Android（真机已验证）**：首帧、双显示器切换、远程输入、系统 IME 文本上屏、键栏、画质档位、跨设备剪贴板同步，均已对 macOS 宿主真机验证。
- **鸿蒙**：基于自维护 Flutter fork（stock 3.22.1 + OpenHarmony SIG delta），可构建 debug HAP 并通过共享控制端测试套件（419/419）；设备侧签名与系统 Scan Kit 扫码导入已真机验证。
- **iOS**：模拟器可构建并进入登录界面。
- **面向开发者的移动 UX**：整段手势的捏合/滚动消歧、单连接多显示器切换、系统 IME 导航键透传、键盘上方键栏（`Esc`、`Tab`、原子化 `Shift+Tab`、锁存 Ctrl/Alt/Cmd、方向键）。

长按半秒选中一个词，继续拖动可扩大选区。松手后用底部工具栏的「复制」或「粘贴」。点按可编辑位置仍可打开光标菜单。

显示首帧后，若控制通道连续两次探测超时，应用会重新连接，等新画面显示后再恢复输入。不会重新发送未确认的点击和文字。使用默认画质时，建立连接耗时达到 1.5 秒或因控制超时重连，会先用 **Saver**（720p、24 帧/秒、1.2 Mbps）。已保存或手动选择的画质优先。

### 手动更新手机应用

登录页的 **设置 → 检查更新**（Settings → Check for updates）随时可手动执行同样的检查。页面显示已安装的版本和构建号，并查找有匹配安装包的较新稳定版。网关地址、登录信息和配对码不会发给 GitHub。

手机应用还会在登录页稳定后自动静默检查一次：有新版本时弹出同一个对话框；已是最新版或检查失败时保持安静。

- **Android** 下载并打开 APK，按系统提示确认更新。覆盖安装需要包名和签名一致。
- **iOS** 可交给已配置的 [SideStore](https://docs.sidestore.io/zh/docs/advanced/url-schema) 签名安装，也可下载 IPA 后自行签名。应用会跳过仅供特定设备使用的个人签名包。
- **鸿蒙** 下载匹配的已签名 HAP 后，用部署工具安装。设备签名需包含当前手机。应用会跳过未签名包。

暂时没有适用的安装包时，仍可查看发布说明。旧版用户需要先安装一次包含此功能的版本。

web 服务端也会监测同一个发布源：启动后每隔 `[update] interval_hours`（默认 12 小时）读取仓库最新版本，写入日志，并向已登录的控制器提供 `GET /api/server/update-status`。设置 `[update] enabled = false` 可完全关闭对外请求；服务端永远不会下载或替换自身。

### 一键扫码与链接导入

Mac 上安装并运行 fusion-desk 后，生成一键导入链接与二维码：

```bash
~/.fusion-desk/bin/fusion-desk-qr
```

该工具读取实时网关地址、当前宿主会话码与 Web TLS 证书，输出 `fusiondesk://connect` 链接与 ANSI 二维码（`brew install qrencode` 可渲染二维码；不装也仍会打印链接供手动粘贴）。Flutter 应用内点 **Scan QR**（鸿蒙端走系统 Scan Kit platform channel），对准终端扫码，然后输入访问密码。**密码绝不写入二维码或链接** — 链接只携带端点、会话码与证书指纹。

> **发布门槛状态**：原生应用**尚未达到生产可用**。真机场景矩阵、iOS 真机证据、鸿蒙 mitmproxy 负向 pinning 与 deep link 门、签名移动端发布、72 小时连续训练浸泡仍未完成。
>
> 详见：[docs/mobile-controller.md](docs/mobile-controller.md) · [docs/mobile-verification.md](docs/mobile-verification.md) · [docs/verification/native-release-gate.md](docs/verification/native-release-gate.md)

## 运维与回滚

- 部署手册：[docs/deployment.md](docs/deployment.md)
- 恢复、升级、回滚：[docs/operations.md](docs/operations.md)
- 证书信任安装：[docs/certificate-enrollment.md](docs/certificate-enrollment.md)

升级：新 tarball 直接覆盖旧安装 — 安装器把上一版本保留在 `~/.fusion-desk/versions/`，可即时回滚。

## 安全姿态

fusion-desk 处处**默认失败关闭**：

- **零公网暴露**：中继仅回环监听；外部访问只走私有网络。fusion-desk 不开任何公网端口。
- **拒绝 TOFU 与通配符**：强制中继指纹锁定；通配符监听与缺失证书在启动时即拒绝。
- **加固的浏览器会话**：强制 HTTPS 登录，随机可撤销的内存会话。不记住设备时会话 30 分钟空闲或 12 小时总时长过期。账户变更要求匹配的 HTTPS Origin。
- **零密钥二维码**：配对密钥只存在 `~/.fusion-desk`，永不同步、永不入库；二维码导入链接不含访问密码。
- **最小攻击面**：无后台开发更新器、无特权助手、无第三方中继或托管客户端。可选断开自动锁屏（`lock_on_end`）。

## 反馈与生态

fusion-desk 开源且持续演进。欢迎下载试用并反馈：

- Issue 与功能建议：[github.com/dahai80/fusion-desk/issues](https://github.com/dahai80/fusion-desk/issues)
- 联系邮箱：121743945@qq.com
- 了解完整的 100% 本地优先 AI 生态：[github.com/dahai80](https://github.com/dahai80)

## 许可证

fusion-desk 采用 Apache License 2.0。见 [LICENSE](LICENSE)。

保留的第三方源码遵循其原许可证与声明。Airhand 源码基线为 MIT 许可（见 [`third_party/AIRHAND-LICENSE`](third_party/AIRHAND-LICENSE) 与 [`third_party/NOTICE`](third_party/NOTICE)）。




