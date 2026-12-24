# fusion-desk（中文说明）

从手机或另一台电脑的浏览器，私密地观察和操控一台**已登录**的桌面。面向长时间训练任务的旁观与介入：不建第二个会话、不新增公网暴露，全部流量走既有 Headscale/WireGuard 私有网络。基于 MIT 协议的 Airhand 源码加固改造并全面品牌化为 fusion-desk，见 `third_party/NOTICE`。

> English documentation: [README.md](README.md)。

## 界面预览

桌面端浏览器控制台：

![fusion-desk 控制台主页](docs/screenshots/console-home.png)

手机端（Android Chrome 布局）：

![fusion-desk 手机端控制台](docs/screenshots/console-mobile.png)

*截图展示控制台界面；Android/iOS/Windows 真机上的实时会话截图将随真机验收矩阵推进陆续补充。*

## 组件

| 组件 | 职责 |
|---|---|
| `fusion-desk-host` | 无头桌面控制台服务（屏幕采集、输入注入、配对） |
| `fusion-desk-relay` | 仅回环监听的中继封装（内嵌固定版本的服务端） |
| `fusion-desk-web` | 加固的 HTTPS 浏览器控制台（认证、会话、安全响应头） |
| `web-ui` | fusion-desk 浏览器界面（React/Tailwind，深色模式） |
| `app/` | 共享 Flutter 控制端，Android/iOS 原生硬件解码（开发中，未发布） |

## 原生移动端（开发中）

正在为 Android 与 iOS 构建共享 Flutter 控制端（原生硬件视频解码）。鸿蒙方面：自维护 Flutter fork（stock 3.22.1 + OpenHarmony SIG delta）已可构建 debug HAP 并通过共享控制端测试套件（374/374）；设备侧签名与真机验证已完成扫码导入、安全存储、遮罩链路与 Android 真机双指缩放手势，mitmproxy 负向门与 deep link 真机验证仍待完成。浏览器控制台仍是生产路径。原生应用尚未达到生产可用——真机验收、签名发布与 72 小时浸泡仍是未完成门槛。详见 `docs/mobile-controller.md`、`docs/verification/native-release-gate.md`、`docs/verification/harmonyos-flutter-spike.md` 与 `docs/verification/ios-android-typical-issues.md`。

### 首次安装一键导入（二维码与链接）

导入链接使用 `fusiondesk://` scheme，双端移动平台均已注册：扫二维码（相机）或从任意应用打开链接都会走同一条一键导入路径，导入前先拆除既有会话与令牌。鸿蒙端因 mobile_scanner 无 OHOS 实现，扫码改走系统 Scan Kit（platform channel），并保留手动粘贴兜底。严格证书 pinning 已按 `docs/superpowers/specs/2026-12-24-strict-cert-pinning-design.md` 实施（设备级 mitmproxy 负向门仍待真机验证）。

Mac 上安装并运行 fusion-desk 后，生成一键导入链接与二维码：

```bash
~/.fusion-desk/bin/fusion-desk-qr
```

该脚本读取当前网关地址、主机会话码与 Web TLS 证书，输出 `fusiondesk://connect` 链接和终端二维码（需先 `brew install qrencode`；未安装时仍输出链接供手动粘贴）。在 Flutter 应用中点击"扫码导入"，对准终端扫码，然后输入访问密码。密码绝不编入二维码或链接——只有地址、会话码和证书指纹参与传输。也可在"设置"页手动编辑网关地址、证书 SHA-256、默认会话码与配对码。

开发会话中，点击工具栏键盘按钮打开系统输入法。候选文字只保留在本地，提交后才作为远端输入发送。键盘打开时，编辑与导航键（删除、Esc、Tab、方向键、Home/End、翻页）直通远端主机，避免 Gboard 类输入法吞键。键盘上方提供按键条：Esc、Tab、Shift+Tab、可锁存的 Ctrl/Alt/Cmd 修饰键与方向键；Shift+Tab 作为原子组合键发送（用于切换远端 Claude Code CLI 的权限模式）。视频保持远端画面比例，占系统键盘上方剩余空间。双指缩放按整段手势识别，避免小幅连续缩放被误判为远端滚动。远端 Mac 有多台显示器时，会话工具栏提供 Display 1、Display 2 等选项；选择后复用现有主机 `view` 命令替换单路画面，不会另建连接。画质面板提供与浏览器控制台相同的预设（省流/平衡/流畅/高清/原生）、分辨率上限与自适应码率开关；选择通过链路 settings 命令对当前会话实时生效，重连后恢复默认。这些路径已有 Flutter 测试覆盖。Android 真机上首帧、双屏切换、远端输入、系统输入法上屏、按键条与画质面板均已对 macOS 主机验证；iOS 模拟器可构建并进入登录页。Android 签名发布管线已就绪，物理场景矩阵、iOS 真机证据与 72 小时浸泡仍未完成，不视为生产发布。

## 安装

### 方式一 — macOS 安装包（推荐）

从 [GitHub Releases](https://github.com/dahai80/fusion-desk/releases) 下载 `fusion-desk-<版本>.pkg`：

```bash
# 安装包未签名（暂无 Apple Developer ID），直接双击会被 Gatekeeper 拦截。
# 先清除隔离属性：
xattr -d com.apple.quarantine ~/Downloads/fusion-desk-*.pkg
# 然后双击安装，或直接命令行安装（绕过 Gatekeeper 弹窗）：
sudo installer -pkg fusion-desk-*.pkg -target /
```

不想用终端：被拦后到 系统设置 → 隐私与安全性 → 点"仍要打开"。

安装器将二进制放入 `/opt/fusion-desk`，运行目录复制到 `~/.fusion-desk`，并注册用户级 LaunchAgent（`com.fusion.desk.{host,relay,web}`）。除下次登录外不会自动启动，见下方「首次使用」。

### 方式二 — macOS 源码构建

需要 Rust（stable，aarch64）与 Node/Bun（web UI）：

```bash
git clone https://github.com/dahai80/fusion-desk.git
cd fusion-desk
bash scripts/build.sh              # 二进制 + web UI
bash scripts/package-macos.sh      # 版本化 tar 包
bash scripts/install-local.sh build/fusion-desk-*.tar.gz
```

### 方式三 — Linux（Ubuntu，x86_64）— 进行中

Linux host 代码已可编译，但**尚未在真机验收**；验收完成前视为实验性。

```bash
bash scripts/build-linux.sh        # musl 静态二进制（需 musl 工具链）
bash scripts/package-linux.sh      # 含 systemd user unit 的 tar 包
bash scripts/install-linux-local.sh build/fusion-desk-*-linux-x86_64.tar.gz
# 一次性 root 步骤（导入 X11 会话环境），然后：
sudo cp ~/.fusion-desk/share/systemd/95fusion-desk-import /etc/X11/Xsession.d/
systemctl --user enable --now fusion-desk-relay.service fusion-desk-web.service
systemctl --user start fusion-desk-host.service   # 在 X11 会话内执行
```

### 方式四 — Windows — 进行中

Windows host 已通过 mingw 交叉编译检查，但**尚未在真机验收**。

```powershell
# 在 macOS/Linux 交叉构建或原生构建：
bash scripts/build-windows.sh
# 在 Windows 机器上，普通 PowerShell 执行：
powershell -ExecutionPolicy Bypass -File packaging\windows\install.ps1 -Pkg fusion-desk-*.tar.gz
```

`install.ps1` 注册登录触发的计划任务（`FusionDeskHost` 崩溃后**不会**自动重启；`FusionDeskRelay`/`FusionDeskWeb` 会重启）。

## 首次使用

1. **配置 host**。复制配置模板并填写：

   ```bash
   mkdir -p ~/.fusion-desk/etc
   cp ~/.fusion-desk/share/config/*.example.toml ~/.fusion-desk/etc/
   # 编辑 etc/host.toml、etc/relay.toml、etc/web.toml
   ```

   host 首次启动会生成 6 位控制码与配对密钥；密钥只保留在 `~/.fusion-desk`，不会同步到任何地方。

2. **启动服务**（macOS）：

   ```bash
   bash ~/.fusion-desk/bin/start.sh start relay web
   # host 运行在你的 GUI 会话中：
   launchctl load ~/Library/LaunchAgents/com.fusion.desk.host.plist
   launchctl start com.fusion.desk.host
   ```

3. **信任 web 证书**。每台控制端设备都要做一次，见
   [docs/certificate-enrollment.md](docs/certificate-enrollment.md)。

4. **连接**。在手机或另一台电脑的 Chrome 打开 `https://<host-mesh-IP>:<web-端口>`，使用 `web.toml` 里的用户名（默认 `admin`）和网页密码登录，再输入被控端的 6 位控制码，选择画质档位。

## 网页账户

登录页默认勾选「在此设备上保持登录 7 天」，用户名会在本机预填 30 天。共用设备可取消勾选。浏览器的密码管理器可以保存和自动填充密码。退出登录会清除本站的会话和用户名记录，网页服务重启后需要重新登录。

打开 **设置 → 通用 → 网页账户 → 修改密码**，输入当前密码，再输入两次新密码（15 至 128 个字符，须与当前密码不同）。保存后所有设备要重新登录，被控端配对码保持不变。忘记密码时参照[恢复步骤](docs/operations.md#web-account)。

## 日常使用

- **旁观**：控制台选 *View only*，只看不动，适合盯训练进度。
- **介入**：选 *Remote desktop* 获得完整键鼠控制；会话走 mesh，tailnet 能到的地方都能用。
- **触控**　轻点执行单击，放大后单指滑动画面。按住约 0.4 秒，等圆环出现再拖动，就能移动远端窗口或选择文字。双指缩放，放大后双击恢复适应窗口。
- **打字**　Mac 开启辅助功能后，轻点识别到的输入框，手机会自动请求弹出键盘。浏览器拦截、识别太晚或应用没有提供输入框信息时，可点工具栏的键盘按钮。
- **输入预览**　快捷键上方显示这次在手机上输入的文字。下划线标出正在组词的部分，选词确认后才发送。密码框和未确认的输入框显示圆点。离开输入框后预览清空，不读取远端已有文字。
- **画质**：*Balanced*（1080p·30fps·4 Mbps）适合日常监督；需要看清小字选 *HD* 或 *Original*；弱网选 *Data saver*。
- **终端**：不开完整桌面会话，直接进 host shell（默认关闭，在 host 配置里开启）。
- **结束**：关掉标签页即结束会话；可在 host 配置开 `lock_on_end`，断开时自动锁屏。

## 运维

- 完整部署手册：[docs/deployment.md](docs/deployment.md)
- 恢复/升级/回滚：[docs/operations.md](docs/operations.md)
- 证书信任：[docs/certificate-enrollment.md](docs/certificate-enrollment.md)

升级：直接用新 tar 包重装——安装器会把上一版保留在 `~/.fusion-desk/versions/` 供回滚。

## 安全设计

- 网页账户通过 HTTPS 登录。取消保持登录后，会话在空闲 30 分钟或登录满 12 小时后失效。账户变更会校验请求来源。
- 中继证书指纹必须显式固定，拒绝 TOFU；拒绝通配监听；拒绝缺失证书——全部快速失败。
- 中继只监听回环；外部访问只能走私有 mesh。fusion-desk 不打开任何公网端口。
- 无开发更新器、无特权辅助进程、无第三方中继或托管客户端。密钥只留在部署主机，绝不入库。

## 状态

0.1.x：macOS（Apple Silicon）被控端 + 加固的浏览器控制端；Linux/Windows host 已可编译，真机验收进行中。控制端浏览器预期支持：macOS/Windows 上的 Chrome/Edge、Android Chrome、iOS Safari、鸿蒙浏览器——目前仅在 macOS Chrome 上完成验证，真机矩阵与 72 小时真实训练浸泡测试仍在进行中。所有者已于 2026-12-24 批准从 CrossDesk 切换到原生 Flutter 控制端；72 小时浸泡测试与真机矩阵验收门仍作为开放项跟踪。

## 许可

fusion-desk 采用 Apache License 2.0，见 [LICENSE](LICENSE)。保留的第三方源码沿用其原始许可，Airhand 源码为 MIT（见 `third_party/AIRHAND-LICENSE`）。
