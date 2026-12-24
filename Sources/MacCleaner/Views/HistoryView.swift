import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var log: LogStore

    private var movedTotal: Int64 {
        log.entries.filter(\.succeeded).reduce(0) { $0 + $1.size }
    }

    var body: some View {
        SweepScreen {
            Headline(bytes: movedTotal, caption: "moved to the Trash by Whiskling so far.")
            Button("Open Trash") { openTrash() }
                .buttonStyle(PillButtonStyle())
                .padding(.top, 18)
            Button("Show log file") { revealInFinder(LogStore.fileURL) }
                .buttonStyle(.plain)
                .font(.system(size: 13, weight: .semibold))
                .padding(.top, 14)
        } content: {
            if log.entries.isEmpty {
                EmptyNote(title: "Nothing moved yet", message: "Everything you sweep to the Trash is listed here.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(log.entries) { row($0) }
                    }
                    .padding(.top, 44)
                    .padding(.trailing, 24)
                    .padding(.bottom, 24)
                }
            }
        }
    }

    private func row(_ entry: TrashLogEntry) -> some View {
        HStack(spacing: 14) {
            Capsule()
                .fill(entry.succeeded ? Theme.mint : Theme.coral)
                .frame(width: 8, height: 34)
            VStack(alignment: .leading, spacing: 4) {
                Text(URL(fileURLWithPath: entry.originalPath).displayPath)
                    .font(.system(size: 15, weight: .bold))
                Text(entry.error.map { "Not moved: \($0)" } ?? "Moved to the Trash")
                    .font(.system(size: 12))
                    .foregroundStyle(entry.succeeded ? Theme.muted : Theme.yellow)
                    .help(entry.error ?? "")
            }
            .lineLimit(1)
            .truncationMode(.middle)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(entry.size.formattedBytes)
                    .font(.system(size: 15, weight: .bold))
                    .monospacedDigit()
                Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
            }
            .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.raised))
    }
}
