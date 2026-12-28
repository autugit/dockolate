# Changelog

All notable changes to Dockolate are documented here. Format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versioning is
[semantic](https://semver.org/).

## [Unreleased]

## [1.9.53] — 2026-12-28

### Fixed

- **名字模式匹配对分隔符不敏感**（G380）：识别层 `MatchSpec` 的 name 栏比较时把 `-` / `_` / 空格视为等价（模式与文本两边都去掉分隔符再比；path / engine 栏语义不变）。此前 registry `modelOverrides` 用下划线写（`*h3_image*` / `*minimax_h3*`）命不中连字符名字（`MiniMax-H3-Image`）⇒ override 失效、落到内置 video 规则；ComfyUI 服务配方绑定的两个策略类别因此不一致（image vs video），G379 的 `serviceCategory` 兜底返回 nil ⇒ 条目停在「服务」（齿轮灰）。修后两个绑定策略都是 image ⇒ 服务配方类别继承「生图」。归一化匹配是原语义的超集，既有规则只会更宽不会更严（G380，DESIGN §3.70）。

### Added

- 自检断言 +5（下划线模式命中连字符名 ×2、分隔符等价不等于全匹配、path 栏语义不变、classify 走 overrides → image）。

## [1.9.52] — 2026-12-28

### Fixed

- 收起态内存弧顶部：选中段 popout 高亮（向外鼓出）不再被窗口顶部裁掉——弧盘基准高 150k → **162k**，圆心偏移同步收成常量 `centerYOffsetBase = 8k`（圆心距底边 89k 与旧版相同，绝对位置不动；新增 12k 全给顶部，popout 外缘 65k 留 ≥1k 余量）。高宽比约束与 `dashInstrumentMetrics.bodyH` 改与 `baseSize` 同源（G379，DESIGN §3.69）。
- 服务配方条目继承被服务策略的类别：ComfyUI 这类服务配方在 registry 绑定生图/视频策略时，条目类别不再停在「服务」（齿轮图标 + 服务灰），改取被服务模型的类别（生图 → photo 图标 + 生图紫等）。优先取运行行自报名映射到的策略，否则绑定策略类别一致才继承；不一致 / 没绑定保持保守（G379，DESIGN §3.69）。

### Added

- 收起态右下角对生图 / 视频模型改显媒体读数（替代 prefill/decode）：`已出 N 张` / `均 X 秒` / 当前这轮进度（`第 k 张 X 秒 · 步 d/t`，空闲不显示）；单位取媒体类型（张/段）、与媒体摘要同源不新造数、G374 范式渲染，tooltip 为媒体摘要全文（G379，DESIGN §3.69）。
- 自检断言 +8（popout 余量 / 圆心不动 2 条；服务配方类别继承 6 条，全用自检夹具）；截图 mock `DOCKOLATE_DASH_PICK` 可指定收起态选中模型（离屏验收生图读数用）。

## [1.9.51] — 2026-12-28

### Changed

- 收起态：溢出梯形槽在 G376 位置基础上**再下移两个圆点直径**（4 × dotRadiusBase = 10.8k，从现有几何常量推导）——用户令（2026-12-28）：G376 上移后梯形离小圆点还是太近（G377，DESIGN §3.68）。
- **G374 读数范式按用户 2026-12-28 令暂不向其他界面铺开**（内存蓄水池 / 模型管理器 / 进程榜等维持原样），记档 DESIGN §3.68 待后续。

## [1.9.50] — 2026-12-28

### Changed

- 收起态：溢出梯形槽上移——上缘对齐内存弧内缘底点（＝停靠圆点下缘 − 圆点到色条同距 1.8k），不再远离仪表（G376，DESIGN §3.67）。

## [1.9.49] — 2026-12-28

### Changed

- **G375 · 溢出/swap 指示器换图形**：锥形瓶图标退役（`swap-flask.png`／`flaskImage`／`dropPath` 不再使用），改为代码绘制的**圆角扁梯形**线稿（上底短、下底长、四角圆角；外接框 46k×19k ≈ 2.4:1、底边距 4k、水平居中）；正常灰 / 溢出红＋浅填充，读数写在梯形中心（3 位范式）；悬停/点击热区沿用同框。自检：G358 锥形瓶 2 条 → G375 梯形 3 条（净 +1 → 395）。

## [1.9.48] — 2026-12-28

### Changed

- **G374 · 读数主次关系范式（收起态仪表盘 11 处读数）**：新增 `Readout`（`src/ReadoutStyle.swift`）——文字/单位＝数字首位高度的 60%、底部对齐；数字首位＝标准尺寸、其余位（含小数点）60%；测量值永远 3 位（整数+小数合计；1 位整数→2 位小数、2 位→1 位、3 位→无小数；>999 ⇒ K/M/B「1 位整数+1 位小数」，如 2140→2.1K、118.3→118）；整数计数（次/路/时长）不补小数。已铺到：驻/余、烧瓶数、C/G 圆盘百分比、显存 GB、运行时长、请求次数、prefill、decode、并发路数。自检 +10 → 394。

## [1.9.47] — 2026-12-28

### Fixed

- **G373 · 收起态状态点动画卡顿 / 回位跳变**：① 静态层缓存（弧段/图标/数值/烧瓶只在数据或尺寸变化时重画，30 fps 每帧只 blit 缓存图＋画圆点）；② 回位改时间基 smoothstep（0.45 s，长帧不瞬移），转速用真实经过时间；③ 每 3 s 的进程榜采样（`ps`＋libproc）与每 2 s 的 GPU 采样（`ioreg`）挪到后台队列（原来是主线程同步起子进程，卡 100~200 ms/3 s）；④ 补 G372 漏改：收起态驻留列表/选中集纳入故障模型（`.failed`）。自检 +2 → 384。

## [1.9.46] — 2026-12-28

### Added

- **G372 · 收起态运行状态点（内存弧内缘的「小卫星」）**：停靠＝正下方（烧瓶口上方）；挂载待机静止（模型类别色）、加载中琥珀慢转、正在运行顺时针绕圈（转速随速度对数映射 6 s/圈 → 1 s/圈，拖尾＝最近 0.18 s 扫过的弧、光晕随转速增强）、故障红、待确认紫、无模型挂载消失；收起态驻留列表纳入故障模型；转速/拖尾/光晕纯函数自检 +9 条。

## [1.9.45] — 2026-12-28

### Changed

- **G371 · 单 app + 增量原地更新**：中枢（`--serve` 供应商、`--hub` 后台）并入 `Dockolate.app` 同一个包，退役独立的 `DockolateHub.app`（旧包归档不删）；`--hub` 后台只走 Foundation、不再建 `NSApplication`（同 bundle id 也不会被 LaunchServices 当成第二个 app）。更新统一走 `tools/install-system.command`：逐文件 SHA-256 差量**原地**同步 `/Applications/Dockolate.app`（同一路径 / bundle id / LaunchAgent，只替换变化或新增的文件、消失的文件归档、旧包快照留 3 份），无变化不重签不重启；旧 `DockolateHub.app`、`~/Applications` 开发副本与旧 `_prev/*.app` 归档进状态目录。移除 `install.sh` / `uninstall.sh` / `install-to-applications.sh` / `tools/install-hub-app.command`。

## [1.9.44] — 2026-12-27

### Fixed

- **G370 · 收起态窗口只能调大不能调小**：`windowWillResize` 按鼠标反推目标宽不受 AppKit 钳制；环盘宽度常量降为 250 软约束、隐藏卡/页 `fittingSize` 不再撑窗口最小宽、文档宽降 750；拟合高取整、下限 200。

## [1.9.43] — 2026-12-27

### Changed

- **G369 · 选中段两种高亮（popout 向外鼓出 / outer 环外发光弧）**，点击内存环任意区域轮换（持久化 dk.hlStyle）；收起态**去掉白色卡片底板**（透明/无边框/零内边距），页面窄边距、仪表贴近顶部按钮（440 窗内容高 ≈267）。

## [1.9.42] — 2026-12-27

### Changed

- **G368 · 选中段边框**：深色底光晕 → 同色系更亮发光边框（内外沿霓虹描边＋光晕，画在环上层）；仅 1 个模型驻留时不出选中高亮。

## [1.9.41] — 2026-12-27

### Changed

- **G367 · 收起态多模型驻留列表**：左上逐行「变色圆点 + 简写名」，选中行更大更深、点行切换；选中模型对应内存弧段加光晕高亮；其余三角只显示选中模型（显存+卸载 / 运行+请求 / prefill+decode），LLM 多并发时右下多一行「并发 N 路」；单模型也带圆点、不再写挂载待机/正在运行状态字；C/G 小盘去掉短黑线指针与端点圆点。

## [1.9.40] — 2026-12-27

### Changed

- **G366 · 小盘名称改 CPU / GPU 并放到表盘下端缺口**（原 C/G 在顶部压弧）；读数与圆弧回到视图中线，数字仍居中。

## [1.9.39] — 2026-12-27

### Fixed

- **G365 · 收起态窗口落到副屏屏外**：放置/夹边改取主屏（`frame.origin == .zero` 那块）的 visibleFrame，不再用 `w.screen`。

## [1.9.38] — 2026-12-27

### Changed

- **G364 · 小仪表读数居中**：C/G 盘圆心改锚定读数 label 实际中线（原读数字偏上）。
- **G364 · 收起态再紧凑**：体高 = 中央弧高（去上下留白）；四角运行时块仍贴列上下沿（列高=弧高，空隙自然收紧）；窗口高按内容拟合（440×~313 紧凑横条，不再强制正方形）。自检 +2 条（体高期望改弧高公式）。

## [1.9.37] — 2026-12-27

### Fixed

- **G363 · 收起态抬头 `Dockolate` 压在红绿灯上**（G362 旧 header 约束没删干净、与收起态 leading 78 冲突）→ 真删数组里那两条；Dockolate 落到圆点右侧。
- **G363 · 启动兜底判据**：`NSApp.windows.allSatisfy(!isVisible)` → `MainWindowController.isMainWindowVisible`（状态栏等别的 NSWindow 可见时不再挡住主窗口自动出现）。

## [1.9.36] — 2026-12-27

### Changed

- **G362 · 收起态无标题栏**：fullSizeContentView + 透明标题栏，红绿灯右侧自绘 `Dockolate`，去掉 C/G/M 状态行，▾ 从底部挪到顶部中央，`对外接入` 保持最右；展开恢复标准标题栏。
- **G362 · 弧段图标缩小一档**（13k → 10k）留呼吸距离；**展开→收起原地缩小**（440 方形，不再跳屏幕角落；角落放置只在收起态启动时用）。

## [1.9.35] — 2026-12-27

### Changed

- **G361 · 弧段图标统一白色**（含空闲段虚线方框；浅段底色压深一档）+ 图标 13k；内存圆弧带 12k → 16k（命中带同步）。
- **G361 · 收起态去掉「仪表盘」标题**（体高公式 −107 → −80 保持方形窗口）；**收起态隐藏「资源管理器 / AI中枢」切换**。

## [1.9.34] — 2026-12-27

### Fixed

- **G360 · 收起态窗口只能调大不能调小**：`fitWindowToDashboard` 改 frame 前把 minSize 高度锁一并解开（此前只有 maxSize 解锁），改完再锁新值。
- **G360 · 收起态默认小方形（440）贴屏幕右上角**：进入收起态 / 收起态启动时窗口恢复为 440×440（内容区）并放在可见区右上角（留 16）；退出收起态还原进收起态前的宽与高。自检 +2 条。

## [1.9.33] — 2026-12-27

### Changed

- **G359 · 收起态合成一个方形仪表盘**：模型运行时并入仪表盘四角（左上 模型名+状态 / 右上 显存+卸载 / 左下 运行时长+请求数 / 右下 prefill+decode），收起态不再单挂「模型运行时」卡；整套仪表按卡片宽等比缩放（`dashInstrumentMetrics`），窗口内容区正方（高＝宽）。自检 +4 条。

## [1.9.32] — 2026-12-27

### Changed

- **G358 · 溢出指示器＝锥形瓶线稿（KIE 生成 · 用户选 B）**：新增 `resources/swap-flask.png`（白底线稿→透明底黑色 alpha，124×144），`DashMemArchView` 的溢出/swap 指示由手绘扁水滴换成该线稿：正常灰 / 溢出红，溢出数字写在瓶肚里；资源缺失回退旧水滴。build.sh 打进 Resources。自检 +2 条。

## [1.9.31] — 2026-12-27

### Changed

- **G357 · 三表随宽等比缩放**：C/内存弧/G 三表去掉固定尺寸，按卡片内容宽等比缩放（dialW≈23.5%、arch≈53%、紧凑行距 6/12），中央内存弧盘更大、弧段够宽放图标；收起态高度仍由内容拟合。
- **G357 · 去掉收起态末行统计**：不再显示「▶ 在跑 · 共 · 起 / 组 N」整行。自检 +4 条。

## [1.9.30] — 2026-12-27

### Changed

- **G356 · 两页仪表盘合一**：收起态资源管理器 / AI中枢 共用一张仪表盘——左 CPU 圆盘、右 GPU 圆盘、中央新 `DashMemArchView` 内存圆弧仪表（圆弧分段＝内存类型色+图标，中央「驻/余」数值，弧口下扁水滴＝溢出/swap 指示）；移除内存 M 盘、余量表、进程摘要行与横向池条带挂载。
- **G356 · 对外接入记住来源页**：从资源管理器或 AI中枢 进对外接入，返回回到原页（不再一律回 AI中枢）；回退按钮标题同步。自检 +4 条。

## [1.9.29] — 2026-12-27

### Changed

- **G355 · 悬停小窗同段不消失**：段加稳定 key；指针留在同一段（段内移动 / 数据刷新致段宽位置变化）不收起，刷新时文字与位置跟新数据更新；仅换段/离开色块收起。
- **G355 · 刻度线移到池外**：条带视图加 6pt 刻度槽，25/50/75 刻度画在条带下方（不压色块）。
- **G355 · 收起态 ▾ 位置**：移到仪表盘卡片正下方、窗口底边居中（点 ▾ 向下展开）；展开态 ▴ 仍在运行时卡下方。自检 +6 条。

## [1.9.28] — 2026-12-27

### Added

- **G354 · 池条带色块图标 + 悬停 1.5s 小窗**：收起态横条每段色块上画类型图标（固定类型用统一符号、模型用模型类型符号），条带内不显示文字；悬停 ≥1.5 s 在条带下方弹文字小窗（每段 tip：名称 + GB），换段/移开/刷新即收起；去掉整条 tooltip。自检 +12 条。

## [1.9.27] — 2026-12-27

### Changed

- **G353 · 池条带顺序镜像展开态**：收起态横向池条带改为与展开态竖版蓄水池「自下而上」同序（左→右：预留 → 压缩 → 系统内核 → 应用与其他 → 模型 → 映射〔可回收〕→ 空闲 → 溢出）；`PoolColors.bandSegments` 统一产出（含映射、空闲/溢出同 `layers()` 口径），自检 +7 条。
- **G353 · 收起态窗口高度锁定**：仪表盘态 `minSize=maxSize=(420, 拟合高)`——高度由内容固定、用户只能拖宽；详细态 / 对外接入页解锁（下限 520）。宽度变化 / 页签切换重新拟合后重新上锁。

## [1.9.26] — 2026-12-27

### Fixed

- **G352 · 池条带已用三分**：AI中枢仪表盘（收起态）的横向池条带不再把模型之外的已用合成一块「其他已用」灰（与空闲灰撞色）；按竖版蓄水池同一口径拆成 系统内核〔砖红〕→ 应用与其他〔蓝灰〕→ 压缩〔紫〕；颜色常量收进 `PoolColors` 共用；tooltip 改成「驻留 · 系统内核 · 应用与其他 · 压缩 · 池内空闲 · 预留」。自检 +4 条。

## [1.9.24] — 2026-12-27

### Fixed

- **运行时行窄窗两行排版 + 蓄水池配色（G350 · 用户 2026-12-27 令）**：
  - 窗口缩窄（行宽 < 580 pt）时运行时行改两行：模型名独占第 1 行（压缩阻力 required，不再截成「Acme-35…」），引擎名 / 状态徽章 / 内存 / 卸载移到第 2 行；宽窗仍单行。
  - 蓄水池剩余（空闲）由绿改灰（`PoolColors.free` 0.80 白度 + 描边，池内文字用深色 ink）；模型块改按**模型类型**分色（类型视觉色压暗 22%：对话蓝 / 生图紫 / 视频橙 / 语音青 / 嵌入靛 / 部件·服务·其它灰；loading 琥珀 / failed 红优先）；仪表盘横向池条带同源同改。
  - 自检新增 5 条（窄窗阈值、空闲灰≠绿、五类型池色两两不同、压暗后≠原色）。

- **G351**：窄窗运行时行模型名放不下时折成 ≤2 行完整显示（`preferredMaxLayoutWidth` 由 `layout()` 按行宽算），不再尾截成「o…」；宽窗恢复单行尾截。

## [1.9.23] — 2026-12-27

### Fixed

- **prefill 也按「全体合计」显示（多路之和）**（G348 · 用户 2026-12-27 令：「4bit 版本我也希望显示多路之和」）：
  - Splash 直连（4bit 档）：新增 `SplashPrefillSampler`，Prometheus `splash_prefill_input_tokens_total` ÷
    `splash_prefill_wall_milliseconds_total` 增量给出引擎 prefill 墙钟上的**全体合计速度**（多路并发即各路之和；
    空闲段 Δwall=0 回落最近非零 ≤120s，再回落日志累计）→ 写 `windowPrefillTokS` + `prefillLabel`。
  - JSON /metrics（oMLX wrapper·8bit 档）：新增 `RuntimeMetric.livePrefillTokS`（读 `live.prefill_tok_s`，全体合计），
    `displayPrefillTokS` 优先级 = livePrefillTokS > recentPrefillTokS > windowPrefillTokS > prefillTokS；
    JSON 汇总层补拷 `livePrefillTokS` 与 `prefillLabel`。
  - 自检新增 9 条（采样器 5 + 显示优先级 2 + JSON `live.prefill_tok_s` 2）。

## [1.9.22] — 2026-12-25

### Fixed

- **组合引擎（外层监听服务 + 包装脚本 + 内层推理进程）的运行时状态误报**（G337）：外层已认领整棵进程树时，界面仍可能把该引擎显示成「挂载待机」，并多出一条内层子引擎端口的「待确认」行。修复：
  - 进程树改用**全量** pid→ppid 建（不再只看过滤后的引擎进程表），中间夹着包装脚本 / 解释器壳也不断链；整棵树的内存（footprint）与「祖先已被认领」判定都走这棵树。
  - 活动判定看**整棵树的全部后代**（CPU / GPU 增量，窗口 12s、阈值 0.03s 不变）：后代在算 ⇒ 外层这一行「正在运行」；后代即使不在过滤后的引擎进程表里也采其 CPU/GPU；首拍只建基准、不算活动。
  - 子引擎内层端口按进程树归属归并：端口 holder 的祖先里还有另一个端口 holder ⇒ 该端口不单独探测、不另起独立行/「待确认」行（与端口号大小、扫描顺序无关）；无祖先 holder 的独立引擎端口照常探测。
  - 自检新增进程树纯逻辑断言（完整树遍历、包装脚本缺失不断链、后代活动 ⇒ 整棵树在运行、首拍不判活动、子端口归并、独立引擎端口不归并）；断言数 298 → 312。

## [1.9.21] — 2026-12-24

### Added

- **`/v1/models` 顶层新增 `name` / `display_name`**：每条 `data[]` 按统一口径 `displayLabel = display_name ?? title ?? summary ?? id`（nil 与空串都按无值回落）给出非空显示名，两个键同值；`ProviderModel.displayLabel` 是唯一真源，负载与 GUI 模型目录共用（DSH `llm-pi-ai` 的模型发现读这两个键；`context_length` / `max_tokens` 沿用）。
- **对外接入二级页一屏取齐配置信息（G335）**：
  - 新增 `API 协议` 行：值 `openai-completions`（等宽、可选中）+ 复制按钮（tooltip 说明为 OpenAI Chat Completions 协议）。
  - Base URL 行组上方加 `Base URL` 标签（照「绑定方式」标签样式）；URL 串与灰显条件不变。
  - 新增 `模型目录` section（Key 区之后）：数据与 `GET /v1/models` 默认 `scope=selectable` 同集合同顺序；每模型一块三行——显示名 + `复制 ID`、`ID` + 完整等宽 id（可选中、窄宽折行、不省略号裁切）、双读数 `上下文 512K（524288） · 最大输出 128K（131072）`（能被 1 Mi / 1024 整除显示 M / K 并附原始整数，不能整除只给原始整数，缺失 `—`）；复制 ID 后一行小提示「已复制模型 ID「…」」；空态文案；目录不显示运行状态/驻留。
  - 模型目录随 `--demo-models` 注入假 catalog（≥4 条假 id / 显示名 / 容量），真实 App 仍读 registry 目录；指纹含 id / 显示名 / 容量，变化才重建。
- 自检新增 `modelsPayload` 顶层显示名断言（display_name 优先 / 只有 title 回落 title / 两者皆无回落 id / 空串回落 / `name == display_name`）、既有字段保留断言（id / 容量 / 模态 / 思考 / local / x_dockolate）与双读数格式化单测；断言数 272 → 298。

### Changed

- **对外接入提示行改短**：`客户端：协议 openai-completions · Base URL 带 /v1 · 模型「获取可用模型」或按下表手填`（删旧长句，无额外流程解释灰字）。
- `--shot-access-page` 验收覆盖二级页整页（宽 900 / 窄 420）与 4 条演示模型 + 假明文 Key；`--shot-access` 单卡同样含模型目录。

### Fixed — 安装器 / 卸载器 provider 残留

- **装/换中枢前先停 provider、装后按原状态 bootstrap 回新二进制**：`install-system.command`、`install-hub-app.command`、`install-to-applications.sh` 在替换 `DockolateHub.app` 前先记录 `ai.local.dockolate-provider` 的原状态并 `launchctl bootout`，等服务端口释放（超时仍被占用则报错停手，不改动已装好的包）；装完后仅在原先在运行且 plist 存在时 `launchctl bootstrap`（失败用 `kickstart -k` 兜底），并校验新进程 pid 与旧不同、命令行指向新换上的 `DockolateHub.app/Contents/MacOS/Dockolate --serve`、`/v1/models` 返回正常；原先未运行则不拉起。避免旧 provider 被 KeepAlive 拉起后占着端口继续跑旧 inode，也避免旧二进制写盘剥掉 provider-keys 的明文。
- **`uninstall-system.command`**：卸载前同时 `bootout` provider，防删包后旧 provider 仍占端口成孤儿；provider 的 LaunchAgent plist 只停不删（保留配置）。

## [1.9.20] — 2026-12-24

### Added

- **对外接入二级页（G333）**：顶栏页签左侧新增常显按钮「对外接入」（tooltip「本地服务供应：Base URL · API Key」），点击进入独立二级页——页头返回按钮「‹ AI中枢」+ 标题「本地服务供应」+ 完整对外接入卡；再点入口按钮、页签切换或收起仪表盘都会自动关闭二级页。最小窗口宽度 420 时入口按钮仍完整可见（压缩顶栏状态文字，不改页签宽度、不隐藏入口）。
- **`--shot-access-page=<png>`** 离屏验收截图（可配 `--shot-width=` / `--shot-height=`、`--demo-models`）；`--shot-manager` 同时打印 `pageOrder=`；新增 `--keys reissue <id>` 显式重签明文。

### Changed

- **API Key 明文存储并常显（G333 · 2026-12-24 用户裁定）**：Key 条目（`provider-keys.json`，0600、`version: 2`）在 SHA256 hash + 前 10 字符前缀之外保存明文 `plaintext`；`authenticate` 仍只比 hash。新建 Key 后不再弹「只显示一次」的展示窗（该窗与红字警告删除），卡片 Key 区每条常显三行：名称·权限 +「复制」「吊销」；`Key  <明文>` 真等宽、完整 35 字符不截断且可选中；模型范围·允许切换·最近使用。演示数据里的假 Key 也带假明文（`dk_DEMO_…`，明确非真实）。
- **AI中枢卡片流移出对外接入**：页序回到「内存蓄水池 → 模型管理器 → 工作组」（3 条）；对外接入只住二级页。
- **`--keys list` 增明文**：文本多一列 `key`（已吊销显示 `—`），`--keys list --json` 每条带 `"plaintext"`（已吊销为空串）。

### Fixed

- **已创建但看不到明文的旧 Key**：旧版只存 hash / 前缀，明文无从找回。升级后加载旧文件时，从未用过（`lastUsedAt` 为空）的活跃旧 Key 自动按同 id 重签并补写明文（保留名称 / 权限 / 模型范围 / 允许切换 / 创建时间）；已用过的旧 Key 不静默换钥，在 Key 行显示「明文未保存（旧版仅存哈希）」+「重签明文」按钮（二次确认，旧 Key 立即失效）；已吊销条目不动。
- **自检用例偶发假红**：「token 改 1 字符 ⇒ nil」原先按末字符取「另一个字符」，碰巧与改动位同字时 token 未变；改为取该位实际字符的异字符并断言 token 确实改变。
- 自检新增明文存储 / v2 / 旧文件迁移（补明文只落盘一次、二次加载不重写）/ 已用旧 Key 不迁移 / `reissuePlaintext` 新旧 token 生效与失效 / 已吊销不迁移 / 0600 等断言（断言总数 257 → 272）。

## [1.9.19] — 2026-12-23

### Changed — 仪表盘响应式与标题居中（G303 · 用户三条要求）

- **资源管理器仪表盘改为整行铺满的响应式仪表组**：宽窗口左侧不再留大空白——三圆盘 + 竖条余量表靠 `.equalSpacing` 平均铺满整行；按卡片内容宽（窗口内容宽 − 两侧页边距 − 两侧卡内边距）分三档：`<560` 窄档只显仪表、名称隐藏；`560–780` 中档每盘右侧显示 2 行名称（如「CPU／占用」两行）；`≥780` 宽档名称并为单行（「CPU 占用」）。档位切换只改隐藏态与文本，不重建卡片；窗口缩放、页签切换、每轮采样都会核一次。
- **「模型运行时」「仪表盘」卡标题居中**：两页的仪表盘卡与顶部运行时卡标题改为整卡宽度水平居中（卡片组件新增居中标题选项，默认左对齐行为不变）。
- **删除运行时卡副标题**：「内存里正在跑的模型」一行小字不再渲染（运行时列表本身不变）。

## [1.9.18] — 2026-12-23

### Fixed — 仪表盘收尾两处小修（G301）

- **表盘指针不再压住中心读数**：指针只画中心读数区以外的外段（半径 58% → 半径−4 pt），删除中心圆点 hub；此前值在 60%–85% 区间时指针穿过圆心大读数。
- **进程摘要单位缩写**：仪表盘底行进程摘要的内存项由 `%.2f GB` 改为 `%.1fG`（1 位小数），`%` 项保持不变；tooltip 仍给完整原文。

## [1.9.17] — 2026-12-23

### Changed — 仪表盘重做（G293 · 用户五条裁定）

- **切换按钮从顶栏移到模型运行时正下方**：顶栏不再有「仪表盘/详细」按钮；改为运行时卡下方居中的 ▴/▾ 箭头按钮（详细态 ▴ = 收起为仪表盘，仪表盘态 ▾ = 展开详细），tooltip 与无障碍标签同步两态文案。页面滚动区改为从箭头按钮下方 4 pt 开始。
- **窗口底边随仪表盘内容自适应**：仪表盘态下窗口高度 = 页顶偏移 + 当前仪表盘页拟合高 + 8 pt 底边距（≤12 pt 达标），只动底边、标题栏位置不变；进入/退出仪表盘、页签切换、运行时行增删都重新拟合（差 >1.5 pt 才动）。详细态行为不变（进入前存高度、退出时恢复）。仪表盘态窗口最小高度临时降为 300，退出恢复 520。离屏截图仪表盘态未显式给 `--shot-height` 时同样按拟合高度渲染。
- **资源管理器仪表盘改为汽车/飞机仪表风**：三个 270° 圆表盘（C/G/M，轨道弧 + levelColor 值弧 + 刻度短线 + 指针 + 末端 knob，圆心等宽大读数）+ 竖条余量表（自底向上填充 = 可用/总，≥30% 绿 / 15–30% 琥珀 / <15% 红，顶部缩写「余」+ 底部 `%.1fG` 读数）+ 单行进程摘要 `C ▸ 名称 值 · G ▸ … · M ▸ …`（名称 ≤10 字符尾截断，全文进 tooltip）。旧三格 StatTile、内存去向条与图例、进程三列卡片流全部移除。
- **AI中枢仪表盘改为横向池条带**：全宽水平条带（圆角轨道，左→右分段：在池驻留〔槽色〕→ 其他已用〔灰〕→ 池内空闲〔绿〕→ 预留〔深蓝灰〕→ 溢出〔红〕，分母 = max(总, 已用+预留)），配两行缩写读数：`池 N · 驻 XG` / `余 XG · 溢 XG`（溢出时红）与 `▶ 在跑 · 共 权重数 · 起 可拉起数` / `组 N`。旧三格 StatTile、竖向水位条与两行长读数移除；详细页竖版蓄水池不动。
- **缩写优先**：仪表盘内一律短缩写（C/G/M、余、池/驻/余/溢、▶、组），单位 `%` / `G`；长说明全部进 tooltip。数据与详细页同源（同一批 3 秒采样与 slots/budget），不新造口径。

## [1.9.16] — 2026-12-23

### Added — 对外接入 GUI（P1-B）

- **AI中枢「对外接入」卡**（页序：内存蓄水池 → 模型管理器 → 对外接入 → 工作组；仪表盘态不加卡）：
  - 绑定方式下拉（仅本机 127.0.0.1 / 局域网 0.0.0.0）经 AdminAPI `provider.set` 写回 registry；写回失败弹原文 alert，不静默失败；改完不自动重启中枢。
  - Base URL 逐行显示（回环恒显；每个内网 IPv4 一行，绑回环时灰显 + tooltip「绑定局域网后生效」），行尾「复制」按钮进系统剪贴板。
  - 生效状态行：registry 配置值对比 `provider.json` 的 `provider.bound_host/bound_port`（<60 s 新鲜才作数），三态：已生效 / 配置为 X 当前仍绑 Y（重启中枢后生效）/ 中枢状态未知。
  - 「重启中枢服务」按钮：常显，仅配置与生效不一致时启用；在途闸门实时读 `/v1/hub/status` 求和 `models[].inflight`（>0 禁用并说明；中枢不可达时可点救活；401 禁用说明需 loopback_no_auth）；执行 `launchctl kickstart -k gui/<uid>/ai.local.dockolate-provider`，不用 sudo。
- **Key 管理**：未吊销 Key 两行版式（名字 · prefix · 权限 / 模型范围 · 允许切换 · 最近使用相对时间）+ 吊销二次确认；创建后一次性明文展示窗（等宽大字可选中 + 复制 + 红字「唯一一次显示全文」，关闭即丢弃全文）。新建 Key sheet：名字必填 / 权限（仅推理默认｜管理员）/ 模型范围（全部默认；自定义复选列表读 `/v1/models`，读不到提示并存全部；自定义至少选 1 个）/ 允许切换默认关。
- 演示截图（`--demo-models`）注入 2 条假前缀演示 Key（仅推理白名单 1 模型 + 管理员），不写真实 `provider-keys.json`。
- 验收面新增 `--shot-access=<path>`：对外接入卡单独离屏渲染（整页截图会被屏幕高度钳制，卡常排在首屏外）；同分支输出 `pageOrder=` 页序文字证据。

### Fixed — 自检提速

- `SelfTest.swift` 合成配方 `readyTimeoutSec: 1` 被 ModelManager 的 `t > 5` 门槛过滤、回落默认 180 s，`--self-test-manager` 白等约 180 s；改为 6 后自检墙钟降到 10 s 内（257 条断言不变、全绿）。

## [1.9.15] — 2026-12-23

### Added — 对外接入后端（P1-A）：入站鉴权 + Key 模块 + host 接线

- **ProviderKeys 模块**（新文件 `src/ProviderKeys.swift`）：`dk_` + 32 字符 base64url token（SecRandom 24 字节）；存储只有 SHA256 hex + 前 10 字符 prefix，明文只在创建那一刻出现一次；文件 0600、原子写、备份留 10 份；mtime 缓存 ⇒ 吊销/新建即时生效，不用重启中枢；lastUsedAt 5 分钟节流落盘。
- **入站鉴权中间件**（`HubProviderRouter.handle` 入口，先于任何路由/ensure）：
  - 回环 + `provider.auth.loopback_no_auth=true`（默认）：无 key / 非 `dk_` 头 ⇒ 匿名放行（现有本机客户端零改动）；带 `dk_` 头 ⇒ 严格认证（无效/已吊销 ⇒ 401），命中按该 key 的 scope/白名单/allowSwap 走。
  - 非回环（或回环强制 key）：必须有效 key，缺/错都 401；`Authorization: Bearer` 与 `x-api-key` 都认，畸形头按缺 key 处理。
  - scope：`/v1/hub/status` · `/v1/hub/ensure` 归 admin（inference key ⇒ 403 `insufficient_scope`）；`/health`·`/healthz` 匿名。
  - 模型白名单对所有 key 生效（含 admin）：`/v1/models` 过滤 data[]；推理路由解析出白名单外模型 ⇒ 404 `model_not_found`。
  - allowSwap 严格语义：key 的 `allowSwap=false` 且目标模型未就绪 ⇒ 409 `model_not_loaded`，不触发任何拉起/切换副作用。
  - 错误体全部 OpenAI 风格（message/type/code）；401 只回显 prefix ≤10 字符，不含完整 token/hash/路径/端口。
- **host 真接线**：`HubHTTPServer.init(port:host:)` 用传入 host 绑 `requiredLocalEndpoint`（替换原硬编码回环）；`--serve --host=` 可覆盖；registry `provider.host` 自此生效（重启中枢后）。`snapshot()` 与 `--provider-status` 新增 `bound_host`/`bound_port`（生效值，provider.json <60s 新鲜才报）与配置值并列对照。
- **`Request.remote`**：从 `conn.endpoint` 解析对端 host（拿不到 ⇒ 从严按非回环处理）；回环判定纯函数 `127.0.0.1`/`::1`/`localhost` ⇒ true，nil ⇒ false。
- **AdminAPI 新 op `provider.set`**：读改写 registry，只动 `provider.host`（仅接受 127.0.0.1 / 0.0.0.0 / 合法 IPv4 字面量），未知键保留，写前备份。
- **`--keys list|create|revoke|rename` CLI**：list 不打 hash/明文；create 只打印一次完整 Key；revoke 按 id 精确或 prefix 唯一命中（歧义 ⇒ 列候选 id，退出码 2）；rename 只改 name。
- 自检 220 → **257 条**（新增「G286 ProviderKeys 鉴权」段 37 条：token 格式/唯一性/hash 形状/校验/吊销/prefix 歧义/scope 拦截与放行/白名单过滤与拒绝/allowSwap 严格门含启动命令零执行 spy/回环判定逐值/回环免 key 与强制 key 全分支/头解析/0600 权限/落盘节流/provider.set 保真与非法拒绝/401 体不泄露/bound 对照）。全部合成数据 + 临时目录隔离，不碰真实 registry/keys。

## [1.9.14] — 2026-12-23

### Fixed — AI中枢紧凑仪表「可用内存」名实不符 → 改为「已用内存」

- 原 tile 标题「可用内存」、值显示可用 GB，但水位条与配色按 used% 画（值 34.9 GB 配 74% 黄色条，自相矛盾）。
- 改为：标题 **已用内存** · 值 = 已用 GB · 副标 = `可用 X · 总 Y · 预留 Z` · 水位/配色 = used%（与资源管理器「内存占用」同口径）。
  自检 220 条不变；DESIGN §3.40 同步。

## [1.9.13] — 2026-12-23

### Added — 紧凑仪表盘模式（模型运行时下方区域可收缩；两页仪表内容不同）（用户令）

- 顶栏页签左侧新增 `仪表盘` ⇄ `详细` 按钮；状态存 `dk.compactDash`（默认关＝详细）。
- 开：顶部常驻「模型运行时」不动，页面区收缩为该页专属仪表盘——
  资源管理器：CPU / GPU / 内存 三格 + 内存去向条与图例 + 进程三列最高各 1 行；
  AI中枢：在跑模型 / 可用内存 / 池内驻留 三格 + 蓄水池水平水位条与读数 + 工作组摘要。
- 关：恢复详细卡片流；两页各自仪表盘（`homeDashPage` / `managerDashPage`）。自检 220 条不变；DESIGN §3.40 同步。

## [1.9.12] — 2026-12-23

### Changed — 壳层重排：顶部常驻「模型运行时」 + 页签改名「资源管理器 / AI中枢」（用户令）

- 模型运行时从 AI 管理页提到 App 顶端（顶栏页签下方、页面滚动区上方），**不随页签切换**；运行时行仍可展开 / 卸载。
- 页签：首页 → 资源管理器；AI 管理 → AI中枢（菜单「打开 AI中枢」同步）。
- 去重：资源管理器移除「本机 AI 模型」卡（内容由顶部运行时覆盖）；AI中枢移除原「模型运行时」卡。
  资源管理器保留 系统总览 / 内存去向 / 进程排行；AI中枢保留 内存蓄水池 / 模型管理器 / 工作组。
- 自检 220 条不变；DESIGN §3 布局 / §3.1 / §3.2 / §3.3 / §3.39 同步。

## [1.9.11] — 2026-12-23

### Added — 模型运行时行显示「当前并发数」（只有并发 >1 才显示）

- 口径（用户令 2026-12-23）：在运行时行 `decode … tok/s` 之后显示 `并发 N 路`；**只有 1 个会话 / 空闲时不显示**
  （⛔ 不出现「并发 1 路」「并发 0」）。`--mgmt-list` 同一位置同步；tooltip / 展开区写口径说明。
- 来源（引擎自报在途请求数，不新增客户端计数）：
  - Strata `/metrics` 的 `live.running`（`len(live_reqs)`，prefill+decode；无字段不显示）。
  - Splash `/status` 的 `active_requests` 条数（带 `engines.json` apiKeys 鉴权头；401/读不到 → nil，不显示）。
  - oMLX 包装层 / 通用 Prometheus 无此字段 ⇒ 不显示，不编数。
- 自检新增 8 条断言（`live.running` 解析、1 路不显示、缺字段不编、`active_requests` 计数、0 路不显示）；共 220 条。

## [1.9.10] — 2026-12-23

### Fixed — 模型卡片累计统计在窄卡片上被截断（看不到输出量）

- **根因**：策略摘要与统计行合在一个最多两行的 label 里，策略行占满一行（截断）后统计行只剩一行；
  一引擎多卡（约 236–269 pt 宽）时 `累计运行 … · 访问 … · 输入 …/输出 …` 在「输入…」处被截断。
- **改成**：策略摘要拆到独立 `policyLabel`（1 行截断），统计 / 目录行放 `subLabel`（最多 2 行、
  按词换行 + 末行省略）⇒ 窄卡片上换行显示完整四项；紧凑态仍隐藏两行副标题。
  自检 212 条不变；DESIGN §3.37 同步。

## [1.9.9] — 2026-12-23

### Changed — 运行时 decode 瞬时：多路并发取所有并发生成的速度之和（用户令）

- **Strata** `/metrics` 的 `live.tok_s`（引擎定义即并行请求速度之和）与 **oMLX 包装层** 的
  `live.decode_tok_s` 都进 `liveDecodeTokS`；**Splash** 改用 `/metrics` 的
  `splash_decode_output_tokens_total` 采样差分（全体累计输出 ÷ 墙钟）作为聚合瞬时 decode，
  日志 `Done` 行的单路 tok/s 只作累计均值兜底。空闲回落最近一次非零聚合值（≤120 秒），
  计数回绕 / 引擎重启按 0 处理，不出现负速度。`/metrics` 抓取带引擎鉴权头。
- 运行时行 / `--mgmt-list` 的 decode 因此等于所有并发生成的速度之和，不是某一路。

### Added — 模型管理器卡片显示模型累计统计（跨加载 / 跨重启）

- 文本模型卡片第二行显示 `累计运行 … · 访问 N 次 · 输入 …/输出 …`；累计值持久化到 UserDefaults
  `dk.lifetimeStats`（运行时间 / 访问次数 / 输入输出量 + 上次引擎基准），模型重载、引擎重启、
  应用重启都不重复计数。旧 `dk.usageCounts` 首次迁移为累计访问次数（只建基准）。
  「模型：调用次数」排序改用累计访问次数。媒体模型卡片仍按媒体口径，不显示 token 项。
- `--mgmt-list` 附只读累计统计；`--shot-manager --demo-models` 注入演示累计值用于看图验收。
- 自检新增 G277 段断言：Strata `live.tok_s` 聚合值解析、Splash 计数差分采样（含回绕 / 回落）、
  累计统计推进（同进程 / 进程重启 / 未运行不变 / 旧口径迁移基准）、紧凑时长格式。

## [1.9.8] — 2026-12-18

### Changed — 运行时读数：速度＝瞬时，计数＝累计（用户报「输入输出一直偏小，不是累计数字」）

- **运行时行 / 管理卡片 / `--mgmt-list` 同一口径**：prefill / decode 显示**瞬时速度**，
  请求数 / 输入 / 输出显示**自本次加载累计**（引擎 `totals`）。此前这些位置显示的是
  5 分钟窗口内的小数字（窗口只覆盖最近几分钟，远小于自加载累计）。
- **prefill 瞬时** = 逐次记录里最近一条过样本门槛（新读 ≥128 token）请求的 `prompt_read ÷ prompt_ms`
  （`recentPrefillTokS`）；**decode 瞬时** = 最近 3 秒引擎逐 token 计数（`live.decode_tok_s`），
  空闲（0）时回落最近一次请求的 `output_tokens ÷ decode_ms`（`recentDecodeTokS`，停下来还能看刚才的表现）。
- 5 分钟窗口值不再上运行时行，改为只留在 tooltip / 展开区作参考；只有累计读数的引擎
  （Splash 日志 / Prometheus）回落到它们唯一的读数（标签如实写「自本次加载」）。
- tooltip / 展开区 / DESIGN §3.35 口径说明同步改；`--self-test-manager` 新增 12 条断言
  （瞬时 prefill 跳过缓存续写、live 优先于 recent、计数取累计而非窗口、无 live 块不编数）。

### Fixed — ComfyUI 模型运行时行只显示引擎名、不显示模型名

- **根因**：ComfyUI 是「一引擎多模型」的服务配方，目录条目标题 = 服务名（`ComfyUI（生图服务）`）；
  引擎探针已从 `/queue` + `/history` 的 workflow 里读出模型名（`runtimeName`），运行时行却只渲染 `title`。
- **改成**：服务类配方的运行时行行首用引擎自报的模型名，并映射成登记的对外策略名
  （权重文件名归一后与登记的策略 id / 别名做子串匹配，取最长命中；认不出就原样显示，不编）。首页「本机 AI 模型」列表同口径。
- 刚启动还没接过活的 ComfyUI（`/queue` 与 `/history` 都空）照旧显示服务标题，不编模型名；
  模型管理器卡片标题不变。DESIGN 新增 §3.36；`--self-test-manager` 新增 6 条断言。

### Added — 瞬时解码速度 `live.decode_tok_s`（2026-12-07 · 卡 t_0e03a680）

- `RuntimeMetric.liveDecodeTokS` + `JSONMetrics.parse` 解析 `live.decode_tok_s` +
  `MetricsStore.metric(for:)` 汇总层拷贝；引擎包装层逐 token 计数（3 秒滑窗）。

## [1.9.7] — 2026-12-05

### Added
- **`--cli dsh-sync` + 中枢守护自动同步**：registry 的 selectable 目录写进 DSH 的
  cordis patch 层 `providers.local.models` 生成块——标记幂等（同内容不写盘）、
  **手写显示名原样保留**（只扫目标块区域，兼容源同名 id 不串名；新 id 回落
  registry title → display_name → id）、
  `provider.dsh_sync.file` 配置才启用、守护进程按 registry mtime 变化自动写
  （DSH 的 HMR 存盘即重放）。⇒ hub 加一个模型，DSH 选单自动长出它，零按键。
- `ProviderModel.display_name` 进目录解析（registry 字段，显示名回退链用）。

### Fixed
- `tests/verify_all.sh`「干净环境：空清单」：有引擎驻留时跳过（每行都带进程扫描
  pid 证据即视为非空机器）——旧断言在任何跑着引擎的机器上都会红。

## [1.9.6] — 2026-12-05

### Changed
- `/v1/models` 缺省只回 **selectable 子集**（main 车道选单模型）：通用客户端（模型发现 /
  「Fetch available models」）拿到的就是干净选单，aux（ASR / 出图 / 判断器）不再涌进选单。
  旧全量用 `provider.catalog_scope: "exposed"` 恢复；全量登记（含未 exposed 车道）
  仍只在 `/v1/hub/status`。
- 转发面**密钥注入**：hub 用目标端口登记的引擎 key（engines.json `apiKeys` >
  `DOCKOLATE_KEY_<port>` > `DOCKOLATE_KEY`）覆盖客户端带来的 Authorization——
  app 侧可以零 key、只填 baseURL；端口未登记 key 时原样透传。探测与转发同源
  （`engineAuthHeaders`）。

### Added
- `model.add` **一步登记**：缺省连带写对外 `models[]` 条目（配方 + 条目一条命令完成）。
  chat 配方自动 group main + 与既有 main 双向互斥；`"expose": false` 退出；
  `"entry": {...}` 补对外 id / upstream_model / context_window 等字段；缺字段出警告。
- **GUI 注册表热加载**：5 s mtime 轮询自动刷新策略缓存——注册表改动后不再需要重启
  app（serve 侧本来就每请求 load，GUI 静态缓存是唯一的 stale 点）。

## [1.9.5] — 2026-11-29

### Fixed — prefill 读数被「缓存续写」拖到个位数（用户报 11 tok/s）

- **现象**：运行时指标行偶尔出现 `prefill 11 tok/s`，而同一引擎刚读过长 prompt 时是四位数。
- **根因**：`prompt_ms` 是引擎的**整个 prompt 阶段**（准入、前缀缓存恢复、首 token 调度都在里面），
  `prompt_read` 只数**真正读进来的** token。两者口径不对等：前缀缓存命中 99% 的请求只读几个 token，
  prompt 阶段照样要走完（几十毫秒到一秒多）⇒ 除出来是几到几十 tok/s。几条这样的请求落进 5 分钟窗口，
  均值就掉到十几。引擎自己的 Prometheus 计数器（`(prompt_tokens − reused) ÷ prompt_ms`）也是这个口径。
- **改成什么**：加一道样本门槛（`PrefillSample`）——只有新读 token 足够多的请求参与 prefill 平均；
  被挡掉的请求照常计入请求数 / 输入输出 / decode。窗口里一条合格样本都没有时（长时间只做缓存续写），
  prefill 单独回落到最近 3 条有新增输入的样本并如实标注来源；一条都没有就显示 `—`，不编数字。
  Splash 的日志口径（`(input − cached − deduplicated) ÷ TTFT`）走同一条门槛。
- **验收**：`--self-test-manager` 130 条全过（新增 4 条：缓存续写不进 prefill、纯缓存窗口回落、
  无合格样本显示 —、窗口外旧样本仍能拖低累计）。真实 `/metrics` 对账：现场那几条只读 5 token 的请求
  旧算法算出不足 10 tok/s，新算法改用最近有新增输入的样本，读数与引擎不缓存时同量级。

### Changed — 运行时指标行不显示口径提示（2026-11-29 用户令）

- **用户原话**：「【近五分钟、映射多少 G】这些信息不需要显示在运行时部分。」
- 指标行只留读数：`运行 … · prefill … · decode … · N 次请求 · 输入 … / 输出 …`。
  窗口口径、prefill 样本说明、`自本次加载累计` 全部移进 tooltip 与展开区；`--mgmt-list` 同步去掉窗口标签。
  映射（文件缓存里的权重，可回收）继续留在内存蓄水池与图例里，不上运行时行。

### Changed — 速度读数改成窗口口径：近 5 分钟（2026-11-28 用户裁定）

- **用户原话**：「我更想要在 Dockolate 里面看到的是瞬时速度，或者是短期的统计速度。」
  四个口径里选定：**近 5 分钟窗口；窗口内没有请求就回落到「最近 3 次」**。
- **为什么**：引擎 `/metrics` 的 `totals` 是自本次加载起的累计，`live` 只在请求进行中才有值。
  拿累计值当"当前速度"会被历史样本永久污染——实测同一台机同配置，只换请求构成，显示值
  几千 → 几百 → 几十（短请求 + 前缀缓存命中把分母撑大）。
- **改成什么**：`JSONMetrics.parse` 额外算一份窗口值（`windowPrefillTokS` / `windowDecodeTokS` /
  `windowLabel` / `windowRequests`），窗口 = `requests[]` 里 `time >= 现在−300s`；
  空窗回落 `time` 尾部 3 条。指标行 / 管理页卡片 / `--mgmt-list` 全部改用窗口值并带上标签，
  累计值退到 tooltip（写「自加载累计」）。Splash 等只能给累计的日志型引擎填同一份值、
  标签如实写「自本次加载」，不假装是窗口。
- **验收**：`--self-test-manager` 117 条全过（新增 7 条窗口断言：窗口内只算窗口内、
  窗口外旧请求只影响累计不影响窗口）。实跑一轮，窗口值与引擎自报对得上。
- 规范写进了 `docs/DESIGN.md` §3.35，并回头修订了 §3.3 那条「不做两档切换」——那条仍成立，
  窗口值不新开采样缓冲。

## [1.9.4] — 2026-11-19

### Fixed — 「Dock 图标不动态了」：其实是 Dock 只显示钉住那条静态 icns

- **现象**：升级后 Dock 里那块 Dockolate 一直是一块静态巧克力板，四格水位从不出现。
- **先排除的事**：`sample` 抓运行实例的栈，`AppDelegate.animate()` 与 `makeDockIcon()` 都在跑
  —— 采样、绘制、`applicationIconImage` 赋值链路没坏。另在 macOS 27 上写了三个探针
  （无 icns / 带 Dockolate 的 icns / `dockTile.contentView`），三者都能在 Dock 里正常刷新
  ⇒ 运行时换 Dock 图标这件事本身在系统上没有失效。
- **根因**：LaunchAgent 的 `ProgramArguments` **直接 exec 二进制**。这样启动的进程没有被
  LaunchServices 登记成「运行中的 app 实例」，Dock 不会为它画 `applicationIconImage`，
  只把钉住的那条 file-tile（bundle 里的静态 icns）显示出来；换个说法：**动态那块根本没出现在
  Dock 上，不是画错了**。
- **修**：`ProgramArguments` 改成 `/usr/bin/open -W -a /Applications/Dockolate.app`。
  `-W` 让 `open` 阻塞到 app 退出，`KeepAlive` 的语义因此不丢。
  `install.sh` 与 `install-to-applications.sh` 同步；后者遇到旧的「直 exec」plist 会先备份再重写，
  并重启 agent（可重入，已经是 open 版本的不会再动）。
- **一次性收尾（Dock 数据不在代码里）**：Dock 上通常还留着一条旧钉住记录（静态图标）＋ 运行实例
  一块。右键旧的那块 → 选项 → **从程序坞中移除**；再右键正在动的那块 → **在程序坞中保留**。

## [1.9.3] — 2026-11-18

### Added — `/v1/hub/status` 带上内存水位（应用方要求）

- 之前 hub 的 HTTP 面只有模型状态，应用要读内存得回落 CLI（`Dockolate --api '{"op":"status"}'`）。
  现在 `/v1/hub/status` 多一个 `memory` 块，口径与 GUI 蓄水池 / `--api status` **完全同一套**：
  · 采样 `MemorySampler`（活动监视器式：应用 + 联动 + 压缩；超物理内存时自动去重，`deduped` 标出来）；
  · 可用额度 `ReleaseGate.availableGB`（已扣预留），字段 `available_gb`；
  · 模型占用 `MemoryAccounting`：`engines_resident_gb`（footprint，不可回收）/ `engines_mapped_gb`
    （文件缓存里的权重，可回收），并逐模型写进 `models[].resident_gb` / `mapped_gb`。
  · 公式随载荷一起给：`available_gb = total_gb - used_gb - reserve_gb`。
- `--cli status` 同步打印一行内存（已用/总量 · 可用 · 预留 · 引擎驻留 · 映射）。

## [1.9.2] — 2026-11-18

### Added — DockolateHub 就是那个「本地模型供应商」（`--serve`）

- 新增 `--serve` 模式：hub 自己监听回环端口，对外给一套**标准面**，模型目录 / 别名 / 上下文 /
  思考档 / 模态 / 互斥关系**全部从 registry.json 派生**（不再有第二份别名表）。设计真源：
  `docs/中枢供应商_设计v1.md`。
  - `GET  /v1/models` · `POST /v1/chat/completions` · `POST /v1/completions`
  - `POST /v1/audio/transcriptions` · `POST /v1/images/generations` · `POST /v1/video/generations`
  - `GET  /v1/hub/status` · `GET /healthz`
- **两条车道**（判据在代码里，不在文档里）：
  · **main（互斥）**：`mutex_with` 非空或 `group == "main"` ⇒ 进客户端选单；请求到达时若目标未就绪，
    hub 自己完成切换（停占用者 → 等端口释放 → 等内存真回来 → 起目标）。
  · **aux（不互斥）**：其余模型 ⇒ **不进选单**、可发现但 `selectable: false`；谁按 id 发请求就
    就地拉起，只做预算判断、**不驱逐任何在跑的模型**。这就是「隐式后台调用」。
- **选模型即切换**：客户端模型列表里选中另一个 main 模型，第一条真实请求即触发切换——
  不再需要用户另点一次 Dockolate 弹窗。三条可解释性：写日志/事件（停谁、回收多少 GB、起了谁、用时）、
  切换前等占用者在途请求排空（`swap_drain_seconds`，默认 25s，排不空回 409 `model_busy`）、
  不碰未登记引擎（仍是拒绝，不 fail-open）。`swap_on_select: false` 可退回旧行为。
- **适配层 `api.kind`**：引擎方言在 registry 里声明，标准面固定。
  · `chat`（Splash/Strata/mlx_vlm，原生 OpenAI）· `whisper`（文件 → 引擎 `/transcribe` JSON，
    hub 翻译成 OpenAI 音频响应）· `passthrough`（H3 的 `/v1/video/generations`）·
    `script`（env 驱动命令 → 产出文件，ComfyUI 文生图）。
- 新增 `--cli` 一次性客户端（给 agent / 脚本 / 人）：`models` · `status` · `chat`（含 `--stream`）·
  `asr` · `image` · `video` · `ensure` · `release`。
- 新增 `--provider-models` / `--provider-status` 两个只读探针；`provider.json` 每 15s 落一份供应商自述。

### 自检

- `--self-test-manager` 新增 17 条断言（车道推导 / 选单过滤 / 别名与后缀档 / 思考档映射 /
  互斥双向判定 / multipart 取字段），共 **108 条全绿**。

## [1.9.1] — 2026-11-10

### Changed — 界面文案：「托盘」改回「引擎」

- 模型管理器里分组与排序选择器的那一栏，2026-11-04 借了「托盘」这个比喻；用户裁定它该叫**引擎**，
  已改：排序选择器变成「引擎：调用次数 / 引擎：名称」，组标题仍是「引擎名 · N 个 · 常驻 X GB」，
  没有归属的进「未绑定引擎」组。
- 代码标识符同步改名（`TraySort` → `EngineSort`、`traySort` → `engineSort`、`trays` → `engineGroups`、
  `trayName` → `engineGroupName` 等），避免比喻继续扩散；`--explain` 的提示文案一起改。
- UserDefaults 键 `dk.sortTrays` **保持旧名**（改名会丢掉用户已存的排序选择），代码里注明原因。

## [1.9.0] — 2026-11-10

### Changed — 内存口径重做：驻留 = footprint，映射（可回收）单列

- **旧口径写反了**。条文说「模型驻留用进程树 RSS，因为 footprint 只有 RSS 的三分之一」——
  那是 llama.cpp / Strata 那种 **mmap** 引擎的形态（权重页算 RSS、不算 footprint）。
  MLX 的 Splash 正好相反：权重与 KV 都在 Metal buffer 里，实测 **footprint 约为 RSS 的两倍**。
  按 RSS 记，最大的模型被少算一半，残差全被塞进「系统内核」——那一格会膨胀到明显不合理的量级。
- 新口径（`src/MemoryAccounting.swift`，三个数语义各不相同，界面上不许混用）：
  · **驻留 = `ri_phys_footprint`**（不可回收：匿名 dirty + wired + Metal/GPU）→ 池内实心块、互斥判定；
  · **映射 = `max(0, RSS − footprint)`**（文件缓存里的权重，**可回收**）→ 新增一层画在模型之上、空闲之下；
  · **未载入 = 权重体积 − 驻留 − 映射** → 池外小箱。
  度量依据是实测的：mmap 一个 2 GiB 文件并读完，**RSS +2.000 GiB、footprint +0.001 GiB**。
- 修后实测：模型块回到真实占用（翻倍），「系统内核」与「应用与其他」相应回落，
  各项之和仍严格等于物理内存。
- `--demo-pool` 演示数据里加了一块 5 GB 的「映射（可回收）」，用来验收这一层的几何与图例。

### Fixed — 估算与三色可行性：实测峰值优先于配方声明

- 优先级改为 **本机实测峰值（observed.json）> 配方声明 `estMemGB` > 权重+开销启发式**。
  旧逻辑是「配方声明压一切」，于是某 27B 卡片按配方显示的数只有实测的一半左右、某 MoE 反而接近权重本身的两倍—— 前者让人以为还能再塞一个，后者把本来装得下的模型判成「内存不足」。
- MoE 那类「权重在 SSD 上、只驻留一部分」的模型现在按实测算：这类模型权重往往是常驻的两倍，
  按权重+开销会算出永远放不下的数，实测才是它在这台机器上的真实开销。
- 实测值只在 ≥ 启发式估算 40% 时采信，避免采到「加载中读到的半截」。
- 管理 API 的 `status` / `model.list` 增加 `residentGB` / `mappedGB`（老字段 `rssGB` 保留）。

### 自检

- `--self-test-manager` 新增 11 条断言（MLX / mmap 两种形态的拆分、估算优先级），共 **91 条全绿**；
  `tests/verify_all.sh` 12 项全通过。

## [1.8.4] — 2026-11-10

### Fixed — 「模型运行时」的请求数与输入 / 输出 token 冻住不涨

- **根因：Splash 的日志行插入了一个新字段，而解析是按「固定顺序」写的正则。**
  现在的行是
  `Done · input 12,345 · cached 10,000 · output 678 · tools 33·170b60fc · TTFT 1.2s · 102.4 tok/s · 3.5 tok/cycle`，
  而正则要求 `… output N · TTFT …` 紧挨着。多出来的 `tools <n>·<hash>`（本次请求带的工具数）
  让这条正则**一条也匹配不上**：实测最近的 `Done` 行几乎全带 tools 段。
  于是界面上只剩「运行时长」还在走，请求数 / 输入 / 输出 / prefill / decode 全冻在旧值上，
  偶尔混进一两条没带工具的请求，就出现「请求数只有 2、输入上万、输出几万」这种自相矛盾的读数。
- **改法：把整行按 ` · ` 切成「字段名 + 值」再按名取，不再依赖顺序。** 日志以后再插字段
  （`tools`、`deduplicated` 都已经插过一次）只会是多一个没人读的键，不会再把整条解析打断；
  缺某个字段也只影响用到它的那一项。prefill / decode / TTFT 的口径不变。
- **自检加了回归哨兵**：`--self-test-manager` 的 Splash 解析用例中补两条带 `tools` 的样例行（
  其中一条同时带 `deduplicated`），断言值全部由用例表推导。80 条断言全绿。
- 修后实测（同一份日志、同一段会话）：上千次请求、上亿级输入 token 全部计入，
  与独立脚本按同一规则重算的结果逐项一致。

## [1.8.3] — 2026-11-06

### Fixed — Dock 里出现多个同款图标

- **一次性 CLI 模式不再向 LaunchServices 注册成前台 App**。链路是：界面每次做互斥判定都会
  fork 一个自身副本（`MainWindow.runEnsure` → `Bundle.main.executablePath --ensure=…`），
  副本里 `_ = NSApplication.shared` 让它以 `Foreground` 身份登记；Dock 的「最近使用」于是
  每 fork 一次多一格，而且不会自动去重 —— 一本机的 `recent-apps` 里攒出三条同 bundle 的
  记录，加上钉住的那条，正好是界面上的四个图标。
- 新增 `cliApp()`：CLI 分支（`--ensure=` / `--release=` / `--mgmt-*` / `--explain=`）**连
  `NSApplication` 都不创建**。只靠 `setActivationPolicy(.prohibited)` 仍会在 Dock 留格子，
  真正的判据是「别让 LaunchServices 记一次 App 启动」；这些分支全链路只用 Foundation。
- `DockolateHub` 的 Info.plist 增加 `LSBackgroundOnly`：后台中枢每次启动都会在「最近使用」
  留一条记录，`LSUIElement` 不足以让它彻底不进 Dock。
- Hub bundle 被 LaunchServices 直接拉起（`open -a` / 双击 / 登录恢复）时 argv 里没有 `--hub`，
  旧代码会退化成「前台 GUI 副本」并抢走 `instance.lock`，让真正的 GUI 静默 `exit(0)`；
  现在按 bundle id 判定，一律进后台模式。

### Changed — 互斥判定改成进程内调用（不再 fork 自身）

- `MainWindow.runEnsure` 每次判定都会 fork 一份自身可执行文件（`--ensure=… --json`），一次
  界面动作就多一个进程、多一次 1.2 s 采样差分。现在改为**同进程**调用
  `HubEnsure.decide(target:ask:forceSwitch:)`，采样放后台队列，结果回主线程弹窗。
- `HubEnsure.run`（CLI 入口）拆成两层：`decide` 只算并返回 `Outcome`，`run` 负责打印与退出码；
  `--ensure` / `--release` 的对外行为不变。
- 新增 `--self-test-admit=<模型>`：在后台队列跑一次与界面完全相同的判定并打印结果，用来验证
  「不再 fork 自身」这条路径（不建 AppKit、不动模型）。

### Fixed — 「挂载待机」的模型不算互斥占用

- 判断「谁在跑」时只认 `running` / `loading`，漏了 `idle`（模型已加载、占着内存但没在解码）。
  于是一个占着几十 GB 的模型挂着待机时，中枢对「拉起另一个重模型」仍答「与在跑的模型不互斥」，
  真叠上去会把机器压爆。界面各处一直是三态一起算，这里对齐。

## [1.8.1] — 2026-11-04

### Fixed — 引擎归属：ComfyUI 是引擎，不是模型

- **引擎可以「认领」模型**：`modelOverrides` 新增 `assignedEngine`，把磁盘上的模型挂到某个引擎托盘下，
  不必为每个模型都写一条启动配方。归属优先级：配方声明的 `engine` → `assignedEngine` → 运行时自报 →
  「未绑定引擎」托盘。
- ComfyUI 的配方改为声明 `engine: "ComfyUI"`，因此它自己形成一个引擎托盘；Qwen-Image 2.1 / Edit 系列的
  权重通过 `assignedEngine: "ComfyUI"` 落在同一个托盘里，不再孤零零地待在「未绑定引擎」。
- `--explain` 增加「归属引擎」一行，托盘归属可直接查。

## [1.8.0] — 2026-11-04

### Added — 模型识别层完全数据驱动 + 引擎托盘 + 可排序

- **识别规则进数据**：新增 `registry.json` 的 `classifyRules` / `modelOverrides` / `engineFamilies`，
  模型类型、别名、是否属于「部件」全部可由用户配置，**改规则不必重新编译**。
- `--explain=<目标>`：打印某个条目命中了哪条规则、证据是什么（规则可查，不靠猜）。
  `--mgmt-list --all` 显示被折叠的部件；`--mgmt-action` 支持 `id` / `recipe:<id>` / `engine:<名>` 三种写法，
  名称有歧义时报错并列出候选，不静默猜一个。
- **引擎托盘**：模型管理器按「能启动它的引擎」分组，引擎即托盘；没有配方的进「未绑定引擎」托盘
  （诚实单列，不按文件格式瞎猜）。托盘一行放不满会并排 2～3 个。
- **排序**：托盘（调用次数 / 名称）、模型（调用次数 / 名称 / 大小），默认按调用次数；
  调用次数跨重启累计（引擎计数归零时按增量累加，不丢历史）。
- **类型视觉**：每张卡片标题行带类型图标，并有同一枚图标放大成半透明**水印**铺在卡片底上，
  形状 + 颜色双通道，远看就能分辨推理 / 生图 / 视频 / 语音 / 嵌入 / 服务。
  图标与配色也可用 `registry.json` 的 `categoryVisuals` 覆盖。

### Changed — 部件不再占列表

- LoRA、投影层、VAE、ControlNet 这类**部件默认折叠**，不再混在模型列表里当模型摆着；
  头部提示「已折叠 N 个部件」，需要时 `--all` 或 `defaults write … dk.showParts -bool YES` 展开。

### Fixed

- 内存池刻度画在了「池外」小箱右侧，看起来像小箱也带整机容量的刻度：现在刻度紧贴池壁，
  池外小箱挪到最左、明显缩小（更窄更矮），不再与池壁刻度共用一个视觉轴。
- 配方匹配用字符串包含判断，导致一个配方的运行状态被写到另一个模型的卡片上（幽灵卡片、重复卡片）。
- 停止命令在「没有进程可杀」时返回非零退出码，被误报成「停止失败」。
- 主权重目录名里含 `mtp` / `lora` 字样时被误判成部件。

## [1.7.0] — 2026-11-03

### Added — 管理 API（给用户的 AI 用）+ 程序本体完整性

- `--api '<json>'`：一个请求一行 JSON 回答，`model.add/update/remove/launch/stop`、
  `config.get/set`、`workgroup.*`、`status`、`doctor` 全都有；不依赖 GUI 在跑。
  写 `registry.json` 走「读原始 JSON → 改字段 → 原子写回」，不丢未知字段，写前留 `.bak`（保留 5 份）。
  文档：`docs/CLI_API.md`；契约测试：`tests/verify_api.sh`（28 项，全部在临时状态目录里跑）。
- `--doctor`：清单哈希 + `codesign --verify` + 配置语义 + LaunchAgent + 中枢新鲜度，一次全查。
- **完整性清单**：`build.sh` 在签名前写 `Contents/Resources/manifest.json`（资源 SHA-256），
  启动时检测程序本体是否被改过并提示（`DOCKOLATE_SKIP_MANIFEST=1` 可跳过）。
- **安装留旧版**：`--install` 把旧 bundle 移到 `~/Applications/_prev/`（保留 3 份），
  `build.sh --rollback` 一键回滚。
- **系统版安装**：`tools/install-system.command` 装到 `/Applications`，`root:wheel` + 去写权限
  （同用户进程改不动），配套 `tools/uninstall-system.command`。
- 状态目录统一走 `SupportDir`，支持 `DOCKOLATE_SUPPORT_DIR` 覆盖（测试隔离用）。
- 配方语义校验：重复 id / 端口冲突 / 越界端口 / 缺 start / 估算荒谬 ⇒ 显式 warning，`--doctor` 可见。

### Changed — 蓄水池改「敞口水箱」（废弃冰山，2026-11-03 用户裁定）

- 水箱恢复**固定大小、顶部开口**：只画左右两壁与池底，口沿不封线；空闲统一挪到最上面，
  改**绿色**。
- 模型浮出池口的部分画**红色**警告，口沿上方给「溢出 N GB（模型名）」气泡。
- 未载入内存的权重移到池子右侧下方的**「池外」小箱**：颜色与池内同名模型一致、名字相同，
  不再在池内凸起（冰山方案下线）。
- 模型改为**按体积竖直叠放**：并排多列会让各列起始高度错开，并在高处留出读不出含义的空白。
- 色块高度 ≥ 17 pt（按字体量出）才在块内居中写名字，低于阈值不写（名字仍在图例里）。
- 修**假溢出**：`系统 / 应用与其他 / 压缩` 按权重分「已用 − Σ模型」，不再把模型的 Metal 页
  既算进 wired 又算进模型列（实测（同机复现）会算出超过物理内存的合计）。
- 新增验收：`--demo-pool` / `--demo-pool=overflow` 与 `--dump-pool`（导出与绘制同源的几何）。

### Added — 内存蓄水池（冰山视图 · 已被第四版取代）

- 「内存池」条换成**竖直蓄水池**：顶部模型（实心＝已驻留 / 虚线＝未加载）→ 空闲 →
  沉底（应用与其他 / 系统内核 / 压缩 / **预留在最底**）。
- **驻留口径改进程树 RSS**：footprint 不计 mmap 权重页（大模型：只有进程树 RSS 的三分之一左右），
  实测让「系统与其他」那根巨大灰条缩掉大半 —— 原先那块灰条的真因。
- **池内不写字**：层名与数字全在右侧图例（配小色块），池内只靠拉开颜色的色块区分。
- **版式统一**：所有色块圆角矩形（r=3）+ 统一 3 pt 窄缝；薄层（<4 pt）不缩缝、改用 r=1.5，
  空闲带加 0.8 pt 描边，保证 1–2 GB 的空闲也看得见。
- **动态头寸**：水池上沿会随「最高的冰山尖」抬高（水面到窗口上沿的距离可变），
  冰山尖因此永远有地方露出水面；模型不跑时头寸归零。冰山顶用模型色 45% 填充 + 虚线边，
  空闲改白色（＝空的），避免两者被读反。
- 缓慢浮动动画：±1.6 pt / 8 fps，只在窗口可见、模型 ≤3、系统未开「减弱动态」时跑。
- 新增 `--shot-pool=<png>` 单独渲染蓄水池；演示数据改成自洽的一组数字。
- **页序**：蓄水池置顶（用户令）→ 模型运行时 → 模型管理器 → 工作组；蓄水池与扫盘无关，
  刷新时就先画（否则开始扫盘那几秒顶部是空的）。

### Changed — AI 管理的模型方块重做（等宽、变高、按状态着色）

- **方块等宽、只改高度**：高度 = 模型大小，走凹函数 `112 + 104·sqrt(size/sizeMax)`（与内存池段长同一条曲线）。
- **方块表面按状态着色**：蓝＝运行中/待机，琥珀＝拉起中/停止中（边框加粗），绿＝可拉起，
  黄＝勉强够，红＝内存不足，灰＝不可单独起/未配置启动方式。用不透明混色，浅底上才看得见。
- **单一砖石网格**：不再按分类切成多段（每段只剩一两行 ⇒ 一列装不下几块）；
  分类降为方块内的小标签，落块进「当前最矮的列」。
- **紧凑方块**：高度 < 150 pt 的方块藏副标题与状态行，只留名称/盘占/按钮。
- **长名换行**：两行显示并在第二行末尾省略，不再靠加宽方块。
- **页序调整**：模型运行时 → 模型管理器 → 内存池 → 工作组（管理器提到内存池之前，
  默认窗口里一列从 2 块变成 4 块上下）。
- 演示数据补了「勉强够」一档（`--demo-models` 才能验收黄色）。
- 新增 `--dump-tiles`：渲染时导出每个方块的真实 frame（id/y/h/x/w），几何验收不靠看图估。

### Added — 模型运行时里直接卸载；launch 结果落日志

- **「模型运行时」每行右侧新增「卸载」按钮**：内存里正在跑的模型就地卸载，不用再滑到下面的
  模型管理器里找同一张卡。判据与管理器一致（`canStop`），停止过程中按钮变「停止中…」并禁用，
  走的仍是同一个 `actions.stop`，所以端口释放 / 内存回收等待与管理器完全一致。
- **`action-<id>.log` 记录结果行**：`✓ 停止完成（退出码 0，端口已释放）` /
  `✓ 已拉起（端口 N 就绪）` / `✗ 启动命令退出码 N` + launcher 输出尾巴。此前只记
  `spawned pid`，launcher 以非 0 退出（例如内存闸门 `return 7`）时日志里没有任何痕迹，
  用户看到的就是「点了没反应」。

### Added — 生图 / 视频改显示「轮次 · 每轮耗时 · 当前这轮」

图片和视频模型不再显示 prefill / decode（媒体引擎根本没有这两个阶段）。配方里声明
`"media": "comfyui"` 或 `"media": "mlxserve"` 后，那一行改显示：

- **已出 N 张 / 段**（按产物边界数，不按 HTTP 请求数）
- **平均 / 最近 / 最快最慢 每轮耗时**（观测到的轮次少于总轮次时标「（观测 N 轮）」）
- **当前这张 / 这段已用多久**，视频带 `12/20 步`；队列里还有几个（ComfyUI）

来源：ComfyUI 走 `/queue` + `/history`（`execution_start` / `execution_success` 毫秒时间戳，
轮次与耗时是引擎真值）；H3 / mlx-serve 走引擎日志的三条边界（开轮 / 步 / 出片）。
观测不到起点的那一轮只计轮次、耗时标「未观测」——不猜数字。

新增 `--media=<端口> [--watch=秒]` 在终端直接验媒体指标；`--shot-height=N` 按任意高度离屏截图。

### Fixed — ComfyUI 在界面里变成两张卡

只有端口、没有引擎名与权重模式的服务配方，之前匹配不上自己的运行行，管理器里同时出现
「ComfyUI（未运行）」和「ComfyUI（运行中）」；现在按端口认领（自检里有断言）。
H3 配方的 `log` 路径原本指向一个不存在的文件名，已改成实际写日志的那个。

## [1.6.0] — 2026-10-28

### Changed — 主界面改卡片式，拆成「首页 / AI 管理」两页

窗口不再是一屏手工摆位的读数，而是可滚动的卡片页（`docs/DESIGN.md` 是新的设计权威）：
首页放三格总览、内存去向堆叠条、本机 AI 模型、进程三榜；AI 管理放运行时指标、模型管理器、工作组。
布局全部 Auto Layout + `NSStackView`，卡片的宽度跟随页面，不再靠坐标硬凑。

### Added — 模型运行时指标（这一趟跑了多久 / 多快）

每个在内存里的模型可以展开看：**运行时间、平均 prefill、平均 decode、请求数、输入/输出 token、
平均 TTFT、数据来源**。三条来源按可靠性排序：

- **某 MLX 引擎的 `/metrics`（JSON）** —— `Σprompt_read ÷ Σprompt_ms` 是真 prefill（不含前缀缓存），
  `Σoutput ÷ Σdecode_ms` 是 decode，`since` 给起算时间；
- **Prometheus `/metrics`**（llama.cpp / vLLM / SGLang / TGI）—— 累计 token ÷ 累计秒；
  llama.cpp 需要 `--metrics` 启动，否则界面照实写「指标来源未配置」；
- **引擎日志**（引擎日志里的 `Done · input … cached … · TTFT … · tok/s`）—— prefill 剔除缓存命中，
  按本次加载的起始标记切分、增量读取。

拿不到就写「—」，不编数字。另一类引擎日志里的 `reading the prompt` 含缓存命中，
按它算会得到 1 万 tok/s 的假数，代码里已明确不用它算 prefill。

### Added — 本地模型管理器

- **扫盘识别 + 自动分类**：对话/推理、生图、视频、语音、嵌入/检索、服务、部件；
  同一模型目录下的主权重与部件（`transformer` + `vae` / `text_encoder`、`IQ3_S` + `mtp`/`mmproj`）
  归成一行；扫描根下互不相干的散件不硬凑。
- **内存可行性三色**：估算 = 权重（磁盘实测）+ 开销（按类别 10–22%），跑过一次后改用实测峰值；
  配方可声明 `estMemGB`（MoE + mmap 的模型，权重文件 ≠ 常驻）。
  可用 = 物理 − 已用 − 余量（默认 6 GB）：绿 ≤ 可用×85%，黄 ≤ 可用，红 > 可用。
- **统一拉起 / 卸载**：`launchers.json` 的配方（shell 串或 argv 数组）驱动；
  Ollama 与 LM Studio 有内置适配器；没有配方的条目明说「未配置启动方式」，
  运行中的可以「结束进程」。**启动命令可以是常驻进程**（llama.cpp / ComfyUI），
  以「端口就绪」判成功，超时会清掉没退出的子进程。
- **工作组**：把几个模型绑成一个名字一起拉起 / 一起停，合计估算同样三色判定能否并存。

### Fixed

- **家族名被版本号截断**：`deletingPathExtension` 把 `My-Chat-Model-27B-…` 的 `.8-27B-…` 当成扩展名，
  列表里只剩 `Qwen3`。只剥已知权重扩展名。
- **带 MTP 头的主权重被误判成「草稿头」**：角色以 `config.json` 的 architectures 为准。
- **HF 缓存里的符号链接字节数按链接本身算**：整份权重显示「盘 —」，现按目标文件统计。
- **默认扫描根顺序**：用户目录排在 HF 缓存前面，按 inode 去重时不会把用户目录那份丢掉。
- **扫盘用过期快照对账**：扫盘只缓存磁盘单元，运行时对账每次探测后重算，不再出现「全都没登记」。
- **服务类配方的目录不再当扫描根**：否则 ComfyUI 那种目录会变出十几行「几十上百 GB 的模型」。
- **没拉起过的模型也挂着可点的「卸载」**：判断写成了「有停止配方就算能卸载」，
  应该只对**真的在内存里**的模型（运行 / 待机 / 加载中）生效。现在未运行的条目只有「拉起」可点，
  运行中的才亮「卸载」（无 stop 配方时退化为结束进程，tooltip 说明）。
- **内存口径在 GPU 高负载时虚高**：macOS 26+ 的 Metal 显存既算匿名页也算 wired，
  「应用 + 联动 + 压缩」会超过物理内存（实测会算到超过物理内存的合计），「可用」永远是 0、
  管理器把所有模型都判成放不下。现在超过物理内存时改用 `max(应用, 联动) + 压缩`，
  窗口里两段合并成「应用+显存」并注明重叠；常规机器仍走老口径。
- **进程识别**：`python -m serve/server.py --engine strata` 这类包装进程现在能认出引擎名
  （只看 argv[0] 会被端口兜底表叫成 llama.cpp）；参数里的路径只取最后一段
  （`~/models/...` 曾让 llama.cpp 的进程被认成 MLX）。

### Tests

`tests/verify_manager.sh`（46 条断言：分类 / 估算 / 三色 / 配方匹配 / 引擎日志 / 引擎 JSON），
并接入 `tests/verify_all.sh` 的发布前矩阵（同时补拍 AI 管理页截图）。

## [Unreleased]

## [1.5.0] — 2026-10-28

### Added — 签名表外置：新引擎不必等发版（方案 M4）

The parts of detection that are **pure data** now live in `resources/adapters.json`
(inside the bundle) and can be extended without rebuilding the app:

| 段 | 作用 |
|---|---|
| `processHints` | 进程特征词 → 引擎显示名（外部条目优先于内置 68 条） |
| `ports` | 端口 → 兜底显示名（只在进程认不出来时用） |
| `states` | 引擎自报的状态串 → `resident` / `loading` / `failed` / `absent` |
| `roles` | 文件名/目录特征词 → 角色（草稿头 / 投影 / LoRA / VAE / 文本编码器） |
| `probePaths` | 诊断与发现报告里额外探测的路径 |

叠加顺序：内置 → `~/Library/Application Support/Dockolate/adapters.json`（用户覆盖）
→ `DOCKOLATE_ADAPTERS=<path>`（排障/测试）。**解析失败只警告、不致命**：坏 JSON 不会让应用起不来。

`--check-adapters` 打印每份来源是否读到、条目数与解析警告——加完数据用它确认加对了。

### Added — 发布前自检矩阵

```bash
bash tests/verify_all.sh        # 三套回归 + 一趟「干净环境」冒烟，产出 tests/last_report.json
```

- 三套回归：引擎探测（28 条断言 / 10 fixture）、身份+清单（15 条）、签名表外置（14 条）；
- 「干净环境」= 换一个**空的 HOME**（没有模型、没有配置、没有缓存）：清单为空、无引擎时探测正常返回、
  两个窗口仍能渲染出非空白 PNG、发现报告是合法 JSON；
- 结果写成 `tests/last_report.json`，可直接附在 Release 里。

### Added — 签名表回归（关键一条）

`tests/verify_adapters.sh` 端到端验证「不改代码就认新东西」：
同一台假引擎、同一个二进制，仅靠一份 JSON，就把一个二进制**没见过**的状态串（`warmup-x`）
从「待确认」变成正常显示；再用一个名字本身就是特征词的假引擎二进制，验证进程指纹命名。
坏 JSON 也覆盖：只警告、返回非 0、引擎探测照常。

## [1.4.0] — 2026-10-28

### Added — 身份层：这是哪个版本，不再靠名字猜（方案 M2）

- Reads the **file header**, not the file name: GGUF header KV (`general.architecture`,
  `general.name`, `general.size_label`), the safetensors JSON header, and `config.json`
  (`architectures` / `model_type` / `quantization{bits, group_size, mode}`).
- Distinguishes **role**: 主权重 / 草稿头（MTP）/ 视觉投影（mmproj）/ LoRA / VAE / 文本编码器 —
  from the GGUF architecture suffix, the file name, or the ComfyUI-style parent directory.
- Dedupe by **inode**, not by path: hard-linked copies of the same bytes (and HF snapshot
  symlinks into `blobs/`) collapse into one row, so the disk totals stop double-counting.
- A directory that holds only draft heads / projectors and has subdirectories is treated as a
  **container**, not a model — that is what turned "a folder of loose gguf files" into fake models.

### Added — 清单层：盘上有哪些版本，看得见（方案 M3）

- Scans **known stores only** (Hugging Face cache, Ollama manifests, LM Studio, ComfyUI model
  directories) plus `modelDirs` from `engines.json` plus **the directories a running engine
  declared in its own argv** (`--model-dir` / `--model-path` / `--model`) — "where the engine
  loads from" is better evidence than guessing a user's folder.
- Reconciles three sources (engine-reported id × header identity × disk directory) by score, so
  a running 8-bit model is linked to its 8-bit directory and not to the 4-bit sibling.
- New rows for weights **no engine has registered** (state 在盘未登记), plus a new
  **本机模型清单** window (menu ⌘I) that lists everything with quantization, role, disk and memory.
- Only counts a directory as a model when there is positive evidence (config.json, real GGUF
  header, or safetensors); a lone `.bin` pack is not a model.

### Added — 诊断

- `--identify=<path>` prints one weight tree's identity.
- `--inventory [--json] [--dirs=a:b] [--no-defaults]` prints the reconciled list.
- `--shot-inventory=<png> [--demo-inventory]` renders the new window in-process (no screen
  recording permission needed).
- `--discovery-report=<file>` exports a **redacted** JSON (payload shapes, candidate scores, chosen
  adapter, counts) — no model names, no paths, no pids, no keys.
- `tests/verify_identity.sh` + `tests/make_fixture_tree.py`: 15 assertions over a synthetic weight
  tree (MLX dir with `quantization`, GGUF with a real header, draft head, hard-link duplicate,
  empty shell, VAE role).

### Fixed — 截图验收与系统外观解耦

- The in-process window capture now paints the window background inside the bitmap's own graphics
  context. In dark mode the previous code produced white text on a transparent (→ white) buffer,
  i.e. an apparently blank window.

## [1.3.0] — 2026-10-28

### Changed — detection is scored, not first-match (plan M0 in `docs/引擎发现_方案v1.md`)

- Every known shape is collected first and the answer is chosen by **how much the payload
  actually says** (per-model state > resident bytes > disk/quant fields > a bare id list >
  an empty array). Previously the first branch that parsed won — that is exactly how a
  half-Ollama-compatible server with a rich `/v1/models` had its state ignored.
- A "nothing is loaded" conclusion now needs **two independent negatives** (`/v1/models`
  reporting nothing resident *and* `/api/ps` being empty). With fewer, the row reads
  **待确认 / unconfirmed** and the tooltip names what was observed instead of asserting a negative.
- State strings the app does not recognise are shown **verbatim**
  (「引擎自报状态 "warmup-x"」) instead of being folded into "not loaded".
- A port that answers but whose payload matches no known shape now gets an
  **unconfirmed** row rather than vanishing — only when there is evidence it is a model engine
  (process identified by fingerprint, or the port declared by the user), so macOS system
  services sitting on default ports do not turn into noise.

### Added — regression suite and diagnostics

- `tests/verify.sh` + `tests/fixtures/*`: ten recorded payload shapes (Ollama classic, the
  empty-`/api/ps`-but-stateful regression, loading, unknown state, ids-only, LM Studio, A1111,
  ComfyUI, unrecognised shape, all-empty), 28 assertions, run against `--engines`.
- `--probe=<port>` prints every probed path, the payload **shape** (keys / types / counts —
  never values), every candidate with its score, and the chosen adapter: safe to paste into a
  bug report.
- `--engines --ports-only` restricts scanning to the declared ports (used by the suite).
- The model-row footnote now counts hidden **unconfirmed** rows when the four-row limit pushes
  them off the list.

## [1.2.0] — 2026-10-28

### Fixed — engines that report per-model state were read from the wrong endpoint

- The Ollama probe (`GET /api/ps`) ran first and claimed any server that also speaks
  the Ollama API. Such a server (e.g. **mlx-serve**) lists only *fully resident* models
  there, so a model that was still loading — or an engine that loads weights on demand —
  showed as "no model loaded" while every weight on disk was dumped into the
  "not loaded" list. The engine itself was also mislabelled.
- `GET /v1/models` is now read **first** when its entries carry per-model state
  (`state` / `loaded` / `bytes_resident`), and `loading` / `error` are reported as such.
  Only when those fields are absent does detection fall through to the Ollama /
  LM Studio / OpenAI-compatible branches — Ollama's own `/v1/models` has no state
  fields, so Ollama detection is unchanged.
- New status **loading** (amber): weights on their way into memory, not yet serving.
- When a server reports `bytes_resident`, that number is shown for the model instead of
  the process footprint — one process can host several models, and process memory is
  then only their sum.

### Fixed — model names

- Repository-style ids keep their prefix (`org/model`, `subdir/model`) instead of being
  cut down to the last path component; only absolute paths and weight file names lose
  their directory. The Ollama-compat `:latest` tag is dropped, real tags (`:8b`) stay.

### Changed — engine names on custom ports

- A process identified by fingerprint now names the engine even when its port is not in
  the fallback table, instead of the generic "local model server" label.

### Added

- The "not loaded" footnote is fitted to the label's real width and collapses to
  "… and N more" rather than being silently cut off by an ellipsis; the full list is in
  the tooltip.
- `--shot-panel=<png>` renders the main window to a PNG **in-process**, so UI can be
  reviewed on machines that have not granted screen-recording permission;
  `--demo-models` injects a snapshot covering running / loading / idle / failed.

## [1.1.1] — 2026-10-23

### Fixed — no machine-specific ports in public code

- Dropped three **non-default** ports from `knownEngines` (multi-instance llama.cpp
  numbers and one used by a retired local engine). That table only supplies a fallback
  *name* for processes that cannot be identified — a process's real listening ports are
  discovered and probed anyway — so hard-coding non-default numbers just freezes one
  machine's history into shared code.
- Removed the extra SD.Next port too: SD.Next reuses A1111's 7860, so that label now
  reads `A1111 / SD.Next / Draw Things`. Fooocus moved to its official default 7865
  (the old value was habit, not its default).
- Concrete port numbers in comments and changelog prose became generic wording
  ("a reverse proxy / gateway port"), and machine-specific memory figures were dropped
  from code comments — those describe an operating site, not the detection rule.

## [1.1.0] — 2026-10-23

### Added — engine whitelist

- Process hints (`kindHints`) went from 30 to **68 keywords** covering four families:
  conversational (Ollama, LM Studio, llama.cpp/llamafile, vLLM, SGLang, TGI,
  TensorRT-LLM, LocalAI, Xinference, FastChat, OpenLLM, LiteLLM, TabbyAPI,
  KTransformers, MLC LLM, RamaLama, Petals, GPT4All, Jan, Docker Model Runner,
  text-generation-webui, KoboldCpp), MLX-family engines (Splash, oMLX, MTPLX,
  MLX 系与 mlx_lm/mlx_vlm 服务), image/video (ComfyUI, SwarmUI,
  Fooocus, InvokeAI, SD.Next, sd.cpp, A1111/Forge/reForge, Draw Things,
  DiffusionBee, Amuse, mflux, Qwen-Image, Flux, Wan, MiniMax, HunyuanVideo,
  LTX-Video, CogVideo) and speech (Whisper, Kokoro, Coqui, ChatTTS, Piper, XTTS).
- `knownEngines` fallback port table: 16 → 19 entries, official defaults only
  (added Jan 1337, GPT4All 4891, OpenLLM 3000, LiteLLM 4000, Xinference 9997,
  SGLang 30000, SwarmUI 7801, Fooocus 7865).
- Ordering is documented in-file: specific patterns precede generic ones
  (`reforge` before `forge`, `text-generation-webui` before `webui.py`), and
  `quickHints` deliberately omits broad words (`swift`, `exo`, `wan`) so the 2-second
  scan does not parse argv/fd tables of unrelated processes.
- `knownEngines` now carries an explicit warning **not** to register a reverse proxy
  or gateway port as an engine — a proxy listed as an engine reports the same model
  twice.

### Fixed — engine rows for two-layer engines (某 MLX 引擎)

- **A model whose weights live in a child process was reported as an idle shell.**
  Each engine row took its memory and activity from whichever process *listens* on
  the port. 某 MLX 引擎 serves HTTP from a small Python parent and runs the
  model in an `engine/splash serve-native` child (tens of GB, all the GPU work), so the
  row read **「挂载待机 / 只有父进程那点内存」** while the machine sat at 60–85 % GPU decoding —
  and `splash` was not in the process-name hints at all, so the child was never
  scanned to begin with.
- Fix: `splash` added to the process hints; every engine row now aggregates memory
  and CPU/GPU activity across the holder's **process tree** (`ppid` read via
  `PROC_PIDTBSDINFO`), and descendants of a claimed holder are skipped instead of
  being listed a second time.
- Verified live (2026-10-23, Apple Silicon): row went from `挂载待机`（只看到父进程） to
  `正在运行`（父 + 子合并）with the engine showing 85 % GPU. Cross-check: the app's own
  top-memory list read the same figure for the child, and parent + child matched the
  reported total.
- Whitelist verified with a fake OpenAI-compatible server on a spare port: it was picked up
  as `Xinference` and listed both served model ids, with no duplicate row for the
  two-layer engine's parent/child pair.

### Docs — discoverability

- New **landing page** `docs/index.html` for GitHub Pages
  (https://autugit.github.io/dockolate/) — `SoftwareApplication` + `FAQPage`
  JSON-LD, OpenGraph/Twitter cards, direct download button.
- README (EN + zh-CN): new "Common questions" section — nine natural-language
  questions a stranger would actually type (GPU without `sudo`, which local
  models are resident, Apple Silicon vs Intel, permissions, difference from
  iStat Menus / Stats / Activity Monitor, custom ports, the name).
- Repository topics 10 → 15: `apple-silicon`, `cpu-monitor`, `local-ai`,
  `macos-app`, `resource-monitor`.
- `docs/开发文档.md` §13 records the measured search-index state: GitHub repo
  search finds the repository, GitHub code search does not yet, and web search
  engines have not indexed it (the repo was ~20 h old with zero inbound links).

## [1.0.0] — first public release

The first version published on GitHub. Everything below was already running on a
day-to-day machine before release; the engine table was verified against fake
servers speaking the real protocols (see *Verification* at the end).

### Dock icon

- 2×2 water-level gauge: `C` CPU (top-left), `G` GPU (top-right), `M` memory
  used (bottom-left), `Z` compressed + swapped (bottom-right). No digits —
  colour and level carry the meaning at Dock size.
- Four colour bands: <20 % blue, 20–50 % green, 50–80 % yellow, ≥80 % red.
- Repaints only when an integer percentage changes (0.5 s interpolation,
  2 Hz), which is what keeps the app at ~1.5–2.3 % CPU.

### Window

- **Local AI models in memory**, sorted by footprint, each row tagged
  running / loaded-idle / failed, with a separate line for downloaded-but-not-
  loaded models.
- Top 3 processes by CPU, by **per-process GPU** (no `sudo`, no `powermetrics`),
  and by physical memory.
- Memory breakdown (app / wired / compressed / cached / free), swap usage, and
  the `Z` pressure reading.
- Row count adapts to how many models are present; the window shrinks instead of
  leaving blank rows.

### Engine discovery

- Zero-config port table covering Ollama, LM Studio, llama.cpp, vLLM, MLX/oMLX,
  ComfyUI, A1111/Forge, Draw Things, Fooocus, InvokeAI, KoboldCpp,
  text-generation-webui and any OpenAI-compatible endpoint.
- Model names come from each engine's own API (`/api/ps`, `/api/v0/models`,
  `/sdapi/v1/options`, `/queue`, `/v1/models`), never guessed from config.
- Engines behind API keys: add keys in
  `~/Library/Application Support/Dockolate/engines.json` or via
  `DOCKOLATE_KEY_<port>`; without a key the row shows the engine name and port
  instead of inventing a model name.

### Display surfaces

- Dock icon readout and menu bar readout are independent checkboxes, persisted
  in `UserDefaults`. Both, either, or neither.
- Menu bar readout: compact colour-coded `C12 G40 M63`.

### Packaging

- MIT licence, English and Chinese READMEs, single `swiftc` build, no
  dependencies, LaunchAgent for login start + crash restart.

### Fixed during development

- macOS 27 kernel `socket_info` is 24 bytes larger than the SDK header; naive
  casting returned garbage ports (`soi_kind == 0`). Fields are now read by byte
  offset with the returned size as the shift, plus a family/state double check.
- Window height used an incremental `height -= delta` and could shrink to
  nothing when the model count toggled; it is now computed from a base frame.
- A LaunchAgent plus a user `open` started two instances fighting over the Dock
  icon. Comparing pids was not enough: on login the LaunchAgent's `RunAtLoad` and
  the Dock's session restore launch both copies within the same second, and each
  looks for the other before the other has registered — both survived and drew a
  Dock icon. Single-instance is now arbitrated by an exclusive `flock` on
  `~/Library/Application Support/Dockolate/instance.lock`; the loser activates the
  winner and exits. Verified by launching two copies simultaneously.
- Engine restarts left two rows for one engine (an old process without a port
  next to the serving one); orphan memory is merged into the serving row.
- `screencapture -R` grabs whatever window is on top; verification uses
  `screencapture -l<windowNumber>` instead.

### Verification before release

- Icon geometry and colour bands checked by exporting the drawn PNG
  (`--dump --mock=…`) and reading it back, not by eyeballing the Dock.
- Engine protocol layer checked with local fake servers speaking the real
  response shapes for Ollama (`/api/ps` + `/api/tags`), LM Studio
  (`/api/v0/models`) and A1111 (`/sdapi/v1/options`); the running / not-loaded
  split and the `[hash]` suffix stripping were confirmed.
- ComfyUI and an oMLX deployment verified on real hardware, including the
  `ckpt_name` lookup through `/queue` → `/history`.
- **Not verified against real installations** of Ollama, LM Studio or A1111 —
  those were only exercised at the protocol level. Reported plainly so nobody
  mistakes it for a tested integration.
