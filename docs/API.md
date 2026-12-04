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

## CLI

```bash
DockolateHub --cli models  [--json]                 # 目录：车道 / 可选 / 运行中 / ctx
DockolateHub --cli status  [--json]                 # 供应商自述 + 在途 + 最近 ensure + 未登记占用
DockolateHub --cli chat    --prompt "…" [--model M] [--system S]
                           [--think off|low|medium|high] [--max-tokens N] [--stream] [--json]
DockolateHub --cli asr     --file <音频> [--model M] [--language ar] [--json]
DockolateHub --cli image   --prompt "…" [--size WxH] [--n 1] [--seed N] [--negative "…"] [--json]
DockolateHub --cli video   --prompt "…" [--size WxH] [--frames N] [--steps N] [--json]
DockolateHub --cli ensure  --model M                # 本地判定（会按需切换）
DockolateHub --cli release --model M                # 卸载并等内存回收
```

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
