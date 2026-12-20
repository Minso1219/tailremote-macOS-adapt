# MacRemote (`tailremote-macOS-adapt`)

个人使用的 macOS 局域网远程桌面工具，改编自开源项目 [tailremote](https://github.com/LewisOrton/tailremote)（遵循原 `AGPL-3.0` 协议，详见 [`LICENSE`](LICENSE)）。

## 改造内容

- **局域网 Bonjour / mDNS 自动发现（`_tailremote._tcp.`）**：
  - 未连接 Tailscale 时，也能在 **My Devices** 与菜单栏中自动扫描并发现同一局域网内的其他 `MacRemote` 设备。
  - 启动后持续扫描局域网设备；仅在开启 **Direct Network** 且监听就绪时对外广播本机（自动跟随自定义端口）。
  - 广播数据仅包含非敏感元信息（`v`、`id`、`name`、`deviceType`），**不广播访问口令（Token）**。
  - 与 Tailscale 共存时自动去重，在线 Tailscale 节点优先，纯局域网节点标记为 `LAN`。
  - 自动过滤本机广播及无效/代理虚拟网卡地址（`127.x`、`169.254.x`、`198.18.x`、`198.19.x`）。
- **口令展示与链接粘贴优化**：
  - 被控端 Direct Network 卡片中直接醒目显示 6 位口令，点击即可一键复制。
  - 控制端网页口令输入框支持直接输入 6 位口令，或直接粘贴完整分享链接（`/t/XXXXXX`、`?token=XXXXXX`）自动提取口令连接。
- **独立应用名称与 Bundle ID**：构建与安装产物命名为 `MacRemote.app`（`com.minso.macremote`），与原版 `TailRemote.app` 权限完全隔离。

## 安装与使用（Apple Silicon · macOS 13+）

> **个人 / AI 安装必读（未公证放行说明）**
>
> 本项目为个人自编译版本，采用本地 ad-hoc 签名，**未经过苹果付费公证（Notarization）**。从 GitHub Release 下载并在另一台 Mac 安装后，macOS Gatekeeper 会拦截启动并提示“无法验证是否包含恶意软件”。安装后请务必执行下方终端指令解除下载隔离标记（只需执行一次）。

### 方式一：通过 Release 安装包（推荐）
1. 在局域网内的两台 Mac 上从 [Releases](https://github.com/Minso1219/tailremote-macOS-adapt/releases) 下载 `MacRemote-arm64.dmg`，将 `MacRemote.app` 拖入 `/Applications`（应用程序）文件夹。
2. 若本机此前运行过原版 `TailRemote.app`，先退出以免占用 `7444` 端口：
   ```bash
   killall TailRemote 2>/dev/null || true
   ```
3. **解除 macOS 下载隔离限制并启动（关键步骤）**：
   ```bash
   xattr -cr /Applications/MacRemote.app
   open /Applications/MacRemote.app
   ```
   *(若不使用终端，也可在弹出拦截提示点「完成」后，前往「系统设置 → 隐私与安全性」最下方点击「仍要打开」。)*
4. 首次运行按提示授予 **本地网络（Local Network）**、**屏幕录制**、**辅助功能** 权限；在被控端开启 **Direct Network** 即可被同局域网的另一台 Mac 自动发现。

### 方式二：本地源码编译并安装到 `/Applications/MacRemote.app`
```bash
./tailrtc/scripts/build_mbedtls_min.sh
./macos/install.sh
open /Applications/MacRemote.app
```
