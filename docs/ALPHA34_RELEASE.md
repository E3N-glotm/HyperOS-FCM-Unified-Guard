# HyperOS FCM Unified Guard v0.4.0-alpha.34

## 修复：离线开机误报“严重故障”

统一模块原先只要 GcmService 报 disconnected，就把 FCM 标红并将总状态升为“检测到严重异常”，即使手机开机后尚未连接 Wi-Fi/蜂窝网络，或者网络有连接但尚未通过 Android INTERNET+VALIDATED 验证。本版不再把“未联网、网络未就绪、检测不可用”当作 FCM 故障。

- **灰色（待核验）**：开机尚未联网、默认网络无 VALIDATED、首次观测到 FCM 断连、诊断信息不可用，以及开机初始化阶段尚未启动的正常守护进程。
- **黄色（已确认异常）**：在同一个已验证默认网络上，至少持续 2 分钟、经状态检查再次确认 GMS 仍断连。
- **红色（严重故障）**：在同一个已验证默认网络上，持续至少 10 分钟、经状态检查确认仍断连。与 FCM 无关的实际后端失败、已确认的双模块冲突仍可独立报告。
- 使用真实的当前默认 NetID 与 `nc{[ Capabilities:` 判断网络是否 VALIDATED；不会以开关、历史 EVER_VALIDATED 或过大的 dumpsys Shell 变量猜测结果。
- 识别开机 Boot ID 和网络切换，避免上一轮/上一次开机的断连计时立即继承为新故障。

## 修复：离线阶段不做无效自愈

FCM Guard 在 Android 明确无有效默认网络或网络未验证时，不再反复清理 DNS 或触发无意义的 MCS 重连与 GMS 重启；恢复联网后先允许 GMS 自己重新握手，再重新开始当前有效网络下的故障计时。OEM 查询无法判断时继续保留现有的受限恢复逻辑，不会因为接口不兼容而直接关闭自愈。

保留 alpha33 的 DNS/Box 分级自愈、备用 MCS 443 实际 Socket 验证、按故障预算限制的 GMS-only 兜底、原生深度休眠唤醒/短时 Wakelock，不增加常驻监控或后台高频唤醒。

## 安装、安全性与验证范围

本版以官方 alpha33 发布包为 SHA256 固定基线，完整保留 Zygisk、PowerKeeper Runtime DEX、alarmtimer、TCP keepalive、安装/卸载脚本及所有其他功能组件；仅修改 FCM Guard、状态脚本、版本信息，增加一个纯只读网络状态解析脚本和此说明。

安装前关闭旧版 Millet Guard，避免双模块竞争；请通过 Magisk 正常更新统一模块。升级不清除 GMS/微信应用数据和 Token，也不会卸载现有 FCM Live APK。首次开机未联网时展示灰色待核验是正常现象，联网后状态应随真实 GMS 连接更新。

已包含离线开机、未验证网络、真实网络重连、跨 Boot ID、Android 17 大型 dumpsys、连续断连升级的自动化回归；**不承诺绝不断连，也不把 CI 通过等同于跨机型夜间实测**。
