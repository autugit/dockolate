// ============================================================
// AccessKeySheet：新建对外接入 Key 的 sheet（G287 · P1-B · DESIGN §3.41；G333 2026-12-24 用户令改口径）
// ============================================================
//
// 照 PolicyEditSheet 的模式：sheet 窗 460×420、edgeInsets 18/20、取消/创建两钮。
// 保存 → ProviderKeys.create(name:scope:models:allowSwap:) → **明文写入 0600 存储并在卡片列表常显**
// （G333：不再有「只显示一次」的弹窗；⛔ 本文件不落盘、不打日志）。

import AppKit

final class AccessKeySheet: NSObject {

    private var window: NSWindow?
    private var nameField: NSTextField!
    private var scopePopup: NSPopUpButton!
    private var allModelsCheck: NSButton!
    private var modelsBox: NSStackView!
    private var modelsHint: NSTextField!
    private var swapCheck: NSButton!
    private var modelIDs: [String] = []
    private var done: ((String?) -> Void)?

    /// port = registry `provider.port`（无则 8010）；done 回传新建的明文 token（nil = 取消）——
    /// 调用方只用来确认创建成功（明文已落存储并常显在卡片里，G333）。
    func present(in parent: NSWindow, port: Int, done: @escaping (String?) -> Void) {
        self.done = done

        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 420),
                         styleMask: [.titled], backing: .buffered, defer: false)
        w.title = "新建 Key"
        w.isReleasedWhenClosed = false
        window = w

        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 10
        root.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)
        root.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: content.topAnchor),
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            root.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        w.contentView = content

        // 1) 名字（必填非空）
        nameField = NSTextField(string: "")
        nameField.placeholderString = "给这个 Key 起个名，例如：艾秘书"
        nameField.widthAnchor.constraint(equalToConstant: 400).isActive = true

        // 2) 权限：默认仅推理
        scopePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        scopePopup.addItems(withTitles: ["仅推理（对话/语音/生图）", "管理员（含中枢状态与拉起）"])
        scopePopup.controlSize = .small

        // 3) 模型范围：默认「全部对外模型」；取消勾选 ⇒ 启用复选列表
        allModelsCheck = NSButton(checkboxWithTitle: "全部对外模型", target: self, action: #selector(allModelsChanged))
        allModelsCheck.state = .on
        allModelsCheck.font = DS.text(12)

        modelsHint = NSTextField(labelWithString: "")
        modelsHint.font = DS.caption
        modelsHint.textColor = DS.inkTertiary
        modelsHint.maximumNumberOfLines = 2
        modelsHint.lineBreakMode = .byWordWrapping
        modelsHint.widthAnchor.constraint(equalToConstant: 400).isActive = true
        modelsHint.isHidden = true

        modelsBox = NSStackView()
        modelsBox.orientation = .vertical
        modelsBox.alignment = .leading
        modelsBox.spacing = 4
        if let obj = LocalHTTP.json(port: port, path: "/v1/models", timeoutMs: 800) as? [String: Any],
           let arr = obj["data"] as? [[String: Any]] {
            modelIDs = arr.compactMap { $0["id"] as? String }.filter { !$0.isEmpty }
        }
        if modelIDs.isEmpty {
            modelsHint.stringValue = "未读取到模型目录，将使用全部对外模型"
            modelsHint.isHidden = false
            allModelsCheck.isEnabled = false
            modelsBox.isHidden = true
        } else {
            for id in modelIDs {
                let b = NSButton(checkboxWithTitle: id, target: nil, action: nil)
                b.font = DS.text(12)
                b.isEnabled = false   // 默认「全部」态：列表先禁用
                modelsBox.addArrangedSubview(b)
            }
        }

        // 4) 允许切换：默认关（= allowSwap false）
        swapCheck = NSButton(checkboxWithTitle: "允许切换模型（请求未驻留的模型时自动拉起/换出）",
                             target: nil, action: nil)
        swapCheck.state = .off
        swapCheck.font = DS.text(12)
        let swapHint = dkLabel("关掉时，未驻留的模型会直接拒绝，不动本机内存。",
                               font: DS.caption, color: DS.inkTertiary, wrap: true)

        root.addArrangedSubview(sectionTitle("名字"))
        root.addArrangedSubview(nameField)
        root.addArrangedSubview(sectionTitle("权限"))
        root.addArrangedSubview(scopePopup)
        root.addArrangedSubview(sectionTitle("模型范围"))
        root.addArrangedSubview(allModelsCheck)
        root.addArrangedSubview(modelsHint)
        root.addArrangedSubview(modelsBox)
        root.addArrangedSubview(sectionTitle("切换"))
        root.addArrangedSubview(swapCheck)
        root.addArrangedSubview(swapHint)
        root.addArrangedSubview(spacer())
        root.addArrangedSubview(buttons())

        parent.beginSheet(w)
    }

    // ---- 动作 ----

    @objc private func allModelsChanged() {
        let custom = allModelsCheck.state != .on && !modelIDs.isEmpty
        for v in modelsBox.arrangedSubviews {
            if let b = v as? NSButton { b.isEnabled = custom }
        }
        modelsHint.isHidden = !modelIDs.isEmpty   // 目录读不到时提示行常显
    }

    @objc private func cancelTapped() {
        if let w = window, let p = w.sheetParent { p.endSheet(w) }
        done?(nil)
    }

    @objc private func saveTapped() {
        let name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            let a = NSAlert()
            a.messageText = "名字不能为空"
            a.informativeText = "Key 需要一个名字来认领导体（例如：艾秘书）。"
            a.addButton(withTitle: "好")
            a.runModal()
            return
        }
        let scope: KeyScope = scopePopup.indexOfSelectedItem == 1 ? .admin : .inference
        var models: [String] = ["*"]
        if allModelsCheck.state != .on && !modelIDs.isEmpty {
            let picked = modelsBox.arrangedSubviews.compactMap { $0 as? NSButton }
                .filter { $0.state == .on }.map { $0.title }
            guard !picked.isEmpty else {
                let a = NSAlert()
                a.messageText = "自定义范围至少要选 1 个模型"
                a.addButton(withTitle: "好")
                a.runModal()
                return
            }
            models = picked
        }
        let (_, token) = ProviderKeys.create(name: name, scope: scope, models: models,
                                             allowSwap: swapCheck.state == .on)
        if let w = window, let parent = w.sheetParent { parent.endSheet(w) }
        done?(token)
    }

    // ---- 控件工厂（照 PolicyEditSheet）----

    private func sectionTitle(_ s: String) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.font = DS.section
        l.textColor = DS.inkTertiary
        return l
    }

    private func spacer() -> NSView {
        let v = NSView()
        v.heightAnchor.constraint(equalToConstant: 4).isActive = true
        return v
    }

    private func buttons() -> NSView {
        let cancel = NSButton(title: "取消", target: self, action: #selector(cancelTapped))
        let save = NSButton(title: "创建", target: self, action: #selector(saveTapped))
        save.keyEquivalent = "\r"
        for b in [cancel, save] { b.bezelStyle = .rounded }
        let row = NSStackView(views: [NSView(), cancel, save])
        row.orientation = .horizontal
        row.spacing = 8
        row.widthAnchor.constraint(equalToConstant: 400).isActive = true
        return row
    }
}