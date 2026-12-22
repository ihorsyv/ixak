import SwiftUI

struct MaintenanceView: View {
    @State private var running: String?
    @State private var outcomes: [String: Outcome] = [:]

    enum Outcome {
        case success(at: Date, output: String)
        /// Exit 0, but not the output the command gives on success.
        case unclear(output: String)
        case cancelled
        case failure(output: String)
    }

    var body: some View {
        Form {
            Section {
                BilingualLabel(
                    en: "Run a command only when you have the problem it describes. None of them speed up a Mac that works normally.",
                    ru: "Запускайте команду, только если у вас именно та проблема, что описана. Исправно работающий Mac они не ускоряют."
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            ForEach(MaintenanceActions.all) { action in
                Section {
                    row(action)
                    if let outcome = outcomes[action.id] {
                        outcomeView(outcome, action: action)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    private func row(_ action: MaintenanceAction) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                BilingualLabel(action.title).font(.headline)
                BilingualLabel(action.whenToUse)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if action.needsAdmin {
                    HStack(spacing: 4) {
                        Image(systemName: "lock")
                        BilingualLabel(en: "Asks for the administrator password", ru: "Попросит пароль администратора")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if running == action.id {
                ProgressView().controlSize(.small)
            } else {
                Button {
                    run(action)
                } label: {
                    BilingualLabel(en: "Run", ru: "Запустить")
                }
                .disabled(running != nil)
            }
        }
    }

    @ViewBuilder
    private func outcomeView(_ outcome: Outcome, action: MaintenanceAction) -> some View {
        switch outcome {
        case .success(let date, let output):
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    BilingualLabel(
                        en: "Done at \(time(date)). \(action.afterRun.en)",
                        ru: "Готово в \(time(date)). \(action.afterRun.ru)"
                    )
                }
                details(output)
            }
        case .unclear(let output):
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "questionmark.circle.fill").foregroundStyle(.orange)
                    BilingualLabel(
                        en: "Finished, but the answer is not the usual one for success. Check what the command said:",
                        ru: "Выполнено, но ответ не такой, как обычно при успехе. Посмотрите, что ответила команда:"
                    )
                }
                Text(output.isEmpty ? "-" : output)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .cancelled:
            HStack(spacing: 6) {
                Image(systemName: "xmark.circle").foregroundStyle(.secondary)
                BilingualLabel(en: "Not run: the password prompt was closed.", ru: "Не запущено: окно пароля закрыто.")
            }
        case .failure(let output):
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    BilingualLabel(en: "The command ended with an error; some of its steps may already have run.", ru: "Команда завершилась с ошибкой, часть её шагов могла уже выполниться.")
                }
                details(output)
            }
        }
    }

    /// The command's own output: technical, English only, so it stays out of
    /// sight unless asked for.
    @ViewBuilder
    private func details(_ output: String) -> some View {
        if !output.isEmpty {
            DisclosureGroup {
                Text(output)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                BilingualLabel(en: "Command output", ru: "Вывод команды")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    private func run(_ action: MaintenanceAction) {
        running = action.id
        outcomes[action.id] = nil
        Task {
            let outcome: Outcome
            do {
                let output = try await Task.detached { try action.run() }.value
                outcome = action.succeeded(output)
                    ? .success(at: Date(), output: output)
                    : .unclear(output: output)
            } catch MaintenanceError.cancelled {
                outcome = .cancelled
            } catch MaintenanceError.failed(let output) {
                outcome = .failure(output: output)
            } catch {
                outcome = .failure(output: error.localizedDescription)
            }
            await MainActor.run {
                outcomes[action.id] = outcome
                running = nil
            }
        }
    }
}

#Preview {
    MaintenanceView()
}
