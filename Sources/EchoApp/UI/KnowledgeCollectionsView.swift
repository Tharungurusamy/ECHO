import AppKit
import EchoBridge
import SwiftUI

/// Lazily presented SwiftUI panel for managing ECHO's local RAG document collections (`PHASE-I I4`).
public struct KnowledgeCollectionsView: View {
    @Bindable private var viewModel: KnowledgeCollectionsViewModel

    public init(viewModel: KnowledgeCollectionsViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerBar
            controlsBar
            searchBar
            if let status = viewModel.statusBanner {
                bannerStrip(text: status, systemImage: "checkmark.circle.fill", tint: .green)
            }
            if let error = viewModel.errorBanner {
                bannerStrip(text: error, systemImage: "exclamationmark.triangle.fill", tint: .orange)
            }
            Divider()
            contentSplit
        }
        .padding(16)
        .frame(minWidth: 700, minHeight: 480)
        .task {
            await viewModel.refresh()
        }
    }

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Knowledge Collections (Local RAG)")
                    .font(.headline)
                if let stats = viewModel.stats {
                    Text(
                        "\(stats.sourceCount) files · \(stats.chunkCount) chunks · " +
                        "FTS5 \(stats.ftsCount) · Vectors \(stats.vectorCount)"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                } else {
                    Text("Local SQLite FTS5 + PyTorch Apple Silicon Vector Index")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let stats = viewModel.stats {
                Text(stats.inSync ? "In Sync" : "Needs Re-index")
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        (stats.inSync ? Color.green : Color.orange).opacity(0.15),
                        in: Capsule()
                    )
                    .foregroundStyle(stats.inSync ? .green : .orange)
            }
        }
    }

    private var controlsBar: some View {
        HStack(spacing: 10) {
            TextField("Collection", text: $viewModel.targetCollectionName)
                .textFieldStyle(.roundedBorder)
                .frame(width: 140)

            Button {
                chooseAndIngestPath()
            } label: {
                Label("Add File or Folder…", systemImage: "folder.badge.plus")
            }
            .disabled(viewModel.isBusy)

            Button {
                Task { await viewModel.reindexAll() }
            } label: {
                Label("Re-index", systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(viewModel.isBusy)

            Spacer()

            Picker("Filter", selection: $viewModel.selectedCollectionFilter) {
                Text("All Collections").tag("")
                ForEach(viewModel.availableCollections, id: \.self) { collection in
                    Text(collection).tag(collection)
                }
            }
            .frame(width: 180)
            .onChange(of: viewModel.selectedCollectionFilter) { _, _ in
                Task { await viewModel.refresh() }
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            TextField("Test hybrid BM25 + semantic search…", text: $viewModel.searchQuery)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    Task { await viewModel.runSearch() }
                }

            Button("Search") {
                Task { await viewModel.runSearch() }
            }
            .disabled(viewModel.isBusy)
        }
    }

    private var contentSplit: some View {
        HSplitView {
            indexedSourcesList
                .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
            searchResultsPane
                .frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var indexedSourcesList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Indexed Files (\(viewModel.sources.count))")
                .font(.subheadline.weight(.semibold))
            List(viewModel.sources) { source in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(URL(fileURLWithPath: source.path).lastPathComponent)
                            .font(.callout.weight(.medium))
                        Text("\(source.collection) · \(source.mediaType.uppercased()) · \(source.chunkCount) chunks")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        viewModel.openSource(path: source.path)
                    } label: {
                        Image(systemName: "arrow.up.right.square")
                    }
                    .buttonStyle(.borderless)
                    .help(source.path)

                    Button(role: .destructive) {
                        Task { await viewModel.deleteSource(id: source.id) }
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .help("Remove from index")
                }
            }
        }
    }

    private var searchResultsPane: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Citations & Matches (\(viewModel.searchCitations.count))")
                .font(.subheadline.weight(.semibold))
            List(viewModel.searchCitations, id: \.chunkId) { citation in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        let name = URL(fileURLWithPath: citation.sourcePath).lastPathComponent
                        Text("[\(citation.citationIndex)] \(name)")
                            .font(.callout.weight(.medium))
                        if let page = citation.pageNumber {
                            Text("p.\(page)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Open") {
                            viewModel.openCitation(citation)
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                    }
                    if let section = citation.section, !section.isEmpty {
                        Text(section)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Text(citation.snippet)
                        .font(.caption)
                        .lineLimit(3)
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func bannerStrip(text: String, systemImage: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
            Text(text)
                .font(.caption)
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }

    private func chooseAndIngestPath() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Select a Markdown, Text, PDF file, or folder to index locally."
        if panel.runModal() == .OK, let url = panel.url {
            Task { await viewModel.ingestPath(url.path) }
        }
    }
}
