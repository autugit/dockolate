# Dockolate 界面规范（DESIGN.md）

> 这份文件是界面的**唯一权威**：token、组件、布局语法、验收口径都从这里取。
> 数值全部来自 `src/CardKit.swift` / `src/main.swift` 的实际实现（反推，不是另起一套）。
> 改界面时先改这里，再改代码；代码与文档冲突以代码为准，并回头修文档。

最后更新：2026-12-23（§3.37 并发聚合速度 + 模型卡片累计统计）

---

## 1. 设计立场

一块常驻 Dock 的**仪表**：信息密度高、状态一眼可判、不抢注意力。
→ 表面原型是「监控 + 操作」：读数用大字号 + 颜色分级；操作只出现在确实能动手的行上。

三条硬约束：

1. **数字要能被信任**：每个数字都必须有来源（实测 / 估算 / 引擎自报），拿不到就写「—」，不编。
2. **状态用颜色，颜色只用一套语义**：蓝＝低/待机，绿＝正常/可拉起，黄＝勉强，红＝危险/不足，紫＝未知。
3. **能动手的行必须有反馈**：按钮点了要有「拉起中 / 停止中 / 失败原因」的可见变化。

---

## 2. Token 表

### 2.1 表面

| token | 值 | 用途 |
|---|---|---|
| `pageBG` | 白 94.5% | 页面底色（卡片之外） |
| `cardBG` | 白 99.5% | 卡片 |
| `cardBorder` | 白 86.5%，1px | 卡片描边 |
| `trackBG` | 白 90% | 水位条 / 堆叠条槽底 |
| `hairline` | 白 90%，1px | 卡片内分割线 |

### 2.2 文字（浅色外观下固定值）

| token | 值 | 用途 |
|---|---|---|
| `ink` | 白 10% | 正文 / 数值 |
| `inkSecondary` | 白 38% | 次要说明 |
| `inkTertiary` | 白 55% | 表头、脚注、分组标题 |

> 窗口 `appearance` 固定 `.aqua`：验收截图与系统深色模式解耦（`cacheDisplay` 不画窗口背景，
> 深色模式下动态色会解析成白字落在白底上，整扇窗看起来「消失」——踩过）。

### 2.3 语义色

| token | RGB | 语义 |
|---|---|---|
| `blue` | 0.32 / 0.62 / 0.98 | 低负载、挂载待机、运行中的可行性 |
| `green` | 0.30 / 0.80 / 0.42 | 正常、可拉起、正在运行 |
| `amber` | 0.98 / 0.75 / 0.20 | 中等、勉强够、加载中 |
| `red` | 0.95 / 0.32 / 0.28 | 高负载、内存不足、故障 |
| `purple` | 0.62 / 0.50 / 0.88 | 未知状态（待确认）、内核联动内存 |

浅底上当文字用要压深一档：`DS.ink(color)` = 该色混 28% 黑（纯绿当正文对比度不够）。

### 2.4 字阶

| token | 字号 / 字重 | 用途 |
|---|---|---|
| `bigStat` | 30 mono semibold | 资源管理器三个大数字 |
| `summary` | 15 mono semibold | 卡片主读数 |
| `body` | 13 | 卡片标题、行标题 |
| `row` / `rowMono` | 12.5 / 12.5 mono semibold | 列表行 |
| `section` | 11 semibold | 分组标题、小标题 |
| `caption` / `captionMono` | 10.5 / 10.5 mono | 说明、脚注、指标行 |

### 2.5 间距与圆角

| token | 值 |
|---|---|
| `pageInset` | 20 |
| `cardInset` | 16 |
| `cardGap` | 14 |
| `stackGap` | 8 |
| `rowGap` | 6 |
| `cardRadius` | 12（徽标 = 高度一半 9） |

---

## 2.5 封装与接口（2026-11-03 用户裁定）

**问题**：程序要被用户的 AI 深度调用，但不能被同用户进程（含本地模型）误改坏。

- **程序本体 vs 状态**：`.app` 只含二进制 + 图标 + `adapters.json`；**所有可写状态**在
  `~/Library/Application Support/Dockolate/`（经 `SupportDir` 单一入口，`DOCKOLATE_SUPPORT_DIR` 可覆盖）。
  运行时不写自己的 bundle。
- **单 app + 增量更新（G371）**：只有一个 `/Applications/Dockolate.app`（GUI 与中枢
  `--serve` / `--hub` 同一个包，见 §2.6）；`root:wheel` + 去写权限，升级由
  `tools/install-system.command` 原地增量同步（同一路径 / 同一 bundle id，只替换变更文件）。
- **完整性**：`build.sh` 在签名前写 `Contents/Resources/manifest.json`（资源 SHA-256，被签名封存）；
  可执行文件由代码签名负责（arm64 内核强校验：改代码段直接 `Killed: 9`）。
  `--doctor` 与启动提示都会指出「哪个文件被改过」。只报告不阻断。
- **管理 API**：`--api '<json>'`，一个请求一行 JSON 回答；覆盖模型的增删改查、拉起/停止、
  配置、工作组、自检。写 `registry.json` 走「原始 JSON → 改字段 → 原子写回」（不丢未知字段），
  写前留 `.bak`。契约见 `docs/CLI_API.md`，测试见 `tests/verify_api.sh`。
- **危险动作的护栏**：删配方不动权重；删正在跑的配方要 `stop:true`；没配 `stop` 的强杀要 `force:true`；
  拉起前做与界面同一条内存预检（`force:true` 可跳过）。

---

## 2.6 单 app 与增量更新（2026-12-28 用户令）

- **只有一个 app 包**：`/Applications/Dockolate.app` 同时承载 GUI 与中枢（`--serve` 供应商、
  `--hub` 后台、`--cli` 客户端都是同一个二进制的参数）。不再有独立的 `DockolateHub.app`，
  也不再有 `~/Applications` 开发副本——Finder / 启动台 / Dock 里永远只有一个 app。
- **后台进程不建 NSApplication**：`--hub` / `--serve` 只走 Foundation。建了 `NSApplication.shared`
  就会让 LaunchServices 把同 bundle id 的后台进程记成一次 App 启动（点图标只会激活无窗口进程）。
- **三个 LaunchAgent，全部指向同一个包**：GUI（`/usr/bin/open -W -a` 经 LaunchServices 启动，
  保住 Dock 动态图标）、provider（osascript 包裹 `--serve`，拿外置卷 TCC 上下文）、
  hub 后台（`--hub --interval=5`）。label 与路径固定不变。
- **增量原地更新（`tools/install-system.command`）**：把 `build/Dockolate.app` 与
  `/Applications/Dockolate.app` 逐文件比 SHA-256：
  只复制「变化 / 新增」的文件（临时文件 + 原子改名）；消失的文件归档到状态目录 `_archive/`；
  同步后重新 ad-hoc 签名并收紧为 `root:wheel` 只读；变更前把旧包快照进状态目录 `_prev/`
  （留最近 3 份，`--src <快照.app>` 可回滚）。
  **无变化时不重签、不重启、不要密码**；LaunchAgent 内容相同就不重写。
  真实安装固定走 sudo（沙箱测试用 `DOCKOLATE_APP_DST` 覆盖）；安装态属主若不是 `root:wheel`，
  同一条命令会自动补一次收紧（只 `chown`/`chmod`，不重签、不重启服务）。
- **迁移**：旧 `DockolateHub.app`、`~/Applications` 开发副本、旧 `~/Applications/_prev/*.app`
  一律归档到状态目录 `_archive/`（不删，也不再出现在启动台）。

## 3. 布局语法

```
窗口 800×720（最小 420×520）
┌ 顶栏：Dockolate · C/G/M 读数 · 可用内存 ─── [资源管理器][AI中枢] ┐
├ 模型运行时（App 级常驻区，不随页签切换；左右各 20）────────────┤
├ 页面（NSScrollView + 垂直卡片栈，左右各 20）──────────────────┤
│  卡片：标题 +（右上：副标题 / 操作按钮）+ 内容栈（内边距 16）   │
└────────────────────────────────────────────────────────────┘
```

- **一级导航只有两个**：资源管理器（监控）/ AI中枢（操作）。用 `NSSegmentedControl`，不做侧边栏。
- **模型运行时是 App 级常驻区（2026-12-23 用户令，§3.39）**：挂在顶栏页签下方、页面滚动区上方，
  不随页签切换；两个页面共用这一份。运行时行照旧可展开 / 卸载。
- 卡片宽度一律撑满页面；内容用 `NSStackView` 垂直排列，**不手工摆 frame**。
- 需要等宽的横向分组（三个指标格、三列进程榜）用 `distribution = .fillEqually`。
- 行 = 横向 stack：左侧（点 + 名称 + 副标题）/ 弹性空隙 / 右侧定宽列（盘占、估算、状态、按钮）。
  需要「点得动」的行才放按钮；其余行不放，避免视觉噪声。

### 3.1 资源管理器（监控）

| 卡片 | 内容 |
|---|---|
| 系统总览 | 三格：CPU / GPU / 内存（大数字 + 水位条 + 一行说明），下方一行 Z（压缩+换页）与换页量 |
| 内存去向 | 一条堆叠条（应用 + 内核联动 + 压缩 + 其余）+ 一行图例（含缓存与空闲绝对值）；GPU 显存导致应用/联动重叠时，两段合并成「应用+显存」，图例注明重叠 |
| 进程排行 | 三列等宽：CPU / GPU / 内存，各 3 行 |

> 原「本机 AI 模型」卡（最多 5 行只读缩略）已于 2026-12-23 用户令移除：内容由顶部常驻「模型运行时」覆盖（§3.39）。

### 3.2 AI中枢（操作）

> **术语（2026-11-10 用户令）**：卡片分组与排序选择器里的那一栏，界面文案统一叫 **「引擎」**。
> 2026-11-04 曾用「托盘」作比喻，现废弃；代码里的标识符同步改名（`engineSort` / `engineGroups`），
> 只有 UserDefaults 键 `dk.sortTrays` 沿用旧名，避免丢掉用户已存的排序选择。


| 卡片 | 内容 |
|---|---|
| 模型管理器 | 摘要行（可用内存 / 权重数 / 可拉起数 / 扫描耗时）+ **按引擎分组**（组标题：引擎名 · N 个 · 常驻 X GB；归属只认「配方声明 → 数据指定 → 运行时自报」，都没有就进「未绑定引擎」组）+ 两个排序选择器（**引擎**：调用次数 / 名称；模型：调用次数 / 名称 / 大小）+ 每块：状态色 · 名称 · 来源路径 · 盘占 · 估算内存 · 三色徽标 · [拉起][卸载] |
| 工作组 | 每个工作组一行：名称 · 成员 · 合计估算 · 三色徽标 · [启动全部][停止全部][删除]；右上「＋ 新建」 |

> 原「模型运行时」卡已提到 App 级顶部常驻区（2026-12-23 用户令，§3.39）：每个在内存里的模型一行：
> ▸ 展开 / 名称 · 引擎 / 状态徽标 / 内存；第二行指标：运行时长 · prefill · decode ·（并发 >1 时「并发 N 路」）·
> 请求数 · 输入/输出 token；展开后给 TTFT、数据来源、最近请求时间与口径说明。
> **生图 / 视频不显示 prefill · decode**，改显示 已出几张（段） · 每轮耗时 · 当前这轮已用（见 3.4）。

---

## 3.3 AI中枢 · 卡片流与内存池（2026-10-29 用户裁定）

**目标**：把单列列表改成自适应卡片网格，让窗口可以缩到「一行一个模型」；用一根内存池条替代文字摘要。

### 内存蓄水池（2026-11-03 用户裁定 · 第四版：敞口水箱 / 池外小箱 / 块内名字）

> 用户令：**废弃冰山方案**。未进入内存的权重不再在池子里凸起，改放池子右侧下方的另一个小箱子。

- **水箱固定大小、顶部开口**（用户令）：只画左右两壁与池底（底部 r=10 圆角），口沿不封线。
  视图固有高度固定；唯一例外是「溢出」时在口沿之上多留 ≤56 pt，用来显示红色警告。
- **池内自下而上**：预留（最底，不可用）→ 压缩 → 系统内核 → 应用与其他 → 模型 → **空闲**。
- **剩余空间统一挪到最上面**（贴着口沿＝容量线那一段），统一**绿色**（`0.30/0.80/0.42`）。
- **模型按体积竖直叠放**，不并排多列：竖直方向才是 GB 轴；并排会让各列起始高度错开，
  还在高处留出一块「谁都不占」的空白，读不出余量（2026-11-03 实测后改）。
- **溢出＝红**：模型高过口沿（已用 > 物理内存）的部分画红色条，并在口沿上方给一个
  「溢出 N GB（模型名）」气泡；⛔ 名字不写在红块里——红字压红块读不出（实测踩过）。
- **未载入内存的权重＝池外小箱**（2026-11-03 用户令·第三版）：**宽窗口放在池子左侧**，
  做成**瘦高**形（96 pt 宽、与池子同高、**上下都齐**——底部不齐平是上一版被否的原因）。
  箱内每块**颜色与池内同一模型相同**，**块高按与池子同一个 GB 比例**画（可跨图比较，
  因此不再需要「高度＝占比」这类说明文字），底对齐、自下而上同序；
  名字按英文分行惯例在空格/连字符处**折成多行**，块内裁剪。
  标题两行：「池外」/「未载 N GB」；池内模型全部驻留时写「全部驻留」。
- **窄窗口（< 620 pt，实测应用最小宽 420）换单列版式**（2026-11-03 用户令）：
  池子在下先占满宽度，图例与池外小箱依次排到池子**下面**；空间不够时**优先缩小池外小箱**
  （124 → 64 pt）、箱内**不写模型名**（名字靠池内块与颜色关联）；池旁文字**大幅简化**为
  「物理 X · 已用 Y · 空闲 Z」一句 + 一行色块（空闲/内核/应用/压缩/预留，放不下就折成两行），
  ⛔ 不再列模型行与口径说明。断点切换时视图固有高度随之变化（`setFrameSize` 里
  `invalidateIntrinsicContentSize`）。
- **GUI 里不写实现口径**（用户令）：「块内名字在高度够时才写 · 溢出＝红」这类设计说明属于
  思考过程外溢，已从图例删除；界面上只留用户要看的数据与必要的色块说明。
- **长名字一律按英文分行惯例折行**（2026-11-03 用户令，通用规则，不针对某个模型）：
  池内块、池外小箱块、右侧图例的模型行都折行（空格 / 连字符处断，`hyphenationFactor = 1`），
  ⛔ 不用省略号。图例行高必须**量出来**（`legendTextHeight`），不能按固定 15 pt 估，
  否则折行后图例会压到下面的内容。
- **块内名字的高度阈值**（用户令）：`labelMinHeight = ceil(行高) + 5`（实测 17 pt）。
  色块高度 ≥ 阈值 ⇒ 块中央写名称；低于阈值不写（名字仍在右侧图例里）。
  块内文字**一律白色**（2026-11-03 用户令：这套配色配白字）；浅底（空闲绿 / 加载琥珀 / 应用蓝灰）
  上补一圈极细深色描边（`strokeWidth = -2`，黑 55%）＋轻阴影把字抬起来，字色不改。
  ⚠ 实测对比度：白字在空闲绿 ≈2.1:1、琥珀 ≈1.7:1（低于 4.5:1 的可读线），深色块 5–12:1。
- **口径与顶部内存池条同一条**（2026-11-01 裁定）：`系统 / 应用与其他 / 压缩` 三项按权重
  （wired / 应用−wired / 压缩）**分「已用 − Σ模型」的余量**，三项之和恒等于「已用 − Σ模型」。
  ⛔ 直接拿 wired 当「系统内核」会重复计数（Metal 页既在 wired 又在模型 RSS 里，
  实测（同机复现）会算出超过物理内存的合计 ⇒ 每张图都挂一条假溢出红条）。
- **模型驻留口径（2026-11-10 用户裁定重做）：进程树 `ri_phys_footprint`，不是 RSS。**
  旧条文写反了：footprint 只有 RSS 三分之一，那是 llama.cpp/Strata 那种 mmap 引擎的形态；
  MLX（Splash）正好相反 —— 权重与 KV 在 Metal buffer 里，实测 footprint 约为 RSS 的两倍，
  按 RSS 记会把最大的模型少算一半，残差全被塞进「系统内核」，那一格会膨胀到明显不合理的量级。
- **三个数分开显示，不许混用**：
  · 驻留 = footprint（不可回收：匿名 dirty + wired + Metal/GPU）→ 池内实心块、互斥判定看它；
  · 映射 = `max(0, RSS − footprint)`（文件缓存里的权重，**可回收**）→ 单独一层画在模型之上、空闲之下，
    用低透明度蓝 + 图例「映射 N GB（可回收）」。llama.cpp/Strata 的 `--mmap-experts` 会有几十 GB；
  · 未载入 = 权重体积 − 驻留 − 映射 → 池外小箱。
  实测依据：mmap 读 2 GiB 文件，RSS +2.000 GiB、footprint +0.001 GiB（`MemoryAccounting` 头注释）。
- 读数自洽：预留 + 压缩 + 系统内核 + 应用与其他 + 空闲 + Σ驻留 + Σ映射 = 物理内存。
- 保留 2026-11-02 的版式纪律：池内色块一律圆角矩形（r=3）、统一 3 pt 窄缝、薄块不缩缝；
  刻度与图例画在池外。
- **本条覆盖 2026-11-02 的「池内不写任何文字」**：现在高度够就写名字（用户令）。
- 验收：`--shot-pool=<png>`（配 `--demo-pool` 正常态 / `--demo-pool=overflow` 溢出态）
  ＋ `--dump-pool` 导出与绘制同源的几何（每块 y/h/是否写名字），不靠看图估数。

### 内存池条（宽而扁的方块）

- 总长 = **物理内存**（超过它的一律不许画进池内，否则图自相矛盾）。
- **分段**：系统与其他 · 压缩 · 预留（`reserveGB`，灰色斜纹，**要画出来**）· 各模型 · 空余。
- **换页溢出接在池外**：swap 用量画成附着在池子外侧的一块（独立小段，标明「已换出 N GB」），表示「这部分被挤到另一个池里暂存」，不并入池内总量。
- 「非模型段」**必须复用 `MemoryMath.usedGB()`**（macOS 26/27 的匿名页与 wired 重复计数：常规算法一旦超过物理内存，改用 `max(应用, 联动) + 压缩`）。⛔ 不许另写口径，否则分段和会 > 总量。
- 池内模型段用**进程树 footprint**（`MemoryAccounting.tree`）；映射层单画（可回收）；池外卡片用 `estMemGB`。
  `estMemGB` 的优先级（2026-11-10）：**本机实测峰值（observed.json）> 配方声明 > 权重+开销启发式** ——
  配方里的数是人手估的，与本机实测常差一倍（MLX 引擎偏小、mmap 引擎偏大）。
- **「凸出水面」**：模型方块从池底向上凸出池顶的部分 = `权重体积 − 当前驻留量`，意为「属于这个模型、但此刻不在内存里」（含 mmap 到 SSD 的专家层）。全部驻留时就不凸出。⛔ 凸出部分不占池内横向长度，只向上生长，避免与「占了池子多少」混淆。
- 模型段宽度统一、长度按 `L = Lmin + (Lmax − Lmin)·sqrt(mem / Mmax)`（凹函数：尺寸差异越大，长度差越小；`Lmin≈8pt` 防消失）。

### 卡片

- 最小宽 280 pt，容器宽度变化时 **1 / 2 / 3 列**自适应；最窄即「一行一个模型」。
- **2026-11-02 用户裁定（覆盖上一条的「等高」含义）**：
  - **所有方块宽度一致，只改高度**。高度编码模型大小：
    `h = 112 + (216 − 112)·sqrt(size / sizeMax)`（凹函数，与内存池段长同一条曲线）；
    `size` 取 `estMemGB`，拿不到退回 `diskGB`。
  - 高度 < 150 pt 的方块进**紧凑态**：藏副标题与状态行，只留名称 / 盘占 / 按钮。
  - **方块表面按状态着色**（不透明混色，不用低 alpha 覆盖白底）：
    蓝＝运行中/挂载待机 · 琥珀＝拉起中/停止中（边框加粗） · 绿＝可拉起 · 黄＝勉强够 ·
    红＝内存不足 · 灰＝不可单独起 / 未配置启动方式。先判「内存不足」，再判「不可拉起」，
    否则灰会把红盖掉。
  - **单一砖石网格，不按分类分段**（分段会让每段只剩一两行，一列装不下几块）。
    分类改成方块内的一个小标签；落块规则＝每块放进当前最矮的列（greedy masonry），
    排序＝在跑的置顶 → 分类顺序 → 名称（⛔ 不按大小降序，否则首屏全是最高块）。
  - 长模型名**换行显示**（两行，`wraps + truncatesLastVisibleLine` 才有末尾省略号），
    不靠把方块加宽；按钮钉在方块底部，高度变化时不会浮在半空。
  - AI中枢页面板顺序：**内存蓄水池 → 模型管理器 → 工作组**
    （2026-11-02 用户令：蓄水池放最上面；它一眼说明「内存还剩多少、谁在占」；
    2026-12-23 用户令：模型运行时移出到 App 级顶部常驻区，见 §3.39；
    2026-12-24 用户令（§3.41）：对外接入移出 AI中枢卡片流 → 顶栏「对外接入」按钮 + 独立二级页，卡片流只剩这三张）。
- **池内卡**与**池外卡是两个组件**（信息密度与操作不同，避免状态切换时高度跳动）。
- 类型编码：**颜色 + 角标图标**（对话 / 生图 / 视频 / 服务）。⛔ 形状不用于类型——形状与大小编码互相干扰；形状只留给「部件」（lora / mmproj 做在宿主卡角上，不独立成块）。
- 池外卡带操作按钮（拉起 / 详情；后续接 `--ensure` 与切换）。

### 参数呈现（保持现状）

不区分「近期 / 长程」，沿用现有项与口径（运行时长、prefill/decode tok/s、请求数、输入/输出 tokens）。
2026-10-29 用户裁定：统计不做两档切换，也不为此新增采样缓冲。
**2026-12-18 修订**：速度读数 = 瞬时、计数 = 自本次加载累计（见 §3.35，取代 2026-11-28 的窗口主值口径）；
「不做两档切换」「不加采样缓冲」这两条仍成立——读数直接由引擎 `/metrics` 的已有记录现算，
不新开采样缓冲，也不加"近期/长程"的切换开关。

## 3.35 运行时读数口径：速度＝瞬时，计数＝累计（2026-12-18 用户令）

> 用户原话：「应该是预填和解码显示瞬时速度，请求、输入输出显示累计量。」
> （用户报：运行时行的输入/输出数字一直偏小，好像不是累计数字。）

**显示规则**（运行时指标行 / `--mgmt-list` 同一口径，由 `RuntimeMetric.displayPrefillTokS`
与 `displayDecodeTokS` 两个属性统一给出，⛔ 不要在各视图各拼一套回落链；
**2026-12-23 修订**：多路并发时 decode 取所有并发生成的速度之和，见 §3.37；管理器卡片改显示模型累计统计，见 §3.37）：

| 位置 | 显示 | 判据 |
|---|---|---|
| 运行中模型的指标行 | `运行 … · prefill 2,100 tok/s · decode 96.4 tok/s · 42 次请求 · 输入 184.3k / 输出 92.1k` | 速度＝瞬时；计数＝自本次加载累计；**不带口径标签**（2026-11-29 用户令） |
| prefill 瞬时 | 逐次记录里**最近一条过样本门槛的请求**的 `prompt_read ÷ prompt_ms`（`recentPrefillTokS`） | 跳过缓存续写（新读 < 128 token）；一条合格样本都没有 ⇒ `—` |
| decode 瞬时 | 最近窗口内**所有流合计**的生成速度 → `liveDecodeTokS`（Strata `live.tok_s` / oMLX `live.decode_tok_s` / Splash 计数差分，见 §3.37）；空闲（0）时回落到**最近一次**速度（`recentDecodeTokS`） | 多路并发时是所有并发生成的速度之和，不是某一路 |
| 请求数 / 输入 / 输出 | 引擎 `totals`：`requests` / `prompt_tokens` / `output_tokens`（自本次加载累计） | 2026-12-18 之前显示的是 5 分钟窗口内的小数字（用户报「偏小」） |
| 还没有任何请求 | `prefill — · decode —` | 不编 |
| tooltip / 展开区 / `--mgmt-list` | 瞬时口径说明 + prefill 来源 + 近 5 分钟均值 + 自本次加载累计速度 | 窗口值降级为参考 |

口径细节：

- **prefill 样本门槛**（2026-11-29 用户报「居然会出现 11 tok/s」后加，`PrefillSample`）：
  `prompt_ms` 是整个 prompt 阶段（准入、缓存恢复、首 token 调度都在里面），`prompt_read` 只数真正读进来的
  token——前缀缓存命中 99% 的请求只读几个 token，prompt 阶段却照样要走完，除出来的**不是速度**。
  所以只有新读 token ≥128 的请求参与 prefill；Splash 的日志口径
  （`(input − cached − deduplicated) ÷ TTFT`）走同一条门槛。
- **只有累计读数的引擎**（Splash 日志 / Prometheus 计数器）没有逐次记录：`recentPrefillTokS` /
  `recentDecodeTokS` 为 nil，主读数回落它们唯一的读数（`source` / `prefillLabel` 已如实写「自本次加载」）。
- **瞬时 decode 的定义与来源**（2026-12-07 卡 t_0e03a680 起）：最近 3 秒内实际生成的 token 数 ÷ 3.0。
  数据来自**引擎每轮计数**——包装层（`projects/01_本机模型栈/tools/omlx_metrics_wrap.py`）
  在 import 阶段运行时包裹 `omlx.patches.mlx_lm_mtp.batch_generator._bump_emit_stat`
  （一次调用 = 一个 token 发出；单请求 `_mtp_next` 与 batch `_emit_ragged_responses` 两条路径都覆盖），
  按 (时间戳, token 数) 记进程内 3 秒滑动窗口，`/metrics` 的 `live.decode_tok_s` 即窗口值。
  无生成时必须为 `0.0`；hook 装不上（属性缺失 / 版本变化）⇒ 降级恒 `0.0`，其余字段照常。
- **窗口值（近 5 分钟，无请求回落最近 3 次）不再上运行时行**：`windowPrefillTokS` /
  `windowDecodeTokS` / `windowRequests` / `windowTokensIn/Out` 只留在 tooltip / 展开区作参考
  （2026-11-28 的「窗口优先」主值口径由此条取代）。
- ⛔ 运行时行不显示「近 5 分钟」「映射多少 GB」（2026-11-29 用户令）：口径进 tooltip / 展开区，
  映射继续留在内存蓄水池与图例里。
- ⛔ 不做「近期 / 长程」两档切换、不为读数新增采样缓冲（2026-10-29 用户裁定仍成立）：
  瞬时值全部由引擎 `/metrics` 已有记录现算。

---

## 3.36 模型运行时行：服务类引擎显示模型名（2026-12-18 用户令）

> 用户报：「ComfyUI 当中的模型运行时只显示引擎名，不显示模型名。」

- **根因**：ComfyUI 是「一引擎多模型」的**服务配方**（`kind: service`），目录条目的 `title`
  是服务/引擎名（`ComfyUI（生图服务）`）；引擎探针其实已经从 `/queue` + `/history` 的 workflow
  节点里读到了模型名（`ModelRow.name` → `CatalogEntry.runtimeName`，是引擎自报的权重文件名），
  但运行时行只渲染 `entry.title` ⇒ 行首只剩「ComfyUI（生图服务）· ComfyUI」。
- **规则**：服务类配方（`recipe.kind == "service"`）的运行时行，行首用引擎自报的模型名
  （`runtimeRowTitle(entry:registry:)`）；普通模型条目照旧用条目标题。
- **名字映射**：引擎自报的是权重文件名 ⇒ 先映射成登记的对外策略名
  （`displayModelName`：策略 id / 别名归一化后是自报名的子串，取最长命中；有 `recipeID` 时只在该配方内找）。
  例：`acme_image_26b_bf16` 归一后含策略 id `Acme-Image-26B` ⇒ 显示策略 id；
  匹配不上就原样显示自报名，**不编名字**。
- **运行时行**同口径（`runtimeRowTitle` / `displayModelName`）：引擎自报的权重名不再原样露出权重文件名。
  （原首页「本机 AI 模型」列表已于 2026-12-23 移除，见 §3.39。）
- **刚启动、还没接过活**：ComfyUI 自己也不知道模型（`/queue` 与 `/history` 都空）⇒ 运行时行
  照旧显示条目标题（服务名），不编模型名；跑过一轮之后自动变成模型名。
- **模型管理器的服务卡片标题不变**（仍是 `ComfyUI（生图服务）`）——那是「这个服务」的身份，
  运行时行回答的是「现在跑的是哪个模型」。


## 3.37 并发聚合速度 + 模型卡片累计统计（2026-12-23 用户令）

> 用户原话：「优化一下 Ai 运行时的显示，当模型多并发时，统计所有并发生成的速度的和，而非某一路的速度。
> 同时，在模型管理的模型卡片上显示此模型的累计运行时间、累计访问次数、累计输入和输出量。」

### 运行时 decode 瞬时 = 所有并发生成的总速度

- 口径：运行时行 / `--mgmt-list` 的 `decode` 瞬时值在多路并发时必须等于**所有正在生成的请求的速度之和**，
  ⛔ 不是某一路（单流）的速度。回落链仍只有 `RuntimeMetric.displayDecodeTokS` 一处。
- 各引擎的聚合瞬时来源（都用引擎侧已有计数，不新增采样缓冲）：
  - **Strata** `/metrics` 的 `live.tok_s`（引擎 `_tok_s()` 定义即「并行请求时各自速度之和」，2 秒窗口）。
  - **oMLX 包装层** `/metrics` 的 `live.decode_tok_s`（逐 token 计数、全体合计，3 秒窗口）。
  - **Splash**：日志的 `Done · … tok/s` 是单路速度；聚合瞬时改用 `/metrics` 的
    `splash_decode_output_tokens_total` 两次采样差分 ÷ 墙钟（全体累计输出，天然包含所有并发流）。
    首次采样无基准 ⇒ 不出数；计数回绕 / 引擎重启 ⇒ 归零不出现负值；刚停下来时回落到最近一次非零聚合值（≤120 秒）。
- 拉 `/metrics` 时带引擎鉴权头（`engines.json` 的 `apiKeys`，与探针/转发同一套来源）。
- 空闲（无生成）时仍回落到最近一次 / 自本次加载的均值；重载 / 重启归零与其余计数一致。

### 运行时 prefill 瞬时 = 所有并发 prefill 的总速度（2026-12-27 用户令 · G348）

> 用户原话：「那么4bit版本我也希望显示多路之和。」

- 口径：运行时行 / `--mgmt-list` 的 `prefill` 瞬时值在多路并发时也取**全体并发合计**（与 decode 同义），
  ⛔ 不是某一路（→ 不再停在日志 `TTFT` 累计均值 / 单条记录 `prompt_read ÷ prompt_ms`）。
- 来源：
  - **Splash 直连（4bit 档）**：Prometheus `splash_prefill_input_tokens_total` ÷
    `splash_prefill_wall_milliseconds_total` 的两次采样增量（引擎实际 prefill 墙钟上的全体合计）；
    `SplashPrefillSampler` 给值 → `windowPrefillTokS`；空闲段（Δwall ≤ 0）不给新值，回落最近一次非零合计（≤120 秒），
    再没有才回落日志「自本次加载」累计。`prefillLabel` = 「Splash 全体合计（当前）/（刚才）」。
  - **oMLX 包装层（8bit 档）**：`/metrics` 的 `live.prefill_tok_s`（全体合计）→ `RuntimeMetric.livePrefillTokS`；
    `displayPrefillTokS` 回落链：`livePrefillTokS ?? recentPrefillTokS ?? windowPrefillTokS ?? prefillTokS`。

### 模型管理器卡片的累计统计（跨加载 / 跨重启）

- 文本模型卡片（非紧凑态）副标题第二行显示该模型的累计统计：
  `累计运行 3时12分 · 访问 42 次 · 输入 2.1M/输出 640k`（示例为占位数据；没有的项不显示，不编）。
  - 累计运行时间：模型驻留内存的时间累加（按引擎 uptime 增量）。
  - 累计访问次数：请求数累加（同时作为「模型：调用次数」排序的热度）。
  - 累计输入 / 输出量：引擎 `prompt_tokens` / `output_tokens` 累加。
- 副标题拆两个 label：策略摘要单独一行（1 行截断），统计 / 目录行最多 2 行换行（末行才省略）——
  窄卡片（一引擎多卡，约 236–269 pt）也能看全四项；紧凑态仍隐藏两行副标题。
- 累计值存本机 UserDefaults 键 `dk.lifetimeStats`（JSON），并把上次读到的引擎基准一并存盘 ——
  模型重载 / 引擎重启（计数归零）与应用重启都不会重复计数或丢账。
  旧版 `dk.usageCounts`（此前只用于排序的跨重启调用次数）首次迁移为累计访问次数（只建基准，不重复加）。
- 运行时行仍按 §3.35（本次加载的瞬时速度 + 本次加载累计计数）；管理器卡片回答的是「这个模型一共用了多少」。
  媒体模型卡片仍按 §3.4 的轮次口径，不显示 token 项；紧凑态仍按原规则隐藏副标题。
- `--mgmt-list` 文本面附累计统计（只读，不写账）；`--shot-manager --demo-models` 注入演示累计值用于看图验收。

## 3.38 运行时行的当前并发数（2026-12-23 用户令）

> 用户原话：「我觉得还有必要在运行时里显示当前并发数。如果没有并发，只有一个会话则不显示。」

- 定义：当前在途请求数（引擎已受理、正在 prefill / decode 的请求数）。**只有 > 1 才显示**：
  `并发 3 路`（`RuntimeMetric.concurrencyText` 统一给出；≤ 1 / 读不到 ⇒ nil，⛔ 不显示「并发 1 路」「并发 0」）。
- 位置：运行时行 `decode … tok/s` 之后；`--mgmt-list` 同一位置；tooltip / 展开区写口径说明。
  管理器卡片不显示并发数（卡片回答累计，见 §3.37）；并发数只挂在顶部常驻运行时行的指标行（>1 路才显示）。
- 来源（引擎自报在途数，不新增客户端计数）：
  - Strata `/metrics` 的 `live.running`（`len(live_reqs)`：已受理请求数，prefill+decode；无此字段不显示）。
  - Splash `/status` 的 `active_requests` 条数（带 `engines.json` apiKeys 鉴权头；401 / 读不到 → nil，不显示）。
  - oMLX 包装层 / 通用 Prometheus 没有该字段 ⇒ 不显示（不编数）。
- 演示数据注入 `liveConcurrency: 3` 用于看图验收（`--shot-manager --demo-models`）。

## 3.39 顶部常驻模型运行时与页面改名（2026-12-23 用户裁定）

> 用户原话：「既然模型运行时现在在docko和AI管理两个页面都显示，不如将其放在整个APP的最顶端，
> 作为一个不切换页面的区域存在，而现在的首页改成资源管理器；AI管理直接改名叫【AI中枢】。两个页面的其他部分不变。」

- 顶栏页签：`资源管理器`（原首页）/ `AI中枢`（原 AI 管理）；菜单项同步为「打开 AI中枢」。
- **顶部常驻区**：模型运行时挂在顶栏页签下方、页面滚动区上方，**不随页签切换**（App 级）；运行时行照旧可展开 / 卸载。
  - **展开/收起箭头在运行时卡下方居中**（G293 · §3.40）：详细态 ▴ / 仪表盘态 ▾，两态常显；页面滚动区从箭头下方开始。
  - **标题居中、无副标题（G303 · 2026-12-23 用户令②③）**：「模型运行时」标题整卡宽度水平居中；
    原副标题「内存里正在跑的模型」已从规格中划掉（2026-12-23 删除，不再渲染）。
  - 规格：每个在内存里的模型一行（见 §3.2 下方引用块）；并发数 >1 时在 decode 后显示「并发 N 路」（§3.38）。
  - 布局约束：`runtimeCard.top = header.bottom + 12`；`pages.top = dashArrowButton.bottom + 4`（G293：箭头在运行时卡下方居中，见 §3.40）；
    左右与页面同宽（`pageInset = 20`）。运行时卡高度随在跑模型数 / 展开态变化，页面滚动区从它下面开始。
- **去重（同次裁定）**：
  - 资源管理器：删「本机 AI 模型」卡（运行时列表的只读缩略）→ 保留 系统总览 / 内存去向 / 进程排行。
  - AI中枢：删原「模型运行时」卡 → 保留 内存蓄水池 / 模型管理器 / 工作组（2026-12-24 用户令：对外接入已移出卡片流，见 §3.41；页序：蓄水池 → 管理器 → 工作组）。
- 代码：`build()` 把 `runtimeCard` 直接挂 `root`；`buildHome` 去掉 modelCard（`ModelLineView` / `homeModelRows` / `homeModelFoot` 删除）；
  `buildManager` 不再 `addCard(runtimeCard)`；`updateHome` 去掉本机 AI 模型更新段。

## 3.40 紧凑仪表盘模式（2026-12-23 用户令 · G293 重做）

> 用户原话（2026-12-23，五条全部落地）：
> ①「下方区域的展开和收起不应该是通过顶部的按钮来交互的，应该通过运行时下方的一个按钮来实现，比如向上和向下的箭头按钮。」
> ②「当下的仪表盘下方还空着很大一片区域是什么意思，不应该留空，底边应该随着仪表盘的实际需要而变化高度。」
> ③「资源管理器的仪表盘应该做成更加简洁的、类似汽车和飞机仪表那样的圆形和竖条余量表。」
> ④「AI中枢的仪表盘应该把竖着的蓄水池换成从左至右的横向条带。」
> ⑤「仪表盘模式下尽量使用缩写名称和图标来表示信息而不是使用大量的文字。」

- **入口（用户令①）**：顶栏页签右侧不再有按钮；切换按钮是 `dashArrowButton`——挂在 `root` 上、
  `runtimeCard` 正下方居中（top = runtimeCard.bottom + 4，centerX = root.centerX，34×20，`.rounded` / `.small`）。
  两态常显：详细态标题 `▴`（tooltip「收起下方区域为仪表盘」），仪表盘态 `▾`（tooltip「展开详细卡片」）；
  accessibilityLabel 同义。点击走 `toggleDash(_:)`（写 `dk.compactDash` + `applyDashVisibility()`）。
  页面滚动区起点改为 `dashArrowButton.bottom + 4`（原 `runtimeCard.bottom − 6`）。
- **窗口自适应高度（用户令②）**：仪表盘态下窗口内容高度 = 页顶偏移（root 顶 → 仪表盘页顶）
  + 当前仪表盘页拟合高（`PageView.fittedDocHeight()` = doc 拟合高 − pageInset + 8 pt 底边距，底部空白 ≤12 pt）。
  只动底边：改 frame 保持 maxY（标题栏）不变。触发点：进入/退出仪表盘、页签切换、`refresh()` 里拟合差 >1.5 pt
  （运行时行增删/展开会改变上方区域高度）；`window == nil` 或离屏显式 `--shot-height` 时跳过。
  仪表盘态 `minSize` 高度临时降为 300（宽仍 420），退出恢复 520；详细态进入前存 `detailContentHeight`、退出时恢复。
  离屏截图：仪表盘态未显式给 `--shot-height` ⇒ `selfCheckRenderPNG` 按拟合高度渲染（`--shot-height` 显式给了就尊重它）。
- **资源管理器 · 仪表盘（用户令③⑤；G303 响应式改版）**：一行主仪表**整行铺满**——三个 `DashDialView`（270° 圆表盘，底部开口，
  半径 34 / 线宽 7：轨道弧 `DS.trackBG` + 值弧按 `levelColor(pct)` + 5 档刻度短线 +
  指针（只画外段：半径 58% → 半径−4 pt，中心读数区留空、无中心 hub）+ 末端 knob；
  顶部缩写 C/G/M，圆心等宽大读数 `NN%`；无读数 ⇒ `—`、无指针/值弧）+ `DashFuelGaugeView` 竖条余量表
  （自底向上填充 = 可用/总；≥30% 绿 / 15–30% 琥珀 / <15% 红；顶部缩写「余」+ 底部 `%.1fG` + tooltip「可用 X / 总 Y GB」）。
  - **响应式三档（G303 · 2026-12-23 用户令①）**：仪表行 `dkHStack([cellC, cellG, cellM, dashFuelGauge], spacing: 20)`
    + `distribution = .equalSpacing`（整行铺满，宽窗左侧无空白）；每 cell = 圆盘 + 右侧名称 label。
    断点按**卡片内容宽**（= 窗口内容宽 − 2×pageInset − 2×cardInset）：
    `<560` 窄档——名称隐藏（行距收为 4），仅三圆盘 + 余量表平均分；
    `560..<780` 中档——每盘右侧 2 行名称（`CPU\n占用` / `GPU\n占用` / `内存\n占用`，行距 20）；
    `≥780` 宽档——单行名称（`CPU 占用` 等）。
    切换实现 `updateDashResponsive()`：缓存档位、档位变了才改 `isHidden`/`stringValue`/`spacing`，不重建卡；
    触发点 = `buildDashboards()` 末尾、`refresh()` 末尾（compact 时）、`applyDashVisibility()`、
    `windowDidResize(_:)`、离屏截图按 captureW（`selfCheckRenderPNG` 末尾，contentView 已摘离窗口读不到窗口宽）。
  - 第二行单行进程摘要 `C ▸ 名称 值 · G ▸ 名称 值 · M ▸ 名称 值`（名称 ≤10 字符尾截断；
    值单位缩写——内存 `%.1fG`、占用 `%.1f%%`；全文进 tooltip）。
  - 旧三格 StatTile、内存去向堆叠条与图例、进程三列卡片流全部移除。数据与详细页同源（`updateHome` / `updateProcesses`）。
- **AI中枢 · 仪表盘（用户令④⑤）**：Row1 缩写读数 `池 N · 驻 XG`（左）/ `余 XG · 溢 XG`（右，溢 >0 时红）；
  Row2 `DashPoolBandView` 横向池条带（圆角轨道，左→右分段 ＝ 展开态竖版蓄水池「自下而上」的镜像：预留〔近黑蓝〕→ 压缩〔紫〕→
  系统内核〔砖红〕→ 应用与其他〔蓝灰〕→ 模型〔类型色〕→ 映射〔可回收·浅蓝〕→ 池内空闲〔灰 `PoolColors.free`〕→ 溢出〔红〕
  （G352 拆三分；G353 · 2026-12-27 用户令 改为此顺序）；分母 = max(总, 实占)，溢出时条被占满并含红段；
  细刻度 25/50/75%）；Row3 `▶ 在跑 · 共 权重总数 · 起 可拉起数` + `组 N`（工作组数，tooltip 给个数）。
  旧三格 StatTile、竖向 WaterBar、两行长读数（「池内 N 个 · 驻留… · 池外未载…」）全部移除；
  详细页竖版蓄水池（`poolCard`）不动。数据在 `updatePoolBar()` 与详细页同一组 slots/budget 计算。
- **缩写表（用户令⑤）**：`C / G / M`（CPU/GPU/内存）、`余`、`池 / 驻 / 余 / 溢`、`▶`（在跑）、`组`；
  单位 `%` 或 `G`（=GB）；进程名 ≤10 字符截断。长说明全部进 tooltip。读不到 / 空照常 `—` / `0`，不编数。
- 实现：`src/DashGaugeViews.swift`（三个自绘视图）；`buildDashboards()` 搭两张仪表盘卡；
  `applyDashVisibility()` 设箭头标题/tooltip/minSize；`fittedDashboardHeight()` / `fitWindowToDashboard()` /
  `restoreDetailHeight()` 管窗口高度；`PageView.fittedDocHeight()` 供量高。`--shot-panel` / `--shot-manager`
  直接读 `dk.compactDash` 偏好，可用于两态验收。
- 验收：详细态 + `defaults write io.github.autugit.dockolate dk.compactDash -bool YES` 仪表态各截两页
  （默认宽 900 与最小宽 430），验收后 `defaults delete io.github.autugit.dockolate dk.compactDash` 恢复默认（详细）。

## 3.41 对外接入（P1 服务商口 · G286 后端 / G287 GUI / G333 二级页与明文常显）

> 用户裁定（2026-12-23）：对外接入走**标准化 OpenAI 兼容 Base URL + API Key**，不自创 SDK；
> 设计真源 `30_scratch/G285_P1_provider_design_v1.md`（§2 配置与生效 / §3 Key 规格 / §4 权限矩阵 / §5 GUI / §6 CLI）。
>
> **用户裁定（2026-12-24，G333 原话）**：「优化 Dockolate Hub 的 API Key 系统。这个 Key 可以明文存储并且持续显示在 Hub 界面，
> 因为本来就是内部使用的，方便为主，不需要只显示一次的设计。然后，整个本地服务供应的模块不要放在界面最下方，
> 应该通过界面靠上方位置的一个按钮进入一个二级页面来呈现。我已经创建了一个 Key，现在因为看不到 Key 的信息，无法使用。修复之。」
> ⇒ ① Key 改为**明文 + hash 并存**（0600），GUI/CLI 常显完整明文、删一次性展示窗；
> ② 对外接入移出 AI中枢卡片流 ⇒ 顶栏「对外接入」按钮 + 独立二级页（页头「‹ AI中枢」+「本地服务供应」）。
>
> **用户裁定（2026-12-24，G335 原话）**：「补进去吧。有必要让这些信息从一个界面就都能获取到。」
> ⇒ 对外接入二级页**一屏取齐** DSH / 任意 OpenAI 兼容客户端所需配置信息：`Base URL` 标签 + URL 行、
> `API 协议` = `openai-completions`、Key 区、`模型目录`（显示名 / ID / 上下文与最大输出双读数 / 复制 ID）；
> `/v1/models` 顶层补 `name` / `display_name`（DSH `llm-pi-ai` 的 discovery 读这两个键作为模型显示名）。

- **页序 / IA（2026-12-24 起）**：AI中枢卡片流 = 内存蓄水池 → 模型管理器 → 工作组（3 条）；
  对外接入在**二级页** `accessPage`（默认 hidden，与 homePage/managerPage 同区域锚定）；
  `buildManager()` 不再把 `accessCard` 加进 `managerPage`。
- **顶部入口**：`headerRowView = [title, headerStatus, spacer, accessEntryButton, segment]`（spacing 8）——
  `accessEntryButton`「对外接入」`.rounded/.small`，tooltip「本地服务供应：Base URL · API Key」，位于页签左侧；
  最小宽 420 时压缩 `headerStatus`（CR 1），标题/入口/页签 CR required，不改页签宽度（各 104）、不隐藏入口。
  点击 `accessEntryTapped`：若 `compactDash` ⇒ 先退回详细态（`compactDash=false` 写回 `dk.compactDash`，`restoreDetailHeight()`，
  内容高不足 620 拉到 620）→ 确保页签选中「AI中枢」→ `accessOpen=true` → `applyDashVisibility()` + `updateAccessCard()`；
  已在二级页再点 = 返回。
- **二级页**：`accessHeaderRow`（返回按钮「‹ AI中枢」+ 标题「本地服务供应」`DS.text(15, .semibold)`）+
  `accessCard`（标题「对外接入」/副标题/内容照旧）→ `accessPage.addCard(accessHeaderRow)` + `.addCard(accessCard)`。
  返回按钮 `accessBackTapped` ⇒ `accessOpen=false` 回 AI中枢详细页（保持现有卡片/滚动）；页签切换
  （`segmentChanged`/`switchPage`/`show(page:)`）自动关闭 `accessOpen`；`toggleDash` 也先关闭。
  `applyDashVisibility()`：`accessOpen` ⇒ 只显 `accessPage`（其余 homePage/managerPage/homeDashPage/managerDashPage 全隐，
  minSize 高 520）；否则原逻辑 + `accessPage.isHidden=true`（仪表盘 300 不变）。
- **host 配置 vs 生效**：registry `provider.host` 是**配置值**；`provider.json` 的 `provider.bound_host/bound_port`
  是**生效值**（中枢启动时真绑定的，<60 s 新鲜才作数）。两者不一致 ⇒ 界面明说「配置为 X，当前仍绑 Y —— 重启中枢后生效」，
  ⛔ 不自动重启 hub。状态行三态：已生效 / 配置未重启 / 中枢状态未知（provider.json 缺失或过期）。
- **回环免鉴权默认开**：`provider.auth.loopback_no_auth` 默认 true —— 现有本机客户端（无 key 直连 127.0.0.1）零改动兼容。
  工头三条裁定：① 回环带 `dk_` 头时严格认证（无效/已吊销 ⇒ 401）；② 模型白名单对**所有** key 生效（含 admin）；
  ③ `allowSwap` 只约束推理路由（目标模型未就绪 ⇒ 409 `model_not_loaded`，不触发拉起/切换副作用）。
- **Key 规格（G333 改）**：`dk_` + 32 字符 base64url（35 字符）；`KeyStore.version = 2`，
  `KeyEntry.plaintext`（v2 起落盘；旧文件无此键 ⇒ nil）。`create` 存 `plaintext = token`、`prefix = 前 10 字符`、
  `hash = sha256(token)`；`authenticate` 仍只比 hash（安全路径不变）；文件 0600、原子写、备份留 10 份；
  mtime 缓存 ⇒ 吊销/新建即时生效不用重启中枢；lastUsedAt 5 分钟节流落盘。
  权限矩阵与错误体见设计文档 §4.3/§4.4（inference = 对话/语音/生图/模型目录；admin 另含 `/v1/hub/status`·`/v1/hub/ensure`）。
- **旧 Key 迁移 / 重签（`load()` 自动）**：`revokedAt == nil && plaintext == nil && lastUsedAt == nil`（旧版、从未用过）
  ⇒ 自动换新 token 补 `plaintext/prefix/hash`，保留 `id/name/scope/models/allowSwap/createdAt`（`lastUsedAt` 仍 nil），
  `version=2` 写盘；只在确有变更时写（`writeCount` 不空涨），写完回填缓存、不成环。
  旧版已用过（`lastUsedAt != nil`）且无明文 ⇒ **不静默换钥**（会打断正在用它的客户端），保留 nil，
  由 `ProviderKeys.reissuePlaintext(id:)`（发同 id 新 token、清 `lastUsedAt`）显式重签；已吊销条目不动。
- **GUI「对外接入」卡**（`MainWindow.swift` buildAccessCard / updateAccessCard）：
  - 服务区：绑定方式下拉（仅本机 127.0.0.1 / 局域网 0.0.0.0，写回走 AdminAPI `provider.set`，失败弹原文 alert）；
    `Base URL` 标签（`DS.text(11)` / `DS.inkSecondary`，照「绑定方式」标签）+ Base URL 逐行（回环恒显 + 每个内网 IPv4 一行，
    绑回环时灰显 alpha 0.45 + tooltip「绑定局域网后生效」）+ 行尾复制按钮；
    状态行（上三态）+「重启中枢服务」按钮——常显但仅「配置与生效不一致」时启用，再过在途闸门
    （实时 `/v1/hub/status` 求和 `models[].inflight`，>0 禁用 + tooltip；hub 不可达 ⇒ 可点救活；401 ⇒ 禁用说明需 loopback_no_auth）。
    执行 = `launchctl kickstart -k gui/<uid>/ai.local.dockolate-provider`（用户域，⛔ 不用 sudo），3 s 后重读 provider.json。
  - `API 协议` 行（G335）：标签 `API 协议`（`DS.text(11)`/`DS.inkSecondary`）+ 值 `openai-completions`
    （`DS.monospace(11)`、可选中）+ 复制按钮（写剪贴板并在 `accessKeyNote` 提示「已复制协议「openai-completions」。」）；
    tooltip 说明为 OpenAI Chat Completions 协议，界面不写长句解释。
  - 提示行（G335 改短，字段标签式一句）：`客户端：协议 openai-completions · Base URL 带 /v1 · 模型「获取可用模型」或按下表手填`
    （⛔ 不保留旧「选自定义服务商…」长句，不新增流程解释灰字）。
  - `模型目录` section（G335，核心）：标题 `模型目录`（`DS.section`/`DS.inkTertiary`），放在 Key 区之后、整页只此一处；
    数据真源 = `ProviderCatalog.selectable`（与 `GET /v1/models` 默认 `scope=selectable` 同集合、同顺序），
    每项显示名用同一个 `ProviderModel.displayLabel`；每模型一块（垂直排列、块间留白 10、不用分隔线）三行——
    行1 显示名（`DS.text(12)`，可折行）+ 右侧 `复制 ID`（圆角 small，tooltip「复制模型 ID」）；
    行2 `ID` 标签 + 等宽 id（`DS.monospace(11)`，`isSelectable`，窄宽折行，⛔ 不缩成省略号/不裁切）；
    行3 双读数 `上下文 … · 最大输出 …`（纯函数 `capacityReading(context:maxTokens:)` + `tokenCountLabel`：
    能被 1 Mi 整除 → `nM（原始整数）`、能被 1024 整除 → `nK（原始整数）`、否则只给原始整数、nil → `—`）；
    `复制 ID` 按钮 identifier = `modelcopy:<id>`、独立 action（⛔ 不与 Key 行复制/吊销混用），写剪贴板后在
    `accessModelNote` 显示「已复制模型 ID「<id>」」（仅动作后显示）；空态「还没有对外模型（registry 中没有 exposed 的 main 模型）」；
    模型目录**不显示**运行状态/驻留（registry 的 `resident` 会误导）。
  - Key 区（G333）：只显未吊销 Key，每条三行——
    行1 名字 · 权限（仅推理/管理员）+ 右侧「复制」「吊销」（复制把 `plaintext` 写剪贴板并在 `accessKeyNote` 写
    「已复制「name」的 Key。」；无明文时复制禁用 + tooltip；吊销二次确认 alert）；
    行2 `Key  <plaintext>` 真等宽（`DS.monospace(11)`）35 字符不截断、`isSelectable = true`；
    无明文（旧版已用）⇒ 「明文未保存（旧版仅存哈希）」+「重签明文」按钮（二次确认 → `reissuePlaintext(id:)`，
    刷新并提示「已重签，旧 Key 失效」）；
    行3 模型范围 · 允许切换 · 最近使用相对时间。
    空态文案「还没有 Key。新建一个，局域网设备就能直接连上本机的模型。」；header 右侧「＋ 新建 Key」。
    新建 sheet（`AccessKeySheet.swift`，照 PolicyEditSheet 模式 460 宽）：名字必填 / 权限下拉（仅推理默认）/
    模型范围（全部默认勾；自定义复选列表读 `/v1/models` data[].id，读不到提示行 + 存 `["*"]`；自定义至少 1 个）/
    允许切换默认关。创建后**不再弹一次性展示窗**（删 `showTokenOnce`/`copyTokenTapped` 与红字警告）：
    明文已落存储并常显在卡片列表，`accessKeyNote` 写「已创建，Key 已显示在下方列表中。」并刷新。
  - 刷新：`refresh()` 每轮调 `updateAccessCard()`；Base URL 行、Key 行与模型目录行按指纹增量重建
    （Key 指纹含 lastUsedAt/revokedAt/**plaintext**；`accessModelsFingerprint` 含 demo/real 标志 + id/displayLabel/contextWindow/maxTokens）；
    registry/provider.json 读取为轻量同步小文件 IO，失败不崩、状态行落「中枢状态未知」。
  - 演示注入（`--demo-models`）：2 条假 Key（1 仅推理白名单 1 模型 + 1 管理员），假 `dk_DEMO_…` 明文
    （明确 DEMO、⛔ 不是真实 token，⛔ 不写真实 provider-keys.json）；模型目录注入 4 条假 `demoCatalog`
    （`acme-*` 假 id、假显示名、假容量，⛔ 真实模型名/真实容量不出现；真实 App 仍读 `ProviderCatalog.load()`）；
    重启按钮在演示态禁用（tooltip「中枢状态未知（演示模式）」）。
- **验收面**：`--shot-manager=<png> --demo-models`（顶栏见「对外接入」按钮；`pageOrder=` 3 条：内存蓄水池 → 模型管理器 → 工作组）；
  `--shot-access-page=<png> --demo-models`（二级页整页：页头「‹ AI中枢」返回按钮 + 「本地服务供应」标题 + 完整对外接入卡 +
  完整假明文 Key 行 + 4 条假模型目录；可配 `--shot-width=` / `--shot-height=`；验收 900 宽 + **420 宽**都完整可读、无重叠/裁切/省略号）；
  `--shot-access=<path> --demo-models --shot-width=680`（卡单独离屏渲染，`selfCheckDetachAccess()` 从 `accessPage` 摘卡）；
  真打 LAN 验收见卡 P1-C。
- **CLI**：`Dockolate --keys list [--json] | create | reissue <id> | revoke | rename`（与 GUI 共用 ProviderKeys 模块，设计文档 §6）。
  `list` 增「key」列与 JSON `plaintext`（未吊销直接显示明文；已吊销显示 `—`/空串）；`reissue` 打印新明文并提示旧 Key 失效。

## 3.42 组合引擎的运行时状态口径：整棵进程树 + 子引擎端口归并（2026-12-25 用户报 G337）

> 用户原话：「运行时里似乎 8bit 的 35B 运行中仍然显示为挂载待机。」

- **进程树用全量 pid→ppid 建**（不是只看过滤后的引擎进程表）：组合引擎常见「外层监听服务 → 包装脚本 → 内层推理进程」，
  中间夹着的包装脚本 / sleep / 解释器壳不在引擎进程表里，只看该表会在中间层断链。
- **活动看整棵树**：外层 holder 的全部后代里任一进程有 CPU / GPU 增量（仍用 12s 窗口、≥0.03s 口径，不放宽阈值），
  外层这一行就是「正在运行」；后代即使不在过滤后的引擎进程表里也要采它的 CPU / GPU。首拍只建基准，不把首拍当活动。
- **子引擎内层端口不另起行**：先按完整进程树确定端口归属（不依赖端口号升序先扫到外层）——
  端口 holder 的祖先里还有另一个端口 holder ⇒ 该端口是内层子引擎端口，已随外层整棵树认领，不单独探测、
  不产出第二行 / 「待确认」行；后代进程的内存与活动只并入外层那一行一次。没有祖先 holder 的直达引擎端口（独立引擎）照常探测。
- **内存与祖先判定同走完整树**：整棵树 footprint 与「祖先已被认领」判定都用完整 pid 树，中间夹壳不断链。
- **不改**：`/v1/hub/status`、`/v1/models`、registry、engines 与界面布局；判定窗口与阈值保持原值。
- 自检：`EngineTree` 纯逻辑（完整树遍历、树内活动、子端口归并、活动阈值）在 `--self-test-manager` 用合成表断言。

## 3.4 媒体指标：生图 / 视频显示什么（2026-11-01 用户令）

> 用户原话：「图片和视频不应该显示预填充和解码参数，而是轮次和每轮时间、当前图片/片段的耗时。」

**判据**：配方声明了 `media`（`comfyui` / `mlxserve`）⇒ 这一行按媒体口径显示，
**不再出现 prefill · decode**（那是文本生成的两个阶段，媒体模型根本没有）。
媒体 = 一轮出**一张**图或**一段**片子；轮次按产物边界数，不按 HTTP 请求数
（ComfyUI 一个 prompt 可能出多张，H3 的 chain 一请求串多窗）。

| 位置 | 显示什么 | 文案样板 |
|---|---|---|
| 运行时行（第二行） | 运行时长 · 已出 N 张/段 · 平均 X 秒/张 · 当前第 N 张 Y 秒（视频带 `（12/20 步）`） | `运行 43 分 50 秒 · 已出 6 张 · 平均 44.4 秒/张 · 当前第 7 张 12 秒` |
| 管理器卡片（第二行） | 已跑 · N 张 · X 秒/张（观测 M 轮） · 当前 Y 秒 | `已跑 9 分 31 秒 · 2 张 · 26.3 秒/张 · 空闲` |
| 展开区（三行） | ① 当前这轮的轮次 / 已用 / 步 / 队列　② 最近一轮 · 最快最慢 · 上一条规格　③ 数据来源与口径 | `最近一轮 78.4 秒　｜　最快 74.9 / 最慢 81.2 秒　｜　上一条 124 帧 · 576×384` |

**数据来源（都不编）**：

- ComfyUI：`/queue`（正在跑哪个 prompt）+ `/history`（每条 prompt 的 `execution_start` /
  `execution_success` 毫秒时间戳）⇒ 轮次与每轮耗时是引擎真值；正在跑的那轮没有时间戳，
  按「首次在队列里看到它」起算，误差 ≤ 一个轮询周期。
- mlx-serve（H3）：引擎日志里的三条边界 —— `[minimax-h3] WxH N frames …, M steps`（开轮）、
  `step k/M`（进度）、`[video] -> Nf WxH`（出片）。日志没有时间戳 ⇒ 耗时按观测钟差算。
- 观测不到起点的那一轮（窗口打开时它已在跑 / 已跑完的历史轮次）：**计轮次、不计耗时**，
  界面写「耗时未观测（界面启动晚于这些轮次）」，平均后面标「（观测 N 轮）」。

**为什么不做**：不为了「每张图都有数」去拿引擎的阶段毫秒相加（实测会高估 ~10%，
重复计入 step 与 sampling），也不用 mlx-serve 的 Prometheus 计数器（那是 LLM 口径，
媒体请求根本不写进去）。拿不到就写「—」，见 §1 硬约束 1。

## 4. 组件词汇

| 组件 | 文件 | 职责 |
|---|---|---|
| `DS` | CardKit.swift | token 表（颜色 / 字阶 / 间距） |
| `CardView` | CardKit.swift | 圆角卡片：标题 + 副标题 + 右上扩展位 + 垂直内容栈 |
| `Pill` | CardKit.swift | 状态徽标（底色 = 语义色 16% 透明，文字 = 压深一档） |
| `WaterBar` / `StackedBar` | CardKit.swift | 单段水位 / 多段堆叠（内存去向） |
| `StatTile` | CardKit.swift | 资源管理器大数字格 |
| `PageView` | CardKit.swift | 滚动页面 + 卡片栈 |
| `ProcLineView` | MainWindow.swift | 资源管理器进程只读行 |
| `RuntimeRowView` | MainWindow.swift | 运行时行（可展开细节） |
| `MediaMetricsStore` / `mediaSummaryLine` / `mediaDetailLines` | MediaMetrics.swift | 生图 / 视频的轮次 · 每轮耗时 · 当前这轮（界面与 CLI 共用一套文案） |
| `CatalogRowView` | MainWindow.swift | 管理器行（按钮 + 失败原因行） |
| `WorkgroupRowView` | MainWindow.swift | 工作组行 |
| `WorkgroupSheet` | MainWindow.swift | 新建工作组表单（名称 + 勾选成员） |

---

## 5. 状态矩阵（每个可交互元素都要有）

| 元素 | 默认 | 悬停 | 禁用 | 进行中 | 失败 |
|---|---|---|---|---|---|
| 「拉起」按钮 | 可点 | 系统高亮 | 无配方 / 已在跑 / 部件 | 行内「拉起中 12 秒…」 | 行内红字「✗ 启动命令退出码 1」+ 日志尾巴 |
| 「卸载」按钮 | 可点（运行中） | 系统高亮 | 未运行 / 无 pid | 行内「停止中…」 | 行内红字 + 原因 |
| 状态徽标 | 三色 + 运行态 | tooltip 给依据 | — | 「加载中」琥珀 | 「出现故障」红 |
| 空态 | 运行时：一句「用下面的管理器拉起一个」；管理器：说明扫描目录；工作组：说明怎么用 | — | — | — | — |

---

## 6. 验收

本机没有屏幕录制权限（`screencapture` 报 `could not create image from display`），
验收一律走**进程内离屏渲染**，像素来自真实视图树：

```bash
BIN=./build/Dockolate.app/Contents/MacOS/Dockolate
$BIN --shot-panel=/tmp/home.png            # 资源管理器（真实数据）
$BIN --shot-manager=/tmp/manager.png       # AI中枢（真实数据）
$BIN --shot-manager=/tmp/demo.png --demo-models   # 注入全状态：运行 / 加载 / 待机 / 故障 + 三色
$BIN --shot-access-page=/tmp/access.png --demo-models   # 对外接入二级页（G333；假 Key 明文）
$BIN --self-test-manager                   # 分类 / 估算 / 三色 / 配方 / 指标解析（断言见运行输出）
$BIN --media=12345 [--watch=30]            # 媒体指标第二验收面：轮次 / 每轮耗时 / 当前这轮（每秒一跳）
$BIN --shot-manager=/tmp/x.png --shot-height=2600   # 内容比屏幕长时，直接给窗口高度
bash tests/verify_all.sh                   # 引擎探测 + 身份 + 签名表 + 管理器
```

看图时逐条过：三层色是否可分辨、按钮是否被挤压、长名称是否只有省略号而没有硬截断、
数字与说明是否同行对齐、卡片间距是否一致。**数值读数不可信**（视觉模型会把 84 读成 137），
要核对数字就读 `--dump --verbose` 的直接输出。

## 3.5 Hub 作为集成供应商（2026-11-18 用户令）

hub 不只是观测面，它**就是**客户端眼里那一个本地模型供应商：

- 对外只一个 provider：目录 / 别名 / 上下文 / 思考档 / 模态 / 互斥关系全从 registry 派生，没有第二份别名表。
- **两条车道**：`main`（互斥，进客户端选单，选中即切换）／`aux`（不互斥，不进选单，按 id 请求就地拉起）。
- 标准面：`/v1/models` · `/v1/chat/completions` · `/v1/audio/transcriptions` ·
  `/v1/images/generations` · `/v1/video/generations` · `/v1/hub/status` · `/healthz`。
  引擎方言在 registry 的 `api.kind` 里声明（`chat` / `whisper` / `passthrough` / `script`）——
  **加一个新服务是改 registry，不是改代码**。
- 命令行：`--cli models|status|chat|asr|image|video|ensure|release`，给 shell 里的 agent 一个手柄。
- 行为真源 `docs/中枢供应商_设计v1.md`，接口清单 `docs/API.md`。

## 相关方案（跨仓）

- 本地模型中枢方案 v1（控制面/注册表/租约，本仓作为观测权威与控制台）：
  `projects/01_本机模型栈/docs/本地模型中枢_方案v1.md`

## 3.41 运行时行窄窗两行排版 + 蓄水池配色（2026-12-27 用户令）

> 用户原话：「运行时在窗口缩短时无法正常显示模型名了。我认为可以在窗口缩窄时改为两行排版，让模型名单独占据一行，
> 正在运行等信息放到模型名的下面去。此外我认为蓄水池的配色也需要调整，剩余空间用灰色辨识比较好，绿色太扎眼了。
> 可以用不同颜色表示不同的模型类型。」

- **运行时行（`RuntimeRowView`）自适应两行**：行宽 < `RuntimeRowView.narrowBreak`（580 pt）时——
  - 第 1 行：`▸` ＋ 模型名（`nameLabel` 压缩阻力提到 `.required`，完整显示，只此一项）；
  - 第 2 行：引擎名（去掉前置「· 」）＋ 状态徽章（正在运行…）＋ 弹性空白 ＋ 内存占用 ＋ 卸载按钮；
  - 宽窗（≥580）回到原单行 `▸ 模型名 · 引擎 … 状态 内存 卸载`；指标行照旧在其下（最多 2 行）。

  - 窄窗第一行仍放不下（如 420 pt）时，模型名折成 **≤2 行**完整显示（`preferredMaxLayoutWidth` 由 `layout()` 按行宽算），⛔ 不截成「…」；宽窗恢复单行尾截。
- **蓄水池 / 池条带配色**（唯一口径 `PoolColors`，`MemoryReservoirView.swift`）：
  - 剩余（空闲）＝灰 `PoolColors.free`（0.80 白度）＋ `freeStroke` 描边；池内「空闲」块文字改深色 `freeInk`
    （灰底白字读不出）。**取代 2026-11-03「空闲绿」**。
  - 模型块＝**模型类型色** `PoolColors.model(category)`（沿用类型视觉 `ModelVisuals.color(category)`，压暗 22% 保白字可读）：
    对话蓝 / 生图紫 / 视频橙 / 语音青 / 嵌入靛 / 部件·服务·其它灰；loading 仍琥珀、failed 仍红（警告优先）。
  - 两处同源：`MemoryReservoirView`（竖版蓄水池）与 `DashPoolBandView`（仪表盘横向池条带，空闲段同改灰）。

## 3.43 仪表盘池条带：已用内存三分（系统内核 / 应用与其他 / 压缩）（2026-12-27 用户令 · G352）

> 用户报：「AI中枢仪表盘收起状态时，怎么不再显示系统内存和程序占用的部分了。」

- 根因：G293 的横向池条带把模型之外的已用压成一块「其他已用」灰（0.78）；G350 又把池内空闲改灰（0.80），两块灰并在一起分不出，
  系统内核 / 应用与其他 不再可辨（竖版蓄水池一直是分开画的）。
- 改法：`PoolColors.split(usedGiB:modelSum:wiredGiB:compressedGiB:)` ＝ 竖版蓄水池 `layers()` 的同一分摊公式
  （按 wired / (used−压缩−wired) / 压缩 权重三分 `used − Σ模型`）；池条带段序：模型（类型色）→ 系统内核（砖红 `PoolColors.kernel`）
  → 应用与其他（蓝灰 `PoolColors.apps`）→ 压缩（紫 `PoolColors.compressed`）→ 池内空闲（灰）→ 预留（近黑蓝 `PoolColors.reserve`）→ 溢出（红）。
- 四个颜色常量收进 `PoolColors`，竖版蓄水池与横向池条带共用一份；tooltip 改为「驻留 · 系统内核 · 应用与其他 · 压缩 · 池内空闲 · 预留」。

## 3.44 仪表盘（收起态）：池条带顺序镜像展开态 + 窗口高度锁定（2026-12-27 用户令 · G353）

> 用户原话：「我认为缩小后运行时色块的顺序应该和展开时保持一致，只是方向从原本下到上变成了左到右。此外，缩小后，窗口的高度应该根据元素的排列而固定，就不需要再允许用户更改窗口高度了。在展开时才允许更改高度。」

- **池条带顺序**：`PoolColors.bandSegments(totalGB:usedGB:reserveGB:wiredGB:compressedGB:models:)` 统一产出（可自检）：
  左→右 = 预留 → 压缩 → 系统内核 → 应用与其他 → 模型（按 slots 顺序）→ 映射（可回收，`PoolColors.mapped`）→ 空闲 → 溢出（红，超容时）。
  与竖版蓄水池 `layers()` 同一口径（含映射；空闲 = 总 − 实占；分母 = max(总, 实占)）。
- **窗口高度锁定**：仪表盘（收起）态 —— `fitWindowToDashboard()` 拟合后 `lockWindowHeight(frameH)`：`minSize=(420, h)`、`maxSize=(∞, h)`，
  用户只能改宽度、高度由内容固定；每次拟合（页签切换 / 宽度变化 / 刷新 / 进入收起态）重算并重新上锁。详细态、对外接入页 ——
  `lockWindowHeight(nil)` 解锁（min 高 520）。`windowDidResize` 在收起态（且非离屏显式 `--shot-height`）重新拟合；
  改 frame 前先放开 `maxSize`（否则被旧锁钳住），高度差 ≤0.5 pt 才 setFrame，避免 layout 抖动。

## 3.45 收起态池条带：色块图标 + 悬停 1.5 s 文字小窗（2026-12-27 用户令 · G354）

> 用户原话：「在缩小版蓄水池中，可以用几个图标来表示那些固定出现的内存类型，然后再用几个图标来表示不同的模型类型，直接把图标放在蓄水池的色块上，但是不直接显示文字，只有把鼠标放在上面悬停1.5秒以上才显现文字小窗。」

- **图标（画在色块上，不写字）**：每段 `PoolColors.BandSeg` 带 `icon`（SF Symbol 名）与 `tip`（文字小窗内容）。
  固定类型：预留 `lock.fill` / 压缩 `arrow.down.right.and.arrow.up.left` / 系统内核 `memorychip` / 应用与其他 `square.grid.2x2.fill` /
  映射 `arrow.triangle.2.circlepath` / 池内空闲 `square.dashed` / 溢出 `exclamationmark.triangle.fill`；
  模型段＝该模型类型的型号符号（`ModelCategory.symbol`：text.bubble / photo / film / waveform / grid / gearshape…）。
  段宽 < 18 pt 不画图标（太窄不硬塞）。墨色按底亮度自选：浅底（空闲灰、映射）用深墨 0.18，其余白 0.92。
- **悬停小窗**：`DashPoolBandView` 自己开 `NSTrackingArea`（mouseMoved/EnteredAndExited）→ 指针在同一段内连续停留 **1.5 s**（`DashPoolBandView.hoverDelay`）
  才弹 `NSPanel(.borderless, .nonactivatingPanel)` 小窗（不加边圆角 6、白底 0.98、细边，`level=.popUpMenu`、`ignoresMouseEvents`），
  位置贴该段下沿居中（clamp 在屏幕可见区）；换段 / 移出 / 数据刷新（segments didSet）立即收起。⛔ 不用系统 tooltip（延时不可控），
  条带整体不再挂 `toolTip`（改为 `setAccessibilityLabel("池条带")`）。

## 3.46 收起态池条带：悬停小窗同段不消失 + 刻度线移到池外 + ▾ 在仪表盘下方（2026-12-27 用户令 · G355）

> 用户原话：「1.鼠标在色块上悬停之后，文字框浮现后，只要鼠标没有离开色块区域，即使色块宽度和位置发生了变化也不应该让文字框消失，鼠标在色块区域内移动也不会消失。2.现在有一些白色的竖线是刻度线，现在刻度线应该出现在蓄水池外，而非和色块重叠。此外，缩小模式下的展开按钮位置也不对。」（问过：▾ 要「放到仪表盘卡片正下方、窗口底边居中（点 ▾ 向下展开）」）

- **悬停小窗按段身份（key）认「同一段」**：`PoolColors.BandSeg` / `DashPoolBandView.Segment` 带稳定 `key`
  （`reserve / compressed / kernel / apps / model:<名字> / mapped / free / overflow`）。`hoverKey` 同 key 时 `mouseMoved` 直接 return
  （不重置计时、不收起）；`segments didSet` 不再 `hideTipNow()`，改为 `refreshTipAfterDataChange()`：同 key 还在 → 用新 rect / 新文字更新小窗位置与内容
  （不收起）；key 没了才收。仅换段 / 指针离开色块 / `mouseExited` 才收起并重新计 1.5 s。
- **刻度线在蓄水池外**：`DashPoolBandView` 高度 = 条带 28（`barHeight`）+ 下方刻度槽 6（`tickGutter`）；条带画在 `barRect`（上 28pt），
  刻度 25/50/75% 画在条带下方槽内（灰 0.62、1pt 短线，不再画在色块上/不裁进圆角）。所有命中与图标都用 `barRect`。
- **收起态 ▾ 位置**：收起态（仪表盘）→ 页面顶改接 `runtimeCard.bottom + 4`（不再经箭头）；`▾` 约束 `bottom = root.bottom − 8`、`centerX = root.centerX`，
  在仪表盘卡片正下方窗口底边居中；页面底 = `▾.top − 4`。展开态 / 对外接入页 → `▴` 回 `runtimeCard.bottom + 4`，页面顶 = `▴.bottom + 4`、底 = root.bottom。
  两套约束 `applyArrowPlacement(dash:)` 切换（`applyDashVisibility` 里最先调用，再拟合高度）。`fittedDashboardHeight`
  = `14+headerH+12+runtimeH+4`（页顶） + `docH − pageInset + 8` + `4+20+8`（页底→▾→底边距）。

## 3.47 两页仪表盘合一：CPU/GPU 圆盘 + 内存圆弧仪表（中央数值 + 水滴溢出）+ 对外接入返回原页（2026-12-27 用户令 · G356）

> 用户原话：「我觉得收缩模式下的两个仪表盘应该合二为一。比如我附图中的这样，将内存占用度和占用类型合并为一个圆形仪表，直接用圆弧分段和图标表示内存类型，并在中央空白处限制内存数值信息。下方扁水滴型图标是swap指示器，显示有多少内存溢出。左侧布置CPU仪表，右侧布置GPU仪表。然后，从资源管理器和AI中枢切过来的时候，要记得是哪个页面，切回去的时候还要回到相应页面去。」

- **一张共用仪表盘**：收起态不再分页——`homeDashPage` 是唯一仪表盘页（`managerDashPage` 常隐、不再挂卡）。卡片「仪表盘」：
  `dashGaugeRow = [DashDialView(C), DashMemArchView, DashDialView(G)]`（`.equalSpacing`；窄档 8pt / 宽档 24pt）；
  末行 `▶ 在跑 · 共 · 起` + `组 N`。旧元素移除：内存圆盘 M、竖条余量表、进程摘要行、读数字行、横向池条带（`DashPoolBandView` 类保留但不再挂进界面）。
  响应式：`dashContentWidth < 560` 窄档行距 8（96+140+96+16 = 348 = 最小内容宽），否则 24。
- **`DashMemArchView`**（140×150，270° 底部开口圆环 r=50、线宽 12）：弧段 = `PoolColors.bandSegments`（同口径/同色/同图标/key/tip），
  f∈[0,1] → 角度 225°→−45°（顺时针）；弧长 ≥14pt 才画图标；中央两行：`驻 X.XG`（mono 13 semibold）/ `余 X.XG`（mono 9.5）。
  弧口下**扁水滴**（dropRect 44×16 + 顶尖）：数字 = 溢出 GB（= bandRes.overflowGB）；溢出 >0.05 时红底白字，否则浅灰底灰字；
  tooltip 文案 `溢出 X.X GB（超出物理内存）· 系统 swap 已用 Y.Y GB`。悬停 ≥1.5s 文字小窗规则同 G354/G355（按 key 认段，刷新不收起）。
- **对外接入记住来源页**：`accessReturnSegment` 在 `accessEntryTapped` 记录进入前的 `segment.selectedSegment`；
  `closeAccessPage` 返回该页（`switchPage(accessReturnSegment)`）；回退按钮标题/提示随它显示 `‹ 资源管理器` / `‹ AI中枢`。

## 3.48 收起态仪表盘：三表随宽等比缩放 + 去掉末行统计（2026-12-27 用户令 · G357）

> 用户原话：「所有表盘应该都会自动根据宽度变化而调整自己的大小比例（因为此模式下高度不让用户调整，所以只跟随宽度即可），他们应当以一个优雅的大小比例紧密排列（比如我画的那个比例），这样才能让中央的内存表盘足够大、色块足够宽以便容纳图标」；「现在最下方怎么还有什么X组几个模型，那个模型数量统计的一整行信息都不需要在缩小版仪表中显示了。」

- **三表随宽等比缩放**：`DashDialView` / `DashMemArchView` 去掉内部固定尺寸（不再写死 96×100 / 140×150），
  内部绘制与字体一律按 `bounds.width / 基准宽`（dial 96 / arch 140）缩放；MainWindow 用三条宽约束
  `cDialCW / cDialGW / cArchW`（常量由 `updateDashResponsive` 改）＋ 宽高比约束（dial 100/96；arch 150/140）定尺寸。
  `updateDashResponsive` 按 `dashContentWidth` w 每次宽度变化重算：行距 `sp`（窄档<560：6；否则 12），
  `dialW = floor((w − 2·sp) × 0.235)`（下限 52），`archW = w − 2·dialW − 2·sp`（下限 80）→ 比例 ≈ 23.5 : 53 : 23.5；
  宽度不变时跳过（`dashRespW` 缓存）。`applyDashVisibility` 末尾 `updateDashResponsive()` 后 `if compactDash { fitWindowToDashboard() }`（高度随内容拟合）。
  `dashGaugeRow` 仍 `.equalSpacing`（尺寸算满时无余量）。
- **去掉末行统计**：收起态仪表盘不再显示 `▶ 在跑 · 共 · 起` / `组 N` 行（`dashRunLabel` / `dashGroupLabel` 留空壳，写它们的旧代码不删）。

## 3.49 溢出/swap 指示器改用锥形瓶线稿（KIE 生成 · 2026-12-27 用户令 · G358）

- 用户说：水滴/锥形瓶指示器丑，要「用 KIE 走绘图模型好好画一张」；KIE（seedream 5.5 · 1K · 16:9）出 2 张二选一：
  A 扁水滴线稿（`30_scratch/droplet_gen/59271f30…_0.png`）/ B 锥形瓶线稿（`30_scratch/droplet_gen/e4c54f77…_0.png`，**用户选 B**），两张都落盘。
- 资产：B 原图 1424×800 白底线稿 → `g358_make_flask_asset.py` 裁墨线框（365×426）→ alpha = 255 − luma（黑线 + 透明底）→ 缩到高 144 px
  = **`resources/swap-flask.png`（124×144，宽高比 0.861）**；`build.sh` 打进 `Contents/Resources`（GUI 与 Hub 包都拷）。
- 代码（`DashMemArchView`）：`dropRect(k)` 改成锥形瓶框（高 34k、宽 34k×0.861、底边距 6k、居中）；`flaskImage()` 载入（bundle Resources 优先、
  cwd 回退 `resources/`）；线稿用 `tinted()` 按状态着色：正常 0.58 灰、溢出（>0.05 GB）`DS.red`；溢出数字 `%.1fG` 写在瓶肚
  （`y = minY + 0.27×h`，8.5k mono）；资源缺失时回退旧手绘水滴（不消失）。悬停/命中仍用 `dropRect`（key `overflow`，tip 不变）。

## 3.50 收起态＝单一方形仪表盘：模型运行时并入四角 + 内容区正方（2026-12-27 用户令 · G359）

> 用户原话：「我进一步觉得，两侧两个仪表上方和下方的空白区域可以利用起来，直接把模型运行时也给放进去，全部合成一个仪表，且整个收缩模式的窗口应该是一个正方形。但是这就需要让整个界面设计的更美观一些，空间利用率更提升一些，也更像一个抽象化的仪表盘。所以我希望你能调用设计技能来提升仪表盘的设计美学水平。」

- **窗口**：收起态窗口内容区正方（内容高 = 内容宽；`fittedDashboardHeight()` 直接返回 `max(420, root.bounds.width)`），高度由内容拟合锁定、只能拖宽；展开/对外接入页照旧可调高（≥520）。
- **一张仪表卡（`homeDashPage` 唯一）**：不再显示顶部「模型运行时」卡（`runtimeCard.isHidden = compactDash`，对外接入页仍显示；收起态页面顶约束改 `cPagesTopHeader`＝顶栏下 12）。
- **三列构图**（`dashGaugeRow = [dashSideL, dashMemArch, dashSideR]`，.centerY，.equalSpacing）：
  - 左列 `dashSideL`（宽＝dialW，高＝弧盘高，vertical .equalSpacing .centerX）：上＝**模型名**（wrap ≤2 行，10.5·s）+ **状态**（`● 正在运行`，色 = `ModelState.color`）；中＝**C 圆盘**；下＝**运行时长**（`运行 3 时 20 分`）+ **请求数**（`N 次请求`）。
  - 中列 `dashMemArch`（内存圆弧仪表，同 §3.46–§3.49）：驻/余 + 锥形瓶溢出。
  - 右列 `dashSideR`：上＝**显存**（`45.69 GB`，mono 12·s，进程树 footprint 口径）+ **卸载**按钮（与运行时行/模型管理器同一 `actions.stop`）；中＝**G 圆盘**；下＝**prefill** + **decode** 行（瞬时速度，同 §3.35；并发 >1 路时 decode 行后缀 `· 并发 N 路`）。
  - 无运行模型：TL「无运行模型」，TR「—」不出卸载，BL「—」，BR `prefill —` / `decode —`。
- **等比缩放（纯函数 `dashInstrumentMetrics(cardWidth:)`，基准 348 = 420 窗的卡片内容宽）**：
  `s = max(0.8, w/348)`；`spacing = max(6, round(7·s))`；`dialW = floor((w − 2·spacing)·0.235)`（≥52）；`archW = w − 2·dialW − 2·spacing`（≥80）；
  `bodyH = max(120, w − 107)`。行高约束 `cDashBodyH` 让卡片体高把窗口撑成正方形（顶栏/页边/卡头/箭头合计 179 pt 固定）。
  四角文字字号同乘 `s`（dial 自缩放同 §3.48；`卸载` 按钮字号封顶 13）。宽 420 → 348；宽 900 → 卡片 828 / 体高 721。
- **数据刷新**：`updateDashRuntime()` 在每次 `refresh()` 里 `updateRuntimeRows(s)` 之后调用；主条目 = running 优先的 active 条目；
  指标键与运行时行同一个 `metricsByKey["port|runtimeName"]`；失败/忙碌态：`卸载` 按钮走 `isStopping(act)`/`busy` 禁用与「停止中…」。
  tooltip：显存＝footprint 口径说明；prefill/decode/时长/请求数＝`runtimeMetricTooltip(metric)`。

## 3.51 收起态小方形默认（440 · 贴屏幕右上角）+ 修「只能变大不能缩小」（2026-12-27 用户令 · G360）

- **bug 1 · 只能调大不能调小**：`fitWindowToDashboard()` 原只放开 `maxSize`，但 `lockWindowHeight` 把 `minSize.height` 设成了上一轮的
  `h`（`min = (420, h)`）——往窄拖时 `setFrame` 的新高被 minSize 钳住 ⇒ 高度（平方）缩不下去。修法：改 frame 前
  `minSize = (420, 200)` + `maxSize = (∞, ∞)` 全解锁，改完再 `lockWindowHeight(newH)` 按新值锁（同 G353 的 max 解锁思路）。
- **bug 2 · 默认打开太大**：新增 `placeCompactAtCorner()`——进入收起态（`toggleDash` 切到 compact）与「收起态启动」（`show()` 里 `compactDash` 为真）
  都把窗口设成**默认小方形**（内容区边长 `dashCompactDefaultSide = 440`，≥ 最小 420；frame 高 = 440 + 标题栏）并贴到
  屏幕可见区**右上角**（x = maxX − w − 16，y = maxY − h − 16）。不再把详细态宽度（如 800/900）平方成大窗。
- 配套：`toggleDash` 进收起态同时记 `detailContentWidth`，`restoreDetailHeight()` 退出时连宽度一起还原并把窗口夹回屏幕内；
  从角落展开到宽 800 时 `x` 夹到可见区内不越界。

## 3.52 收起态打磨：图标统一白色 / 去标题 / 藏页签 / 弧带加宽（2026-12-27 用户令 · G361 · 覆盖 §3.50–§3.51 中相应口径）

- **弧段图标统一白色**：`DashMemArchView` 不再用 `ink(for:)` 按底色深浅分黑/白 —— 全部白色（alpha 0.95），不垫投影；浅段底色压深一档（空闲 `free` 0.80 → 0.72；映射 `mapped` alpha 0.26 → 0.45）保证白图标在灰段可读；图标字号 11k → 13k。
- **弧带加宽**：内存圆弧 `lineW` 12k → 16k（r=50k，环宽 0.32·r）；命中带同步用 16k（`hitKey` 同改），图标在更宽的带里更从容。
- **去「仪表盘」标题**：`buildDashboards` 里 `dash.headerRow.isHidden = true`（标题三字不显示）；
  卡片体高公式随之改：`dashInstrumentMetrics.bodyH = w − 80`（原 −107；固定窗框 179 → 152 pt，420 窗内容区仍正方形）。
  自检 G359 两条期望同步更新（241→268；900 窗 721→748）。
- **收起态藏页签**：`applyDashVisibility` 开头 `segment.isHidden = compactDash` —— 收起态不显示顶部「资源管理器 / AI中枢」切换；
  展开（▴）后恢复显示。

## 3.53 收起态无标题栏抬头（红绿灯右 Dockolate · ▾ 顶中 · 去 CGM）+ 图标呼吸感 + 原地缩小（2026-12-27 用户令 · G362）

- **弧段图标缩小一档**：`pointSize 13k → 10k`（弧带宽仍 16k）——四周离色段边缘留出呼吸距离。
- **收起态去窗口标题栏**：`applyCompactChrome()` —— 收起态 `styleMask.insert(.fullSizeContentView)` + `titleVisibility = .hidden` +
  `titlebarAppearsTransparent = true` + `isMovableByWindowBackground = true`（红绿灯直接浮在内容左上，整窗可拖）；
  展开恢复 `.titled` 标准标题栏（`titleVisibility .visible`、`titlebarAppearsTransparent false`、`isMovableByWindowBackground false`）。
- **收起态抬头**：`headerRowView` 两套位约束：展开 顶 14 / 左 20；收起 顶 8 / 左 78（红绿灯右侧）——只显示 `Dockolate`（左）+ 顶中 ▾ + `对外接入`（最右）；
  `headerStatus.isHidden = compactDash`（不再显示 C/G/M 状态行）；`segment.isHidden` 同 §3.52。
- **▾ 挪到顶部中央**：`cArrowTopRoot`（root.top + 8，centerX）；收起态约束组 = `[cPagesTopHeader, cArrowTopRoot] + pageBottomsRoot`
  （页面从抬头下铺到窗口底，底部不再留 ▾ 条）；展开态仍是 `[cArrowTopRuntime, cPagesTopArrow] + pageBottomsArrow`（▴ 在运行时卡下）。
- **体高公式**：去标题栏与底部 ▾ 条 ⇒ 固定窗框 152 → 116 pt：`dashInstrumentMetrics.bodyH = w − 44`（420 窗基准 304；留 4pt 防滚动条）。
  自检 G361 两条同步、G362 +2 条。
- **展开 → 收起原地缩小**：`toggleDash` 收起分支改 `resizeCompactInPlace()`（`placeCompactAtCorner()` 只在「收起态启动」`show()` 里用）——
  440 方形保持窗口左上角在屏幕上不动，并夹回可见区；`build()` 里 `window = w` 提到 `applyDashVisibility()` 之前（chrome 切换需要 window）。

## 3.54 修 G362 抬头双约束冲突 + 启动兜底判据（2026-12-27 · G363）

- **冲突**：G362 的 apply 脚本用「空串替换」移走 `build()` 里 headerRow 的 top/leading 两条约束，空串永远命中「已应用」⇒ 删除没落 ⇒
  旧约束（top 14 / leading 20）仍在数组中，同时收起态又激活 compact 套（top 8 / leading 78）→ 干活的是 20，`Dockolate`（x≈21pt）压在
  红绿灯（x 9..72pt）上。修法：把数组里两条真正删掉（替换为注释行）；compact 套 sole active ⇒ Dockolate 起点 78pt，红绿灯右侧留约 7pt。
  ⚠ 教训：apply 脚本的「已应用」判据不能是 `new in s` 里的空串。
- **启动兜底**：`AppDelegate.applicationDidFinishLaunching` 里 0.2s 后 `NSApp.windows.allSatisfy({ !$0.isVisible })` 遇状态栏等其它 NSWindow
  可见时不成立 ⇒ 启动后不露窗口。改判 `MainWindowController.isMainWindowVisible`（`window?.isVisible ?? false`）。
- **真窗口验收**：`open -na <app>` 冷启动后 `AXUIElement` 读 windows 数应为 1；窗口 `440×440` 于屏右上（`x=maxX−456, y=minY+16`）；
  `screencapture -x -o -l <CGWindowID>` 抓真窗口核三维：红绿灯在左上、Dockolate 在圆点右侧不重叠、▾ 顶中、对外接入最右。

## 3.55 小仪表读数居中 + 收起态再紧凑（体高＝弧高 · 四角块贴盘 · 窗口高按内容拟合）（2026-12-27 用户令 · G364）

- **小仪表读数严格居中**：`DashDialView` 新增 `dialCenter`（`layout()` 里取 `valueLabel.frame.midY` 与 `bounds.midX`），
  `draw()` 的圆心用 `dialCenter` —— 数字永远在表盘圆心上（原实现读数偏上：label 的 centerY 负偏移与 draw 的 y 下移方向相反）。
- **体高＝中央弧高**：`dashInstrumentMetrics.bodyH = archW × 150/140`（原 `w − 44`）。行高贴着弧盘 → 大弧盘上下不再留大片空地。
  基准（w=348）弧高 190.71（原 304）；900 窗（w=828）452.14（原 784）。
- **四角块贴小盘**：`tl.bottom = 盘.top − 10` / `bl.top = 盘.bottom + 10`（右侧同理）+ 小盘垂直居中 →整组（名/盘/统计）垂直居中，上下留白各约 12pt。
- **小盘垂直居中**：`cDialCY/GY.constant` 由 `14·kArch` 改 0（不再上移去对齐弧圆心）—— 上下空隙对称收紧到约 21pt。
- **窗口高按内容拟合**：`fittedDashboardHeight()` 收起态返回 `8 + 抬头高 + 12 + 2×pageInset(40) + 2×cardInset(32) + 弧高`
  = 基准 112 + 弧高（440 宽 → 内容高 ≈ 313）。收起态窗口不再是正方形，而是**紧凑横条**（440 宽 × ~313 高），贴屏幕右上角。
  `placeCompactAtCorner` / `resizeCompactInPlace` 都改为「定宽 440 → 布局 → 量拟合高 → 定高」并锁住高度；宽度拖动仍随内容重算高。
- 自检：G359/G361/G362 的体高期望改为弧高公式；G364 +2 条。

## 3.56 收起态窗口放置改取主屏（修多屏下落到副屏屏外）（2026-12-27 · G365）

- `placeCompactAtCorner` / `resizeCompactInPlace` / `restoreDetailHeight` / `fitWindowToDashboard` 原来用 `w.screen ?? NSScreen.main`；
  本机有三块屏（主 1920×1200 @ (0,0) + 两块虚拟屏），`w.screen` 落在副屏时 440×314 小窗被摆到 `(-1334, -2114)`（CG 坐标）＝屏外看不见。
  新增 `mainDisplayVisibleFrame()`：取 `frame.origin == .zero` 的主屏 visibleFrame（回落 NSScreen.main）；四处一律改用它。
  验收：冷启动后 CGWindowList 里 Dockolate 主窗口 `onscreen=true`、bounds `X≈1464 Y≈46 W=440 H≈314`（主屏右上角，留 16）。

## 3.57 小盘名称：CPU / GPU 写到表盘下端缺口（2026-12-27 用户令 · G366）

- `DashDialView`：`capLabel` 从「顶部 2pt 的 C/G 单字母」改为「**底部缺口处**（`bottom = bottomAnchor − 1`，居中）的 **CPU / GPU**」
  （MainWindow 构造改 `caption: "CPU" / "GPU"`；旧 `MEM` 同步改）；字号 `8.5·s`（min 6.5，`.medium`，inkTertiary）。
- 顶部不再压字母 ⇒ 读数/圆弧回到视图中线：`valueY.constant = 0`、draw 回落 `midY`（圆心仍由 `dialCenter`＝读数 label 中线给出，
  数字保持居中）。270° 弧的下端 90° 缺口留出位置，不重叠。
- 自检条数不变（373）。

## 3.58 收起态：多模型驻留列表 + 选中模型高亮 + 四角只显示选中模型（2026-12-27 用户令 · G367）

- **左上角＝驻留模型列表**（`dashModelList`，驻留集＝状态 running/idle/loading 且 port≠nil，同池条 slots）：
  逐行 `DashModelPickRow` ＝ 变色圆点（色同池段：loading 琥珀 / failed 红 / 其余 `PoolColors.model(category)`）+ 模型简写名
  （`dashShortModelName`：去「（…）」后缀再取前 2 段连字符词）；**选中行字更大（11·s 半粗）更深，未选中 8.5·s 中灰**；
  单模型同样带圆点、**不再写「正在运行 / 挂载待机」状态字**；最多列 3 行，其余折叠成「＋N」（tooltip 列全名）；无驻留 ⇒ 灰字「无运行模型」。
- **点击切换选中**（`DashModelPickRow.mouseDown` → `onPick`）：`dashSelectedModelID` 记住；仍驻留就沿用，否则优先 running 再第一个。
- **内存弧高亮**：`DashMemArchView.update(… highlightKey:)`；先在被选中模型的段（`key == "model:" + e.title`）画一圈
  `lineW + 8k` 圆头 `DS.ink α0.82` 光晕，再画各段色块。
- **其余三角只显示选中模型**：右上 显存+卸载 / 左下 运行时长+请求数 / 右下 prefill+decode；**LLM（`.chat`）且并发 >1** 时
  右下追加第三行 `m.concurrencyText`（「并发 N 路」，`dashConcLabel`）；非 chat 或并发 ≤1 不显示。
- **C/G 小盘去指针**：`DashDialView.draw` 删掉短黑线指针与端点圆点（值弧本身已展示当前值），刻度短线保留。
- 自检条数不变（373）。

## 3.59 选中段边框：同色更亮 · 发光 · 画在环上层；单模型不出高亮（2026-12-27 用户令 · G368）

- 用户反馈「这边框有点丑。换个发光的、与目标色款同色系更亮的颜色做边框呢？发框边框可以在这一圈上方而非下方。此外如果仅有1个模型驻在，就不需要这个色条选中效果了。」
- `DashMemArchView`：去掉 G367 的深色 `DS.ink` 加宽底光晕；改为**先定位** `hl = (f0, f1, color)`，在各段色块与图标画完之后（环上层）画**同色系提亮**
  （`brightTint`：HSB 亮度 `min(1, max(0.80, b*1.30+0.15))`、饱和 `max(0.30, s*0.95)`）的**内外两条霓虹沿边**（半径 `radius ± lineW/2 ∓ 1k`、
  线宽 2.2k 圆头），配合 `NSShadow`（blur 6k、同色 α0.95）出光晕。
- `dashSelectedModelKey()`：驻留模型（running/idle/loading 且 port≠nil）≤1 ⇒ 返回 nil（不出选中边框）。
- 自检条数不变（373）。

## 3.60 选中段双风格（popout / outer）点击轮换 + 收起态去白底板/窄页边（2026-12-27 用户令 · G369）

- **高亮双风格**（`DashMemArchView.HighlightStyle`，默认 `popout`，持久化 `dk.hlStyle`）：
  - `popout`：选中段只向外加宽（`radius + 3.5k`、线宽 `lineW + 7k`，内缘不动）+ `brightTint` 提亮，画在图标之前（图标位置不变、不被盖）；
  - `outer`：环外发光弧（`radius + lineW/2 + 5k`、3.4k 圆头、`NSShadow` blur 5k 同色）—— 绝不压图标。
  - **点击内存环任意区域**（`DashMemArchView.mouseDown` → `onCycleStyle`）轮换 `popout ↔ outer`。
- **收起态去白底板**：`CardView.setFlush(true)`（背景透明/无边框/无圆角/内边距 0）；`PageView.setDashboardCompact(true)`
  （`stack` 页边改 顶 0 / 底 6 / 左右 10：`DS.pageInsetCompact = 10`、`DS.pageInsetCompactBottom = 6`）；
  `cPagesTopHeader` 12 → 2（仪表贴近顶部按钮）。`dashContentWidth` 收起态 = `winW − 2×10`（440 窗 → 420，仪表等比放大）。
  `fittedDashboardHeight()` 收起态 = `8 + 抬头高 + 2 + 弧高 + 6`（440 窗 ≈ 267 高）。
- 自检条数不变（373）。

## 3.62 修「收起态窗口只能调大不能调小」（2026-12-27 用户令 · G370）

- 症状：拖动窗口边缘（或 `AXUIElementSetAttributeValue(kAXSize)`）只能把窗口拉宽，拉窄被弹回；高度锁使 AX 也难测。
- 诊断（app 内 `DOCKOLATE_DEBUG_LAYOUT=1` + `DOCKOLATE_DUMP_LAYOUT=1`）：`contentView.fittingSize = (461, 30)` > 当前宽 →
  Auto Layout 把内容最小宽当窗口最小宽：① 隐藏的详细页（资源管理器，内容最小宽 461）仍经 `page.leading/trailing == root` required 链撑住；
  ② 可见仪表页的环盘宽度是「按当前宽算出的常量」，fit 也回读成当前宽（先有鸡先有蛋）。拖动中 AppKit 直接把
  `windowWillResize(to:)` 的 proposed 宽钳成当前宽（日志：`willResize -> (501, 299)` 恒定），所以拖不窄。
- 修法：
  1. **`windowWillResize(_:to:)`**：收起态按鼠标位置到窗口左右缘的距离反推目标宽（左缘：`maxX − mouse.x`；右缘：`mouse.x − minX`），
     `max(420, rounded)`，并预先用 `dashInstrumentMetrics(cardWidth: wc)` 更新 `cDialCW/GW/ArchW/cDashBodyH` 后返回该宽；
  2. 环盘三条宽度常量 `priority = 250`（不参与窗口最小宽）；`PageView` 的 `doc.width == clip.width` 降为 750；
  3. `CardView` / `PageView` 覆写 `fittingSize`：隐藏时返回宽 0（隐藏的运行时卡 432 / 详细页 461 不再撑窗口最小宽）；
  4. `fitWindowToDashboard` 高度下限 300→200，拟合高全部 `.rounded()`（锁高带小数时 macOS 取整会超 maxSize）。
- 验收（真机合成拖拽 + 代码实测）：440→420（右缘拖、高 267→255）、420→481（左缘外拉、高 288）、481→420（左缘内收、高 255）全部通过。

---

## 3.63 收起态运行状态点（内存弧内缘「小卫星」，2026-12-28 用户令 · G372）

- **在哪**：`DashMemArchView` 环内缘内侧的轨道（半径 `37.5k`、圆点半径 `2.7k`；基准 140 宽下环内缘 = 50−8 = 42k，留 ~2k 呼吸）。停靠位＝正下方（270°，烧瓶口正上方）；不压色带/图标/中央文字；高亮（popout/outer）都在环外侧，不打架。
- **状态 → 外观**（颜色与左上驻留列表圆点、内存色段同源）：

  | 选中模型 | 圆点 |
  |---|---|
  | 无模型挂载 | 不显示 |
  | 挂载待机 `idle` | 静止在停靠位，模型类别色（对话蓝 / 生图紫 / 视频橙） |
  | 加载中 `loading` | 琥珀，匀速慢转（4 s/圈） |
  | 正在运行 `running` | 类别色提亮，**顺时针**绕圈；停转后滑回停靠位（缓动） |
  | 出现故障 `failed` | 红，静止 |
  | 待确认 `uncertain` | 紫，静止 |

- **转速**（纯函数 `dashDotRevs(kind:speed:)`，对数刻度 6 s/圈 → 1 s/圈 封顶；测不到速度 = 3 s/圈）：对话用 `displayDecodeTokS`（无则 `displayPrefillTokS`；ref 10 / 400 tok/s）；生图/视频用「步/秒」（`currentStep ÷ currentElapsedS`，无则 `1 ÷ avgS`；ref 0.2 步/s）。
- **拖尾 / 光晕**：`dashDotTailAngle(revs:)` ＝ 最近 0.18 s 扫过的角度（封顶 1.2 rad）；`dashDotGlow(revs:)` 0…1 随转速增强（阴影模糊半径与透明度随之增大）。
- **动画**：30 fps `Timer`（`.common` mode），只在转圈/回位时跑，停下即关；视图隐藏 / 无窗口即停。
- **驻留列表纳入故障模型**：收起态左上列表与选中集从 `[running, idle, loading]` 扩为 `+ failed`（列表本来就有故障红点分支），故障模型可被选中看到红点。
- **离屏验收**：`DOCKOLATE_DOT_MOCK=idle|running|loading|failed|uncertain|none`（+ `DOCKOLATE_DOT_ANGLE`＝顺时针偏离停靠位的度数、`DOCKOLATE_DOT_SPEED`＝0..1 决定拖尾/光晕；mock 时不启动定时器）。
- **不是 bug**：现有 12 s 活动窗 —— 生成结束 12 秒内状态仍是「正在运行」，圆点会多转几秒才停（与展开态药丸一致）。

---

## 3.64 收起状态点动画卡顿与回位跳变修复（2026-12-28 用户令 · G373）

- **症状**：收起态仪表盘运转时每隔几秒一顿；高速圆点停下时不是连贯滑回，而是一下瞬移到烧瓶口。
- **根因（`sample` 实测）**：
  1. `refresh()`（每 3 s）里 `updateProcesses()` 在主线程同步起 `ps` 子进程＋libproc 遍历全部 pid，单次卡 100~200 ms；`GPUSampler.next()` 每 2 s 在主线程同步起 `ioreg`（~50 ms）。
  2. `DashMemArchView.draw` 每帧全量重画（弧段＋5 个图标 tint 走 `lockFocus`＋烧瓶 tint）——30 fps 下每帧几十 ms。
  3. 回位用逐帧 `1 − dt·10` 衰减、`dt` 被 `min(0.12,…)` 截断：主线程一顿（dt ≥ 0.1 s）系数变负→夹 0 ⇒ 圆点直接跳到停靠位。
- **修法**：
  - **静态层缓存**：`draw()` 拆成 `drawStaticLayer()`（缓存进 `NSImage`，键＝尺寸/外观/段值·色·图标/分母/三读数/高亮；离屏时设 `NSAppearance.current = effectiveAppearance`）＋ `drawDotLayer()`（每帧只画点/拖尾/光晕）。
  - **回位时间基**：停转时记 `dotReturnFrom` 偏角与 `dotReturnStart` 时刻，按 `p=(now−start)/0.45` 的 `dashDotReturnEase`（smoothstep）插值；旋转用真实 dt（上限 1 s）。
  - **采样挪后台**：`updateProcesses` 的 `ps/topMemory/topGPU` 走 `procSampleQueue`（`.utility` 串行、`procSampleInFlight` 同一时刻一拍），回主线程调 `applyProcessStats`；`GPUSampler.next()` 改「立即回缓存值 + 到点异步采样」（后台队列）。
  - **补漏**：收起态驻留集/选中集（两处 `let residents`）纳入 `.failed`（G372 的自检哨兵撞上另一行 `.failed` 文本被 skip，故障模型进不了列表）。
- **验收**：自检 384 条；`sample` 主线程栈里 `psTop`/`ioreg` 不再出现在 main；5 态截图不变（静态缓存与直绘像素一致）；G372 截图 sha 对表。

---

## 3.65 读数主次关系范式（「文字+数字+单位」统一，2026-12-28 用户令 · G374）

- **口径**（用户原话归纳）：
  - **文字与单位**：缩小到底部对齐，高度＝数字的 **60%**。
  - **数字**：**首位**＝标准尺寸；**其余位**（含小数点）高度＝首位的 **60%**。
  - **数字永远 3 位**（整数+小数合计）：整数 1 位→2 位小数（3→`3.00`）；2 位→1 位小数（28→`28.0`）；3 位→无小数（118.3→`118`）。
  - **整数 >3 位 ⇒ 1 位整数+1 位小数+K/M/B**（2140→`2.1K`、12345→`12.3K`、123456→`123K`、1234567→`1.2M`）；四舍五入跨档自动提级（999.6→`1.0K`）。
  - **整数计数**（次 / 路 / 时长）**不补小数位**（`42 次请求` / `并发 3 路` / `运行 2 小时 15 分`；2026-12-28 用户选：计数保持整数，>999 才 K/M/B）。
- **实现**：`src/ReadoutStyle.swift` —— `Readout.value3(_:)` / `Readout.count(_:)` 格式化；`Readout.attributed([.text/.number], size:, weight:, color:, align:)` 组装；`Readout.auto(_:, size:, weight:, color:, align:)` 把现成混排串自动分数字段（数字段首位大其余 60%）。底部对齐＝同一基线（数字坐基线、文字/单位底边在基线）。数字用 `DS.mono`，文字用 `DS.text`。
- **本次铺开面**（收起态仪表盘 11 处读数）：`驻 28.0G` / `余 22.2G` / 烧瓶 `0.00G`（`DashMemArchView.drawStaticLayer` 改 attributed 版 `drawCentered`）；C/G 圆盘 `13.0%` / `41.0%`（`DashDialView.rebuildValue`，字号变化重建）；`12.0 GB`（`dashMemGBLabel`）；`运行 2 小时 15 分`（`Readout.auto`）；`42 次请求`（`Readout.count`）；`prefill 2.1K` / `decode 118`；`并发 3 路`（`Readout.auto`）。
- **未铺开**（用户 2026-12-28 定：先收起态仪表盘，看过效果再铺）：内存蓄水池 / 模型管理器 / 进程榜 / 展开页 top 摘要等其他「文字+数字+单位」读数。

---

## 3.66 溢出指示器换图形：圆角扁梯形（2026-12-28 用户令 · G375）

- **换掉什么**：G358 选的锥形瓶线稿（`resources/swap-flask.png`、`flaskImage()`、`flaskAspect`、`dropPath()`、`dropRect` 旧几何）退役；`resources/swap-flask.png` 文件与 build.sh 拷贝保留不动（不再被绘制引用）。
- **换成什么**：`DashMemArchView.trapezoidPath(in:k:)` 代码绘制的**圆角扁梯形**——
  - 外接框 `dropRect(k)`：宽 **46k** × 高 **19k**（≈ 2.4 : 1 ⇒「扁」），底边距 **4k**，水平居中（原位不动）。
  - 形：上底每边比下底缩进 **8k**、四角用**二次贝塞尔**收圆（角点两侧各 4.6k 切点，控制点＝角点；目标 macOS 13，⛔ 不用 macOS 14 的 `NSBezierPath(cgPath:)`）。
  - 画法：线稿 `lineWidth 1.6k`、`lineJoinStyle .round`；正常灰 `calibratedWhite 0.58 α0.95`，溢出（overGB > 0.05）红 `DS.red` 并加 12% 浅填充。
  - 读数：写在梯形中心（`fr.midY`，G374 的 3 位范式：`0.00G`）。
  - 悬停/点击热区与 tooltip（`turnTip`/`tipInfo` 的 overflow 分支）沿用 `dropRect(k)` 同一矩形。
- **验收**：自检 395 条（G358 锥形瓶 2 条 → G375 梯形 3 条：宽高比 ≥2、上底短于下底、缩进 8k）；截图 `shots_g375/{idle,run}.png` 视觉复核（圆角扁梯形居中在弧下方、读数在中心、无溢出灰、溢出红+浅填充）。

## 3.67 收起态溢出槽上移：梯形上缘对齐环内缘底点（2026-12-28 用户令 · G376）

- **用户报**：梯形溢出槽离内存仪表太远了。
- **口径**：梯形**上缘到运行指示圆点（停靠在正下方时）的距离**＝**圆点到内存弧内缘（色条）的距离**。
- **推导**（基准 140 宽，单位 k）：环内缘半径 = 50 − 16/2 = **42k**；停靠圆点下缘 = 圆心 − (轨道 37.5 + 点半径 2.7)k = 圆心 − **40.2k** ⇒ 圆点到色条距离 = **1.8k**；故上缘 y = 圆心 − 42k（即环内缘最低点），矩形 y = 上缘 − 19k（高不变）。
- **实现**：`DashMemArchView.dropRect(_:)` 的 y 由圆心与环内缘半径推出（⛔ 不写死常量，改圆点半径/轨道自动跟随）；宽 46k、高 19k、上底缩进 8k、圆角、线宽 1.6k、着色、中心读数、悬停/点击热区全部不变（热区与 `dropRect` 同源，自动跟随）。
- **验收**：`shots_g376/{idle,run}.png` —— 梯形上缘到停靠圆点下缘的间距 ≈ 圆点下缘到环内缘的间距（1.8k ≈ 5.7px @2x·440 宽）。

## 3.68 溢出槽再下移两个圆点直径 ＋ 读数范式暂不铺开（2026-12-28 用户令 · G377）

- **用户报**：G376 上移后梯形离小圆点还是太近（用户自己估的不好）。
- **几何口径（G377）**：在 G376 的环内缘底点基础上**再下移两个圆点直径**。圆点直径 = 2 × dotRadiusBase = **5.4k**，两个直径 = **10.8k**。
- **推导**（基准 140 宽，单位 k，全部由现有常量得出）：G376 上缘 y = 圆心 − innerRingR·k（innerRingR = 50 − 16/2 = 42）；G377 上缘 y = 圆心 − innerRingR·k − 4·dotRadiusBase·k ＝ 圆心 − **52.8k**；矩形 y = 上缘 − 19k（高不变）。`dropRect(_:)` 内以 `dotDiameter = 2 × dotRadiusBase × k` 显式写出「两个直径」语义，⛔ 不写死 10.8k 魔法数——改圆点半径/轨道自动跟随。
- **不变**：宽 46k、高 19k、上底缩进 8k、圆角、线宽 1.6k、灰线稿/溢出红+浅填充、中心读数 `fr.midY`、悬停/点击热区（`dropRect` 同源，自动跟随）。
- **读数范式暂不铺开（用户 2026-12-28 决定）**：G374 的读数主次关系范式（文字/单位 60% 底部对齐、数字首位标准尺寸·其余位 60%、3 位显示/K/M/B 进位）**本轮只保留在收起态仪表盘**（11 处，已随 1.9.48 落地），暂不向内存蓄水池、模型管理器、进程榜等其他页面铺开；实现与规则记档于 §3.65 与 `references/readout-typography.md`，待用户看效果后再定铺不铺、铺到哪。
- **验收**：`shots_g377/{idle,run}.png`（idle 截图里停靠圆点下缘 → 梯形上缘间距 ≈ G376 的 5px + 10.8k×2 ≈ 36–37px @2x·440 宽）；自检条数不变（395 条）；装机后 1.9.51。

## 3.69 弧盘顶部 popout 余量 ＋ 服务配方类别继承 ＋ 收起态生图读数（2026-12-28 用户令 · G379）

- **用户报①**：多模型时被选中模型的色条向外鼓出（G369 popout），一部分被窗口顶部那条（红绿灯 / Dockolate / ▾ / 对外接入）裁掉。
- **推导**（基准 140 宽，单位 k）：环中心半径 50k、线宽 16k ⇒ 正常外缘 58k；popout ＝ radius+3.5k、lineWidth+7k ⇒ 外缘 **65k**。旧基准高 150k、圆心 = midY+14k ⇒ 顶部富余 = 75 − 14 − 65 = **−4k**（G373 的静态缓存图大小 = bounds ⇒ 直接被切平）。
- **修法**：`DashMemArchView.baseSize` 高 **150 → 162**；圆心偏移收成常量 `centerYOffsetBase = 8`（drawStaticLayer / drawDotLayer / dropRect / tipInfo / hitKey 五处共用，⛔ 不再各写 14k）。圆心距视图底边 81+8 = **89k ＝ 旧 75+14** ⇒ **圆心绝对位置不动**（与两侧小盘不漂），新增 12k 全给顶部：顶部富余 = 81 − 8 − 65 = **8k ≥ 1k**。popout 视觉不变（仍向外鼓出，⛔ 没缩小）。
- **连带**：弧盘高宽比约束（`dashMemArch.heightAnchor = widthAnchor × …`）与 `dashInstrumentMetrics(...).bodyH` 从 `archW × 150/140` 改为**与 `DashMemArchView.baseSize` 同源**（162/140，单一真源）；收起态窗口高按内容拟合（`fittedDashboardHeight` 读 bodyH）自动跟上。
- **用户报②**：Qwen-Image（ComfyUI 服务）出现时色条图标是齿轮（服务灰）、选中它右下角还是 prefill/decode。
- **类别继承规则**（`ModelCatalog.serviceCategory`，全走 registry 数据 + ClassifyData，⛔ 不写死 ComfyUI/Qwen-Image 字面量）：服务类配方条目（`kind == "service"`）查登记表里绑定它的策略（`models[*].recipe == 配方 id`）——
  ① 运行行 `runtimeName` 非空 ⇒ `displayModelName` 映射到策略 id（命中判定＝映射结果真在登记表里），`ModelClassifier`（带 overrides）分类；
  ② 否则绑定策略**全部同category**才用；③ 没绑定 / 不一致 / 结构性类别（service/part）⇒ 保持 `.service`（保守）。
  接线在 `ModelCatalog.build` 第 5b 步（运行时匹配之后）；`build` 新增可选 `registry` / `classify` 注入参数（自检夹具不依赖真实 registry；MainWindow 传当前 `hubRegistry`）。继承后驻留列表圆点色 / 色条段色 / 段图标 / 选中高亮色自动跟随 `PoolColors.model(category)` / `ModelVisuals.symbol(category)`，调用点未改。
- **收起态生图读数**（`updateDashRuntime`：`m.media != nil` 时替代 prefill/decode/并发位）：第 1 行 `已出 N 张`（N = products ?? rounds；0 ⇒ `已出 —`）；第 2 行 `均 X 秒`（avgS，格式同 `mediaRoundSeconds`；无 ⇒ `平均 —`）；第 3 行进行中 `第 k 张 X 秒`（有步数加 ` · d/t 步`），空闲/无任务不显示。单位取 `md.kind.unit`（张/段）；三行 G374 范式渲染（`Readout.attributed` / `Readout.auto`，9.5·scale、右对齐、inkSecondary）；tooltip ＝ `mediaSummaryLine` + `mediaDetailLines` 原文（含数据来源）。⛔ 不新造数。
- **截图 mock**：`DOCKOLATE_DASH_PICK=<条目 id / 标题或运行名子串>` 指定收起态选中哪个驻留模型（env 不在时行为与旧版一致）；`shots_g379/media.png` 用它选中演示生图模型验收右下角三行。
- **验收**：自检 403 条（+8：popout 余量 / 圆心不动 2 条；服务配方类别继承 6 条全夹具）；`shots_g379/{idle,run,media}.png`；装机后 1.9.52。

## 3.70 名字模式分隔符等价（2026-12-28 用户令 · G380）

- **用户报（G379 后复核）**：`--mgmt-list` 里 `recipe:comfyui` 条目类别仍是「服务」（齿轮灰）。流水：绑在 comfyui 下的两个策略 `Qwen-Image-2.1`（→ image ✓）与 `MiniMax-H3-Image`（→ **video** ✗）——后者的 registry `modelOverrides` 是 `name: ["*h3_image*", "*minimax_h3*"]`（**下划线**），名字却是 `MiniMax-H3-Image`（**连字符**）；`Glob` 是精确子串/通配比较、不做分隔符归一 ⇒ override 没命中，落到内置 video 规则（`*minimax-h3*`）。两策略类别不一致 ⇒ §3.69 的 `serviceCategory` 兜底分支返回 nil ⇒ 条目保持 `.service`。
- **修法**（只动 name 栏语义，数据面不改）：`MatchSpec.matches` 的 name 栏对**模式与文本两边**先过 `Glob.normSeparators`（去掉 `-` / `_` / 空格）再比——三者视为等价。`Glob.matches` 本身不变；path 栏（`Glob.matches($0, path)`）与 engine 栏（精确族名比较）语义不变；`Recipe.matches` 走自己的 `normName`，不受影响。归一化匹配是原语义的**超集**（原模式若是文本的子串/前缀/尾段，去分隔符后必然也是）⇒ 既有规则只会更宽不会更严，内置规则里成对出现的 `minimax-h3`/`minimax_h3`、`e5-`/`e5_` 之类归一后重合、无害。
- **为什么这补上了服务配方类别继承的一环**：修后 `MiniMax-H3-Image` 命中用户 override → **image**（registry 里它的 group 本就是 image，用户数据意图如此）；两个绑定策略都是 image 且一致 ⇒ `serviceCategory` 返回 image ⇒ comfyui 条目类别「生图」，色条/图标/选中高亮自动跟随 `PoolColors.model(.image)`。⛔ 不改 registry.json（用户本机数据）；⛔ 不写死 "h3"/"MiniMax"/"Qwen-Image" 字面量进逻辑（自检夹具里可以）。
- **验收**：自检 408 条（+5：下划线模式命中连字符名 ×2、分隔符等价不等于全匹配、path 栏语义不变、classify 走 overrides → image）；`--mgmt-list` 的 `recipe:comfyui` 类别 = 生图；`shots_g380/{idle,media}.png` 无回归；装机后 1.9.53。
