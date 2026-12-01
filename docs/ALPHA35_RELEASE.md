# HyperOS FCM Unified Guard v0.4.0-alpha.35

## 修复目标与取证结果

2026-12-01 凌晨发生约 2 小时 12 分 FCM/MCS 断连。真实网络为蜂窝 NetId 216，`dns_differential/history.tsv` 连续报告物理 DNS 与 Box 捕获 DNS 可解析而 GMS UID 的 Android libc 解析失败；已知 IPv6 被 Box 禁用，而该蜂窝网络的两个 IPv6 DNS 服务器有持续 `INTERNAL_ERROR`。用户在同一时间的多次 GMS-only 重启与 Box 重启未能解决。**尚不能仅凭这些记录断言 IPv6 就是唯一根因**。

另外，原统一模块和现有 Box iptables 均给 GMS UID 的 TCP 5228–5230 无条件设置了 `RETURN` 直连绕过。对 Wi-Fi 上能直连的 Google MCS 目标，这通常是低开销优化；但当蜂窝直连目标受阻时，也会把本应由 Box 代理的连接持续绕开。原有临时 hosts 恢复对候选 MCS IP 仅验证 GMS-UID 直连 TLS；一旦该直连被阻断，所有候选均判失败，即使 Box 另外可以连接。

## alpha35：按真实网络与证书验证的受限备用路径

- 保留现有直连模式作为默认路径。没有真实断连时不运行新增 TLS 探针，也不更改路由。
- 仅在**同一已验证的蜂窝网络 FCM 故障持续至少 15 分钟**、原有 Android DNS/Box/软重连未恢复、且物理 DNS 得到候选 IPv4 时，试验备用方式。
- 先用 UID 0/GID 0 的 Box 捕获路径验证候选服务器的 **Google 可信 TLS 证书和 mtalk.google.com 主机名**。只有通过后，才在现有 Box `BOX_LOCAL` 链中临时添加 **GMS UID + 该单一公网 IPv4 + TCP 5228** 的透明代理 MARK，并以真实 GMS UID 再次验证 TLS。
- 两次证书验证都成功后，复用现有“在 netd Mount Namespace 中临时绑定 hosts + GCM_RECONNECT”的有限事务；**必须得到 GMS 自身已建立的、UID/IP/端口相匹配的真实 MCS Socket** 才视为恢复成功。
- 验证失败会撤销试验路由。成功后仅保留这一条经验证的目标规则；默认网络、开机 Boot ID、GMS UID 或 Box 状态发生变化时，自动撤销。Box 不存在、使用不支持的网络模式或系统检查不明时均不执行。不会重建 Box 全局规则、不清 GMS 数据、不更改 IPv6 或 DNS 服务器，也不增加常驻唤醒进程。
- 兼容 alpha34 的离线开机灰色状态、框架 10/10、现有 DNS 与 MCS423/5228–5230 检查；原有 native PowerKeeper/Zygisk、Kernel Alarm 与 TCP Keepalive 二进制逐字节不变。

## 验证边界

CI 回归覆盖精确 UID/IP/端口匹配、非法地址拒绝、Wi-Fi/正常在线零修改、Box 缺失、证书验证失败自动回滚、同一网络保持、网络切换及 Boot ID 清理；完整 Magisk ZIP 由官方 alpha34 的 SHA256 固定基线增量构建，并逐文件验证原生组件一致。

**尚未在真实受阻的蜂窝网络中再次复现该故障；这个更新提供的是有完整失败回滚和证书验证的自动恢复候选，并不代表已经证明根因唯一或绝不会再次长断连。** 建议保留完整恢复日志以便下一次真实夜间观察。
