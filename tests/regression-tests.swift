let app = NSApplication.shared
app.setActivationPolicy(.accessory)
TimeFmt.timeZone = TimeZone(identifier: "Asia/Shanghai")!
let dir = "/tmp/eyebreak-regression-" + UUID().uuidString
let d = AppDelegate(Options(["--debug", "--data-dir=" + dir]))
d.presentOverlays = false
d.config.userName = "Alex"; d.config.todayTasks = ["项目甲"]
d.store = Store(paths: d.paths, userName: "Alex"); d.picker = PhrasePicker(["休息"]); d.status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
func check(_ v: @autoclosure () -> Bool, _ name: String) { if !v() { fputs("FAIL " + name + "\n", stderr); exit(1) }; print("PASS " + name) }

let customVault = URL(fileURLWithPath: dir).appendingPathComponent("ObsidianNotes/Daily")
try FileManager.default.createDirectory(at: customVault.deletingLastPathComponent(), withIntermediateDirectories: true)
let resolved = try workRecordsDirectory(debug: false, paths: d.paths, customDirectory: customVault.path)
check(resolved == customVault, "自定义记录目录准确指向用户指定文件夹")

let missingParent = URL(fileURLWithPath: dir).appendingPathComponent("未挂载磁盘/子目录/记录")
var refusedMissing = false
do { _ = try workRecordsDirectory(debug: false, paths: d.paths, customDirectory: missingParent.path) } catch { refusedMissing = true }
check(refusedMissing && !FileManager.default.fileExists(atPath: missingParent.path), "无效上级路径拒绝写入且不凭空创建目录树")

let isolatedRecords = try workRecordsDirectory(debug: true, paths: d.paths, customDirectory: customVault.path)
check(isolatedRecords == d.paths.defaultRecords && isolatedRecords != resolved, "调试模式记录始终隔离，不写入正式自定义目录")

// Hold settings window open while adding a task inside the overlay.
d.settingsAction()
d.showRecord(reason: "manual", end: Date())
let o = d.overlay!
o.addTaskTapped(); o.newTaskInput!.stringValue = "项目乙"; o.addTaskTapped()
check(loadConfig(d.paths)?.todayTasks == ["项目甲", "项目乙"], "遮罩内新增任务立即持久化至配置")
d.settings!.doSave()
check(d.config.todayTasks == ["项目甲", "项目乙"] && loadConfig(d.paths)?.todayTasks == ["项目甲", "项目乙"], "旧设置窗口保存不覆盖遮罩新增任务")
check(o.prompt?.checks.count == 2 && d.breakEnds == nil, "到点先记录，新增项目实时同步到今日计划列表")
o.prompt?.checks.first?.performClick(nil)
o.progressText = "项目乙：完成接口联调"; o.prompt?.save()
check(d.overlay?.skipProgressView?.remaining == 5 && d.overlay?.countdowns.isEmpty == false, "保存记录后进入倒计时并显示递减跳过进度格")
let file = d.paths.defaultRecords.appendingPathComponent(TimeFmt.day.string(from: Date()) + " Alex 工作时间块记录.md")
let text = try String(contentsOf: file, encoding: .utf8)
check(text.contains("项目乙：完成接口联调") && !text.contains("项目甲"), "按编辑框内容保存记录，勾选仅作对照")
check(d.breakEnds != nil, "保存记录后正式启动休息倒计时")
d.skipBreak()
check(d.cycle.remainingSec == 300 && d.cycle.consecutiveSkips == 1, "休息开始后跳过使用首档追加间隔")
let newStart = d.blockStart
d.showRecord(reason: "reprompt", end: Date()); d.skipBreak()
check(d.blockStart == newStart && d.cycle.remainingSec == 240, "记录页填写前跳过延长当前工作块且不重置起点")
check(d.config.policy.repromptMinutes(consecutiveSkips: d.cycle.consecutiveSkips) == 3 && d.currentSkipProgress()?.remaining == 3, "跳过进度准确反映下一档间隔与剩余次数")

d.cycle.complete(workMinutes: d.effectiveWork); d.cycle.remainingSec -= 90
d.lockedAt = Date().addingTimeInterval(-1200); d.backFromAway("lock")
check(d.pendingNatural && d.overlay != nil && d.breakEnds == nil, "锁屏达到重置阈值返回后弹出自然休息回填页")
let natural = d.overlay!; natural.progressText = "项目甲：撰写单元测试"; natural.restInput!.stringValue = "散步"; natural.recordTapped()
check(d.overlay == nil && d.breakEnds == nil && d.cycle.remainingSec == d.effectiveWork * 60, "自然休息保存后直接重置新一轮工作计时")
let after = try String(contentsOf: file, encoding: .utf8)
check(after.contains("项目甲：撰写单元测试；自然休息：散步"), "工作记录与自然休息活动一并写入 Markdown 表格")

let old = try JSONDecoder().decode(Config.self, from: Data("{}".utf8))
check(old.todayTasks.isEmpty && old.idleResetMinutes == 15 && old.userName.isEmpty, "空配置向后兼容并回退默认阈值")

let crossStart = ISO8601DateFormatter().date(from: "2026-11-04T15:50:00Z")!
let crossEnd = ISO8601DateFormatter().date(from: "2026-11-04T16:10:00Z")!
try d.writeWorkBlock(start: crossStart, end: crossEnd, work: "跨天任务 | 整理", rest: "")
let crossFile = d.paths.defaultRecords.appendingPathComponent("2026-11-05 Alex 工作时间块记录.md")
let cross = try String(contentsOf: crossFile, encoding: .utf8)
check(cross.contains("2026-11-04 23:50 | 00:10 | 20 分钟") && cross.contains("跨天任务 \\| 整理"), "跨午夜工作块日期前缀与竖线转义正确")

let badDir = dir + "/not-a-directory"
try Data("x".utf8).write(to: URL(fileURLWithPath: badDir))
let bad = AppDelegate(Options(["--debug", "--data-dir=" + badDir]))
var failed = false
do { try bad.writeWorkBlock(start: crossStart, end: crossEnd, work: "写入失败测试", rest: "") } catch { failed = true }
check(failed, "目标目录不可写时抛出明确错误")

let failureRoot = "/tmp/eyebreak-failure-" + UUID().uuidString
let f = AppDelegate(Options(["--debug", "--data-dir=" + failureRoot]))
f.presentOverlays = false
f.config.todayTasks = ["测试项目"]; f.store = Store(paths: f.paths, userName: ""); f.picker = PhrasePicker(["休息"]); f.status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
f.showRecord(reason: "manual", end: Date())
let fo = f.overlay!; fo.recordTapped()
check(fo.recordMessage?.isHidden == false && f.breakEnds == nil, "空记录在遮罩内原地提示，不误进休息倒计时")
let target = f.paths.defaultRecords
try Data("x".utf8).write(to: target)
fo.progressText = "已写下的工作草稿"; fo.recordTapped()
check(fo.recordMessage?.stringValue.contains("保存失败") == true && fo.progressText == "已写下的工作草稿" && f.breakEnds == nil, "磁盘写入失败时保留用户输入草稿并提示原因")
fo.close()

let emptyRoot = "/tmp/eyebreak-empty-plan-" + UUID().uuidString
let emptyApp = AppDelegate(Options(["--debug", "--data-dir=" + emptyRoot]))
emptyApp.presentOverlays = false
emptyApp.config.userName = ""; emptyApp.config.todayTasks = []
emptyApp.store = Store(paths: emptyApp.paths, userName: ""); emptyApp.picker = PhrasePicker(["休息"]); emptyApp.status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
emptyApp.showRecord(reason: "manual", end: Date())
let eo = emptyApp.overlay!
check(eo.planNames.isEmpty && eo.planEmptyLabel?.isHidden == false, "无今日计划时显示空状态提示")
eo.progressText = "任务一：第一行\n任务二：第二行"
eo.recordTapped()
let emptyFile = emptyApp.paths.defaultRecords.appendingPathComponent(TimeFmt.day.string(from: Date()) + " 工作时间块记录.md")
let emptyText = try String(contentsOf: emptyFile, encoding: .utf8)
check(emptyText.contains("任务一：第一行；任务二：第二行") && !emptyText.contains("\n任务二"), "未设昵称时按日期命名文件，多行内容以分号合并为单行表格项")
emptyApp.skipBreak()
print("REGRESSION COMPLETE")

let parsed = WorkBlock.parse("""
# 标题
| 记录开始时间 | 记录结束时间 | 工作时长 | 工作内容 |
| --- | --- | --- | --- |
| 09:30 | 10:00 | 30 分钟 | 模块甲：测试\\|记录 |
| 2026-11-04 23:50 | 00:10 | 20 分钟 | 跨天工作 |
""")
check(parsed.count == 2 && parsed[0].startMinute == 0 && parsed[0].endMinute == 10 && parsed[1].content == "模块甲：测试|记录", "时间轴准确解析历史记录、跨午夜时间与转义竖线")

let runtimeDir = "/tmp/eyebreak-runtime-" + UUID().uuidString
let original = AppDelegate(Options(["--debug", "--data-dir=" + runtimeDir]))
original.config.userName = "Alex"; saveConfig(original.config, original.paths)
original.blockStart = Date().addingTimeInterval(-600); original.cycle.remainingSec = 1200; original.cycle.consecutiveSkips = 2
original.checkpoint(force: true)
let restarted = AppDelegate(Options(["--debug", "--data-dir=" + runtimeDir]))
check(abs(restarted.blockStart.timeIntervalSince(original.blockStart)) < 1 && restarted.cycle.remainingSec == 1200 && restarted.cycle.consecutiveSkips == 2, "短暂重启后从断点恢复工作块起点与连续跳过次数")

let oldCheckpoint = RuntimeCheckpoint(userName: "Alex", blockStart: Date().addingTimeInterval(-3600), remaining: 1000, skips: 0, savedAt: Date().addingTimeInterval(-1800), blockActiveSec: 600)
try JSONEncoder().encode(oldCheckpoint).write(to: original.paths.runtime, options: .atomic)
let afterLongAway = AppDelegate(Options(["--debug", "--data-dir=" + runtimeDir]))
check(afterLongAway.recoveryEnd != nil, "离线超过重置阈值后要求补记自然休息，不将离线时长误算为工作")
print("TIMELINE AND RESTART COMPLETE")

let editRoot = URL(fileURLWithPath: "/tmp/eyebreak-edit-" + UUID().uuidString)
try FileManager.default.createDirectory(at: editRoot, withIntermediateDirectories: true)
let editFile = editRoot.appendingPathComponent("today.md")
let sample = "# 原文件\n\n| 记录开始时间 | 记录结束时间 | 工作时长 | 工作内容 |\n| --- | --- | --- | --- |\n| 09:00 | 09:30 | 30 分钟 | 原内容 |\n\n原有备注\n"
try sample.write(to: editFile, atomically: true, encoding: .utf8)
let tc = TimelineController(userName: "", stats: d.store.stats, blocks: WorkBlock.parse(sample), now: Date(), file: editFile, original: sample)
tc.startEditing(); tc.blocks[0].content = "修改后 | 长内容"; tc.changed.insert(tc.blocks[0].sourceLine)
tc.blocks.append(WorkBlock(startMinute: 600, endMinute: 630, content: "新增时段"))
let draft = try tc.rendered()
check(draft.contains("09:00 | 09:30 | 30 分钟 | 修改后 \\| 长内容") && draft.contains("10:00 | 10:30 | 30 分钟 | 新增时段") && draft.contains("原有备注"), "时间轴编辑与新增时间块同时保留 Markdown 文件其余笔记段落")
tc.cancelEditing()
check(tc.blocks.count == 1 && tc.blocks[0].content == "原内容" && (try! String(contentsOf: editFile, encoding: .utf8)) == sample, "取消编辑不改动原文件")
tc.startEditing(); tc.blocks[0].content = "已保存"; tc.changed.insert(tc.blocks[0].sourceLine); tc.saveEditing()
check((try! String(contentsOf: editFile, encoding: .utf8)).contains("已保存") && !tc.view.editing, "保存时间轴修改原子写回文件")

let longBlock = WorkBlock(startMinute: 100, endMinute: 101, content: String(repeating: "这是一段较长的工作记录摘要", count: 30))
let wrapped = TimelineView(blocks: [longBlock], now: Date())
check(wrapped.height(longBlock) > 26, "时间轴长内容自动折行撑开高度")

let onlyRestDir = "/tmp/eyebreak-only-rest-" + UUID().uuidString
let onlyRest = AppDelegate(Options(["--debug", "--data-dir=" + onlyRestDir]))
onlyRest.presentOverlays = false
onlyRest.config.todayTasks = ["任务"]
onlyRest.store = Store(paths: onlyRest.paths, userName: ""); onlyRest.picker = PhrasePicker(["休息"]); onlyRest.status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
onlyRest.showRecord(reason: "natural", end: Date()); let ro = onlyRest.overlay!; ro.restInput!.stringValue = "喝水"; ro.recordTapped()
let restFile = onlyRest.paths.defaultRecords.appendingPathComponent(TimeFmt.day.string(from: Date()) + " 工作时间块记录.md")
check(onlyRest.overlay == nil && (try! String(contentsOf: restFile, encoding: .utf8)).contains("自然休息：喝水"), "自然休息仅填写休息内容即可保存")
print("EDIT AND NATURAL ONLY COMPLETE")

func findEditor(_ view: NSView) -> WorkBlockEditor? {
    if let editor = view as? WorkBlockEditor { return editor }
    for child in view.subviews { if let found = findEditor(child) { return found } }
    return nil
}
let timeRoot = URL(fileURLWithPath: "/tmp/eyebreak-time-edit-" + UUID().uuidString)
try FileManager.default.createDirectory(at: timeRoot, withIntermediateDirectories: true)
let timeFile = timeRoot.appendingPathComponent("today.md")
let timeOriginal = "# 记录\n\n| 记录开始时间 | 记录结束时间 | 工作时长 | 工作内容 |\n| --- | --- | --- | --- |\n| 09:00 | 09:30 | 30 分钟 | 原内容 |\n"
try timeOriginal.write(to: timeFile, atomically: true, encoding: .utf8)
let timeController = TimelineController(userName: "", stats: d.store.stats, blocks: WorkBlock.parse(timeOriginal), now: Date(), file: timeFile, original: timeOriginal)
timeController.startEditing()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
    guard let modal = NSApp.modalWindow, let root = modal.contentView, let editor = findEditor(root) else { fputs("FAIL 编辑时间弹窗未显示\n", stderr); exit(1) }
    guard editor.start.superview != nil && editor.end.superview != nil && editor.start.stringValue == "09:00" && editor.end.stringValue == "09:30" else { fputs("FAIL 开始结束时间未预填\n", stderr); exit(1) }
    editor.start.stringValue = "09:05"; editor.end.stringValue = "09:45"; editor.content.string = "更新后的工作"
    NSApp.stopModal(withCode: .alertFirstButtonReturn)
}
timeController.select(index: 0, minute: 540)
timeController.saveEditing()
let editedTime = try String(contentsOf: timeFile, encoding: .utf8)
check(editedTime.contains("| 09:05 | 09:45 | 40 分钟 | 更新后的工作 |"), "弹窗修改起止时间后自动重算时长")

let crossText = "| 2026-11-04 23:50 | 00:10 | 20 分钟 | 跨天工作 |\n"
let crossController = TimelineController(userName: "", stats: d.store.stats, blocks: WorkBlock.parse(crossText), now: Date(), file: timeRoot.appendingPathComponent("cross.md"), original: crossText)
crossController.startEditing()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
    guard let modal = NSApp.modalWindow, let root = modal.contentView, let editor = findEditor(root) else { exit(1) }
    guard editor.start.stringValue == "23:50" && editor.end.stringValue == "00:10" else { fputs("FAIL 跨天起止预填\n", stderr); exit(1) }
    editor.start.stringValue = "23:40"; editor.end.stringValue = "00:20"; NSApp.stopModal(withCode: .alertFirstButtonReturn)
}
crossController.select(index: 0, minute: 0)
let crossResult = try crossController.rendered()
check(crossResult.contains("| 2026-11-04 23:40 | 00:20 | 40 分钟 |"), "跨天时间块修改保留日期前缀并准确重算时长")
print("TIME EDIT COMPLETE")
