import SwiftUI

// MARK: - Фирменные цвета (как у иконки IXAK на Mac)

enum Theme {
    static let cream = Color(light: (252, 246, 239), dark: (28, 26, 27))
    static let card = Color(light: (255, 255, 255), dark: (44, 41, 43))
    static let ink = Color(light: (44, 39, 43), dark: (240, 235, 228))
    static let accent = Color(red: 254 / 255, green: 200 / 255, blue: 3 / 255)
}

extension Color {
    init(light: (Int, Int, Int), dark: (Int, Int, Int)) {
        self.init(UIColor { t in
            let c = t.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(c.0) / 255, green: CGFloat(c.1) / 255, blue: CGFloat(c.2) / 255, alpha: 1)
        })
    }
}

// MARK: - Реестр инструментов
// Новая функция = новый экран + одна запись в Tool.all. Главный экран подхватит её сам.

struct Tool: Identifiable {
    let id: String
    let title: String
    let icon: String
    /// Строка под названием: что инструмент нашёл или что он делает.
    let summary: @MainActor (Library) -> String
    let screen: @MainActor () -> AnyView
}

extension Tool {
    @MainActor static let all: [Tool] = [
        Tool(
            id: "media",
            title: "Фото и видео",
            icon: "photo.on.rectangle.angled",
            summary: { lib in
                switch lib.state {
                case .done:
                    let t = lib.result.totalSaving()
                    // «до» здесь всегда: кандидаты, а не решение. Частично известное «на iPhone» тоже верхняя граница.
                    return lib.result.localKnown || (lib.result.localPartlyKnown && t.local < t.total)
                        ? "Кандидаты на удаление: до \(formatBytes(t.local)) на iPhone"
                        : "Кандидаты на удаление: до \(formatBytes(t.total))"
                case .scanning(let p): return "Сканирование \(Int(p * 100))%"
                default: return "Дубликаты, серии, скриншоты, документы, записи экрана, большие видео"
                }
            },
            screen: { AnyView(MediaCleanerView()) }
        ),
        Tool(
            id: "months",
            title: "Разбор по месяцам",
            icon: "rectangle.stack",
            summary: { _ in "Снимки месяца по одному: влево удалить, вправо оставить" },
            screen: { AnyView(MonthListView()) }
        ),
    ]
}

enum Route: Hashable {
    case tool(String)
    case about
}

// MARK: - Главный экран

struct HomeView: View {
    @Environment(Library.self) private var lib

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header
                    if let end = Signing.expiration, let days = Signing.daysLeft, days <= 2 {
                        Label(end.timeIntervalSinceNow < 86_400
                              ? "Подпись истекает меньше чем через сутки. Переустановите iXAK с Mac."
                              : "Подпись истекает через \(days) дн. Переустановите iXAK с Mac.",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.accent.opacity(0.35), in: RoundedRectangle(cornerRadius: 16))
                            .foregroundStyle(Theme.ink)
                    }
                    StorageCard()
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Инструменты").font(.title3.bold()).foregroundStyle(Theme.ink)
                        ForEach(Tool.all) { tool in
                            NavigationLink(value: Route.tool(tool.id)) { ToolCard(tool: tool) }
                                .buttonStyle(.plain)
                        }
                    }
                    NavigationLink(value: Route.about) {
                        HStack {
                            Image(systemName: "info.circle")
                            Text("О приложении")
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.secondary)
                        }
                        .padding()
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.ink)
                }
                .padding(20)
            }
            .background(Theme.cream.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .tool(let id): Tool.all.first { $0.id == id }?.screen()
                case .about: AboutView()
                }
            }
        }
        .tint(Theme.ink)
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image("Logo").resizable().frame(width: 60, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
            VStack(alignment: .leading, spacing: 2) {
                Text("iXAK").font(.largeTitle.bold()).foregroundStyle(Theme.ink)
                Text("Порядок в памяти iPhone").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.top, 8)
    }
}

struct StorageCard: View {
    @State private var info = Library.storage()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        content
            .onAppear { info = Library.storage() }   // и при возврате с других экранов
            .onChange(of: phase) { _, p in if p == .active { info = Library.storage() } }
    }

    @ViewBuilder private var content: some View {
        if let s = info {
            let used = Double(s.total - s.free) / Double(max(s.total, 1))
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(formatBytes(s.free)).font(.system(size: 34, weight: .bold)).foregroundStyle(Theme.ink)
                    Text("свободно").foregroundStyle(.secondary)
                }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.ink.opacity(0.1))
                        Capsule().fill(used > 0.9 ? Color.red : Theme.ink).frame(width: g.size.width * used)
                    }
                }
                .frame(height: 10)
                Text("Занято \(formatBytes(s.total - s.free)) из \(formatBytes(s.total))")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding(18)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 20))
        }
    }
}

struct ToolCard: View {
    let tool: Tool
    @Environment(Library.self) private var lib

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: tool.icon)
                .font(.title2)
                .foregroundStyle(Color(red: 44 / 255, green: 39 / 255, blue: 43 / 255))
                .frame(width: 52, height: 52)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 4) {
                Text(tool.title).font(.headline).foregroundStyle(Theme.ink)
                Text(tool.summary(lib)).font(.footnote).foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.secondary)
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20))
    }
}

// MARK: - О приложении

struct AboutView: View {
    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image("Logo").resizable().frame(width: 96, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 22))
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
                    .padding(.top, 20)
                VStack(spacing: 4) {
                    Text("iXAK").font(.title.bold())
                    Text("Версия \(version)").font(.footnote).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Разработчик").font(.headline)
                    Text("Ihor Syvash, IXAK").font(.subheadline).foregroundStyle(.secondary)
                    Link(destination: URL(string: "https://cv-syvash.vercel.app")!) {
                        Label("Портфолио: cv-syvash.vercel.app", systemImage: "arrow.up.right.square")
                            .font(.subheadline.weight(.semibold))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
                if let end = Signing.expiration {
                    info("Подпись", "Действует до \(end.formatted(date: .long, time: .shortened)), осталось дней: \(Signing.daysLeft ?? 0). Потом приложение перестанет открываться, его нужно переустановить с Mac.")
                }
                info("Приватность", "Фото и видео обрабатываются только на этом iPhone. Приложение ничего не отправляет в интернет и не собирает статистику.")
                info("Удаление", "Удалённое 30 дней лежит в альбоме «Недавно удалённые», оттуда его можно вернуть. При включённых Фото iCloud удаление действует на всех устройствах.")
                info("Совет: личная и общая медиатека", "iXAK не переносит файлы между медиатеками, это надёжнее сделать в самих «Фото». Выделите фото или видео, нажмите «…» и выберите «Переместить в общую медиатеку» (или «в личную»). Удалённое из общей медиатеки видно в «Недавно удалённых», если в «Фото» выбран вид «Обе медиатеки».")
                Text("© 2026 IXAK").font(.footnote).foregroundStyle(.secondary).padding(.top, 8)
            }
            .foregroundStyle(Theme.ink)
            .padding(20)
        }
        .background(Theme.cream.ignoresSafeArea())
        .navigationTitle("О приложении")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func info(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Text(text).font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
    }
}

// MARK: - Срок подписи

/// Читает дату окончания из профиля, вшитого Xcode в приложение.
/// С бесплатным Apple ID это 7 дней после установки.
enum Signing {
    static let expiration: Date? = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let raw = String(data: data, encoding: .isoLatin1),
              let start = raw.range(of: "<?xml"), let end = raw.range(of: "</plist>"),
              let plist = String(raw[start.lowerBound..<end.upperBound]).data(using: .isoLatin1),
              let dict = try? PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any]
        else { return nil }
        return dict["ExpirationDate"] as? Date
    }()

    static var daysLeft: Int? {
        // Вверх: 2,9 дня это «через 3 дн.», а не 2.
        expiration.map { max(0, Int(($0.timeIntervalSinceNow / 86_400).rounded(.up))) }
    }
}
