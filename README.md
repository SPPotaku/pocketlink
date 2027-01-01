# PocketLink

**把你的安卓手机，变成 AI 的工位机。**

PocketLink 是一个面向普通用户的 KernelSU / Magisk / APatch 模块：一包刷入，自动装好三件套，让你的 AI 助手（Muse、Claude Code、Codex 等）能通过 Tailscale 私有网络远程操作这台手机——读屏、点击、输入、开应用、跑命令、盯消息，不占主屏的 VPN 槽位，不用公网 IP，不用端口转发。

超轻联网版仅约 30KB，组件全部从官方 GitHub Release 下载并校验 SHA-256，已有组件自动跳过。

> **网络说明**：Online 版需要能访问 GitHub 的网络（建议先开 VPN）。刷入阶段只做秒级检测，不卡刷入界面；缺失组件请在重启后打开 WebUI 一键异步下载（均校验官方 SHA-256，已有组件直接跳过）。

## v2.2.11 更新

- **修复一键重连期间双开 `net_watcher` 的竞态**：`sshd_guard.sh` 检测到未过期的 `reconnect.lock`（≤60s）时暂缓互拉 `net_watcher.sh`；`net_watcher.sh` 启动前增加 `/proc/*/cmdline` 全进程单实例检查，不再仅依赖 pidfile。
- **真数据面探活**：每 30 秒探测 `BackendState` + `Self.Relay` + `LastHandshake` + `tailscale ping`，连续 2 次失败触发重启；飞行模式 / 无物理 IP / 无在线对端时自动跳过防误杀。自愈耗时取决于中继与握手情况，真机持续验证中，通道未恢复时可用 WebUI 一键重连。
- **优雅重启**：SIGTERM 后轮询等待进程退出（上限 5 秒），超时才 SIGKILL；弃用上游有 `post_down` bug 的 `tailscaled.service restart`。

## 它能干什么

- **远程操控**：AI 通过 SSH 开应用、跑系统命令，通过 droid-mcp 无障碍桥读屏、找控件、点击、输入
- **不占 VPN**：Tailscale 以 Root 守护进程运行，与你手机上的代理 VPN 共存
- **断线自愈**：真数据面探活（不只看控制面在线），通道僵死时自动重启恢复，WebUI 可一键重连兜底
- **一键重连**：WebUI 状态面板 + 一键重连，物理 IP、节点状态、守护进程一目了然
- **安全收紧**：一键关闭 SSH 密码认证（语法校验 + 失败回滚），只留公钥登录
- **开机自启**：重启后自动拉起 sshd 与守护进程，无人值守

## 三件套（官方来源，刷入后 WebUI 一键下载）

| 组件 | 版本 | 作用 |
| --- | --- | --- |
| Magisk-Tailscaled | v2.0.0.1 | 私有组网，不占 VPN 槽位 |
| Termux | v0.118.3 arm64 | sshd 远程终端（8022） |
| droid-mcp | v0.23.0 arm64 | 无障碍 MCP 桥（8080，Bearer 令牌） |

官方 SHA-256：

1. Magisk-Tailscaled `v2.0.0.1`：`80fd8ae228a38eeac5e1c4a0b311c5197eabb69f0b5ae907beb7538b77d0dedb`
2. Termux `v0.118.3`（`arm64-v8a`）：`72fdb596045116bf5ba1b5bdf5b26fddb9acc0bd074ad9f2da9eb0ae85e83a4e`
3. droid-mcp `v0.23.0`（`arm64-v8a`，Apache-2.0，API >= 28）：`b74dbe54891e09afbd43e69110adb6c8c219ae35ed95e9a070fb21c3502f0b05`

## 安装

1. 手机已 Root（KernelSU / Magisk / APatch），arm64
2. 下载 Release 里的 zip，在管理器里刷入
3. 重启后打开模块 WebUI，点一键补装三件套（需能访问 GitHub，建议先开代理）
4. 按 WebUI 引导：登录 Tailscale、设置 SSH 公钥、开启 droid-mcp 无障碍并复制令牌
5. 把 WebUI 显示的 Tailscale 地址和令牌给你的 AI，即可开始远程操控

## 使用建议（真机实测）

- 打开/切换应用走 SSH monkey，不受后台启动限制
- 读屏、点击、输入走 droid-mcp；微信等自绘界面无障碍树为空时，改截图 + 坐标
- droid-mcp 默认监听 *:8080，靠 Bearer 令牌鉴权，请配合 Tailscale ACL 并定期轮换令牌
- SSH 建议尽快用 WebUI 一键关闭密码认证，只留公钥

## 自测

```
su -c 'sh /data/adb/modules/pocketlink/tools/selftest.sh'
```

## 免责声明

本模块需要 Root 权限。远程操控、自动化操作第三方应用可能违反其服务条款，风险自担。请勿用于批量骚扰、刷量等滥用行为。支付和不可撤销操作请始终由机主本人确认。

## License

MIT

## 功能介绍

### 远程操控

- SSH 通道（8022）：开应用、跑命令、传文件、改配置，Root 权限全开
- MCP 通道（8080）：读屏、找控件、点击、长按、滑动、输入、截图、通知、闹钟，约 150 个工具
- 双通道分工：开应用走 SSH（不受后台启动限制），界面操作走 MCP

### 组网与保活

- Tailscale Root 守护进程组网，不占 VPN 槽位，与代理 VPN 共存
- 真数据面探活：30 秒一轮查 BackendState + Relay + 握手时间 + peer ping，连续失败触发自愈重启
- IP 变化监听、飞行模式/无网自动跳过防误杀
- sshd 守护：指数退避拉起，校验监听端口与 SSH banner
- 开机自启、Doze 白名单、进程保活

### WebUI 面板

- 实时状态：Tailscale 节点、物理 IP、守护进程、组件安装情况
- 一键补装三件套（异步下载，SHA-256 校验，进度实时显示）
- 一键重连、一键关闭 SSH 密码认证（校验+回滚）
- MCP 接入命令一键复制

### 安全

- 组件全部官方来源 + SHA-256 校验
- SSH 公钥登录，一键关密码认证
- MCP Bearer 令牌鉴权，建议配合 Tailscale ACL
- 卸载干净：停守护、撤白名单、摘无障碍条目、删状态目录

## 技术介绍

### 架构

```
AI 助手（云端/电脑）
   │  Tailscale 私有网络（WireGuard 加密）
   ├─ SSH :8022 ──── Termux sshd ──── 系统命令 / 开应用 / 文件
   └─ MCP :8080 ──── droid-mcp ───── 无障碍读屏 / 点击 / 输入
手机端守护：net_watcher（数据面探活）+ sshd_guard + keepalive
```

### 为什么不用官方 Tailscale App

官方 App 占用安卓唯一的 VPN 槽位，会顶掉代理 VPN。PocketLink 用 Magisk-Tailscaled 以 Root 守护进程运行 tailscaled，走内核 TUN，不占 VPN 槽位，两条网络共存。

### 为什么探活要打数据面

Tailscale 控制面在线不等于数据面通：换网络后常见控制面假在线、数据面僵死，SSH/MCP 全部超时。PocketLink 每 30 秒真 ping 对端节点，连续 2 次失败才重启 tailscaled，飞行模式和无物理 IP 时跳过，避免误杀。

### 为什么开应用走 SSH

安卓后台启动限制会拦截后台服务 startActivity，MCP 的 launch_app 在桥非前台时可能报 success 却没切前台。SSH 用 monkey 以 Root 身份启动，不受限制。界面操作则走 MCP 无障碍，远快于 uiautomator dump。

### 已知限制

- 微信等自绘界面无障碍树为空，需截图 + 坐标操作
- droid-mcp 监听 *:8080，依赖令牌鉴权，请配合 Tailscale ACL
- Online 版首次补装需能访问 GitHub
- 仅 arm64，Android 9+（API 28+）
- 通道走中继时延迟较高（实测可达十几秒），直连取决于网络环境；自愈未恢复时用 WebUI 一键重连

## ☕ 请作者喝一杯咖啡

PocketLink 帮到你的话，可以请作者喝一杯咖啡，感谢支持！

| 微信支付 | 支付宝 |
| :---: | :---: |
| <img src="assets/wechat-pay.jpg" width="220" alt="微信支付"> | <img src="assets/alipay.jpg" width="220" alt="支付宝"> |
