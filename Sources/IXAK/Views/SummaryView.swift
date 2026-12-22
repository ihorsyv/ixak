import SwiftUI

struct SummaryView: View {
    @AppStorage("ixak.language") private var language: AppLanguage = .ru
    /// Opens the section that lets the user act on a row.
    let open: (AppSection) -> Void

    @State private var items: [SummaryItem] = []
    @State private var isLoading = false
    @State private var checkedAt: Date?
    /// Only the newest check's result is applied.
    @State private var generation = 0

    private var attentionCount: Int { items.filter { $0.status == .attention }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding([.horizontal, .top])
                .padding(.bottom, 8)
            if items.isEmpty && isLoading {
                Spacer()
                HStack { Spacer(); ProgressView(); Spacer() }
                Spacer()
            } else {
                List {
                    ForEach(items) { item in
                        row(item)
                    }
                }
            }
            HStack {
                Button {
                    check()
                } label: {
                    BilingualLabel(en: "Check again", ru: "Проверить заново")
                }
                .disabled(isLoading)
                if isLoading && !items.isEmpty { ProgressView().controlSize(.small) }
                Spacer()
                if let checkedAt {
                    BilingualLabel(
                        en: "Checked at \(checkedAt.formatted(date: .omitted, time: .shortened))",
                        ru: "Проверено в \(checkedAt.formatted(date: .omitted, time: .shortened))"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .padding()
        }
        // On every return, so a fixed problem disappears; at most every 10 s
        // because the iPhone-backup check walks every backup file.
        .onSectionVisible { checkIfStale() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            if items.isEmpty && isLoading {
                BilingualLabel(en: "Checking...", ru: "Проверяю...").font(.title2.bold())
            } else if attentionCount > 0 {
                BilingualLabel(
                    en: "Needs attention: \(attentionCount)",
                    ru: "Требует внимания: \(attentionCount)"
                )
                .font(.title2.bold())
                .foregroundStyle(.orange)
            } else {
                BilingualLabel(en: "No obvious problems found", ru: "Явных проблем не найдено")
                    .font(.title2.bold())
            }
            BilingualLabel(
                en: "Only what can be read without an administrator password: disk, battery, system protection, iPhone backups, Time Machine. This is not a full diagnosis.",
                ru: "Только то, что читается без пароля администратора: диск, батарея, защита системы, копии iPhone, Time Machine. Это не полная диагностика."
            )
            .font(.callout)
            .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func row(_ item: SummaryItem) -> some View {
        let content = HStack(alignment: .top, spacing: 12) {
            icon(item.status)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                BilingualLabel(item.title).font(.headline)
                BilingualLabel(item.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if item.section != nil {
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())

        if let section = item.section {
            Button { open(section) } label: { content }
                .buttonStyle(.plain)
        } else {
            content
        }
    }

    @ViewBuilder
    private func icon(_ status: SummaryStatus) -> some View {
        switch status {
        case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .attention: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .info: Image(systemName: "info.circle").foregroundStyle(.secondary)
        }
    }

    private func checkIfStale() {
        if isLoading { return }
        if let checkedAt, Date().timeIntervalSince(checkedAt) < 10 { return }
        check()
    }

    private func check() {
        generation += 1
        let mine = generation
        isLoading = true
        Task {
            let result = await Task.detached { SummaryProbe.collect() }.value
            await MainActor.run {
                guard mine == generation else { return }
                items = result
                checkedAt = Date()
                isLoading = false
            }
        }
    }
}

#Preview {
    SummaryView(open: { _ in })
}
