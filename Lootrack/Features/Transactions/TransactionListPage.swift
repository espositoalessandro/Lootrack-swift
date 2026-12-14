import SwiftData
import SwiftUI
import UIKit

private nonisolated enum TransactionScrollTarget: Hashable, Sendable {
    case top
    case monthHeader(Date)
    case day(Date, month: Date)
    case transaction(UUID, month: Date)
}

private struct TransactionScrollGeometry: Equatable {
    let offsetY: CGFloat
    let topInset: CGFloat
}

private struct TransactionScrollContext: Equatable {
    var toolbarMonth: Date?
    var showsAddTransactionFAB = true
}

private struct TransactionSearchTag: Identifiable, Equatable {
    let name: String

    var id: String { name }
}

struct TransactionListView: View {
    @State
    private var editingTransaction: Transaction?

    @State
    private var showingAddTransaction = false

    @State
    private var selectedFilter: TransactionListFilter = .all

    @State
    private var searchQuery = ""

    @State
    private var selectedTags: [TransactionSearchTag] = []

    @State
    private var error: TransactionServiceError?

    @Environment(TransactionService.self)
    private var transactionService

    @Environment(AppSettings.self)
    private var settings

    @Environment(\.undoManager)
    private var undoManager

    @Environment(\.locale)
    private var locale

    @Query(TransactionQueries.activeByMostRecent)
    private var transactions: [Transaction]

    @Query(CategoryQueries.activeByName)
    private var categories: [Category]

    @Query(SubcategoryQueries.activeByName)
    private var subcategories: [Subcategory]

    private var categoryNamesById: [UUID: String] {
        Dictionary(uniqueKeysWithValues:
            categories.map { category in
                (category.id,
                 category.name)
            })
    }

    private var subcategoryNamesById: [UUID: String] {
        Dictionary(uniqueKeysWithValues:
            subcategories.map { subcategory in
                (subcategory.id,
                 subcategory.name)
            })
    }

    private var filteredTransactions: [Transaction] {
        let tagNames = Set(selectedTags.map(\.name))
        let matchingFilters = transactions.filter { transaction in
            matchesFilter(transaction)
                && (tagNames.isEmpty || tagNames.isSubset(of: Tag.normalizedTags(transaction.tags)))
        }

        let query = searchQuery
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        guard !query.isEmpty else { return matchingFilters }

        let categoryNames = categoryNamesById
        let subcategoryNames = subcategoryNamesById
        let uncategorized = String(localized: "Uncategorized")

        return matchingFilters.filter { transaction in
            let categoryName = transaction.categoryId.flatMap { categoryNames[$0] } ?? uncategorized
            let subcategoryName = transaction.subcategoryId.flatMap { subcategoryNames[$0] } ?? ""
            let type = transaction.type == .expense ? "expense" : "income"

            return [transaction.note, categoryName, subcategoryName, type]
                .joined(separator: " ")
                .lowercased()
                .contains(query)
        }
    }

    private var transactionGroups: [TransactionMonthGroup] {
        TransactionListGrouping.groups(from: filteredTransactions)
    }

    var body: some View {
        let groups = transactionGroups

        TransactionScrollView(firstMonth: groups.first?.date,
                              searchQuery: $searchQuery,
                              selectedTags: $selectedTags,
                              formatMonth: formattedMonth,
                              addTransaction: { showingAddTransaction = true })
        {
            LazyVStack(alignment: .leading,
                       spacing: 0)
            {
                filterPicker
                    .id(TransactionScrollTarget.top)

                ForEach(groups) { month in
                    monthHeader(month)
                        .id(TransactionScrollTarget
                            .monthHeader(month.date))

                    ForEach(month.days) { day in
                        dayHeader(day, isFirst: day.id == month.days.first?.id)
                            .id(TransactionScrollTarget.day(day.date, month: month.date))

                        ForEach(day.transactions) { transaction in
                            transactionRow(transaction)
                                .padding(.bottom, 8)
                                .id(TransactionScrollTarget.transaction(transaction.id, month: month.date))
                        }
                    }
                }
            }
            .scrollTargetLayout()
            .padding(.bottom, 16)
        }
        .sheet(isPresented: $showingAddTransaction) {
            AddTransactionView(defaultCurrency: settings.defaultTransactionCurrency)
        }
        .sheet(item: $editingTransaction) { transaction in
            EditTransactionView(transaction: transaction)
        }
        .alert(error: $error) { _ in
            Button("OK") {}
        } message: { error in
            if let recoverySuggestion = error.recoverySuggestion {
                Text(recoverySuggestion)
            }
        }
    }

    // MARK: - Filter

    private var filterPicker: some View {
        Picker("Transaction type", selection: $selectedFilter) {
            ForEach(TransactionListFilter.allCases, id: \.self) { filter in
                Text(filter.label)
                    .tag(filter)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private func matchesFilter(_ transaction: Transaction) -> Bool {
        switch selectedFilter {
        case .all:
            true

        case .expense:
            transaction.type == .expense

        case .income:
            transaction.type == .income
        }
    }

    // MARK: - Headers

    private func monthHeader(_ month: TransactionMonthGroup) -> some View {
        Text(formattedMonth(month.date))
            .font(.title2.bold())
            .foregroundStyle(.primary)
            .padding(.horizontal, 32)
            .padding(.top, 18)
            .padding(.bottom, 18)
    }

    private func dayHeader(_ day: TransactionDayGroup,
                           isFirst: Bool) -> some View
    {
        Text(formattedDay(day.date))
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 32)
            .padding(.top, isFirst ? 0 : 14)
            .padding(.bottom, 10)
    }

    private func formattedMonth(_ date: Date) -> String {
        formattedDate(date,
                      template: "MMMM y")
    }

    private func formattedDay(_ date: Date) -> String {
        formattedDate(date,
                      template: "EEEE d MMM")
    }

    private func formattedDate(_ date: Date,
                               template: String) -> String
    {
        let formatter =
            DateFormatter()

        formatter.locale =
            locale

        formatter.calendar =
            TransactionDate.calendar

        formatter.timeZone =
            TransactionDate.timeZone

        formatter.setLocalizedDateFormatFromTemplate(
            template
        )

        return formatter.string(
            from: date
        )
    }

    private func monthLabel(_ date: Date) -> String {
        var format =
            Date.FormatStyle.dateTime
                .month(.wide)
                .year()

        format.timeZone =
            TransactionDate.timeZone

        return date.formatted(format)
    }

    private func dayLabel(_ date: Date) -> String {
        var format =
            Date.FormatStyle.dateTime
                .weekday(.wide)
                .day()
                .month(.abbreviated)

        format.timeZone =
            TransactionDate.timeZone

        return date.formatted(format)
    }

    // MARK: - Rows

    private func transactionRow(_ transaction: Transaction) -> some View {
        TransactionRow(transaction: transaction,
                       categoryName:
                       transaction.categoryId
                           .flatMap {
                               categoryNamesById[$0]
                           },
                       subcategoryName:
                       transaction.subcategoryId
                           .flatMap {
                               subcategoryNamesById[$0]
                           },
                       onEdit: {
                           editingTransaction = transaction
                       },
                       onDelete: {
                           delete(transaction)
                       })
    }

    // MARK: - Delete

    private func delete(_ transaction: Transaction) {
        do {
            try transactionService.delete(transaction)
            registerUndo(for: transaction)
        } catch {
            self.error = error as? TransactionServiceError ?? .couldNotDelete
        }
    }

    private func registerUndo(for transaction: Transaction) {
        guard let undoManager else {
            return
        }

        undoManager.removeAllActions(withTarget: transactionService)

        undoManager.registerUndo(withTarget: transactionService) { service in
            do {
                try service.restore(transaction)
            } catch {
                self.error = error as? TransactionServiceError ?? .couldNotRestore
            }
        }

        undoManager.setActionName(String(localized: "Delete Transaction"))
    }
}

private struct TransactionScrollView<Content: View>: View {
    let firstMonth: Date?

    @Binding
    var searchQuery: String

    @Binding
    var selectedTags: [TransactionSearchTag]

    let formatMonth: (Date) -> String
    let addTransaction: () -> Void

    @ViewBuilder
    let content: Content

    @State
    private var position = ScrollPosition(idType: TransactionScrollTarget.self)

    @State
    private var visibleContext = TransactionScrollContext()

    @State
    private var isTrackingScroll = false

    @State
    private var pullRelease: AsyncStream<Void>.Continuation?

    @State
    private var refreshDidFinish = false

    @State
    private var isSearchPresented = false

    @State
    private var isKeyboardVisible = false

    @Environment(SyncCoordinator.self)
    private var syncCoordinator

    @Query(TagQueries.byName)
    private var tags: [Tag]

    private var showsAddTransactionFAB: Bool {
        visibleContext.showsAddTransactionFAB && !isKeyboardVisible
    }

    private var currentContext: TransactionScrollContext {
        switch position.viewID(type: TransactionScrollTarget.self) {
        case nil, .top:
            return TransactionScrollContext()

        case let .monthHeader(month):
            return TransactionScrollContext(toolbarMonth: month == firstMonth ? nil : month,
                                            showsAddTransactionFAB: false)

        case let .day(_, month), let .transaction(_, month):
            return TransactionScrollContext(toolbarMonth: month,
                                            showsAddTransactionFAB: false)
        }
    }

    var body: some View {
        ScrollView {
            content
        }
        .syncRefreshable(using: syncCoordinator, waitForRelease: waitForPullRelease) {
            refreshDidFinish = true
        }
        .scrollPosition($position, anchor: .top)
        .onChange(of: currentContext, initial: true) { _, context in
            // Only changes to the month title or Add button need a UI update.
            visibleContext = context
        }
        .onScrollPhaseChange { _, phase in
            isTrackingScroll = phase == .tracking || phase == .interacting
            if isTrackingScroll {
                refreshDidFinish = false
            } else {
                pullRelease?.yield(())
                pullRelease?.finish()
            }
        }
        .onDisappear {
            pullRelease?.finish()
        }
        .onScrollGeometryChange(for: TransactionScrollGeometry.self) { geometry in
            TransactionScrollGeometry(offsetY: geometry.contentOffset.y,
                                      topInset: geometry.contentInsets.top)
        } action: { previous, current in
            restoreTopAfterRefresh(previous: previous, current: current)
        }
        .swipeActionsContainer()
        .background(Color(uiColor: .systemGroupedBackground))
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Transactions")
        .toolbar {
            if let toolbarMonth = visibleContext.toolbarMonth {
                ToolbarItem(placement: .title) {
                    Text(formatMonth(toolbarMonth))
                }
            }

            ToolbarItem(placement: .primaryAction) {
                Button("Add", systemImage: "plus", action: addTransaction)
            }
        }
        .searchable(text: $searchQuery,
                    tokens: $selectedTags,
                    isPresented: $isSearchPresented,
                    prompt: "Search transactions")
        { tag in
            Label(tag.name, systemImage: "tag")
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            isKeyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            isKeyboardVisible = false
        }
        .overlay(alignment: .bottom) {
            if showsAddTransactionFAB {
                addTransactionFAB
                    .padding(.bottom, 18)
                    .transition(.scale(scale: 0.8, anchor: .bottom)
                        .combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2),
                   value: showsAddTransactionFAB)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if isSearchPresented, isKeyboardVisible, !tags.isEmpty {
                tagPicker
            }
        }
    }

    private var tagPicker: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 8) {
                ForEach(tags, id: \.name) { tag in
                    let searchTag = TransactionSearchTag(name: tag.name)
                    let isSelected = selectedTags.contains(searchTag)
                    Button {
                        if let index = selectedTags.firstIndex(of: searchTag) {
                            selectedTags.remove(at: index)
                        } else {
                            selectedTags.append(searchTag)
                        }
                    } label: {
                        Chip(tag.name,
                             leadingSystemImage: isSelected ? "checkmark" : "tag",
                             fill: AnyShapeStyle(Color(uiColor: .systemGray5)))
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tag.name)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
        }
        .fixedSize(horizontal: false, vertical: true)
        .scrollIndicators(.hidden)
        .accessibilityLabel("Filter by tag")
    }

    private var addTransactionFAB: some View {
        Button(action: addTransaction) {
            Image(systemName: "plus")
                .font(.title2.weight(.semibold))
                .frame(width: 58, height: 58)
        }
        .buttonStyle(.glassProminent)
        .accessibilityLabel("Add Transaction")
    }

    private func waitForPullRelease() async -> Bool {
        guard isTrackingScroll else { return true }

        // The native control can begin spinning while the user is still dragging.
        let (releases, continuation) = AsyncStream<Void>.makeStream()
        pullRelease = continuation
        defer { pullRelease = nil }

        var iterator = releases.makeAsyncIterator()
        return await iterator.next() != nil
    }

    private func restoreTopAfterRefresh(previous: TransactionScrollGeometry,
                                        current: TransactionScrollGeometry)
    {
        guard refreshDidFinish, current.topInset < previous.topInset else { return }

        refreshDidFinish = false
        // The native refresh inset can retract while the scroll offset stays at the old top.
        guard !isTrackingScroll, current.offsetY + current.topInset < -1 else { return }

        withAnimation {
            position.scrollTo(edge: .top)
        }
    }
}
