# fusion-desk（中文说明）

从 Android、macOS、Windows 浏览器私密地观察和操控一台已登录的 macOS 桌面。面向长时间训练任务的旁观与介入：不建第二个会话、不新增公网暴露，全部流量走既有 Headscale/WireGuard 私有网络。基于 MIT 协议的 Airhand 0.5.3 源码加固改造并全面品牌化为 fusion-desk，见 `third_party/NOTICE`。

## 组件

| 组件 | 职责 |
|---|---|
| `fusion-desk-host` | 无头 macOS 控制台服务（屏幕采集、输入注入、配对） |
| `fusion-desk-relay` | 仅回环监听的中继封装（内嵌固定版本的服务端） |
| `fusion-desk-web` | 加固的 HTTPS 浏览器控制台（认证、会话、安全响应头） |
| `web-ui` | fusion-desk 浏览器界面（React/Tailwind，深色模式） |

## 快速开始

```bash
bash scripts/build.sh
bash scripts/package-macos.sh      # tar 包
bash scripts/package-installer.sh  # 双击安装的 .pkg（也可直接用 release 附件）
bash scripts/install-local.sh build/fusion-desk-*.tar.gz
# 把 share/config/*.example.toml 复制到 etc/ 并填写，然后：
bash start.sh start relay web
```

完整部署见 [docs/deployment.md](docs/deployment.md)；控制器证书信任见 [docs/certificate-enrollment.md](docs/certificate-enrollment.md)；恢复/升级/回滚见 [docs/operations.md](docs/operations.md)。

## 安全设计

- 强制密码认证；随机内存会话（30 分钟空闲 / 12 小时绝对过期），支持登出、防 CSRF、错误密码延迟、常数时间比较。
- 中继证书指纹必须显式固定，拒绝 TOFU；拒绝通配监听；拒绝缺失证书——全部快速失败。
- 中继只监听回环；外部访问只能走私有 mesh。
- 无开发更新器、无特权辅助进程、无第三方中继或托管客户端。密钥只留在部署主机，绝不入库。

## 状态

0.1.0：macOS（Apple Silicon）被控端 + 加固的浏览器控制端。控制端浏览器预期支持：macOS/Windows 上的 Chrome/Edge、Android Chrome、iOS Safari、鸿蒙浏览器——目前仅在 macOS Chrome 上完成验证，真机矩阵与 72 小时真实训练浸泡测试仍在进行中。全部验收门通过且所有者批准切换前，生产环境继续使用 CrossDesk。

## 许可

fusion-desk 采用 Apache License 2.0，见 [LICENSE](LICENSE)。保留的第三方源码沿用其原始许可，Airhand 源码为 MIT（见 `third_party/AIRHAND-LICENSE`）。
