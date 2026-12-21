import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var log: LogStore

    private var freedTotal: Int64 {
        log.entries.filter(\.succeeded).reduce(0) { $0 + $1.size }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("History").font(.title2.bold())
                    Text("Everything Mac Cleaner has moved to the Trash · \(freedTotal.formattedBytes) in total")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Open Trash") { openTrash() }
                Button("Show Log File") { revealInFinder(LogStore.fileURL) }
            }
            .padding(12)
            Divider()

            if log.entries.isEmpty {
                ContentUnavailableView("Nothing moved yet", systemImage: "clock.arrow.circlepath")
            } else {
                Table(log.entries) {
                    TableColumn("When") { entry in
                        Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                    }
                    .width(150)
                    TableColumn("Item") { entry in
                        Text(URL(fileURLWithPath: entry.originalPath).displayPath)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    TableColumn("Size") { entry in
                        Text(entry.size.formattedBytes).monospacedDigit()
                    }
                    .width(90)
                    TableColumn("Result") { entry in
                        if let error = entry.error {
                            Text(error).foregroundStyle(.red).lineLimit(1).help(error)
                        } else {
                            Text("In Trash").foregroundStyle(.green)
                        }
                    }
                    .width(min: 90, ideal: 160)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
