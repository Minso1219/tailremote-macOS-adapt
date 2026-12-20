# MacRemote (`tailremote-macOS-adapt`)

个人使用的 macOS 局域网远程桌面工具，改编自开源项目 [tailremote](https://github.com/LewisOrton/tailremote)（遵循原 `AGPL-3.0` 协议，详见 [`LICENSE`](LICENSE)）。

## 改造内容

- **局域网 Bonjour / mDNS 自动发现（`_tailremote._tcp.`）**：
  - 未连接 Tailscale 时，也能在 **My Devices** 与菜单栏中自动扫描并发现同一局域网内的其他 `MacRemote` 设备。
  - 启动后持续扫描局域网设备；仅在开启 **Direct Network** 且监听就绪时对外广播本机（自动跟随自定义端口）。
  - 广播数据仅包含非敏感元信息（`v`、`id`、`name`、`deviceType`），**不广播访问口令（Token）**；点击扫描到的设备后直接打开 `http://<ip>:<port>` 输入口令连接。
  - 与 Tailscale 共存时自动去重，在线 Tailscale 节点优先，纯局域网节点标记为 `LAN`。
  - 自动过滤本机广播及无效/代理虚拟网卡地址（`127.x`、`169.254.x`、`198.18.x`、`198.19.x`）。
- **独立应用名称**：构建与安装产物命名为 `MacRemote.app`。

## 安装与使用（Apple Silicon · macOS 13+）

### 方式一：通过 Release 安装包
1. 从 [Releases](https://github.com/Minso1219/tailremote-macOS-adapt/releases) 下载 `MacRemote-arm64.dmg`，将 `MacRemote.app` 拖入「应用程序」文件夹（局域网内两台 Mac 均需安装）。
2. 如首次启动遇到系统拦截，右键 `MacRemote.app` → **打开**，或执行：
   ```bash
   xattr -cr /Applications/MacRemote.app
   ```
3. 在被控端 Mac 上开启 **Direct Network**，并授予「本地网络」「屏幕录制」「辅助功能」权限。

### 方式二：本地源码编译安装
```bash
./tailrtc/scripts/build_mbedtls_min.sh
./macos/install.sh
```
