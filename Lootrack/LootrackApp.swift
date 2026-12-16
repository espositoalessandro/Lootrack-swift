import GoogleSignIn
import SwiftData
import SwiftUI

@main
struct LootrackApp: App {
    @State private var services: AppServices?
    @State private var isStarting = false

    #if DEBUG && os(iOS) && !targetEnvironment(macCatalyst)
        @Environment(\.scenePhase)
        private var scenePhase

        private let provisioningService = ProvisioningService()
        private let provisioningNotificationService = ProvisioningNotificationService()
    #endif

    var body: some Scene {
        WindowGroup {
            Group {
                if let services {
                    services.rootView
                    #if DEBUG && os(iOS) && !targetEnvironment(macCatalyst)
                        .environment(provisioningService)
                        .onChange(of: scenePhase, initial: true) { _, phase in
                            guard phase == .active else { return }

                            provisioningService.refresh()
                            let expirationDate = provisioningService.expirationDate
                            Task { await provisioningNotificationService.refresh(expirationDate: expirationDate) }
                        }
                    #endif
                } else {
                    ProgressView()
                }
            }
            .onOpenURL { url in GIDSignIn.sharedInstance.handle(url) }
            .task { await startIfNeeded() }
        }
    }

    private func startIfNeeded() async {
        guard services == nil, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }

        do {
            let modelContainer = try await Self.openStore()
            services = try AppServices(modelContainer: modelContainer)
        } catch {
            fatalError("Failed to create SwiftData container: \(error)")
        }
    }

    @concurrent
    private static func openStore() async throws -> ModelContainer {
        try ModelContainer(for: Transaction.self,
                           Category.self,
                           Subcategory.self,
                           Tag.self,
                           Mutation.self,
                           EntitySyncState.self,
                           DashboardWidgetRecord.self,
                           DashboardWidgetPlacement.self)
    }
}

@MainActor
private struct AppServices {
    private let modelContainer: ModelContainer

    private let tagService: TagService
    private let transactionService: TransactionService
    private let categoryService: CategoryService
    private let subcategoryService: SubcategoryService
    private let syncCoordinator: SyncCoordinator
    private let appSettings: AppSettings
    private let googleSheetSettings: GoogleSheetSettings
    private let googleSheetSelectionService: GoogleSheetSelectionService
    private let googleAuthorizationService: GoogleAuthorizationService
    private let networkMonitor: NetworkMonitor

    init(modelContainer: ModelContainer) throws {
        self.modelContainer = modelContainer
        appSettings = AppSettings()

        let googleSheetSettings = GoogleSheetSettings()
        self.googleSheetSettings = googleSheetSettings

        let context = modelContainer.mainContext
        try TransactionDateStorageMigration.runIfNeeded(in: context)
        try DashboardWidgetRecord.installBuiltIns(in: context)

        #if DEBUG
            SwiftDataDebugLogger.shared.install(context: context)
        #endif

        let mutationService = MutationService(modelContext: context)
        let tagService = TagService(modelContext: context)
        self.tagService = tagService

        transactionService = TransactionService(modelContext: context,
                                                mutationService: mutationService,
                                                tagService: tagService)
        let subcategoryService = SubcategoryService(modelContext: context, mutationService: mutationService)
        self.subcategoryService = subcategoryService
        categoryService = CategoryService(modelContext: context,
                                          mutationService: mutationService,
                                          subcategoryService: subcategoryService)
        let conflictResolutionService = ConflictResolutionService(modelContext: context,
                                                                  mutationService: mutationService,
                                                                  tagService: tagService)

        let googleSheetsConfiguration = GoogleSheetsConfiguration.development
        let googleSheetsClient = GoogleSheetsClient()
        let googleAuthorizationService = GoogleAuthorizationService(configuration: googleSheetsConfiguration)
        self.googleAuthorizationService = googleAuthorizationService
        let googlePickerService = GooglePickerService(configuration: googleSheetsConfiguration)

        googleSheetSelectionService = GoogleSheetSelectionService(settings: googleSheetSettings,
                                                                  picker: googlePickerService,
                                                                  authorization: googleAuthorizationService,
                                                                  client: googleSheetsClient,
                                                                  modelContext: context)

        let googleSheetsProvider = GoogleSheetsProvider(settings: googleSheetSettings,
                                                        authorization: googleAuthorizationService,
                                                        client: googleSheetsClient)
        let localSyncStore = LocalSyncStore(modelContext: context, tagService: tagService)
        let syncEngine = SyncEngine(localStore: localSyncStore, provider: googleSheetsProvider)

        let networkMonitor = NetworkMonitor()
        self.networkMonitor = networkMonitor
        syncCoordinator = SyncCoordinator(syncEngine: syncEngine,
                                          conflictResolutionService: conflictResolutionService,
                                          networkMonitor: networkMonitor)

        // The Tag table is a derived local cache. Rebuild it once at launch.
        tagService.rebuild()
    }

    var rootView: some View {
        SettingsAwareRootView()
            .modelContainer(modelContainer)
            .environment(transactionService)
            .environment(categoryService)
            .environment(subcategoryService)
            .environment(tagService)
            .environment(appSettings)
            .environment(googleSheetSettings)
            .environment(googleSheetSelectionService)
            .environment(googleAuthorizationService)
            .environment(syncCoordinator)
            .environment(networkMonitor)
    }
}

private struct SettingsAwareRootView: View {
    @Environment(AppSettings.self)
    private var settings

    @Environment(GoogleAuthorizationService.self)
    private var googleAuthorizationService

    @Environment(NetworkMonitor.self)
    private var networkMonitor

    var body: some View {
        RootView()
            .environment(\.locale, settings.resolvedLocale)
            .task(id: networkMonitor.status == .online) {
                guard networkMonitor.status == .online else { return }
                await googleAuthorizationService.restoreSession()
            }
    }
}

private enum TransactionDateStorageMigration {
    private static let version = 1
    private static let versionKey = "transactionDateStorageVersion"

    @MainActor
    static func runIfNeeded(in modelContext: ModelContext) throws {
        let defaults = UserDefaults.standard

        guard defaults.integer(forKey: versionKey) < version else {
            return
        }

        let sourceCalendar = Calendar.current

        let transactions = try modelContext.fetch(FetchDescriptor<Transaction>())

        let mutations = try modelContext.fetch(FetchDescriptor<Mutation>())

        try modelContext.transaction {
            for transaction in transactions {
                transaction.occurredOn =
                    TransactionDate.canonicalizing(transaction.occurredOn, sourceCalendar: sourceCalendar)
            }

            for mutation in mutations {
                mutation.base = mutation.base?.normalizingTransactionDate(sourceCalendar: sourceCalendar)

                mutation.payload = mutation.payload.normalizingTransactionDate(sourceCalendar: sourceCalendar)
            }
        }

        defaults.set(version, forKey: versionKey)
    }
}
