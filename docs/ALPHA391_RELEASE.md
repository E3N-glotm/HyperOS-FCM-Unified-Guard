# alpha.39.1 — FCM IPv4 DNS 与框架启动恢复

- 默认启用 FCM 进程内 IPv4 A 查询。当前物理网络 DNS 的 UDP 失败或响应截断时，在同一网络、同一 DNS 服务器上尝试 TCP DNS；总预算 3.6 秒。
- 保留主域名及 alt1–alt8 白名单、网络绑定、响应验证及原生 Google TLS。无 APN、IPv6、全局 DNS、hosts 或代理路径改动。
- 在原有单一事件 worker 内持久化专用解析成功/回退原因，双文件合计约 128 KiB。记录仅用于诊断；当前 GMS PID、UID、进程起始时间、boot ID、NetId 和新鲜地址均需匹配，再独立验证 Google TLS 才允许 GMS-only 恢复。
- 专用模式不依据外部 libc DNS 失败进入共享 DNS 修复，不进行未经验证的 GMS 强制重启；软重连由既有调度器限频，长期故障冷却 10 分钟。
- Android 启动完成且缓存挂载和哈希核验通过后，提前写入静态框架 boot-specific acknowledgement。重复 post-fs-data 不再重复挂载或误判上次启动。正常重启证据、完整缓存验证且未用过重试预算时，允许一次下次正常启动试验；真正未确认的重复失败仍隔离。无自动重启或运行中框架挂载。
- alpha.39 历史 Release 保留不变。本次版本号 alpha.39.1 / versionCode 40040。
- 仍需启用后的蜂窝整夜验证及实际消息送达测试；运营商 IPv4 TCP 路径真实不可达时不能保证恢复，且不会改用代理。
