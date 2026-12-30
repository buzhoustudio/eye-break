// 使用真实 AppKit 控件离屏渲染开源 README 预览图（100% 通用脱敏示例文案，零桌面弹窗干扰）。
let outDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
let canvas = NSSize(width: 1448, height: 1086)

func renderPage(_ page: NSView, size: NSSize, to file: URL) throws {
    let image = NSImage(size: size)
    image.lockFocus()
    NSColor(srgbRed: 0.085, green: 0.085, blue: 0.095, alpha: 1).setFill()
    NSRect(origin: .zero, size: size).fill()
    page.displayIgnoringOpacity(NSRect(origin: .zero, size: size), in: NSGraphicsContext.current!)
    image.unlockFocus()
    let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
    try bitmap.representation(using: .png, properties: [:])!.write(to: file)
    print("PASS", file.path)
}

let sampleTasks = ["完成接口联调与测试", "整理本周迭代文档", "回复邮件与代码评审"]
let samplePrefill = "14:05  Claude Code：重构计时状态机与边界测试\n14:18  撰写开源项目 README 使用说明"

// 1. 正常到点记录页
do {
    let overlay = BreakOverlay(
        phrase: "刚才这 30 分钟，你做了什么？",
        hint: "14:00 – 14:30",
        skipTitle: "5 分钟后提醒",
        footnote: "",
        onSkip: {},
        recordNatural: false,
        tasks: sampleTasks,
        prefill: samplePrefill,
        style: .minimal,
        skipProgress: SkipProgress(remaining: 5, total: 5),
        presentWindows: false
    )
    let page = overlay.prompt!
    page.appearance = NSAppearance(named: .darkAqua)
    page.setFrameSize(canvas)
    page.bounds = NSRect(origin: .zero, size: canvas)
    page.checks.first?.state = .on
    page.layoutSubtreeIfNeeded()
    try renderPage(page, size: canvas, to: outDir.appendingPathComponent("preview-due-record.png"))
    overlay.close()
}

// 2. 离开回来自然休息页（快捷标签 + 自定义输入混输态）
do {
    let overlay = BreakOverlay(
        phrase: "欢迎回来",
        hint: "14:00 – 14:20   ·   工作 20 分钟",
        skipTitle: nil,
        footnote: "",
        onSkip: nil,
        recordNatural: true,
        tasks: sampleTasks,
        prefill: samplePrefill,
        style: .minimal,
        skipProgress: nil,
        presentWindows: false,
        away: "离开了 18 分钟",
        next: "保存后开始新一轮 30 分钟计时"
    )
    let page = overlay.prompt!
    page.appearance = NSAppearance(named: .darkAqua)
    page.setFrameSize(canvas)
    page.bounds = NSRect(origin: .zero, size: canvas)
    page.checks.first?.state = .on
    page.suggestions.first?.performClick(nil)
    page.rest?.stringValue = "喝水、下楼散步拿快递"
    page.restChanged()
    page.restBox?.isFocused = true
    page.layoutSubtreeIfNeeded()
    try renderPage(page, size: canvas, to: outDir.appendingPathComponent("preview-welcome-back.png"))
    overlay.close()
}

// 3. 全屏休息倒计时与递减跳过遮罩页
do {
    let overlay = BreakOverlay(
        phrase: "看看窗外，找一棵树、一朵云，让眼睛对焦到远方。",
        hint: "",
        skipTitle: OverlayCopy.skipTitle(minutes: 5),
        footnote: "",
        onSkip: {},
        style: .minimal,
        skipProgress: SkipProgress(remaining: 5, total: 5),
        presentWindows: false
    )
    overlay.update(remaining: 5 * 60)
    let root = overlay.windows[0].contentView!
    root.appearance = NSAppearance(named: .darkAqua)
    root.setFrameSize(canvas)
    root.bounds = NSRect(origin: .zero, size: canvas)
    root.layoutSubtreeIfNeeded()
    try renderPage(root, size: canvas, to: outDir.appendingPathComponent("preview-break-countdown.png"))
    overlay.close()
}
