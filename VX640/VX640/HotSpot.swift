import SwiftUI

/// Найгарячіша точка кадру.
///
/// Тепловий модуль прицілу дописує її координати в службовий рядок кожного кадру (рядок 512 кадру 640x516
/// у пам'яті відеовходу). Тут вони лише читаються; на приладі нічого не змінюється.
/// Значення температури модуль не передає — тільки місце.
@MainActor
final class HotSpotModel: ObservableObject {
    /// Розмір картинки теплового модуля: у її точках він і дає координати.
    static let sensor = CGSize(width: 640, height: 512)
    @Published var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "hotspot")
            if !enabled { point = nil; status = "" }
        }
    }
    /// Точка в точках матриці (640x512) або nil, якщо даних немає.
    @Published private(set) var point: CGPoint?
    @Published private(set) var status = ""

    init() {
        enabled = UserDefaults.standard.bool(forKey: "hotspot")
    }

    private static let setup = "XP=$(pidof xj_tk); HO=$(awk '/\\/dev\\/vic0/{print $3; exit}' /proc/$XP/maps); "
        + "hot(){ dd if=/dev/mem bs=4096 skip=$((0x$HO/4096+160)) count=1 2>/dev/null | hexdump -v -n 16 -e '1/1 \"%02x\"'; echo; }; echo HO=$HO"

    /// Розбір 16 байтів службового рядка: 4 байти яскравості з координатами, далі чорне (10 80).
    static func parse(_ line: String) -> CGPoint? {
        let hex = Array(line.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        guard hex.count == 32 else { return nil }
        var b: [Int] = []
        for i in stride(from: 0, to: 32, by: 2) {
            guard let v = Int(String(decoding: hex[i..<i + 2], as: UTF8.self), radix: 16) else { return nil }
            b.append(v)
        }
        for i in stride(from: 1, to: 16, by: 2) where b[i] != 0x80 { return nil }
        for i in stride(from: 8, to: 16, by: 2) where b[i] != 0x10 { return nil }
        let x = b[0] | b[2] << 8, y = b[4] | b[6] << 8
        guard x < Int(sensor.width), y < Int(sensor.height) else { return nil }
        return CGPoint(x: x, y: y)
    }

    /// Точка матриці -> частки кадру відео, або nil, якщо при збільшенні вона поза кадром.
    /// Звірено на HR640: картинку модуля розтягнуто на весь кадр відео, а збільшення 2x/4x — центральна вирізка.
    static func toVideo(_ p: CGPoint, zoom: Int) -> CGPoint? {
        let k = Double(1 << max(0, min(2, zoom)))
        let u = 0.5 + ((Double(p.x) + 0.5) / Double(sensor.width) - 0.5) * k
        let v = 0.5 + ((Double(p.y) + 0.5) / Double(sensor.height) - 0.5) * k
        return (0...1).contains(u) && (0...1).contains(v) ? CGPoint(x: u, y: v) : nil
    }

    /// Цикл читання. Викликається з `.task(id:)`: коли змінюється прилад або перемикач, попередній цикл скасовується.
    func run(host: String) async {
        point = nil
        guard enabled, !host.isEmpty else { return }
        status = "Очікування даних від приладу…"
        while !Task.isCancelled {
            let shell = DeviceShell(host: host)
            do {
                try await shell.open()
                let out = try await shell.run(Self.setup)
                guard out.range(of: "HO=[0-9a-f]{6,}", options: .regularExpression) != nil else {
                    throw VXError.msg("не знайдено буфер відеовходу")
                }
                var bad = 0
                while !Task.isCancelled {
                    if let p = Self.parse(try await shell.run("hot", timeout: 3)) {
                        point = p
                        status = "Працює. Точка матриці: \(Int(p.x)), \(Int(p.y)). Температуру модуль не повідомляє."
                        bad = 0
                    } else {
                        bad += 1
                        if bad > 20 { throw VXError.msg("прилад не передає координати гарячої точки") }
                    }
                    try await Task.sleep(nanoseconds: 150_000_000)
                }
            } catch is CancellationError {
                shell.close()
                break
            } catch {
                point = nil
                status = "Немає даних: \(error.localizedDescription)."
            }
            shell.close()
            try? await Task.sleep(nanoseconds: 3_000_000_000)
        }
        point = nil
    }
}

/// Перехрестя на найгарячішій точці поверх відео. `fill` — відео розтягнуте на весь екран з обрізанням країв.
struct HotSpotOverlay: View {
    @ObservedObject var hot: HotSpotModel
    @ObservedObject var detector: ObjectDetector
    /// Адреса під'єднаного приладу або порожній рядок.
    var host: String
    /// Збільшення приладу: 0, 1, 2 (1x, 2x, 4x).
    var zoom = 0
    var fill = false

    var body: some View {
        GeometryReader { geo in
            if let raw = hot.point, let p = HotSpotModel.toVideo(raw, zoom: zoom) {
                let area = videoRect(in: geo.size)
                let c = CGPoint(x: area.minX + p.x * area.width, y: area.minY + p.y * area.height)
                ZStack {
                    cross(at: c).stroke(Color.black.opacity(0.75), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    cross(at: c).stroke(Color(red: 1.0, green: 0.35, blue: 0.21), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                }
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: "\(host)|\(hot.enabled)") { await hot.run(host: host) }
    }

    private func cross(at c: CGPoint) -> Path {
        var p = Path()
        for (dx, dy) in [(1.0, 0.0), (-1.0, 0.0), (0.0, 1.0), (0.0, -1.0)] {
            p.move(to: CGPoint(x: c.x + dx * 5, y: c.y + dy * 5))
            p.addLine(to: CGPoint(x: c.x + dx * 16, y: c.y + dy * 16))
        }
        return p
    }

    private func videoRect(in size: CGSize) -> CGRect {
        let a = max(detector.aspect, 0.1)
        guard size.width > 0, size.height > 0 else { return .zero }
        let fitW = min(size.width, size.height * a), fillW = max(size.width, size.height * a)
        let w = fill ? fillW : fitW
        let h = w / a
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }
}

/// Перемикач для вкладки «Керування».
struct HotSpotToggle: View {
    @ObservedObject var hot: HotSpotModel

    var body: some View {
        ToggleRow(title: "Найгарячіша точка",
                  note: hot.enabled && !hot.status.isEmpty ? hot.status
                      : "Перехрестя на найтеплішому місці кадру. Координати дає сам тепловий модуль; температуру він не повідомляє.",
                  isOn: Binding(get: { hot.enabled }, set: { hot.enabled = $0 }))
    }
}
