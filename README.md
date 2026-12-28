# Dockolate

[![Release](https://img.shields.io/github/v/release/autugit/dockolate?display_name=tag)](https://github.com/autugit/dockolate/releases/latest)
[![Website](https://img.shields.io/badge/website-autugit.github.io%2Fdockolate-e0b040)](https://autugit.github.io/dockolate/)
[![License: MIT](https://img.shields.io/github/license/autugit/dockolate)](LICENSE)
[![Platform](https://img.shields.io/badge/macOS-13%2B-blue)](https://github.com/autugit/dockolate)
[![Stars](https://img.shields.io/github/stars/autugit/dockolate)](https://github.com/autugit/dockolate/stargazers)
[![Language](https://img.shields.io/github/languages/top/autugit/dockolate)](https://github.com/autugit/dockolate)

**A chocolate bar in your Dock — water-level gauge for CPU / GPU / memory, plus a live inventory of the local AI models actually loaded in RAM.**

<p align="center">
  <img src="docs/img/dock-icon.png" width="140" alt="Dock icon: four cells, C / G / M / Z water levels">
  <img src="docs/img/window.png" width="345" alt="Home page: system overview, memory breakdown, local AI models, top processes">
  <img src="docs/img/manager.png" width="345" alt="AI manager page: runtime metrics per model, local model manager with colour-coded fit, workgroups">
</p>

No Electron. No dependencies. One `swiftc` invocation. ~2% CPU, ~96 MB RSS.

```
┌────────┬────────┐
│   C    │   G    │   C = CPU      G = GPU
│  ▓▓░░  │  ▓░░░  │
├────────┼────────┤
│   M    │   Z    │   M = memory used    Z = compressed + swapped
│  ▓▓▓░  │  ▓▓▓▓  │   blue → green → yellow → red as it climbs
└────────┴────────┘
```

Click the Dock icon for a card-based window with two pages.

**Home**

- **Local AI models in memory** — sorted by footprint, each line tagged
  **running / loaded-idle / failed**, plus what's downloaded but not loaded;
- Top 3 processes by **CPU**, **GPU** (per-process, no `sudo`), and **memory**;
- Memory breakdown (app / wired / compressed / cached / free) and swap usage.

**AI manager**

- **Runtime, per model** — uptime since this load, average **prefill** and
  **decode** tokens/s, request count, tokens in/out, average TTFT. Read from the
  engine itself: its JSON `/metrics`, Prometheus `/metrics`
  (llama.cpp / vLLM / SGLang / TGI), or the engine log — and shown as "—"
  when there is no honest source.
  **Image and video engines have no prefill or decode stage**, so they report
  what actually matters instead: how many images / clips this session produced,
  how long each one took, and how long the current one has been running (plus
  step progress for video). ComfyUI is read from `/queue` + `/history` (engine
  timestamps); H3 / mlx-serve from its log. Rounds that finished before the
  window opened are still counted, but their duration is marked "not observed"
  instead of being guessed.
- **Local model manager** — every weight found on disk, grouped by kind
  (chat / image / video / audio / embedding / parts), with an estimated memory
  need and a colour telling you whether the *currently free* memory can fit it:
  green (comfortable), amber (tight), red (won't fit). Launch or unload from
  here through small recipes (below).
- **Memory pool bar** — one horizontal gauge for physical RAM: system / other apps /
  compressed / reserved / each model's resident part / free. Swap that spilled out is
  drawn **outside** the bar, so the segments inside always add up to physical memory.
  A model whose weights are only partly resident grows **above the waterline**: the
  protruding part is mmap'd to SSD, not "missing memory". A dashed line marks the GPU
  working-set limit, which on Apple silicon is tighter than RAM.
- **Policy badges** — each card shows the scheduling contract from `registry.json`
  (resident / auto-start / restart-on-crash / mutex / exposed / group), listing only
  what differs from the default so it stays readable in a narrow card.
- **Admission before launch** — Launch asks the hub first. If the target mutexes with
  something already loaded you get the blocker by name and an explicit *switch over*
  choice, instead of a silent eviction.
- **Adaptive cards** — the manager is a card grid, not a list: 3 / 2 / 1 columns as the
  window narrows, down to one card per row at ~420 pt.

### The local model hub

`registry.json` is the single source of truth: launch recipes and per-model scheduling
policy in one file. Two small entry points read it:

| command | what it does |
|---|---|
| `Dockolate --ensure=<model> [--json]` | may this model be started right now? exit 0 = yes, 4 = blocked (prints the blockers), 5 = undecidable, 6 = switch failed |
| `Dockolate --hub-status` | print the last hub sample and how stale it is |

The background sampler is the **same app bundle** (`Dockolate.app`, started with `--hub`
by a LaunchAgent). It never creates an `NSApplication`, so macOS does not register it
as a running app instance and a Dock click always reaches the GUI. It only samples; it
never supervises engines, so restarting or killing it cannot touch a model that is running.

The GUI writes the same state file when the hub is stale (>10 s), so the two never fight
over it, and the manager header tells you which one is writing
(`中枢：运行中（后台 / 界面兜底…）`).

### Model manager recipes (optional)

Auto-detection launches nothing by itself. To let the manager start/stop a
model, describe how in
`~/Library/Application Support/Dockolate/launchers.json`:

```json
{
  "reserveGB": 6,
  "scanDirs": ["~/my-models"],
  "recipes": [
    {
      "id": "my-chat-model",
      "title": "My chat model",
      "engine": "MyEngine",
      "modelPatterns": ["My-Chat-Model-27B"],
      "path": "~/my-models/My-Chat-Model-27B-4bit",
      "port": 12345,
      "category": "chat",
      "estMemGB": 26,
      "start": "~/bin/launch-my-model.sh start",
      "stop":  "~/bin/launch-my-model.sh stop",
      "log": "~/Library/Logs/my-model/server.log",
      "metrics": "splash",
      "readyTimeoutSec": 240
    }
  ]
}
```

`start` / `stop` accept a shell string or an argv array. A start command may be a
long-running server (llama.cpp, ComfyUI): readiness is judged by the port, not
by the command exiting. Ollama (`keep_alive`) and LM Studio (`lms`) work without
any recipe. Workgroups live in `workgroups.json` next to it.

Colour rule: `estimate ≤ available × 85%` green · `≤ available` amber · above red,
where `available = physical − used − reserveGB`. The estimate is
weights-on-disk + a per-kind overhead, replaced by the observed peak once the
model has actually run on this machine.

## Why another system monitor

Most macOS monitors live in the menu bar; Dock icons are barely used because
they can only be replaced with a bitmap. The Dock is always visible, so four
water-level cells answer "is this machine under pressure?" from across the
room, without opening anything.

Three things here are uncommon in existing tools:

1. **Dock icon as a gauge** — four cells, no digits, colour-coded levels.
2. **Per-process GPU without root** — sums `accumulatedGPUTime` across
   `AGXDeviceUserClient` instances from `ioreg`, instead of parsing
   `powermetrics` (which needs admin rights and a password prompt).
3. **Local AI model inventory** — which models are resident right now, how much
   RAM each holds, and whether it is actually computing. Works with Ollama,
   LM Studio, llama.cpp, vLLM, MLX/oMLX, ComfyUI, A1111/Forge, Draw Things,
   Fooocus, InvokeAI, KoboldCpp and any OpenAI-compatible server.

## Install

```bash
git clone https://github.com/autugit/dockolate.git && cd dockolate
./build.sh && bash tools/install-system.command   # build → incremental in-place update of /Applications/Dockolate.app → LaunchAgents
```

Uninstall: `bash tools/uninstall-system.command`

Build only (no install): `./build.sh` → `build/Dockolate.app`

One app only: the GUI and the local-model hub / provider (`--serve`, `--hub`, `--cli`)
are the same binary inside `Dockolate.app`. Updates are **incremental in place** —
only files whose SHA-256 changed are replaced, the bundle path and bundle id stay the
same, and the LaunchAgents are only rewritten when their contents change.

Requires macOS 13+ and the Xcode command line tools. The build targets Apple
Silicon; for Intel change `-target arm64-apple-macosx13.0` in `build.sh` to
`x86_64-apple-macosx13.0`.

The app is ad-hoc signed, not notarized — the first launch needs
right-click → Open, or `xattr -d com.apple.quarantine /path/to/Dockolate.app`.

## Two display surfaces, each optional

Bottom-left of the window: **Dock icon readout** and **menu bar readout** are
independent checkboxes; both choices persist in `UserDefaults`.

| Dock icon | Menu bar | Result |
|---|---|---|
| on | off | gauge only (default) |
| off | on | compact `C12 G40 M63` text in the menu bar |
| on | on | both |
| off | off | window only — the app keeps sampling, nothing is drawn |

The menu bar readout is a compact, colour-coded `C` / `G` / `M` + number, the
same letter-number pairing as the Dock cells.

## Supported local engines

**Ports are discovered, not assumed.** Dockolate first looks at which ports the
identified model processes actually listen on, so a server you moved to a custom
port is still found. A small built-in default table is only a fallback for the
case where a process cannot be identified; anything else can be declared in
`engines.json`. Nothing in the list below is a requirement.

| Engine | How the model name is obtained |
|---|---|
| **Ollama** | `GET /api/ps` (running) + `GET /api/tags` (downloaded → "not loaded" list) |
| **LM Studio** | `GET /api/v0/models`, `state == "loaded"` |
| **Engines that report per-model state in `GET /v1/models`** (e.g. **mlx-serve**) | per-entry `state` / `loaded` / `bytes_resident` → running / loading / not loaded |
| **llama.cpp / llamafile / KoboldCpp** | `GET /v1/models`, `--model` argv fallback |
| **vLLM / SGLang / TGI / TensorRT-LLM / LocalAI / TabbyAPI / LiteLLM / OpenLLM / FastChat / Xinference** | `GET /v1/models` |
| **MLX family (Splash / oMLX / MTPLX / mlx-serve / mlx_lm.server / mlx_vlm.server, etc.)** | `GET /v1/models`, argv fallback |
| **Jan / GPT4All / Docker Model Runner / text-generation-webui** | `GET /v1/models` or process fingerprint |
| **ComfyUI** | `GET /queue` → `GET /history` → `ckpt_name` / `unet_name` |
| **A1111 / Forge / reForge / SD.Next / Draw Things** | `GET /sdapi/v1/options` → `sd_model_checkpoint` |
| **Fooocus / InvokeAI / SwarmUI / DiffusionBee / Amuse / mflux** | `/v1/models` or process fingerprint |
| **Video: Wan / MiniMax / HunyuanVideo / LTX-Video / CogVideo** | process fingerprint + `phys_footprint` |
| **Speech: Whisper / Kokoro / Coqui / ChatTTS / Piper / XTTS** | process fingerprint + `phys_footprint` |
| **In-app models (Draw Things, LM Studio desktop)** | process fingerprint + `phys_footprint` |

The list lives in three tables in `src/EngineProbe.swift`: `kindHints` (process
keywords → engine name), `quickHints` (cheap pre-filter for whether a process is worth
deep-scanning) and `knownEngines` (port fallback when a process cannot be identified).
Adding an engine is one line in `kindHints`; the detection logic does not change.
Custom ports go in `engines.json`.

Some engines run as **two processes** — a small parent that serves HTTP and a child
that holds the weights and does all the GPU work (某 MLX 引擎: a small Python parent
plus a multi-GB `serve-native` child). Memory and the "is it computing" decision are
aggregated over the **whole process tree**, so the row never reports just the parent.

Any OpenAI-compatible server on a port you declare is probed the same way.

`GET /v1/models` is consulted **before** the Ollama endpoints whenever its entries carry
per-model state. Plenty of servers speak a partial Ollama API while keeping real state
elsewhere, and their `/api/ps` only ever lists *fully resident* models — reading that
first made a model that was still loading (or one an engine loads on demand) look absent.
Ollama's own `/v1/models` has no state fields, so Ollama still goes through `/api/ps`.

### Which version is this, really?

Names lie, headers do not. For every weight tree it can find, Dockolate reads the header:
GGUF key/value pairs (`general.architecture`, `general.name`, `general.size_label`), the
safetensors JSON header, and `config.json` (`architectures`, `quantization{bits, group_size}`).
That is how it separates **quantizations of the same family** and tells a **main weight** from a
**draft head (MTP)**, a **vision projector (mmproj)**, a **LoRA**, a **VAE** and a **text encoder**.

Disk usage is de-duplicated by **inode**, so hard-linked copies and Hugging Face snapshot symlinks
count once.

### What is on disk but not loaded

A registry of what is running is not a registry of what you have. The **本机模型清单** window
(menu ⌘I) reconciles three sources — what each engine reports, what the headers say, and what is on
disk — and lists weights **no engine has registered** as 在盘未登记.

It scans known stores (Hugging Face cache, Ollama, LM Studio, ComfyUI model directories), whatever
you put in `engines.json`, and **the directories a running engine declared in its own argv**
(`--model-dir` / `--model-path` / `--model`). There is no full-disk scan: it would be slow and none
of its business.

### Teaching it a new engine without a new release

Detection is split so that everything that is **pure data** can be extended on disk:

`resources/adapters.json` (shipped) and `~/Library/Application Support/Dockolate/adapters.json`
(override, same schema, merged on top) carry `processHints`, `ports`, `states` (raw engine state
strings → resident / loading / failed / absent), `roles` (draft head / projector / LoRA / VAE / text
encoder) and `probePaths`. A malformed file is a warning, never a crash.

```bash
Dockolate --check-adapters        # which sources loaded, how many entries, any warnings
Dockolate --self-test-manager     # classification / estimates / colour rules / recipes / metric parsing
Dockolate --mgmt-list             # the model-manager catalogue as text (ids, category, estimate, state)
Dockolate --mgmt-action=launch:<id>   # run one launch/stop through the same code path the buttons use
Dockolate --shot-manager=/tmp/ai.png  # off-screen render of the AI manager page
```

So a new engine, or a new state string from an upgraded engine, can be supported by adding a few
lines of JSON — no rebuild, no release.

### Pre-release self-check

```bash
bash tests/verify_all.sh         # engine + identity/inventory + adapters + manager suites, plus a clean-HOME smoke run
```

Writes `tests/last_report.json`. The clean-HOME pass proves the app behaves with **no models, no
config, no cache** (empty inventory, graceful no-engine result, both windows still render). It does
not stand in for testing on another machine's macOS version or engine mix — that is listed as a gap.

### Status meanings

| Label | Meaning |
|---|---|
| **running** | process alive, port answering, **and** it computed something in the last 12 s (CPU or GPU time increased) |
| **loaded-idle** | weights are resident and the port answers, but nothing is computing |
| **loading** | the engine reports the weights as loading — they are on their way into memory and it cannot serve requests yet |
| **failed** | the process holds a port that no longer answers, or the engine reports the model as errored |
| **unconfirmed** | the engine answered but the payload does not match a known shape, or there is not enough evidence to claim either way — the tooltip says what was observed |
| **not loaded** | downloaded but not resident — listed separately, holds no RAM |

Detection is **scored, not first-match**: every known shape is collected and the richest answer
wins (per-model state > resident bytes > disk/quantization fields > a bare id list > an empty
array), because that is the only way a server that is only half-compatible with another engine's
API keeps its real state. Any negative conclusion ("nothing is loaded") needs **two independent**
negatives; with fewer evidence the row is marked *unconfirmed* rather than asserted. Payload
state strings the app does not know are shown verbatim.

Memory is `ri_phys_footprint` (Activity Monitor's "Memory" column), not RSS:
RSS can under-report by an order of magnitude for mmap-heavy models
(measured: a ComfyUI-style engine shows tens of MB via `ps` and tens of GB via `phys_footprint` — three orders of magnitude apart).

## Configuration (optional)

Zero config works. To reach engines elsewhere or behind an API key, create
`~/Library/Application Support/Dockolate/engines.json`:

```json
{
  "extraPorts": [12345],
  "apiKeys": { "12345": "sk-your-key" }
}
```

Keys may also come from the environment: `DOCKOLATE_KEY_<port>`, or a global
`DOCKOLATE_KEY`. Engines that require auth answer 401 without a key — Dockolate
then shows the engine name and port instead of a model name, and never guesses.

## Diagnostics (no GUI, no screen-recording permission)

```bash
./build/Dockolate.app/Contents/MacOS/Dockolate --dump --out=/tmp   # one sample + icon PNG
./build/Dockolate.app/Contents/MacOS/Dockolate --dump --mock=8,16,35,88 --out=/tmp
./build/Dockolate.app/Contents/MacOS/Dockolate --procs             # top-3 process lists
./build/Dockolate.app/Contents/MacOS/Dockolate --engines           # engine probe report
./build/Dockolate.app/Contents/MacOS/Dockolate --engines --ports=9000,9001
./build/Dockolate.app/Contents/MacOS/Dockolate --shot-panel=/tmp/panel.png   # main window → PNG (in-process)
./build/Dockolate.app/Contents/MacOS/Dockolate --shot-panel=/tmp/panel.png --demo-models
./build/Dockolate.app/Contents/MacOS/Dockolate --probe=<port>      # payload shapes + candidate scores
./build/Dockolate.app/Contents/MacOS/Dockolate --identify=<path>   # what a weight tree actually is
./build/Dockolate.app/Contents/MacOS/Dockolate --inventory [--json] [--dirs=a:b]
./build/Dockolate.app/Contents/MacOS/Dockolate --shot-inventory=/tmp/inv.png [--demo-inventory]
./build/Dockolate.app/Contents/MacOS/Dockolate --discovery-report=/tmp/report.json   # redacted
bash tests/verify.sh && bash tests/verify_identity.sh              # regression suites
```

`--shot-panel` renders the window with `cacheDisplay` inside the process, so it works on
machines that never granted screen-recording permission; `--demo-models` swaps in a
snapshot covering running / loading / idle / failed so every state can be reviewed.

## How it works

| Metric | API |
|---|---|
| CPU | `host_processor_info(PROCESSOR_CPU_LOAD_INFO)` delta across all cores |
| Memory used | `internal + wired + compressor` pages, real page size from `host_page_size()` |
| GPU | Σ `accumulatedGPUTime` over `AGXDeviceUserClient` instances ÷ wall clock |
| Per-process memory | `proc_pid_rusage` → `ri_phys_footprint` |
| Listening ports | `proc_pidinfo(PROC_PIDLISTFDS)` + `proc_pidfdinfo(PROC_PIDFDSOCKETINFO)` |
| Process argv | `sysctl(KERN_PROCARGS2)` |

No root, no private entitlements, no telemetry, no network access beyond
`127.0.0.1`.

### Pitfalls baked into the code

- macOS 27's kernel `struct socket_info` is 24 bytes larger than the SDK header
  (792 vs 768). Casting the result to the SDK struct silently yields garbage
  (`soi_kind == 0`); the code compensates with the returned byte count and reads
  fields by byte offset.
- `URLSession` honours the system HTTP proxy, so requests to `127.0.0.1` can
  fail behind a proxy. All local HTTP here uses raw sockets.
- The model-list window height must be computed from a base frame, never
  `height -= delta`, or repeated row-count changes shrink the window to nothing.
- A LaunchAgent plus a user `open` starts two instances fighting over the Dock
  icon; the later one activates the earlier and exits.

## Privacy

Everything is read locally. Nothing is transmitted, collected or logged.

## Common questions

**How do I watch GPU usage on a Mac without `sudo`?**
Dockolate sums `accumulatedGPUTime` over every `AGXDeviceUserClient` instance
from `ioreg`, instead of calling `powermetrics` — so it never prompts for a
password. Total GPU load is on the Dock icon; the top 3 processes by GPU are in
the window.

**How do I see which local AI models are loaded in RAM right now?**
Open the window. Every identified model server is listed with the memory it
actually holds (`ri_phys_footprint`, the Activity Monitor figure), tagged
`running` / `loaded-idle` / `loading` / `failed` — plus what Ollama or LM Studio have
downloaded but not loaded.

**Is this a menu bar app or a Dock app?**
Both, independently: the Dock icon is the gauge (default on); the menu bar
readout — compact `C12 G40 M63` — is an optional checkbox. With both off you get
a plain window.

**Does it run on Apple Silicon or Intel?**
The build targets `arm64-apple-macosx13.0`. For Intel, change that one target in
`build.sh` to `x86_64-apple-macosx13.0`; nothing else is architecture-specific.

**Does it need root, admin rights, or screen-recording permission?**
No. Everything comes from public APIs — `host_statistics64`,
`host_processor_info`, `proc_pid_rusage`, `proc_pidinfo`, `ioreg`. No privileged
helper, no entitlement, no permission prompt.

**Does any data leave the machine?**
No. HTTP requests only ever go to `127.0.0.1`; there is no telemetry and no
update check.

**A model server on a custom port is not detected.**
Ports are discovered from the ports the identified processes actually listen on.
If a process cannot be identified, declare the port in
`~/Library/Application Support/Dockolate/engines.json` as `{"extraPorts": [12345]}`.

**How is this different from iStat Menus, Stats, or Activity Monitor?**
Those report into the menu bar or a window. Dockolate's premise is that the Dock
is always on screen, so four water-level cells answer "is this machine under
pressure?" from across the room — and it is the only one of the three that
inventories the local AI models actually resident in RAM.

**Why "Dockolate"?**
It sits in the Dock, and the 2×2 icon looks like a scored bar of chocolate.

## Authors

Built by **Autumemory** together with **Hermes** (agent) and **DeepSeek v4.1 flash** (model).
The design decisions, the code, the measurements and these documents came out of that collaboration.

## License

MIT — see [LICENSE](LICENSE).

中文说明见 [README.zh-CN.md](README.zh-CN.md)。

## 给 AI 用的管理接口

```bash
Dockolate --api '{"op":"help"}'                                    # 全部 op
Dockolate --api '{"op":"model.add","model":{…}}'                   # 添加模型并配好启停
Dockolate --api '{"op":"status"}'                                  # 内存 + 在跑的模型
Dockolate --doctor                                                # 完整性/配置/守护自检
```

契约与字段说明见 [`docs/CLI_API.md`](docs/CLI_API.md)；发布版安装（`/Applications`，root 只读）
见 `tools/install-system.command`。

## 图标

2×2 巧克力板**顶满整个图标**（无背景留边），四格各刻一个字母 **C / G / M / Z**，左上角融化淋面从图标边缘流下；
小尺寸 ≤32 px：四格 + **左上角一格点亮**。
- **顶满 + 自带圆角**：源图直接按 macOS 图标规范出图（正方形、圆角方形本体、外轮廓一圈内收倒角），并且把一张「标准形状参考图」一起喂给模型（`build/icon/redraw/shape-ref.png` 的做法）；`--trim` 只负责把本体从白底上抠出来、对齐到 1024，不再程序化加倒角——模型画的倒角和我们的假倒角会打架。
- **超椭圆遮罩**：macOS 图标本体是 squircle（|x|^n+|y|^n=1，n≈5），不是圆角矩形；`squircle_mask()` 按参数方程采样成多边形再超采样，四角才「饱满连续」，普通圆角矩形会显得略方。
- **抠图去白边**：白底出图的边缘常有 1~3 px 近白描边和很淡的投影，`trim_to_body()` 会向内收到不再发白为止，并用较小的一条边取正方形，宁可少几像素也不把白底带进来。
- **程序化倒角仍在**（`apply_chamfer()`，圆角矩形 SDF + 法线光照），只在不出图、直接拿旧素材走 `--crop` 时才用；`--trim` 这条路不用它。
生成命令（源图在 `resources/`，`build.sh` 只负责把成品 icns 拷进包）：

```bash
python3 tools/icon_from_image.py resources/icon-source.jpg build/icon --name=Dockolate --variant=dock --trim
```

不给 `--crop` 时退回旧行为（居中方形裁切 + `--zoom` 留边 + 暗角），老命令照旧可用。

更新（唯一通道）：`./build.sh && bash tools/install-system.command` —— 原地增量更新 `/Applications/Dockolate.app`（同一路径 / 同一 bundle id）。
