更新说明（v1.0.55 / Build 64）

投屏缓冲画像、帧预算与主线程打点（JiheDrive/ZYNPGMirror/CastPerformanceKit.swift）
CastBufferProfile：提供「低延迟 / 均衡 / 稳帧」三档（30/25/20fps、3.2/2.4/1.8Mbps、1/2/3 帧缓冲），支持根据丢帧率/编码耗时自动降档。
NaviFrameBudget：按目标帧率控制帧提交间隔，防止堆积发热。
MainThreadMarks：记录主线程渲染/任务耗时（最近 200 条），统计 P95、最大值及卡顿次数（>33.3ms）。

联合日志打包分享（JiheDrive/Features/Diagnostics/LogShareService.swift）
纯 Swift Stored ZIP 打包，一键收集诊断摘要、主线程打点、续航/胎压统计与本地最近 10 个 .log/.txt/.ips 日志（单文件 ≤2MB），生成 ZEENO-Logs-<时间>.zip。

配置备份与迁移（JiheDrive/Core/ConfigTransfer.swift）
导出/导入非敏感 UserDefaults 配置为带版本校验的 JSON（自动跳过 Keychain、Token、Cookie、Password、API Key 等敏感键）。

续航自学习与充电时长估算（JiheDrive/Core/RangeLearner.swift）
基于指数滑动平均（EMA）按真实骑行段学习 km/%，输出保守/标准/激进三档估算，并内置按 88% 效率的充满时长计算器。

胎压趋势与慢漏气提醒（JiheDrive/Core/TireTrend.swift）
记录前后轮历史胎压（最多 120 条，5 分钟节流），计算前后轮均值、波动及较均值低 >= 0.25 bar 时的慢漏气预警。

Token 续期探活助手（JiheDrive/Core/TokenRenewal.swift）
检查凭证剩余有效期，距过期不足 24 小时给出提醒。

系统快捷指令 / Siri（JiheDrive/App/ZeenoShortcuts.swift）
新增 iOS 16 AppIntents：StartCarPlayCastIntent（「开始 CarPlay 投屏」）和 OpenThemeDashboardIntent（「切换主题仪表」）。

统一入口页面（JiheDrive/Features/Settings/EnhancedToolsView.swift + SettingsView.swift）
在「我的 → 系统诊断」下新增 「实用工具与优化」 入口，并同步升级 JiheDrive/Info.plist 至 1.0.55 (64)。

使用方法
打开入口：进入 App → 我的 → 系统诊断 → 实用工具与优化。
投屏性能与缓冲：切换「低延迟 / 均衡 / 稳帧」，打开「弱网/高负载自动降档」即可生效；点击「刷新性能计数」查看 P95 耗时和卡顿次数。
配置备份 / 恢复：
换机或重装前点 「导出配置备份（JSON）」 存到文件/iCloud；
新装后点 「导入并恢复配置」 选中备份 JSON，恢复完成后重启 App 生效。
联合日志打包：遇到问题时点 「打包联合诊断日志（ZIP）」，直接通过系统分享发出来排查。
续航与充电估算：输入当前电量 %、电池 Wh、充电功率 W，立即给出预计充满时间；累积骑行段后自动显示保守/标准/激进续航。
Siri 与快捷指令：在 iOS「快捷指令」App 中搜索 ZEENO，可添加「开始投屏」或「切换主题仪表」，也可绑定到蓝牙连车自动化。

Xcode 接入小提示
所有新增 Swift 文件已通过括号与定界符平衡检查（remaining=0），因当前为 Linux 沙盒无 Xcode / iOS SDK，请拉回 Xcode 重新运行 xcodegen（如使用）并编译验证。
后续按需补三处轻量业务挂钩即可让实时统计自动跑起来：
编码/投屏循环里调用 NaviFrameBudget.shared.shouldAcceptFrame() 与 CastBufferProfile.shared.recordFrame(...)；
骑行结束/胎压更新回调里调用 RangeLearner.shared.recordSegment(...) 与 TireTrend.shared.record(...)；
根视图/投屏控制器监听 .zeenoShortcutStartCast 和 .zeenoShortcutOpenThemeDashboard 通知触发动作。