import SwiftUI

struct CleanupView: View {
    @EnvironmentObject private var cleanup: CleanupModel
    @EnvironmentObject private var scan: ScanModel
    @EnvironmentObject private var log: LogStore
    @State private var review: ReviewBatch?
    @State private var expanded: Set<CleanupCategoryID> = []

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if cleanup.isLoading && cleanup.items.isEmpty {
                ProgressView("Measuring caches, logs and downloads…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(CleanupCategoryID.allCases) { category in
                        categorySection(category)
                    }
                    trashSection
                }
                .listStyle(.inset)
            }
            Divider()
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task {
            // Give saved results a moment to load before measuring from scratch.
            try? await Task.sleep(nanoseconds: 300_000_000)
            if cleanup.items.isEmpty && cleanup.measuredAt == nil { cleanup.refresh() }
        }
        .sheet(item: $review) { batch in
            ReviewSheet(batch: batch) { moved in
                cleanup.removeItems(atPaths: moved)
                scan.removeItems(atPaths: moved)
            }
            .environmentObject(log)
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Cleanup").font(.title2.bold())
                Text("Things that are usually safe to remove. Everything goes to the Trash first.")
                    .foregroundStyle(.secondary)
                if let measuredAt = cleanup.measuredAt {
                    Text("Sizes measured \(measuredAt.formatted(date: .abbreviated, time: .shortened)). Press Rescan to measure again.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer()
            Stepper(value: $cleanup.options.oldDownloadDays, in: 1...365, step: 7) {
                Text("Old downloads: \(cleanup.options.oldDownloadDays)+ days")
            }
            .fixedSize()
            Button {
                cleanup.refresh()
            } label: {
                if cleanup.isLoading {
                    ProgressView().controlSize(.small)
                } else {
                    Label("Rescan", systemImage: "arrow.clockwise")
                }
            }
            .disabled(cleanup.isLoading)
        }
        .padding(12)
    }

    @ViewBuilder
    private func categorySection(_ category: CleanupCategoryID) -> some View {
        let items = cleanup.items[category] ?? []
        Section {
            DisclosureGroup(isExpanded: expandedBinding(category)) {
                if items.isEmpty {
                    Text("Nothing found").foregroundStyle(.secondary)
                }
                ForEach(items) { item in
                    itemRow(item)
                }
            } label: {
                HStack(spacing: 10) {
                    Toggle("", isOn: categoryBinding(category, items: items))
                        .labelsHidden()
                        .disabled(items.allSatisfy(\.isProtected))
                    Image(systemName: category.icon)
                        .frame(width: 20)
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(category.title).font(.headline)
                        Text(category.explanation)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Text(cleanup.total(of: category).formattedBytes)
                        .font(.headline.monospacedDigit())
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func itemRow(_ item: CleanupItem) -> some View {
        HStack(spacing: 10) {
            Toggle("", isOn: itemBinding(item))
                .labelsHidden()
                .disabled(item.isProtected)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).lineLimit(1).truncationMode(.middle)
                Text(item.protectionReason ?? item.detail)
                    .font(.caption)
                    .foregroundStyle(item.isProtected ? Color.orange : Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Button {
                revealInFinder(item.url)
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(.borderless)
            .help("Reveal in Finder")
            Text(item.size.formattedBytes)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 80, alignment: .trailing)
        }
    }

    private var trashSection: some View {
        Section {
            HStack(spacing: 10) {
                Image(systemName: "trash").frame(width: 20).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Trash").font(.headline)
                    Text("Space is only freed when you empty the Trash. Mac Cleaner never empties it for you.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Open Trash") { openTrash() }
                Text(FullDiskAccess.isGranted ? cleanup.trashSize.formattedBytes : "Unreachable")
                    .foregroundStyle(FullDiskAccess.isGranted ? Color.primary : Color.secondary)
                    .font(.headline.monospacedDigit())
                    .frame(minWidth: 80, alignment: .trailing)
                    .help(FullDiskAccess.isGranted ? "" : "Unreachable due to disk access restrictions")
            }
            .padding(.vertical, 4)
        }
    }

    private var footer: some View {
        HStack {
            Text(cleanup.selected.isEmpty
                 ? "Tick items to clean up."
                 : "\(cleanup.selected.count) selected · \(cleanup.selectedTotal.formattedBytes) to reclaim")
                .font(.headline)
            Spacer()
            Button("Clear Selection") { cleanup.selected = [] }
                .disabled(cleanup.selected.isEmpty)
            Button("Review & Move to Trash…") {
                review = ReviewBatch(items: cleanup.selectedItems)
            }
            .buttonStyle(.borderedProminent)
            .disabled(cleanup.selected.isEmpty)
        }
        .padding(12)
    }

    // MARK: Bindings

    private func expandedBinding(_ category: CleanupCategoryID) -> Binding<Bool> {
        Binding(
            get: { expanded.contains(category) },
            set: { if $0 { expanded.insert(category) } else { expanded.remove(category) } }
        )
    }

    private func itemBinding(_ item: CleanupItem) -> Binding<Bool> {
        Binding(
            get: { cleanup.selected.contains(item.id) },
            set: { on in
                if on { cleanup.selected.insert(item.id) } else { cleanup.selected.remove(item.id) }
            }
        )
    }

    private func categoryBinding(_ category: CleanupCategoryID, items: [CleanupItem]) -> Binding<Bool> {
        let selectable = items.filter { !$0.isProtected }.map(\.id)
        return Binding(
            get: { !selectable.isEmpty && selectable.allSatisfy { cleanup.selected.contains($0) } },
            set: { on in
                if on { cleanup.selected.formUnion(selectable) } else { cleanup.selected.subtract(selectable) }
            }
        )
    }
}
