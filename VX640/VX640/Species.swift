import Foundation
import CoreGraphics
import CoreML
import CoreVideo
import SwiftUI

// Експериментальне визначення виду тварини моделлю The Cacophony Project (AI-Model server-v1.4).
// Модель і оригінальний код (classifier-pipeline) поширюються за ліцензією GPL-3.0; цей файл — похідна робота
// на тих самих умовах.
//
// Модель НЕ шукає об'єкти: вона класифікує вже відстежений об'єкт за мозаїкою 5x5 з 25 його вирізок.
// Об'єкти знаходить YOLO, а тут їх ведуть від кадру до кадру, збирають вирізки й питають модель.
// Модель навчена на температурі пікселів від нерухомих камер 160x120; тут замість температури — яскравість
// відео, а замість різниці з тлом — різниця з медіаною кадру. Тому результат лишається неперевіреним.
// Алгоритм підготовки вирізок той самий, що в ai/vx_species.py (версія для ПК) — міняти слід обидва.

enum SpeciesModel {
    static let labels = ["bird", "cat", "chicken", "deer", "dog", "false-positive", "hedgehog", "human", "kiwi",
                         "leporidae", "mustelid", "penguin", "possum", "rodent", "sheep", "vehicle", "macropod", "weka"]
    /// Пороги з метаданих моделі (saved_model.json, поле thresholds), у порядку labels.
    static let thresholds: [Float] = [0.5, 0.5, 0.6317607, 0.5, 0.5075414, 0.5, 0.6087107, 0.6225081, 0.5,
                                      0.6322739, 0.6494633, 0.8, 0.5, 0.5, 0.5, 0.8, 0.7923209, 0.5]
    static let notAnimal: Set<String> = ["human", "vehicle", "false-positive"]

    static func name(_ label: String) -> String {
        switch label {
        case "bird": return "птах"
        case "cat": return "кіт"
        case "chicken": return "курка"
        case "deer": return "олень"
        case "dog": return "собака"
        case "false-positive": return "хибне спрацювання"
        case "hedgehog": return "їжак"
        case "human": return "людина"
        case "kiwi": return "ківі"
        case "leporidae": return "заєць або кріль"
        case "mustelid": return "куницеві"
        case "penguin": return "пінгвін"
        case "possum": return "посум"
        case "rodent": return "гризун"
        case "sheep": return "вівця"
        case "vehicle": return "транспорт"
        case "macropod": return "кенгуру"
        case "weka": return "века"
        default: return label
        }
    }
}

/// Що відомо про об'єкт у рамці. species: індекс у SpeciesModel.labels, -1 — ще збираються кадри,
/// -2 — модель не впевнена, -3 — визначення виду вимкнене.
struct TrackInfo {
    let id: Int
    let species: Int
    let confidence: Float
}

/// Веде об'єкти від кадру до кадру і, якщо ввімкнено, визначає вид. Викликається лише з черги розпізнавання.
final class SpeciesTracker {
    static let available = Bundle.main.url(forResource: "Cacophony", withExtension: "mlmodelc") != nil

    private static let camW = 160.0             // ширина кадру камер, на яких навчено модель
    private static let tile = 32                // вирізка до збільшення
    private static let grid = 5                 // мозаїка 5x5
    private static let margin = 4.0             // запас довкола рамки YOLO, в одиницях камери
    private static let maxUp = 4.0              // оригінал збільшує об'єкт не більше ніж учетверо
    private static let tilePeriod = 1.0 / 9.0   // модель навчена на 9 кадрах за секунду
    private static let minTiles = 5
    private static let classifyPeriod = 0.8
    private static let trackTTL = 1.0

    private final class Track {
        let id: Int
        var box: CGRect
        var seen: TimeInterval
        var tiles: [[Float]] = []               // кожна: 64x64 «thermal», потім 64x64 «thermal_norm»
        var tileAt: TimeInterval = 0
        var askedAt: TimeInterval = 0
        var probs: [[Float]] = []
        var label = -1
        var conf: Float = 0

        init(id: Int, box: CGRect, seen: TimeInterval) {
            self.id = id
            self.box = box
            self.seen = seen
        }
    }

    private struct Gray {
        let px: UnsafePointer<UInt8>
        let w: Int
        let h: Int
        let stride: Int
    }

    private var tracks: [Track] = []
    private var nextId = 1
    private var model: MLModel?
    private var modelFailed = false
    private var inputName = "image"
    private var outputName = "probs"

    func reset() {
        tracks = []
    }

    /// Повертає відомості про кожну рамку в тому самому порядку.
    func update(image: CVPixelBuffer, boxes: [(rect: CGRect, conf: Float)], classify: Bool, now: TimeInterval) -> [TrackInfo] {
        tracks.removeAll { now - $0.seen > SpeciesTracker.trackTTL }
        var result = [TrackInfo](repeating: TrackInfo(id: 0, species: -3, confidence: 0), count: boxes.count)
        guard !boxes.isEmpty else { return result }

        let wantModel = classify && SpeciesTracker.available && !modelFailed
        var gray: Gray?
        var locked = false
        if wantModel, CVPixelBufferGetPlaneCount(image) >= 1,
           CVPixelBufferLockBaseAddress(image, .readOnly) == kCVReturnSuccess {
            locked = true
            if let base = CVPixelBufferGetBaseAddressOfPlane(image, 0) {
                gray = Gray(px: UnsafePointer(base.assumingMemoryBound(to: UInt8.self)),
                            w: CVPixelBufferGetWidthOfPlane(image, 0), h: CVPixelBufferGetHeightOfPlane(image, 0),
                            stride: CVPixelBufferGetBytesPerRowOfPlane(image, 0))
            }
        }
        defer { if locked { CVPixelBufferUnlockBaseAddress(image, .readOnly) } }

        var free = tracks
        var median: Double?
        var asked = false
        for i in boxes.indices.sorted(by: { boxes[$0].conf > boxes[$1].conf }) {
            let rect = boxes[i].rect
            var best: Track?
            var bestIoU: CGFloat = 0
            for t in free {
                let v = SpeciesTracker.iou(t.box, rect)
                if v > bestIoU { bestIoU = v; best = t }
            }
            let track: Track
            if let b = best, bestIoU >= 0.3 {
                track = b
                free.removeAll { $0 === b }
            } else {
                track = Track(id: nextId, box: rect, seen: now)
                nextId += 1
                tracks.append(track)
            }
            track.box = rect
            track.seen = now
            if let g = gray, g.w >= 64, g.h >= 64 {
                if now - track.tileAt >= SpeciesTracker.tilePeriod {
                    if median == nil { median = SpeciesTracker.frameMedian(g) }
                    if let tile = SpeciesTracker.makeTile(g, median: median ?? 0, box: rect) {
                        track.tiles.append(tile)
                        if track.tiles.count > 25 { track.tiles.removeFirst(track.tiles.count - 25) }
                        track.tileAt = now
                    }
                }
                if !asked, track.tiles.count >= SpeciesTracker.minTiles, now - track.askedAt >= SpeciesTracker.classifyPeriod {
                    asked = true                // не більше одного запиту до моделі на кадр
                    track.askedAt = now
                    if let p = predict(track.tiles) {
                        track.probs.append(p)
                        if track.probs.count > 3 { track.probs.removeFirst() }
                        var mean = [Float](repeating: 0, count: p.count)
                        for q in track.probs { for k in 0..<mean.count { mean[k] += q[k] / Float(track.probs.count) } }
                        var top = 0
                        for k in 1..<mean.count where mean[k] > mean[top] { top = k }
                        track.conf = mean[top]
                        track.label = mean[top] >= SpeciesModel.thresholds[top] ? top : -2
                    }
                }
                result[i] = TrackInfo(id: track.id, species: track.label, confidence: track.conf)
            } else {
                result[i] = TrackInfo(id: track.id, species: -3, confidence: 0)
            }
        }
        return result
    }

    private static func iou(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let i = a.intersection(b)
        if i.isNull || i.isEmpty { return 0 }
        let inter = i.width * i.height
        let union = a.width * a.height + b.width * b.height - inter
        return union > 0 ? inter / union : 0
    }

    // MARK: модель

    private func loadModel() {
        guard model == nil, !modelFailed else { return }
        guard let url = Bundle.main.url(forResource: "Cacophony", withExtension: "mlmodelc") else {
            modelFailed = true
            return
        }
        do {
            let cfg = MLModelConfiguration()
            cfg.computeUnits = .all
            let m = try MLModel(contentsOf: url, configuration: cfg)
            if let name = m.modelDescription.inputDescriptionsByName.keys.first { inputName = name }
            if let name = m.modelDescription.outputDescriptionsByName.keys.first { outputName = name }
            model = m
        } catch {
            modelFailed = true
        }
    }

    private func predict(_ tiles: [[Float]]) -> [Float]? {
        loadModel()
        guard let model = model else { return nil }
        let size = 2 * SpeciesTracker.tile                    // 64
        let side = SpeciesTracker.grid * size                 // 320
        guard let arr = try? MLMultiArray(shape: [1, NSNumber(value: side), NSNumber(value: side), 3], dataType: .float32) else {
            return nil
        }
        let total = side * side * 3
        let p = arr.dataPointer.bindMemory(to: Float32.self, capacity: total)
        for k in 0..<total { p[k] = 0 }
        for (k, t) in tiles.suffix(SpeciesTracker.grid * SpeciesTracker.grid).enumerated() {
            let r = k / SpeciesTracker.grid, c = k % SpeciesTracker.grid
            for y in 0..<size {
                let rowBase = ((r * size + y) * side + c * size) * 3
                for x in 0..<size {
                    let a = t[y * size + x], b = t[size * size + y * size + x]
                    p[rowBase + x * 3] = a          // «thermal»: яскравість замість температури
                    p[rowBase + x * 3 + 1] = b      // «thermal_norm»
                    p[rowBase + x * 3 + 2] = b      // «filtered»: без тла збігається з попереднім
                }
            }
        }
        guard let input = try? MLDictionaryFeatureProvider(dictionary: [inputName: MLFeatureValue(multiArray: arr)]),
              let out = try? model.prediction(from: input),
              let probs = out.featureValue(for: outputName)?.multiArrayValue,
              probs.count >= SpeciesModel.labels.count else {
            return nil
        }
        return (0..<SpeciesModel.labels.count).map { probs[$0].floatValue }
    }

    // MARK: підготовка вирізки (те саме, що make_tile у vx_species.py)

    /// Медіана яскравості кадру за рідкою сіткою (кожен 8-й піксель).
    private static func frameMedian(_ g: Gray) -> Double {
        var hist = [Int](repeating: 0, count: 256)
        var n = 0
        var y = 0
        while y < g.h {
            var x = 0
            while x < g.w {
                hist[Int(g.px[y * g.stride + x])] += 1
                n += 1
                x += 8
            }
            y += 8
        }
        var acc = 0
        for v in 0..<256 {
            acc += hist[v]
            if acc * 2 >= n { return Double(v) }
        }
        return 0
    }

    private static func makeTile(_ g: Gray, median: Double, box: CGRect) -> [Float]? {
        let n = tile
        let w = Double(g.w), h = Double(g.h)
        let u = w / camW                                    // пікселів відео на одиницю камери
        let bw = Double(box.width) * w / u, bh = Double(box.height) * h / u
        let s = max(bw, bh, 4.0) + margin
        let scale = min(maxUp, Double(n) / s)
        let side = Double(n) / scale * u                    // сторона квадрата у пікселях відео
        let cx = Double(box.midX) * w, cy = Double(box.midY) * h
        let cell = side / Double(n)
        var ex = [Int](repeating: 0, count: n + 1), ey = [Int](repeating: 0, count: n + 1)
        for i in 0...n {
            ex[i] = Int((cx - side / 2 + Double(i) * cell).rounded(.down))
            ey[i] = Int((cy - side / 2 + Double(i) * cell).rounded(.down))
        }
        // кожен піксель вирізки — середнє свого квадратика відео; за межами кадру повторюється крайній піксель
        var t = [Float](repeating: 0, count: n * n)
        var sum = 0.0
        for j in 0..<n {
            let y0 = ey[j], y1 = max(ey[j + 1], ey[j] + 1)
            for i in 0..<n {
                let x0 = ex[i], x1 = max(ex[i + 1], ex[i] + 1)
                var acc = 0
                for y in y0..<y1 {
                    let row = min(max(y, 0), g.h - 1) * g.stride
                    for x in x0..<x1 { acc += Int(g.px[row + min(max(x, 0), g.w - 1)]) }
                }
                let v = Double(acc) / Double((y1 - y0) * (x1 - x0))
                t[j * n + i] = Float(v)
                sum += v - median
            }
        }
        let clipNegative = sum >= 0
        var d = [Double](repeating: 0, count: n * n)
        var mn = Double.greatestFiniteMagnitude, mx = -Double.greatestFiniteMagnitude
        for k in 0..<(n * n) {
            var v = Double(t[k]) - median
            if clipNegative && v < 0 { v = 0 }
            d[k] = v
            mn = min(mn, v)
            mx = max(mx, v)
        }
        if mx - mn < 1e-6 { return nil }
        var norm = [UInt8](repeating: 0, count: n * n)
        for k in 0..<(n * n) {
            norm[k] = UInt8(min(255, max(0, ((d[k] - mn) / (mx - mn) * 255).rounded(.toNearestOrEven))))
        }
        let kernel = max(2, Int(8 * scale))
        let eq = clahe32(norm, cells: kernel >= 24 ? 1 : (kernel >= 12 ? 2 : 4))
        return up2(t) + up2(eq)
    }

    /// CLAHE як в OpenCV для квадрата 32x32 із сіткою cells x cells (1, 2 або 4), clipLimit 2.0.
    private static func clahe32(_ img: [UInt8], cells n: Int) -> [Float] {
        let size = tile
        let ts = size / n
        let area = ts * ts
        let clip = max(1, Int(2.0 * Double(area) / 256.0))
        var luts = [Float](repeating: 0, count: n * n * 256)
        for ty in 0..<n {
            for tx in 0..<n {
                var hist = [Int](repeating: 0, count: 256)
                for y in (ty * ts)..<((ty + 1) * ts) {
                    for x in (tx * ts)..<((tx + 1) * ts) { hist[Int(img[y * size + x])] += 1 }
                }
                var excess = 0
                for v in 0..<256 where hist[v] > clip {
                    excess += hist[v] - clip
                    hist[v] = clip
                }
                let batch = excess / 256
                var residual = excess % 256
                for v in 0..<256 { hist[v] += batch }
                if residual > 0 {
                    let step = max(256 / residual, 1)
                    var i = 0
                    while i < 256 && residual > 0 {
                        hist[i] += 1
                        residual -= 1
                        i += step
                    }
                }
                var cum = 0
                let base = (ty * n + tx) * 256
                for v in 0..<256 {
                    cum += hist[v]
                    luts[base + v] = Float((Double(cum) * 255.0 / Double(area)).rounded(.toNearestOrEven))
                }
            }
        }
        // між таблицями сусідніх клітинок — білінійно
        var i1 = [Int](repeating: 0, count: size), i2 = [Int](repeating: 0, count: size)
        var wt = [Float](repeating: 0, count: size)
        for k in 0..<size {
            let f = Double(k) / Double(ts) - 0.5
            let lo = Int(f.rounded(.down))
            wt[k] = Float(f - Double(lo))
            i2[k] = min(max(lo + 1, 0), n - 1)
            i1[k] = min(max(lo, 0), n - 1)
        }
        var out = [Float](repeating: 0, count: size * size)
        for y in 0..<size {
            for x in 0..<size {
                let v = Int(img[y * size + x])
                let top = luts[(i1[y] * n + i1[x]) * 256 + v] * (1 - wt[x]) + luts[(i1[y] * n + i2[x]) * 256 + v] * wt[x]
                let bot = luts[(i2[y] * n + i1[x]) * 256 + v] * (1 - wt[x]) + luts[(i2[y] * n + i2[x]) * 256 + v] * wt[x]
                out[y * size + x] = min(255, max(0, (top * (1 - wt[y]) + bot * wt[y]).rounded(.toNearestOrEven)))
            }
        }
        return out
    }

    /// Збільшення 32x32 -> 64x64 білінійно (центри пікселів, краї повторюються).
    private static func up2(_ a: [Float]) -> [Float] {
        let n = tile, m = 2 * tile
        var i0 = [Int](repeating: 0, count: m), i1 = [Int](repeating: 0, count: m)
        var f = [Float](repeating: 0, count: m)
        for k in 0..<m {
            let pos = (Double(k) + 0.5) / 2 - 0.5
            let lo = Int(pos.rounded(.down))
            f[k] = Float(pos - Double(lo))
            i1[k] = min(max(lo + 1, 0), n - 1)
            i0[k] = min(max(lo, 0), n - 1)
        }
        var out = [Float](repeating: 0, count: m * m)
        for y in 0..<m {
            for x in 0..<m {
                let top = a[i0[y] * n + i0[x]] * (1 - f[x]) + a[i0[y] * n + i1[x]] * f[x]
                let bot = a[i1[y] * n + i0[x]] * (1 - f[x]) + a[i1[y] * n + i1[x]] * f[x]
                out[y * m + x] = top * (1 - f[y]) + bot * f[y]
            }
        }
        return out
    }
}

// MARK: - журнал спостережень

struct Sighting: Codable, Identifiable {
    var id = UUID()
    let time: Date
    let seconds: Double
    let yolo: String
    let conf: Float
    let species: String
    let spConf: Float
}

/// Журнал спостережень за тваринами; зберігається у файлі sightings.json у документах застосунку.
final class SightingJournal: ObservableObject {
    @Published private(set) var rows: [Sighting] = []

    private let file: URL

    init() {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        file = dir.appendingPathComponent("sightings.json")
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([Sighting].self, from: data) {
            rows = saved
        }
    }

    func add(_ s: Sighting) {
        rows.insert(s, at: 0)
        if rows.count > 500 { rows.removeLast(rows.count - 500) }
        save()
    }

    func clear() {
        rows = []
        try? FileManager.default.removeItem(at: file)
    }

    private func save() {
        if let data = try? JSONEncoder().encode(rows) { try? data.write(to: file, options: .atomic) }
    }
}

/// Перемикач експериментального визначення виду для вкладки «Керування».
struct SpeciesToggle: View {
    @ObservedObject var detector: ObjectDetector

    var body: some View {
        ToggleRow(title: "Вид тварини (експеримент)",
                  note: note,
                  isOn: Binding(get: { detector.speciesEnabled }, set: { detector.speciesEnabled = $0 }))
            .disabled(!detector.speciesAvailable)
    }

    private var note: String {
        if !detector.speciesAvailable { return "Недоступне: модель виду не вбудовано в цю збірку." }
        if detector.speciesEnabled && !detector.enabled { return "Працює лише разом із розпізнаванням об'єктів — увімкніть його." }
        return "Модель The Cacophony Project пробує назвати вид знайденого об'єкта. Навчена на інших камерах і фауні Нової Зеландії, тож підпис зі знаком «?» може бути хибним."
    }
}

/// Журнал спостережень для вкладки «Керування».
struct SightingsSection: View {
    @ObservedObject var journal: SightingJournal
    @State private var confirmClear = false

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    var body: some View {
        SectionTitle("Спостереження за тваринами")
        if journal.rows.isEmpty {
            Note("Поки що порожньо. Запис з'являється, коли тварина зникає з кадру.")
        } else {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(journal.rows.prefix(30)) { row in
                    Text(line(row))
                        .font(.caption)
                        .foregroundColor(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ActionButton(title: "Очистити журнал") { confirmClear = true }
                .confirmationDialog("Видалити всі записи журналу спостережень?", isPresented: $confirmClear, titleVisibility: .visible) {
                    Button("Видалити", role: .destructive) { journal.clear() }
                    Button("Скасувати", role: .cancel) {}
                }
        }
    }

    private func line(_ r: Sighting) -> String {
        var text = "\(SightingsSection.stamp.string(from: r.time)) · \(String(format: "%.1f", r.seconds)) с · "
        text += "\(DetectionStyle.name(r.yolo)) \(Int((r.conf * 100).rounded()))%"
        if !r.species.isEmpty {
            text += " · вид: \(SpeciesModel.name(r.species))? \(Int((r.spConf * 100).rounded()))%"
        }
        return text
    }
}
