import SwiftUI

/// A batch of items waiting for the user to confirm.
struct ReviewBatch: Identifiable {
    let id = UUID()
    let items: [CleanupItem]
    var note: String?
}

/// Shows exactly what will move to the Trash and only acts after confirmation.
struct ReviewSheet: View {
    let batch: ReviewBatch
    /// Called with the canonical paths that were moved, so lists can update.
    let onFinished: (Set<String>) -> Void

    @EnvironmentObject private var log: LogStore
    @Environment(\.dismiss) private var dismiss
    @State private var isWorking = false
    @State private var includesAppData = true
    @State private var results: [TrashLogEntry]?
    /// url.path -> canonical path, captured before moving (a trashed path no longer resolves).
    @State private var canonicalPaths: [String: String] = [:]

    private var allowed: [CleanupItem] {
        batch.items.filter { !$0.isProtected && (includesAppData || !isAppData($0)) }
    }
    private var appData: [CleanupItem] { batch.items.filter { !$0.isProtected && isAppData($0) } }

    private func isAppData(_ item: CleanupItem) -> Bool {
        if case .appData = item.purpose { return true }
        return false
    }
    private var skipped: [CleanupItem] { batch.items.filter { $0.isProtected } }
    private var total: Int64 { allowed.reduce(0) { $0 + $1.size } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let results {
                resultView(results)
            } else {
                Text("Move \(allowed.count) item\(allowed.count == 1 ? "" : "s") to the Trash?")
                    .font(Theme.display(21))
                Text("This frees about **\(total.formattedBytes)** once you empty the Trash. Until then you can put anything back from the Trash in Finder.")
                    .foregroundStyle(Theme.soft)

                if !appData.isEmpty {
                    Toggle(isOn: $includesAppData) {
                        Text("Also remove the data these apps keep, \(appData.reduce(Int64(0)) { $0 + $1.size }.formattedBytes). It can include sign-ins, history and saved work.")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .disabled(isWorking)
                }
                if let note = batch.note {
                    Text(note).font(.caption).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }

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
                .scrollContentBackground(.hidden)
                .background(RoundedRectangle(cornerRadius: 12).fill(Theme.raised))
                .frame(minHeight: 200)

                HStack {
                    if isWorking {
                        Text("Moving. If macOS asks a question, answer it to carry on.")
                            .font(.caption)
                            .foregroundStyle(Theme.soft)
                    }
                    Spacer()
                    Button("Cancel", role: .cancel) { dismiss() }
                        .buttonStyle(PillButtonStyle())
                        .keyboardShortcut(.cancelAction)
                        .disabled(isWorking)
                    Button(role: .destructive) {
                        moveToTrash()
                    } label: {
                        if isWorking {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Sweep to Trash")
                        }
                    }
                    .buttonStyle(PillButtonStyle(filled: true))
                    .disabled(allowed.isEmpty || isWorking)
                }
            }
        }
        .padding(20)
        .frame(width: 620, height: 480)
        .background(Theme.ground)
        .foregroundStyle(Theme.cream)
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(isWorking)
    }

    private func row(_ item: CleanupItem, note: String?) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(item.title).lineLimit(1)
                Text(note ?? item.url.displayPath)
                    .font(.caption)
                    .foregroundStyle(note == nil ? Theme.muted : Theme.yellow)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Text(item.size.formattedBytes).monospacedDigit().foregroundStyle(Theme.soft)
        }
        .opacity(note == nil ? 1 : 0.6)
    }

    @ViewBuilder
    private func resultView(_ results: [TrashLogEntry]) -> some View {
        let moved = results.filter(\.succeeded)
        let failed = results.filter { !$0.succeeded }
        let freed = moved.reduce(Int64(0)) { $0 + $1.size }

        if moved.isEmpty {
            Label("Nothing was moved", systemImage: "exclamationmark.circle.fill")
                .font(Theme.display(21))
                .foregroundStyle(Theme.yellow)
        } else {
            Label("Moved \(moved.count) item\(moved.count == 1 ? "" : "s") (\(freed.formattedBytes)) to the Trash",
                  systemImage: "checkmark.circle.fill")
                .font(Theme.display(21))
                .foregroundStyle(Theme.mint)
            Text("Empty the Trash in Finder to actually free the space.")
                .foregroundStyle(Theme.soft)
        }

        if !failed.isEmpty {
            Text("\(failed.count) item\(failed.count == 1 ? "" : "s") couldn't be moved:")
                .font(.headline)
            List(failed) { entry in
                VStack(alignment: .leading) {
                    Text(entry.originalPath).lineLimit(1).truncationMode(.middle)
                    Text(entry.error ?? "").font(.caption).foregroundStyle(Theme.yellow)
                }
            }
            .scrollContentBackground(.hidden)
        } else {
            Spacer()
        }

        HStack {
            Button("Open Trash") { openTrash() }
                .buttonStyle(PillButtonStyle())
            Spacer()
            Button("Done") {
                let movedPaths = Set(moved.map(\.originalPath))
                onFinished(Set(canonicalPaths.filter { movedPaths.contains($0.key) }.map(\.value)))
                dismiss()
            }
            .buttonStyle(PillButtonStyle(filled: true))
            .keyboardShortcut(.defaultAction)
        }
    }

    private func moveToTrash() {
        isWorking = true
        let work = allowed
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
