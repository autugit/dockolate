# Dockolate Hub · 本地模型统一接口（API / CLI）

Hub 是这台机器上**唯一**的本地模型入口：客户端只认一个 provider、一个地址，
模型怎么起、谁跟谁互斥、上下文多大、思考档怎么落成模板参数，全在这一层。

- 地址与端口：`registry.json` 的 `provider.host` / `provider.port`（回环，无鉴权）。
- 目录真源：`registry.json`（`~/Library/Application Support/Dockolate/`）。
- 供应商自述：`GET /v1/hub/status`；磁盘快照 `provider.json`（每 15 秒）。

## 两条车道

| 车道 | 含义 | 出现位置 |
|---|---|---|
| `main` | 互斥的大模型（同一时刻只有一个驻留） | 客户端的模型选单（`selectable: true`）；`/v1/models` 缺省就只回这一层 |
| `aux` | 不互斥的小模型 / 专用服务（判断器、ASR、对齐、出图…） | `/v1/hub/status` 全量可发现；`/v1/models` 仅在 `catalog_scope: "exposed"` 时回（`selectable: false`） |

- 请求打到 `main` 模型且它没在跑 ⇒ **切换**：停占用者 → 等端口释放 → 等内存真回来 → 起目标。
  客户端在模型列表里选中它，就是「用这个模型」的决定；切换本身会写日志与事件。
- 请求打到 `aux` 模型且它没在跑 ⇒ **就地拉起**：只做内存预算判断，不驱逐任何在跑的模型。
  这就是「隐式后台调用」——工具按 id 调用，用户不需要在选单里选它。

## HTTP

### `GET /v1/models`

```json
{
  "object": "list",
  "data": [
    {
      "id": "<模型 id>",
      "object": "model",
      "owned_by": "dockolate",
      "name": "<模型显示名>",
      "display_name": "<模型显示名>",
      "context_length": 0,
      "max_tokens": 0,
      "input_modalities": ["text", "image"],
      "thinking": {"supported": true, "levels": ["off", "low", "medium", "high", "xhigh"], "default": "medium"},
      "local": {"resident": false, "summary": "…"},
      "x_dockolate": {
        "lane": "main",
        "selectable": true,
        "exposed": true,
        "resident": true,
        "running": false,
        "group": "main",
        "port": 0,
        "mutex_with": ["<另一个互斥模型 id>"],
        "recipe": "<配方 id>"
      }
    }
  ]
}
```

`context_length` / `max_tokens` / `input_modalities` 与旧网关同形（客户端不必改）。
`x_dockolate` 是本层的补充：`selectable` 决定它该不该出现在**选单**里。

**顶层显示名（1.9.21）**：每条 `data[]` 新增 `name` 与 `display_name`（同值、非空），取自 registry 条目的统一口径
`displayLabel = display_name ?? title ?? summary ?? id`（nil 与空串都按无值回落；payload 与 GUI 模型目录共用同一计算）。
DSH `llm-pi-ai` 的模型发现读 `data[].id`、`data[].name` / `display_name`、`context_length` / `max_tokens`
（DSH 侧字段名为 `context_window` / `max_output_tokens`，按兼容别名识别）；`input_modalities` / `thinking` 仍照旧返回，
但 DSH 表单不消费这两个字段。

| 字段 | 类型 | 说明 |
|---|---|---|
| `name` | string | 模型显示名（非空）；回落规则 `display_name ?? title ?? summary ?? id` |
| `display_name` | string | 与 `name` 同值（两个键同时给，兼容不同客户端读取习惯） |

**两层契约（1.9.6）**：缺省只回 **selectable 子集**（main 车道）——通用客户端
（Hermes 的模型发现、DSH 的「Fetch available models」）拿到的就是干净选单；
`provider.catalog_scope: "exposed"` 恢复旧全量（main + aux 可发现）；
全量登记（含未 exposed 车道）只在 `/v1/hub/status`。

**密钥注入（1.9.6）**：转发面用目标端口登记的引擎 key（engines.json `apiKeys` >
`DOCKOLATE_KEY_<port>` > `DOCKOLATE_KEY`）**覆盖**客户端带来的 Authorization；
未登记 key 的端口原样透传。⇒ app 侧可以零 key、只填 baseURL。探测与转发同源。

### `POST /v1/chat/completions`（也接受 `/v1/completions`）

请求体按 OpenAI 契约；本层额外认：

- `model`：registry 里的模型 id 或它的任一别名；**未知名字回落默认模型**，
  响应头带 `X-Dockolate-Fallback: <默认模型 id>`。
- 思考档：`reasoning_effort`（`off|minimal|low|medium|high|xhigh`）或
  `reasoning: {effort: …}`；模型 id 后缀写法（`<id>-off` / `-high`）也认。
  落成引擎的 `chat_template_kwargs.enable_thinking` + `reasoning_effort`
  （映射表在 registry 的 `thinking.map`）。客户端自带 `chat_template_kwargs.enable_thinking`
  时**不覆盖**。
- `stream: true` ⇒ SSE 逐块转发（本层对客户端用 chunked，上游的分块由本层解码）。
- 模态：带图请求原样交给声明了原生视觉的引擎；没声明的照转（上游会报错，本层不猜）。

错误：`409 model_busy`（互斥模型还有在途请求，排不空）、`503`（拉起失败）、
`507`（内存不够，附「可用 / 需要 / 预留」三个数）。

### `POST /v1/audio/transcriptions`

multipart：`file`（必填）+ `model` + `language` + `task` + `word_timestamps`。
本层把文件落成临时文件、按引擎方言（`api.kind: whisper` → `POST /transcribe {"path": …}`）
取结果，再翻译成 OpenAI 响应（`{"text": …}`，verbose 时带 `segments` / `language`）。

### `POST /v1/images/generations`

```json
{"model": "<出图模型 id>", "prompt": "…", "size": "1280x704", "n": 1, "seed": 42,
 "negative_prompt": "…", "response_format": "url" }
```

返回：

```json
{"created": 0, "data": [{"url": "file:///…", "path": "/…"}],
 "x_dockolate": {"model": "…", "size": "1280x704", "seconds": 0, "log_tail": "…"}}
```

`response_format: "b64_json"` 时 `data[]` 里同时给 `b64_json`。
出图引擎不是 OpenAI 方言 ⇒ 走 `api.kind: script`（env 驱动一条命令，按 `out_dir` / `out_prefix` 找产出）。

### `POST /v1/video/generations`（别名 `/v1/videos/generations`）

JSON 同路径透传给视频引擎（`api.kind: passthrough`），`model` 会重写成引擎认的 id。
同步返回引擎响应。

### `GET /v1/hub/status`

供应商自述：`provider`（pid/端口/默认模型/swap 开关）、`models[]`（车道、在跑、在途、
最近一次 ensure、以及在跑模型的 `resident_gb` / `mapped_gb`）、`memory`（内存水位，见下）、
`running[]`、`strays[]`（端口在听但不是登记引擎的进程）。

`memory` 块（**应用拿这一个端点就不必再调 CLI**）：

```jsonc
"memory": {
  "total_gb": 0,               // 物理内存
  "used_gb": 0,                // 活动监视器式：应用 + 联动 + 压缩（超物理内存时去重）
  "free_gb": 0,                // total - used（未扣预留）
  "reserve_gb": 0,             // 给系统留的额度（registry.reserveGB）
  "available_gb": 0,           // ★ 闸门口径：total - max(wired, 模型驻留) - 压缩 - 预留
                               //   文件缓存算可回收，所以它比「活动监视器」大；hub 拉起/切换用的就是它
  "available_activity_gb": 0,   // 活动监视器口径：total - used - 预留（画水位条用这个）
  "reclaimable_gb": 0,         // 文件缓存（inactive/speculative），可被回收
  "pct": 0,                    // used / total * 100
  "deduped": false,            // 是否启用了去重口径（Metal 页同时算匿名页与 wired）
  "app_gb": 0, "wired_gb": 0, "compressed_gb": 0, "cached_gb": 0,
  "engines_resident_gb": 0,    // 已登记模型进程树 footprint 之和（不可回收）
  "engines_mapped_gb": 0,      // 这些进程树 RSS 超出 footprint 的部分（可回收）
  "engine_count": 0,
  "models": {"<模型 id>": {"resident_gb": 0, "mapped_gb": 0}},
  "formula": {"used_gb": "…", "available_gb": "…", "available_activity_gb": "…"}
}
```

⛔ 两个「可用」不要混用：要判断「还能不能再起一个模型」用 `available_gb`（与 hub 自己的闸门同一个数）；
要画百分比水位条用 `pct` / `available_activity_gb`。

## 入站鉴权（1.9.15 起）

Key 用 `--keys create` 建（见 CLI_API.md）；存储 = SHA256 hash + 前 10 字符 prefix + **明文**（`plaintext`，文件 0600、version 2；内部使用，GUI 与 CLI 持续显示完整 Key；`authenticate` 仍只比 hash）。
旧版没有明文的 Key：**从未用过**（`lastUsedAt` 为空）⇒ 加载时自动重签补明文；**已用过** ⇒ 不静默换钥，用 `--keys reissue <id>`（或 GUI「重签明文」）显式重签，旧 Key 立即失效。已吊销条目不动。

**传法**（两种都认，OpenAI 客户端习惯哪种都行）：

```
Authorization: Bearer ***
x-api-key: dk_xxx…
```

**判定规则**（按顺序）：

1. `GET /health` · `GET /healthz`：匿名放行（响应只有 status/pid，无敏感信息）。
2. 回环来源（`127.0.0.1` / `::1` / `localhost`）且 registry `provider.auth.loopback_no_auth=true`（默认）：
   - 没带 key，或带的不是 `dk_` 开头（现有本机客户端的 dummy token）⇒ 匿名放行，全量权限；
   - 带 `dk_` key ⇒ 严格认证：无效/已吊销 ⇒ 401；有效 ⇒ 按该 key 的 scope / 白名单 / allowSwap 走（想要隔离的回路客户端也能用）。
3. 非回环来源（或回环但 `loopback_no_auth=false`）：必须带有效 key，缺/错都 401。对端地址拿不到时从严按非回环处理。

**权限矩阵**：

| 路由 | inference key | admin key | 白名单 | allowSwap=false |
|---|---|---|---|---|
| `/health` · `/healthz` | 匿名可 | 匿名可 | — | — |
| `GET /v1/models`（含 `/models`） | ✅ 只列白名单内 | ✅ 同样过滤 | 过滤 data[] | — |
| `POST /v1/chat/completions` · `/v1/audio/*` · `/v1/images/*` · `/v1/video/*` | ✅ | ✅ | 白名单外 ⇒ 404 | 未就绪 ⇒ 409，不触发切换 |
| `GET /v1/hub/status` | ❌ 403 | ✅（全量，不受白名单过滤） | — | — |
| `POST /v1/hub/ensure` | ❌ 403 | ✅ | 白名单外 ⇒ 404 | ensure 是管理动作，不受约束 |

- 模型白名单对所有 key 生效（含 admin）：`["*"]` = 全部；否则按对外 id 精确匹配。
- **allowSwap 严格语义**：`allowSwap=false` 的 key 请求未就绪的模型 ⇒ 直接 409 `model_not_loaded`，
  hub 不做任何拉起/切换（远程 key 不该消耗本机内存预算）；想放开就发 `allowSwap=true` 的 key。
- 错误体一律 OpenAI 风格：`{"error":{"message":"…","type":"invalid_request_error","code":"…"}}`；
  code ∈ `invalid_api_key`（401）· `insufficient_scope`（403）· `model_not_found`（404）· `model_not_loaded`（409）。
  401 只回显 key 前缀（≤10 字符），不含完整 token / hash / 路径 / 端口。
- Key 吊销即时生效（mtime 缓存，不用重启中枢）；改 `provider.host` 需要重启中枢才生效
  （`snapshot()` 的 `bound_host`/`bound_port` 是生效值，与 registry 配置值并列可对照）。

## CLI

```bash
Dockolate --cli models  [--json]                 # 目录：车道 / 可选 / 运行中 / ctx
Dockolate --cli status  [--json]                 # 供应商自述 + 在途 + 最近 ensure + 未登记占用
Dockolate --cli chat    --prompt "…" [--model M] [--system S]
                           [--think off|low|medium|high] [--max-tokens N] [--stream] [--json]
Dockolate --cli asr     --file <音频> [--model M] [--language ar] [--json]
Dockolate --cli image   --prompt "…" [--size WxH] [--n 1] [--seed N] [--negative "…"] [--json]
Dockolate --cli video   --prompt "…" [--size WxH] [--frames N] [--steps N] [--json]
Dockolate --cli ensure  --model M                # 本地判定（会按需切换）
Dockolate --cli release --model M                # 卸载并等内存回收

Dockolate --keys list [--json]                   # Key 清单（含明文 plaintext；已吊销显示 —/空）
Dockolate --keys create <名字> [--scope inference|admin] [--models id1,id2|*] [--allow-swap]
Dockolate --keys reissue <id>                    # 重签明文（旧版已用过的 Key 用；旧 Key 立即失效）
Dockolate --keys revoke <id|prefix>              # 歧义 ⇒ 列候选 id，退出码 2
Dockolate --keys rename <id> <新名字>
```

- `--keys create` 成功时打印完整 Key，同时**明文落盘**（`provider-keys.json`，0600、version 2）；之后 `--keys list` 与 GUI 卡片常显完整明文。
- `--keys list` 文本多一列 `key`（明文；已吊销 `—`），`--keys list --json` 每条带 `"plaintext"`（已吊销为空串）。
- `--keys reissue <id>`：旧版已用过的 Key 没有明文可恢复（旧设计只存 hash），重签 = 发同 id 新 token，打印新明文并提示旧 Key 失效；找不到/已吊销退出码 3。
- Key 与 `--cli` / `--serve` 共用同一个存储（`provider-keys.json`，0600）；吊销即时生效，不用重启中枢。
- 明文存储属**内部使用**口径（2026-12-24 用户裁定）；⛔ 别把真实 Key 贴进日志 / 截图 / 公开材料。

- 端口取自 registry，可用 `--port=<端口>` 覆盖（例如验证时临时在别的端口起一个 hub）。
- 退出码：`0` 成功 · `2` 用法 · `3` hub 不可达 · `1` 上游失败。
- `--stream` 只对 `chat` 有效：内容逐块打到 stdout，思考内容走 stderr（可单独重定向）。

## 加一个新服务（不改代码）

在 `registry.json` 的 `models[]` 里加一条，声明它的方言：

```jsonc
{
  "id": "<对外 id>", "group": "<分组>", "lane": "aux", "exposed": true,
  "recipe": "<recipes[] 里的配方 id>", "port": 0,
  "api": {
    "kind": "chat | whisper | passthrough | script",
    "path": "<引擎侧路径>",                 // whisper / passthrough
    "ready_path": "/health",                // 就绪判据：HTTP 2xx（缺省只看端口可连）
    "command": ["<可执行文件>", "<参数…>"],  // script
    "env": {"PROMPT": "$prompt", "W": "$w", "H": "$h", "SEED": "$seed", "PREFIX": "$prefix"},
    "out_dir": "<产出目录>", "out_prefix": "$prefix", "timeout": 900
  }
}
```

`script` 的 `$变量`：`$prompt $negative $size $w $h $n $seed $prefix $out_dir $model`。
