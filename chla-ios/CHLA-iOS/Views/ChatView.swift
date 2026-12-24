//
//  ChatView.swift
//  CHLA-iOS
//
//  Created for KiNDD Resource Navigator
//  AI-powered chat with streaming and message actions
//

import SwiftUI
import CoreLocation
import Textual
import UIKit
import PhotosUI

// PreviewEnv.swift (or at the top of ChatView.swift for a quick test)
enum PreviewEnv {
    static var isPreview: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
        #else
        return false
        #endif
    }
}
extension AppState {
    static func preview() -> AppState {
        let state = AppState()
        state.userZipCode = "90012"
        state.userChildAge = 3
        state.userInsurance = "Medi-Cal"
        // Set any other lightweight preview defaults here
        return state
    }
}

struct ChatView: View {
    /// Question to send automatically when the chat opens (e.g. from a home screen suggestion row)
    var initialPrompt: String? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var llmService = LLMService.shared
    @StateObject private var locationService = LocationService()
    @StateObject private var speechRecognizer = SpeechRecognizer()
    @StateObject private var textToSpeech = TextToSpeech()
    @StateObject private var conversationHistory = ConversationHistory()
    @StateObject private var userMemory = UserMemory()

    // Track text that existed before recording started (for proper speech appending)
    @State private var textBeforeRecording: String = ""
    @EnvironmentObject var appState: AppState
    @State private var inputText = ""
    @FocusState private var isFocused: Bool
    @State private var showingClearConfirmation = false
    @State private var showingExportSheet = false
    @State private var exportText = ""
    @State private var userZipCode: String?
    @State private var showingHistory = false
    @State private var currentConversationId: UUID?
    @State private var showingRestartSetupConfirmation = false
    @State private var didSendInitialPrompt = false
    @State private var selectedChatProvider: Provider?
    @State private var messageColumnWidth: CGFloat = 0

    // Attachment flow state (Step 1: Type, Step 2: Source)
    @State private var showingAttachmentTypeSheet = false  // Step 1: Choose analysis type
    @State private var showingSourceOptions = false         // Step 2: Choose source
    @State private var pendingAnalysisType: ImageAnalysisType = .document
    @State private var typeWasSelected = false  // Track if user selected a type vs cancelled

    // Image/Document picker state
    @State private var showingImagePicker = false
    @State private var showingCamera = false
    @State private var showingDocumentPicker = false
    @State private var selectedImage: UIImage?

    // Quick prompt suggestions - computed property for localization
    // Smart context-aware prompts
    private var quickPrompts: [(String, String, String)] {
        var prompts: [(String, String, String)] = []

        let hour = Calendar.current.component(.hour, from: Date())
        let hasHistory = !conversationHistory.conversations.isEmpty
        let hasActiveConversation = !llmService.messages.isEmpty
        let userRC = appState.selectedRegionalCenter?.regionalCenter
        let userZip = userZipCode ?? appState.userZipCode

        // Context: the family's journey stage leads
        if let stage = appState.journeyStage, !hasActiveConversation {
            switch stage {
            case .justDiagnosed:
                prompts.append(("sparkles", "First Steps", "We just got a diagnosis - what should we do first?"))
            case .waitingIntake:
                prompts.append(("hourglass", "Intake Prep", "How do we prepare for our regional center intake appointment?"))
            case .receivingServices:
                prompts.append(("checkmark.seal", "IPP Help", "How do I prepare for an IPP meeting and what can I ask for?"))
            case .exploring:
                break
            }
        }

        // Context: Time-based greeting prompts
        if hour < 12 && !hasActiveConversation {
            prompts.append(("sun.max", "Morning Start", "What early intervention services should I consider for my child?"))
        } else if hour >= 17 && !hasActiveConversation {
            prompts.append(("moon", "Evening Help", "Can you summarize the key services available for developmental delays?"))
        }

        // Context: Returning user - different prompts
        if hasHistory && !hasActiveConversation {
            prompts.append(("clock.arrow.circlepath", "Continue", "I have some follow-up questions from our last conversation."))
        }

        // Context: Regional Center known
        if let rc = userRC {
            prompts.append(("building.2", "My RC", "What services does \(rc) Regional Center offer?"))
        }

        // Context: ZIP code known - local providers
        if let zip = userZip, !zip.isEmpty {
            prompts.append(("location", "Near Me", "Find providers near \(zip)"))
        }

        // Core prompts - always show these
        let corePrompts: [(String, String, String)] = [
            ("magnifyingglass", L10n.Chat.findProviders, L10n.Chat.suggestion1),
            ("doc.text.magnifyingglass", "Research", "Which genes have the strongest SFARI evidence for autism?"),
            ("checklist", L10n.Chat.assessment, L10n.Chat.assessmentPrompt),
            ("building.2", L10n.Chat.myRC, L10n.Chat.suggestion2),
            ("figure.and.child.holdinghands", L10n.Chat.earlyStart, L10n.Chat.suggestion4),
            ("creditcard", L10n.Chat.insurance, L10n.Chat.suggestion3),
            ("calendar", L10n.Chat.waitlists, L10n.Chat.waitlistsPrompt),
            ("arrow.triangle.branch", L10n.Chat.age3Transition, L10n.Chat.age3Prompt),
            ("waveform", L10n.Chat.speech, L10n.Chat.speechPrompt)
        ]

        // Add core prompts, skipping duplicates based on context already added
        for core in corePrompts {
            // Skip "My RC" if we already added a personalized RC prompt
            if core.1 == L10n.Chat.myRC && userRC != nil { continue }
            // Skip "Find Providers" if we already added a localized one
            if core.1 == L10n.Chat.findProviders && userZip != nil { continue }

            prompts.append(core)
        }

        // Limit to 8 prompts for UI
        return Array(prompts.prefix(8))
    }

    // Count of remembered items for display
    private var memoryItemCount: Int {
        var count = 0
        if userMemory.context.childAge != nil { count += 1 }
        if userMemory.context.childName != nil { count += 1 }
        count += userMemory.context.diagnoses.count
        count += userMemory.context.therapyInterests.count
        if userMemory.context.regionalCenter != nil { count += 1 }
        if userMemory.context.insuranceType != nil { count += 1 }
        if userMemory.context.zipCode != nil { count += 1 }
        return count
    }

    /// User bubbles cap at 78% of the measured message column rather than the
    /// screen, so they track window resizes; uncapped until the first measurement
    private var maxUserBubbleWidth: CGFloat {
        messageColumnWidth > 0 ? messageColumnWidth * 0.78 : .infinity
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Quick prompts capsules; hidden while the welcome card carries suggestions
                if !llmService.messages.isEmpty {
                    PromptCapsulesBar(prompts: quickPrompts) { prompt in
                        sendMessage(prompt)
                    }
                    .readableContentWidth()
                }

                // Messages
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 16) {
                            // Welcome message
                            if llmService.messages.isEmpty {
                                WelcomeCard(onSuggestionTap: { suggestion in
                                    sendMessage(suggestion)
                                })
                                .padding(.top, 20)
                            }

                            ForEach(llmService.messages) { message in
                                MessageBubble(
                                    message: message,
                                    onLike: {
                                        Haptics.tap()
                                        llmService.setFeedback(message.id, feedback: .liked)
                                    },
                                    onDislike: {
                                        Haptics.tap()
                                        llmService.setFeedback(message.id, feedback: .disliked)
                                    },
                                    onCopy: {
                                        if let text = llmService.copyMessage(message.id) {
                                            UIPasteboard.general.string = text
                                            Haptics.tap()
                                        }
                                    },
                                    onShare: {
                                        Haptics.tap()
                                        exportText = message.content
                                        showingExportSheet = true
                                    },
                                    onSpeak: {
                                        Haptics.tap()
                                        if textToSpeech.isSpeaking {
                                            textToSpeech.stop()
                                        } else {
                                            textToSpeech.speak(message.content)
                                        }
                                    },
                                    isSpeaking: textToSpeech.isSpeaking,
                                    onAction: { action in
                                        handleAction(action)
                                    },
                                    onProviderTap: { provider in
                                        selectedChatProvider = provider
                                    },
                                    maxUserBubbleWidth: maxUserBubbleWidth
                                )
                                .id(message.id)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.bottom, 12)
                        .onGeometryChange(for: CGFloat.self) { proxy in
                            proxy.size.width
                        } action: { width in
                            messageColumnWidth = width
                        }
                        .readableContentWidth()
                    }
                    .defaultScrollAnchor(llmService.messages.isEmpty ? .top : .bottom)
                }

                // Input bar
                ChatInputBar(
                    text: $inputText,
                    isFocused: $isFocused,
                    isLoading: llmService.isLoading,
                    isStreaming: llmService.messages.last?.isStreaming == true,
                    isRecording: speechRecognizer.isRecording,
                    onSend: { sendMessage(inputText) },
                    onCancel: { llmService.cancelStreaming() },
                    onAttachment: { showingAttachmentTypeSheet = true },
                    onMicTap: {
                        Haptics.action()
                        if !speechRecognizer.isRecording {
                            // Capture existing text before starting to record
                            textBeforeRecording = inputText
                        }
                        speechRecognizer.toggleRecording()
                    },
                    showingSourceOptions: $showingSourceOptions,
                    onSourceSelected: { source in
                        switch source {
                        case .photoLibrary: showingImagePicker = true
                        case .camera: showingCamera = true
                        case .files: showingDocumentPicker = true
                        }
                    }
                )
                .onChange(of: speechRecognizer.transcript) { _, newTranscript in
                    // The transcript is cumulative (all speech so far), so we combine
                    // the text that existed before recording with the current transcript
                    if !newTranscript.isEmpty {
                        if textBeforeRecording.isEmpty {
                            inputText = newTranscript
                        } else {
                            // Add space separator if existing text doesn't end with space
                            let separator = textBeforeRecording.hasSuffix(" ") ? "" : " "
                            inputText = textBeforeRecording + separator + newTranscript
                        }
                    }
                }
                .onChange(of: speechRecognizer.isRecording) { _, isRecording in
                    // When recording stops, clear the saved text (transcript is finalized)
                    if !isRecording {
                        textBeforeRecording = ""
                    }
                }
            }
            .background {
                ZStack(alignment: .top) {
                    Color(.systemGroupedBackground)

                    LinearGradient(
                        colors: [Color(hex: "6366F1").opacity(colorScheme == .dark ? 0.18 : 0.08), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 320)
                    .frame(maxHeight: .infinity, alignment: .top)
                }
                .ignoresSafeArea()
            }
            .navigationTitle(L10n.Chat.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                // History button on leading side
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showingHistory = true
                    } label: {
                        Image(systemName: "clock.arrow.circlepath")
                            .foregroundColor(Color(hex: "6366F1"))
                    }
                    .accessibilityLabel("Chat history")
                }

                ToolbarItem(placement: .principal) {
                    HStack(spacing: 7) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [Color(hex: "8B5CF6"), Color(hex: "EC4899")],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )

                        Text(L10n.Chat.title)
                            .font(.system(.headline, design: .rounded).weight(.semibold))
                    }
                }

                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 14) {
                        Menu {
                            if !llmService.messages.isEmpty {
                                Button {
                                    saveCurrentConversation()
                                    Haptics.action()
                                } label: {
                                    Label("Save Chat", systemImage: "square.and.arrow.down")
                                }

                                Button {
                                    // Get regional center from last message if available
                                    let lastRC = llmService.messages.last(where: { $0.regionalCenter != nil })?.regionalCenter
                                    exportText = llmService.exportConversation(
                                        userZipCode: userZipCode ?? appState.userZipCode,
                                        regionalCenter: lastRC
                                    )
                                    showingExportSheet = true
                                } label: {
                                    Label("Share Chat", systemImage: "square.and.arrow.up")
                                }

                                Button {
                                    let lastRC = llmService.messages.last(where: { $0.regionalCenter != nil })?.regionalCenter
                                    let text = llmService.exportConversation(
                                        userZipCode: userZipCode ?? appState.userZipCode,
                                        regionalCenter: lastRC
                                    )
                                    UIPasteboard.general.string = text
                                    Haptics.action()
                                } label: {
                                    Label("Copy All", systemImage: "doc.on.doc")
                                }

                                Divider()

                                Button(role: .destructive) {
                                    showingClearConfirmation = true
                                } label: {
                                    Label(L10n.Chat.clearChat, systemImage: "trash")
                                }
                            }

                            Button {
                                showingRestartSetupConfirmation = true
                            } label: {
                                Label("Restart Welcome Setup", systemImage: "person.text.rectangle")
                            }

                            Toggle(isOn: $llmService.useStreaming) {
                                Label("Streaming Mode", systemImage: "waveform")
                            }

                            Divider()

                            // Memory section
                            if userMemory.context.hasContent {
                                Menu {
                                    Text(userMemory.context.contextSummary)
                                        .font(.caption)

                                    Divider()

                                    Button(role: .destructive) {
                                        userMemory.clearAll()
                                        Haptics.action()
                                    } label: {
                                        Label("Clear Memory", systemImage: "brain")
                                    }
                                } label: {
                                    Label("Memory (\(memoryItemCount))", systemImage: "brain.head.profile")
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
            .sheet(isPresented: $showingHistory) {
                ConversationHistorySheet(
                    history: conversationHistory,
                    onSelect: { conversation in
                        loadConversation(conversation)
                        showingHistory = false
                    }
                )
                .kinddSheet()
            }
            .confirmationDialog(L10n.Chat.clearConfirmTitle, isPresented: $showingClearConfirmation) {
                Button(L10n.Chat.clearChat, role: .destructive) {
                    llmService.clearChat()
                }
                Button(L10n.Common.cancel, role: .cancel) {}
            }
            .confirmationDialog("Restart Welcome Setup?", isPresented: $showingRestartSetupConfirmation) {
                Button("Restart Welcome Setup") {
                    restartWelcomeSetup()
                }
                Button(L10n.Common.cancel, role: .cancel) {}
            } message: {
                Text("Revisit your ZIP code, care context, and app preferences. Saved chats will stay on this device.")
            }
            .sheet(isPresented: $showingExportSheet) {
                ShareSheet(items: [exportText])
            }
            .sheet(item: $selectedChatProvider) { provider in
                ProviderDetailView(provider: provider)
                    .kinddSheet()
            }
            #if !KINDD_PILOT
            // Step 1: Choose what type of document to analyze
            .sheet(isPresented: $showingAttachmentTypeSheet, onDismiss: {
                // Only show source options if user actually selected a type (not cancelled)
                if typeWasSelected {
                    typeWasSelected = false  // Reset flag
                    showingSourceOptions = true
                }
            }) {
                AttachmentTypeSheet(onTypeSelected: { type in
                    pendingAnalysisType = type
                    typeWasSelected = true  // Mark that a type was selected
                })
                .kinddSheet()
            }
            // Step 2 (Choose Source) is anchored to the + button inside ChatInputBar
            .sheet(isPresented: $showingImagePicker) {
                ImagePicker(image: $selectedImage, sourceType: .photoLibrary)
            }
            .fullScreenCover(isPresented: $showingCamera) {
                ImagePicker(image: $selectedImage, sourceType: .camera)
            }
            .onChange(of: selectedImage) { _, newImage in
                if newImage != nil {
                    // Directly analyze with pre-selected type - no need for second sheet
                    analyzeSelectedImage(type: pendingAnalysisType)
                }
            }
            .sheet(isPresented: $showingDocumentPicker) {
                // Capture analysis type at the moment picker is shown to avoid race condition
                let capturedType = pendingAnalysisType
                DocumentPicker { data, fileExtension in
                    // Handle different file types
                    if let image = UIImage(data: data),
                       let imageData = image.jpegData(compressionQuality: 0.8) {
                        // It's an image - analyze directly with captured type
                        Task {
                            await llmService.analyzeImage(imageData, type: capturedType)
                        }
                    } else {
                        // It's a document (PDF, Word, etc.) - use document analysis endpoint
                        Task {
                            await llmService.analyzeDocument(data, fileType: fileExtension)
                        }
                    }
                }
            }
            #endif
            .onAppear {
                // Skip location and other permission/side-effect work in previews
                guard !PreviewEnv.isPreview else { return }
                fetchUserZipCode()
                if let prompt = initialPrompt, !didSendInitialPrompt {
                    didSendInitialPrompt = true
                    sendMessage(prompt)
                }
            }
            .onChange(of: locationService.currentLocation) { _, location in
                // Skip reacting to location updates in previews
                guard !PreviewEnv.isPreview else { return }
                if let location = location {
                    Task {
                        await updateZipCodeFromLocation(location)
                    }
                }
            }
        }
    }

    private func restartWelcomeSetup() {
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            appState.resetOnboarding()
        }
    }

    private func fetchUserZipCode() {
        // Use saved ZIP if available
        if let savedZip = appState.userZipCode {
            userZipCode = savedZip
            return
        }

        // Request location to get ZIP
        if locationService.hasLocationPermission {
            locationService.requestLocation()
        } else if locationService.shouldRequestPermission {
            locationService.requestPermission()
        }
    }

    private func updateZipCodeFromLocation(_ location: CLLocation) async {
        do {
            let zip = try await locationService.getZipCode(for: location.coordinate)
            userZipCode = zip
            appState.saveUserContext(zipCode: zip)
            print("Got user ZIP from location: \(zip)")
        } catch {
            print("Failed to get ZIP from location: \(error)")
        }
    }

    private func handleAction(_ action: ChatAction) {
        switch action {
        case .searchProviders(let therapyType):
            // Set filter and navigate to provider list
            if let type = therapyType {
                appState.searchFilters.therapyTypes = [type + " therapy"]
            }
            appState.navigateToBrowse()
            // Dismiss chat sheet if presented as sheet

        case .viewMap(let zipCode):
            if let zip = zipCode {
                appState.saveUserContext(zipCode: zip)
            }
            appState.navigateToMap()

        case .viewRegionalCenters:
            appState.navigateToRegions()

        case .viewProviderList:
            appState.navigateToBrowse()

        case .callPhone(let number):
            let cleanNumber = number.replacingOccurrences(of: "[^0-9]", with: "", options: .regularExpression)
            if let url = URL(string: "tel:\(cleanNumber)") {
                UIApplication.shared.open(url)
            }

        case .openWebsite(let urlString):
            if let url = URL(string: urlString) {
                UIApplication.shared.open(url)
            }

        case .getDirections(let address):
            // Open in Apple Maps
            let encodedAddress = address.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
            if let url = URL(string: "maps://?daddr=\(encodedAddress)") {
                UIApplication.shared.open(url)
            }

        case .showProvidersOnMap(let providers):
            appState.showProvidersOnMap(providers)
            dismiss()

        case .showProviderOnMap(let name):
            appState.showProviderOnMap(named: name)
            dismiss()
        }
    }

    // MARK: - Conversation History

    private func saveCurrentConversation() {
        let messages = llmService.messages.map { msg in
            (role: msg.role.rawValue, content: msg.content, timestamp: msg.timestamp)
        }
        conversationHistory.saveConversation(messages: messages, existingId: currentConversationId)

        // Set current ID if this is a new save
        if currentConversationId == nil && !conversationHistory.conversations.isEmpty {
            currentConversationId = conversationHistory.conversations.first?.id
        }
    }

    private func loadConversation(_ conversation: SavedConversation) {
        // Clear current chat
        llmService.clearChat()

        // Load messages from saved conversation
        for msg in conversation.messages {
            guard let role = ChatMessage.MessageRole(rawValue: msg.role) else { continue }
            llmService.addRestoredMessage(role: role, content: msg.content, timestamp: msg.timestamp)
        }

        // Set current conversation ID
        currentConversationId = conversation.id
    }

    private func sendMessage(_ text: String) {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }

        // Haptic feedback on send
        Haptics.action()

        // Stop TTS if speaking
        if textToSpeech.isSpeaking {
            textToSpeech.stop()
        }

        // Stop recording if active
        if speechRecognizer.isRecording {
            speechRecognizer.stopRecording()
        }

        inputText = ""
        isFocused = false

        // Extract context from user message for memory
        userMemory.extractContextFromMessage(query)

        // Build context from app state - prioritize local userZipCode from location
        let effectiveZip = userZipCode ?? appState.userZipCode ?? userMemory.context.zipCode
        print("Sending query with ZIP: \(effectiveZip ?? "none")")

        // Merge app state with remembered context
        let childAgeString: String? = {
            if let age = appState.userChildAge {
                return "\(age) years old"
            }
            return userMemory.context.childAge
        }()

        let context = UserContext(
            zipCode: effectiveZip,
            childAge: childAgeString,
            diagnosis: appState.userDiagnosis ?? appState.searchFilters.diagnosis ?? userMemory.context.diagnoses.first,
            insurance: appState.userInsurance ?? appState.searchFilters.insurance ?? userMemory.context.insuranceType,
            currentServices: nil,
            memoryContext: userMemory.llmContextInjection,  // Inject remembered context
            journeyStage: appState.userJourneyStage
        )

        Task {
            await llmService.ask(query, context: context)
        }
    }

    #if !KINDD_PILOT
    // MARK: - Image Analysis

    private func analyzeSelectedImage(type: ImageAnalysisType) {
        guard let image = selectedImage,
              let imageData = image.jpegData(compressionQuality: 0.8) else {
            return
        }

        selectedImage = nil

        Task {
            await llmService.analyzeImage(imageData, type: type)
        }
    }
    #endif
}

#if !KINDD_PILOT
// MARK: - Identifiable Image Wrapper

struct IdentifiableImage: Identifiable {
    let id = UUID()
    let image: UIImage
}

// MARK: - Image Picker

struct ImagePicker: UIViewControllerRepresentable {
    @Binding var image: UIImage?
    let sourceType: UIImagePickerController.SourceType
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = sourceType
        picker.delegate = context.coordinator
        picker.allowsEditing = false
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: ImagePicker

        init(_ parent: ImagePicker) {
            self.parent = parent
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage {
                parent.image = image
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}

// MARK: - Image Analysis Sheet

struct ImageAnalysisSheet: View {
    let image: IdentifiableImage
    let onAnalyze: (ImageAnalysisType) -> Void
    let onCancel: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                // Image preview
                Image(uiImage: image.image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 300)
                    .cornerRadius(16)
                    .shadow(color: .black.opacity(0.1), radius: 8, y: 4)
                    .padding(.horizontal)

                // Analysis type selection
                VStack(alignment: .leading, spacing: 12) {
                    Text("What would you like to analyze?")
                        .font(.headline)
                        .foregroundColor(Color.primary)

                    ForEach(ImageAnalysisType.allCases, id: \.rawValue) { type in
                        AnalysisTypeButton(type: type) {
                            dismiss()
                            onAnalyze(type)
                        }
                    }
                }
                .padding(.horizontal)

                Spacer()
            }
            .padding(.top, 20)
            .navigationTitle("Analyze Image")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") {
                        dismiss()
                        onCancel()
                    }
                }
            }
        }
    }
}

struct AnalysisTypeButton: View {
    let type: ImageAnalysisType
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: type.icon)
                    .font(.system(size: 24))
                    .foregroundColor(Color(hex: "6366F1"))
                    .frame(width: 44, height: 44)
                    .background(Color(hex: "6366F1").opacity(0.15))
                    .cornerRadius(12)

                VStack(alignment: .leading, spacing: 4) {
                    Text(type.title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(Color(uiColor: .label))

                    Text(typeDescription)
                        .font(.caption)
                        .foregroundColor(Color(uiColor: .secondaryLabel))
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .foregroundColor(Color(uiColor: .secondaryLabel))
            }
            .padding(16)
            .background(Color(uiColor: .secondarySystemBackground))
            .cornerRadius(16)
        }
        .buttonStyle(.pressable)
    }

    private var typeDescription: String {
        switch type {
        case .insuranceCard:
            return "Extract plan name, member ID, and coverage info"
        case .document:
            return "Analyze IEP, Regional Center letters, medical reports"
        case .general:
            return "Ask any question about the image"
        }
    }
}

// MARK: - Attachment Type Sheet (Step 1: Choose what to analyze)

struct AttachmentTypeSheet: View {
    let onTypeSelected: (ImageAnalysisType) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Text("What would you like to analyze?")
                    .font(.title3.weight(.semibold))
                    .foregroundColor(Color(uiColor: .label))
                    .padding(.top, 8)

                VStack(spacing: 12) {
                    ForEach(ImageAnalysisType.allCases, id: \.rawValue) { type in
                        AttachmentTypeButton(type: type) {
                            dismiss()
                            onTypeSelected(type)
                        }
                    }
                }
                .padding(.horizontal)

                Spacer()
            }
            .padding(.top, 20)
            .navigationTitle("Add Attachment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") {
                        dismiss()
                    }
                    .foregroundColor(Color(uiColor: .label))
                }
            }
        }
        .presentationDetents([.medium])
    }
}

struct AttachmentTypeButton: View {
    let type: ImageAnalysisType
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 16) {
                Image(systemName: type.icon)
                    .font(.system(size: 24))
                    .foregroundColor(Color(hex: "6366F1"))
                    .frame(width: 50, height: 50)
                    .background(Color(hex: "6366F1").opacity(0.15))
                    .cornerRadius(12)

                VStack(alignment: .leading, spacing: 4) {
                    Text(type.title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(Color(uiColor: .label))

                    Text(typeDescription)
                        .font(.caption)
                        .foregroundColor(Color(uiColor: .secondaryLabel))
                        .lineLimit(2)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .foregroundColor(Color(uiColor: .secondaryLabel))
            }
            .padding(16)
            .background(Color(uiColor: .secondarySystemBackground))
            .cornerRadius(16)
        }
        .buttonStyle(.pressable)
    }

    private var typeDescription: String {
        switch type {
        case .insuranceCard:
            return "Extract plan name, member ID, coverage"
        case .document:
            return "IEP, RC letters, medical reports"
        case .general:
            return "Ask any question about an image"
        }
    }
}
#endif

// MARK: - Welcome Card

struct WelcomeCard: View {
    let onSuggestionTap: (String) -> Void

    let suggestions = [
        "What ABA providers near 90210 accept Medi-Cal?",
        "Which genes have the strongest SFARI evidence for autism?",
        "My child is turning 3, what changes?",
        "How do I get a Regional Center assessment?",
        "What's the difference between OT and PT?"
    ]

    var body: some View {
        VStack(spacing: 24) {
            // Header
            VStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [Color(hex: "8B5CF6"), Color(hex: "EC4899")],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 70, height: 70)

                    Image(systemName: "sparkles")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundColor(.white)
                }

                Text("Ask KiNDD")
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .foregroundColor(Color.primary)

                Text("I can help you find developmental\nservices in Los Angeles County")
                    .font(.subheadline)
                    .foregroundColor(Color.secondary)
                    .multilineTextAlignment(.center)
            }

            // Suggestions
            VStack(alignment: .leading, spacing: 12) {
                Text("Try asking:")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundColor(Color.secondary)
                    .padding(.leading, 4)

                ForEach(suggestions, id: \.self) { suggestion in
                    SuggestionChip(text: suggestion) {
                        onSuggestionTap(suggestion)
                    }
                }
            }
        }
        .padding(24)
        .background(Color(uiColor: .secondarySystemBackground))
        .cornerRadius(20)
    }
}

// MARK: - Chat Provider Card

/// Compact provider card rendered inside assistant messages
struct ChatProviderCard: View {
    let provider: Provider
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 7) {
                Text(provider.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 8) {
                    if let short = provider.regionalCenterShortName {
                        Text(short)
                            .font(.caption2.weight(.bold))
                            .foregroundColor(.regionalCenterColor(for: short))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.regionalCenterColor(for: short).opacity(0.12))
                            .clipShape(Capsule())
                    }

                    if let phone = provider.phone, !phone.isEmpty {
                        HStack(spacing: 3) {
                            Image(systemName: "phone.fill")
                                .font(.system(size: 9))
                            Text(phone)
                                .font(.caption)
                        }
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                    }
                }

                HStack(spacing: 4) {
                    Text("View details")
                        .font(.caption.weight(.semibold))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                }
                .foregroundColor(Theme.indigo)
            }
            .padding(12)
            .frame(width: 232, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Theme.canvas)
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Theme.indigo.opacity(0.15), lineWidth: 1)
            }
        }
        .buttonStyle(.pressable)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens provider details")
    }
}

// MARK: - Suggestion Chip

struct SuggestionChip: View {
    let text: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Image(systemName: "arrow.right.circle.fill")
                    .foregroundColor(Color(hex: "8B5CF6"))

                Text(text)
                    .font(.subheadline)
                    .foregroundColor(Color(uiColor: .label))
                    .multilineTextAlignment(.leading)

                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(Color(uiColor: .systemBackground))
            .cornerRadius(12)
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color(uiColor: .separator), lineWidth: 0.5)
            )
        }
        .buttonStyle(.pressableCard)
    }
}

// MARK: - In-App Action Links

enum ChatAction: Identifiable {
    case searchProviders(therapyType: String?)
    case viewMap(zipCode: String?)
    case viewRegionalCenters
    case viewProviderList
    case callPhone(number: String)
    case openWebsite(url: String)
    case getDirections(address: String)
    case showProvidersOnMap(providers: [Provider])
    case showProviderOnMap(name: String)

    var id: String {
        switch self {
        case .searchProviders(let type): return "search_\(type ?? "all")"
        case .viewMap(let zip): return "map_\(zip ?? "current")"
        case .viewRegionalCenters: return "rc"
        case .viewProviderList: return "list"
        case .callPhone(let num): return "call_\(num)"
        case .openWebsite(let url): return "web_\(url)"
        case .getDirections(let addr): return "dir_\(addr)"
        case .showProvidersOnMap(let providers):
            return "show_map_\(providers.map(\.id.uuidString).joined(separator: "_"))"
        case .showProviderOnMap(let name): return "show_map_\(name)"
        }
    }

    var icon: String {
        switch self {
        case .searchProviders: return "magnifyingglass"
        case .viewMap: return "map"
        case .viewRegionalCenters: return "building.2"
        case .viewProviderList: return "list.bullet"
        case .callPhone: return "phone"
        case .openWebsite: return "safari"
        case .getDirections: return "arrow.triangle.turn.up.right.diamond"
        case .showProvidersOnMap: return "mappin.and.ellipse"
        case .showProviderOnMap: return "mappin.and.ellipse"
        }
    }

    var label: String {
        switch self {
        case .searchProviders(let type):
            return type != nil ? "Find \(type!) Providers" : "Search Providers"
        case .viewMap(let zip):
            return zip != nil ? "View Map (\(zip!))" : "Open Map"
        case .viewRegionalCenters: return "Regional Centers"
        case .viewProviderList: return "Browse All"
        case .callPhone: return "Call Now"
        case .openWebsite: return "Visit Website"
        case .getDirections: return "Get Directions"
        case .showProvidersOnMap(let providers): return "Show \(providers.count) on Map"
        case .showProviderOnMap: return "Show on Map"
        }
    }
}

struct ChatActionButton: View {
    let action: ChatAction
    let onTap: (ChatAction) -> Void

    var body: some View {
        Button {
            Haptics.tap()
            onTap(action)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: action.icon)
                    .font(.system(size: 12, weight: .semibold))
                Text(action.label)
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundColor(Color(hex: "6366F1"))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 16)
                    .fill(Color(hex: "EEF2FF"))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(Color(hex: "C7D2FE"), lineWidth: 1)
            )
        }
        .buttonStyle(.pressable)
    }
}

// MARK: - Message Bubble with Actions

struct MessageBubble: View {
    let message: ChatMessage
    var onLike: (() -> Void)?
    var onDislike: (() -> Void)?
    var onCopy: (() -> Void)?
    var onShare: (() -> Void)?
    var onSpeak: (() -> Void)?
    var isSpeaking: Bool = false
    var onAction: ((ChatAction) -> Void)?
    var onProviderTap: ((Provider) -> Void)?
    var maxUserBubbleWidth: CGFloat = .infinity

    @State private var showActions = false
    @State private var showTimestamp = false

    // Detect suggested actions from message content
    private var suggestedActions: [ChatAction] {
        guard message.role == .assistant && !message.isStreaming else { return [] }

        var actions: [ChatAction] = []
        let content = message.content.lowercased()
        let originalContent = message.content
        let sourceQuery = message.sourceQuery?.lowercased() ?? ""
        let isProviderSearchQuestion = isProviderSearchIntent(sourceQuery)
        let referencedProviders = providersDisplayedInResponse(
            message.referencedProviders,
            responseText: originalContent
        )

        if isProviderSearchQuestion && !referencedProviders.isEmpty {
            actions.append(.showProvidersOnMap(providers: referencedProviders))

            if let provider = referencedProviders.first,
               let address = directionsAddress(for: provider),
               asksForDirections(sourceQuery) {
                actions.append(.getDirections(address: address))
            }
        }

        // Detect phone numbers - look for patterns like (XXX) XXX-XXXX or XXX-XXX-XXXX
        if isProviderSearchQuestion,
           asksForContact(sourceQuery),
           let phoneNumber = extractPhoneNumber(from: originalContent) {
            actions.append(.callPhone(number: phoneNumber))
        }

        // Detect addresses - look for street addresses with city/state patterns
        if isProviderSearchQuestion,
           asksForDirections(sourceQuery),
           referencedProviders.isEmpty,
           let address = extractAddress(from: originalContent) {
            actions.append(.getDirections(address: address))
        }

        // Detect therapy type mentions from the user's question, not incidental answer text.
        if isProviderSearchQuestion && (sourceQuery.contains("aba") || sourceQuery.contains("applied behavior")) {
            actions.append(.searchProviders(therapyType: "ABA"))
        }
        if isProviderSearchQuestion && (sourceQuery.contains("speech") || sourceQuery.contains("slp")) {
            actions.append(.searchProviders(therapyType: "Speech"))
        }
        if isProviderSearchQuestion && (sourceQuery.contains("occupational therapy") || sourceQuery.contains(" ot ")) {
            actions.append(.searchProviders(therapyType: "OT"))
        }

        // Detect Regional Center mentions
        if sourceQuery.contains("regional center") && !sourceQuery.contains("which regional center") {
            actions.append(.viewRegionalCenters)
        }

        // Detect map/location suggestions
        if isProviderSearchQuestion && (content.contains("near you") || content.contains("in your area") || content.contains("providers")) {
            if actions.isEmpty {
                actions.append(.viewMap(zipCode: nil))
            }
        }

        // Limit to 4 actions to accommodate phone + directions
        return Array(actions.prefix(4))
    }

    private func isProviderSearchIntent(_ query: String) -> Bool {
        guard !query.isEmpty else { return false }
        let providerTerms = [
            "provider",
            "providers",
            "therapist",
            "therapists",
            "near me",
            "nearby",
            "find",
            "list",
            "search",
            "recommend",
            "recommendation",
            "waitlist",
            "waitlists",
            "accept",
            "insurance",
            "call",
            "phone",
            "contact"
        ]
        return providerTerms.contains { query.contains($0) }
    }

    private func asksForDirections(_ query: String) -> Bool {
        query.contains("direction")
            || query.contains("map")
            || query.contains("address")
            || query.contains("location")
            || query.contains("where is")
            || query.contains("where are")
    }

    private func asksForContact(_ query: String) -> Bool {
        query.contains("phone")
            || query.contains("call")
            || query.contains("contact")
            || query.contains("number")
    }

    private func providersDisplayedInResponse(
        _ providers: [Provider],
        responseText: String
    ) -> [Provider] {
        let normalizedResponse = normalizeForMatching(responseText)

        return providers.filter { provider in
            normalizedResponse.contains(normalizeForMatching(provider.name))
        }
        .prefix(4)
        .map { $0 }
    }

    private func normalizeForMatching(_ value: String) -> String {
        value
            .lowercased()
            .replacingOccurrences(of: #"[^a-z0-9]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func directionsAddress(for provider: Provider) -> String? {
        let address = provider.formattedAddress
            .replacingOccurrences(of: "\n", with: ", ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !address.isEmpty else { return nil }
        return "\(provider.name), \(address)"
    }

    private func extractProviderName(from text: String) -> String? {
        let ignoredLabels = [
            "quick answer",
            "what to watch for",
            "what to do next",
            "local help",
            "sources",
            "fuentes",
            "regional center"
        ]

        let boldPattern = #"\*\*([^*]+)\*\*"#
        if let regex = try? NSRegularExpression(pattern: boldPattern) {
            let matches = regex.matches(
                in: text,
                range: NSRange(text.startIndex..., in: text)
            )

            for match in matches {
                guard let range = Range(match.range(at: 1), in: text) else { continue }
                let candidate = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                let lowercased = candidate.lowercased()

                if ignoredLabels.contains(lowercased) { continue }
                if candidate.split(separator: " ").count > 7 { continue }
                if candidate.rangeOfCharacter(from: .decimalDigits) != nil { continue }

                return candidate
            }
        }

        let providerPattern = #"(?m)(?:^|[•\-]\s*)([A-Z][A-Za-z0-9&'’., ]{2,80}?)(?:\s*\(|\s+-\s+\(?\d{3}|\s+at\s+)"#
        if let regex = try? NSRegularExpression(pattern: providerPattern),
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let range = Range(match.range(at: 1), in: text) {
            return String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        return nil
    }

    // Extract first phone number from text
    private func extractPhoneNumber(from text: String) -> String? {
        // Pattern for US phone numbers: (XXX) XXX-XXXX, XXX-XXX-XXXX, XXX.XXX.XXXX, XXXXXXXXXX
        let patterns = [
            "\\(?\\d{3}\\)?[-.\\s]?\\d{3}[-.\\s]?\\d{4}"
        ]

        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: []),
               let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
               let range = Range(match.range, in: text) {
                return String(text[range])
            }
        }
        return nil
    }

    // Extract address from text - looks for street number + street name + city/CA patterns
    private func extractAddress(from text: String) -> String? {
        // Look for typical address patterns: "1234 Street Name, City, CA" with optional ZIP
        let pattern = "\\d+\\s+[A-Za-z]+(?:\\s+[A-Za-z]+)*(?:,\\s*[A-Za-z\\s]+)?(?:,\\s*CA)?(?:\\s*\\d{5})?"

        if let regex = try? NSRegularExpression(pattern: pattern, options: []),
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let range = Range(match.range, in: text) {
            let address = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            // Only return if it looks like an address (has at least 3 words)
            if address.split(separator: " ").count >= 3 {
                return address
            }
        }
        return nil
    }

    var body: some View {
        HStack(alignment: .top, spacing: 2) {
            if message.role == .user {
                Spacer(minLength: 28)  // Leave room for avatar while letting text use more width
            }

            if message.role == .assistant || message.role == .system {
                // AI Avatar - smaller for more content space
                ZStack {
                    Circle()
                        .fill(
                            message.role == .system
                                ? AnyShapeStyle(Color(hex: "EF4444"))
                                : AnyShapeStyle(LinearGradient(
                                    colors: [Color(hex: "8B5CF6"), Color(hex: "EC4899")],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ))
                        )
                        .frame(width: 22, height: 22)

                    Image(systemName: message.role == .system ? "exclamationmark.triangle" : "sparkles")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.white)
                }
            }

            // Message content
            VStack(alignment: message.role == .user ? .trailing : .leading, spacing: 4) {
                if message.isLoading {
                    TypingIndicator()
                } else if message.isStreaming && message.content.isEmpty {
                    TypingIndicator()
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        // One renderer for streaming and final content: text grows in
                        // place already formatted, with no view swap at finalize
                        MarkdownTextView(
                            content: message.content,
                            isUserMessage: message.role == .user,
                            citations: message.citations
                        )

                        if message.role == .assistant && !message.citations.isEmpty {
                            ResearchSourcesView(citations: message.citations)
                        }

                        // Providers mentioned in the answer become tappable cards
                        if message.role == .assistant, !message.isStreaming, !message.referencedProviders.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 10) {
                                    ForEach(message.referencedProviders) { provider in
                                        ChatProviderCard(provider: provider) {
                                            onProviderTap?(provider)
                                        }
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }

                        // Streaming indicator
                        if message.isStreaming {
                            HStack(spacing: 4) {
                                ProgressView()
                                    .scaleEffect(0.7)
                                Text("Typing...")
                                    .font(.caption2)
                                    .foregroundColor(Color(uiColor: .tertiaryLabel))
                            }
                            .transition(.opacity.combined(with: .scale(scale: 0.8)))
                        }

                        // Suggested action buttons
                        if showActions && !suggestedActions.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(suggestedActions) { action in
                                        ChatActionButton(action: action) { action in
                                            onAction?(action)
                                        }
                                    }
                                }
                            }
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                        }

                        // Actions for assistant messages (not while streaming)
                        if message.role == .assistant && !message.isStreaming && !message.content.isEmpty {
                            MessageActionsBar(
                                feedback: message.feedback,
                                onLike: onLike,
                                onDislike: onDislike,
                                onCopy: onCopy,
                                onShare: onShare,
                                onSpeak: onSpeak,
                                isSpeaking: isSpeaking
                            )
                            .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                    .modifier(MessageBubbleChrome(role: message.role, maxUserWidth: maxUserBubbleWidth))
                }

                if showTimestamp {
                    Text(message.timestamp, style: .time)
                        .font(.caption2)
                        .foregroundColor(Color(uiColor: .tertiaryLabel))
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .frame(
                maxWidth: message.role == .user ? nil : .infinity,
                alignment: message.role == .user ? .trailing : .leading
            )
            .onTapGesture {
                withAnimation(.easeOut(duration: 0.2)) {
                    showTimestamp.toggle()
                }
            }

            if message.role == .user {
                // User Avatar
                ZStack {
                    Circle()
                        .fill(Color(uiColor: .separator))
                        .frame(width: 36, height: 36)

                    Image(systemName: "person.fill")
                        .font(.system(size: 16))
                        .foregroundColor(Color.secondary)
                }
            }

            if message.role != .user {
                Spacer(minLength: 0)
            }
        }
        .onAppear {
            scheduleActionReveal()
        }
        .onChange(of: message.isStreaming) { _, _ in
            scheduleActionReveal()
        }
        .onChange(of: message.content) { _, _ in
            if message.isStreaming {
                showActions = false
            }
        }
    }

    private func scheduleActionReveal() {
        guard message.role == .assistant else { return }
        guard !message.isStreaming else {
            showActions = false
            return
        }

        showActions = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
            guard !message.isStreaming else { return }
            withAnimation(.easeInOut(duration: 0.3)) {
                showActions = true
            }
        }
    }
}

// MARK: - Message Actions Bar

private struct MessageBubbleChrome: ViewModifier {
    let role: ChatMessage.MessageRole
    let maxUserWidth: CGFloat

    func body(content: Content) -> some View {
        if role == .user {
            ViewThatFits(in: .horizontal) {
                padded(content, horizontalPadding: 14)
                    .background(userBubbleBackground)
                    .cornerRadius(18)

                padded(content, horizontalPadding: 14)
                    .frame(maxWidth: maxUserWidth, alignment: .leading)
                    .background(userBubbleBackground)
                    .cornerRadius(18)
            }
            .frame(maxWidth: maxUserWidth, alignment: .trailing)
        } else {
            padded(content, horizontalPadding: 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(Color(uiColor: .secondarySystemGroupedBackground))
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(Color(hex: "8B5CF6").opacity(0.12), lineWidth: 1)
                }
                .shadow(color: Color(hex: "6366F1").opacity(0.05), radius: 10, y: 4)
        }
    }

    private func padded(_ content: Content, horizontalPadding: CGFloat) -> some View {
        content
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, 12)
    }

    private var userBubbleBackground: some ShapeStyle {
        LinearGradient(
            colors: [Color(hex: "6366F1"), Color(hex: "8B5CF6")],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

struct MessageActionsBar: View {
    let feedback: ChatMessage.MessageFeedback?
    var onLike: (() -> Void)?
    var onDislike: (() -> Void)?
    var onCopy: (() -> Void)?
    var onShare: (() -> Void)?
    var onSpeak: (() -> Void)?
    var isSpeaking: Bool = false

    var body: some View {
        HStack(spacing: 16) {
            // Like
            Button {
                onLike?()
            } label: {
                Image(systemName: feedback == .liked ? "hand.thumbsup.fill" : "hand.thumbsup")
                    .font(.system(size: 14))
                    .foregroundColor(feedback == .liked ? Color(hex: "22C55E") : Color(uiColor: .secondaryLabel))
            }
            .accessibilityLabel("Helpful")

            // Dislike
            Button {
                onDislike?()
            } label: {
                Image(systemName: feedback == .disliked ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                    .font(.system(size: 14))
                    .foregroundColor(feedback == .disliked ? Color(hex: "EF4444") : Color(uiColor: .secondaryLabel))
            }
            .accessibilityLabel("Not helpful")

            Divider()
                .frame(height: 16)

            // Speak / Stop speaking
            Button {
                onSpeak?()
            } label: {
                Image(systemName: isSpeaking ? "speaker.wave.2.fill" : "speaker.wave.2")
                    .font(.system(size: 14))
                    .foregroundColor(isSpeaking ? Color(hex: "6366F1") : Color(uiColor: .secondaryLabel))
            }
            .accessibilityLabel(isSpeaking ? "Stop reading aloud" : "Read aloud")

            // Copy
            Button {
                onCopy?()
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 14))
                    .foregroundColor(Color(uiColor: .secondaryLabel))
            }
            .accessibilityLabel("Copy answer")

            // Share
            Button {
                onShare?()
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 14))
                    .foregroundColor(Color(uiColor: .secondaryLabel))
            }
            .accessibilityLabel("Share answer")

            Spacer()
        }
        .padding(.top, 8)
    }
}

// MARK: - Research Sources

struct ResearchSourcesView: View {
    let citations: [ResearchCitation]
    @State private var isExpanded = false

    private var displayCitations: [ResearchCitation] {
        Array(citations.prefix(6))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
                .padding(.top, 4)

            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Color(hex: "4F46E5"))

                    VStack(alignment: .leading, spacing: 2) {
                        Text("References")
                            .font(.caption)
                            .fontWeight(.semibold)
                            .foregroundColor(Color(uiColor: .secondaryLabel))

                        Text(isExpanded ? "Tap a source to open it" : "\(citations.count) cited sources")
                            .font(.caption2)
                            .foregroundColor(Color(uiColor: .tertiaryLabel))
                    }

                    Spacer()

                    Text("\(citations.count)")
                        .font(.caption2)
                        .fontWeight(.bold)
                        .foregroundColor(Color(hex: "4338CA"))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color(hex: "EEF2FF")))

                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(Color(uiColor: .tertiaryLabel))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)

            if isExpanded {
                VStack(spacing: 8) {
                    ForEach(displayCitations) { citation in
                        ResearchCitationCard(citation: citation)
                    }
                }

                if citations.count > displayCitations.count {
                    Text("+ \(citations.count - displayCitations.count) more sources in full response")
                        .font(.caption2)
                        .foregroundColor(Color(uiColor: .secondaryLabel))
                        .padding(.top, 2)
                }
            }
        }
        .padding(.top, 4)
    }
}

struct ResearchCitationCard: View {
    let citation: ResearchCitation

    private var sourceURL: URL? {
        URL(string: citation.url)
    }

    private var evidenceLabel: String {
        citation.evidenceType?
            .replacingOccurrences(of: "_", with: " ")
            .capitalized ?? "Research"
    }

    private var citationIDText: String? {
        guard let ids = citation.ids, !ids.isEmpty else { return nil }
        let preferredKeys = ["PMID", "DOI", "NCT", "NIH_PROJECT", "SFARI_GENE", "ENSEMBL", "URL"]
        let parts = preferredKeys.compactMap { key -> String? in
            guard let value = ids[key], !value.isEmpty else { return nil }
            return "\(key): \(value)"
        }
        return parts.isEmpty ? nil : parts.prefix(2).joined(separator: "  •  ")
    }

    var body: some View {
        Group {
            if let sourceURL {
                Link(destination: sourceURL) {
                    cardContent
                }
            } else {
                cardContent
            }
        }
        .buttonStyle(.pressable)
    }

    private var cardContent: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(citation.displayLabel)
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [Color(hex: "6366F1"), Color(hex: "8B5CF6")],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )

            VStack(alignment: .leading, spacing: 6) {
                Text(citation.title)
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundColor(Color(uiColor: .label))
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)

                HStack(spacing: 6) {
                    Label(evidenceLabel, systemImage: "checkmark.seal")
                        .font(.caption2)
                        .foregroundColor(Color(hex: "4338CA"))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color(hex: "F5F3FF")))

                    if let year = citation.publishedYear {
                        Text("• \(year)")
                            .font(.caption2)
                            .foregroundColor(Color(uiColor: .secondaryLabel))
                    }
                }

                if let citationIDText {
                    Text(citationIDText)
                        .font(.caption2)
                        .foregroundColor(Color(uiColor: .secondaryLabel))
                        .lineLimit(2)
                }

                if !citation.url.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "link")
                            .font(.caption2)
                        Text(citation.url)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .font(.caption2)
                    .foregroundColor(Color(hex: "4338CA"))
                }
            }

            Spacer(minLength: 0)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(uiColor: .systemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color(uiColor: .separator).opacity(0.45), lineWidth: 1)
        )
    }
}

private extension ResearchCitation {
    var displayLabel: String {
        guard label.hasPrefix("S") else { return label }
        return String(label.dropFirst())
    }

    var inlineLabel: String {
        "\(sourceShortName) + \(displayLabel)"
    }

    private var sourceShortName: String {
        switch source?.lowercased() {
        case "sfari_gene":
            return "SFARI"
        case "public_literature":
            return "Medline"
        case "clinical_trial":
            return "Trial"
        case "nih_grants":
            return "NIH"
        case "public_web":
            return "Web"
        case "controlled_metadata":
            return "Metadata"
        default:
            if let prefix = title.split(separator: ":").first, !prefix.isEmpty {
                return String(String(prefix).prefix(18)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return "Source"
        }
    }
}

// MARK: - Typing Indicator

struct TypingIndicator: View {
    @State private var animating = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3) { index in
                Circle()
                    .fill(Color(uiColor: .tertiaryLabel))
                    .frame(width: 8, height: 8)
                    // Reduce Motion keeps a gentle opacity pulse instead of the scale bounce
                    .scaleEffect(reduceMotion ? 1.0 : (animating ? 1.0 : 0.5))
                    .opacity(reduceMotion ? (animating ? 1.0 : 0.4) : 1.0)
                    .animation(
                        Animation.easeInOut(duration: 0.5)
                            .repeatForever()
                            .delay(Double(index) * 0.15),
                        value: animating
                    )
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .background(Color(uiColor: .tertiarySystemBackground))
        .cornerRadius(18)
        .onAppear {
            animating = true
        }
    }
}

// MARK: - Chat Input Bar

/// Where an attachment comes from (step 2 of the attachment flow)
enum AttachmentSource {
    case photoLibrary
    case camera
    case files
}

struct ChatInputBar: View {
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding
    let isLoading: Bool
    let isStreaming: Bool
    var isRecording: Bool = false
    let onSend: () -> Void
    let onCancel: () -> Void
    var onAttachment: (() -> Void)?
    var onMicTap: (() -> Void)?
    var showingSourceOptions: Binding<Bool> = .constant(false)
    var onSourceSelected: ((AttachmentSource) -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            Divider()

            HStack(spacing: 8) {
                #if !KINDD_PILOT
                // Attachment button - opens type selection first
                if let onAttachment = onAttachment {
                    Button(action: onAttachment) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 28))
                            .foregroundColor(isLoading || isRecording ? Color(uiColor: .secondaryLabel) : Color(hex: "6366F1"))
                    }
                    .disabled(isLoading || isStreaming || isRecording)
                    // Anchored here so iOS 26 presents the source menu from the
                    // + button instead of floating it over the chat header
                    .confirmationDialog("Choose Source", isPresented: showingSourceOptions) {
                        Button("Photo Library") { onSourceSelected?(.photoLibrary) }
                        Button("Take Photo") { onSourceSelected?(.camera) }
                        Button("Choose File") { onSourceSelected?(.files) }
                        Button("Cancel", role: .cancel) {}
                    }
                }
                #endif

                // Text field with microphone button
                HStack(spacing: 8) {
                    TextField("Ask about services...", text: $text, axis: .vertical)
                        .focused(isFocused)
                        .lineLimit(1...5)
                        .padding(.leading, 16)
                        .padding(.vertical, 12)
                        .foregroundColor(Color(uiColor: .label))
                        .disabled(isStreaming || isRecording)

                    // Microphone button (inside text field area)
                    if let onMicTap = onMicTap {
                        Button(action: onMicTap) {
                            Image(systemName: isRecording ? "mic.fill" : "mic")
                                .font(.system(size: 18))
                                .foregroundColor(isRecording ? Color(hex: "EF4444") : Color(hex: "6366F1"))
                                .frame(width: 32, height: 32)
                                .background(
                                    Circle()
                                        .fill(isRecording ? Color(hex: "EF4444").opacity(0.15) : Color(hex: "6366F1").opacity(0.1))
                                )
                                .scaleEffect(isRecording && !reduceMotion ? 1.1 : 1.0)
                                .animation(reduceMotion ? nil : .easeInOut(duration: 0.5).repeatForever(autoreverses: true), value: isRecording)
                        }
                        .disabled(isLoading || isStreaming)
                        .padding(.trailing, 8)
                    }
                }
                .background(Color(uiColor: .secondarySystemBackground))
                .cornerRadius(24)
                .overlay(
                    RoundedRectangle(cornerRadius: 24)
                        .stroke(isRecording ? Color(hex: "EF4444") : Color.clear, lineWidth: 2)
                )

                // Send/Cancel button
                Button(action: isStreaming ? onCancel : onSend) {
                    ZStack {
                        Circle()
                            .fill(
                                isStreaming
                                    ? AnyShapeStyle(Color(hex: "EF4444"))
                                    : (text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isLoading
                                        ? AnyShapeStyle(Color(uiColor: .quaternaryLabel))
                                        : AnyShapeStyle(LinearGradient(
                                            colors: [Color(hex: "6366F1"), Color(hex: "8B5CF6")],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )))
                            )
                            .frame(width: 44, height: 44)

                        if isLoading && !isStreaming {
                            ProgressView()
                                .tint(.white)
                        } else if isStreaming {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(.white)
                        } else {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundColor(
                                    text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                        ? Color(uiColor: .secondaryLabel)
                                        : .white
                                )
                        }
                    }
                }
                .disabled(!isStreaming && (text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isLoading))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .readableContentWidth()
            .background(Color(uiColor: .systemBackground))
        }
    }
}

// MARK: - Prompt Capsules Bar

struct PromptCapsulesBar: View {
    let prompts: [(String, String, String)]  // (SF Symbol, label, full prompt)
    let onTap: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(prompts, id: \.1) { icon, label, prompt in
                    PromptCapsule(icon: icon, label: label) {
                        Haptics.tap()
                        onTap(prompt)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }
}

struct PromptCapsule: View {
    let icon: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 14))
                    .foregroundColor(Color(hex: "6366F1"))
                Text(label)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(Color(hex: "475569"))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                Capsule()
                    .fill(Color.white)
                    .shadow(color: Color.black.opacity(0.08), radius: 3, y: 1)
            )
            .overlay(
                Capsule()
                    .strokeBorder(Color(uiColor: .separator), lineWidth: 1)
            )
        }
        .buttonStyle(.pressable)
    }
}

// MARK: - Markdown Text View with Clickable Links

struct MarkdownTextView: View {
    let content: String
    let isUserMessage: Bool
    var citations: [ResearchCitation] = []

    var body: some View {
        if isUserMessage {
            messageText(content, font: .body, foregroundColor: .white)
        } else {
            let sections = splitSourcesSection(from: content)

            VStack(alignment: .leading, spacing: 12) {
                assistantMarkdown(sections.main)

                if !sections.sources.isEmpty {
                    sourcesBlock(sections.sources)
                }
            }
        }
    }

    private func messageText(
        _ text: String,
        font: Font,
        foregroundColor: Color
    ) -> some View {
        Text(parseMarkdown(text))
            .font(chatBodyFont)
            .foregroundColor(foregroundColor)
            .tint(isUserMessage ? .white.opacity(0.9) : Color(hex: "6366F1"))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func assistantMarkdown(_ text: String) -> some View {
        StructuredText(markdown: markdownWithLinkedCitations(text))
            .font(chatBodyFont)
            .foregroundColor(Color(uiColor: .label))
            .tint(Color(hex: "6366F1"))
            .textual.headingStyle(ChatHeadingStyle())
            .textual.inlineStyle(citationInlineStyle)
            .textual.textSelection(.enabled)
            .lineSpacing(2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Conversational heading sizes; the library default scales H1 to 2.35x
    /// body, which reads as a billboard inside a chat bubble
    private struct ChatHeadingStyle: StructuredText.HeadingStyle {
        private static let fontScales: [CGFloat] = [1.22, 1.13, 1.06, 1.0, 1.0, 1.0]

        func makeBody(configuration: Configuration) -> some View {
            let level = min(configuration.headingLevel, 6)

            configuration.label
                .textual.fontScale(Self.fontScales[level - 1])
                .textual.blockSpacing(.fontScaled(top: 1.2, bottom: 0.5))
                .fontWeight(.semibold)
                .fontDesign(.rounded)
                .foregroundStyle(Color(hex: "4338CA"))
        }
    }

    private var chatBodyFont: Font {
        // Text style (not a fixed size) so chat answers honor Dynamic Type
        .callout
    }

    private var citationInlineStyle: InlineStyle {
        InlineStyle.default
            .link(
                .foregroundColor(Color(hex: "4338CA")),
                .fontWeight(.semibold),
                .fontScale(0.68),
                .baselineOffset(4),
                .backgroundColor(Color(hex: "F5F3FF"))
            )
            .strong(.fontWeight(.semibold))
    }

    private func markdownWithLinkedCitations(_ text: String) -> String {
        let citationLinks = Dictionary(
            uniqueKeysWithValues: citations.compactMap { citation -> (String, (url: String, title: String))? in
                guard !citation.url.isEmpty else { return nil }
                return (citation.label, (url: citation.url, title: citation.inlineLabel))
            }
        )
        guard !citationLinks.isEmpty else { return text }

        let pattern = #"\[(S\d+)\]"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }

        let matches = regex.matches(
            in: text,
            range: NSRange(text.startIndex..., in: text)
        )
        guard !matches.isEmpty else { return text }

        var result = text
        for match in matches.reversed() {
            guard let fullRange = Range(match.range(at: 0), in: result),
                  let labelRange = Range(match.range(at: 1), in: result) else {
                continue
            }

            let label = String(result[labelRange])
            guard let citationLink = citationLinks[label] else { continue }
            result.replaceSubrange(fullRange, with: " [\u{00A0}\(citationLink.title)\u{00A0}](\(citationLink.url))")
        }

        return result
    }

    private struct AnswerSection {
        let title: String?
        let lines: [AnswerLine]
    }

    private struct AnswerLine {
        enum Kind {
            case paragraph
            case bullet
        }

        let kind: Kind
        let text: String
    }

    private struct AnswerSectionView: View {
        let section: AnswerSection
        let parseMarkdown: (String) -> AttributedString

        private var titleStyle: (icon: String, color: Color) {
            switch section.title?.lowercased() {
            case "evidence":
                return ("checkmark.seal.fill", Color(hex: "4F46E5"))
            case "interpretation":
                return ("lightbulb.fill", Color(hex: "0891B2"))
            case "limitations":
                return ("exclamationmark.triangle.fill", Color(hex: "D97706"))
            case "sources", "research sources":
                return ("link", Color(hex: "2563EB"))
            default:
                return ("text.alignleft", Color(hex: "8B5CF6"))
            }
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                if let title = section.title, !title.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: titleStyle.icon)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(titleStyle.color)
                            .frame(width: 18)

                        Text(title)
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .foregroundColor(Color(uiColor: .label))
                    }
                    .padding(.top, 2)
                }

                VStack(alignment: .leading, spacing: 7) {
                    ForEach(Array(section.lines.enumerated()), id: \.offset) { _, line in
                        switch line.kind {
                        case .paragraph:
                            Text(parseMarkdown(line.text))
                                .font(.body)
                                .foregroundColor(Color(uiColor: .label))
                                .lineSpacing(2)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        case .bullet:
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Circle()
                                    .fill(titleStyle.color.opacity(0.85))
                                    .frame(width: 5, height: 5)

                                Text(parseMarkdown(line.text))
                                    .font(.body)
                                    .foregroundColor(Color(uiColor: .label))
                                    .lineSpacing(2)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.leading, 2)
                        }
                    }
                }
            }
        }
    }

    private func parseAnswerSections(_ text: String) -> [AnswerSection] {
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }

        var sections: [AnswerSection] = []
        var currentTitle: String?
        var currentLines: [AnswerLine] = []

        func flush() {
            guard currentTitle != nil || !currentLines.isEmpty else { return }
            sections.append(AnswerSection(title: currentTitle, lines: currentLines))
            currentTitle = nil
            currentLines = []
        }

        for rawLine in lines {
            guard !rawLine.isEmpty else { continue }

            if let heading = normalizedHeading(from: rawLine) {
                flush()
                currentTitle = heading
                continue
            }

            if rawLine.hasPrefix("- ") || rawLine.hasPrefix("• ") {
                let bulletText = String(rawLine.dropFirst(2))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                currentLines.append(AnswerLine(kind: .bullet, text: bulletText))
            } else {
                currentLines.append(AnswerLine(kind: .paragraph, text: rawLine))
            }
        }

        flush()
        return sections.isEmpty ? [AnswerSection(title: nil, lines: [AnswerLine(kind: .paragraph, text: text)])] : sections
    }

    private func normalizedHeading(from line: String) -> String? {
        let stripped = line
            .replacingOccurrences(of: #"^#{1,6}\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"^\*\*|\*\*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " :\t"))

        let canonical = stripped.lowercased()
        let knownHeadings = [
            "evidence",
            "interpretation",
            "limitations",
            "quick answer",
            "what this means",
            "what this may mean",
            "what it may suggest",
            "what matters",
            "what to do next",
            "sources"
        ]

        guard knownHeadings.contains(canonical) else { return nil }
        return stripped
    }

    private func sourcesBlock(_ sources: [String]) -> some View {
        let references = sources.map(SourceReference.init(rawValue:))

        return VStack(alignment: .leading, spacing: 10) {
            Divider()
                .padding(.top, 4)

            Text("Sources".uppercased())
                .font(.caption2.weight(.semibold))
                .foregroundColor(Color(uiColor: .secondaryLabel))
                .tracking(0.8)

            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(references.enumerated()), id: \.offset) { _, reference in
                    if let url = reference.url {
                        Link(destination: url) {
                            sourceReferenceRow(reference)
                        }
                        .buttonStyle(.pressable)
                    } else {
                        sourceReferenceRow(reference)
                    }
                }
            }
        }
    }

    private func sourceReferenceRow(_ reference: SourceReference) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "link")
                .font(.caption2.weight(.semibold))
                .foregroundColor(Color(hex: "6366F1"))
                .frame(width: 16, height: 16)

            VStack(alignment: .leading, spacing: 2) {
                Text(reference.title)
                    .font(.caption.weight(.medium))
                    .foregroundColor(Color(uiColor: .secondaryLabel))
                    .fixedSize(horizontal: false, vertical: true)

                if let host = reference.host {
                    Text(host)
                        .font(.caption2)
                        .foregroundColor(Color(uiColor: .tertiaryLabel))
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func splitSourcesSection(from text: String) -> (main: String, sources: [String]) {
        let patterns = [
            "\n**Sources**",
            "\nSources",
            "\n**Fuentes**",
            "\nFuentes"
        ]

        guard let match = patterns.compactMap({ pattern -> Range<String.Index>? in
            text.range(of: pattern, options: [.caseInsensitive])
        }).min(by: { $0.lowerBound < $1.lowerBound }) else {
            return (text, [])
        }

        var main = stripTrailingDivider(from: String(text[..<match.lowerBound]))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let sourcesText = String(text[match.upperBound...])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var sources: [String] = []
        var trailingAnswerLines: [String] = []

        for line in sourcesText.components(separatedBy: .newlines) {
            let cleaned = cleanSourceLine(line)
            guard !cleaned.isEmpty else { continue }

            if isSourceLine(cleaned) {
                sources.append(cleaned)
            } else {
                trailingAnswerLines.append(cleaned)
            }
        }

        if !trailingAnswerLines.isEmpty {
            main = [main, trailingAnswerLines.joined(separator: "\n")]
                .filter { !$0.isEmpty }
                .joined(separator: "\n\n")
        }

        guard !sources.isEmpty else {
            return (main, [])
        }

        return (main, sources)
    }

    private func stripTrailingDivider(from text: String) -> String {
        text.replacingOccurrences(
            of: #"(?m)\n\s*(?:-{3,}|─{3,})\s*$"#,
            with: "",
            options: .regularExpression
        )
    }

    private func isSourceLine(_ line: String) -> Bool {
        let lowercased = line.lowercased()
        if lowercased.contains("http://") || lowercased.contains("https://") {
            return true
        }
        if line.range(of: #"\[[^\]]+\]\([^\)]+\)"#, options: .regularExpression) != nil {
            return true
        }
        return line.range(
            of: #"\b[a-z0-9][a-z0-9-]*(?:\.[a-z0-9][a-z0-9-]*)+\.[a-z]{2,}\b"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
    }

    private func cleanSourceLine(_ line: String) -> String {
        line
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(
                of: #"^[-•]\s*"#,
                with: "",
                options: .regularExpression
            )
    }

    private struct SourceReference {
        let title: String
        let url: URL?
        let host: String?

        init(rawValue: String) {
            let rawValue = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)

            let markdownLinkPattern = #"\[([^\]]+)\]\((https?://[^\s\)]+)\)"#
            if let regex = try? NSRegularExpression(pattern: markdownLinkPattern),
               let match = regex.firstMatch(
                in: rawValue,
                range: NSRange(rawValue.startIndex..., in: rawValue)
               ),
               let titleRange = Range(match.range(at: 1), in: rawValue),
               let urlRange = Range(match.range(at: 2), in: rawValue) {
                let urlString = String(rawValue[urlRange])
                self.title = String(rawValue[titleRange])
                self.url = URL(string: urlString)
                self.host = Self.host(from: self.url)
                return
            }

            let urlPattern = #"(?:https?://)?[a-z0-9][a-z0-9-]*(?:\.[a-z0-9][a-z0-9-]*)+\.[a-z]{2,}(?:/[^\s\)\]\>\"\']*)?"#
            guard let regex = try? NSRegularExpression(pattern: urlPattern),
                  let match = regex.firstMatch(
                    in: rawValue,
                    range: NSRange(rawValue.startIndex..., in: rawValue)
                  ),
                  let urlRange = Range(match.range, in: rawValue) else {
                self.title = rawValue
                self.url = nil
                self.host = nil
                return
            }

            var urlString = String(rawValue[urlRange])
            if !urlString.lowercased().hasPrefix("http") {
                urlString = "https://\(urlString)"
            }
            let titleText = rawValue
                .replacingOccurrences(of: String(rawValue[urlRange]), with: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: " :-\n\t"))

            self.title = titleText.isEmpty ? "Source" : titleText
            self.url = URL(string: urlString)
            self.host = Self.host(from: self.url)
        }

        private static func host(from url: URL?) -> String? {
            url?.host?.replacingOccurrences(of: "www.", with: "")
        }
    }

    private func parseMarkdown(_ text: String) -> AttributedString {
        // Convert asterisk-based markdown to proper formatting
        let processed = processMarkdownSyntax(text)

        // Try to parse as markdown first
        if let attributed = try? AttributedString(markdown: processed, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            var result = attributed
            // Add link styling and phone detection
            addLinkStyling(&result)
            return result
        }

        // Fallback to basic text with link detection
        var result = AttributedString(text)
        addLinkStyling(&result)
        return result
    }

    private func processMarkdownSyntax(_ text: String) -> String {
        var result = text

        // The chat renderer uses inline Markdown, so blockquote callouts would leak as ">".
        let blockquotePattern = #"(?m)^\s*>\s?"#
        if let regex = try? NSRegularExpression(pattern: blockquotePattern) {
            result = regex.stringByReplacingMatches(
                in: result,
                range: NSRange(result.startIndex..., in: result),
                withTemplate: ""
            )
        }

        // Remove markdown headers (## Header -> **Header**)
        // Convert headers to bold text since inline-only markdown can't render headers
        let headerPattern = "^#{1,6}\\s*"
        if let regex = try? NSRegularExpression(pattern: headerPattern, options: .anchorsMatchLines) {
            result = regex.stringByReplacingMatches(
                in: result,
                range: NSRange(result.startIndex..., in: result),
                withTemplate: ""
            )
        }

        // Remove decorative symbols that appear after header markers.

        // Replace horizontal rules (---) with a subtle divider line
        // Match --- on its own line (with optional whitespace)
        let hrPattern = "^\\s*-{3,}\\s*$"
        if let regex = try? NSRegularExpression(pattern: hrPattern, options: .anchorsMatchLines) {
            result = regex.stringByReplacingMatches(
                in: result,
                range: NSRange(result.startIndex..., in: result),
                withTemplate: "\n─────────────────\n"
            )
        }

        let bulletPattern = #"(?m)^\s*[-•]\s+"#
        if let regex = try? NSRegularExpression(pattern: bulletPattern) {
            result = regex.stringByReplacingMatches(
                in: result,
                range: NSRange(result.startIndex..., in: result),
                withTemplate: "• "
            )
        }

        // Clean up code blocks that might not render
        result = result.replacingOccurrences(of: "```", with: "")

        return result
    }

    private func addLinkStyling(_ attributed: inout AttributedString) {
        let plainString = String(attributed.characters)

        // Detect URLs
        let urlPattern = #"https?://[^\s\)\]\>\"\']+"#
        if let regex = try? NSRegularExpression(pattern: urlPattern, options: []) {
            let range = NSRange(plainString.startIndex..., in: plainString)
            let matches = regex.matches(in: plainString, options: [], range: range)

            for match in matches.reversed() {
                if let stringRange = Range(match.range, in: plainString),
                   let attributedRange = Range(stringRange, in: attributed),
                   let url = URL(string: String(plainString[stringRange])) {
                    attributed[attributedRange].link = url
                    attributed[attributedRange].underlineStyle = .single
                }
            }
        }

        // Detect phone numbers
        let phonePattern = #"\(?\d{3}\)?[-.\s]?\d{3}[-.\s]?\d{4}"#
        if let regex = try? NSRegularExpression(pattern: phonePattern, options: []) {
            let range = NSRange(plainString.startIndex..., in: plainString)
            let matches = regex.matches(in: plainString, options: [], range: range)

            for match in matches.reversed() {
                if let stringRange = Range(match.range, in: plainString),
                   let attributedRange = Range(stringRange, in: attributed) {
                    let phoneNumber = String(plainString[stringRange]).replacingOccurrences(of: "[^0-9]", with: "", options: .regularExpression)
                    if let url = URL(string: "tel:\(phoneNumber)") {
                        attributed[attributedRange].link = url
                        attributed[attributedRange].underlineStyle = .single
                        attributed[attributedRange].foregroundColor = isUserMessage ? .white : UIColor(Color(hex: "22C55E"))
                    }
                }
            }
        }
    }
}

#if !KINDD_PILOT
// MARK: - Document Picker

import UniformTypeIdentifiers

struct DocumentPicker: UIViewControllerRepresentable {
    let onDocumentPicked: (Data, String) -> Void  // (data, fileExtension)

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        // Support images, PDFs, and common document types
        var supportedTypes: [UTType] = [
            .image, .pdf, .jpeg, .png, .heic, .gif, .webP,
            .plainText, .rtf
        ]
        // Add Word document types if available
        if let docx = UTType("org.openxmlformats.wordprocessingml.document") {
            supportedTypes.append(docx)
        }
        if let doc = UTType("com.microsoft.word.doc") {
            supportedTypes.append(doc)
        }

        let picker = UIDocumentPickerViewController(forOpeningContentTypes: supportedTypes)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onDocumentPicked: onDocumentPicked)
    }

    class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onDocumentPicked: (Data, String) -> Void

        init(onDocumentPicked: @escaping (Data, String) -> Void) {
            self.onDocumentPicked = onDocumentPicked
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let url = urls.first else { return }

            // Access the security-scoped resource
            guard url.startAccessingSecurityScopedResource() else { return }
            defer { url.stopAccessingSecurityScopedResource() }

            do {
                let data = try Data(contentsOf: url)
                let fileExtension = url.pathExtension.lowercased()
                onDocumentPicked(data, fileExtension)
            } catch {
                print("Error reading document: \(error)")
            }
            // Note: UIDocumentPickerViewController auto-dismisses after picking/cancelling
        }

        // Note: documentPickerWasCancelled is called after auto-dismiss, no action needed
    }
}
#endif

// Note: ShareSheet is defined in ContentView.swift

// MARK: - Conversation History Sheet

struct ConversationHistorySheet: View {
    @ObservedObject var history: ConversationHistory
    let onSelect: (SavedConversation) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var showingClearConfirmation = false

    var body: some View {
        NavigationStack {
            Group {
                if history.conversations.isEmpty {
                    VStack(spacing: 16) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 48))
                            .foregroundColor(Color(uiColor: .tertiaryLabel))

                        Text("No Saved Conversations")
                            .font(.headline)
                            .foregroundColor(Color(uiColor: .secondaryLabel))

                        Text("Save a conversation using the menu\nto see it here.")
                            .font(.subheadline)
                            .foregroundColor(Color(uiColor: .tertiaryLabel))
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(history.conversations) { conversation in
                            ConversationRow(conversation: conversation)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    Haptics.tap()
                                    onSelect(conversation)
                                }
                        }
                        .onDelete { indexSet in
                            for index in indexSet {
                                history.deleteConversation(id: history.conversations[index].id)
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("Chat History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") {
                        dismiss()
                    }
                }

                if !history.conversations.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(role: .destructive) {
                            showingClearConfirmation = true
                        } label: {
                            Image(systemName: "trash")
                                .foregroundColor(.red)
                        }
                    }
                }
            }
            .confirmationDialog("Clear All History?", isPresented: $showingClearConfirmation) {
                Button("Clear All", role: .destructive) {
                    history.clearAll()
                }
            } message: {
                Text("This will delete all saved conversations. This action cannot be undone.")
            }
        }
    }
}

struct ConversationRow: View {
    let conversation: SavedConversation

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(conversation.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Color(uiColor: .label))
                    .lineLimit(1)

                Spacer()

                Text(ConversationHistory.formatDate(conversation.updatedAt))
                    .font(.caption)
                    .foregroundColor(Color(uiColor: .tertiaryLabel))
            }

            Text(conversation.preview)
                .font(.subheadline)
                .foregroundColor(Color(uiColor: .secondaryLabel))
                .lineLimit(2)

            Text("\(conversation.messages.count) messages")
                .font(.caption2)
                .foregroundColor(Color(uiColor: .tertiaryLabel))
        }
        .padding(.vertical, 4)
    }
}

#Preview {
    ChatView()
        .environmentObject(AppState.preview())
}
