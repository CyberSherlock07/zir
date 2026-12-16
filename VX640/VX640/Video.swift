import Foundation
import AVFoundation
import CoreMedia
import SwiftUI
import UIKit

/// Живе відео з приладу: RTSP поверх TCP (interleaved) -> H.264 -> AVSampleBufferDisplayLayer.
/// Логіку протоколу перевірено на приладі прототипом rtsp_proto.py (сервер rtsp_demo, один NAL на кадр, FU-A для великих).
final class VideoStream: ObservableObject, @unchecked Sendable {
    @Published var playing = false
    @Published var fps: Double = 0

    let displayLayer = AVSampleBufferDisplayLayer()
    /// Розпізнавання об'єктів: отримує ті самі кадри, що й екран.
    let detector = ObjectDetector()

    private let queue = DispatchQueue(label: "vx.video")
    private var tcp: TCPClient?
    private var host: String?
    private var wanted = false
    private var generation = 0

    // розбір потоку (лише в черзі queue)
    private var buf = [UInt8]()
    private var pos = 0
    private var cseq = 0
    private var stage = 0                 // 1 DESCRIBE, 2 SETUP, 3 PLAY, 4 грає
    private var session = ""
    private var fu = [UInt8]()
    private var sps: [UInt8]?
    private var pps: [UInt8]?
    private var format: CMVideoFormatDescription?
    private var needKey = true
    private var lastPacket = Date()
    private var frames = 0
    private var fpsMark = Date()
    private var timer: DispatchSourceTimer?

    init() {
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = UIColor.black.cgColor
    }

    // MARK: керування

    func start(host: String) {
        queue.async {
            if self.wanted && self.host == host { return }
            if self.wanted { self.teardown() }
            self.wanted = true
            self.host = host
            self.open()
            self.startTimer()
        }
    }

    func stop() {
        queue.async {
            self.wanted = false
            self.host = nil
            self.timer?.cancel()
            self.timer = nil
            self.teardown()
        }
    }

    /// Після повернення застосунку з фону шар може бути несправний — починаємо з ключового кадру.
    func refresh() {
        queue.async {
            guard self.wanted else { return }
            self.teardown()
            self.open()
        }
    }

    private func startTimer() {
        timer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1, repeating: 1)
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    private var ticks = 0

    private func tick() {
        guard wanted else { return }
        ticks += 1
        let now = Date()
        let dt = now.timeIntervalSince(fpsMark)
        if dt >= 2 {
            let v = Double(frames) / dt
            frames = 0
            fpsMark = now
            DispatchQueue.main.async { self.fps = v }
        }
        if now.timeIntervalSince(lastPacket) > 4 {
            // потік завис або ще не відкрився — пробуємо знову
            teardown()
            open()
        } else if stage == 4 && ticks % 25 == 0 {
            request("OPTIONS", url: baseURL, extra: "Session: \(session)\r\n")
        }
    }

    private var baseURL: String { "rtsp://\(host ?? ""):554/chn0" }

    private func teardown() {
        generation += 1
        tcp?.onData = nil
        tcp?.close()
        tcp = nil
        buf.removeAll(keepingCapacity: true)
        pos = 0
        stage = 0
        fu.removeAll()
        needKey = true
        displayLayer.flush()
        detector.reset()
        DispatchQueue.main.async {
            self.playing = false
            self.fps = 0
        }
    }

    private func open() {
        guard let host = host else { return }
        generation += 1
        let gen = generation
        lastPacket = Date()
        cseq = 0
        let c = TCPClient(host: host, port: 554, queue: queue)
        c.onData = { [weak self] d in
            guard let self = self, self.generation == gen else { return }
            self.feed(d)
        }
        tcp = c
        Task {
            do {
                try await c.connect(timeout: 3)
                self.queue.async {
                    guard self.generation == gen else { return }
                    self.stage = 1
                    self.request("DESCRIBE", url: self.baseURL, extra: "Accept: application/sdp\r\n")
                }
            } catch {
                // наступну спробу зробить tick()
            }
        }
    }

    private func request(_ method: String, url: String, extra: String = "") {
        cseq += 1
        let s = "\(method) \(url) RTSP/1.0\r\nCSeq: \(cseq)\r\nUser-Agent: VX640-iOS\r\n\(extra)\r\n"
        tcp?.sendNow(Data(s.utf8))
    }

    // MARK: розбір RTSP / RTP

    private func feed(_ d: Data) {
        buf.append(contentsOf: d)
        while true {
            let avail = buf.count - pos
            if avail < 4 { break }
            if buf[pos] == 0x24 {
                let n = Int(buf[pos + 2]) << 8 | Int(buf[pos + 3])
                if avail < 4 + n { break }
                if buf[pos + 1] == 0 { rtp(pos + 4, n) }
                pos += 4 + n
            } else {
                // текстова відповідь RTSP
                guard let end = findHeaderEnd() else {
                    if avail > 65536 { pos = buf.count }     // сміття — відкидаємо
                    break
                }
                let head = String(decoding: buf[pos..<end], as: UTF8.self)
                var bodyLen = 0
                for line in head.components(separatedBy: "\r\n") {
                    let l = line.lowercased()
                    if l.hasPrefix("content-length:") {
                        bodyLen = max(0, Int(l.dropFirst(15).trimmingCharacters(in: .whitespaces)) ?? 0)
                    }
                }
                if buf.count - (end + 4) < bodyLen { break }
                let body = String(decoding: buf[(end + 4)..<(end + 4 + bodyLen)], as: UTF8.self)
                pos = end + 4 + bodyLen
                response(head, body)
            }
        }
        if pos > 0 && (pos == buf.count || pos > 262144) {
            buf.removeFirst(pos)
            pos = 0
        }
    }

    private func findHeaderEnd() -> Int? {
        var i = pos
        let n = buf.count
        while i + 3 < n {
            if buf[i] == 13 && buf[i + 1] == 10 && buf[i + 2] == 13 && buf[i + 3] == 10 { return i }
            i += 1
        }
        return nil
    }

    private func header(_ head: String, _ name: String) -> String? {
        for line in head.components(separatedBy: "\r\n") {
            if line.lowercased().hasPrefix(name + ":") {
                return String(line.dropFirst(name.count + 1)).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    private func response(_ head: String, _ body: String) {
        lastPacket = Date()
        guard head.hasPrefix("RTSP/1.0 200") else {
            if stage < 4 { stage = 0 }        // помилка під час відкриття — tick() перезапустить
            return
        }
        switch stage {
        case 1:
            // SDP: адреса доріжки відео та (запасні) SPS/PPS
            var track = baseURL
            var inVideo = false
            for raw in body.components(separatedBy: "\n") {
                let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if line.hasPrefix("m=") { inVideo = line.hasPrefix("m=video") }
                if inVideo && line.hasPrefix("a=control:") {
                    let c = String(line.dropFirst(10))
                    if c.hasPrefix("rtsp://") { track = c } else if c != "*" { track = baseURL + "/" + c }
                }
                if inVideo, let r = line.range(of: "sprop-parameter-sets=") {
                    let v = line[r.upperBound...].prefix(while: { $0 != ";" && $0 != " " })
                    let parts = v.split(separator: ",")
                    if parts.count >= 2, let s = Data(base64Encoded: String(parts[0])), let p = Data(base64Encoded: String(parts[1])) {
                        if sps == nil { sps = [UInt8](s) }
                        if pps == nil { pps = [UInt8](p) }
                    }
                }
            }
            stage = 2
            request("SETUP", url: track, extra: "Transport: RTP/AVP/TCP;unicast;interleaved=0-1\r\n")
        case 2:
            session = (header(head, "session") ?? "").components(separatedBy: ";")[0]
            stage = 3
            request("PLAY", url: baseURL, extra: "Session: \(session)\r\nRange: npt=0.000-\r\n")
        case 3:
            stage = 4
        default:
            break
        }
    }

    private func rtp(_ start: Int, _ n: Int) {
        lastPacket = Date()
        guard n >= 13 else { return }
        let b0 = buf[start]
        var o = start + 12 + 4 * Int(b0 & 0x0F)
        var end = start + n
        if b0 & 0x10 != 0 {                              // розширення заголовка
            guard o + 4 <= end else { return }
            o += 4 + 4 * (Int(buf[o + 2]) << 8 | Int(buf[o + 3]))
        }
        if b0 & 0x20 != 0 { end -= Int(buf[end - 1]) }   // вирівнювання
        guard o < end else { return }
        let t = buf[o] & 0x1F
        if t >= 1 && t <= 23 {
            nal(Array(buf[o..<end]))
        } else if t == 24 {                              // STAP-A: кілька NAL в одному пакеті
            var q = o + 1
            while q + 2 <= end {
                let l = Int(buf[q]) << 8 | Int(buf[q + 1])
                q += 2
                if l == 0 || q + l > end { break }
                nal(Array(buf[q..<(q + l)]))
                q += l
            }
        } else if t == 28 {                              // FU-A: NAL частинами
            guard o + 2 <= end else { return }
            let h = buf[o + 1]
            if h & 0x80 != 0 {
                fu.removeAll(keepingCapacity: true)
                fu.append((buf[o] & 0xE0) | (h & 0x1F))
            }
            if !fu.isEmpty {
                fu.append(contentsOf: buf[(o + 2)..<end])
                if h & 0x40 != 0 {
                    let whole = fu
                    fu.removeAll(keepingCapacity: true)
                    nal(whole)
                }
            }
        }
    }

    // MARK: H.264 -> екран

    private func nal(_ n: [UInt8]) {
        guard let first = n.first else { return }
        switch first & 0x1F {
        case 7:
            if sps == nil || sps! != n { sps = n; format = nil }
        case 8:
            if pps == nil || pps! != n { pps = n; format = nil }
        case 5:
            needKey = false
            show(n)
        case 1:
            if !needKey { show(n) }
        default:
            break
        }
    }

    private func makeFormat() -> CMVideoFormatDescription? {
        guard let sps = sps, let pps = pps else { return nil }
        var out: CMVideoFormatDescription?
        let status: OSStatus = sps.withUnsafeBufferPointer { sp -> OSStatus in
            pps.withUnsafeBufferPointer { pp -> OSStatus in
                let ptrs: [UnsafePointer<UInt8>] = [sp.baseAddress!, pp.baseAddress!]
                let sizes: [Int] = [sp.count, pp.count]
                return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: kCFAllocatorDefault,
                    parameterSetCount: 2,
                    parameterSetPointers: ptrs,
                    parameterSetSizes: sizes,
                    nalUnitHeaderLength: 4,
                    formatDescriptionOut: &out)
            }
        }
        return status == noErr ? out : nil
    }

    private func show(_ n: [UInt8]) {
        if format == nil { format = makeFormat() }
        guard let fmt = format else { return }
        if displayLayer.status == .failed || displayLayer.requiresFlushToResumeDecoding {
            displayLayer.flush()
            needKey = true
            if n[0] & 0x1F != 5 { return }
            needKey = false
        }
        // AVCC: 4 байти довжини + NAL
        let len = n.count
        var data = [UInt8](repeating: 0, count: 4)
        data[0] = UInt8((len >> 24) & 0xFF)
        data[1] = UInt8((len >> 16) & 0xFF)
        data[2] = UInt8((len >> 8) & 0xFF)
        data[3] = UInt8(len & 0xFF)
        data.append(contentsOf: n)

        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: data.count,
            blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
            dataLength: data.count, flags: 0, blockBufferOut: &block) == noErr, let bb = block else { return }
        guard CMBlockBufferAssureBlockMemory(bb) == noErr else { return }
        guard CMBlockBufferReplaceDataBytes(with: data, blockBuffer: bb, offsetIntoDestination: 0, dataLength: data.count) == noErr else { return }

        var sample: CMSampleBuffer?
        var size = data.count
        var timing = CMSampleTimingInfo(duration: CMTime.invalid, presentationTimeStamp: CMTime.invalid, decodeTimeStamp: CMTime.invalid)
        guard CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault, dataBuffer: bb, formatDescription: fmt, sampleCount: 1,
            sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample) == noErr, let sb = sample else { return }

        // показати одразу, без синхронізації за часом
        if let arr = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true), CFArrayGetCount(arr) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(arr, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dict,
                                 Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        displayLayer.enqueue(sb)
        detector.feed(sb, format: fmt, isKey: n[0] & 0x1F == 5)
        frames += 1
        if stage == 4 {
            DispatchQueue.main.async { if !self.playing { self.playing = true } }
        }
    }
}

// MARK: - SwiftUI-обгортка

final class VideoUIView: UIView {
    let videoLayer: AVSampleBufferDisplayLayer

    init(layer: AVSampleBufferDisplayLayer) {
        videoLayer = layer
        super.init(frame: .zero)
        backgroundColor = .black
        self.layer.addSublayer(layer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        videoLayer.frame = bounds
        CATransaction.commit()
    }
}

struct VideoView: UIViewRepresentable {
    let stream: VideoStream

    func makeUIView(context: Context) -> VideoUIView {
        VideoUIView(layer: stream.displayLayer)
    }

    func updateUIView(_ uiView: VideoUIView, context: Context) {}
}
