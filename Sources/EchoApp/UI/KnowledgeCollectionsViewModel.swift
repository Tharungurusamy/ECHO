import AppKit
import EchoBridge
import Foundation
import Observation

/// Manages local RAG collection ingestion, index sync health, and hybrid search previews (`I4`).
@MainActor
@Observable
public final class KnowledgeCollectionsViewModel {
    public typealias ListHandler = @Sendable (String?) async throws -> BridgeRagCollectionsResponse
    public typealias IngestHandler = @Sendable (BridgeRagIngestRequest) async throws -> BridgeRagIngestResponse
    public typealias DeleteHandler = @Sendable (Int) async throws -> BridgeRagDeleteResponse
    public typealias ReindexHandler = @Sendable (BridgeRagReindexRequest) async throws -> BridgeRagReindexResponse
    public typealias SearchHandler = @Sendable (BridgeRagSearchRequest) async throws -> BridgeRagSearchResponse

    public private(set) var stats: BridgeRagStats?
    public private(set) var sources: [BridgeRagSourceSummary] = []
    public private(set) var searchHits: [BridgeRagHybridHit] = []
    public private(set) var searchCitations: [BridgeRagCitation] = []
    public var selectedCollectionFilter: String = ""
    public var targetCollectionName: String = "default"
    public var searchQuery: String = ""
    public private(set) var isLoading: Bool = false
    public private(set) var isBusy: Bool = false
    public private(set) var statusBanner: String?
    public private(set) var errorBanner: String?

    private let listHandler: ListHandler
    private let ingestHandler: IngestHandler
    private let deleteHandler: DeleteHandler
    private let reindexHandler: ReindexHandler
    private let searchHandler: SearchHandler
    private let openURLHandler: @MainActor (URL) -> Bool

    public init(
        listHandler: @escaping ListHandler,
        ingestHandler: @escaping IngestHandler,
        deleteHandler: @escaping DeleteHandler,
        reindexHandler: @escaping ReindexHandler,
        searchHandler: @escaping SearchHandler,
        openURLHandler: @escaping @MainActor (URL) -> Bool = { NSWorkspace.shared.open($0) }
    ) {
        self.listHandler = listHandler
        self.ingestHandler = ingestHandler
        self.deleteHandler = deleteHandler
        self.reindexHandler = reindexHandler
        self.searchHandler = searchHandler
        self.openURLHandler = openURLHandler
    }

    public convenience init(client: UDSClient) {
        self.init(
            listHandler: { collection in
                try await client.listRagCollections(collection: collection)
            },
            ingestHandler: { request in
                try await client.ingestRagPath(request)
            },
            deleteHandler: { sourceId in
                try await client.deleteRagSource(id: sourceId)
            },
            reindexHandler: { request in
                try await client.reindexRag(request)
            },
            searchHandler: { request in
                try await client.searchRag(request)
            }
        )
    }

    public var availableCollections: [String] {
        stats?.collections ?? []
    }

    public func refresh() async {
        isLoading = true
        errorBanner = nil
        defer { isLoading = false }
        let filter = selectedCollectionFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let response = try await listHandler(filter.isEmpty ? nil : filter)
            self.stats = response.stats
            self.sources = response.sources
        } catch {
            self.errorBanner = ChatPopoverViewModel.sanitizedErrorMessage(error.localizedDescription)
        }
    }

    public func ingestPath(_ path: String) async {
        let cleanedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedPath.isEmpty else { return }
        let cleanCollection = targetCollectionName.trimmingCharacters(in: .whitespacesAndNewlines)
        let collection = cleanCollection.isEmpty ? "default" : cleanCollection

        isBusy = true
        errorBanner = nil
        statusBanner = nil
        defer { isBusy = false }

        do {
            let result = try await ingestHandler(
                BridgeRagIngestRequest(
                    path: cleanedPath,
                    collection: collection,
                    recursive: true,
                    pruneDeleted: false
                )
            )
            self.stats = result.stats
            self.statusBanner = "Ingested \(result.ingestedCount), updated \(result.updatedCount), skipped \(result.skippedCount)"
            await refresh()
        } catch {
            self.errorBanner = ChatPopoverViewModel.sanitizedErrorMessage(error.localizedDescription)
        }
    }

    public func deleteSource(id: Int) async {
        isBusy = true
        errorBanner = nil
        statusBanner = nil
        defer { isBusy = false }

        do {
            let result = try await deleteHandler(id)
            self.stats = result.stats
            if result.deleted {
                sources.removeAll { $0.id == id }
                statusBanner = "Removed source #\(id)"
            }
        } catch {
            self.errorBanner = ChatPopoverViewModel.sanitizedErrorMessage(error.localizedDescription)
        }
    }

    public func reindexAll() async {
        isBusy = true
        errorBanner = nil
        statusBanner = nil
        defer { isBusy = false }

        let filter = selectedCollectionFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let result = try await reindexHandler(
                BridgeRagReindexRequest(collection: filter.isEmpty ? nil : filter, pruneMissing: true)
            )
            self.stats = result.stats
            self.statusBanner = "Re-indexed \(result.reindexedChunks) chunk(s), pruned \(result.prunedSources) missing"
            await refresh()
        } catch {
            self.errorBanner = ChatPopoverViewModel.sanitizedErrorMessage(error.localizedDescription)
        }
    }

    public func runSearch() async {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            searchHits = []
            searchCitations = []
            return
        }
        isBusy = true
        errorBanner = nil
        defer { isBusy = false }

        let filter = selectedCollectionFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        let collections = filter.isEmpty ? nil : [filter]
        do {
            let response = try await searchHandler(
                BridgeRagSearchRequest(query: trimmed, collections: collections, limit: 6)
            )
            self.searchHits = response.hits
            self.searchCitations = response.citations
        } catch {
            self.errorBanner = ChatPopoverViewModel.sanitizedErrorMessage(error.localizedDescription)
        }
    }

    @discardableResult
    public func openSource(path: String, pageNumber: Int? = nil) -> Bool {
        let baseURL = URL(fileURLWithPath: path)
        if let pageNumber, pageNumber >= 1,
           let pageURL = URL(string: "\(baseURL.absoluteString)#page=\(pageNumber)") {
            return openURLHandler(pageURL)
        }
        return openURLHandler(baseURL)
    }

    @discardableResult
    public func openCitation(_ citation: BridgeRagCitation) -> Bool {
        if let url = URL(string: citation.fileUri) {
            return openURLHandler(url)
        }
        return openURLHandler(URL(fileURLWithPath: citation.sourcePath))
    }
}
