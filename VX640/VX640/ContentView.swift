import SwiftUI
import AVKit
import UIKit

enum Page: String, CaseIterable, Identifiable {
    case control = "Керування"
    case params = "Параметри"
    case files = "Файли"
    case service = "Сервіс"
    var id: String { rawValue }
}

struct ContentView: View {
    @EnvironmentObject var model: DeviceModel
    @ObservedObject var video: VideoStream
    @State private var page: Page = .control
    @State private var fullscreen = false
    @State private var showControls = true
    @State private var fill = false

    private let modes = ["Clip-On", "Handheld", "Scope", "Helmet"]

    var body: some View {
        GeometryReader { geo in
            Group {
                if fullscreen {
                    fullscreenView
                } else if geo.size.width > geo.size.height {
                    HStack(spacing: 0) {
                        VStack(spacing: 8) {
                            header
                            videoPanel
                            KeyPad()
                        }
                        .padding(10)
                        pages
                            .frame(width: min(380, geo.size.width * 0.42))
                            .background(Theme.panel)
                    }
                } else {
                    VStack(spacing: 8) {
                        header.padding(.horizontal, 10)
                        videoPanel.padding(.horizontal, 10)
                        KeyPad().padding(.horizontal, 10)
                        pages.background(Theme.panel)
                    }
                    .padding(.top, 6)
                }
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .foregroundColor(Theme.text)
        .overlay(alignment: .bottom) { toastView }
        .statusBarHidden(fullscreen)
        .persistentSystemOverlays(fullscreen ? .hidden : .automatic)
    }

    // MARK: повний екран

    /// Відео на весь екран. Дотик до відео показує або ховає кнопки приладу.
    private var fullscreenView: some View {
        ZStack {
            Color.black
            VideoView(stream: video)
                .contentShape(Rectangle())
                .onTapGesture { showControls.toggle() }
                .accessibilityLabel(Text("Відео з приладу"))
                .accessibilityHint(Text("Торкніться, щоб показати або сховати кнопки"))
            DetectionOverlay(detector: video.detector, fill: fill)
            HotSpotOverlay(hot: model.hot, detector: video.detector, host: model.connected ? model.host : "", zoom: model.zoom, fill: fill)
            if showControls {
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Spacer()
                        if video.detector.available {
                            OverlayButton(icon: "viewfinder", label: "Розпізнавання об'єктів") {
                                video.detector.enabled.toggle()
                            }
                        }
                        OverlayButton(icon: fill ? "arrow.down.right.and.arrow.up.left.square" : "arrow.up.left.and.arrow.down.right.square",
                                      label: fill ? "Вмістити кадр повністю" : "Заповнити екран") {
                            setFill(!fill)
                        }
                        OverlayButton(icon: "xmark", label: "Вийти з повного екрана") {
                            exitFullscreen()
                        }
                    }
                    .padding(12)
                    Spacer()
                    KeyPad()
                        .padding(10)
                        .background(Color.black.opacity(0.45))
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                        .frame(maxWidth: 560)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 14)
                }
            }
        }
        .ignoresSafeArea()
    }

    private func setFill(_ on: Bool) {
        fill = on
        video.displayLayer.videoGravity = on ? .resizeAspectFill : .resizeAspect
    }

    private func exitFullscreen() {
        setFill(false)
        fullscreen = false
    }

    // MARK: шапка

    private var header: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Pill(text: model.connected ? model.host : model.message, state: model.connected ? .ok : .bad)
                Pill(text: video.playing ? "відео \(Int(video.fps.rounded())) к/с" : "немає відео",
                     state: video.playing ? .ok : (model.connected ? .bad : .idle))
                if model.connected && model.mode >= 0 {
                    Pill(text: model.mode < modes.count ? modes[model.mode] : "режим \(model.mode)", state: .ok)
                }
                if model.connected && model.rec {
                    Pill(text: "REC", state: .rec)
                }
            }
        }
    }

    // MARK: відео

    private var videoPanel: some View {
        ZStack {
            VideoView(stream: video)
            DetectionOverlay(detector: video.detector)
            HotSpotOverlay(hot: model.hot, detector: video.detector, host: model.connected ? model.host : "", zoom: model.zoom)
            if !video.playing {
                VStack(spacing: 6) {
                    Text(veilTitle).font(.headline)
                    Text(veilText).font(.footnote).foregroundColor(Theme.dim).multilineTextAlignment(.center)
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.bg.opacity(0.88))
            }
        }
        .aspectRatio(4.0 / 3.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line, lineWidth: 1))
        .overlay(alignment: .topTrailing) {
            OverlayButton(icon: "arrow.up.left.and.arrow.down.right", label: "Відео на весь екран") {
                showControls = true
                fullscreen = true
            }
            .padding(8)
        }
    }

    private var veilTitle: String {
        if !model.connected { return model.message }
        if !model.streamOn { return "Відеопотік вимкнено" }
        return "Запуск відео…"
    }

    private var veilText: String {
        if !model.connected {
            return "Увімкніть WiFi на прицілі та під'єднайте телефон до його мережі (MT6-4). Застосунок під'єднається сам."
        }
        if !model.streamOn { return "Увімкніть «WiFi та відеопотік» на вкладці «Сервіс»." }
        return ""
    }

    // MARK: вкладки

    private var pages: some View {
        VStack(spacing: 0) {
            Picker("Розділ", selection: $page) {
                ForEach(Page.allCases) { p in Text(p.rawValue).tag(p) }
            }
            .pickerStyle(.segmented)
            .padding(10)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch page {
                    case .control: ControlPage()
                    case .params: ParamsPage()
                    case .files: FilesPage()
                    case .service: ServicePage()
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder private var toastView: some View {
        if let t = model.toast {
            Text(t)
                .font(.subheadline)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(model.toastIsError ? Color(red: 0.23, green: 0.08, blue: 0.13) : Theme.panel2)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(model.toastIsError ? Theme.bad : Theme.line, lineWidth: 1))
                .padding(.bottom, 18)
                .padding(.horizontal, 20)
        }
    }
}

// MARK: - дрібні елементи

enum PillState { case ok, bad, idle, rec }

struct Pill: View {
    let text: String
    let state: PillState

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(dot).frame(width: 8, height: 8)
            Text(text).font(.caption).lineLimit(1)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(state == .rec ? Color(red: 0.49, green: 0.12, blue: 0.12) : Theme.panel2)
        .clipShape(Capsule())
    }

    private var dot: Color {
        switch state {
        case .ok: return Theme.accent
        case .bad: return Theme.bad
        case .idle: return Theme.dim
        case .rec: return Color.red
        }
    }
}

/// Кругла напівпрозора кнопка поверх відео.
struct OverlayButton: View {
    let icon: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 44, height: 44)
                .background(Color.black.opacity(0.5))
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }
}

struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased())
            .font(.caption2.weight(.semibold))
            .foregroundColor(Theme.dim)
            .padding(.top, 6)
    }
}

struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.caption).foregroundColor(Theme.dim).fixedSize(horizontal: false, vertical: true)
    }
}

/// Перемикач із кількох варіантів (палітра, збільшення).
struct Segments: View {
    let titles: [String]
    let selected: Int
    let action: (Int) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(titles.indices, id: \.self) { i in
                Button {
                    action(i)
                } label: {
                    Text(titles[i])
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(i == selected ? Theme.accent : Color.clear)
                        .foregroundColor(i == selected ? Theme.onAccent : Theme.dim)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(Theme.bg)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

struct ActionButton: View {
    let title: String
    var danger = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 42)
                .background(Theme.bg)
                .foregroundColor(danger ? Theme.bad : Theme.text)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

struct ToggleRow: View {
    let title: String
    var note: String? = nil
    let isOn: Binding<Bool>

    var body: some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let note = note {
                    Text(note).font(.caption).foregroundColor(Theme.dim).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .tint(Theme.accent)
    }
}

// MARK: - кнопки приладу

/// Кнопка, що передає приладу і натискання, і відпускання — як справжня.
struct DeviceKey: View {
    @EnvironmentObject var model: DeviceModel
    let title: String
    var sub: String? = nil
    let code: Int
    var tint: Color = Theme.text
    let label: String
    @GestureState private var down = false

    var body: some View {
        VStack(spacing: 1) {
            Text(title).font(.system(size: 19, weight: .semibold))
            if let sub = sub {
                Text(sub).font(.system(size: 10)).foregroundColor(down ? Theme.onAccent : Theme.dim)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 48)
        .background(down ? Theme.accent : Theme.panel2)
        .foregroundColor(down ? Theme.onAccent : tint)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($down) { _, state, _ in state = true }
        )
        .onChange(of: down) { d in model.key(code, down: d) }      // після скасування жесту кнопка теж відпускається
        .accessibilityLabel(Text(label))
        .accessibilityAddTraits(.isButton)
        .opacity(model.connected ? 1 : 0.45)
        .allowsHitTesting(model.connected)
    }
}

struct KeyPad: View {
    var body: some View {
        HStack(spacing: 6) {
            DeviceKey(title: "◀", sub: "фото", code: 4, label: "Вліво, на головному екрані фото")
            DeviceKey(title: "OK", sub: "меню", code: 5, label: "Меню або підтвердити")
            DeviceKey(title: "▶", code: 6, label: "Вправо")
            DeviceKey(title: "↩", sub: "назад", code: 11, label: "Назад")
            DeviceKey(title: "●", sub: "запис", code: 10, label: "Запис відео на прилад")
            DeviceKey(title: "⏻", code: 12, tint: Theme.bad, label: "Діалог вимкнення приладу")
        }
    }
}

// MARK: - Керування

struct ControlPage: View {
    @EnvironmentObject var model: DeviceModel

    var body: some View {
        Group {
            SectionTitle("Палітра")
            Segments(titles: ["Білий", "Чорний", "Fusion", "Червоний"], selected: model.values["ir_pellate"] ?? -1) { i in
                model.setParam("ir_pellate", i, save: true)
            }

            SectionTitle("Зображення")
            ParamSlider(title: "Яскравість екрана", name: "oled_brightness")
            ParamSlider(title: "Яскравість зображення", name: "ir_brightness")
            ParamSlider(title: "Контраст", name: "ir_contrast")
            ParamSlider(title: "Чіткість (DDE)", name: "ir_dde")

            SectionTitle("Збільшення")
            Segments(titles: ["1×", "2×", "4×"], selected: model.zoom) { i in model.setZoom(i) }

            SectionTitle("Відео")
            ToggleRow(title: "Прямокутне зображення",
                      note: "Знімає круглу маску — видно весь кадр сенсора (і в окулярі теж).",
                      isOn: Binding(get: { model.rect }, set: { model.setRect($0) }))
            ToggleRow(title: "Картинка в картинці (PIP)",
                      isOn: Binding(get: { model.pip }, set: { model.setPip($0) }))
            HotSpotToggle(hot: model.hot)
            DetectToggle(detector: model.video.detector)
            SpeciesToggle(detector: model.video.detector)
            SightingsSection(journal: model.video.detector.journal)

            SectionTitle("Дії")
            HStack(spacing: 8) {
                ActionButton(title: "Калібрування") { model.nuc() }
                ActionButton(title: "Фото на прилад") { model.photo() }
            }
            Note("Усе застосовується одразу й зберігається в приладі. Решта налаштувань (приціл, пристрілка, режим, мова) — через рідне меню кнопками під відео.")
        }
        .disabled(!model.connected)
    }
}

struct ParamSlider: View {
    @EnvironmentObject var model: DeviceModel
    let title: String
    let name: String

    var body: some View {
        let v = model.values[name]
        VStack(spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(v.map { String($0 + 1) } ?? "–")
                    .font(.body.weight(.bold).monospacedDigit())
                    .foregroundColor(Theme.accent)
            }
            Slider(
                value: Binding(
                    get: { Double(model.values[name] ?? 0) },
                    set: { nv in
                        let i = Int(nv.rounded())
                        if i != model.values[name] { model.setParam(name, i, save: false) }
                    }),
                in: 0...9,
                step: 1,
                onEditingChanged: { editing in
                    if !editing, let cur = model.values[name] { model.setParam(name, cur, save: true) }
                })
            .tint(Theme.accent)
            .accessibilityLabel(Text(title))
        }
    }
}

// MARK: - Параметри

struct ParamsPage: View {
    @EnvironmentObject var model: DeviceModel
    @State private var name = ""
    @State private var applying: String?
    @State private var deleting: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle("Профілі налаштувань")
            HStack(spacing: 8) {
                TextField("Назва профілю", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.done)
                ActionButton(title: "Зберегти") {
                    model.saveProfile(name)
                    name = ""
                }
                .frame(width: 110)
                .disabled(!model.connected)
            }
            if model.profiles.isEmpty {
                Note("Збережених профілів ще немає.")
            }
            ForEach(model.profiles, id: \.self) { p in
                HStack(spacing: 8) {
                    Text(p).lineLimit(1)
                    Spacer()
                    Button("Застосувати") { applying = p }
                        .disabled(!model.connected)
                    Button("Видалити", role: .destructive) { deleting = p }
                }
                .font(.subheadline)
                .padding(10)
                .background(Theme.bg)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }

            SectionTitle("Усі параметри приладу (sys.json)")
            if model.sysItems.isEmpty {
                Note(model.connected ? "Завантаження…" : "Прилад не під'єднано.")
            }
            ForEach(model.sysItems) { item in
                HStack {
                    Text(item.key).font(.footnote).foregroundColor(Theme.dim)
                    Spacer()
                    Text(String(item.value)).font(.footnote.monospacedDigit()).foregroundColor(Theme.accent)
                }
                Divider().background(Theme.line)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { if model.connected { model.refreshSysjson() } }
        .confirmationDialog("Застосувати профіль? Буде замінено всі налаштування приладу, зокрема пристрілку прицілу.",
                            isPresented: Binding(get: { applying != nil }, set: { if !$0 { applying = nil } }),
                            titleVisibility: .visible) {
            Button("Застосувати") {
                if let p = applying { model.applyProfile(p) }
                applying = nil
            }
            Button("Скасувати", role: .cancel) { applying = nil }
        }
        .confirmationDialog("Видалити профіль?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Видалити", role: .destructive) {
                if let p = deleting { model.deleteProfile(p) }
                deleting = nil
            }
            Button("Скасувати", role: .cancel) { deleting = nil }
        }
    }
}

// MARK: - Файли

struct PreviewItem: Identifiable {
    let file: MediaFile
    let url: URL
    var id: String { file.id }
}

struct FilesPage: View {
    @EnvironmentObject var model: DeviceModel
    @State private var loading: String?
    @State private var preview: PreviewItem?
    @State private var deleting: MediaFile?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle("Пам'ять приладу")
            if !model.diskInfo.isEmpty { Note(model.diskInfo) }
            ActionButton(title: "Оновити список") { model.refreshFiles() }
                .disabled(!model.connected)
            if model.files.isEmpty {
                Note(model.connected ? "На приладі немає фото чи відео." : "Прилад не під'єднано.")
            }
            ForEach(model.files) { f in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(f.name).font(.subheadline).lineLimit(1)
                        Text((f.kind == "video" ? "відео · " : "фото · ") + sizeText(f.size))
                            .font(.caption).foregroundColor(Theme.dim)
                    }
                    Spacer()
                    if loading == f.id {
                        ProgressView()
                    } else {
                        Button("Відкрити") { open(f) }
                            .disabled(loading != nil || !model.connected)
                    }
                    Button(role: .destructive) {
                        deleting = f
                    } label: {
                        Image(systemName: "trash")
                    }
                    .accessibilityLabel(Text("Видалити з приладу"))
                    .disabled(!model.connected)
                }
                .padding(10)
                .background(Theme.bg)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { if model.connected { model.refreshFiles() } }
        .sheet(item: $preview) { item in
            FilePreview(item: item)
        }
        .confirmationDialog("Видалити файл із приладу? Відновити не вдасться.",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Видалити", role: .destructive) {
                if let f = deleting { model.delete(f) }
                deleting = nil
            }
            Button("Скасувати", role: .cancel) { deleting = nil }
        }
    }

    private func sizeText(_ n: Int) -> String {
        if n > 1_048_576 { return String(format: "%.1f МБ", Double(n) / 1_048_576) }
        return "\(max(1, n / 1024)) КБ"
    }

    private func open(_ f: MediaFile) {
        loading = f.id
        Task {
            do {
                let url = try await model.download(f)
                preview = PreviewItem(file: f, url: url)
            } catch {
                model.showToast(error.localizedDescription, error: true)
            }
            loading = nil
        }
    }
}

struct FilePreview: View {
    let item: PreviewItem
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?

    var body: some View {
        NavigationStack {
            Group {
                if item.file.kind == "video" {
                    VideoPlayer(player: player)
                        .onAppear { if player == nil { player = AVPlayer(url: item.url) } }
                } else if let img = UIImage(contentsOfFile: item.url.path) {
                    Image(uiImage: img).resizable().scaledToFit()
                } else {
                    Text("Не вдалося відкрити файл")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black)
            .navigationTitle(item.file.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрити") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: item.url) {
                        Label("Зберегти або надіслати", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - Сервіс

struct ServicePage: View {
    @EnvironmentObject var model: DeviceModel
    @State private var confirmWifi = false
    @State private var confirmReboot = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle("Автоматика")
            ToggleRow(title: "Вмикати відеопотік при під'єднанні", isOn: $model.autoVideo)
            ToggleRow(title: "Синхронізувати годинник",
                      note: "Годинник приладу скидається після вимкнення.", isOn: $model.autoClock)
            ToggleRow(title: "Автозбереження",
                      note: "Зміни, зроблені кнопками приладу, одразу записуються.", isOn: $model.autosave)
            ToggleRow(title: "Відновлювати стан самим приладом",
                      note: "Після ввімкнення прилад сам поверне WiFi, zoom, PIP і маску. Потрібно, щоб телефон міг під'єднатися без натискань на приладі.",
                      isOn: Binding(get: { model.bootRestore }, set: { model.setBootRestore($0) }))
                .disabled(!model.connected)

            SectionTitle("WiFi приладу")
            ToggleRow(title: "WiFi та відеопотік",
                      note: "Вимкнення розірве зв'язок із телефоном: увімкнути WiFi знову можна буде лише з меню приладу.",
                      isOn: Binding(get: { model.streamOn }, set: { on in
                          if on { model.setWifi(true) } else { confirmWifi = true }
                      }))
                .disabled(!model.connected)

            SectionTitle("Прилад")
            HStack(spacing: 8) {
                ActionButton(title: "Годинник із телефона") { model.syncClock() }
                ActionButton(title: "Перезавантажити", danger: true) { confirmReboot = true }
            }
            .disabled(!model.connected)

            SectionTitle("Додаткові коди кнопок")
            HStack(spacing: 6) {
                DeviceKey(title: "K1", code: 1, label: "Кнопка 1")
                DeviceKey(title: "K2", code: 2, label: "Кнопка 2")
                DeviceKey(title: "K3", code: 3, label: "Кнопка 3")
                DeviceKey(title: "K7", code: 7, label: "Кнопка 7")
                DeviceKey(title: "K8", code: 8, label: "Кнопка 8")
                DeviceKey(title: "K9", code: 9, label: "Кнопка 9")
            }
            Note("K7/K8 у режимі Clip-On відкривають налаштування положення зображення. Решта — службові.")

            SectionTitle("Журнал")
            ForEach(Array(model.log.enumerated()), id: \.offset) { _, line in
                Text(line).font(.caption).foregroundColor(Theme.dim)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .confirmationDialog("Вимкнути WiFi приладу? Зв'язок із телефоном розірветься.",
                            isPresented: $confirmWifi, titleVisibility: .visible) {
            Button("Вимкнути WiFi", role: .destructive) { model.setWifi(false) }
            Button("Скасувати", role: .cancel) {}
        }
        .confirmationDialog("Перезавантажити прилад?", isPresented: $confirmReboot, titleVisibility: .visible) {
            Button("Перезавантажити", role: .destructive) { model.reboot() }
            Button("Скасувати", role: .cancel) {}
        }
    }
}
