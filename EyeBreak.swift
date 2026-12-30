// 护眼休息（EyeBreak）· 原生零依赖 macOS 菜单栏护眼提醒与无痛时间块记录工具
// 单文件实现（Cocoa + IOKit），使用 build.sh 编译通用二进制。开源协议：MIT License。
import Cocoa
import IOKit

let appVersion = "1.6.0"
// 演示精简版用 -D DEMO_VARIANT 编译：独立 Bundle ID / 数据目录 / 演示遮罩，不影响日常运行的正式版。
#if DEMO_VARIANT
let demoVariant = true
let bundleID = "com.buzhoustudio.eyebreak.demo"
let appSupportFolder = "EyeBreak-Demo"
#else
let demoVariant = false
let bundleID = "com.buzhoustudio.eyebreak"
let appSupportFolder = "EyeBreak"
#endif

// MARK: - 时间工具（默认跟随系统当前时区，支持测试注入固定时区）

enum TimeFmt {
    static var timeZone: TimeZone = .autoupdatingCurrent {
        didSet { rebuild() }
    }
    private(set) static var iso: ISO8601DateFormatter = makeISO(timeZone)
    private(set) static var day: DateFormatter = makeDay(timeZone)
    private(set) static var hm: DateFormatter = makeHM(timeZone)
    private(set) static var cal: Calendar = makeCal(timeZone)

    private static func makeISO(_ tz: TimeZone) -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter(); f.timeZone = tz; f.formatOptions = [.withInternetDateTime]; return f
    }
    private static func makeDay(_ tz: TimeZone) -> DateFormatter {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = tz; f.dateFormat = "yyyy-MM-dd"; return f
    }
    private static func makeHM(_ tz: TimeZone) -> DateFormatter {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = tz; f.dateFormat = "HH:mm"; return f
    }
    private static func makeCal(_ tz: TimeZone) -> Calendar {
        var c = Calendar(identifier: .gregorian); c.timeZone = tz; return c
    }
    private static func rebuild() {
        iso = makeISO(timeZone); day = makeDay(timeZone); hm = makeHM(timeZone); cal = makeCal(timeZone)
    }
    static func hour(_ d: Date) -> Int { cal.component(.hour, from: d) }
}

// MARK: - 设置

enum SkipMode: String, Codable, CaseIterable {
    case skippable, unskippable, decreasing
    var label: String {
        switch self {
        case .skippable: return "可跳过"
        case .unskippable: return "不可跳过"
        case .decreasing: return "递减追加"
        }
    }
}

struct Config: Codable {
    var userName: String = ""
    var recordsDirectory: String = ""
    var workMinutes: Double = 30
    var breakMinutes: Double = 5
    var skipMode: SkipMode = .decreasing
    var skipSequence: [Double] = [5, 4, 3, 2, 1]
    var idlePauseMinutes: Double = 3
    var idleResetMinutes: Double = 15
    var todayTasks: [String] = []
    var launchAtLogin: Bool = false

    enum CodingKeys: String, CodingKey {
        case userName, recordsDirectory, workMinutes, breakMinutes, skipMode, skipSequence
        case idlePauseMinutes, idleResetMinutes, todayTasks, launchAtLogin
    }

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let def = Config()
        userName = (try? c.decodeIfPresent(String.self, forKey: .userName)) ?? def.userName
        recordsDirectory = (try? c.decodeIfPresent(String.self, forKey: .recordsDirectory)) ?? def.recordsDirectory
        workMinutes = (try? c.decodeIfPresent(Double.self, forKey: .workMinutes)) ?? def.workMinutes
        breakMinutes = (try? c.decodeIfPresent(Double.self, forKey: .breakMinutes)) ?? def.breakMinutes
        skipMode = (try? c.decodeIfPresent(SkipMode.self, forKey: .skipMode)) ?? def.skipMode
        skipSequence = (try? c.decodeIfPresent([Double].self, forKey: .skipSequence)) ?? def.skipSequence
        idlePauseMinutes = (try? c.decodeIfPresent(Double.self, forKey: .idlePauseMinutes)) ?? def.idlePauseMinutes
        idleResetMinutes = max(idlePauseMinutes, (try? c.decodeIfPresent(Double.self, forKey: .idleResetMinutes)) ?? def.idleResetMinutes)
        todayTasks = (try? c.decodeIfPresent([String].self, forKey: .todayTasks)) ?? []
        launchAtLogin = (try? c.decodeIfPresent(Bool.self, forKey: .launchAtLogin)) ?? def.launchAtLogin
    }
    var policy: SkipPolicy { SkipPolicy(mode: skipMode, sequence: skipSequence) }
}

// MARK: - 跳过规则（纯逻辑，--selftest 覆盖）

struct SkipPolicy {
    var mode: SkipMode
    var sequence: [Double]
    /// n = 本次弹窗前已连续跳过的次数
    func canSkip(consecutiveSkips n: Int) -> Bool {
        switch mode {
        case .unskippable: return false
        case .skippable: return true
        case .decreasing: return n < sequence.count
        }
    }
    /// 本次若跳过，几分钟后再次提醒；不可跳过时返回 nil
    func repromptMinutes(consecutiveSkips n: Int) -> Double? {
        guard canSkip(consecutiveSkips: n) else { return nil }
        switch mode {
        case .unskippable: return nil
        case .skippable: return sequence.first ?? 5
        case .decreasing: return sequence[n]
        }
    }
    static func parse(_ s: String) -> [Double] {
        let seps = CharacterSet(charactersIn: ",，;；、-—－ /")
        return s.components(separatedBy: seps)
            .map { $0.replacingOccurrences(of: "分钟", with: "").replacingOccurrences(of: "分", with: "").trimmingCharacters(in: .whitespaces) }
            .compactMap { Double($0) }.filter { $0 > 0 }
    }
}

struct BreakCycle {
    var consecutiveSkips = 0
    var remainingSec: Double
    init(workMinutes: Double) { remainingSec = workMinutes * 60 }
    mutating func skip(_ p: SkipPolicy) -> Double? {
        guard let m = p.repromptMinutes(consecutiveSkips: consecutiveSkips) else { return nil }
        consecutiveSkips += 1
        remainingSec = m * 60
        return m
    }
    mutating func complete(workMinutes: Double) { consecutiveSkips = 0; remainingSec = workMinutes * 60 }
}

// 无键鼠期间只让菜单栏预走。下一次输入确认短暂停顿，满暂停阈值则整段撤销回退，
// 保证工作倒计时、每日统计与工作块时长三处口径严格一致。
struct ActivityMeter: Codable {
    struct Sample {
        var credit: Double = 0
        var didPause = false
        var returnedFrom: Date?
    }

    var lastInput: Date?
    var provisional: Double = 0
    var paused = false

    mutating func sample(at now: Date, elapsed: Double, idle: Double, threshold: Double, working: Bool) -> Sample {
        let delay = max(0, idle.isFinite ? idle : 0)
        let dt = min(5, max(0, elapsed))
        let input = now.addingTimeInterval(-delay)
        var result = Sample()
        // HIDIdleTime 以真实最后输入为基准。无新输入时锁定最早起点，防止跨采样微抖累积漂移。
        if let old = lastInput, input.timeIntervalSince(old) > 0.25 || delay < min(dt, 0.25) {
            if paused || input.timeIntervalSince(old) >= threshold {
                result.returnedFrom = old
            } else if working {
                result.credit = provisional
            }
            paused = false
            provisional = 0
            lastInput = input
        } else if let old = lastInput {
            lastInput = min(old, input)
        } else {
            lastInput = input
        }
        if delay >= threshold {
            result.didPause = !paused
            paused = true
            provisional = 0
        } else if working && !paused {
            let tail = min(dt, delay)
            if result.returnedFrom == nil { result.credit += dt - tail }
            provisional += tail
        } else {
            provisional = 0
        }
        return result
    }

    mutating func suspend(at now: Date, idle: Double) -> Date {
        let start = min(lastInput ?? now, now.addingTimeInterval(-max(0, idle)))
        lastInput = start
        provisional = 0
        paused = true
        return start
    }
}

// MARK: - 提醒语

final class PhrasePicker {
    var phrases: [String]
    var recent: [String] = []
    let avoid: Int
    init(_ p: [String], avoid: Int = 10) { phrases = p.isEmpty ? ["该休息一下啦，看看远处吧。"] : p; self.avoid = avoid }
    func next() -> String {
        let window = min(avoid, max(0, phrases.count - 1))
        let cands = phrases.filter { !recent.suffix(window).contains($0) }
        let pick = (cands.isEmpty ? phrases : cands).randomElement()!
        recent.append(pick); if recent.count > 50 { recent.removeFirst(recent.count - 50) }
        return pick
    }
    static func load(_ url: URL) -> [String] {
        guard let s = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return s.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }
}

// MARK: - 路径与目录解析

struct Paths {
    let dir: URL
    var config: URL { dir.appendingPathComponent("config.json") }
    var phrases: URL { dir.appendingPathComponent("phrases.txt") }
    var events: URL { dir.appendingPathComponent("events.jsonl") }
    var daily: URL { dir.appendingPathComponent("daily") }
    var runtime: URL { dir.appendingPathComponent("runtime.json") }
    var defaultRecords: URL { dir.appendingPathComponent("records") }
    var defaultActivityDiary: URL { dir.appendingPathComponent("activity-diary") }
    func dailyFile(_ day: String) -> URL { daily.appendingPathComponent("\(day).json") }
    static let standard = Paths(dir: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/\(appSupportFolder)"))
    func ensure() { try? FileManager.default.createDirectory(at: daily, withIntermediateDirectories: true) }
}

func expandPath(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return "" }
    return (trimmed as NSString).expandingTildeInPath
}

func workRecordFileName(day: String, userName: String) -> String {
    let cleanUser = userName.trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: "/", with: "-")
        .replacingOccurrences(of: ":", with: "-")
    return cleanUser.isEmpty ? "\(day) 工作时间块记录.md" : "\(day) \(cleanUser) 工作时间块记录.md"
}

/// 解析工作时间块 Markdown 保存目录：
/// - 调试或演示版始终写入隔离数据目录下的 `records/`；
/// - 若用户配置了自定义目录（如 Obsidian Vault 子目录），校验父目录存在且非普通文件后返回；
/// - 未配置时默认使用 `~/Library/Application Support/EyeBreak/records/`。
func workRecordsDirectory(debug: Bool, paths: Paths, customDirectory: String = "") throws -> URL {
    if debug || demoVariant { return paths.defaultRecords }
    let expanded = expandPath(customDirectory)
    guard !expanded.isEmpty else { return paths.defaultRecords }
    let target = URL(fileURLWithPath: expanded)
    var isDir: ObjCBool = false
    if FileManager.default.fileExists(atPath: target.path, isDirectory: &isDir) {
        guard isDir.boolValue else {
            throw NSError(domain: "EyeBreak", code: 1, userInfo: [NSLocalizedDescriptionKey: "自定义记录路径不是文件夹：\(target.path)"])
        }
        return target
    }
    let parent = target.deletingLastPathComponent()
    var parentIsDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: parent.path, isDirectory: &parentIsDir), parentIsDir.boolValue else {
        throw NSError(domain: "EyeBreak", code: 2, userInfo: [NSLocalizedDescriptionKey: "找不到自定义记录目录的上级路径，请检查设置或磁盘挂载状态：\(target.path)"])
    }
    return target
}

/// 当用户配置了自定义记录目录（如 Obsidian / iCloud / Git 同步目录）时，同时将每日用屏统计和事件镜像至 `<自定义目录>/eye-stats/`。
func statsMirrorBase(debug: Bool, customDirectory: String) -> URL? {
    guard !debug, !demoVariant else { return nil }
    let expanded = expandPath(customDirectory)
    guard !expanded.isEmpty else { return nil }
    let root = URL(fileURLWithPath: expanded)
    var isDir: ObjCBool = false
    let parent = root.deletingLastPathComponent()
    guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDir) ? isDir.boolValue
        : (FileManager.default.fileExists(atPath: parent.path, isDirectory: &isDir) && isDir.boolValue) else { return nil }
    return root.appendingPathComponent("eye-stats")
}

// MARK: - 可选活动日志自动预填（ActivityDiary JSONL 接口）
// 支持开发者或本地 AI Agent（Claude Code / Codex / Cursor / 自定义脚本）按天写入 `<记录目录或数据目录>/activity-diary/YYYY-MM-DD.jsonl`。
// 单行 JSON 示例：{"time":"2026-12-30T14:20:00+08:00","type":"event","source":"Claude Code","summary":"完成计时状态机单元测试"}
// 支持 type = session_start / session_end / event / commit，自动配对进行中会话、按修改文件与提交哈希去重。无日志时静默返回空串。
struct DiaryItem: Equatable { let time: Date; let source: String; let text: String }

enum ActivityDiary {
    private static let isoPlain: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f }()

    static func parseTime(_ raw: String) -> Date? {
        var t = raw.trimmingCharacters(in: .whitespaces)
        if let dot = t.firstIndex(of: "."), let tz = t[dot...].firstIndex(where: { $0 == "+" || $0 == "-" || $0 == "Z" }) { t.removeSubrange(dot..<tz) }
        return isoPlain.date(from: t)
    }

    static func shortSource(_ raw: String, type: String) -> String {
        let a = raw.trimmingCharacters(in: .whitespaces)
        if type == "commit" && (a.isEmpty || a.lowercased() == "git") { return "提交" }
        return a.isEmpty ? "记录" : a
    }

    static func oneLine(_ raw: String, limit: Int = 90) -> String {
        let t = raw.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        return t.count > limit ? String(t.prefix(limit)) + "…" : t
    }

    static func dayFiles(directories: [URL], from: Date, to: Date) -> [URL] {
        var urls: [URL] = []
        var day = TimeFmt.cal.startOfDay(for: from)
        while day <= to {
            let name = "\(TimeFmt.day.string(from: day)).jsonl"
            for dir in directories { urls.append(dir.appendingPathComponent(name)) }
            day = TimeFmt.cal.date(byAdding: .day, value: 1, to: day)!
        }
        return urls
    }

    static func items(from: Date, to: Date, files: [URL]) -> [DiaryItem] {
        let lo = from.addingTimeInterval(-60), hi = to.addingTimeInterval(60)
        var records: [[String: Any]] = []
        for url in files {
            guard let data = try? Data(contentsOf: url), data.count < 50_000_000 else { continue }
            for line in data.split(separator: 0x0A) {
                guard let obj = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any] else { continue }
                records.append(obj)
            }
        }
        let ended = Set(records.filter { ($0["type"] as? String) == "session_end" }.compactMap { $0["id"] as? String })
        var commits: [(Date, [String: Any])] = []
        var out: [DiaryItem] = []
        var touched = Set<String>(), mentioned: [String] = []
        for r in records {
            let type = (r["type"] as? String ?? "event").trimmingCharacters(in: .whitespaces)
            guard let time = (r["time"] as? String).flatMap(parseTime), time >= lo, time <= hi else { continue }
            let summary = (r["summary"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let request = (r["request"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let intent = (r["intent"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let rawSource = (r["source"] as? String) ?? (r["agent"] as? String) ?? (r["AI"] as? String) ?? ""
            let src = shortSource(rawSource, type: type)
            switch type {
            case "commit": commits.append((time, r)); continue
            case "session_end", "event":
                let text = !intent.isEmpty ? intent : (!summary.isEmpty ? summary : request)
                guard !text.isEmpty else { continue }
                out.append(DiaryItem(time: time, source: src, text: oneLine(text)))
            case "session_start":
                if let id = r["id"] as? String, ended.contains(id) { continue }
                let text = !intent.isEmpty ? intent : (!request.isEmpty ? request : summary)
                guard !text.isEmpty else { continue }
                out.append(DiaryItem(time: time, source: src, text: "（进行中）" + oneLine(text)))
            default: continue
            }
            for f in (r["files_modified"] as? [String] ?? []) { touched.insert(f) }
            mentioned.append(summary)
        }
        for (time, r) in commits {
            let files = r["files"] as? [String] ?? []
            let hash = String((r["hash"] as? String ?? "").prefix(10))
            if files.contains(where: touched.contains) { continue }
            if hash.count >= 7, mentioned.contains(where: { $0.contains(String(hash.prefix(7))) }) { continue }
            let text = (r["summary"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (r["subject"] as? String ?? "")
            guard !text.isEmpty else { continue }
            let rawSource = (r["source"] as? String) ?? (r["agent"] as? String) ?? (r["AI"] as? String) ?? ""
            out.append(DiaryItem(time: time, source: shortSource(rawSource, type: "commit"), text: oneLine(text)))
        }
        out.sort { $0.time < $1.time }
        var seen = Set<String>()
        return out.filter { seen.insert($0.source + "\u{1F}" + $0.text.replacingOccurrences(of: "（进行中）", with: "")).inserted }
    }

    static func render(_ items: [DiaryItem]) -> String {
        items.map { "\(TimeFmt.hm.string(from: $0.time)) \($0.source)：\($0.text)" }.joined(separator: "\n")
    }

    static func prefill(paths: Paths, customRecordsDirectory: String, from: Date, to: Date) -> String {
        var dirs: [URL] = [paths.defaultActivityDiary]
        let expanded = expandPath(customRecordsDirectory)
        if !expanded.isEmpty {
            let customDir = URL(fileURLWithPath: expanded).appendingPathComponent("activity-diary")
            if customDir.standardizedFileURL != paths.defaultActivityDiary.standardizedFileURL {
                dirs.insert(customDir, at: 0)
            }
        }
        return render(items(from: from, to: to, files: dayFiles(directories: dirs, from: from, to: to)))
    }
}

func bundledPhrases() -> URL? {
    guard let r = Bundle.main.resourceURL else { return nil }
    let u = r.appendingPathComponent("phrases-default.txt")
    return FileManager.default.fileExists(atPath: u.path) ? u : nil
}

func bundledDefaultUser() -> String {
    if let r = Bundle.main.resourceURL, let s = try? String(contentsOf: r.appendingPathComponent("default-user.txt"), encoding: .utf8) {
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return ""
}

func loadConfig(_ p: Paths) -> Config? {
    guard let d = try? Data(contentsOf: p.config) else { return nil }
    return try? JSONDecoder().decode(Config.self, from: d)
}
func saveConfig(_ c: Config, _ p: Paths) {
    p.ensure()
    let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    if let d = try? e.encode(c) { try? d.write(to: p.config, options: .atomic) }
}

// MARK: - 统计

struct DailyStats: Codable {
    var date: String
    var user: String
    var tz: String = TimeFmt.timeZone.identifier
    var active_screen_min: Double = 0
    var longest_continuous_min: Double = 0
    var breaks_due = 0
    var breaks_manual = 0
    var breaks_completed = 0
    var breaks_skipped = 0
    var natural_breaks = 0
    var pauses = 0
    var first_active: String? = nil
    var last_active: String? = nil
    var hourly_active_min: [Double] = Array(repeating: 0, count: 24)
    var active_screen_sec: Double = 0
    var longest_continuous_sec: Double = 0
    var hourly_active_sec: [Double] = Array(repeating: 0, count: 24)
    var updated_at: String = ""
    var app_version: String = appVersion
    var source = "护眼休息 EyeBreak（仅统计键鼠活动中的用屏时间；离开超过暂停阈值不计）"

    init(date: String, user: String) { self.date = date; self.user = user; self.tz = TimeFmt.timeZone.identifier }
    mutating func addActive(_ sec: Double, at d: Date, ended end: Date? = nil) {
        active_screen_sec += sec
        hourly_active_sec[TimeFmt.hour(d)] += sec
        if first_active == nil { first_active = TimeFmt.hm.string(from: d) }
        last_active = TimeFmt.hm.string(from: end ?? d)
    }
    mutating func noteContinuous(_ sec: Double) { longest_continuous_sec = max(longest_continuous_sec, sec) }
    mutating func finalize(user u: String) {
        user = u
        tz = TimeFmt.timeZone.identifier
        app_version = appVersion
        func r(_ s: Double) -> Double { (s / 60 * 10).rounded() / 10 }
        active_screen_min = r(active_screen_sec)
        longest_continuous_min = r(longest_continuous_sec)
        hourly_active_min = hourly_active_sec.map(r)
        updated_at = TimeFmt.iso.string(from: Date())
    }
}

final class Store {
    let paths: Paths
    var userName: String
    var stats: DailyStats
    /// 可选同步镜像目录（当用户配置了自定义记录目录时，镜像到 `<customDir>/eye-stats/`）
    var mirrorBase: URL?
    init(paths: Paths, userName: String, mirrorBase: URL? = nil) {
        self.paths = paths; self.userName = userName; self.mirrorBase = mirrorBase
        paths.ensure()
        let day = TimeFmt.day.string(from: Date())
        stats = Store.loadDay(paths, day) ?? DailyStats(date: day, user: userName)
    }
    static func loadDay(_ p: Paths, _ day: String) -> DailyStats? {
        let u = p.dailyFile(day)
        guard let d = try? Data(contentsOf: u) else { return nil }
        if let s = try? JSONDecoder().decode(DailyStats.self, from: d) { return s }
        try? FileManager.default.moveItem(at: u, to: u.appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970))"))
        return nil
    }
    func today(_ now: Date = Date()) -> DailyStats {
        let day = TimeFmt.day.string(from: now)
        if stats.date != day { save(); stats = DailyStats(date: day, user: userName) }
        return stats
    }
    func mutate(_ f: (inout DailyStats) -> Void) { _ = today(); f(&stats) }
    /// 延后确认的一小段用屏可能跨越整点或午夜，按真实时段分摊到对应小时和日期。
    func account(seconds: Double, ending end: Date, continuous: Double) {
        guard seconds > 0 else { return }
        var cursor = end.addingTimeInterval(-seconds)
        while cursor < end {
            let next = min(TimeFmt.cal.dateInterval(of: .hour, for: cursor)?.end ?? end, end)
            guard next > cursor else { break }
            let day = TimeFmt.day.string(from: cursor)
            let length = next.timeIntervalSince(cursor)
            let sliceEnd = max(cursor, next.addingTimeInterval(-0.001))
            if day == stats.date {
                stats.addActive(length, at: cursor, ended: sliceEnd)
                stats.noteContinuous(continuous)
            } else {
                var old = Store.loadDay(paths, day) ?? DailyStats(date: day, user: userName)
                old.addActive(length, at: cursor, ended: sliceEnd)
                old.noteContinuous(max(0, continuous - end.timeIntervalSince(next)))
                old.finalize(user: userName)
                persist(old)
            }
            cursor = next
        }
    }
    func save() {
        stats.finalize(user: userName)
        persist(stats)
    }
    private func persist(_ stats: DailyStats) {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let d = try? e.encode(stats) {
            try? d.write(to: paths.dailyFile(stats.date), options: .atomic)
            if let dir = mirrorDir("daily") { try? d.write(to: dir.appendingPathComponent("\(stats.date).json"), options: .atomic) }
        }
    }
    func mirrorDir(_ kind: String) -> URL? {
        guard let base = mirrorBase else { return nil }
        let sub = userName.trimmingCharacters(in: .whitespacesAndNewlines)
        let dir = (sub.isEmpty ? base : base.appendingPathComponent(sub)).appendingPathComponent(kind)
        do { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) } catch { return nil }
        return dir
    }
    static func append(_ line: Data, to url: URL) {
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(line); try? h.close() }
    }
    func log(_ event: String, _ extra: [String: Any] = [:]) {
        var o: [String: Any] = [:]
        for (k, v) in extra {
            if let d = v as? Double { o[k] = NSDecimalNumber(string: String(format: "%.2f", d)) }
            else if let a = v as? [Double] { o[k] = a.map { NSDecimalNumber(string: String(format: "%.2f", $0)) } }
            else { o[k] = v }
        }
        let now = Date()
        o["ts"] = TimeFmt.iso.string(from: now); o["date"] = TimeFmt.day.string(from: now)
        o["event"] = event
        if !userName.isEmpty { o["user"] = userName }
        guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes]) else { return }
        var line = d; line.append(0x0A)
        Store.append(line, to: paths.events)
        if let dir = mirrorDir("events") { Store.append(line, to: dir.appendingPathComponent("\(o["date"] as? String ?? TimeFmt.day.string(from: now)).jsonl")) }
    }
}

// MARK: - 工作块及 24 小时可视化时间轴

struct WorkBlock {
    var startMinute: Int
    var endMinute: Int
    var content: String
    var sourceLine: Int = -1
    var startDatePrefix: String? = nil
    var actualStartMinute: Int? = nil
    static func parse(_ text: String) -> [WorkBlock] {
        let pattern = try! NSRegularExpression(pattern: "(?<!\\\\)\\|")
        return text.components(separatedBy: .newlines).enumerated().compactMap { index, line in
            guard line.hasPrefix("|") else { return nil }
            let ns = line as NSString
            let matches = pattern.matches(in: line, range: NSRange(location: 0, length: ns.length))
            guard matches.count >= 5 else { return nil }
            var cells: [String] = []
            for i in 0..<4 {
                let from = matches[i].range.location + 1, to = matches[i+1].range.location
                cells.append(ns.substring(with: NSRange(location: from, length: to-from)).trimmingCharacters(in: .whitespaces))
            }
            func minute(_ value: String) -> Int? {
                let token = value.components(separatedBy: " ").last ?? value
                let parts = token.split(separator: ":"); guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]), (0...23).contains(h), (0...59).contains(m) else { return nil }
                return h * 60 + m
            }
            guard let start = minute(cells[0]), let end = minute(cells[1]), !cells[3].isEmpty else { return nil }
            let crosses = cells[0].contains(" ")
            return WorkBlock(startMinute: crosses ? 0 : start, endMinute: end, content: cells[3].replacingOccurrences(of: "\\|", with: "|"), sourceLine: index, startDatePrefix: crosses ? String(cells[0].split(separator: " ").first ?? "") : nil, actualStartMinute: crosses ? start : nil)
        }.sorted { $0.startMinute < $1.startMinute }
    }
}

final class TimelineView: NSView {
    var blocks: [WorkBlock] { didSet { updateHeight() } }; let now: Date
    var editing = false
    var onSelect: ((Int?, Int) -> Void)?
    let hourHeight: CGFloat = 88
    override var isFlipped: Bool { true }
    init(blocks: [WorkBlock], now: Date) { self.blocks = blocks; self.now = now; super.init(frame: NSRect(x: 0, y: 0, width: 700, height: 24 * 88 + 30)) }
    required init?(coder: NSCoder) { nil }
    func textHeight(_ block: WorkBlock) -> CGFloat {
        let text = "00:00–00:00  " + block.content
        let bounds = (text as NSString).boundingRect(with: NSSize(width: max(80, self.bounds.width - 112), height: 10000), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium)])
        return ceil(bounds.height) + 12
    }
    func height(_ block: WorkBlock) -> CGFloat { max(26, max(CGFloat(max(0, block.endMinute - block.startMinute)) * hourHeight / 60 - 2, textHeight(block))) }
    func yPosition(_ minute: Int) -> CGFloat {
        let extra = blocks.filter { $0.endMinute <= minute }.reduce(CGFloat(0)) { partial, block in
            let natural = CGFloat(max(0, block.endMinute - block.startMinute)) * hourHeight / 60
            return partial + max(0, height(block) + 2 - natural)
        }
        return 10 + CGFloat(minute) * hourHeight / 60 + extra
    }
    func updateHeight() { let h = yPosition(1440) + 20; if abs(frame.height - h) > 0.5 { setFrameSize(NSSize(width: frame.width, height: h)) }; needsDisplay = true }
    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize) }
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard point.x >= 70 else { return }
        let index = blocks.indices.reversed().first { i in
            let item = blocks[i], top = yPosition(item.startMinute)
            return point.y >= top && point.y <= top + height(item)
        }
        var low = 0, high = 1439
        while low < high { let middle = (low + high) / 2; if yPosition(middle) < point.y { low = middle + 1 } else { high = middle } }
        let minute = low
        if editing { onSelect?(index, minute); return }
        guard let i = index else { return }
        let block = blocks[i]
        let a = NSAlert(); a.messageText = String(format: "%02d:%02d–%02d:%02d", block.startMinute/60, block.startMinute%60, block.endMinute/60, block.endMinute%60); a.informativeText = block.content; a.runModal()
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill(); dirtyRect.fill()
        let textColor = NSColor.secondaryLabelColor
        for hour in 0...24 {
            let y = yPosition(hour * 60)
            NSColor.separatorColor.withAlphaComponent(0.45).setStroke()
            let line = NSBezierPath(); line.move(to: NSPoint(x: 70, y: y)); line.line(to: NSPoint(x: bounds.width-15, y: y)); line.lineWidth = 0.5; line.stroke()
            if hour < 24 { (String(format: "%02d:00", hour) as NSString).draw(at: NSPoint(x: 12, y: y-7), withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular), .foregroundColor: textColor]) }
        }
        for block in blocks {
            let y = yPosition(block.startMinute)
            let rect = NSRect(x: 74, y: y+1, width: max(100, bounds.width-96), height: height(block))
            NSColor.systemBlue.withAlphaComponent(0.14).setFill(); NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
            NSColor.systemBlue.withAlphaComponent(0.7).setStroke(); NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).stroke()
            let start = String(format: "%02d:%02d", block.startMinute/60, block.startMinute%60)
            let end = String(format: "%02d:%02d", block.endMinute/60, block.endMinute%60)
            let para = NSMutableParagraphStyle(); para.lineBreakMode = .byWordWrapping
            let title = "\(start)–\(end)  \(block.content)" as NSString
            title.draw(in: rect.insetBy(dx: 8, dy: 4), withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.labelColor, .paragraphStyle: para])
        }
        let components = TimeFmt.cal.dateComponents([.hour, .minute], from: now)
        let minute = (components.hour ?? 0)*60 + (components.minute ?? 0)
        let y = yPosition(minute)
        NSColor.systemRed.setStroke(); let current = NSBezierPath(); current.move(to: NSPoint(x: 70, y: y)); current.line(to: NSPoint(x: bounds.width-15, y: y)); current.lineWidth = 1; current.stroke()
    }
}

final class WorkBlockEditor: NSView {
    let content = NSTextView(frame: NSRect(x: 0, y: 0, width: 440, height: 120))
    let start = NSTextField(frame: NSRect(x: 0, y: 0, width: 150, height: 28))
    let end = NSTextField(frame: NSRect(x: 0, y: 0, width: 150, height: 28))
    init(isNew: Bool, text: String, minute: Int, existingStart: Int? = nil, existingEnd: Int? = nil) {
        super.init(frame: NSRect(x: 0, y: 0, width: 440, height: 220))
        do {
            let sl = NSTextField(labelWithString: "开始时间（HH:mm）"); sl.frame = NSRect(x: 0, y: 198, width: 155, height: 20); addSubview(sl)
            let el = NSTextField(labelWithString: "结束时间（HH:mm）"); el.frame = NSRect(x: 225, y: 198, width: 155, height: 20); addSubview(el)
            start.frame = NSRect(x: 0, y: 166, width: 200, height: 26); end.frame = NSRect(x: 225, y: 166, width: 200, height: 26)
            let rounded = minute / 5 * 5, endValue = min(1439, minute / 5 * 5 + 30)
            let a = existingStart ?? rounded, b = existingEnd ?? endValue
            start.stringValue = String(format: "%02d:%02d", a/60, a%60); end.stringValue = String(format: "%02d:%02d", b/60, b%60)
            addSubview(start); addSubview(end)
        }
        let label = NSTextField(labelWithString: "工作内容"); label.frame = NSRect(x: 0, y: 136, width: 140, height: 20); addSubview(label)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 440, height: 130)); scroll.borderType = .bezelBorder; scroll.hasVerticalScroller = true; scroll.autoresizingMask = [.width]
        content.isEditable = true; content.isSelectable = true; content.font = .systemFont(ofSize: 15); content.string = text
        content.isVerticallyResizable = true; content.isHorizontallyResizable = false; content.autoresizingMask = [.width]
        content.minSize = NSSize(width: 0, height: 130); content.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        content.textContainer?.containerSize = NSSize(width: 440, height: CGFloat.greatestFiniteMagnitude); content.textContainer?.widthTracksTextView = true
        scroll.documentView = content; addSubview(scroll)
    }
    required init?(coder: NSCoder) { nil }
}

final class TimelineController: NSObject {
    let window: NSWindow
    let file: URL
    let userName: String
    let day: String
    let view: TimelineView
    let edit = NSButton(title: "编辑", target: nil, action: nil)
    let save = NSButton(title: "保存", target: nil, action: nil)
    let cancel = NSButton(title: "取消", target: nil, action: nil)
    var original: String
    var blocks: [WorkBlock]
    var changed: Set<Int> = []
    var added: [WorkBlock] = []
    init(userName: String, stats: DailyStats, blocks: [WorkBlock], now: Date, file: URL, original: String) {
        self.file = file; self.original = original; self.blocks = blocks; self.userName = userName; self.day = TimeFmt.day.string(from: now)
        view = TimelineView(blocks: blocks, now: now)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 700), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        super.init()
        let titleUser = userName.trimmingCharacters(in: .whitespacesAndNewlines)
        window.title = titleUser.isEmpty ? "今日统计 · \(day)" : "今日统计 · \(titleUser) · \(day)"
        window.isReleasedWhenClosed = false
        let header = NSTextField(labelWithString: "今日时间轴  ·  活跃用屏 \(String(format: "%.1f", stats.active_screen_min)) 分钟  ·  完成休息 \(stats.breaks_completed) 次")
        header.font = .systemFont(ofSize: 16, weight: .semibold)
        edit.target = self; edit.action = #selector(startEditing); save.target = self; save.action = #selector(saveEditing); cancel.target = self; cancel.action = #selector(cancelEditing)
        save.isHidden = true; cancel.isHidden = true
        let top = NSStackView(views: [header, NSView(), edit, save, cancel]); top.orientation = .horizontal; top.spacing = 8
        let note = NSTextField(labelWithString: "蓝色为已记录时间块；空白表示无工作记录。编辑时点时间块修改，点空白处新增。")
        note.font = .systemFont(ofSize: 12); note.textColor = .secondaryLabelColor
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.borderType = .noBorder
        view.autoresizingMask = [.width]; scroll.documentView = view; view.updateHeight()
        view.onSelect = { [weak self] index, minute in self?.select(index: index, minute: minute) }
        let stack = NSStackView(views: [top, note, scroll]); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 9
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 18, bottom: 16, right: 18)
        top.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -36).isActive = true
        scroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -36).isActive = true
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 350).isActive = true
        window.contentView = stack; window.center()
        let currentHour = TimeFmt.cal.component(.hour, from: now)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, CGFloat(currentHour - 4) * view.hourHeight))); scroll.reflectScrolledClipView(scroll.contentView)
    }
    func show() { NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil) }
    @objc func startEditing() { view.editing = true; edit.isHidden = true; save.isHidden = false; cancel.isHidden = false }
    @objc func cancelEditing() { blocks = WorkBlock.parse(original); changed.removeAll(); added.removeAll(); finishEditing() }
    func finishEditing() { view.blocks = blocks; view.needsDisplay = true; view.editing = false; edit.isHidden = false; save.isHidden = true; cancel.isHidden = true }
    func select(index: Int?, minute: Int) {
        let alert = NSAlert(); alert.messageText = index == nil ? "新增时间块" : "修改工作内容"
        let existing = index.map { blocks[$0] }
        let editor = WorkBlockEditor(isNew: index == nil, text: existing?.content ?? "", minute: minute, existingStart: existing.map { $0.actualStartMinute ?? $0.startMinute }, existingEnd: existing?.endMinute)
        alert.accessoryView = editor
        alert.addButton(withTitle: "确定"); alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let text = editor.content.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { notice("请填写工作内容"); return }
        func parseTime(_ text: String) -> Int? { let p = text.split(separator: ":"); guard p.count == 2, let h = Int(p[0]), let m = Int(p[1]), (0...23).contains(h), (0...59).contains(m) else { return nil }; return h*60+m }
        guard let a = parseTime(editor.start.stringValue), let b = parseTime(editor.end.stringValue) else { notice("请输入有效的开始和结束时间"); return }
        let crosses = index.map { blocks[$0].startDatePrefix != nil } ?? false
        guard crosses || a < b else { notice("结束时间必须晚于开始时间"); return }
        guard !crosses || a >= b else { notice("跨天记录的开始时间应在前一天，请调整开始时间"); return }
        let displayStart = crosses ? 0 : a
        guard !blocks.indices.contains(where: { $0 != index && displayStart < blocks[$0].endMinute && b > blocks[$0].startMinute }) else { notice("时间段与已有记录重叠，请调整时间"); return }
        if let i = index {
            blocks[i].startMinute = displayStart; blocks[i].endMinute = b; blocks[i].actualStartMinute = crosses ? a : nil; blocks[i].content = text
            if blocks[i].sourceLine >= 0 { changed.insert(blocks[i].sourceLine) }
        } else { blocks.append(WorkBlock(startMinute: a, endMinute: b, content: text)) }
        view.blocks = blocks; view.needsDisplay = true
    }
    func notice(_ text: String) { let a = NSAlert(); a.messageText = text; a.runModal() }
    func rendered() throws -> String {
        var lines = original.components(separatedBy: .newlines)
        let pattern = try NSRegularExpression(pattern: "(?<!\\\\)\\|")
        func clean(_ value: String) -> String { value.replacingOccurrences(of: "|", with: "\\|").components(separatedBy: .newlines).joined(separator: " ") }
        for block in blocks where changed.contains(block.sourceLine) {
            guard lines.indices.contains(block.sourceLine) else { throw NSError(domain: "记录", code: 1, userInfo: [NSLocalizedDescriptionKey: "原记录已变化"]) }
            let line = lines[block.sourceLine] as NSString; let matches = pattern.matches(in: line as String, range: NSRange(location: 0, length: line.length))
            guard matches.count >= 5 else { throw NSError(domain: "记录", code: 1, userInfo: [NSLocalizedDescriptionKey: "原记录格式有误"]) }
            let actualStart = block.actualStartMinute ?? block.startMinute
            let startTime = String(format: "%02d:%02d", actualStart / 60, actualStart % 60)
            let startValue = block.startDatePrefix.map { $0 + " " + startTime } ?? startTime
            let endValue = String(format: "%02d:%02d", block.endMinute / 60, block.endMinute % 60)
            var duration = block.startDatePrefix == nil ? block.endMinute - actualStart : 1440 - actualStart + block.endMinute
            func oldCell(_ i: Int) -> String {
                let from = matches[i].range.location + 1
                return line.substring(with: NSRange(location: from, length: matches[i+1].range.location - from)).trimmingCharacters(in: .whitespaces)
            }
            if oldCell(0) == startValue && oldCell(1) == endValue, let value = Int(oldCell(2).prefix(while: { $0.isNumber })) {
                duration = value
            }
            let prefix = line.substring(to: matches[0].range.location + 1)
            let suffix = line.substring(from: matches[4].range.location)
            lines[block.sourceLine] = prefix + " \(startValue) | \(endValue) | \(duration) 分钟 | \(clean(block.content)) " + suffix
        }
        let newBlocks = blocks.filter { $0.sourceLine < 0 }
        if !newBlocks.isEmpty {
            let headingUser = userName.trimmingCharacters(in: .whitespacesAndNewlines)
            let heading = headingUser.isEmpty ? "# \(day) 工作时间块记录" : "# \(day) \(headingUser)工作时间块记录"
            if original.isEmpty { lines = [heading, "", "| 记录开始时间 | 记录结束时间 | 工作时长 | 工作内容 |", "| --- | --- | --- | --- |", ""] }
            guard let tableEnd = lines.lastIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("|") }) else {
                throw NSError(domain: "记录", code: 2, userInfo: [NSLocalizedDescriptionKey: "找不到工作记录表格，未修改文件"])
            }
            var insertAt = tableEnd + 1
            for block in newBlocks {
                let start = String(format: "%02d:%02d", block.startMinute/60, block.startMinute%60), end = String(format: "%02d:%02d", block.endMinute/60, block.endMinute%60)
                lines.insert("| \(start) | \(end) | \(block.endMinute-block.startMinute) 分钟 | \(clean(block.content)) |", at: insertAt); insertAt += 1
            }
        }
        return lines.joined(separator: "\n") + (lines.last == "" ? "" : "\n")
    }
    @objc func saveEditing() {
        do {
            let current = FileManager.default.fileExists(atPath: file.path) ? try String(contentsOf: file, encoding: .utf8) : ""
            guard current == original else { notice("记录文件已被其他程序修改，请取消编辑并重新打开今日统计后再试"); return }
            let result = try rendered(); try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try result.write(to: file, atomically: true, encoding: .utf8)
            original = result; blocks = WorkBlock.parse(result); changed.removeAll(); added.removeAll(); finishEditing()
        } catch { notice("保存失败：\(error.localizedDescription)") }
    }
}

struct RuntimeCheckpoint: Codable {
    var userName: String; var blockStart: Date; var remaining: Double; var skips: Int; var savedAt: Date
    var blockActiveSec: Double? = nil
    var meter: ActivityMeter? = nil
}

// 原创菜单栏猫头：模板图随系统深浅色自动适配，每 5 秒眨眼一次。
func catStatusImage(blinking: Bool) -> NSImage {
    let image = NSImage(size: NSSize(width: 23, height: 18), flipped: false) { _ in
        NSColor.black.setFill(); NSColor.black.setStroke()
        let face = NSBezierPath(); face.move(to: NSPoint(x: 3.5, y: 8.3))
        face.curve(to: NSPoint(x: 5.2, y: 14.1), controlPoint1: NSPoint(x: 3.3, y: 11), controlPoint2: NSPoint(x: 3.8, y: 13.2))
        face.line(to: NSPoint(x: 5.4, y: 17)); face.line(to: NSPoint(x: 8.2, y: 15.3))
        face.curve(to: NSPoint(x: 14.8, y: 15.3), controlPoint1: NSPoint(x: 10.1, y: 15.9), controlPoint2: NSPoint(x: 12.9, y: 15.9))
        face.line(to: NSPoint(x: 17.6, y: 17)); face.line(to: NSPoint(x: 17.8, y: 14.1))
        face.curve(to: NSPoint(x: 19.5, y: 8.3), controlPoint1: NSPoint(x: 19.2, y: 13.2), controlPoint2: NSPoint(x: 19.7, y: 11))
        face.curve(to: NSPoint(x: 11.5, y: 2.0), controlPoint1: NSPoint(x: 19.6, y: 4.3), controlPoint2: NSPoint(x: 16.6, y: 2.0))
        face.curve(to: NSPoint(x: 3.5, y: 8.3), controlPoint1: NSPoint(x: 6.4, y: 2.0), controlPoint2: NSPoint(x: 3.4, y: 4.3)); face.close(); face.fill()
        let whiskers = NSBezierPath(); whiskers.lineWidth = 0.9; whiskers.lineCapStyle = .round
        for (a,b) in [(NSPoint(x:1,y:7),NSPoint(x:4.6,y:6.7)),(NSPoint(x:1.6,y:4.8),NSPoint(x:4.8,y:5.5)),(NSPoint(x:22,y:7),NSPoint(x:18.4,y:6.7)),(NSPoint(x:21.4,y:4.8),NSPoint(x:18.2,y:5.5))] { whiskers.move(to:a); whiskers.line(to:b) }; whiskers.stroke()
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current?.compositingOperation = .clear
        if blinking {
            let eyes = NSBezierPath(); eyes.lineWidth = 1.2; eyes.lineCapStyle = .round
            eyes.move(to: NSPoint(x: 6.9, y: 9.3)); eyes.curve(to: NSPoint(x: 9.7, y: 9.3), controlPoint1: NSPoint(x: 7.7, y: 8.4), controlPoint2: NSPoint(x: 8.9, y: 8.4))
            eyes.move(to: NSPoint(x: 13.3, y: 9.3)); eyes.curve(to: NSPoint(x: 16.1, y: 9.3), controlPoint1: NSPoint(x: 14.1, y: 8.4), controlPoint2: NSPoint(x: 15.3, y: 8.4)); eyes.stroke()
        } else {
            NSBezierPath(ovalIn: NSRect(x: 6.8, y: 8, width: 3.3, height: 4.6)).fill()
            NSBezierPath(ovalIn: NSRect(x: 12.9, y: 8, width: 3.3, height: 4.6)).fill()
        }
        let mouth = NSBezierPath(); mouth.lineWidth = 0.75; mouth.lineCapStyle = .round
        mouth.move(to: NSPoint(x: 10.1, y: 5.7)); mouth.curve(to: NSPoint(x: 12.9, y: 5.7), controlPoint1: NSPoint(x: 10.6, y: 4.8), controlPoint2: NSPoint(x: 12.4, y: 4.8)); mouth.stroke()
        NSGraphicsContext.restoreGraphicsState()
        if !blinking { NSColor.black.setFill(); NSBezierPath(ovalIn:NSRect(x:8, y:9, width:1, height:2.5)).fill(); NSBezierPath(ovalIn:NSRect(x:14, y:9, width:1, height:2.5)).fill() }
        return true
    }
    image.isTemplate = true; image.accessibilityDescription = "护眼休息小猫"; return image
}

// MARK: - 空闲时间（IOKit HIDIdleTime，免辅助功能与输入监控权限）

func hidIdleSeconds() -> Double {
    let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
    defer { IOObjectRelease(svc) }
    if svc != 0, let v = IORegistryEntryCreateCFProperty(svc, "HIDIdleTime" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber {
        return v.doubleValue / 1_000_000_000
    }
    return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
}

// MARK: - 遮罩界面

final class FlippedView: NSView { override var isFlipped: Bool { true } }

final class OverlayWindow: NSWindow {
    var onEsc: (() -> Void)?
    var onCmdReturn: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func fieldEditor(_ createFlag: Bool, for object: Any?) -> NSText? {
        let editor = super.fieldEditor(createFlag, for: object)
        if let tv = editor as? NSTextView {
            tv.insertionPointColor = .white
        }
        return editor
    }
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        if (e.keyCode == 36 || e.keyCode == 76), e.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command), let save = onCmdReturn {
            save(); return true
        }
        return super.performKeyEquivalent(with: e)
    }
    override func keyDown(with e: NSEvent) { if e.keyCode == 53 { onEsc?() } }
    override func cancelOperation(_ sender: Any?) { onEsc?() }
}

enum OverlayStyle { case standard, minimal }

struct SkipProgress {
    var remaining: Int
    var total: Int
}

enum OverlayCopy {
    static let fallbackPhrase = "该休息一下啦，看看远处吧。"
    static func headline(_ phrase: String) -> String {
        let t = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? fallbackPhrase : t
    }
    static func headlineMaxWidth(screenWidth: CGFloat) -> CGFloat {
        min(screenWidth * 0.72, 1280)
    }
    static func skipTitle(minutes: Double) -> String {
        let m = minutes == minutes.rounded() ? String(Int(minutes)) : String(format: "%.1f", minutes)
        return "跳过（\(m) 分钟后提醒）"
    }
    static func decreasingProgress(sequenceCount: Int, consecutiveSkips: Int) -> SkipProgress? {
        guard sequenceCount > 0, consecutiveSkips < sequenceCount else { return nil }
        return SkipProgress(remaining: sequenceCount - consecutiveSkips, total: sequenceCount)
    }
    static func countdownText(remaining: Double) -> String {
        let s = max(0, Int(remaining.rounded(.up)))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

final class CapsuleOutlineButton: NSButton {
    override var intrinsicContentSize: NSSize {
        let font = NSFont.systemFont(ofSize: 18, weight: .regular)
        let text = attributedTitle.string.isEmpty ? title : attributedTitle.string
        let s = (text as NSString).size(withAttributes: [.font: font])
        return NSSize(width: ceil(s.width) + 88, height: 56)
    }
    func applyMinimalStyle(title: String) {
        self.title = title
        isBordered = false
        isTransparent = false
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.borderWidth = 1.5
        layer?.borderColor = NSColor.white.withAlphaComponent(0.70).cgColor
        layer?.backgroundColor = NSColor.clear.cgColor
        focusRingType = .none
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 18, weight: .regular),
            .foregroundColor: NSColor.white.withAlphaComponent(0.96),
        ])
        invalidateIntrinsicContentSize()
    }
    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
    }
}

final class SkipPillView: NSView {
    var filled = true
    override var intrinsicContentSize: NSSize { NSSize(width: 36, height: 11) }
    override func draw(_ dirtyRect: NSRect) {
        let sage = NSColor(calibratedRed: 0.69, green: 0.80, blue: 0.69, alpha: 1)
        let path = NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        if filled {
            sage.setFill(); path.fill()
        } else {
            sage.withAlphaComponent(0.22).setFill(); path.fill()
            sage.withAlphaComponent(0.50).setStroke(); path.lineWidth = 1; path.stroke()
        }
    }
}

final class SkipPillsView: NSStackView {
    let remaining: Int
    let total: Int
    let countLabel: NSTextField
    init(remaining: Int, total: Int) {
        self.remaining = remaining
        self.total = total
        let label = NSTextField(labelWithString: "还可跳过 \(remaining) 次")
        label.font = .systemFont(ofSize: 16, weight: .regular)
        label.textColor = NSColor.white.withAlphaComponent(0.62)
        label.isSelectable = false
        countLabel = label
        super.init(frame: .zero)
        orientation = .horizontal
        alignment = .centerY
        spacing = 16
        let pills = NSStackView()
        pills.orientation = .horizontal
        pills.alignment = .centerY
        pills.spacing = 10
        for i in 0..<total {
            let pill = SkipPillView()
            pill.filled = i < remaining
            pills.addArrangedSubview(pill)
        }
        addArrangedSubview(pills)
        addArrangedSubview(label)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

final class RecordingPlanCheck: NSButton {
    override func draw(_ dirtyRect: NSRect) {
        let box = NSBezierPath(roundedRect:NSRect(x:2,y:bounds.midY-16,width:32,height:32), xRadius:7,yRadius:7)
        NSColor.white.withAlphaComponent(0.48).setStroke()
        box.lineWidth = 1.7
        box.stroke()
        if state == .on {
            ("✓" as NSString).draw(at:NSPoint(x:6,y:bounds.midY-17),withAttributes:[.font:NSFont.systemFont(ofSize:26), .foregroundColor:NSColor.white])
        }
        let para = NSMutableParagraphStyle(); para.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key:Any] = [.font:font ?? NSFont.systemFont(ofSize:28), .foregroundColor:NSColor.white.withAlphaComponent(0.93), .paragraphStyle:para]
        let height = (title as NSString).size(withAttributes:attributes).height
        (title as NSString).draw(in:NSRect(x:56,y:(bounds.height-height)/2,width:bounds.width-56,height:height),withAttributes:attributes)
    }
}

/// 正常到点与自然休息回填共用同一 1448 × 1086 设计坐标系。
final class PromptButton: NSButton {
    enum Kind { case primary, secondary, suggestion }
    var kind = Kind.secondary
    static let sage = NSColor(srgbRed: 0.69, green: 0.80, blue: 0.63, alpha: 1)
    override func draw(_ dirtyRect: NSRect) {
        let filled = kind == .primary || (kind == .suggestion && state == .on)
        let radius: CGFloat = kind == .suggestion ? 26 : 32
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: radius, yRadius: radius)
        (filled ? Self.sage : NSColor.white.withAlphaComponent(0.045)).setFill()
        path.fill()
        if isHighlighted { NSColor.white.withAlphaComponent(0.14).setFill(); path.fill() }
        if !filled {
            NSColor.white.withAlphaComponent(kind == .suggestion ? 0.22 : 0.45).setStroke()
            path.lineWidth = 1.6; path.stroke()
        }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font ?? NSFont.systemFont(ofSize: 30),
            .foregroundColor: filled ? NSColor.black.withAlphaComponent(0.88) : NSColor.white
        ]
        let size = (title as NSString).size(withAttributes: attributes)
        (title as NSString).draw(at: NSPoint(x: bounds.midX - size.width/2, y: bounds.midY - size.height/2), withAttributes: attributes)
    }
}

final class RestTextField: NSTextField {
    var onFocusChange: ((Bool) -> Void)?
    override var stringValue: String {
        didSet { superview?.needsLayout = true; superview?.needsDisplay = true }
    }
    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok {
            onFocusChange?(true)
            DispatchQueue.main.async { [weak self] in
                guard let self, let editor = self.currentEditor() else { return }
                (editor as? NSTextView)?.insertionPointColor = .white
                let len = (self.stringValue as NSString).length
                if len > 0 && editor.selectedRange.length == len {
                    editor.selectedRange = NSRange(location: len, length: 0)
                }
            }
        }
        return ok
    }
    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        onFocusChange?(false)
    }
}

/// 自然休息卡片内的可见自定义输入框：深色内凹底、清晰圆角边框、聚焦高亮环与末尾光标保护。
final class RestInputBox: NSView {
    override var isFlipped: Bool { true }
    let field = RestTextField()
    var isFocused = false { didSet { needsDisplay = true } }
    init(frame: NSRect, placeholder: String) {
        super.init(frame: frame)
        field.isEditable = true
        field.isSelectable = true
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.appearance = NSAppearance(named: .darkAqua)
        field.font = .systemFont(ofSize: 29)
        field.textColor = .white
        field.usesSingleLineMode = false
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        field.lineBreakMode = .byWordWrapping
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [.font: NSFont.systemFont(ofSize: 27), .foregroundColor: NSColor.white.withAlphaComponent(0.46)]
        )
        field.setAccessibilityLabel("休息时做了什么，可自定义输入，必填")
        field.onFocusChange = { [weak self] focused in self?.isFocused = focused }
        addSubview(field)
        needsLayout = true
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        let width = max(120, bounds.width - 44)
        let measured = field.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 220)).height ?? 36
        if !field.stringValue.isEmpty && measured > 46 {
            field.frame = NSRect(x: 22, y: 9, width: width, height: max(42, bounds.height - 18))
        } else {
            field.frame = NSRect(x: 22, y: round((bounds.height - 38) / 2), width: width, height: 42)
        }
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(field)
        if let editor = field.currentEditor() {
            (editor as? NSTextView)?.insertionPointColor = .white
            editor.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        let box = bounds.insetBy(dx: 2, dy: 2)
        if isFocused {
            let glow = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.8, dy: 0.8), xRadius: 16, yRadius: 16)
            PromptButton.sage.withAlphaComponent(0.20).setStroke()
            glow.lineWidth = 4
            glow.stroke()
        }
        let path = NSBezierPath(roundedRect: box, xRadius: 14, yRadius: 14)
        NSColor(srgbRed: 0.035, green: 0.04, blue: 0.045, alpha: 0.68).setFill()
        path.fill()
        let stroke = isFocused ? PromptButton.sage.withAlphaComponent(0.86) : NSColor.white.withAlphaComponent(0.32)
        stroke.setStroke()
        path.lineWidth = isFocused ? 1.8 : 1.5
        path.stroke()

        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            let textW = (text as NSString).size(withAttributes: [.font: field.font ?? NSFont.systemFont(ofSize: 29)]).width
            if textW < bounds.width - 420 {
                let hint = "可继续输入（顿号分隔，回车保存）" as NSString
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 21, weight: .regular),
                    .foregroundColor: NSColor.white.withAlphaComponent(0.36)
                ]
                let hs = hint.size(withAttributes: attrs)
                hint.draw(at: NSPoint(x: bounds.width - hs.width - 22, y: round((bounds.height - hs.height) / 2)), withAttributes: attrs)
            }
        }
    }
}

final class RecordingPrompt: NSView {
    override var isFlipped: Bool { true }
    let editor = NSTextView()
    var checks: [NSButton] = []
    var onSave: ((String) -> Void)?
    var onLater: (() -> Void)?
    let errorLabel = NSTextField(labelWithString: "")
    let placeholder = NSTextField(labelWithString: "写一句刚才做的事……")
    private(set) var rest: NSTextField?
    private(set) var restBox: RestInputBox?
    private(set) var suggestions: [PromptButton] = []
    private var cardY: CGFloat = 353
    private var cardHeight: CGFloat = 309
    private var progress: SkipProgress?
    let planRows = FlippedView(frame: NSRect(x: 0, y: 0, width: 340, height: 213))

    override func draw(_ dirtyRect: NSRect) {
        func card(_ rect: NSRect, accented: Bool = false) {
            let path = NSBezierPath(roundedRect: rect, xRadius: 21, yRadius: 21)
            let color = accented ? PromptButton.sage : NSColor.white
            color.withAlphaComponent(accented ? 0.07 : 0.05).setFill(); path.fill()
            color.withAlphaComponent(accented ? 0.46 : 0.14).setStroke()
            path.lineWidth = 1.6; path.stroke()
        }
        if restBox != nil { card(NSRect(x:81,y:232,width:1286,height:198), accented: true) }
        card(NSRect(x:81,y:cardY,width:860,height:cardHeight))
        card(NSRect(x:965,y:cardY,width:402,height:cardHeight))
        if let p = progress, p.total > 0 {
            let step = min(47, 440 / CGFloat(p.total))
            for i in 0..<p.total {
                let bar = NSRect(x:710+CGFloat(i)*step,y:871,width:step*0.86,height:16)
                PromptButton.sage.withAlphaComponent(i < p.remaining ? 1 : 0.2).setFill()
                NSBezierPath(roundedRect:bar,xRadius:4,yRadius:4).fill()
            }
        }
    }

    @discardableResult
    func label(_ text: String, _ frame: NSRect, _ size: CGFloat, _ alpha: CGFloat, _ weight: NSFont.Weight = .regular) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.frame = frame
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = .white.withAlphaComponent(alpha)
        addSubview(field)
        return field
    }
    @discardableResult
    func button(_ text: String, _ frame: NSRect, _ kind: PromptButton.Kind, action: Selector) -> PromptButton {
        let b = PromptButton(title: text, target: self, action: action)
        b.kind = kind
        b.frame = frame
        b.isBordered = false
        b.font = .systemFont(ofSize: kind == .suggestion ? 26 : kind == .primary ? 38 : 34, weight: kind == .primary ? .semibold : .medium)
        addSubview(b)
        return b
    }

    private func makeRestField() {
        label("休息时做了什么？", NSRect(x:113,y:254,width:270,height:46), 32, 0.95, .medium)
        label("点选标签或自由输入", NSRect(x:382,y:262,width:260,height:34), 22, 0.50, .regular)
        let box = RestInputBox(
            frame: NSRect(x: 111, y: 318, width: 1226, height: 90),
            placeholder: "输入自定义休息内容（如：散步、撸猫、拿快递），也可点选上方标签……"
        )
        let input = box.field
        input.target = self; input.action = #selector(save)
        restBox = box; rest = input; addSubview(box)
        let tags: [(String, CGFloat)] = [("喝水", 114), ("远眺", 114), ("走动", 114), ("伸懒腰", 132), ("吃饭", 114)]
        var x: CGFloat = 1337 - tags.reduce(0) { $0 + $1.1 } - CGFloat(tags.count - 1) * 12
        for (name, w) in tags {
            let b = button(name, NSRect(x:x,y:250,width:w,height:52), .suggestion, action:#selector(pickRest(_:)))
            b.setButtonType(.toggle)
            suggestions.append(b)
            x += w + 12
        }
        NotificationCenter.default.addObserver(self, selector:#selector(restChanged), name:NSControl.textDidChangeNotification, object:input)
    }
    private var restItems: [String] {
        (rest?.stringValue ?? "").components(separatedBy:CharacterSet(charactersIn:"、，,；;")).map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
    @objc func restChanged() {
        let items = restItems
        for b in suggestions { b.state = items.contains(b.title) ? .on : .off }
        if !items.isEmpty && errorLabel.stringValue == "请写下或点选刚才的休息活动" { errorLabel.stringValue = "" }
        restBox?.needsLayout = true
        restBox?.needsDisplay = true
    }
    @objc func pickRest(_ sender: NSButton) {
        guard let rest else { return }
        var items = restItems
        if items.contains(sender.title) { items.removeAll { $0 == sender.title } }
        else { items.append(sender.title) }
        rest.stringValue = items.joined(separator:"、")
        window?.makeFirstResponder(rest)
        if let fieldEditor = rest.currentEditor() {
            (fieldEditor as? NSTextView)?.insertionPointColor = .white
            fieldEditor.string = rest.stringValue
            fieldEditor.selectedRange = NSRange(location: (rest.stringValue as NSString).length, length: 0)
        }
        restChanged()
    }

    func populate(interval: String, title: String, tasks: [String], later: String?, progress: SkipProgress?,
                  natural: Bool, away: String, next: String) {
        cardY = natural ? 452 : 353
        cardHeight = natural ? 301 : 309
        self.progress = natural ? nil : progress
        label(interval, NSRect(x:93,y:natural ? 64 : 165,width:1250,height:48), 34, 0.67, .medium)
        label(title, NSRect(x:92,y:natural ? 118 : 222,width:1270,height:95), 70, 0.97, .medium)
        if natural {
            let duration = label(away, NSRect(x:412,y:151,width:940,height:57), 35, 1, .medium)
            duration.textColor = PromptButton.sage
            makeRestField()
            label("离开前的工作 · 选填", NSRect(x:120,y:cardY+20,width:780,height:54), 32, 0.67, .medium)
        }
        let scroll = NSScrollView(frame: NSRect(x:120,y:cardY+(natural ? 80 : 26),width:780,height:natural ? 198 : 254))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        editor.minSize = NSSize(width: 0, height: scroll.contentSize.height)
        editor.maxSize = NSSize(width: scroll.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        editor.frame.size = scroll.contentSize
        editor.isRichText = false
        editor.drawsBackground = false
        editor.font = .systemFont(ofSize: 34)
        editor.textColor = .white
        editor.insertionPointColor = .white
        editor.isHorizontallyResizable = false
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.textContainer?.containerSize = NSSize(width: scroll.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.widthTracksTextView = true
        editor.setAccessibilityLabel(natural ? "离开前的工作，选填" : "刚才做了什么")
        scroll.documentView = editor
        addSubview(scroll)
        if natural { placeholder.stringValue = "补充离开前做的事（可不填）……" }
        placeholder.frame = NSRect(x:122,y:scroll.frame.minY,width:776,height:54)
        placeholder.font = editor.font
        placeholder.textColor = .white.withAlphaComponent(0.52)
        addSubview(placeholder, positioned: .below, relativeTo: scroll)
        NotificationCenter.default.addObserver(self, selector: #selector(changed), name: NSText.didChangeNotification, object: editor)
        label("今日计划", NSRect(x:991,y:cardY+20,width:350,height:54), 32, 0.67, .medium)
        let plan = NSScrollView(frame: NSRect(x:995,y:cardY+80,width:355,height:natural ? 205 : 213))
        plan.drawsBackground = false
        plan.hasVerticalScroller = true
        plan.autohidesScrollers = true
        plan.scrollerStyle = .overlay
        plan.documentView = planRows
        addSubview(plan)
        for task in tasks { appendPlan(task) }
        planRows.scroll(.zero)
        if natural {
            button("保存并继续工作", NSRect(x:509,y:823,width:429,height:89), .primary, action:#selector(save))
            label(next, NSRect(x:130,y:940,width:1188,height:49), 28, 0.68).alignment = .center
        } else {
            button("保存并开始休息", NSRect(x:later == nil ? 509 : 330,y:732,width:429,height:89), .primary, action:#selector(save))
            if let later { button(later, NSRect(x:790,y:732,width:326,height:88), .secondary, action:#selector(deferBreak)) }
            if let p = progress {
                label("还可跳过 \(p.remaining) 次", NSRect(x:420,y:856,width:265,height:49), 28, 0.84).alignment = .right
            }
        }
        errorLabel.frame = NSRect(x:120,y:cardY+cardHeight+9,width:810,height:52)
        errorLabel.font = .systemFont(ofSize:24)
        errorLabel.textColor = .systemOrange
        addSubview(errorLabel)
    }

    func appendPlan(_ task: String) {
        let box = RecordingPlanCheck(frame: NSRect(x: 0, y: CGFloat(checks.count) * 67 + 5, width: 337, height: 50))
        box.setButtonType(.toggle)
        box.title = task
        box.toolTip = task
        box.font = .systemFont(ofSize: 28)
        planRows.addSubview(box)
        checks.append(box)
        planRows.setFrameSize(NSSize(width: 340, height: max(213, CGFloat(checks.count) * 67)))
        box.scrollToVisible(box.bounds)
    }

    func configureWorkLog(_ overlay: BreakOverlay, tasks: [String], prefill: String) {
        editor.string = prefill
        if let sv = editor.enclosingScrollView {
            sv.tile()
            let w = min(780, sv.contentSize.width)
            editor.maxSize = NSSize(width: w, height: CGFloat.greatestFiniteMagnitude)
            editor.frame.size.width = w
            editor.textContainer?.containerSize = NSSize(width: w, height: CGFloat.greatestFiniteMagnitude)
        }
        changed()
        overlay.planNames = tasks
        let empty = label("暂无计划", NSRect(x: 993, y: cardY+97, width: 330, height: 48), 27, 0.55)
        empty.isHidden = !tasks.isEmpty
        overlay.planEmptyLabel = empty

        let add = NSButton(title: "＋ 添加项目", target: overlay, action: #selector(BreakOverlay.addTaskTapped))
        add.frame = NSRect(x: 1180, y: cardY+24, width: 172, height: 46)
        add.isBordered = false
        add.font = .systemFont(ofSize: 24, weight: .medium)
        add.contentTintColor = .white.withAlphaComponent(0.78)
        addSubview(add)
        overlay.addTaskButton = add
        let input = NSTextField(frame: NSRect(x: 965, y: cardY+315, width: 402, height: 47))
        input.appearance = NSAppearance(named: .darkAqua)
        input.font = .systemFont(ofSize: 26)
        input.textColor = .white
        input.placeholderString = "输入项目名称后回车"
        input.target = overlay
        input.action = #selector(BreakOverlay.addTaskTapped)
        input.isHidden = true
        addSubview(input)
        overlay.newTaskInput = input
        overlay.addTaskMessage = errorLabel
        errorLabel.frame.size.width = 810
        onSave = { [weak overlay] _ in overlay?.recordTapped() }
    }

    @objc func changed() { placeholder.isHidden = !editor.string.isEmpty }
    @objc func save() {
        let content = [editor.string.trimmingCharacters(in:.whitespacesAndNewlines)] + checks.filter { $0.state == .on }.map { $0.title }
        onSave?(content.filter { !$0.isEmpty }.joined(separator:"；"))
    }
    @objc func deferBreak() { onLater?() }
}

final class BreakOverlay: NSObject {
    var windows: [OverlayWindow] = []
    var countdowns: [NSTextField] = []
    let onSkip: (() -> Void)?
    var prompt: RecordingPrompt?
    var planNames: [String] = []
    var planEmptyLabel: NSTextField?
    var progressView: NSTextView?
    var onAddTask: ((String) throws -> Void)?
    var newTaskInput: NSTextField?
    var addTaskButton: NSButton?
    var addTaskMessage: NSTextField?
    var recordMessage: NSTextField?
    var restInput: NSTextField?
    var onRecord: ((String, String) -> Void)?
    var style: OverlayStyle = .standard
    var titleField: NSTextField?
    var skipButton: NSButton?
    var skipProgressView: SkipPillsView?
    var hintField: NSTextField?
    var presentWindows = true
    var progressText: String {
        get { progressView?.string ?? "" }
        set { progressView?.string = newValue; prompt?.changed() }
    }

    init(phrase: String, hint: String, skipTitle: String?, footnote: String, onSkip: (() -> Void)?, recordNatural: Bool? = nil, tasks: [String] = [], onAddTask: ((String) throws -> Void)? = nil, onRecord: ((String, String) -> Void)? = nil, prefill: String = "", style: OverlayStyle = .standard, skipProgress: SkipProgress? = nil, presentWindows: Bool = true, away: String = "", next: String = "") {
        let style: OverlayStyle = recordNatural == nil ? style : .minimal
        self.onSkip = recordNatural == true ? nil : onSkip; self.onRecord = onRecord; self.onAddTask = onAddTask
        self.style = style; self.presentWindows = presentWindows
        super.init()
        func makePage(in bounds: NSRect, natural: Bool) -> RecordingPrompt {
            let scale = min(0.65, bounds.width / 1448, bounds.height / 1086)
            let size = NSSize(width:1448*scale, height:1086*scale)
            let page = RecordingPrompt(frame:NSRect(x:((bounds.width-size.width)/2).rounded(),y:((bounds.height-size.height)/2).rounded(),width:size.width,height:size.height))
            page.bounds.size = NSSize(width:1448,height:1086)
            page.populate(interval:hint, title:phrase, tasks:tasks, later:skipTitle, progress:skipProgress,
                          natural:natural, away:away, next:next)
            page.onSave = { work in onRecord?(work, "") }
            prompt = page
            if !demoVariant { page.configureWorkLog(self, tasks: tasks, prefill: prefill) }
            page.onLater = self.onSkip
            progressView = page.editor
            restInput = page.rest
            recordMessage = page.errorLabel
            return page
        }
        let screenFrames = (!presentWindows && NSScreen.screens.isEmpty) ? [NSRect(x: 0, y: 0, width: 1512, height: 982)] : NSScreen.screens.map { $0.frame }
        for (i, screenFrame) in screenFrames.enumerated() {
            let w = OverlayWindow(contentRect: screenFrame, styleMask: [.borderless], backing: .buffered, defer: false)
            w.setFrame(screenFrame, display: false)
            w.level = .screenSaver
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.hidesOnDeactivate = false
            w.isReleasedWhenClosed = false
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            if self.onSkip != nil { w.onEsc = { [weak self] in self?.skipTapped() } }

            let root = NSVisualEffectView(frame: NSRect(origin: .zero, size: screenFrame.size))
            root.material = .fullScreenUI; root.blendingMode = .behindWindow; root.state = .active
            root.appearance = NSAppearance(named: .darkAqua)
            root.autoresizingMask = [.width, .height]
            let tint = NSView(frame: root.bounds); tint.autoresizingMask = [.width, .height]
            tint.wantsLayer = true
            let tintColor = style == .minimal
                ? NSColor(calibratedRed: 0.05, green: 0.05, blue: 0.055, alpha: 0.88)
                : NSColor(calibratedRed: 0.03, green: 0.06, blue: 0.08, alpha: 0.74)
            tint.layer?.backgroundColor = tintColor.cgColor
            root.addSubview(tint)

            if let natural = recordNatural {
                if i == 0 {
                    let p = makePage(in:root.bounds, natural:natural)
                    root.addSubview(p)
                    w.onCmdReturn = { [weak p] in p?.save() }
                }
                w.contentView = root
                if presentWindows {
                    if i == 0 { w.makeKeyAndOrderFront(nil) } else { w.orderFrontRegardless() }
                }
                windows.append(w)
                continue
            }
            if style == .minimal {
                let headline = OverlayCopy.headline(phrase)
                let short = headline.count <= 8
                let titleSize: CGFloat = screenFrame.width < 1300 ? (short ? 60 : 40) : (short ? 76 : 48)
                let maxTitle: CGFloat = OverlayCopy.headlineMaxWidth(screenWidth: screenFrame.width)
                let title = NSTextField(wrappingLabelWithString: "")
                title.isEditable = false; title.isBordered = false; title.isSelectable = false
                title.drawsBackground = false; title.alignment = .center
                title.preferredMaxLayoutWidth = maxTitle
                title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                title.translatesAutoresizingMaskIntoConstraints = false
                title.widthAnchor.constraint(lessThanOrEqualToConstant: maxTitle).isActive = true
                let para = NSMutableParagraphStyle()
                para.alignment = .center
                para.lineBreakMode = .byWordWrapping
                para.lineSpacing = short ? 0 : 6
                var attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: titleSize, weight: .light),
                    .foregroundColor: NSColor.white.withAlphaComponent(0.96),
                    .paragraphStyle: para,
                ]
                if short { attrs[.kern] = 8 }
                title.attributedStringValue = NSAttributedString(string: headline, attributes: attrs)
                if i == 0 { titleField = title }
                let leaf = NSTextField(labelWithString: "🌿")
                leaf.isEditable = false; leaf.isBordered = false; leaf.isSelectable = false
                leaf.drawsBackground = false; leaf.alignment = .center
                leaf.font = .systemFont(ofSize: 54, weight: .regular)
                leaf.textColor = NSColor.white.withAlphaComponent(1)
                let stack = NSStackView(views: [leaf, title])
                stack.orientation = .vertical; stack.alignment = .centerX; stack.spacing = 0
                stack.setCustomSpacing(22, after: leaf)
                let cd = NSTextField(labelWithString: "")
                cd.isEditable = false; cd.isBordered = false; cd.isSelectable = false
                cd.drawsBackground = false; cd.alignment = .center
                cd.font = .monospacedDigitSystemFont(ofSize: 64, weight: .light)
                cd.textColor = NSColor.white.withAlphaComponent(0.92)
                countdowns.append(cd)
                stack.addArrangedSubview(cd)
                stack.setCustomSpacing(32, after: title)
                if let t = skipTitle {
                    let b = CapsuleOutlineButton()
                    b.target = self; b.action = #selector(skipTapped)
                    b.applyMinimalStyle(title: t)
                    let sz = b.intrinsicContentSize
                    b.translatesAutoresizingMaskIntoConstraints = false
                    NSLayoutConstraint.activate([
                        b.widthAnchor.constraint(equalToConstant: max(sz.width, 280)),
                        b.heightAnchor.constraint(equalToConstant: 56),
                    ])
                    if i == 0 { skipButton = b }
                    stack.addArrangedSubview(b)
                    stack.setCustomSpacing(40, after: cd)
                    if let p = skipProgress, p.total > 0 {
                        let bar = SkipPillsView(remaining: p.remaining, total: p.total)
                        if i == 0 { skipProgressView = bar }
                        stack.addArrangedSubview(bar)
                        stack.setCustomSpacing(40, after: b)
                    }
                }
                stack.translatesAutoresizingMaskIntoConstraints = false
                root.addSubview(stack)
                NSLayoutConstraint.activate([
                    stack.centerXAnchor.constraint(equalTo: root.centerXAnchor),
                    stack.centerYAnchor.constraint(equalTo: root.centerYAnchor),
                    stack.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, multiplier: 0.9),
                ])
                w.contentView = root
                if presentWindows {
                    if i == 0 { w.makeKeyAndOrderFront(nil) } else { w.orderFrontRegardless() }
                }
                windows.append(w)
                continue
            }

            let maxW = min(screenFrame.width * 0.84, 1180)
            func label(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ alpha: CGFloat) -> NSTextField {
                let l = NSTextField(wrappingLabelWithString: s)
                l.alignment = .center; l.textColor = NSColor.white.withAlphaComponent(alpha)
                l.font = .systemFont(ofSize: size, weight: weight); l.preferredMaxLayoutWidth = maxW
                l.isSelectable = false
                return l
            }
            let leaf = label("🌿", 54, .regular, 1)
            let ph = label(phrase, screenFrame.width < 1300 ? 38 : 46, .semibold, 0.96)
            let hn = label("现在可以：\(hint)", 21, .regular, 0.78)
            if i == 0 { titleField = ph; hintField = hn }
            let cd = label("", 64, .light, 0.92)
            cd.font = .monospacedDigitSystemFont(ofSize: 64, weight: .light)
            countdowns.append(cd)
            let foot = label(footnote, 14, .regular, 0.5)
            let stack = NSStackView(views: [leaf, ph, hn, cd])
            stack.orientation = .vertical; stack.alignment = .centerX; stack.spacing = 22
            stack.setCustomSpacing(40, after: hn)
            if let t = skipTitle {
                let b = NSButton(title: t, target: self, action: #selector(skipTapped))
                b.bezelStyle = .rounded; b.controlSize = .large; b.font = .systemFont(ofSize: 15)
                b.appearance = NSAppearance(named: .darkAqua)
                if i == 0 { skipButton = b }
                stack.addArrangedSubview(b)
            }
            stack.addArrangedSubview(foot)
            stack.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.centerXAnchor.constraint(equalTo: root.centerXAnchor),
                stack.centerYAnchor.constraint(equalTo: root.centerYAnchor),
                stack.widthAnchor.constraint(lessThanOrEqualToConstant: maxW + 40),
            ])
            w.contentView = root
            if presentWindows {
                if i == 0 { w.makeKeyAndOrderFront(nil) } else { w.orderFrontRegardless() }
            }
            windows.append(w)
        }
        if presentWindows, let window = windows.first {
            NSApp.activate(ignoringOtherApps: true)
            if let restInput { window.makeFirstResponder(restInput) }
            else if let progressView { window.makeFirstResponder(progressView) }
        }
    }
    func update(remaining: Double) {
        let t = OverlayCopy.countdownText(remaining: remaining)
        countdowns.forEach { $0.stringValue = t }
        if let k = windows.first, !k.isKeyWindow { k.makeKeyAndOrderFront(nil) }
    }
    @objc func addTaskTapped() {
        guard let field = newTaskInput, let button = addTaskButton else { return }
        if field.isHidden {
            field.isHidden = false; button.title = "确认添加"; addTaskMessage?.isHidden = true
            windows.first?.makeFirstResponder(field); return
        }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { addTaskMessage?.stringValue = "请填写项目名称"; addTaskMessage?.isHidden = false; windows.first?.makeFirstResponder(field); return }
        guard !planNames.contains(name) else { addTaskMessage?.stringValue = "今日任务中已有这个项目"; addTaskMessage?.isHidden = false; windows.first?.makeFirstResponder(field); return }
        do {
            try onAddTask?(name)
            planNames.append(name)
            prompt?.appendPlan(name)
            planEmptyLabel?.isHidden = true
            field.stringValue = ""; field.isHidden = true; button.title = "＋ 添加项目"; addTaskMessage?.isHidden = true
            windows.first?.makeFirstResponder(progressView)
        } catch {
            addTaskMessage?.stringValue = "项目保存失败：\(error.localizedDescription)"; addTaskMessage?.isHidden = false
            windows.first?.makeFirstResponder(field)
        }
    }
    @objc func recordTapped() {
        let work = progressText.trimmingCharacters(in: .whitespacesAndNewlines)
        onRecord?(work, restInput?.stringValue ?? "")
    }
    @objc func skipTapped() { onSkip?() }
    func close() { windows.forEach { $0.orderOut(nil); $0.close() }; windows.removeAll() }
    func snapshot(to path: String) -> Bool {
        guard let v = windows.first?.contentView else { return false }
        if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
            v.cacheDisplay(in: v.bounds, to: rep)
            if let d = rep.representation(using: .png, properties: [:]) {
                return (try? d.write(to: URL(fileURLWithPath: path))) != nil
            }
        }
        let img = NSImage(size: v.bounds.size)
        img.lockFocus()
        NSColor(srgbRed: 0.05, green: 0.05, blue: 0.055, alpha: 1).setFill()
        v.bounds.fill()
        if let ctx = NSGraphicsContext.current { v.displayIgnoringOpacity(v.bounds, in: ctx) }
        img.unlockFocus()
        guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let d = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? d.write(to: URL(fileURLWithPath: path))) != nil
    }
}

// MARK: - 设置窗口

final class SettingsController: NSObject, NSWindowDelegate {
    var window: NSWindow!
    let userField = NSTextField()
    let recordsDirField = NSTextField()
    let work = NSTextField(); let brk = NSTextField(); let idle = NSTextField()
    let resetIdle = NSTextField()
    let tasksEditor = NSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 100))
    let mode = NSPopUpButton(); let seq = NSTextField()
    let login = NSButton(checkboxWithTitle: "登录时自动启动", target: nil, action: nil)
    let onSave: (Config) -> Void
    let openPhrases: () -> Void
    var base: Config

    init(config: Config, onSave: @escaping (Config) -> Void, openPhrases: @escaping () -> Void) {
        self.base = config; self.onSave = onSave; self.openPhrases = openPhrases
        super.init()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 580, height: 610), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "护眼休息 · 设置"; window.isReleasedWhenClosed = false; window.delegate = self
        userField.stringValue = config.userName
        userField.placeholderString = "选填（如你的昵称，留空则文件名仅按日期命名）"
        userField.widthAnchor.constraint(equalToConstant: 240).isActive = true
        recordsDirField.stringValue = config.recordsDirectory
        recordsDirField.placeholderString = "默认保存在应用数据目录 records/"
        recordsDirField.widthAnchor.constraint(equalToConstant: 240).isActive = true
        let chooseBtn = NSButton(title: "选择…", target: self, action: #selector(pickRecordsDirectory))
        let dirRow = NSStackView(views: [recordsDirField, chooseBtn]); dirRow.orientation = .horizontal; dirRow.spacing = 6

        mode.addItems(withTitles: SkipMode.allCases.map { $0.label })
        mode.selectItem(at: SkipMode.allCases.firstIndex(of: config.skipMode) ?? 2)
        work.stringValue = fmt(config.workMinutes); brk.stringValue = fmt(config.breakMinutes); idle.stringValue = fmt(config.idlePauseMinutes)
        resetIdle.stringValue = fmt(config.idleResetMinutes)
        seq.stringValue = config.skipSequence.map(fmt).joined(separator: ",")
        seq.placeholderString = "5,4,3,2,1"
        login.state = config.launchAtLogin ? .on : .off
        func lab(_ s: String) -> NSTextField { let l = NSTextField(labelWithString: s); l.alignment = .right; return l }
        func note(_ s: String) -> NSTextField { let l = NSTextField(wrappingLabelWithString: s); l.font = .systemFont(ofSize: 11); l.textColor = .secondaryLabelColor; l.preferredMaxLayoutWidth = 320; return l }
        [work, brk, idle, resetIdle].forEach { $0.widthAnchor.constraint(equalToConstant: 70).isActive = true }
        tasksEditor.isEditable = true; tasksEditor.isSelectable = true
        tasksEditor.isVerticallyResizable = true; tasksEditor.isHorizontallyResizable = false
        tasksEditor.autoresizingMask = [.width]
        tasksEditor.minSize = NSSize(width: 0, height: 100)
        tasksEditor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tasksEditor.textContainer?.containerSize = NSSize(width: 320, height: CGFloat.greatestFiniteMagnitude)
        tasksEditor.textContainer?.widthTracksTextView = true
        tasksEditor.string = config.todayTasks.joined(separator: "\n"); tasksEditor.font = .systemFont(ofSize: 14)
        let taskScroll = NSScrollView(); taskScroll.hasVerticalScroller = true; taskScroll.borderType = .bezelBorder; taskScroll.documentView = tasksEditor
        taskScroll.widthAnchor.constraint(equalToConstant: 320).isActive = true; taskScroll.heightAnchor.constraint(equalToConstant: 100).isActive = true
        let grid = NSGridView(views: [
            [lab("记录昵称（选填）"), userField],
            [lab("记录保存目录（选填）"), dirRow],
            [NSGridCell.emptyContentView, note("可指向你的 Obsidian 笔记目录或任意同步文件夹，留空则保存在应用本地数据目录。")],
            [lab("每工作（分钟）"), work],
            [lab("休息（分钟）"), brk],
            [lab("跳过方式"), mode],
            [lab("跳过后再提醒（分钟）"), seq],
            [NSGridCell.emptyContentView, note("「递减追加」：连续跳过时依次使用这组间隔，用完后不再允许跳过；完成一次休息后重置。")],
            [lab("离开多久暂停计时（分钟）"), idle],
            [lab("离开多久重置计时（分钟）"), resetIdle],
            [lab("今日任务（每行一个，按顺序）"), taskScroll],
            [NSGridCell.emptyContentView, login],
        ])
        grid.rowSpacing = 10; grid.columnSpacing = 10
        grid.column(at: 0).xPlacement = .trailing
        let save = NSButton(title: "保存", target: self, action: #selector(doSave)); save.keyEquivalent = "\r"
        let ph = NSButton(title: "编辑提醒语…", target: self, action: #selector(doPhrases))
        let buttons = NSStackView(views: [ph, NSView(), save]); buttons.orientation = .horizontal
        let all = NSStackView(views: [grid, buttons]); all.orientation = .vertical; all.alignment = .leading; all.spacing = 18
        all.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        buttons.widthAnchor.constraint(equalTo: all.widthAnchor, constant: -40).isActive = true
        window.contentView = all
        window.center()
    }
    func fmt(_ d: Double) -> String { d == d.rounded() ? String(Int(d)) : String(d) }
    func show() { NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil) }
    @objc func doPhrases() { openPhrases() }
    @objc func pickRecordsDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "选择此目录"
        if panel.runModal() == .OK, let url = panel.url {
            recordsDirField.stringValue = url.path
        }
    }
    @objc func doSave() {
        var c = base
        c.userName = userField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        c.recordsDirectory = recordsDirField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if let v = Double(work.stringValue), v > 0 { c.workMinutes = v }
        if let v = Double(brk.stringValue), v > 0 { c.breakMinutes = v }
        if let v = Double(idle.stringValue), v > 0 { c.idlePauseMinutes = v }
        guard let reset = Double(resetIdle.stringValue), reset > 0, reset >= c.idlePauseMinutes else {
            let a = NSAlert(); a.messageText = "重置时间必须大于或等于暂停时间"; a.runModal(); return
        }
        c.idleResetMinutes = reset
        c.todayTasks = tasksEditor.string.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        c.skipMode = SkipMode.allCases[max(0, mode.indexOfSelectedItem)]
        let s = SkipPolicy.parse(seq.stringValue); if !s.isEmpty { c.skipSequence = s }
        c.launchAtLogin = login.state == .on
        base = c
        onSave(c)
        window.close()
    }
}

// MARK: - 登录启动（~/Library/LaunchAgents）

enum LoginItem {
    static var plist: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(bundleID).plist") }
    static func set(_ on: Bool) {
        if demoVariant { return }
        if on {
            let d: [String: Any] = ["Label": bundleID, "ProgramArguments": ["/usr/bin/open", "-a", Bundle.main.bundlePath], "RunAtLoad": true]
            try? FileManager.default.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
            (d as NSDictionary).write(to: plist, atomically: true)
        } else if FileManager.default.fileExists(atPath: plist.path) {
            try? FileManager.default.removeItem(at: plist)
        }
    }
}

// MARK: - 主控

struct Options {
    var debug = false, breakNow = false, minimal = false
    var work: Double? = nil, brk: Double? = nil
    var quitAfter: Double? = nil
    var snapshot: String? = nil
    var dataDir: String? = nil
    init(_ a: [String]) {
        let valueKeys: Set<String> = ["work", "break", "quit-after", "snapshot", "data-dir"]
        var i = 0
        while i < a.count {
            var x = a[i]
            if x.hasPrefix("--") { x = String(x.dropFirst(2)) }
            let parts = x.split(separator: "=", maxSplits: 1).map(String.init)
            let k = parts[0]
            var v = parts.count > 1 ? parts[1] : ""
            if v.isEmpty, valueKeys.contains(k), i + 1 < a.count, !a[i + 1].hasPrefix("--") {
                v = a[i + 1]; i += 1
            }
            func num() -> Double? { Double(v.replacingOccurrences(of: "min", with: "")) }
            switch k {
            case "debug": debug = true
            case "break-now": breakNow = true
            case "minimal", "demo": minimal = true
            case "work": work = num()
            case "break": brk = num()
            case "quit-after": quitAfter = num()
            case "snapshot": snapshot = v.isEmpty ? nil : v
            case "data-dir": dataDir = v.isEmpty ? nil : v
            default: break
            }
            i += 1
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let opt: Options
    let paths: Paths
    var config: Config
    var store: Store!
    var cycle: BreakCycle
    var picker: PhrasePicker!
    var status: NSStatusItem!
    var timer: Timer?
    var blinkTimer: Timer?
    let catOpen = catStatusImage(blinking: false)
    let catBlink = catStatusImage(blinking: true)
    var presentOverlays = true
    var overlay: BreakOverlay?
    var breakEnds: Date?
    var breakShownAt: Date?
    var breakReason = ""
    var blockStart = Date()
    var pendingEnd: Date?
    var pendingNatural = false
    var meter = ActivityMeter()
    var pendingAwaySeconds: TimeInterval = 0
    var blockActiveSec: Double = 0
    var pausedUntil: Date?
    var locked = false, asleep = false
    var lockedAt: Date?
    var lastTick = ProcessInfo.processInfo.systemUptime
    var continuousSec: Double = 0
    var displayAsleep = false
    var lastSave = Date()
    var settings: SettingsController?
    var timeline: TimelineController?
    var lastCheckpoint = Date.distantPast
    var recoveryEnd: Date?

    init(_ o: Options) {
        opt = o
        if let d = o.dataDir, !d.isEmpty { paths = Paths(dir: URL(fileURLWithPath: d)) }
        else if o.debug { paths = Paths(dir: Paths.standard.dir.deletingLastPathComponent().appendingPathComponent(demoVariant ? "EyeBreak-Demo-debug" : "EyeBreak-debug")) }
        else { paths = Paths.standard }
        paths.ensure()
        var c = loadConfig(paths) ?? { var c = Config(); c.userName = bundledDefaultUser(); return c }()
        if loadConfig(paths) == nil && !o.debug { saveConfig(c, paths) }
        if let w = o.work { c.workMinutes = w }
        if let b = o.brk { c.breakMinutes = b }
        config = c
        cycle = BreakCycle(workMinutes: c.workMinutes)
        super.init()
        if let data = try? Data(contentsOf: paths.runtime), let checkpoint = try? JSONDecoder().decode(RuntimeCheckpoint.self, from: data), checkpoint.userName == c.userName, checkpoint.blockStart <= checkpoint.savedAt, checkpoint.savedAt <= Date() {
            blockStart = checkpoint.blockStart; cycle.remainingSec = checkpoint.remaining; cycle.consecutiveSkips = checkpoint.skips
            let spent = c.workMinutes * 60 + c.skipSequence.prefix(checkpoint.skips).reduce(0,+) * 60 - checkpoint.remaining
            blockActiveSec = checkpoint.blockActiveSec ?? min(max(0, spent), checkpoint.savedAt.timeIntervalSince(blockStart))
            meter = checkpoint.meter ?? ActivityMeter()
            let since = min(checkpoint.savedAt, meter.lastInput ?? checkpoint.savedAt)
            if Date().timeIntervalSince(since) >= c.idleResetMinutes * 60 && blockActiveSec > 0 {
                recoveryEnd = since
                meter = ActivityMeter()
            }
        }
    }

    var usesMinimalOverlay: Bool { demoVariant || opt.minimal }
    var effectiveWork: Double { config.workMinutes }
    var phrasesURL: URL { paths.phrases }

    func ensurePhrases() {
        if !FileManager.default.fileExists(atPath: paths.phrases.path), let b = bundledPhrases() {
            try? FileManager.default.copyItem(at: b, to: paths.phrases)
        }
        picker = PhrasePicker(PhrasePicker.load(paths.phrases))
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        if !opt.debug, NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).filter({ $0 != NSRunningApplication.current }).count > 0 {
            NSApp.terminate(nil); return
        }
        let mirror = (opt.debug || opt.dataDir != nil || demoVariant) ? nil : statsMirrorBase(debug: false, customDirectory: config.recordsDirectory)
        store = Store(paths: paths, userName: config.userName, mirrorBase: mirror)
        ensurePhrases()
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.button?.image = catOpen; status.button?.imagePosition = .imageLeading
        blinkTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            guard let self else { return }; self.status.button?.image = self.catBlink
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in self?.status.button?.image = self?.catOpen }
        }
        RunLoop.main.add(blinkTimer!, forMode: .common)
        let menu = NSMenu(); menu.delegate = self; status.menu = menu
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(onSleep(_:)), name: NSWorkspace.willSleepNotification, object: nil)
        ws.addObserver(self, selector: #selector(onSleep(_:)), name: NSWorkspace.screensDidSleepNotification, object: nil)
        ws.addObserver(self, selector: #selector(onWake(_:)), name: NSWorkspace.didWakeNotification, object: nil)
        ws.addObserver(self, selector: #selector(onWake(_:)), name: NSWorkspace.screensDidWakeNotification, object: nil)
        let dn = DistributedNotificationCenter.default()
        dn.addObserver(self, selector: #selector(onLock), name: NSNotification.Name("com.apple.screenIsLocked"), object: nil)
        dn.addObserver(self, selector: #selector(onUnlock), name: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil)
        store.log("app_start", ["version": appVersion, "debug": opt.debug, "work_min": config.workMinutes, "break_min": config.breakMinutes, "idle_pause_min": config.idlePauseMinutes, "idle_reset_min":config.idleResetMinutes, "skip_mode": config.skipMode.rawValue, "skip_sequence": config.skipSequence])
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer!, forMode: .common)
        refreshTitle()
        if let end = recoveryEnd { recoveryEnd = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.handleReturn(from: end, at: Date()) } }
        if demoVariant || opt.breakNow { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.showBreak(reason: "manual") } }
        if let q = opt.quitAfter { DispatchQueue.main.asyncAfter(deadline: .now() + q) { NSApp.terminate(nil) } }
    }

    func applicationWillTerminate(_ n: Notification) {
        if overlay != nil { store?.log("break_aborted", ["reason": "app_quit"]); overlay?.close() }
        checkpoint(force: true)
        store?.log("app_quit"); store?.save()
    }

    func checkpoint(force: Bool = false) {
        guard breakEnds == nil, pendingEnd == nil else { return }
        guard force || Date().timeIntervalSince(lastCheckpoint) >= 5 else { return }
        let item = RuntimeCheckpoint(userName: config.userName, blockStart: blockStart, remaining: cycle.remainingSec, skips: cycle.consecutiveSkips, savedAt: Date(), blockActiveSec: blockActiveSec, meter: meter)
        do { try JSONEncoder().encode(item).write(to: paths.runtime, options: .atomic); lastCheckpoint = Date() }
        catch { store?.log("checkpoint_failed", ["error": error.localizedDescription]) }
    }

    func tick() {
        let up = ProcessInfo.processInfo.systemUptime
        let dt = min(max(0, up - lastTick), 5); lastTick = up
        tick(now: Date(), elapsed: dt)
    }

    func tick(now: Date, elapsed dt: Double) {
        _ = store.today(now)
        if let e = breakEnds {
            let rem = e.timeIntervalSince(now)
            overlay?.update(remaining: rem)
            if rem <= 0 { finishBreak(at: now) }
            refreshTitle(); return
        }
        if let p = pausedUntil {
            if now >= p { pausedUntil = nil; store.log("resume", ["reason": "pause_over"]) } else { refreshTitle(); return }
        }
        guard !locked, !asleep, !displayAsleep, !pendingNatural else { refreshTitle(); return }
        let idle = hidIdleSeconds()
        let part = meter.sample(at: now, elapsed: dt, idle: idle,
                                threshold: config.idlePauseMinutes * 60, working: overlay == nil)
        if part.didPause {
            continuousSec = 0
            store.log("idle_pause", ["idle_sec": idle, "remaining_sec": cycle.remainingSec])
            store.save()
        }
        if let start = part.returnedFrom {
            continuousSec = 0
            store.log("idle_resume", ["idle_sec": now.timeIntervalSince(start), "remaining_sec": cycle.remainingSec])
            if handleReturn(from: start, at: now) { return }
            if blockActiveSec == 0 && cycle.consecutiveSkips == 0 && overlay == nil {
                blockStart = now.addingTimeInterval(-max(0, idle))
            }
        }
        if overlay == nil && part.credit > 0 {
            let active = part.credit
            cycle.remainingSec = max(0, cycle.remainingSec - active)
            blockActiveSec += active
            continuousSec += active
            store.account(seconds: active, ending: now.addingTimeInterval(-max(0, idle)), continuous: continuousSec)
            if cycle.remainingSec <= 0.001 { showBreak(reason: cycle.consecutiveSkips > 0 ? "reprompt" : "due", at: now) }
        }
        checkpoint(force: part.didPause || part.returnedFrom != nil)
        if now.timeIntervalSince(lastSave) >= 60 { store.save(); lastSave = now }
        refreshTitle()
    }

    @discardableResult
    func handleReturn(from start: Date, at now: Date) -> Bool {
        guard !pendingNatural, breakEnds == nil, pausedUntil == nil,
              now.timeIntervalSince(start) >= config.idleResetMinutes * 60,
              blockActiveSec > 0 || cycle.remainingSec < effectiveWork * 60 - 1 || pendingEnd != nil else { return false }
        let originalEnd = pendingEnd
        let draft = overlay?.progressText
        let checks = overlay?.prompt?.checks.map { $0.state }
        let newTask = overlay?.newTaskInput.flatMap { $0.isHidden ? nil : $0.stringValue }
        overlay?.close(); overlay = nil
        pendingAwaySeconds = now.timeIntervalSince(start)
        meter = ActivityMeter()
        showRecord(reason: "natural", end: min(originalEnd ?? now, start), draft: draft)
        if let checks, let page = overlay?.prompt {
            for (button, state) in zip(page.checks, checks) { button.state = state }
        }
        if let newTask, let o = overlay {
            o.newTaskInput?.stringValue = newTask
            o.newTaskInput?.isHidden = false
            o.addTaskButton?.title = "确认添加"
        }
        return true
    }

    func returnedBeforeAction(at now: Date = Date()) -> Bool {
        guard pendingEnd != nil, !pendingNatural, let start = meter.lastInput else { return false }
        return handleReturn(from: start, at: now)
    }

    func naturalBreak(source: String, idleSec: Double) {
        store.log("natural_break", ["source": source, "idle_min": (idleSec / 6).rounded() / 10, "work_min_before": (blockActiveSec / 6).rounded() / 10, "skips_reset": cycle.consecutiveSkips])
        store.mutate { $0.natural_breaks += 1 }
        cycle.complete(workMinutes: effectiveWork)
        continuousSec = 0
        store.save()
    }

    func showBreak(reason: String, at now: Date = Date()) {
        if usesMinimalOverlay && !demoVariant { beginBreak(reason: reason); return }
        showRecord(reason: reason, end: now)
    }

    func currentSkipProgress() -> SkipProgress? {
        guard config.policy.canSkip(consecutiveSkips: cycle.consecutiveSkips) else { return nil }
        if config.skipMode == .decreasing {
            return OverlayCopy.decreasingProgress(sequenceCount: config.skipSequence.count, consecutiveSkips: cycle.consecutiveSkips)
        }
        return nil
    }

    func showRecord(reason: String, end: Date, draft: String? = nil) {
        if usesMinimalOverlay {
            if reason == "natural" {
                naturalBreak(source: "return", idleSec: Date().timeIntervalSince(end))
                blockStart = Date(); refreshTitle()
                return
            }
            if !demoVariant { beginBreak(reason: reason); return }
        }
        guard overlay == nil else { return }
        meter.provisional = 0
        breakShownAt = nil
        pendingEnd = max(blockStart, end); pendingNatural = reason == "natural"; breakReason = reason
        let canSkip = !pendingNatural && config.policy.canSkip(consecutiveSkips: cycle.consecutiveSkips)
        let interval = "\(TimeFmt.day.string(from: blockStart) == TimeFmt.day.string(from: pendingEnd!) ? TimeFmt.hm.string(from: blockStart) : TimeFmt.day.string(from: blockStart) + " " + TimeFmt.hm.string(from: blockStart)) – \(TimeFmt.hm.string(from: pendingEnd!))"
        let minutes = Int((blockActiveSec / 60).rounded())
        let title = pendingNatural ? "欢迎回来" : (minutes == 0 ? "刚才做了什么？" : "刚才这 \(minutes) 分钟，你做了什么？")
        let later = canSkip ? config.policy.repromptMinutes(consecutiveSkips: cycle.consecutiveSkips).map {
            String(format: "%g 分钟后提醒", $0)
        } : nil
        if demoVariant {
            let plans = config.todayTasks.isEmpty ? ["完成核心功能联调", "整理迭代文档", "回复邮件与消息"] : config.todayTasks
            overlay = BreakOverlay(phrase:title, hint:interval, skipTitle:later, footnote:"", onSkip:canSkip ? { [weak self] in self?.skipBreak() } : nil, recordNatural:false, tasks:plans, onRecord:{ [weak self] work, rest in self?.saveRecord(work:work,rest:rest) }, style:.minimal, skipProgress:currentSkipProgress())
            if let path = opt.snapshot { _ = overlay?.snapshot(to:path) }
            refreshTitle()
            return
        }
        let diaryStart = Date()
        let prefill = draft ?? ActivityDiary.prefill(paths: paths, customRecordsDirectory: config.recordsDirectory, from: blockStart, to: pendingEnd!)
        store.log("diary_prefill", ["lines": prefill.isEmpty ? 0 : prefill.split(separator: "\n").count, "ms": Int(Date().timeIntervalSince(diaryStart) * 1000)])
        let summary = pendingNatural ? (minutes > 0 ? interval + "   ·   工作 \(minutes) 分钟" : interval) : interval
        let awayMinutes = max(1, Int((pendingAwaySeconds / 60).rounded()))
        let awayText = awayMinutes < 60 ? "\(awayMinutes) 分钟" : "\(awayMinutes / 60) 小时" + (awayMinutes % 60 == 0 ? "" : " \(awayMinutes % 60) 分钟")
        overlay = BreakOverlay(phrase: title, hint: summary, skipTitle: later, footnote: "", onSkip: canSkip ? { [weak self] in self?.skipBreak() } : nil, recordNatural: pendingNatural, tasks: config.todayTasks, onAddTask: { [weak self] name in
            guard let self else { return }
            var updated = self.config; updated.todayTasks.append(name)
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try encoder.encode(updated).write(to: self.paths.config, options: .atomic)
            self.config = updated
        }, onRecord: { [weak self] work, rest in self?.saveRecord(work: work, rest: rest) }, prefill: prefill, style: .minimal, skipProgress: currentSkipProgress(), presentWindows: presentOverlays,
           away: "离开了 \(awayText)", next: "保存后开始新一轮 \(fmt(effectiveWork)) 分钟计时")
        refreshTitle()
    }

    func saveRecord(work: String, rest: String) {
        if returnedBeforeAction() { return }
        let work = work.trimmingCharacters(in: .whitespacesAndNewlines)
        let rest = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (pendingNatural ? !rest.isEmpty : !work.isEmpty), let end = pendingEnd else {
            overlay?.recordMessage?.stringValue = pendingNatural ? "请写下或点选刚才的休息活动" : "请填写工作内容"; overlay?.recordMessage?.isHidden = false; return
        }
        do { try writeWorkBlock(start: blockStart, end: end, work: work, rest: pendingNatural ? rest : "", activeSeconds: blockActiveSec) }
        catch { overlay?.recordMessage?.stringValue = "保存失败，记录尚未保存：\(error.localizedDescription)"; overlay?.recordMessage?.isHidden = false; return }
        overlay?.close(); overlay = nil; pendingEnd = nil
        try? FileManager.default.removeItem(at: paths.runtime)
        if pendingNatural {
            naturalBreak(source: "return", idleSec: pendingAwaySeconds)
            pendingNatural = false; pendingAwaySeconds = 0
            startBlock()
            checkpoint(force: true)
            refreshTitle()
        } else { beginBreak(reason: breakReason) }
    }

    func writeWorkBlock(start: Date, end: Date, work: String, rest: String, activeSeconds: Double? = nil) throws {
        let dir = try workRecordsDirectory(debug: opt.debug, paths: paths, customDirectory: config.recordsDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let day = TimeFmt.day.string(from: end)
        let file = dir.appendingPathComponent(workRecordFileName(day: day, userName: config.userName))
        func clean(_ value: String) -> String { value.replacingOccurrences(of: "|", with: "\\|").components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "；") }
        let content = clean(work) + (rest.isEmpty ? "" : (work.isEmpty ? "自然休息：" : "；自然休息：") + clean(rest))
        let startMinute = TimeFmt.cal.dateInterval(of: .minute, for: start)!.start
        let endMinute = TimeFmt.cal.dateInterval(of: .minute, for: end)!.start
        let minutes = activeSeconds.map { max(0, Int(($0 / 60).rounded())) } ?? max(0, Int(endMinute.timeIntervalSince(startMinute) / 60))
        let startText = TimeFmt.day.string(from: start) == day ? TimeFmt.hm.string(from: start) : TimeFmt.day.string(from: start) + " " + TimeFmt.hm.string(from: start)
        let row = "| \(startText) | \(TimeFmt.hm.string(from: end)) | \(minutes) 分钟 | \(content) |\n"
        let cleanUser = config.userName.trimmingCharacters(in: .whitespacesAndNewlines)
        let heading = cleanUser.isEmpty ? "# \(day) 工作时间块记录" : "# \(day) \(cleanUser)工作时间块记录"
        if !FileManager.default.fileExists(atPath: file.path) {
            try "\(heading)\n\n| 记录开始时间 | 记录结束时间 | 工作时长 | 工作内容 |\n| --- | --- | --- | --- |\n".write(to: file, atomically: true, encoding: .utf8)
        }
        let h = try FileHandle(forWritingTo: file); defer { try? h.close() }; try h.seekToEnd(); try h.write(contentsOf: Data(row.utf8)); try h.synchronize()
    }

    func beginBreak(reason: String) {
        guard overlay == nil else { return }
        let p = config.policy
        let n = cycle.consecutiveSkips
        let canSkip = p.canSkip(consecutiveSkips: n)
        let phrase = picker.next()
        let skipTitle = p.repromptMinutes(consecutiveSkips: n).map { OverlayCopy.skipTitle(minutes: $0) }
        if reason == "due" || reason == "reprompt" { store.mutate { $0.breaks_due += 1 } } else { store.mutate { $0.breaks_manual += 1 } }
        store.log("break_shown", ["reason": reason, "skip_allowed": canSkip, "consecutive_skips_before": n, "break_min": config.breakMinutes, "continuous_min": (continuousSec / 6).rounded() / 10, "phrase": phrase])
        breakShownAt = Date(); breakReason = reason
        breakEnds = Date().addingTimeInterval(config.breakMinutes * 60)
        overlay = BreakOverlay(phrase: phrase, hint: "", skipTitle: skipTitle, footnote: "", onSkip: canSkip ? { [weak self] in self?.skipBreak() } : nil, style: .minimal, skipProgress: currentSkipProgress(), presentWindows: presentOverlays)
        overlay?.update(remaining: config.breakMinutes * 60)
        if let s = opt.snapshot { DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            let ok = self?.overlay?.snapshot(to: s) ?? false
            FileHandle.standardError.write("snapshot \(ok ? "ok" : "failed"): \(s)\n".data(using: .utf8)!)
        } }
        store.save()
    }

    func startBlock(at now: Date = Date()) {
        blockStart = now
        blockActiveSec = 0
        continuousSec = 0
        meter = ActivityMeter()
        lastTick = ProcessInfo.processInfo.systemUptime
    }

    func finishBreak(at now: Date = Date()) {
        overlay?.close(); overlay = nil; breakEnds = nil
        store.log("break_completed", ["reason": breakReason, "break_min": config.breakMinutes, "skips_reset": cycle.consecutiveSkips])
        store.mutate { $0.breaks_completed += 1 }
        cycle.complete(workMinutes: effectiveWork)
        startBlock(at: now)
        let idle = hidIdleSeconds()
        if locked || asleep || displayAsleep || idle >= 2 {
            _ = meter.suspend(at: now, idle: idle)
        }
        checkpoint(force: true)
        store.save(); refreshTitle()
    }

    func skipBreak() {
        guard overlay != nil, !pendingNatural, !returnedBeforeAction() else { return }
        let idx = cycle.consecutiveSkips + 1
        guard let m = cycle.skip(config.policy) else { return }
        let shown = breakShownAt.map { Date().timeIntervalSince($0) } ?? 0
        let wasResting = breakEnds != nil
        overlay?.close(); overlay = nil; breakEnds = nil; pendingEnd = nil
        if wasResting { startBlock() }
        meter = ActivityMeter()
        lastTick = ProcessInfo.processInfo.systemUptime
        store.log("break_skipped", ["skip_index": idx, "reprompt_min": m, "shown_sec": Int(shown), "reason": breakReason])
        store.mutate { $0.breaks_skipped += 1 }
        checkpoint(force: true)
        store.save(); refreshTitle()
    }

    @objc func onSleep(_ note: Notification) {
        if note.name == NSWorkspace.screensDidSleepNotification { displayAsleep = true } else { asleep = true }
        markAway()
    }
    @objc func onWake(_ note: Notification) {
        if note.name == NSWorkspace.screensDidWakeNotification { displayAsleep = false } else { asleep = false }
        backFromAway("sleep")
    }
    @objc func onLock() { if !locked { locked = true; markAway() } }
    @objc func onUnlock() { if locked { locked = false; backFromAway("lock") } }
    func markAway(at now: Date = Date()) {
        guard lockedAt == nil else { return }
        lockedAt = meter.suspend(at: now, idle: hidIdleSeconds())
        continuousSec = 0
        checkpoint(force: true)
        store.save()
    }
    func backFromAway(_ src: String, at now: Date = Date()) {
        guard !locked && !asleep && !displayAsleep, let start = lockedAt else { return }
        lockedAt = nil; lastTick = ProcessInfo.processInfo.systemUptime
        let idle = hidIdleSeconds()
        store.log("screen_return", ["source":src, "away_sec":max(0, now.timeIntervalSince(start))])
        if handleReturn(from: start, at: now) {
            meter = ActivityMeter(lastInput: now)
        } else if src == "sleep" && idle >= 5 {
            meter = ActivityMeter(lastInput: start, provisional: 0, paused: now.timeIntervalSince(start) >= config.idlePauseMinutes * 60)
            checkpoint(force: true)
        } else {
            meter = ActivityMeter(lastInput: now)
            if blockActiveSec == 0 && cycle.consecutiveSkips == 0 && overlay == nil { blockStart = now }
            checkpoint(force: true)
        }
        refreshTitle()
    }

    var displayedRemaining: Double { max(0, cycle.remainingSec - meter.provisional) }

    func refreshTitle() {
        guard let b = status?.button else { return }
        if breakEnds != nil { b.title = " 休息中"; return }
        if let p = pausedUntil { b.title = " ⏸\(Int(ceil(p.timeIntervalSinceNow / 60)))"; return }
        if meter.paused && overlay == nil { b.title = " ⏸ 离开"; return }
        let r = displayedRemaining
        if overlay == nil && r == 0 { b.title = " 待提醒"; return }
        b.title = opt.debug && r < 120 ? " \(Int(r))s" : " \(Int(ceil(r / 60)))"
    }

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        let r = displayedRemaining
        let head = meter.paused && pausedUntil == nil && overlay == nil ? "离开已暂停，回来后还剩 " + OverlayCopy.countdownText(remaining: r) : pausedUntil != nil ? "已暂停，\(TimeFmt.hm.string(from: pausedUntil!)) 恢复" : "还有 \(Int(ceil(r / 60))) 分钟休息（每 \(fmt(config.workMinutes)) 分钟休 \(fmt(config.breakMinutes)) 分钟）"
        let h = NSMenuItem(title: head, action: nil, keyEquivalent: ""); h.isEnabled = false; m.addItem(h)
        if cycle.consecutiveSkips > 0 { let s = NSMenuItem(title: "已连续跳过 \(cycle.consecutiveSkips) 次", action: nil, keyEquivalent: ""); s.isEnabled = false; m.addItem(s) }
        m.addItem(.separator())
        add(m, "立即休息", #selector(breakNowAction))
        if pausedUntil != nil { add(m, "恢复计时", #selector(resumeAction)) }
        else { add(m, "暂停 30 分钟", #selector(pause30)); add(m, "暂停 60 分钟", #selector(pause60)) }
        m.addItem(.separator())
        add(m, "今日统计", #selector(statsAction))
        add(m, "设置…", #selector(settingsAction))
        add(m, "打开工作记录文件夹", #selector(openRecordsFolder))
        add(m, "打开数据文件夹", #selector(openData))
        m.addItem(.separator())
        let q = NSMenuItem(title: "退出护眼休息", action: #selector(quitAction), keyEquivalent: "q"); q.target = self; m.addItem(q)
    }
    func add(_ m: NSMenu, _ t: String, _ s: Selector) { let i = NSMenuItem(title: t, action: s, keyEquivalent: ""); i.target = self; m.addItem(i) }
    func fmt(_ d: Double) -> String { d == d.rounded() ? String(Int(d)) : String(format: "%.1f", d) }

    @objc func breakNowAction() { showBreak(reason: "manual") }
    @objc func pause30() { pause(30) }
    @objc func pause60() { pause(60) }
    func pause(_ m: Double) { meter = ActivityMeter(); pausedUntil = Date().addingTimeInterval(m * 60); store.mutate { $0.pauses += 1 }; store.log("pause", ["minutes": m]); store.save(); refreshTitle() }
    @objc func resumeAction() { meter = ActivityMeter(); lastTick = ProcessInfo.processInfo.systemUptime; pausedUntil = nil; store.log("resume", ["reason": "manual"]); refreshTitle() }
    @objc func openRecordsFolder() {
        if let dir = try? workRecordsDirectory(debug: opt.debug, paths: paths, customDirectory: config.recordsDirectory) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            NSWorkspace.shared.open(dir)
        }
    }
    @objc func openData() { NSWorkspace.shared.open(paths.dir) }
    @objc func quitAction() { NSApp.terminate(nil) }
    @objc func statsAction() {
        store.save()
        let now = Date(), day = TimeFmt.day.string(from: now)
        let dir: URL
        do { dir = try workRecordsDirectory(debug: opt.debug, paths: paths, customDirectory: config.recordsDirectory) }
        catch { let alert = NSAlert(); alert.messageText = error.localizedDescription; alert.runModal(); return }
        let file = dir.appendingPathComponent(workRecordFileName(day: day, userName: config.userName))
        let original = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        let blocks = WorkBlock.parse(original)
        timeline = TimelineController(userName: config.userName, stats: store.stats, blocks: blocks, now: now, file: file, original: original)
        timeline?.show()
    }
    @objc func settingsAction() {
        let tasksAtOpening = config.todayTasks
        settings = SettingsController(config: config, onSave: { [weak self] c in
            guard let self else { return }
            var merged = c
            for name in self.config.todayTasks where !tasksAtOpening.contains(name) && !merged.todayTasks.contains(name) { merged.todayTasks.append(name) }
            self.apply(merged)
        }, openPhrases: { [weak self] in
            guard let self else { return }
            NSWorkspace.shared.open(self.paths.phrases)
        })
        settings?.show()
    }
    func apply(_ c: Config) {
        let workChanged = c.workMinutes != config.workMinutes
        config = c
        saveConfig(c, paths)
        if !opt.debug { LoginItem.set(c.launchAtLogin) }
        if workChanged && overlay == nil && cycle.consecutiveSkips == 0 { cycle.remainingSec = min(cycle.remainingSec, c.workMinutes * 60) }
        store.userName = c.userName
        store.mirrorBase = (opt.debug || opt.dataDir != nil || demoVariant) ? nil : statsMirrorBase(debug: false, customDirectory: c.recordsDirectory)
        picker = PhrasePicker(PhrasePicker.load(paths.phrases))
        store.log("config_changed", ["work_min": c.workMinutes, "break_min": c.breakMinutes, "idle_pause_min":c.idlePauseMinutes, "idle_reset_min":c.idleResetMinutes, "skip_mode": c.skipMode.rawValue, "skip_sequence": c.skipSequence, "launch_at_login": c.launchAtLogin])
        store.save(); refreshTitle()
    }
}

// MARK: - --init（安装初始化）

func runInit(userName: String?, recordsDir: String?) -> Int32 {
    let p = Paths.standard; p.ensure()
    var c = loadConfig(p) ?? Config()
    if let u = userName { c.userName = u }
    else if loadConfig(p) == nil { c.userName = bundledDefaultUser() }
    if let r = recordsDir, !r.isEmpty { c.recordsDirectory = r }
    saveConfig(c, p)
    if !FileManager.default.fileExists(atPath: p.phrases.path), let b = bundledPhrases() { try? FileManager.default.copyItem(at: b, to: p.phrases) }
    let rec = (try? workRecordsDirectory(debug: false, paths: p, customDirectory: c.recordsDirectory).path) ?? p.defaultRecords.path
    print("user=\(c.userName.isEmpty ? "(default)" : c.userName)\nconfig=\(p.config.path)\nrecords=\(rec)\nphrases=\(p.phrases.path)\nevents=\(p.events.path)\ndaily=\(p.daily.path)")
    return 0
}

// MARK: - --selftest

func runSelfTest() -> Int32 {
    let previousTZ = TimeFmt.timeZone
    TimeFmt.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    defer { TimeFmt.timeZone = previousTZ }

    var fails = 0, passes = 0
    func check(_ ok: Bool, _ name: String) { if ok { passes += 1; print("PASS \(name)") } else { fails += 1; print("FAIL \(name)") } }
    let seq: [Double] = [5, 4, 3, 2, 1]
    let dec = SkipPolicy(mode: .decreasing, sequence: seq)
    check((0..<5).allSatisfy { dec.canSkip(consecutiveSkips: $0) }, "递减：前 5 次可跳")
    check((0..<5).map { dec.repromptMinutes(consecutiveSkips: $0)! } == seq, "递减：再提醒间隔 5,4,3,2,1")
    check(!dec.canSkip(consecutiveSkips: 5) && dec.repromptMinutes(consecutiveSkips: 5) == nil, "递减：第 6 次不能跳")
    let sk = SkipPolicy(mode: .skippable, sequence: seq)
    check(sk.canSkip(consecutiveSkips: 99) && sk.repromptMinutes(consecutiveSkips: 7) == 5, "可跳过：一直可跳、固定取首项间隔")
    let un = SkipPolicy(mode: .unskippable, sequence: seq)
    check(!un.canSkip(consecutiveSkips: 0), "不可跳过：首次即不可跳")
    var cyc = BreakCycle(workMinutes: 30)
    var got: [Double] = []
    while let m = cyc.skip(dec) { got.append(m) }
    check(got == seq && cyc.consecutiveSkips == 5, "循环：连续跳 5 次后停住")
    cyc.complete(workMinutes: 30)
    check(cyc.consecutiveSkips == 0 && cyc.remainingSec == 1800 && dec.canSkip(consecutiveSkips: cyc.consecutiveSkips), "循环：完成休息后清零并恢复可跳")
    check(SkipPolicy.parse("5，4, 3-2、1分钟") == seq, "解析：支持中英文逗号、横杠、顿号")
    check(SkipPolicy.parse("abc, -3, 0") == [3], "解析：自动过滤非法数值")
    let pool = (1...40).map { "句子\($0)" }
    let pk = PhrasePicker(pool)
    var hist: [String] = []
    for _ in 0..<2000 { hist.append(pk.next()) }
    var repeatOK = true
    for i in 0..<hist.count { let lo = max(0, i - 10); if hist[lo..<i].contains(hist[i]) { repeatOK = false; break } }
    check(repeatOK, "提醒语：最近 10 句不重复（2000 次抽样）")
    check(PhrasePicker(["a", "b"]).next() != "", "提醒语：极小词库仍可正常抽取")
    check(PhrasePicker([]).next() == "该休息一下啦，看看远处吧。", "提醒语：空词库使用默认句")
    let only = PhrasePicker(["只有一句"])
    check((0..<8).allSatisfy { _ in only.next() == "只有一句" }, "提醒语：单句词库允许重复")
    let two = PhrasePicker(["甲", "乙"])
    var prev = two.next(); var alternateOK = true
    for _ in 0..<20 { let n = two.next(); if n == prev { alternateOK = false; break }; prev = n }
    check(alternateOK, "提醒语：双句词库避免连续重复")
    let tmpPhrases = FileManager.default.temporaryDirectory.appendingPathComponent("phrases-\(UUID().uuidString).txt")
    try? "# 注释\n\n第一句。\n  \n#又一行注释\n第二句。\n".write(to: tmpPhrases, atomically: true, encoding: .utf8)
    check(PhrasePicker.load(tmpPhrases) == ["第一句。", "第二句。"], "提醒语：加载时跳过注释和空行")
    try? FileManager.default.removeItem(at: tmpPhrases)
    check(OverlayCopy.headline("") == OverlayCopy.fallbackPhrase, "遮罩文案：空句主标题回退默认提醒语")
    check(OverlayCopy.headline("  看看窗外。  ") == "看看窗外。", "遮罩文案：主标题自动裁剪首尾空白")
    check(OverlayCopy.fallbackPhrase == "该休息一下啦，看看远处吧。", "遮罩文案：默认回退句与词库一致")
    let d = ISO8601DateFormatter().date(from: "2026-10-31T16:30:00Z")!
    check(TimeFmt.day.string(from: d) == "2026-11-01" && TimeFmt.hour(d) == 0, "时区：UTC 16:30 准确映射至 UTC+8 次日 00 点")
    var st = DailyStats(date: "2026-11-01", user: "UserA")
    st.addActive(90, at: d); st.addActive(30, at: d.addingTimeInterval(3600)); st.noteContinuous(120); st.finalize(user: "UserB")
    check(st.active_screen_min == 2 && st.hourly_active_min[0] == 1.5 && st.hourly_active_min[1] == 0.5 && st.longest_continuous_min == 2 && st.first_active == "00:30" && st.last_active == "01:30" && st.user == "UserB", "统计：分钟、分时段、首末活跃与昵称字段")
    let enc = try! JSONEncoder().encode(st)
    check((try? JSONDecoder().decode(DailyStats.self, from: enc)) != nil, "统计：每日汇总 JSON 编解码一致")
    let partial = try? JSONDecoder().decode(Config.self, from: "{\"workMinutes\": 25}".data(using: .utf8)!)
    check(partial?.workMinutes == 25 && partial?.breakMinutes == 5 && partial?.skipMode == .decreasing, "设置：缺失字段自动回退默认值")
    if let u = bundledPhrases() {
        let n = PhrasePicker.load(u).count
        check(n >= 40, "内置提醒语词库 ≥40 句：\(n)")
    } else {
        print("SKIP 内置提醒语词库检查：当前不在 .app 包内运行")
    }
    do {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("eyebreak-diary-\(UUID().uuidString).jsonl")
        let lines = [
            "{\"id\":\"s1\",\"type\":\"session_start\",\"time\":\"2026-11-11T14:00:00+08:00\",\"source\":\"Codex\",\"request\":\"编写设置面板\"}",
            "这不是合法 JSON",
            "{\"id\":\"s1\",\"type\":\"session_end\",\"time\":\"2026-11-11T14:22:02.340650+08:00\",\"source\":\"Codex\",\"request\":\"编写设置面板\",\"intent\":\"实现自定义记录目录选择\",\"summary\":\"设置面板已完成\",\"files_modified\":[\"a.swift\"]}",
            "{\"type\":\"commit\",\"time\":\"2026-11-11T14:23:00+08:00\",\"source\":\"git\",\"hash\":\"abcdef1234\",\"files\":[\"a.swift\"],\"summary\":\"重复的提交\"}",
            "{\"type\":\"commit\",\"time\":\"2026-11-11T14:24:00+08:00\",\"source\":\"\",\"hash\":\"9999999999\",\"files\":[\"b.md\"],\"subject\":\"补充说明文档\"}",
            "{\"type\":\"event\",\"time\":\"2026-11-11T14:30:00+08:00\",\"source\":\"Claude Code\",\"summary\":\"跑通全量回归测试\"}",
            "{\"type\":\"event\",\"time\":\"2026-11-11T14:31:00+08:00\",\"source\":\"Claude Code\",\"summary\":\"跑通全量回归测试\"}",
            "{\"id\":\"s2\",\"type\":\"session_start\",\"time\":\"2026-11-11T14:40:00+08:00\",\"source\":\"Cursor\",\"request\":\"优化暗色对比度\",\"intent\":\"\"}",
            "{\"type\":\"event\",\"time\":\"2026-11-11T16:30:00+08:00\",\"source\":\"Cursor\",\"summary\":\"时间窗口外记录\"}",
        ]
        try? (lines.joined(separator: "\n") + "\n").write(to: tmp, atomically: true, encoding: .utf8)
        let f = ISO8601DateFormatter()
        let got = ActivityDiary.render(ActivityDiary.items(from: f.date(from: "2026-11-11T13:50:00+08:00")!, to: f.date(from: "2026-11-11T14:45:00+08:00")!, files: [tmp]))
        let want = "14:22 Codex：实现自定义记录目录选择\n14:24 提交：补充说明文档\n14:30 Claude Code：跑通全量回归测试\n14:40 Cursor：（进行中）优化暗色对比度"
        check(got == want, "活动日志摘录：优先 intent、会话配对、提交去重并跳过坏行")
        try? FileManager.default.removeItem(at: tmp)
    }
    do {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("eye-mirror-\(UUID().uuidString)")
        let st = Store(paths: Paths(dir: tmp.appendingPathComponent("local")), userName: "", mirrorBase: tmp.appendingPathComponent("mirror"))
        st.log("selftest"); st.log("selftest"); st.save()
        let day = st.stats.date
        let ev = (try? String(contentsOf: tmp.appendingPathComponent("mirror/events/\(day).jsonl"), encoding: .utf8)) ?? ""
        let local = (try? String(contentsOf: st.paths.events, encoding: .utf8)) ?? ""
        let dMirror = try? Data(contentsOf: tmp.appendingPathComponent("mirror/daily/\(day).json"))
        let dLocal = try? Data(contentsOf: st.paths.dailyFile(day))
        check(ev.split(separator: "\n").count == 2 && ev == local, "同步镜像：事件按天追加且与本地一致")
        check(dMirror != nil && dMirror == dLocal, "同步镜像：每日汇总逐字节镜像")
        try? FileManager.default.removeItem(at: tmp)
    }
    check(hidIdleSeconds() >= 0, "IOKit 空闲时间免权限可读：\(String(format: "%.1f", hidIdleSeconds()))s")
    check(OverlayCopy.countdownText(remaining: 300) == "5:00", "倒计时：5 分钟显示 5:00")
    check(OverlayCopy.countdownText(remaining: 90) == "1:30", "倒计时：90 秒显示 1:30")
    check(OverlayCopy.countdownText(remaining: 4.1) == "0:05", "倒计时：剩余秒数向上取整")
    check(OverlayCopy.countdownText(remaining: 0) == "0:00" && OverlayCopy.countdownText(remaining: -2) == "0:00", "倒计时：0 或负数显示 0:00")
    check(OverlayCopy.skipTitle(minutes: 5) == "跳过（5 分钟后提醒）", "跳过按钮文案：整数分钟")
    check(OverlayCopy.skipTitle(minutes: 4.5) == "跳过（4.5 分钟后提醒）", "跳过按钮文案：小数分钟")
    check(OverlayCopy.decreasingProgress(sequenceCount: 5, consecutiveSkips: 0)?.remaining == 5
        && OverlayCopy.decreasingProgress(sequenceCount: 5, consecutiveSkips: 0)?.total == 5, "递减进度条：初始 5 格全满")
    check(OverlayCopy.decreasingProgress(sequenceCount: 5, consecutiveSkips: 2)?.remaining == 3, "递减进度条：已跳 2 次剩 3 格")
    check(OverlayCopy.decreasingProgress(sequenceCount: 5, consecutiveSkips: 5) == nil, "递减进度条：耗尽后隐藏")
    let optSpace = Options(["--data-dir", "/tmp/eyebreak-opt-space", "--quit-after=3"])
    check(optSpace.dataDir == "/tmp/eyebreak-opt-space" && optSpace.quitAfter == 3, "命令行参数：支持空格与等号两种写法")
    check(Options(["--data-dir"]).dataDir == nil, "命令行参数：空 --data-dir 安全忽略")
    do {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var m = ActivityMeter()
        _ = m.sample(at: t0, elapsed: 1, idle: 0, threshold: 180, working: true)
        var credited = 0.0
        for s in 1...179 {
            let r = m.sample(at: t0.addingTimeInterval(Double(s)), elapsed: 1, idle: Double(s), threshold: 180, working: true)
            credited += r.credit
        }
        check(credited == 0 && !m.paused && abs(m.provisional - 179) < 0.001, "离开计时：2 分 59 秒内仅暂计，不提前入账亦未暂停")
        let back179 = m.sample(at: t0.addingTimeInterval(180), elapsed: 1, idle: 0.4, threshold: 180, working: true)
        check(back179.returnedFrom == nil && abs(back179.credit - 179.6) < 0.001 && abs(m.provisional - 0.4) < 0.001, "离开计时：未满 3 分钟恢复输入时完整补计")
        var m2 = ActivityMeter()
        _ = m2.sample(at: t0, elapsed: 1, idle: 0, threshold: 180, working: true)
        for s in 1...179 { _ = m2.sample(at: t0.addingTimeInterval(Double(s)), elapsed: 1, idle: Double(s), threshold: 180, working: true) }
        let at180 = m2.sample(at: t0.addingTimeInterval(180), elapsed: 1, idle: 180, threshold: 180, working: true)
        check(at180.didPause && m2.paused && m2.provisional == 0 && at180.credit == 0, "离开计时：刚满 3 分钟暂停并整段撤销前 3 分钟暂计")
        let back240 = m2.sample(at: t0.addingTimeInterval(240), elapsed: 1, idle: 0.2, threshold: 180, working: true)
        check(back240.returnedFrom == t0 && back240.credit == 0 && abs(m2.provisional - 0.2) < 0.001, "离开计时：满 3 分钟回来不扣离开时段")
        var m3 = ActivityMeter()
        _ = m3.sample(at: t0, elapsed: 1, idle: 0, threshold: 180, working: true)
        for s in 1...600 { _ = m3.sample(at: t0.addingTimeInterval(Double(s)), elapsed: 1, idle: Double(s), threshold: 180, working: true) }
        let suspended = m3.suspend(at: t0.addingTimeInterval(600), idle: 0)
        check(suspended == t0 && m3.paused, "离开计时：熄屏/锁屏接续此前已发生的离开起点")
    }
    print("selftest: \(passes) passed, \(fails) failed")
    return fails == 0 ? 0 : 1
}

// MARK: - 入口

let argv = Array(CommandLine.arguments.dropFirst())
if argv.contains("--selftest") { exit(runSelfTest()) }
if argv.contains("--check-record-path") {
    do {
        let cfg = loadConfig(Paths.standard) ?? Config()
        let rec = try workRecordsDirectory(debug: false, paths: Paths.standard, customDirectory: cfg.recordsDirectory)
        print("工作记录目录：" + rec.path)
        print("统计镜像目录：" + (statsMirrorBase(debug: false, customDirectory: cfg.recordsDirectory)?.path ?? "未启用（保存在本地应用数据目录）"))
        exit(0)
    }
    catch { fputs(error.localizedDescription + "\n", stderr); exit(1) }
}
if argv.contains("--diary-digest") {
    func arg(_ k: String) -> String? { argv.firstIndex(of: k).flatMap { $0 + 1 < argv.count ? argv[$0 + 1] : nil } }
    let minutes = Double(arg("--minutes") ?? "30") ?? 30
    let customDir = arg("--records-dir") ?? (loadConfig(Paths.standard)?.recordsDirectory ?? "")
    let end = Date(), start = end.addingTimeInterval(-minutes * 60), t0 = Date()
    let text = ActivityDiary.prefill(paths: Paths.standard, customRecordsDirectory: customDir, from: start, to: end)
    print("时段=\(TimeFmt.hm.string(from: start))–\(TimeFmt.hm.string(from: end)) 用时=\(Int(Date().timeIntervalSince(t0) * 1000))ms")
    print(text.isEmpty ? "（该时段没有活动日志记录）" : text)
    exit(0)
}
if argv.contains("--init") {
    func optVal(_ key: String) -> String? {
        if let i = argv.firstIndex(of: key), i + 1 < argv.count { return argv[i + 1] }
        let prefix = key + "="
        if let a = argv.first(where: { $0.hasPrefix(prefix) }) { return String(a.dropFirst(prefix.count)) }
        return nil
    }
    exit(runInit(userName: optVal("--user"), recordsDir: optVal("--records-dir")))
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate(Options(argv))
app.delegate = delegate
app.run()
