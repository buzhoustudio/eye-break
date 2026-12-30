// 休息遮罩排版与统一画风回归测试：
// 1. 到点记录页与自然休息回来页共用同一套深色双栏 + 浅绿主按钮界面，长文本按栏宽折行不横向溢出；
// 2. 自然休息回来页包含离开时长、快捷活动胶囊与可见可编辑的自定义输入框（支持纯手输与混输）；
// 3. 倒计时遮罩保持极简排版（绿叶、提醒语、倒计时、跳过按钮与递减剩余进度格）。
let app = NSApplication.shared; app.setActivationPolicy(.accessory)
let shotDir = ProcessInfo.processInfo.environment["EYE_SNAPSHOT_DIR"] ?? "/tmp"
let long = "16:01 开发助手：" + String(repeating: "这是一条超长中文记录摘要用来检验自动换行是否严格限制在可见栏宽之内", count: 24) + " https://example.com/" + String(repeating: "a", count: 120)
let prefill = "15:22 Claude Code：完成状态机边界测试\n" + long
var ok = true
func expect(_ c: Bool, _ name: String) { print((c ? "PASS " : "FAIL ") + name); fflush(stdout); if !c { ok = false } }
func collectText(_ v: NSView) -> [String] {
    var out: [String] = []
    if let t = v as? NSTextField {
        if !t.stringValue.isEmpty { out.append(t.stringValue) }
        let a = t.attributedStringValue.string
        if !a.isEmpty { out.append(a) }
    }
    if let b = v as? NSButton {
        if !b.title.isEmpty { out.append(b.title) }
        let a = b.attributedTitle.string
        if !a.isEmpty { out.append(a) }
    }
    if let tv = v as? NSTextView, !tv.string.isEmpty { out.append(tv.string) }
    for s in v.subviews { out.append(contentsOf: collectText(s)) }
    return out
}

for natural in [false, true] {
    let o = BreakOverlay(phrase: natural ? "欢迎回来" : "刚才这 30 分钟，你做了什么？", hint: natural ? "15:17 – 15:47   ·   工作 30 分钟" : "15:17 – 15:47", skipTitle: natural ? nil : "5 分钟后提醒", footnote: "排版测试", onSkip: {}, recordNatural: natural, tasks: ["完成核心功能联调", "整理本周迭代文档", String(repeating: "超长计划任务名称测试截断省略", count: 6)], prefill: prefill, style: .minimal, skipProgress: natural ? nil : SkipProgress(remaining: 5, total: 5), presentWindows: false, away: "离开了 18 分钟", next: "保存后开始新一轮 30 分钟计时")
    let tag = natural ? "自然休息" : "到点"
    expect(o.prompt != nil && o.style == .minimal, "\(tag)：统一使用深色双栏记录页控件")
    expect(o.prompt?.placeholder.isHidden == true && o.progressText == prefill, "\(tag)：记录页完整预填活动摘要")
    let w = o.windows[0]; let root = w.contentView!
    root.layoutSubtreeIfNeeded(); w.displayIfNeeded()
    let tv = o.progressView!, sv = tv.enclosingScrollView!, tc = tv.textContainer!, lm = tv.layoutManager!
    lm.ensureLayout(for: tc)
    let used = lm.usedRect(for: tc)
    expect(!sv.hasHorizontalScroller && !tv.isHorizontallyResizable, "\(tag)：输入框没有横向滚动")
    let visibleWidth = sv.contentView.convert(sv.contentView.bounds, to: root).width
    let editorWidth = tv.convert(tv.bounds, to: root).width
    let pixel = 1.0 / max(1.0, w.backingScaleFactor)
    expect(editorWidth <= visibleWidth + pixel + 0.001 && used.width <= sv.contentView.bounds.width + 0.001, "\(tag)：文本框宽度不超过可见区域")
    expect(used.width <= tc.size.width + 0.5 && tc.size.width <= tv.frame.width, "\(tag)：文字严格在栏宽内折行")
    expect(tv.string.contains("aaaa") && used.height > 200, "\(tag)：超长内容纵向展开滚动")
    let svInRoot = sv.convert(sv.bounds, to: root)
    expect(root.bounds.contains(svInRoot), "\(tag)：输入框完整位于屏幕边界内")
    if let list = o.prompt?.planRows, let ls = list.enclosingScrollView {
        expect(list.frame.width <= ls.contentSize.width + 0.5 && !ls.hasHorizontalScroller, "\(tag)：右栏今日计划无横向溢出")
        let top = ls.contentView.convert(list.bounds, from: list)
        expect(top.minY < 2, "\(tag)：右栏今日计划从顶部向下排列")
    } else {
        expect(false, "\(tag)：存在今日计划列表")
    }
    if natural, let page = o.prompt, let rest = o.restInput {
        let joined = collectText(root).joined(separator: " | ")
        expect(joined.contains("欢迎回来") && joined.contains("离开了 18 分钟") && joined.contains("休息时做了什么？") && joined.contains("点选标签或自由输入") && joined.contains("离开前的工作 · 选填") && joined.contains("保存并继续工作"), "自然休息：包含离开时长、休息首行提示与选填工作区")
        expect(page.restBox != nil && rest.isEditable && rest.isSelectable, "自然休息：包含可见且可自由输入的自定义休息文本框")
        if let box = page.restBox {
            let boxInRoot = box.convert(box.bounds, to: root)
            let restInRoot = rest.convert(rest.bounds, to: root)
            expect(root.bounds.contains(boxInRoot) && boxInRoot.insetBy(dx: -1, dy: -1).contains(restInRoot), "自然休息：自定义休息输入框几何完整包裹输入控件")
            let hitPoint = rest.convert(NSPoint(x: 20, y: 12), to: root)
            let hit = root.hitTest(hitPoint)
            expect(hit === rest || hit === box, "自然休息：自定义休息输入框支持鼠标点击命中")
        }
        expect(page.suggestions.count == 5, "自然休息：提供 5 个常用休息活动快捷标签")
        rest.stringValue = "下楼拿快递"
        page.restChanged()
        expect(page.suggestions.allSatisfy { $0.state == .off }, "自然休息：单独输入自定义休息内容不误点亮预设标签")
        page.suggestions[0].performClick(nil)
        expect(rest.stringValue == "下楼拿快递、\(page.suggestions[0].title)" && page.suggestions[0].state == .on, "自然休息：自定义输入与点选快捷标签可同时保留")
        rest.stringValue = ""
        page.restChanged()
        page.suggestions[0].performClick(nil); page.suggestions[1].performClick(nil)
        expect(rest.stringValue == "\(page.suggestions[0].title)、\(page.suggestions[1].title)", "自然休息：点击快捷标签填入休息记录")
        rest.stringValue = String(repeating: "喝水、看窗外、走一圈", count: 6)
        root.layoutSubtreeIfNeeded()
        expect(root.bounds.contains(rest.convert(rest.bounds, to: root)) && rest.cell?.wraps == true, "自然休息：长休息内容自动换行不越界")
    }
    let path = shotDir + "/eyebreak-layout-\(natural ? "natural" : "due").png"
    expect(o.snapshot(to: path), "\(tag)：离屏截图校验")
    o.close()
}

let samplePhrase = "看看窗外，找一棵树、一朵云，让眼睛对焦到远方。"
do {
    let skipTitle = OverlayCopy.skipTitle(minutes: 5)
    let o = BreakOverlay(phrase: samplePhrase, hint: "", skipTitle: skipTitle, footnote: "", onSkip: {}, style: .minimal, skipProgress: OverlayCopy.decreasingProgress(sequenceCount: 5, consecutiveSkips: 0), presentWindows: false)
    let w = o.windows[0]; let root = w.contentView!
    o.update(remaining: 5 * 60)
    root.layoutSubtreeIfNeeded(); w.displayIfNeeded()
    let joined = collectText(root).joined(separator: " | ")
    expect(o.prompt == nil && o.progressView == nil && o.restInput == nil, "休息倒计时：无计划栏和记录框")
    expect(o.countdowns.first?.stringValue == "5:00", "休息倒计时：初始显示 5:00")
    let title = o.titleField?.stringValue.isEmpty == false ? o.titleField!.stringValue : (o.titleField?.attributedStringValue.string ?? "")
    expect(title == samplePhrase, "休息倒计时：主标题显示当前提醒语")
    let button = o.skipButton?.attributedTitle.string.isEmpty == false ? o.skipButton!.attributedTitle.string : (o.skipButton?.title ?? "")
    expect(button == "跳过（5 分钟后提醒）", "休息倒计时：跳过按钮文案准确")
    expect(o.skipProgressView?.remaining == 5 && o.skipProgressView?.total == 5, "休息倒计时：进度格 5 格全满")
    expect(joined.contains("🌿"), "休息倒计时：保留顶部绿叶图标")
    o.close()
}

precondition(ok, "遮罩排版测试存在失败项")
print("OVERLAY LAYOUT COMPLETE")
