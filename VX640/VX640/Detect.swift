import Foundation
import CoreGraphics
import CoreML
import CoreMedia
import CoreVideo
import SwiftUI
import VideoToolbox
import Vision

/// Один знайдений об'єкт. Прямокутник у частках кадру (0…1), початок координат угорі ліворуч.
struct Detection: Identifiable {
    let id: Int
    let rect: CGRect
    let label: String
    let confidence: Float
    /// Експериментальний вид: індекс у SpeciesModel.labels, -1 — ще збираються кадри, -2 — модель не впевнена, -3 — вимкнено.
    var species = -3
    var speciesConfidence: Float = 0
}

/// Розпізнавання об'єктів на відео нейромережею YOLO (Core ML).
///
/// Екран показує стиснений потік сам, тому для нейромережі кадри декодуються окремо (VideoToolbox),
/// а розпізнавання йде у власній черзі й пропускає кадри, якщо не встигає.
/// Модель VXThermal.mlmodelc потрапляє в застосунок під час збирання; без неї функція вимкнена.
final class ObjectDetector: ObservableObject, @unchecked Sendable {
    @Published var enabled = false {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "detect")
            lock.lock(); active = enabled; lock.unlock()
            if !enabled { detections = []; rate = 0 }
            status = enabled ? "Запуск розпізнавання…" : ""
        }
    }
    /// Експериментальне визначення виду тварини (другий етап після YOLO).
    @Published var speciesEnabled = false {
        didSet {
            UserDefaults.standard.set(speciesEnabled, forKey: "species")
            lock.lock(); speciesActive = speciesEnabled; lock.unlock()
        }
    }
    @Published private(set) var detections: [Detection] = []
    @Published private(set) var status = ""
    @Published private(set) var rate: Double = 0
    /// Співвідношення сторін кадру — щоб накласти рамки точно на картинку.
    @Published private(set) var aspect: CGFloat = 4.0 / 3.0

    let available: Bool
    let speciesAvailable = SpeciesTracker.available
    let journal = SightingJournal()
    static let minConfidence: Float = 0.35
    /// Верхня смужка кадру, де прилад малює рядок стану й напис компаса (частка висоти).
    static let statusBar: CGFloat = 0.10

    private let lock = NSLock()
    private var active = false                  // копія enabled для черги відео
    private var speciesActive = false           // копія speciesEnabled для черги розпізнавання
    private var busy = false
    private var failed = false
    private var lastRun = Date.distantPast

    // лише в черзі відео
    private var session: VTDecompressionSession?
    private var sessionFormat: CMVideoFormatDescription?

    // лише в черзі work
    private let work = DispatchQueue(label: "vx.detect", qos: .userInitiated)
    private var request: VNCoreMLRequest?
    private var runs = 0
    private var rateMark = Date()
    private let tracker = SpeciesTracker()
    private var openSightings: [Int: OpenSighting] = [:]

    private struct OpenSighting {
        var start: TimeInterval
        var last: TimeInterval
        var frames = 0
        var animal = 0
        var yolo: String
        var conf: Float = 0
        var species = ""
        var spConf: Float = 0
    }

    init() {
        available = Bundle.main.url(forResource: "VXThermal", withExtension: "mlmodelc") != nil
        if available && UserDefaults.standard.bool(forKey: "detect") {
            enabled = true                      // didSet в init не викликається — виставляємо решту вручну
            active = true
            status = "Запуск розпізнавання…"
        }
        if speciesAvailable && UserDefaults.standard.bool(forKey: "species") {
            speciesEnabled = true
            speciesActive = true
        }
    }

    // MARK: вхід із черги відео

    /// Кожен кадр потоку: декодер має бачити їх усі, інакше картинка розсиплеться.
    func feed(_ sample: CMSampleBuffer, format: CMVideoFormatDescription, isKey: Bool) {
        lock.lock()
        let on = active && !failed
        lock.unlock()
        guard on else {
            dropSession()
            return
        }
        if let current = sessionFormat, !CFEqual(current, format) { dropSession() }
        if session == nil {
            guard isKey else { return }         // декодер можна почати лише з ключового кадру
            let attrs: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
            var made: VTDecompressionSession?
            let rc = VTDecompressionSessionCreate(
                allocator: kCFAllocatorDefault, formatDescription: format, decoderSpecification: nil,
                imageBufferAttributes: attrs as CFDictionary, outputCallback: nil, decompressionSessionOut: &made)
            guard rc == noErr, let s = made else { return }
            session = s
            sessionFormat = format
        }
        guard let s = session else { return }
        let rc = VTDecompressionSessionDecodeFrame(s, sampleBuffer: sample, flags: [], infoFlagsOut: nil) { [weak self] status, _, image, _, _ in
            guard status == noErr, let image = image else { return }
            self?.consider(image)
        }
        if rc != noErr { dropSession() }        // наступний ключовий кадр створить декодер заново
    }

    /// Потік зупинився або перезапускається (викликається з черги відео).
    func reset() {
        dropSession()
        work.async {
            self.tracker.reset()
            self.closeSightings(olderThan: nil)
        }
        DispatchQueue.main.async {
            self.detections = []
            self.rate = 0
        }
    }

    private func dropSession() {
        if let s = session { VTDecompressionSessionInvalidate(s) }
        session = nil
        sessionFormat = nil
    }

    // MARK: розпізнавання

    private func consider(_ image: CVImageBuffer) {
        lock.lock()
        let now = Date()
        if busy || now.timeIntervalSince(lastRun) < 0.08 {
            lock.unlock()
            return
        }
        busy = true
        lastRun = now
        lock.unlock()
        work.async {
            self.run(image)
            self.lock.lock()
            self.busy = false
            self.lock.unlock()
        }
    }

    private func loadModel() {
        do {
            guard let url = Bundle.main.url(forResource: "VXThermal", withExtension: "mlmodelc") else {
                throw VXError.msg("модель не вбудовано в цю збірку")
            }
            let cfg = MLModelConfiguration()
            cfg.computeUnits = .all
            let model = try VNCoreMLModel(for: MLModel(contentsOf: url, configuration: cfg))
            let r = VNCoreMLRequest(model: model)
            r.imageCropAndScaleOption = .scaleFill
            request = r
        } catch {
            lock.lock(); failed = true; lock.unlock()
            let text = "Не вдалося завантажити модель: \(error.localizedDescription)"
            DispatchQueue.main.async {
                self.status = text
                self.detections = []
            }
        }
    }

    private func run(_ image: CVImageBuffer) {
        if request == nil { loadModel() }
        guard let request = request else { return }
        let started = Date()
        do {
            try VNImageRequestHandler(cvPixelBuffer: image, orientation: .up, options: [:]).perform([request])
        } catch {
            return
        }
        var found = [Detection]()
        for (i, o) in ((request.results as? [VNRecognizedObjectObservation]) ?? []).enumerated() {
            guard let top = o.labels.first, top.confidence >= ObjectDetector.minConfidence else { continue }
            let b = o.boundingBox               // Vision рахує від нижнього лівого кута
            if 1 - b.midY < ObjectDetector.statusBar { continue }   // напис у рядку стану приладу, а не об'єкт
            found.append(Detection(id: i,
                                   rect: CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height),
                                   label: top.identifier, confidence: top.confidence))
        }
        lock.lock()
        let wantSpecies = speciesActive
        lock.unlock()
        let now = Date().timeIntervalSinceReferenceDate
        let infos = tracker.update(image: image, boxes: found.map { (rect: $0.rect, conf: $0.confidence) },
                                   classify: wantSpecies, now: now)
        for i in found.indices {
            found[i].species = infos[i].species
            found[i].speciesConfidence = infos[i].confidence
            watch(found[i], track: infos[i].id, now: now)
        }
        closeSightings(olderThan: now - 2)
        let latency = Int((Date().timeIntervalSince(started) * 1000).rounded())
        let w = CGFloat(CVPixelBufferGetWidth(image)), h = CGFloat(CVPixelBufferGetHeight(image))
        runs += 1
        var newRate: Double?
        let dt = Date().timeIntervalSince(rateMark)
        if dt >= 2 {
            newRate = Double(runs) / dt
            runs = 0
            rateMark = Date()
        }
        let shown = found
        DispatchQueue.main.async {
            guard self.enabled else { return }
            self.detections = shown
            if h > 0 { self.aspect = w / h }
            if let r = newRate { self.rate = r }
            self.status = self.rate > 0
                ? "Працює: \(Int(self.rate.rounded())) кадрів за секунду, затримка \(latency) мс на кадр."
                : "Працює, затримка \(latency) мс на кадр."
        }
    }

    // MARK: журнал спостережень (лише в черзі work)

    /// Об'єкт, який YOLO назвав твариною або модель виду віднесла до тварин.
    private func watch(_ d: Detection, track: Int, now: TimeInterval) {
        var o = openSightings[track] ?? OpenSighting(start: now, last: now, yolo: d.label)
        o.last = now
        o.frames += 1
        if d.label == "animal" {
            o.animal += 1
            o.yolo = d.label
        }
        o.conf = max(o.conf, d.confidence)
        if d.species >= 0 && d.species < SpeciesModel.labels.count {
            o.species = SpeciesModel.labels[d.species]
            o.spConf = d.speciesConfidence
        }
        openSightings[track] = o
    }

    /// Закриває спостереження, яких не видно від моменту `olderThan` (nil — усі).
    private func closeSightings(olderThan limit: TimeInterval?) {
        for (key, o) in openSightings {
            if let limit = limit, o.last > limit { continue }
            openSightings[key] = nil
            let bySpecies = !o.species.isEmpty && !SpeciesModel.notAnimal.contains(o.species)
            // коротке миготіння рамки — не спостереження
            guard o.last - o.start >= 1, o.animal >= 8 || (bySpecies && o.frames >= 8) else { continue }
            let row = Sighting(time: Date(timeIntervalSinceReferenceDate: o.start), seconds: o.last - o.start,
                               yolo: o.yolo, conf: o.conf, species: o.species, spConf: o.spConf)
            DispatchQueue.main.async { self.journal.add(row) }
        }
    }
}

// MARK: - вигляд

enum DetectionStyle {
    static func name(_ label: String) -> String {
        switch label {
        case "person": return "людина"
        case "car": return "авто"
        case "bicycle": return "велосипед"
        case "animal": return "тварина"
        default: return label
        }
    }

    /// Підпис рамки: клас і впевненість YOLO, далі — експериментальний вид зі знаком питання.
    static func caption(_ d: Detection) -> String {
        var text = "\(name(d.label)) \(Int((d.confidence * 100).rounded()))%"
        if d.species >= 0 && d.species < SpeciesModel.labels.count {
            text += " · \(SpeciesModel.name(SpeciesModel.labels[d.species]))? \(Int((d.speciesConfidence * 100).rounded()))%"
        } else if d.species == -2 {
            text += " · вид не визначено"
        } else if d.species == -1 {
            text += " · вид…"
        }
        return text
    }

    static func color(_ label: String) -> Color {
        switch label {
        case "person": return Color(red: 1.0, green: 0.82, blue: 0.25)
        case "car": return Color(red: 0.30, green: 0.79, blue: 0.94)
        case "bicycle": return Color(red: 0.72, green: 0.61, blue: 1.0)
        case "animal": return Color(red: 0.37, green: 0.88, blue: 0.54)
        default: return .white
        }
    }
}

/// Рамки поверх відео. `fill` — відео розтягнуте на весь екран з обрізанням країв.
struct DetectionOverlay: View {
    @ObservedObject var detector: ObjectDetector
    var fill = false

    var body: some View {
        GeometryReader { geo in
            let area = videoRect(in: geo.size)
            ZStack(alignment: .topLeading) {
                ForEach(detector.detections) { d in
                    DetectionBox(detection: d, area: area)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Де саме в цьому прямокутнику намальовано кадр.
    private func videoRect(in size: CGSize) -> CGRect {
        let a = max(detector.aspect, 0.1)
        guard size.width > 0, size.height > 0 else { return .zero }
        let fitW = min(size.width, size.height * a), fillW = max(size.width, size.height * a)
        let w = fill ? fillW : fitW
        let h = w / a
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }
}

struct DetectionBox: View {
    let detection: Detection
    let area: CGRect

    var body: some View {
        let color = DetectionStyle.color(detection.label)
        let x = area.minX + detection.rect.minX * area.width
        let y = area.minY + detection.rect.minY * area.height
        let w = max(2, detection.rect.width * area.width)
        let h = max(2, detection.rect.height * area.height)
        return Rectangle()
            .stroke(color, lineWidth: 2)
            .frame(width: w, height: h)
            .overlay(alignment: .topLeading) {
                Text(DetectionStyle.caption(detection))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(color)
                    .fixedSize()
                    .offset(y: y >= 18 ? -18 : 0)
            }
            .offset(x: x, y: y)
    }
}

/// Перемикач розпізнавання для вкладки «Керування».
struct DetectToggle: View {
    @ObservedObject var detector: ObjectDetector

    var body: some View {
        ToggleRow(title: "Розпізнавання об'єктів",
                  note: note,
                  isOn: Binding(get: { detector.enabled }, set: { detector.enabled = $0 }))
            .disabled(!detector.available)
    }

    private var note: String {
        if !detector.available { return "Недоступне: модель не вбудовано в цю збірку." }
        if detector.enabled && !detector.status.isEmpty { return detector.status }
        return "Нейромережа YOLO позначає на відео людей, транспорт і тварин. Працює на телефоні."
    }
}
