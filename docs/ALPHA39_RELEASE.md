# alpha.39 — FCM IPv4 DNS 默认启用

- 默认启用 GMS 进程级 FCM IPv4 A 记录解析，安装包自带空的 root-owned fcm_ipv4_resolver.enable 标记。
- 仅接管 mtalk.google.com 与 alt1 至 alt8-mtalk.google.com；动态读取当前物理网络 IPv4 DNS，不硬编码目标地址，不修改 APN、IPv6、系统 DNS 或 hosts。
- 原生 Google TLS 认证不变；不要求 Box 或 LSPosed。VPN、Private DNS、非默认网络及不兼容场景回退原生解析。
- 保留 alpha.38-preview 完整原生库与守护脚本，字节不变；PowerKeeper 及其他组件不变。
- 2026-12-07 实机验证：GMS 主进程重启后 Hook 加载，mtalk.google.com 专用 A 查询成功，TCP 5228 建立连接，PowerKeeper 10/10，未观察到本次重启后 GMS 崩溃。
- 尚未完成启用后的整夜蜂窝网络、无 Box 独立环境和真实消息送达验证。IPv4 TCP 本身不可达时，DNS 机制不保证恢复连接。
- 关闭方式：删除模块根目录的 fcm_ipv4_resolver.enable，再重启目标 GMS 进程。更新模块会重新启用默认标记。
