import GoogleSignIn
import SwiftData
import SwiftUI

@main
struct LootrackApp: App {
    private let modelContainer: ModelContainer

    private let mutationService: MutationService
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

    #if DEBUG && os(iOS) && !targetEnvironment(macCatalyst)
        @Environment(\.scenePhase)
        private var scenePhase

        private let provisioningService = ProvisioningService()
        private let provisioningNotificationService = ProvisioningNotificationService()
    #endif

    init() {
        appSettings = AppSettings()

        let googleSheetSettings = GoogleSheetSettings()
        self.googleSheetSettings = googleSheetSettings

        do {
            let modelContainer = try ModelContainer(
                for: Transaction.self,
                                                    Category.self,
                                                    Subcategory.self,
                                                    Tag.self,
                                                    Mutation.self,
                                                    EntitySyncState.self,
                                                    DashboardWidgetRecord.self,
                    DashboardWidgetPlacement.self
            )

            try TransactionDateStorageMigration.runIfNeeded(in: modelContainer.mainContext)
            try DashboardWidgetRecord.installBuiltIns(in: modelContainer.mainContext)

            #if DEBUG
                SwiftDataDebugLogger.shared.install(context: modelContainer.mainContext)
            #endif

            let mutationService = MutationService(modelContext: modelContainer.mainContext)
            let tagService = TagService(modelContext: modelContainer.mainContext)

            let transactionService = TransactionService(
                modelContext: modelContainer.mainContext,
                mutationService: mutationService,
                tagService: tagService
            )
            let subcategoryService = SubcategoryService(
                modelContext: modelContainer.mainContext,
                mutationService: mutationService
            )
            let categoryService = CategoryService(
                modelContext: modelContainer.mainContext,
                mutationService: mutationService,
                subcategoryService: subcategoryService
            )
            let conflictResolutionService = ConflictResolutionService(
                modelContext: modelContainer.mainContext,
                mutationService: mutationService,
                tagService: tagService
            )

            self.modelContainer = modelContainer
            self.mutationService = mutationService
            self.tagService = tagService
            self.transactionService = transactionService
            self.categoryService = categoryService
            self.subcategoryService = subcategoryService

            let googleSheetsConfiguration = GoogleSheetsConfiguration
                .development
            let googleSheetsClient = GoogleSheetsClient()

            let googleAuthorizationService = GoogleAuthorizationService(configuration: googleSheetsConfiguration)
            self.googleAuthorizationService = googleAuthorizationService

            let googlePickerService = GooglePickerService(configuration: googleSheetsConfiguration)

            let googleSheetSelectionService = GoogleSheetSelectionService(
                settings: googleSheetSettings,
                picker: googlePickerService,
                authorization: googleAuthorizationService,
                client: googleSheetsClient,
                modelContext: modelContainer.mainContext
            )

            self.googleSheetSelectionService = googleSheetSelectionService

            let googleSheetsProvider = GoogleSheetsProvider(
                settings: googleSheetSettings,
                authorization: googleAuthorizationService,
                client: googleSheetsClient
            )
            let localSyncStore = LocalSyncStore(modelContext: modelContainer.mainContext, tagService: tagService)

            let syncEngine = SyncEngine(localStore: localSyncStore, provider: googleSheetsProvider)

            let networkMonitor = NetworkMonitor()
            self.networkMonitor = networkMonitor

            syncCoordinator = SyncCoordinator(
                syncEngine: syncEngine,
                conflictResolutionService: conflictResolutionService,
                networkMonitor: networkMonitor
            )

            /*
             * The Tag table is a derived local cache.
             * Rebuilding once at launch makes it self-healing.
             */
            tagService.rebuild()
        } catch {
            fatalError("Failed to create SwiftData container: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            SettingsAwareRootView()
                .environment(syncCoordinator)
                .environment(networkMonitor)
                .onOpenURL { url in GIDSignIn.sharedInstance.handle(url) }
            #if DEBUG && os(iOS) && !targetEnvironment(macCatalyst)
                .environment(provisioningService)
                .onChange(of: scenePhase, initial: true) { _, phase in
                    guard phase == .active else { return }

                    provisioningService.refresh()
                    let expirationDate = provisioningService.expirationDate
                    Task { await provisioningNotificationService.refresh(expirationDate: expirationDate) }
                }
            #endif
        }
        .modelContainer(modelContainer)
        .environment(transactionService)
        .environment(categoryService)
        .environment(subcategoryService)
        .environment(tagService)
        .environment(appSettings)
        .environment(googleSheetSettings)
        .environment(googleSheetSelectionService)
        .environment(googleAuthorizationService)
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
