import Foundation
import SwiftUI

struct MediaFile: Identifiable, Hashable {
    let kind: String        // "picture" або "video"
    let name: String
    let size: Int
    var id: String { kind + "/" + name }
}

struct SysItem: Identifiable, Hashable {
    let key: String
    let value: Int
    var id: String { key }
}

private struct PendingValue {
    var value: Int
    var save: Bool
}

/// Стан приладу та всі дії з ним. Порт класу Device з VX640_Desktop.py: ті самі адреси, команди й перевірки.
@MainActor
final class DeviceModel: ObservableObject {
    // стан для інтерфейсу
    @Published var connected = false
    @Published var message = "Пошук приладу…"
    @Published var host = ""
    @Published var values: [String: Int] = [:]
    @Published var mode = -1
    @Published var zoom = 0
    @Published var pip = false
    @Published var rec = false
    @Published var rect = false
    @Published var streamOn = false
    @Published var bootRestore = false
    @Published var log: [String] = []
    @Published var sysItems: [SysItem] = []
    @Published var files: [MediaFile] = []
    @Published var diskInfo = ""
    @Published var profiles: [String] = []
    @Published var toast: String?
    @Published var toastIsError = false

    // налаштування застосунку
    @Published var autoClock: Bool { didSet { UserDefaults.standard.set(autoClock, forKey: "autoClock") } }
    @Published var autoVideo: Bool { didSet { UserDefaults.standard.set(autoVideo, forKey: "autoVideo") } }
    @Published var autosave: Bool { didSet { UserDefaults.standard.set(autosave, forKey: "autosave") } }

    let video = VideoStream()
    let hot = HotSpotModel()

    private var cmd: DeviceShell?
    private var keys: DeviceShell?
    private var poll: DeviceShell?
    private var pid = 0
    private var canvas = 0
    private var sysDict: [String: Int] = [:]
    private var hold: [String: Date] = [:]
    private var lastSet = Date.distantPast
    private var stateLine = ""
    private var loopTask: Task<Void, Never>?
    private var pending: [String: PendingValue] = [:]
    private var sending: Set<String> = []
    private var toastTask: Task<Void, Never>?

    init() {
        let d = UserDefaults.standard
        autoClock = d.object(forKey: "autoClock") as? Bool ?? true
        autoVideo = d.object(forKey: "autoVideo") as? Bool ?? true
        autosave = d.object(forKey: "autosave") as? Bool ?? true
        loadProfileNames()
    }

    // MARK: - життєвий цикл

    func resume() {
        if loopTask == nil {
            loopTask = Task { [weak self] in await self?.runLoop() }
        }
        video.refresh()
    }

    func pause() {
        loopTask?.cancel()
        loopTask = nil
        drop("Застосунок у фоні")
    }

    private func wait(_ seconds: Double) async throws {
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    private func runLoop() async {
        var n = 0
        while !Task.isCancelled {
            do {
                if !connected {
                    if try await connect() == false {
                        try await wait(2)
                        continue
                    }
                }
                try await pollOnce()
                n += 1
                if n % 5 == 0 { try await autosaveIfNeeded() }
                try await writeStateIfNeeded(force: false)
                try await wait(0.8)
            } catch is CancellationError {
                break
            } catch {
                if Task.isCancelled { break }
                let was = connected
                drop(error.localizedDescription)
                if !was { message = error.localizedDescription }     // причина, чому не вдалося під'єднатися
                try? await wait(2)
            }
        }
    }

    private func note(_ text: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        log.insert(f.string(from: Date()) + "  " + text, at: 0)
        if log.count > 40 { log.removeLast(log.count - 40) }
    }

    func showToast(_ text: String, error: Bool = false) {
        toast = text
        toastIsError = error
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: error ? 5_000_000_000 : 2_200_000_000)
            if !Task.isCancelled { self?.toast = nil }
        }
    }

    private func drop(_ reason: String) {
        cmd?.close(); keys?.close(); poll?.close()
        cmd = nil; keys = nil; poll = nil
        video.stop()
        if connected { note("зв'язок втрачено: " + reason) }
        connected = false
        streamOn = false
        message = "Немає зв'язку з приладом"
    }

    // MARK: - під'єднання

    private func openShell(_ h: String) async -> DeviceShell? {
        let first = DeviceShell(host: h)
        if (try? await first.open(timeout: 2.5)) != nil { return first }
        first.close()
        // socat ще не запущено — стартуємо його через telnet
        do {
            try await telnetExec(host: h, command: "(setsid socat TCP-LISTEN:\(FW.shellPort),reuseaddr,fork EXEC:/bin/sh,stderr >/dev/null 2>&1 &)")
        } catch {
            return nil
        }
        for _ in 0..<8 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            let s = DeviceShell(host: h)
            if (try? await s.open(timeout: 2.5)) != nil { return s }
            s.close()
        }
        return nil
    }

    private func connect() async throws -> Bool {
        for h in FW.hosts {
            guard let c = await openShell(h) else { continue }
            let out = try await c.run("pidof tk_ui; ls -l /usr/app/tk_ui | awk '{print $5}'")
            let nums = out.split(whereSeparator: { !("0"..."9").contains($0) }).compactMap { Int($0) }
            guard nums.count >= 2, let p = nums.first, let size = nums.last else {
                c.close()
                message = "Інтерфейс приладу не запущено — вимкніть і ввімкніть прилад"
                return false
            }
            guard FW.select(tkSize: size) else {
                c.close()
                message = "Невідома версія прошивки — керування вимкнено задля безпеки"
                return false
            }
            let k = DeviceShell(host: h)
            let pl = DeviceShell(host: h)
            try await k.open()
            try await pl.open()
            let initCmd = FW.shellFuncs(pid: p)
            for sh in [c, k, pl] { _ = try await sh.run(initCmd) }
            if Task.isCancelled { c.close(); k.close(); pl.close(); throw CancellationError() }
            host = h
            pid = p
            cmd = c; keys = k; poll = pl

            // прилад щойно ввімкнули: чекаємо, доки інтерфейс запуститься (і відпрацює vx_boot.sh, якщо він є)
            let up = try await c.run("cat /proc/uptime")
            if let first = up.split(separator: " ").first, let secs = Double(first), secs < 45 {
                message = "Прилад запускається…"
                for _ in 0..<60 {
                    if try await word(FW.gUiInitial) != 0 { break }
                    try await wait(1)
                }
                if try await bootRestoreEnabled() {
                    for _ in 0..<25 {
                        if try await word(FW.hook) == Int(FW.hookJal) { break }
                        try await wait(1)
                    }
                    try await wait(3)
                } else {
                    try await wait(4)
                }
            }
            try await installHook()
            canvas = try await word(FW.gCanvas)
            connected = true
            message = "Під'єднано"
            note("під'єднано до \(h), tk_ui pid \(p)")
            try await onConnect()
            return true
        }
        message = "Прилад не знайдено"
        return false
    }

    private func peek(_ addr: Int, _ n: Int, shell: DeviceShell? = nil) async throws -> [UInt8] {
        guard let sh = shell ?? cmd else { throw VXError.msg("прилад не під'єднано") }
        let out = try await sh.run("pk \(addr) \(n)")
        guard let last = out.split(whereSeparator: { $0 == " " || $0 == "\n" }).last,
              let b = hexBytes(String(last)), b.count == n else {
            throw VXError.msg("не вдалося прочитати пам'ять інтерфейсу приладу")
        }
        return b
    }

    private func word(_ addr: Int) async throws -> Int {
        return u32(try await peek(addr, 4))
    }

    private func poke(_ addr: Int, _ bytes: [UInt8]) async throws {
        guard let sh = cmd else { throw VXError.msg("прилад не під'єднано") }
        precondition(addr % 4 == 0 && bytes.count % 4 == 0)
        _ = try await sh.run(pw(addr, bytes))
    }

    private func installHook() async throws {
        guard let code = hexBytes(FW.caveHex) else { throw VXError.msg("пошкоджений код каналу керування") }
        let cur = try await peek(FW.cave, code.count)
        let hook = try await word(FW.hook)
        for name in FW.paramOrder {
            guard let p = FW.params[name] else { continue }
            let want = Array(name.utf8) + [0]
            if try await peek(p.key, want.count) != want {
                throw VXError.msg("сигнатура прошивки не збігається")
            }
        }
        if cur == code && hook == Int(FW.hookJal) { return }
        if cur != [UInt8](repeating: 0, count: code.count) && cur != code {
            throw VXError.msg("місце під канал керування зайняте — невідома прошивка")
        }
        if hook != Int(FW.hookOrig) && hook != Int(FW.hookJal) {
            throw VXError.msg("неочікувана інструкція в точці під'єднання")
        }
        if cur != code {
            try await poke(FW.cave, code)
            if try await peek(FW.cave, code.count) != code {
                throw VXError.msg("не вдалося записати код каналу керування")
            }
        }
        try await poke(FW.hook, le32(Int(FW.hookJal)))
        if try await word(FW.hook) != Int(FW.hookJal) {
            throw VXError.msg("не вдалося встановити канал керування")
        }
        note("канал миттєвого керування встановлено")
    }

    private func onConnect() async throws {
        _ = try? await readSysjson()
        if autoClock { try? await syncClockNow() }
        try await pollOnce()
        if autoVideo && !streamOn {
            do { try await applyWifi(true) } catch { note("не вдалося ввімкнути відеопотік: \(error.localizedDescription)") }
        }
        bootRestore = (try? await bootRestoreEnabled()) ?? false
    }

    // MARK: - опитування

    private func pollOnce() async throws {
        guard let sh = poll else { throw VXError.msg("прилад не під'єднано") }
        let flags = canvas != 0 ? "pk \(canvas + FW.lvObjFlagsOff) 4" : "echo 00000000"
        let c = "pidof tk_ui; pk \(FW.cfg) 72; pk \(FW.gZoom) 4; pk \(FW.gPip) 4; pk \(FW.gRec) 4; \(flags); "
            + "pidof hostapd >/dev/null && echo W1 || echo W0; netstat -ltn 2>/dev/null | grep -q ':554 ' && echo R1 || echo R0"
        let out = try await sh.run(c).split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
        guard out.count >= 8, let p = Int(out[0]) else { throw VXError.msg("інтерфейс приладу не відповідає") }
        guard p == pid else { throw VXError.msg("інтерфейс приладу перезапущено") }
        guard let cfg = hexBytes(out[1]), cfg.count == 72,
              let z = hexBytes(out[2]), z.count == 4, let pp = hexBytes(out[3]), pp.count == 4,
              let r = hexBytes(out[4]), r.count == 4, let fl = hexBytes(out[5]), fl.count == 4 else {
            throw VXError.msg("некоректна відповідь приладу")
        }
        let now = Date()
        func free(_ k: String) -> Bool { (hold[k] ?? .distantPast) < now }

        let m = u32(cfg, 0)
        if mode != m { mode = m }
        var v = values
        for name in FW.paramOrder {
            guard let p = FW.params[name], free(name) else { continue }
            v[name] = u32(cfg, p.off)
        }
        if v != values { values = v }
        let zz = u32(z)
        if free("zoom"), zoom != zz { zoom = zz }
        let pv = u32(pp) != 0
        if free("pip"), pip != pv { pip = pv }
        let rv = u32(r) != 0
        if rec != rv { rec = rv }
        let rc = (u32(fl) & 1) != 0
        if free("rect"), rect != rc { rect = rc }
        let on = out[7] == "R1"
        if free("wifi"), streamOn != on { streamOn = on }
        if on { video.start(host: host) } else { video.stop() }
    }

    private func autosaveIfNeeded() async throws {
        guard autosave, Date().timeIntervalSince(lastSet) > 4 else { return }
        guard (try? await readSysjson(shell: poll)) != nil else { return }
        var todo: [(String, Int)] = []
        for name in FW.paramOrder {
            guard let p = FW.params[name], let v = values[name], v >= 0, v <= p.max else { continue }
            if sysDict[name] != v { todo.append((name, v)) }
        }
        if todo.isEmpty { return }
        // підтверджуємо, що значення стабільне (його не крутять просто зараз)
        try await wait(1.5)
        try await pollOnce()
        todo = todo.filter { values[$0.0] == $0.1 }
        if todo.isEmpty { return }
        var cmds = todo.compactMap { item -> String? in
            guard let p = FW.params[item.0] else { return nil }
            return rpc(FW.fModifyInt, p.key, item.1)
        }
        cmds.append("sync")
        try await runRpc(cmds)
        for (n, v) in todo { sysDict[n] = v }
        note("автозбережено: " + todo.map { "\($0.0)=\($0.1)" }.joined(separator: ", "))
    }

    // MARK: - виконання команд

    @discardableResult
    private func runRpc(_ cmds: [String], timeout: TimeInterval = 10) async throws -> [String] {
        guard let sh = cmd, connected else { throw VXError.msg("прилад не під'єднано") }
        let out = try await sh.run(cmds.joined(separator: "; "), timeout: timeout)
        if out.contains("TIMEOUT") { throw VXError.msg("прилад не відповів на команду (інтерфейс зайнятий?)") }
        return out.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
    }

    /// Запустити дію у фоні й показати помилку, якщо вона сталася.
    private func perform(_ ok: String? = nil, _ work: @escaping () async throws -> Void) {
        Task { [weak self] in
            do {
                try await work()
                if let ok = ok { self?.showToast(ok) }
            } catch {
                self?.showToast(error.localizedDescription, error: true)
            }
        }
    }

    private func holdKey(_ k: String, _ seconds: Double = 2.5) {
        hold[k] = Date().addingTimeInterval(seconds)
    }

    // MARK: - параметри зображення

    /// Змінити параметр. Послідовні зміни одного параметра (повзунок) зливаються: надсилається лише останнє значення.
    func setParam(_ name: String, _ value: Int, save: Bool) {
        guard let p = FW.params[name] else { return }
        let v = max(0, min(p.max, value))
        values[name] = v
        holdKey(name)
        if let old = pending[name], old.save, !save {
            pending[name] = PendingValue(value: v, save: true)
        } else {
            pending[name] = PendingValue(value: v, save: save)
        }
        if sending.contains(name) { return }
        sending.insert(name)
        Task { [weak self] in
            guard let self = self else { return }
            while let job = self.pending.removeValue(forKey: name) {
                do {
                    try await self.applyParam(name, job.value, save: job.save)
                } catch {
                    self.showToast(error.localizedDescription, error: true)
                }
            }
            self.sending.remove(name)
        }
    }

    private func applyParam(_ name: String, _ v: Int, save: Bool) async throws {
        guard let p = FW.params[name] else { return }
        var cmds = [pw(FW.cfg + p.off, le32(v)), rpc(FW.fSendCmdOp, p.cmd, v)]
        if name == "ir_pellate" { cmds.append(rpc(FW.fUpdatePalette, v)) }
        if save {
            cmds.append(rpc(FW.fModifyInt, p.key, v))
            cmds.append("sync")
        }
        lastSet = Date()
        try await runRpc(cmds)
        if save { sysDict[name] = v }
    }

    func setZoom(_ z: Int) {
        let v = max(0, min(2, z))
        zoom = v
        holdKey("zoom")
        perform {
            try await self.runRpc([rpc(FW.fGetCurPos, FW.scr, FW.scr + 4),
                                   rpc(FW.fSendCmdOpExt, 0x13, v, FW.scr, 8),
                                   rpc(FW.fUpdateZoom, v)])
        }
    }

    func setPip(_ on: Bool) {
        pip = on
        holdKey("pip")
        let v = on ? 1 : 0
        perform {
            try await self.runRpc([pw(FW.gPip, le32(v)), rpc(FW.fSendCmdOp, 0x21, v)])
        }
    }

    func setRect(_ on: Bool) {
        guard canvas != 0 else { return }
        rect = on
        holdKey("rect")
        let c = canvas
        perform {
            try await self.runRpc([rpc(on ? FW.fObjAddFlag : FW.fObjClearFlag, c, 1)])
        }
    }

    private func applyWifi(_ on: Bool) async throws {
        let v = on ? 1 : 0
        try await runRpc([rpc(FW.fSendCmdOp, 0x0A, v), rpc(FW.fSetWifiHide, v)])
        note("WiFi/відеопотік: " + (on ? "увімкнено" : "вимкнено"))
    }

    func setWifi(_ on: Bool) {
        streamOn = on
        holdKey("wifi", 6)
        perform { try await self.applyWifi(on) }
    }

    func nuc() {
        perform("Калібрування виконано") { try await self.runRpc([rpc(FW.fSendCmdOp, 0x12, 1)]) }
    }

    func photo() {
        perform("Фото збережено на приладі") { try await self.runRpc([rpc(FW.fSendCmdOp, 0x07, 1)]) }
    }

    // MARK: - кнопки приладу

    func key(_ code: Int, down: Bool) {
        guard (1...12).contains(code), let k = keys else { return }
        var ev = [UInt8](repeating: 0, count: 8)
        ev += [1, 0, UInt8(code), 0]
        ev += le32(down ? 1 : 0)
        ev += [UInt8](repeating: 0, count: 16)
        let line = "key '\(esc(ev))'"
        Task { _ = try? await k.run(line) }
    }

    // MARK: - сервіс

    private func syncClockNow() async throws {
        guard let sh = cmd else { return }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let t = f.string(from: Date())
        let out = try await sh.run("date -s \"\(t)\" >/dev/null 2>&1; date \"+%Y-%m-%d %H:%M:%S\"")
        note("годинник приладу: " + out.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func syncClock() {
        perform("Годинник синхронізовано") { try await self.syncClockNow() }
    }

    func reboot() {
        perform("Прилад перезавантажується…") {
            guard let sh = self.cmd else { return }
            _ = try? await sh.run("sync; (sleep 1; reboot) >/dev/null 2>&1 &", timeout: 4)
        }
    }

    // MARK: - sys.json і профілі

    @discardableResult
    private func readSysjson(shell: DeviceShell? = nil) async throws -> [String: Int] {
        guard let sh = shell ?? cmd else { throw VXError.msg("прилад не під'єднано") }
        let raw = try await sh.run("cat /usr/app/sys.json")
        guard let obj = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] else {
            throw VXError.msg("sys.json на приладі пошкоджений")
        }
        var d: [String: Int] = [:]
        for (k, v) in obj {
            if let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { d[k] = n.intValue }
        }
        sysDict = d
        // порядок як у файлі
        let items = d.map { SysItem(key: $0.key, value: $0.value) }.sorted { a, b in
            let ia = raw.range(of: "\"" + a.key + "\"")?.lowerBound ?? raw.endIndex
            let ib = raw.range(of: "\"" + b.key + "\"")?.lowerBound ?? raw.endIndex
            return ia < ib
        }
        if items != sysItems { sysItems = items }
        return d
    }

    func refreshSysjson() {
        perform { try await self.readSysjson() }
    }

    private var profilesDir: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("profiles", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func loadProfileNames() {
        let list = (try? FileManager.default.contentsOfDirectory(atPath: profilesDir.path)) ?? []
        profiles = list.filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }.sorted()
    }

    func saveProfile(_ rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "/", with: "-")
        guard !name.isEmpty, name.count <= 60, !name.hasPrefix(".") else {
            showToast("Введіть назву профілю", error: true)
            return
        }
        perform("Профіль збережено") {
            let d = try await self.readSysjson()
            let data = try JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: self.profilesDir.appendingPathComponent(name + ".json"))
            self.loadProfileNames()
        }
    }

    func deleteProfile(_ name: String) {
        try? FileManager.default.removeItem(at: profilesDir.appendingPathComponent(name + ".json"))
        loadProfileNames()
    }

    private func saveKey(_ key: String, _ value: Int) async throws {
        var kb = Array(key.utf8) + [0]
        guard kb.count <= 32 else { throw VXError.msg("задовга назва параметра") }
        while kb.count % 4 != 0 { kb.append(0) }
        try await runRpc([pw(FW.scr, kb), rpc(FW.fModifyInt, FW.scr, value)])
    }

    /// Застосувати профіль: записати у файл рідною функцією прошивки, перечитати в пам'ять і надіслати параметри ядру.
    /// Режим роботи не змінюється — його перемикає лише рідне меню.
    func applyProfile(_ name: String) {
        perform {
            let url = self.profilesDir.appendingPathComponent(name + ".json")
            guard let obj = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] else {
                throw VXError.msg("файл профілю пошкоджений")
            }
            let cur = try await self.readSysjson()
            let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_")
            var changed = 0
            for (k, any) in obj {
                guard let num = any as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID() else { continue }
                guard k != "mode", !k.isEmpty, k.count <= 31, k.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { continue }
                let v = num.intValue
                if cur[k] != v {
                    try await self.saveKey(k, v)
                    changed += 1
                }
            }
            guard let sh = self.cmd else { return }
            _ = try await sh.run("sync")
            try await self.runRpc([rpc(FW.fConfigSys)])
            let cfg = try await self.peek(FW.cfg, 72)
            for pname in FW.paramOrder {
                guard let p = FW.params[pname] else { continue }
                let v = u32(cfg, p.off)
                if v >= 0 && v <= p.max {
                    var cmds = [rpc(FW.fSendCmdOp, p.cmd, v)]
                    if pname == "ir_pellate" { cmds.append(rpc(FW.fUpdatePalette, v)) }
                    try await self.runRpc(cmds)
                }
            }
            try await self.readSysjson()
            self.note("профіль застосовано, змінено параметрів: \(changed)")
            self.showToast("Профіль застосовано, змінено параметрів: \(changed)")
        }
    }

    // MARK: - відновлення стану самим приладом

    private func bootRestoreEnabled() async throws -> Bool {
        guard let sh = cmd else { return false }
        let out = try await sh.run("grep -c vx_boot /usr/app/run.sh 2>/dev/null; [ -f /usr/app/vx_boot.sh ] && echo yes")
        let parts = out.split(whereSeparator: { $0 == " " || $0 == "\n" })
        return out.contains("yes") && parts.first.map(String.init) != "0"
    }

    private func writeStateIfNeeded(force: Bool) async throws {
        guard force || bootRestore, let sh = cmd else { return }
        let z = (0...2).contains(zoom) ? zoom : 0
        let line = "wifi=\(streamOn ? 1 : 0) zoom=\(z) pip=\(pip ? 1 : 0) rect=\(rect ? 1 : 0)"
        if force || line != stateLine {
            _ = try await sh.run("echo '\(line)' > /usr/app/vx_state; sync")
            stateLine = line
        }
    }

    func setBootRestore(_ on: Bool) {
        bootRestore = on
        perform {
            guard let sh = self.cmd else { throw VXError.msg("прилад не під'єднано") }
            if on {
                _ = try await sh.run("cat > /usr/app/vx_boot.sh <<'VXEOF'\n" + FW.bootScript + "\nVXEOF")
                try await self.writeStateIfNeeded(force: true)
                _ = try await sh.run("[ -f /usr/data/run.sh.bak_vxdesktop ] || cp /usr/app/run.sh /usr/data/run.sh.bak_vxdesktop; "
                                     + "grep -q vx_boot /usr/app/run.sh || echo 'sh /usr/app/vx_boot.sh >/dev/null 2>&1 &' >> /usr/app/run.sh; sync")
            } else {
                _ = try await sh.run("sed -i '/vx_boot/d' /usr/app/run.sh; rm -f /usr/app/vx_boot.sh /usr/app/vx_state; sync")
            }
            self.bootRestore = try await self.bootRestoreEnabled()
            self.note("відновлення стану під час запуску приладу: " + (self.bootRestore ? "увімкнено" : "вимкнено"))
        }
    }

    // MARK: - файли на приладі

    private func isSafeName(_ s: String) -> Bool {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.-")
        return !s.isEmpty && s.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    func refreshFiles() {
        perform {
            guard let sh = self.cmd else { throw VXError.msg("прилад не під'єднано") }
            let out = try await sh.run("for d in picture video; do echo \"@$d\"; ls -l /usr/data/$d 2>/dev/null; done; df -k /usr/data | tail -1")
            var list: [MediaFile] = []
            var kind = ""
            var disk = ""
            for line in out.split(separator: "\n") {
                if line.hasPrefix("@") {
                    kind = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
                } else if line.hasPrefix("-") {
                    let f = line.split(separator: " ")
                    if f.count >= 9, let size = Int(f[4]), let name = f.last, self.isSafeName(String(name)) {
                        list.append(MediaFile(kind: kind, name: String(name), size: size))
                    }
                } else if line.hasPrefix("/dev/") {
                    let f = line.split(separator: " ")
                    if f.count >= 4, let total = Double(f[1]), let free = Double(f[3]) {
                        disk = String(format: "Вільно %.1f ГБ із %.1f ГБ", free / 1_048_576, total / 1_048_576)
                    }
                }
            }
            list.sort { $0.name > $1.name }
            self.files = list
            self.diskInfo = disk + " · файлів: \(list.count)"
        }
    }

    /// Завантажити файл із приладу в тимчасову теку телефона.
    func download(_ file: MediaFile) async throws -> URL {
        guard connected, (file.kind == "picture" || file.kind == "video"), isSafeName(file.name) else {
            throw VXError.msg("некоректна назва файла")
        }
        let t = TCPClient(host: host, port: FW.shellPort)
        try await t.connect(timeout: 4)
        defer { t.close() }
        try await t.send(Data("exec cat '/usr/data/\(file.kind)/\(file.name)'\n".utf8))
        var data = Data()
        while data.count < file.size {
            do {
                data.append(try await t.receive(timeout: 15))
            } catch VXError.closed {
                break
            }
        }
        guard data.count == file.size else { throw VXError.msg("файл завантажено не повністю") }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(file.name)
        try data.write(to: url, options: .atomic)
        return url
    }

    func delete(_ file: MediaFile) {
        guard (file.kind == "picture" || file.kind == "video"), isSafeName(file.name) else { return }
        perform("Видалено з приладу") {
            guard let sh = self.cmd else { throw VXError.msg("прилад не під'єднано") }
            _ = try await sh.run("rm -f '/usr/data/\(file.kind)/\(file.name)'; sync")
            self.files.removeAll { $0 == file }
            self.note("видалено з приладу: " + file.name)
        }
    }
}
