import SwiftUI

/// A batch of items waiting for the user to confirm.
struct ReviewBatch: Identifiable {
    let id = UUID()
    let items: [CleanupItem]
}

/// Shows exactly what will move to the Trash and only acts after confirmation.
struct ReviewSheet: View {
    let batch: ReviewBatch
    /// Called with the canonical paths that were moved, so lists can update.
    let onFinished: (Set<String>) -> Void

    @EnvironmentObject private var log: LogStore
    @Environment(\.dismiss) private var dismiss
    @State private var isWorking = false
    @State private var results: [TrashLogEntry]?
    /// url.path -> canonical path, captured before moving (a trashed path no longer resolves).
    @State private var canonicalPaths: [String: String] = [:]

    private var allowed: [CleanupItem] { batch.items.filter { !$0.isProtected } }
    private var skipped: [CleanupItem] { batch.items.filter { $0.isProtected } }
    private var total: Int64 { allowed.reduce(0) { $0 + $1.size } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let results {
                resultView(results)
            } else {
                Text("Move \(allowed.count) item\(allowed.count == 1 ? "" : "s") to the Trash?")
                    .font(.title2.bold())
                Text("This frees about **\(total.formattedBytes)** once you empty the Trash. Until then you can put anything back from the Trash in Finder.")
                    .foregroundStyle(.secondary)

                List {
                    ForEach(allowed) { item in
                        row(item, note: nil)
                    }
                    if !skipped.isEmpty {
                        Section("Skipped for safety") {
                            ForEach(skipped) { item in
                                row(item, note: item.protectionReason)
                            }
                        }
                    }
                }
                .frame(minHeight: 260)

                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    Button(role: .destructive) {
                        moveToTrash()
                    } label: {
                        if isWorking {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Move to Trash")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(allowed.isEmpty || isWorking)
                }
            }
        }
        .padding(20)
        .frame(width: 620, height: 480)
    }

    private func row(_ item: CleanupItem, note: String?) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(item.title).lineLimit(1)
                Text(note ?? item.url.displayPath)
                    .font(.caption)
                    .foregroundStyle(note == nil ? Color.secondary : Color.orange)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Text(item.size.formattedBytes).monospacedDigit().foregroundStyle(.secondary)
        }
        .opacity(note == nil ? 1 : 0.6)
    }

    @ViewBuilder
    private func resultView(_ results: [TrashLogEntry]) -> some View {
        let moved = results.filter(\.succeeded)
        let failed = results.filter { !$0.succeeded }
        let freed = moved.reduce(Int64(0)) { $0 + $1.size }

        Label("Moved \(moved.count) item\(moved.count == 1 ? "" : "s") (\(freed.formattedBytes)) to the Trash",
              systemImage: "checkmark.circle.fill")
            .font(.title2.bold())
            .foregroundStyle(.green)
        Text("Empty the Trash in Finder to actually free the space.")
            .foregroundStyle(.secondary)

        if !failed.isEmpty {
            Text("\(failed.count) item\(failed.count == 1 ? "" : "s") couldn't be moved:")
                .font(.headline)
            List(failed) { entry in
                VStack(alignment: .leading) {
                    Text(entry.originalPath).lineLimit(1).truncationMode(.middle)
                    Text(entry.error ?? "").font(.caption).foregroundStyle(.red)
                }
            }
        } else {
            Spacer()
        }

        HStack {
            Button("Open Trash") { openTrash() }
            Spacer()
            Button("Done") {
                let movedPaths = Set(moved.map(\.originalPath))
                onFinished(Set(canonicalPaths.filter { movedPaths.contains($0.key) }.map(\.value)))
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
        }
    }

    private func moveToTrash() {
        isWorking = true
        let work = allowed.map { (url: $0.url, size: $0.size) }
        canonicalPaths = Dictionary(allowed.map { ($0.url.path, $0.url.canonicalPath) }, uniquingKeysWith: { a, _ in a })
        Task {
            let entries = await Task.detached(priority: .userInitiated) {
                Trasher.moveToTrash(work)
            }.value
            log.append(entries)
            results = entries
            isWorking = false
        }
    }
}
