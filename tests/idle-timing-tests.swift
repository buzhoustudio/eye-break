// 虚拟时钟隔离验证：离开 2 分 59 秒、刚满 3 分钟、只剩 2 分钟时离开、空闲+熄屏跨段超过 15 分钟、以及记录页已打开后才长时间离开。
let app = NSApplication.shared; app.setActivationPolicy(.accessory)
TimeFmt.timeZone = TimeZone(identifier: "Asia/Shanghai")!
func ck(_ ok: Bool, _ label: String) { if !ok { fputs("FAIL " + label + "\n", stderr); exit(1) }; print("PASS " + label) }

func makeIsolatedApp(workMin: Double = 30, pauseMin: Double = 3, resetMin: Double = 15, start: Date) -> AppDelegate {
    let d = AppDelegate(Options(["--debug", "--data-dir=/tmp/eyebreak-idle-" + UUID().uuidString]))
    d.presentOverlays = false
    d.config.userName = ""
    d.config.workMinutes = workMin
    d.config.breakMinutes = 5
    d.config.idlePauseMinutes = pauseMin
    d.config.idleResetMinutes = resetMin
    d.config.todayTasks = ["完成接口联调", "整理迭代文档"]
    d.store = Store(paths: d.paths, userName: "")
    d.picker = PhrasePicker(["休息一下"])
    d.status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    d.cycle = BreakCycle(workMinutes: workMin)
    d.startBlock(at: start)
    return d
}

let base = ISO8601DateFormatter().date(from: "2026-12-29T06:00:00Z")! // 14:00 UTC+8

// 1. 离开 2 分 59 秒（179 秒 < 3 分钟暂停阈值）：不暂停，恢复输入后整段补计为活跃用屏
do {
    let d = makeIsolatedApp(start: base)
    var t = base
    mockIdle = 0; d.tick(now: t, elapsed: 0)
    for _ in 1...600 {
        t = t.addingTimeInterval(1); mockIdle = 0; d.tick(now: t, elapsed: 1)
    }
    ck(abs(d.cycle.remainingSec - 1200) < 0.01 && abs(d.blockActiveSec - 600) < 0.01, "活跃 10 分钟后剩余 20 分钟")
    for s in 1...179 {
        t = t.addingTimeInterval(1); mockIdle = Double(s); d.tick(now: t, elapsed: 1)
    }
    ck(!d.meter.paused && abs(d.displayedRemaining - 1021) < 0.01 && abs(d.cycle.remainingSec - 1200) < 0.01, "2 分 59 秒内菜单栏预走但不提前落账亦不暂停")
    t = t.addingTimeInterval(1); mockIdle = 0.5; d.tick(now: t, elapsed: 1)
    ck(!d.meter.paused && d.overlay == nil && abs(d.cycle.remainingSec - 1020.5) < 0.01 && abs(d.blockActiveSec - 779.5) < 0.01, "2 分 59 秒后恢复输入，短暂停顿补计入用屏且不弹休息页")
}

// 2. 刚满 3 分钟（180 秒 == 3 分钟暂停阈值）：前 3 分钟整段撤销归还；离开 4 分钟回来接着原进度倒数
do {
    let d = makeIsolatedApp(start: base)
    var t = base
    mockIdle = 0; d.tick(now: t, elapsed: 0)
    for _ in 1...600 {
        t = t.addingTimeInterval(1); mockIdle = 0; d.tick(now: t, elapsed: 1)
    }
    let remBeforeAway = d.cycle.remainingSec
    let activeBeforeAway = d.store.stats.active_screen_sec
    for s in 1...179 {
        t = t.addingTimeInterval(1); mockIdle = Double(s); d.tick(now: t, elapsed: 1)
    }
    t = t.addingTimeInterval(1); mockIdle = 180; d.tick(now: t, elapsed: 1)
    ck(d.meter.paused && d.status.button?.title == " ⏸ 离开", "刚满 3 分钟切换为离开暂停状态")
    ck(abs(d.displayedRemaining - remBeforeAway) < 0.01 && abs(d.cycle.remainingSec - remBeforeAway) < 0.01 && abs(d.store.stats.active_screen_sec - activeBeforeAway) < 0.01, "刚满 3 分钟后前 3 分钟全部扣除归还，用屏统计与剩余倒计时零误差")
    for s in 181...240 {
        t = t.addingTimeInterval(1); mockIdle = Double(s); d.tick(now: t, elapsed: 1)
    }
    t = t.addingTimeInterval(1); mockIdle = 0; d.tick(now: t, elapsed: 1)
    ck(!d.meter.paused && d.overlay == nil && abs(d.cycle.remainingSec - remBeforeAway) < 0.01, "离开 4 分钟回来不重置，从离开前的精确剩余秒数继续倒数")
    for _ in 1...1200 {
        t = t.addingTimeInterval(1); mockIdle = 0; d.tick(now: t, elapsed: 1)
    }
    ck(d.overlay != nil && !d.pendingNatural, "补足剩余 20 分钟有效用屏后准时弹出到点记录页")
    let texts = d.overlay!.prompt!.subviews.compactMap { ($0 as? NSTextField)?.stringValue }.joined(separator: " | ")
    ck(texts.contains("刚才这 30 分钟，你做了什么？") && texts.contains("14:00 – 14:34"), "到点页标题按真实活跃 30 分钟显示，起止时间反映真实时刻")
    d.overlay?.close()
}

// 3. 只剩 2 分钟（< 3 分钟暂停阈值）时离开，不提前误弹记录页；一直离开超过 15 分钟回来直接出「欢迎回来」
do {
    let d = makeIsolatedApp(start: base)
    var t = base
    mockIdle = 0; d.tick(now: t, elapsed: 0)
    for _ in 1...(28 * 60) {
        t = t.addingTimeInterval(1); mockIdle = 0; d.tick(now: t, elapsed: 1)
    }
    let leaveStart = t
    for s in 1...120 {
        t = t.addingTimeInterval(1); mockIdle = Double(s); d.tick(now: t, elapsed: 1)
    }
    ck(d.overlay == nil && d.status.button?.title == " 待提醒", "只剩 2 分钟离开时先待提醒，不提前误弹记录页")
    for s in 121...180 {
        t = t.addingTimeInterval(1); mockIdle = Double(s); d.tick(now: t, elapsed: 1)
    }
    ck(d.overlay == nil && d.meter.paused && abs(d.displayedRemaining - 120) < 0.01, "满 3 分钟后恢复剩余 2 分钟并保持离开暂停")
    for s in 181...960 {
        t = t.addingTimeInterval(1); mockIdle = Double(s); d.tick(now: t, elapsed: 1)
    }
    t = t.addingTimeInterval(1); mockIdle = 0; d.tick(now: t, elapsed: 1)
    ck(d.pendingNatural && d.overlay != nil && d.breakEnds == nil && d.pendingEnd == leaveStart, "只剩 2 分钟离开满 16 分钟回来直接弹出自然休息回填页，结束时间定格在离开时刻")
    let page = d.overlay!.prompt!
    let labels = page.subviews.compactMap { ($0 as? NSTextField)?.stringValue }.joined(separator: " | ")
    ck(labels.contains("欢迎回来") && labels.contains("离开了 16 分钟") && labels.contains("14:00 – 14:28   ·   工作 28 分钟"), "回来页展示离开时长与真实工作 28 分钟")
    page.suggestions.first { $0.title == "喝水" }?.performClick(nil)
    page.suggestions.first { $0.title == "走动" }?.performClick(nil)
    ck(d.overlay?.restInput?.stringValue == "喝水、走动", "点选快捷活动自动拼入休息记录")
    d.overlay?.recordTapped()
    ck(d.overlay == nil && d.breakEnds == nil && d.cycle.remainingSec == 1800, "自然休息保存后重置满额 30 分钟且不重复进倒计时")
}

// 4. 先无键鼠离开 10 分钟 + 熄屏 8 分钟 = 连续 18 分钟（跨段累计满足 15 分钟重置）及短锁屏不重置
do {
    let d = makeIsolatedApp(start: base)
    var t = base
    mockIdle = 0; d.tick(now: t, elapsed: 0)
    for _ in 1...600 {
        t = t.addingTimeInterval(1); mockIdle = 0; d.tick(now: t, elapsed: 1)
    }
    d.markAway(at: t)
    t = t.addingTimeInterval(60); mockIdle = 0
    d.backFromAway("lock", at: t)
    ck(d.overlay == nil && !d.pendingNatural && abs(d.cycle.remainingSec - 1200) < 0.01, "短锁屏 60 秒返回继续原计时")
    t = t.addingTimeInterval(1); mockIdle = 0; d.tick(now: t, elapsed: 1)
    for s in 1...600 {
        t = t.addingTimeInterval(1); mockIdle = Double(s); d.tick(now: t, elapsed: 1)
    }
    d.displayAsleep = true; d.markAway(at: t)
    t = t.addingTimeInterval(480); mockIdle = 0
    d.displayAsleep = false; d.backFromAway("sleep", at: t)
    ck(d.pendingNatural && d.overlay != nil, "离开 10 分钟后熄屏 8 分钟（合计 18 分钟 ≥ 15 分钟）准确触发自然休息重置")
    let labels = d.overlay!.prompt!.subviews.compactMap { ($0 as? NSTextField)?.stringValue }.joined(separator: " | ")
    ck(labels.contains("离开了 18 分钟"), "跨熄屏连续离开准确合并显示离开了 18 分钟")
    d.overlay?.close()
}

// 5. 记录页打开后才离开超过 15 分钟：自动转为「欢迎回来」回填页，保留已写草稿、勾选与待添加项目名
do {
    let d = makeIsolatedApp(start: base)
    var t = base
    mockIdle = 0; d.tick(now: t, elapsed: 0)
    for _ in 1...(30 * 60) {
        t = t.addingTimeInterval(1); mockIdle = 0; d.tick(now: t, elapsed: 1)
    }
    ck(d.overlay != nil && !d.pendingNatural, "满 30 分钟先弹出正常到点记录页")
    let dueEnd = d.pendingEnd!
    d.overlay?.progressText = "完成数据库迁移脚本"
    d.overlay?.prompt?.checks.first?.state = .on
    d.overlay?.addTaskTapped()
    d.overlay?.newTaskInput?.stringValue = "补充回归用例"
    t = t.addingTimeInterval(1); mockIdle = 0; d.tick(now: t, elapsed: 1)
    for s in 1...(17 * 60) {
        t = t.addingTimeInterval(1); mockIdle = Double(s); d.tick(now: t, elapsed: 1)
    }
    t = t.addingTimeInterval(1); mockIdle = 0; d.tick(now: t, elapsed: 1)
    ck(d.pendingNatural && d.overlay != nil && d.pendingEnd == dueEnd, "记录页打开期间离开满 17 分钟，回来自动切换为自然休息页且不把空等算进时段")
    ck(d.overlay?.progressText == "完成数据库迁移脚本", "页面切换完整保留已写下的工作草稿")
    ck(d.overlay?.prompt?.checks.first?.state == .on, "页面切换完整保留已勾选的今日计划")
    ck(d.overlay?.newTaskInput?.isHidden == false && d.overlay?.newTaskInput?.stringValue == "补充回归用例", "页面切换完整保留正在输入的新项目草稿")
    d.overlay?.restInput?.stringValue = "吃饭"
    d.overlay?.recordTapped()
    let file = d.paths.defaultRecords.appendingPathComponent("2026-12-29 工作时间块记录.md")
    let md = try String(contentsOf: file, encoding: .utf8)
    ck(md.contains("| 14:00 | 14:30 | 30 分钟 | 完成数据库迁移脚本；自然休息：吃饭 |"), "保存后写入原工作时段 30 分钟及工作+自然休息两项记录")
}

print("IDLE REGRESSION COMPLETE")
