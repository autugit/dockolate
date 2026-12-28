# Dockolate 管理 API（给用户的 AI / 脚本用）

一次调用一个 JSON 请求，一行 JSON 回答。**不依赖 GUI 是否在跑**，也不碰程序本体。

```bash
DOCKOLATE=/Applications/Dockolate.app/Contents/MacOS/Dockolate   # 系统版
# 开发版：./build/Dockolate.app/Contents/MacOS/Dockolate

$DOCKOLATE --api '{"op":"help"}'
$DOCKOLATE --api @request.json      # 从文件读
echo '{"op":"status"}' | $DOCKOLATE --api -   # 从 stdin 读
```

- 回答恒为 JSON 对象，含 `ok`（true/false）；失败时还有 `code` 与 `message`。
- 退出码：`0` 成功 ｜ `2` 用法/请求格式错 ｜ `3` 找不到 ｜ `4` 校验失败 ｜ `5` 冲突（端口占用 / 正在跑 / 内存不够）。
- 状态目录：`~/Library/Application Support/Dockolate/`（可用环境变量 `DOCKOLATE_SUPPORT_DIR` 覆盖，测试用）。
- 程序本体（`.app`）与状态分离：API 只读写状态目录。系统版装在 `/Applications`、`root:wheel` 只读，
  升级只能整体替换（见文末）。

---

## op 一览

| op | 作用 |
|---|---|
| `help` | 列出支持的 op |
| `status` | 内存 / 在跑模型 / 中枢状态 |
| `model.list` | 列配方（含 running / pid / rssGB） |
| `model.get` | 单条配方 |
| `model.add` | **添加模型并配置启动/停止命令** |
| `model.update` | 改字段（id 不可改） |
| `model.remove` | 删配方（默认不删权重；正在跑要 `stop:true`） |
| `model.launch` | 按配方拉起，可选等端口就绪 |
| `model.stop` | 按配方的 stop 停；没 stop 要 `force:true` |
| `config.get` / `config.set` | `reserveGB` / `scanDirs` |
| `provider.set` | 改中枢绑定地址 `provider.host`（仅 127.0.0.1 / 0.0.0.0 / 合法 IPv4；重启中枢后生效） |
| `workgroup.list` / `.add` / `.remove` | 工作组 |
| `doctor` | 完整性 + 配置 + LaunchAgent + 中枢自检 |

---

## 1. 添加一个模型（最常见）

```bash
$DOCKOLATE --api '{
  "op": "model.add",
  "model": {
    "id": "my-chat-model",
    "title": "My-Chat-Model-27B 无审查",
    "engine": "MyEngine",
    "port": 12345,
    "path": "~/models/My-Chat-Model-27B-4bit",
    "category": "chat",
    "estMemGB": 26.0,
    "start": "~/bin/launch-splash.sh start",
    "stop":  "~/bin/launch-splash.sh stop",
    "log":   "~/Library/Logs/splash/server.log",
    "readyTimeoutSec": 180
  }
}'
```

回答：

```json
{"ok": true, "id": "my-chat-model",
 "model_entry": {"written": true, "id": "My-Chat-Model-27B", "mutex_with": ["另一个 main 模型"]},
 "warnings": [], "count": 7, "path": "…/registry.json"}
```

**一步登记（1.9.6）**：`model.add` 缺省**连带写对外 `models[]` 条目**——
配方（启停单元）+ 对外条目（选单可见性）一条命令完成：

| 字段 | 缺省 | 说明 |
|---|---|---|
| `expose` | `true` | `false` = 只写配方（旧行为） |
| `entry` | `{}` | 覆盖/补充条目字段：`id`（对外名）/ `upstream_model`（引擎侧 id）/ `context_window` / `max_tokens` / `input` / `thinking` / `aliases` / `title` / `lane` 等 |

派生条目的口径：category `chat`（或缺省）→ `group: "main"` + 与其它 exposed 的 main 组模型
**双向互斥**（对方的 `mutex_with` 里也写上新条目）；其余 category → `group = category`
（aux 车道，不进选单）。缺省 `exposed: true` / `resident: false` / `priority: 0`。
该配方已有条目 → 跳过并在 `model_entry.note` 说明。缺 `upstream_model` /
`context_window` → 出警告（引擎侧 id 与上下文窗口，选单读得到才好用）。

**客户端接入（1.9.21）**：对外接入二级页一屏取齐 `Base URL`（含 `/v1`）、`API 协议` = `openai-completions`、Key 区、
`模型目录`（显示名 / ID / 上下文与最大输出双读数 / 复制 ID）；`GET /v1/models` 每条 `data[]` 顶层带
`name` / `display_name` = `display_name ?? title ?? summary ?? id`（与模型目录同源；DSH 发现读这两个键）。

字段规则（`model.add` / `model.update` 同一套）：

| 字段 | 必填 | 说明 |
|---|---|---|
| `id` | 否（自动生成） | 字母/数字/`._-`，≤64；**创建后不可改** |
| `title` | ✅ | 界面显示名 |
| `start` | ✅（`kind=service` 可省） | 字符串（走 `bash -lc`）或 argv 数组 |
| `stop` | 否 | 字符串或 argv；**不填就停不了**（除非 `force:true` 强杀端口） |
| `port` | 否 | 1…65535，**不能与其它配方重复** |
| `engine` | 否 | 展示 + 进程识别用 |
| `path` | 否 | 权重路径（`~` 会展开）；现在不存在只警告 |
| `category` | 否 | chat / image / video / audio / embedding / service / part |
| `estMemGB` | 否 | 拉起前的内存预检（超过可用内存会拒绝拉起） |
| `metrics` / `media` | 否 | `text`（默认）/ `comfyui` / `mlxserve` |
| `readyTimeoutSec` | 否 | `launch` 等端口的上限，默认 180 |

**安全边界**：`model.remove` 只删配方，**不动权重文件**；每次写 `registry.json` 前都会备份
`registry.json.bak.<时间戳>`（保留最近 5 份）。

## 2. 删模型

```bash
# 没在跑
$DOCKOLATE --api '{"op":"model.remove","id":"my-chat-model"}'
# 在跑：一起停（会先跑 stop，再删配方）
$DOCKOLATE --api '{"op":"model.remove","id":"my-chat-model","stop":true}'
```

## 3. 改配置

```bash
$DOCKOLATE --api '{"op":"config.get"}'
$DOCKOLATE --api '{"op":"config.set","config":{"reserveGB":8,"scanDirs":["~/models","/Volumes/models"]}}'
```

### 3.1 改中枢绑定地址（provider.set）

```bash
$DOCKOLATE --api '{"op":"provider.set","provider":{"host":"0.0.0.0"}}'
# → {"ok":true,"provider":{"host":"0.0.0.0",…},"restart_required":true,…}
```

- 只动 `provider.host` 一个键，registry 其余内容（含未知键）原样保留；写前自动备份。
- 仅接受 `127.0.0.1` / `0.0.0.0` / 合法 IPv4 字面量；其它值拒绝（退出码 4）。
- **写完要重启中枢服务才生效**（hub 不托管引擎，重启不动在跑模型）；
  生效与否看 `--provider-status` 的 `bound_host`/`bound_port`（生效值）与 `provider.host`（配置值）是否一致。

### 3.2 对外接入 Key（--keys）

```bash
$DOCKOLATE --keys create "某客户端" --scope inference --models "*"     # 打印完整 Key 并明文落盘
$DOCKOLATE --keys list [--json]                                        # 明文常显（文本 key 列 / JSON plaintext；已吊销 —/空）
$DOCKOLATE --keys reissue <id>                                         # 重签明文（旧版已用过的 Key 用；旧 Key 立即失效）
$DOCKOLATE --keys revoke <id|prefix>                                   # 歧义 ⇒ 列候选 id，退出码 2
$DOCKOLATE --keys rename <id> <新名字>
```

存储 `provider-keys.json`（0600，原子写 + 备份，`version: 2`）：每条存 SHA256 hash + 前 10 字符前缀 + **明文 `plaintext`**
（内部使用，方便为主 —— 2026-12-24 用户裁定；GUI 卡片与 `--keys list` 持续显示完整 Key，不再有「只显示一次」的弹窗）。
`authenticate` 仍只比 hash。吊销即时生效（中枢 mtime 缓存，不用重启）。
旧版（version 1，无明文）活跃 Key：从未用过（`lastUsedAt` 为空）⇒ 加载时自动重签补明文；已用过 ⇒ 不静默换钥，
用 `--keys reissue <id>` / GUI「重签明文」显式重签；已吊销条目不动。入站鉴权规则见 `docs/API.md`「入站鉴权」。

## 4. 拉起 / 停止

```bash
$DOCKOLATE --api '{"op":"model.launch","id":"my-chat-model","wait":true}'
# → {"ok":true,"id":…,"pid":12345,"ready":true,"log":"…"}

$DOCKOLATE --api '{"op":"model.stop","id":"my-chat-model"}'
$DOCKOLATE --api '{"op":"model.stop","id":"my-chat-model","force":true}'   # 没配 stop 时
```

`launch` 会做和界面一样的内存预检：`estMemGB > 可用内存` 时直接拒绝（`code:"busy"`），
确实要硬上就传 `"force":true`。

## 5. 看状态

```bash
$DOCKOLATE --api '{"op":"status"}'
```
```json
{"ok":true,
 "memory":{"totalGB":96,"usedGB":42.1,"reserveGB":6,"freeGB":47.9},
 "recipes":7,
 "running":[{"id":"my-chat-model","title":"My-Chat-Model-27B 无审查","port": 12345,"pid":12345,"rssGB":17.2}],
 "hub":{"stateAgeSec":3.2,"policies":4},
 "stateDir":"/Users/…/Library/Application Support/Dockolate"}
```

## 6. 工作组

```bash
$DOCKOLATE --api '{"op":"workgroup.add","name":"出片","members":["comfy","h3"]}'
$DOCKOLATE --api '{"op":"workgroup.list"}'
$DOCKOLATE --api '{"op":"workgroup.remove","name":"出片"}'
```

## 7. 自检

```bash
$DOCKOLATE --api '{"op":"doctor"}'
$DOCKOLATE --doctor --text        # 人能读的版本
```

检查项：`bundle.manifest`（资源哈希）、`bundle.signature`（`codesign --verify --deep --strict`）、
`bundle.location`（当前用户是否可写程序本体）、`state`（配置是否有语义警告）、
`launchagents`（GUI 与中枢是否已加载）、`hub`（中枢状态新鲜度）。

---

## 错误码

| `code` | 含义 |
|---|---|
| `usage` | 请求不是合法 JSON / 缺 op / 缺参数 |
| `invalid` | 字段校验失败（端口越界、id 非法、缺 start…） |
| `notfound` | id / 工作组不存在 |
| `conflict` | id 已存在 |
| `busy` | 端口占用 / 正在跑 / 可用内存不够 |
| `io` | 文件读写失败（含 registry 不是合法 JSON——此时**拒绝改动**） |

`warnings` 数组永远存在（可能为空）：路径暂时不存在、类别不认识这类「能加但不完美」的情况只警告不拒绝。

---

## 程序本体与升级

| 位置 | 谁拥有 | 用途 |
|---|---|---|
| `/Applications/Dockolate.app` | `root:wheel`，只读 | 唯一安装版（GUI + 中枢同一个 app；AI 改不动） |

- 单 app（G371）：中枢（`--serve` / `--hub`）就在 `Dockolate.app` 里，不再有独立的 `DockolateHub.app`，也不再装 `~/Applications` 开发副本。
- 构建 / 增量更新：`./build.sh && bash tools/install-system.command`（要输管理员密码）。更新是**原地增量**：逐文件 SHA-256 比较，只替换变化/新增的文件，同一个 bundle 路径与 bundle id；LaunchAgent 内容不变就不重写，无变化不重签不重启。
- 回滚：`./build.sh --rollback` 找到最近快照，`bash tools/install-system.command --src "<快照.app>"` 走同一条增量通道回滚。
- 程序本体被改过时：启动会弹提示，`--doctor` 会列出是哪个文件；重装即可恢复。
