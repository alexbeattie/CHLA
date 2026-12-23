//
//  ProviderListView.swift
//  NDD Resources
//
//  List view of resources matching web app's ProviderList
//

import SwiftUI
import CoreLocation

struct ProviderListView: View {
    @EnvironmentObject var appState: AppState
    @StateObject private var userMemory = UserMemory()
    @StateObject private var providerStore = ProviderStore()
    @StateObject private var locationService = LocationService()
    @ObservedObject var visibilityManager = UIVisibilityManager.shared

    @State private var searchText = ""
    @State private var showFilters = false
    @State private var sortOption: SortOption = .distance
    @State private var searchScope: SearchScope = .all
    @State private var searchSuggestions: [String] = []
    @State private var selectedProvider: Provider?
    @State private var hasLoadedOnce = false

    enum SortOption: String, CaseIterable {
        case distance = "Distance"
        case name = "Name"
    }

    var filteredProviders: [Provider] {
        var providers = providerStore.sortedProviders

        // Filter by search text
        if !searchText.isEmpty {
            providers = providers.filter { provider in
                provider.name.localizedCaseInsensitiveContains(searchText) ||
                (provider.type?.localizedCaseInsensitiveContains(searchText) ?? false) ||
                provider.address.localizedCaseInsensitiveContains(searchText) ||
                (provider.therapyTypes?.contains { $0.localizedCaseInsensitiveContains(searchText) } ?? false) ||
                (provider.diagnosesTreated?.contains {
                    $0.localizedCaseInsensitiveContains(searchText) ||
                    shortDiagnosisLabel($0).localizedCaseInsensitiveContains(searchText)
                } ?? false)
            }
        }

        // Filter by search scope (therapy type)
        if let therapyType = searchScope.therapyType {
            providers = providers.filter { provider in
                provider.therapyTypes?.contains { $0.localizedCaseInsensitiveContains(therapyType) } ?? false
            }
        }

        // Sort
        switch sortOption {
        case .distance:
            providers.sort { ($0.distance ?? 999) < ($1.distance ?? 999) }
        case .name:
            providers.sort { $0.name < $1.name }
        }

        return providers
    }

    private var currentSuggestions: [String] {
        guard !searchText.isEmpty else { return [] }

        let diagnosisSuggestions = SearchFilters.diagnoses
            .filter { $0 != "Other" }
            .map { shortDiagnosisLabel($0) }
            .filter { $0.localizedCaseInsensitiveContains(searchText) }

        // Generate suggestions from provider names
        let providerSuggestions = providerStore.providers
            .map { $0.name }
            .filter { $0.localizedCaseInsensitiveContains(searchText) }
            .prefix(5)

        return diagnosisSuggestions + Array(providerSuggestions)
    }

    var body: some View {
        NavigationStack {
            Group {
                if providerStore.providers.isEmpty && (providerStore.isLoading || !hasLoadedOnce) {
                    loadingView
                } else if providerStore.providers.isEmpty {
                    emptyView
                } else {
                    providerList
                }
            }
            // Fill the screen so the page background below paints edge-to-edge
            // even when the visible branch has a small intrinsic size.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.easeOut(duration: 0.2), value: providerStore.isLoading)
            .animation(.easeOut(duration: 0.2), value: providerStore.providers.isEmpty)
            .background {
                ZStack(alignment: .top) {
                    Color(.systemGroupedBackground)

                    LinearGradient(
                        colors: [Color(hex: "6366F1").opacity(0.08), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 300)
                    .frame(maxHeight: .infinity, alignment: .top)
                }
                .ignoresSafeArea()
            }
            .navigationTitle(L10n.Resources.title)
            .directorySearch {
                macSearchControls
            } mobile: { content in
                content
                    .searchable(
                        text: $searchText,
                        placement: .navigationBarDrawer(displayMode: .always),
                        prompt: L10n.Resources.searchPrompt
                    ) {
                        // Search suggestions
                        if !currentSuggestions.isEmpty {
                            ForEach(currentSuggestions, id: \.self) { suggestion in
                                Text(suggestion)
                                    .searchCompletion(suggestion)
                            }
                        }

                        // Popular searches when empty
                        if searchText.isEmpty {
                            Section(L10n.Resources.popularSearches) {
                                ForEach(SearchStateManager.popularSearches.prefix(4), id: \.self) { search in
                                    Label(search, systemImage: "magnifyingglass")
                                        .searchCompletion(search)
                                }
                            }
                        }
                    }
                    .searchScopes($searchScope, activation: .onSearchPresentation) {
                        ForEach(SearchScope.allCases) { scope in
                            Text(scope.rawValue).tag(scope)
                        }
                    }
                    .onSubmit(of: .search) {
                        Task {
                            await searchWithCurrentFilters()
                        }
                    }
            }
            .onChange(of: searchScope) { _, _ in
                // Refresh results when scope changes
                Task {
                    await searchWithCurrentFilters()
                }
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Picker("Sort by", selection: $sortOption) {
                            ForEach(SortOption.allCases, id: \.self) { option in
                                Text(option.rawValue).tag(option)
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                    }
                }

                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showFilters = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "slider.horizontal.3")
                            Text("Filters")
                            if activeFilterCount > 0 {
                                Text("\(activeFilterCount)")
                                    .font(.caption2.weight(.bold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.accentBlue, in: Capsule())
                            }
                        }
                    }
                    .accessibilityLabel("Filters")
                }
            }
            .sheet(isPresented: $showFilters) {
                FilterSheetView(filters: $appState.searchFilters) {
                    Task { await refreshProviders() }
                }
                .presentationDetents([.medium, .large])
                .kinddSheet()
            }
            .sheet(item: $selectedProvider) { provider in
                ProviderDetailView(provider: provider)
                    .presentationDetents([.large])
                    .kinddSheet()
            }
            .refreshable {
                await refreshProviders()
            }
            .task {
                // Always load providers when view appears
                    await loadInitialProviders()
            }
            // Listen for tab menu actions
            .onReceive(NotificationCenter.default.publisher(for: .refreshList)) { _ in
                Task { await refreshProviders() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .sortList)) { _ in
                // Toggle sort option
                withAnimation {
                    sortOption = sortOption == .distance ? .name : .distance
                }
            }
            // Reload when therapy filters change (e.g., from HomeView)
            .onChange(of: appState.searchFilters.therapyTypes) { _, newTypes in
                if !newTypes.isEmpty {
                    // Set the search scope based on the therapy type
                    if let therapy = newTypes.first {
                        switch therapy.lowercased() {
                        case let t where t.contains("aba"):
                            searchScope = .abaTherapy
                        case let t where t.contains("speech"):
                            searchScope = .speechTherapy
                        case let t where t.contains("occupational"):
                            searchScope = .occupationalTherapy
                        case let t where t.contains("physical"):
                            searchScope = .physicalTherapy
                        default:
                            searchScope = .all
                        }
                    }
                    Task { await refreshProviders() }
                }
            }
        }
    }

    private var macSearchControls: some View {
        let candidates = searchText.isEmpty
            ? Array(SearchStateManager.popularSearches.prefix(4))
            : currentSuggestions
        var seen: Set<String> = []
        let suggestions = candidates.filter { seen.insert($0).inserted }

        return VStack(alignment: .leading, spacing: 8) {
            InlineDirectorySearch(
                text: $searchText,
                prompt: L10n.Resources.searchPrompt,
                onSearch: submitMacSearch
            )
            .onChange(of: searchText) { _, text in
                if text.isEmpty {
                    submitMacSearch()
                }
            }

            HStack {
                Picker(L10n.Filters.therapyType, selection: $searchScope) {
                    ForEach(SearchScope.allCases) { scope in
                        Text(scope.rawValue).tag(scope)
                    }
                }
                .pickerStyle(.menu)

                if !suggestions.isEmpty {
                    Menu(searchText.isEmpty ? L10n.Resources.popularSearches : L10n.Resources.searchSuggestions) {
                        ForEach(suggestions, id: \.self) { suggestion in
                            Button(suggestion) {
                                searchText = suggestion
                                submitMacSearch()
                            }
                        }
                    }
                }
            }
        }
    }

    private func submitMacSearch() {
        Task {
            await searchWithCurrentFilters()
        }
    }

    private var activeFilterCount: Int {
        var count = 0
        if appState.searchFilters.ageGroup != nil { count += 1 }
        if appState.searchFilters.diagnosis != nil { count += 1 }
        if appState.searchFilters.insurance != nil { count += 1 }
        count += appState.searchFilters.therapyTypes.count
        return count
    }

    /// First user diagnosis (active filter, then remembered ones) this provider treats.
    private func matchedDiagnosis(for provider: Provider) -> String? {
        var selected: [String] = []
        if let dx = appState.searchFilters.diagnosis { selected.append(dx) }
        for dx in userMemory.context.diagnoses where !selected.contains(dx) {
            selected.append(dx)
        }
        guard !selected.isEmpty, let treated = provider.diagnosesTreated else { return nil }
        return selected.first { dx in
            treated.contains { $0.caseInsensitiveCompare(dx) == .orderedSame }
        }
    }

    private func searchWithCurrentFilters() async {
        var filters = appState.searchFilters

        // Apply scope as therapy filter
        if let therapyType = searchScope.therapyType {
            if !filters.therapyTypes.contains(therapyType) {
                filters.therapyTypes = [therapyType]
            }
        }

        let coordinate = locationService.coordinate ?? CLLocationCoordinate2D(latitude: 34.0522, longitude: -118.2437)

        await providerStore.search(
            query: searchText.isEmpty ? nil : searchText,
            location: coordinate,
            filters: filters
        )
    }

    // MARK: - Subviews

    private var loadingView: some View {
        ScrollView {
            VStack(spacing: 16) {
                ForEach(0..<5, id: \.self) { _ in
                    ProviderCardSkeleton()
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
        }
        .scrollDisabled(true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.Resources.loading)
    }

    private var emptyView: some View {
        ContentUnavailableView {
            Label(L10n.Resources.noResults, systemImage: "building.2")
        } description: {
            Text(L10n.Resources.noResultsDescription)
        } actions: {
            Button(L10n.Common.refresh) {
                Task { await refreshProviders() }
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.accentBlue)
        }
    }

    private var providerList: some View {
        VStack(spacing: 0) {
            // Results header
            resultsHeader

            List(filteredProviders) { provider in
                Button {
                    selectedProvider = provider
                } label: {
                    ProviderCardView(
                        provider: provider,
                        matchedDiagnosis: matchedDiagnosis(for: provider)
                    )
                }
                .buttonStyle(.plain)
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .safeAreaInset(edge: .bottom) {
                // Keeps the last card clear of the floating pill tab bar
                Color.clear.frame(height: 66)
            }
        }
    }

    private var resultsHeader: some View {
        VStack(spacing: 8) {
            if !appState.childAgeGroups.isEmpty || activeFilterCount > 0 {
                FamilyFilterBar(
                    filters: appState.searchFilters,
                    childAgeGroups: appState.childAgeGroups,
                    onOpenFilters: { showFilters = true },
                    onClearAll: clearFilters,
                    onSelectChildAge: { age in
                        appState.selectChildAge(age)
                        Task { await refreshProviders() }
                    },
                    onRemove: { type in
                        switch type {
                        case .ageGroup:
                            appState.searchFilters.ageGroup = nil
                        case .diagnosis:
                            appState.searchFilters.diagnosis = nil
                        case .insurance:
                            appState.searchFilters.insurance = nil
                        case .therapy(let therapy):
                            appState.searchFilters.therapyTypes.removeAll { $0 == therapy }
                        }
                        Task { await refreshProviders() }
                    }
                )
            }

            HStack {
                Text(L10n.Resources.found(filteredProviders.count))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                Spacer()

                if !ProcessInfo.processInfo.isiOSAppOnMac && !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Text(L10n.Resources.clearSearch)
                            .font(.caption)
                            .foregroundColor(.accentBlue)
                    }
                }
            }

            // Active filter chips
            if !appState.searchFilters.therapyTypes.isEmpty || searchScope != .all {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        // Show therapy type filter chips
                        ForEach(appState.searchFilters.therapyTypes, id: \.self) { therapy in
                            ActiveFilterChip(
                                text: shortTherapyDisplayName(therapy),
                                color: therapyColor(therapy)
                            ) {
                                // Remove this filter
                                withAnimation {
                                    appState.searchFilters.therapyTypes.removeAll { $0 == therapy }
                                    if appState.searchFilters.therapyTypes.isEmpty {
                                        searchScope = .all
                                    }
                                    Task { await refreshProviders() }
                                }
                            }
                        }

                        // Clear all button
                        if !appState.searchFilters.therapyTypes.isEmpty {
                            Button {
                                withAnimation {
                                    appState.searchFilters.therapyTypes = []
                                    searchScope = .all
                                    Task { await refreshProviders() }
                                }
                            } label: {
                                Text(L10n.Common.clearAll)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(Color(.systemGroupedBackground))
    }

    private func shortTherapyDisplayName(_ therapy: String) -> String {
        switch therapy.lowercased() {
        case let t where t.contains("aba"): return "ABA"
        case let t where t.contains("speech"): return "Speech"
        case let t where t.contains("occupational"): return "OT"
        case let t where t.contains("physical"): return "PT"
        case let t where t.contains("feeding"): return "Feeding"
        default: return therapy
        }
    }

    private func therapyColor(_ therapy: String) -> Color {
        switch therapy.lowercased() {
        case let t where t.contains("aba"): return Color(hex: "6366F1")
        case let t where t.contains("speech"): return Color(hex: "EC4899")
        case let t where t.contains("occupational"): return Color(hex: "8B5CF6")
        case let t where t.contains("physical"): return Color(hex: "A855F7")
        default: return .accentBlue
        }
    }

    // MARK: - Methods

    private func loadInitialProviders() async {
        // Use user location if available, otherwise default to LA center
        let coordinate = locationService.coordinate ?? CLLocationCoordinate2D(latitude: 34.0522, longitude: -118.2437)
            await providerStore.search(
                location: coordinate,
                filters: appState.searchFilters
            )
        hasLoadedOnce = true
    }

    private func refreshProviders() async {
        // Use user location if available, otherwise use last search location or LA center
        let coordinate = locationService.coordinate
            ?? providerStore.lastSearchLocation
            ?? CLLocationCoordinate2D(latitude: 34.0522, longitude: -118.2437)
            await providerStore.search(
                location: coordinate,
                filters: appState.searchFilters
            )
    }

    private func clearFilters() {
        appState.searchFilters.ageGroup = nil
        appState.searchFilters.diagnosis = nil
        appState.searchFilters.insurance = nil
        appState.searchFilters.therapyTypes = []
        Task { await refreshProviders() }
    }
}

// MARK: - Provider Card View (Liquid Glass Style)

struct ProviderCardView: View {
    let provider: Provider
    var matchedDiagnosis: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header: Name + Distance
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(provider.name)
                        .font(.headline)
                        .foregroundColor(.primary)
                        .lineLimit(2)

                    if let type = provider.displayType, !type.isEmpty {
                        Text(type)
                            .font(.caption)
                            .fontWeight(.medium)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background {
                                Capsule()
                                    .fill(Color.accentBlue.opacity(0.12))
                                Capsule()
                                    .stroke(Color.accentBlue.opacity(0.2), lineWidth: 0.5)
                            }
                            .foregroundColor(.accentBlue)
                    }

                    if let matched = matchedDiagnosis {
                        Label("Treats \(shortDiagnosisLabel(matched))", systemImage: "checkmark.seal.fill")
                            .font(.caption)
                            .fontWeight(.medium)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background {
                                Capsule()
                                    .fill(Theme.purple.opacity(0.12))
                                Capsule()
                                    .stroke(Theme.purple.opacity(0.2), lineWidth: 0.5)
                            }
                            .foregroundColor(Theme.purple)
                            .accessibilityLabel("Treats \(matched)")
                    }
                }

                Spacer()

                // Distance badge (glass style)
                if provider.distance != nil {
                    VStack(spacing: 4) {
                        Image(systemName: "location.fill")
                            .font(.caption)
                            .foregroundColor(.accentBlue)

                        Text(provider.distanceFormatted)
                            .font(.caption)
                            .fontWeight(.bold)
                            .foregroundColor(.accentBlue)
                    }
                    .padding(10)
                    .background {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(.ultraThinMaterial)
                        RoundedRectangle(cornerRadius: 12)
                            .fill(Color.accentBlue.opacity(0.08))
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.accentBlue.opacity(0.2), lineWidth: 0.5)
                    }
                }
            }

            // Address
            HStack(spacing: 6) {
                Image(systemName: "mappin.circle.fill")
                    .font(.caption)
                    .foregroundColor(.secondary)

                Text(provider.formattedAddress)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            // Services tags
            if let therapyTypes = provider.therapyTypes, !therapyTypes.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(therapyTypes.prefix(3)), id: \.self) { therapy in
                            ServiceTag(text: shortTherapyName(therapy))
                        }
                        if therapyTypes.count > 3 {
                            ServiceTag(text: "+\(therapyTypes.count - 3) more", secondary: true)
                        }
                    }
                }
            }

            // Bottom row: Phone + Regional Center
            HStack {
                if let phone = provider.formattedPhone {
                    Label(phone, systemImage: "phone.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if let rcName = provider.regionalCenterShortName {
                    let rcColor = Color.regionalCenterColor(for: rcName)
                    Text(rcName)
                        .font(.caption2)
                        .fontWeight(.bold)
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [rcColor, rcColor.opacity(0.8)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .shadow(color: rcColor.opacity(0.4), radius: 4, y: 2)
                        )
                }
            }
        }
        .padding(16)
        .accessibilityElement(children: .combine)
        .background {
            RoundedRectangle(cornerRadius: 16)
                .fill(Color(.secondarySystemGroupedBackground))
            // Subtle inner glow
            RoundedRectangle(cornerRadius: 16)
                .fill(
                    LinearGradient(
                        colors: [.white.opacity(0.05), .clear],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            // Glass edge
            RoundedRectangle(cornerRadius: 16)
                .stroke(
                    LinearGradient(
                        colors: [.white.opacity(0.3), .black.opacity(0.05)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.5
                )
        }
        .shadow(color: .black.opacity(0.08), radius: 12, y: 6)
        .shadow(color: .black.opacity(0.04), radius: 2, y: 1)
    }

    private func shortTherapyName(_ therapy: String) -> String {
        therapy
            .replacingOccurrences(of: " therapy", with: "")
            .replacingOccurrences(of: "Parent child interaction therapy/parent training behavior management", with: "Parent Training")
    }
}

fileprivate func shortDiagnosisLabel(_ diagnosis: String) -> String {
    let short: [String: String] = [
        "Autism Spectrum Disorder": "Autism",
        "Global Development Delay": "Dev Delay",
        "Sensory Processing Disorder": "Sensory",
        "Speech and Language Disorder": "Speech"
    ]
    return short[diagnosis] ?? diagnosis
}

// MARK: - Provider Card Skeleton (loading placeholder)

private struct ProviderCardSkeleton: View {
    @State private var pulsing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 8) {
                    RoundedRectangle(cornerRadius: 6)
                        .frame(width: 190, height: 16)
                    Capsule()
                        .frame(width: 96, height: 22)
                }

                Spacer()

                RoundedRectangle(cornerRadius: 12)
                    .frame(width: 48, height: 54)
            }

            RoundedRectangle(cornerRadius: 6)
                .frame(width: 225, height: 12)

            HStack(spacing: 6) {
                Capsule().frame(width: 68, height: 24)
                Capsule().frame(width: 88, height: 24)
                Capsule().frame(width: 56, height: 24)
            }

            HStack {
                RoundedRectangle(cornerRadius: 6)
                    .frame(width: 130, height: 12)
                Spacer()
                Capsule().frame(width: 64, height: 20)
            }
        }
        .foregroundStyle(Color(.systemFill))
        .opacity(pulsing ? 0.45 : 1)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 16)
                .fill(Color(.secondarySystemGroupedBackground))
            RoundedRectangle(cornerRadius: 16)
                .stroke(
                    LinearGradient(
                        colors: [.white.opacity(0.3), .black.opacity(0.05)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.5
                )
        }
        .shadow(color: .black.opacity(0.06), radius: 12, y: 6)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                pulsing = true
            }
        }
    }
}

// MARK: - Active Filter Chip

struct ActiveFilterChip: View {
    let text: String
    let color: Color
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Text(text)
                .font(.caption)
                .fontWeight(.semibold)

            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption)
            }
        }
        .foregroundColor(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
            Capsule()
                .fill(color)
        )
        .shadow(color: color.opacity(0.3), radius: 4, y: 2)
    }
}

// MARK: - Service Tag (Glass Style)

struct ServiceTag: View {
    let text: String
    var secondary: Bool = false

    var body: some View {
        Text(text)
            .font(.caption2)
            .fontWeight(.semibold)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background {
                Capsule()
                    .fill(secondary ? Color(.systemGray5) : Color(hex: "6366F1").opacity(0.10))
                Capsule()
                    .stroke(secondary ? Color.gray.opacity(0.2) : Color(hex: "6366F1").opacity(0.22), lineWidth: 0.5)
            }
            .foregroundColor(secondary ? .secondary : Color(hex: "4F46E5"))
    }
}

// MARK: - Provider Row View (simplified for sections)

struct ProviderRowView: View {
    let provider: Provider

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(provider.name)
                        .font(.headline)
                        .lineLimit(2)

                    if let type = provider.displayType, !type.isEmpty {
                        Text(type)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 4) {
                    if provider.distance != nil {
                        Text(provider.distanceFormatted)
                            .font(.caption)
                            .fontWeight(.medium)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.accentBlue.opacity(0.1))
                            .foregroundColor(.accentBlue)
                            .cornerRadius(8)
                    }

                    if let rcShortName = provider.regionalCenterShortName {
                        Text(rcShortName)
                            .font(.caption2)
                            .fontWeight(.semibold)
                            .foregroundColor(.purple)
                    }
                }
            }

            Text(provider.formattedAddress)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            if !provider.servicesFormatted.isEmpty {
                Text(provider.servicesFormatted)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 4)
    }
}

#Preview {
    ProviderListView()
        .environmentObject(AppState())
}
