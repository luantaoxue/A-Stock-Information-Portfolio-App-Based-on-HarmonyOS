# StockHarmonyApp 架构与原理文档

> 鸿股通 —— 基于 HarmonyOS ArkTS 的股票行情应用，支持自选分组、K线图表、价格提醒与桌面卡片。

---

## 一、项目概述

| 项目 | 说明 |
| --- | --- |
| 应用名称 | 鸿股通（StockHarmonyApp） |
| 技术栈 | ArkTS / ArkUI（Stage 模型） |
| 目标设备 | phone / tablet / 2in1 |
| 数据来源 | 本地行情服务器（腾讯财经数据，HTTP 接口）+ 确定性模拟数据兜底 |
| 持久化 | preferences（分组/规则/历史/卡片登记）+ 文件缓存（全A股目录） |

核心能力：

1. **实时行情**：HTTP 轮询本地行情服务器（3 秒周期），服务器不可用时自动回退确定性模拟数据；
2. **K线图表**：Canvas 手绘蜡烛图（阳线空心）+ MA5/MA10/MA20 均线 + 成交量副图 + 十字光标 + 拖动平移 / 双指缩放；
3. **价格提醒**：多条件规则（价格区间 / 涨跌幅区间，全部/任一满足），触发后本地通知 + 双响铃声 + 震动，点击通知直达 K 线页；
4. **自选分组**：分组增删改、成员维护、组内统计、组间对比；
5. **全A搜索**：全A股票目录（约 5900+ 只）本地缓存（24 小时），代码前缀 / 名称包含搜索；
6. **桌面卡片**：单只股票卡片与自选看板卡片，主进程行情主动推送刷新，点击卡片跳转应用。

---

## 二、原理流程图

### 1. 应用启动与初始化流程

```
+---------------------+     +------------------------------+     +---------------------------+
| 桌面点击应用图标     | --> | EntryAbility.onCreate(want)  | --> | 解析通知/卡片跳转参数      |
| / 通知或卡片拉起     |     | （冷启动入口）                |     | extractCode -> pendingCode |
+---------------------+     +---------------+--------------+     +-------------+-------------+
                                              |                                  |
                                              v                                  v
                            +-----------------+----------------+   +---------------------------+
                            | AppServices.init(context) 幂等   |   | AppStorage('pendingStock- |
                            | （Entry / FormAbility 共用入口） |   |  Code') 写入待跳转代码     |
                            +-----------------+----------------+   +---------------------------+
                                              |
     +--------------+-----------+------------+-----------+----------------+
     |              |          |            |           |                |
     v              v          v            v           v                v
+----------+ +----------+ +----------+ +----------+ +----------+ +------------------+
| Group    | | Alert    | | Widget   | | Stock    | | QuoteService.start()          |
| Service  | | Engine   | | Service  | | Directory| | 注册Widget行情源 + 启动       |
| 加载分组 | | 加载规则 | | 加载卡片 | | Service  | | 2s tick + 3s 服务器轮询      |
| (prefs)  | | 与历史   | | 登记     | | 目录缓存 | | -> AlertEngine.onQuotes 订阅 |
+----------+ +----------+ +----------+ +----------+ +------------------+------------+
                                                                   |
                                                                   v
                                    +------------------------------+----------------+
                                    | onWindowStageCreate -> loadContent('pages/Index')|
                                    | -> NotificationService.requestPermission()      |
                                    |    （UI 就绪后申请通知授权，系统仅首次弹窗）    |
                                    +-------------------------------------------------+
```

### 2. 行情数据获取流程（服务器优先 + 模拟兜底）

```
+---------------------+     +--------------------------+     +---------------------------+
| 本地行情服务器       | --> | MarketApiService         | --> | QuoteService.applyServer- |
| (腾讯财经数据源)     |     | 多地址故障转移            |     | Quotes 写入 quoteMap      |
| /quotes /kline      |     | (10.0.2.2 / 局域网 IP)    |     | serverAlive = true        |
+---------------------+     +--------------------------+     +-------------+-------------+
                                                                          |
+------------------------------------------------------------------------+
| QuoteService.pollOnce（每 3s，与服务器缓存 TTL 对齐）
|   轮询集合 = 四大指数 + K线页焦点 + 自选股 + 启用规则代码 + 搜索预览（上限 300 只，80 只/块分批请求）
|   重入保护：上一次未返回则跳过本次
|
| 连续失败 >= 3 次 -> serverAlive = false -> tickOnce 改用 MockDataService
|   确定性模拟数据（LCG 种子随机 + 均值回归，同一(代码,日期,时间)结果一致）
+------------------------------------------------------------------------+
                                    |
                                    v
                    +-------------------------------+
                    | notify() -> snapshot() 快照  |
                    | 指数置顶 -> 分发全部监听器    |
                    +---------------+---------------+
                                    |
             +----------------------+----------------------+
             |                      |                      |
             v                      v                      v
    +-----------------+   +------------------+   +--------------------------+
    | 页面监听器       |   | AlertEngine     |   | WidgetService.pushAll-   |
    | -> @State 更新  |   | .onQuotes       |   | Cards（每 3 tick 推送    |
    | -> ArkUI 重绘   |   | -> 规则评估     |   |  桌面卡片）              |
    +-----------------+   +------------------+   +--------------------------+
```

### 3. K线图实时更新流程

```
+---------------------+     +--------------------------+     +---------------------------+
| 进入 KLinePage      | --> | registerFocus(code)      | --> | reloadKLines()            |
| (aboutToAppear)     |     | 焦点加入轮询集合          |     | 立即补一次服务器轮询       |
+---------------------+     +--------------------------+     +-------------+-------------+
                                                                          |
                                                                          v
+---------------------+     +--------------------------+     +---------------------------+
| MockDataService     | --> | 市场数据即时渲染          | --> | MarketApiService.fetch-   |
| 日/周/月K 模拟数据  |     | （避免白屏等待网络）      |     | KLines 异步拉服务器K线    |
+---------------------+     +--------------------------+     +-------------+-------------+
                                                                          |
                                                                          v
+---------------------+     +--------------------------+     +---------------------------+
| syncLastCandle      | <-- | QuoteService.addListener | <-- | 成功后整体替换（klineSeq  |
| 实时价同步最后一根  |     | onQuotes 实时行情回调     |     | 守卫丢弃过期响应）         |
| (数据源一致才同步)  |     |                          |     | klinesFromServer = true   |
+----------+----------+     +--------------------------+     +---------------------------+
           |
           v
+---------------------+     +--------------------------+     +---------------------------+
| KLineChart          | --> | drawChart() Canvas 分层  | --> | 手势交互                  |
| @Watch(onDataChange)|     | 网格->图例->蜡烛->均线   |     | 单指拖动平移 / 双指捏合   |
| (ArkUI 响应式触发)  |     | ->最新价线->量副图->日期 |     | 缩放(15~240根)->十字光标  |
|                     |     | ->十字光标 (批量绘制)    |     | (涨跌幅标红/绿)           |
+---------------------+     +--------------------------+     +---------------------------+
```

### 4. 涨跌幅提醒流程

```
+---------------------+     +--------------------------+     +---------------------------+
| QuoteService 行情   | --> | AlertEngine.evaluate     | --> | 条件评估：价格/涨跌幅区间 |
| tick 分发快照       |     | 遍历启用规则             |     | min <= value <= max       |
+---------------------+     +-------------+------------+     +-------------+-------------+
                                          |                                |
                                          |                  +-------------+-------------+
                                          |                  | LogicType.ANY 任一满足   |
                                          |                  | LogicType.ALL 全部满足   |
                                          |                  | 同一规则 60s 冷却        |
                                          |                  +-------------+-------------+
                                          v                                |
+---------------------+     +--------------------------+     <-----------+---------------+
| 生成 AlertHistory-  | <-- | 触发 fireRule            | 
| Item 触发历史       |     | (最多30条,最新在前)      |
+----------+----------+     +-------------+------------+
           |                              |
           v                              v
+---------------------+     +--------------------------+     +---------------------------+
| NotificationService | --> | 每只命中股票一条通知      | --> | 880Hz 双响 PCM 铃声       |
| .sendAlert          |     | wantAgent 携带 stockCode |     | (RINGTONE回退MUSIC)       |
|                     |     | 点击通知拉起 EntryAbility |     | + 300ms 震动              |
+---------------------+     +-------------+------------+     +---------------------------+
                                          |
                                          v
+---------------------+     +--------------------------+     +---------------------------+
| onNewWant/onCreate  | --> | AppStorage('pending-     | --> | Index @StorageLink @Watch |
| 解析 want 参数      |     | StockCode')              |     | -> 跳转 KLinePage         |
+---------------------+     +--------------------------+     +---------------------------+
```

### 5. 桌面卡片流程

```
+---------------------+     +--------------------------+     +---------------------------+
| 用户从桌面添加卡片  | --> | EntryFormAbility         | --> | WidgetService.register-   |
| (2x2 / 2x4 / 4x4)  |     | .onAddForm 解析参数      |     | Card 登记并持久化(prefs)  |
+---------------------+     +--------------------------+     +-------------+-------------+
                                                                          |
                                                                          v
+---------------------+     +--------------------------+     +---------------------------+
| 卡片 UI 渲染        | <-- | buildCardData 构建全字符 | <-- | formBindingData 初始数据  |
| LocalStorage 绑定   |     | 串数据(指数/自选/单股)   |     | (StockWidgetCard /        |
| 按尺寸自适应布局    |     |                          |     |  WatchlistWidgetCard)     |
+---------------------+     +--------------------------+     +---------------------------+

+---------------------+     +--------------------------+     +---------------------------+
| QuoteService 每 3   | --> | WidgetService.pushAll-   | --> | formProvider.updateForm  |
| tick(6s) 触发       |     | Cards 遍历登记卡片       |     | 主动推送刷新              |
+---------------------+     +-------------+------------+     +-------------+-------------+
                                          |                                |
                                          v                                v
+---------------------+     +--------------------------+     +---------------------------+
| 连续推送失败 >= 3   |     | 卡片尺寸变化             |     | 点击卡片 postCardAction   |
| 自动注销死卡片      |     | onSizeChanged -> 推单卡  |     | -> EntryAbility -> K线页  |
+---------------------+     +--------------------------+     +---------------------------+
```

### 6. 全A股票目录与搜索流程

```
+---------------------+     +--------------------------+     +---------------------------+
| StockDirectory      | --> | loadFromFile             | --> | 无缓存时 seedFromUniverse |
| Service.ensureLoaded|     | filesDir 目录缓存 24h    |     | 内置16只播种(fetchTime=0) |
+---------------------+     +-------------+------------+     +-------------+-------------+
                                          |                                |
                                          v                                v
+---------------------+     +--------------------------+     +---------------------------+
| refreshIfStale      | <-- | 超过24h 或从未拉取成功   | <-- | MarketApiService.fetch-   |
| 后台静默刷新        |     |                          |     | StockList(服务器 /stocks) |
+----------+----------+     +--------------------------+     +---------------------------+
           |
           v
+---------------------+     +--------------------------+     +---------------------------+
| 合并四大指数        | --> | 按代码排序 -> 写回文件   | --> | 搜索：代码前缀优先 /      |
| 清单仅含股票        |     | 缓存 -> 通知订阅者       |     | 名称包含，300ms 防抖      |
+---------------------+     +--------------------------+     +-------------+-------------+
                                                                          |
                                                                          v
+---------------------+     +--------------------------+     +---------------------------+
| 搜索结果前 50 只    | --> | QuoteService.setPreview- | --> | 搜索页实时报价 +          |
| 注入轮询预览集合    |     | Codes -> 立即补轮询      |     | 添加自选/设置提醒         |
+---------------------+     +--------------------------+     +---------------------------+
```

---

## 三、项目架构

### 1. 目录结构

```
StockHarmonyApp/
├── AppScope/                                  # 应用级配置与资源
│   ├── app.json5                              # 应用全局配置（bundleName/图标/版本）
│   └── resources/base/                        # 应用级资源（图标/字符串）
├── entry/                                     # 主模块（entry HAP）
│   ├── build-profile.json5                    # 模块构建配置
│   ├── oh-package.json5                       # 模块依赖声明
│   ├── obfuscation-rules.txt                  # 代码混淆规则
│   └── src/
│       ├── main/
│       │   ├── module.json5                   # 模块配置（Ability/权限/路由/卡片）
│       │   ├── resources/                     # 模块资源
│       │   │   ├── base/element/              # 颜色/字符串/浮点资源
│       │   │   ├── base/media/                # 图片资源
│       │   │   ├── base/profile/              # main_pages/form_config/backup_config
│       │   │   └── dark/element/              # 深色模式颜色资源
│       │   └── ets/                           # ArkTS 源码
│       │       ├── entryability/              # 入口 Ability
│       │       │   └── EntryAbility.ets       # UIAbility：解析跳转参数/初始化服务/加载首页
│       │       ├── entryformability/          # 卡片扩展 Ability
│       │       │   └── EntryFormAbility.ets   # FormExtensionAbility：卡片登记/更新/尺寸变化
│       │       ├── pages/                     # 页面（8 个）
│       │       │   ├── Index.ets              # 首页：自选(指数横幅+分组)/分组概览/提醒 三页签
│       │       │   ├── KLinePage.ets          # K线详情页：实时报价+日/周/月K+加自选/设提醒
│       │       │   ├── StockPickPage.ets      # 添加自选页：全A搜索+分组添加/移除
│       │       │   ├── GroupDetailPage.ets    # 分组详情页：组内统计+成员列表
│       │       │   ├── GroupManagePage.ets    # 分组管理页：新建/重命名/删除+组间对比
│       │       │   ├── AlertCenterPage.ets    # 提醒中心：规则启停/编辑/删除+触发历史
│       │       │   ├── AlertRuleEditPage.ets  # 规则编辑页：多条件+全部/任一满足
│       │       │   └── AlertStockPickPage.ets # 提醒条件选股页：全A搜索回传选中代码
│       │       ├── components/                # 自定义组件
│       │       │   ├── KLineChart.ets         # K线图组件（Canvas 蜡烛图+均线+量副图+手势）
│       │       │   └── QuoteCard.ets          # 自选股行卡片组件
│       │       ├── widget/                    # 桌面卡片 UI（ArkTS 卡片）
│       │       │   ├── StockWidgetCard.ets    # 单只股票卡片（2x2/2x4）
│       │       │   └── WatchlistWidgetCard.ets# 自选看板卡片（2x2/2x4/4x4）
│       │       ├── service/                   # 业务服务层（10 个）
│       │       │   ├── AppServices.ets        # 应用服务统一初始化入口（幂等）
│       │       │   ├── QuoteService.ets       # 行情中枢：轮询调度/快照分发/兜底切换
│       │       │   ├── MarketApiService.ets   # 本地行情服务器 HTTP 客户端（多地址故障转移）
│       │       │   ├── MockDataService.ets    # 确定性模拟数据源（LCG 随机游走+均值回归）
│       │       │   ├── WebSocketService.ets   # 长连接推送服务（预留通道，指数退避重连）
│       │       │   ├── AlertEngine.ets        # 提醒引擎：规则持久化+实时评估+触发历史
│       │       │   ├── GroupService.ets       # 自选分组服务：增删改+成员维护(prefs)
│       │       │   ├── StockDirectoryService.ets # 全A目录服务：文件缓存+搜索+后台刷新
│       │       │   ├── NotificationService.ets# 通知服务：通知发布+铃声+震动
│       │       │   └── WidgetService.ets      # 桌面卡片服务：登记/构建数据/主动推送
│       │       ├── model/                     # 数据模型层（6 个）
│       │       │   ├── StockQuote.ets         # 实时行情数据类
│       │       │   ├── KLineData.ets          # K线数据类 + KLinePeriod 周期枚举
│       │       │   ├── StockUniverse.ets      # 内置指数/股票定义全集
│       │       │   ├── StockGroup.ets         # 自选分组 + 组内统计(GroupStats)
│       │       │   ├── AlertRule.ets          # 提醒规则/条件/历史模型 + 枚举
│       │       │   └── DirectoryEntry.ets     # 全A目录条目
│       │       └── utils/                     # 工具层（3 个）
│       │           ├── ChartUtil.ets          # K线坐标计算（价格范围/均线）
│       │           ├── DateUtil.ets           # 日期时间格式化/交易日/聚合键
│       │           └── FormatUtil.ets         # 数值格式化（带符号/成交量/成交额）
│       ├── ohosTest/                          # 仪器化测试（hypium）
│       └── test/                              # 本地单元测试（hypium）
├── screenshots/                               # UI 验证截图与状态文件
├── build-profile.json5                        # 工程构建配置（SDK/模块/签名）
├── oh-package.json5                           # 工程依赖
├── hvigorfile.ts                              # Hvigor 构建脚本
├── code-linter.json5                          # 代码检查配置
└── local.properties                           # 本地 SDK 路径配置
```

### 2. 分层架构

```
+--------------------------------------------------------------------------+
|                              UI 层（pages / components / widget）        |
|  Index / KLinePage / StockPickPage / GroupDetailPage / GroupManagePage  |
|  AlertCenterPage / AlertRuleEditPage / AlertStockPickPage               |
|  KLineChart(Canvas) / QuoteCard / StockWidgetCard / WatchlistWidgetCard |
+------------------------------------+-------------------------------------+
                                     | 监听器订阅 / 服务方法调用
+------------------------------------v-------------------------------------+
|                             服务层（service，单例模式）                   |
|  QuoteService(行情中枢) <- MarketApiService(HTTP) / MockDataService(兜底)|
|  AlertEngine(规则评估) / GroupService(分组) / StockDirectoryService(目录)|
|  NotificationService(通知) / WidgetService(卡片) / WebSocketService(预留)|
|  AppServices(统一初始化入口)                                             |
+------------------------------------+-------------------------------------+
                                     | 数据模型引用
+------------------------------------v-------------------------------------+
|                          模型与工具层（model / utils）                    |
|  StockQuote / KLineData / StockUniverse / StockGroup / AlertRule /      |
|  DirectoryEntry / ChartUtil / DateUtil / FormatUtil                     |
+------------------------------------+-------------------------------------+
                                     | 持久化 / 网络
+------------------------------------v-------------------------------------+
|                          系统能力层（@kit.*）                            |
|  preferences(轻量存储) fileIo(文件缓存) http(轮询) webSocket(长连接)     |
|  notificationManager/wantAgent(通知跳转) formProvider(卡片推送)          |
|  audio(铃声) vibrator(震动) hilog(日志) router(页面路由)                 |
+--------------------------------------------------------------------------+
```

### 3. 核心模块职责表

| 模块 | 类型 | 职责 | 数据来源 / 依赖 |
| --- | --- | --- | --- |
| EntryAbility | UIAbility | 冷/热启动入口，解析通知与卡片跳转参数，初始化服务，加载首页 | AppServices / NotificationService |
| EntryFormAbility | FormExtensionAbility | 桌面卡片生命周期：登记/更新/尺寸变化/移除 | WidgetService / AppServices |
| QuoteService | 单例服务 | 行情中枢：2s tick + 3s 服务器轮询，轮询集合动态计算，快照分发，服务器/模拟数据自动切换 | MarketApiService / MockDataService / GroupService / AlertEngine / WidgetService |
| MarketApiService | 静态工具 | 本地行情服务器 HTTP 客户端：/quotes /kline /stocks，多地址故障转移，响应解析与容错 | http 模块 |
| MockDataService | 静态工具 | 确定性模拟数据：同 (代码,日期,时间) 恒定结果，日K随机游走 + 周/月K聚合 | SeededRandom(LCG) / StockUniverse / DateUtil |
| AlertEngine | 单例服务 | 规则 CRUD 与持久化，行情快照实时评估（60s 冷却），触发历史管理，触发后调用通知 | preferences / NotificationService |
| GroupService | 单例服务 | 自选分组 CRUD、成员维护、watchedCodes 聚合、变更订阅 | preferences |
| StockDirectoryService | 单例服务 | 全A目录：文件缓存（24h）、内置播种、后台刷新、前缀/包含搜索 | fileIo / MarketApiService |
| NotificationService | 静态工具 | 通知发布（wantAgent 跳转）、PCM 双响铃声合成与播放、震动 | notificationManager / audio / vibrator |
| WidgetService | 单例服务 | 桌面卡片登记/注销、卡片数据构建（全字符串）、定时主动推送、死卡片自动清理 | formProvider / preferences / QuoteService |
| WebSocketService | 单例服务 | 长连接行情推送（预留通道，未接入主链路）：指数退避重连，JSON 解析回调 | webSocket 模块 |
| KLineChart | @Component | Canvas K线绘制引擎：蜡烛/均线/量副图/十字光标/平移缩放手势 | ChartUtil / FormatUtil |
| Index | @Entry 页面 | 首页三页签：自选（指数横幅+分组切换+自选列表）、分组概览、提醒入口 | QuoteService / GroupService / AlertEngine |
| KLinePage | @Entry 页面 | K线详情：报价头部、周期切换、K线图、加自选、设置提醒、焦点轮询注册 | QuoteService / MarketApiService / MockDataService |

### 4. 页面路由关系

```
Index(首页)
 ├──> KLinePage(K线详情)        params: KLinePageParams(stockCode)
 │      └──> AlertRuleEditPage  params: AlertRuleEditParams(ruleId='', presetStockCode)
 ├──> StockPickPage(添加自选)    params: StockPickPageParams(targetGroupId)
 ├──> GroupManagePage(分组管理)
 │      └──> GroupDetailPage    params: GroupDetailPageParams(groupId)
 │             └──> StockPickPage / KLinePage
 ├──> AlertCenterPage(提醒中心)
 │      └──> AlertRuleEditPage  params: AlertRuleEditParams(ruleId, '')
 │             └──> AlertStockPickPage(选股)  回传: AppStorage('alertStockPickResult')
 └──> AlertRuleEditPage(新建提醒)
```

### 5. 数据持久化清单

| 存储介质 | 键 / 文件 | 内容 | 归属服务 |
| --- | --- | --- | --- |
| preferences `stock_store` | `groups` | 自选分组列表（JSON） | GroupService |
| preferences `stock_store` | `alertRules` | 提醒规则列表（JSON） | AlertEngine |
| preferences `stock_store` | `alertHistory` | 触发历史（JSON，最多 30 条） | AlertEngine |
| preferences `stock_store` | `widgetCards` | 已登记桌面卡片（JSON） | WidgetService |
| 文件 `filesDir/stock_directory.json` | - | 全A目录缓存（版本/时间/条目，24h 有效） | StockDirectoryService |
| AppStorage（内存） | `pendingStockCode` | 通知/卡片跳转待处理代码 | EntryAbility -> Index |
| AppStorage（内存） | `alertStockPickResult` | 选股页回传代码 | AlertStockPickPage -> AlertRuleEditPage |

### 6. 关键技术点

1. **确定性模拟数据**：`SeededRandom`（LCG 线性同余）以 `hash(代码#日期)` 为种子，5 秒一桶随机游走并带均值回归，同一时刻任何入口取值一致，保证多页面数据自洽；
2. **按需轮询集合**：轮询代码 = 指数 + 焦点 + 自选 + 规则 + 预览，动态去重限量（300 只），分块请求（80 只/块）控制单请求规模；
3. **异步竞态守卫**：`klineSeq` 自增序号丢弃过期 K 线响应；`polling` 重入标志防止轮询堆叠；`panRemainder` 像素余量保证拖动平移不丢步；
4. **服务器/模拟无缝切换**：服务器数据到达即覆盖模拟数据，连续失败 3 次自动降级模拟，恢复后自动切回；
5. **卡片全字符串数据**：桌面卡片与主进程间只传字符串（LocalStorage 绑定），避免对象序列化差异；
6. **通知跳转闭环**：通知 wantAgent / 卡片 postCardAction -> Want 参数 -> EntryAbility.extractCode -> AppStorage -> Index @StorageLink @Watch -> KLinePage；
7. **降级容错**：音频/震动能力不可用（模拟器 blocklist）时静默跳过，通知链路不中断。

---

## 四、与原始设计（stock.md）的差异说明

| 原设计（stock.md） | 实际实现 | 说明 |
| --- | --- | --- |
| WebSocket 实时推送 K 线 | HTTP 轮询（3s）+ 模拟兜底 | 主链路改为 QuoteService + MarketApiService；WebSocketService 保留为预留通道 |
| 通知含 K 线缩略图 | 文本通知（规则名 + 股票 + 价格 + 涨跌幅） | 系统基础文本通知，点击直达 K 线页 |
| 分布式通知同步设备 | 本地通知单设备 | 未启用分布式能力 |
| WantAgent 路由 | 已实现 | wantAgent 携带 stockCode 拉起 EntryAbility |
| 项目结构 | 在原结构上扩展 | 增加 widget 卡片、目录服务、分组体系、mock 数据等 20+ 模块 |

---

