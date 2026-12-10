//
//  WelcomeView.swift
//  BROKE
//

import SwiftUI

/// First-launch screen: restore a CSV export from a previous phone, or start with an empty ledger.
struct WelcomeView: View {
    @EnvironmentObject var transactionStore: TransactionStore
    @EnvironmentObject var cardStore: CardStore
    @EnvironmentObject var theme: ThemeManager
    var onFinished: () -> Void

    @State private var isPickingFile = false
    @State private var isImporting = false
    @State private var importResult: CSVImportResult?
    @State private var errorMessage: String?
    private let importService = CSVImportService()

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 40)

            ZStack {
                Circle().fill(theme.core)
                if theme.hasMascot {
                    MascotView(size: 124, mood: importResult == nil ? .happy : .celebrate)
                } else if importResult != nil {
                    Image(systemName: "checkmark")
                        .font(.system(size: 52, weight: .semibold))
                        .foregroundStyle(theme.okFg)
                        .reducibleTransition(.scale(scale: 0.8).combined(with: .opacity))
                } else {
                    Text("฿")
                        .font(.jakarta(64, .heavy))
                        .foregroundStyle(theme.accentText)
                        .transition(.opacity)
                }
            }
            .frame(width: 156, height: 156)
            .padding(6)
            .background(Circle().fill(theme.shell))
            .overlay(Circle().strokeBorder(theme.ring, lineWidth: 1))

            Group {
                if let result = importResult {
                    Eyebrow("Import done", tone: .ok).padding(.top, 32)
                    Text("Imported \(result.added.formattedWithSeparator) transactions")
                        .font(.jakarta(32, .heavy))
                        .tracking(-1.2)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(theme.ink)
                        .padding(.top, 12)
                } else {
                    Eyebrow("Expense tracker").padding(.top, 32)
                    Text("Welcome to BROKE")
                        .font(.jakarta(32, .heavy))
                        .tracking(-1.2)
                        .foregroundStyle(theme.ink)
                        .padding(.top, 12)
                    Text("Restore a CSV export from your previous phone, or start with an empty ledger.")
                        .font(.jakarta(16))
                        .lineSpacing(4)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(theme.muted)
                        .padding(.top, 12)
                        .padding(.horizontal, 8)
                    Text("Works with BROKE and Meow Jod exports.")
                        .font(.jakarta(13))
                        .foregroundStyle(theme.muted)
                        .padding(.top, 8)
                }
            }
            .transition(.opacity)

            if let error = errorMessage {
                BezelCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Eyebrow("Couldn't read the file", tone: .warn)
                        Text(error).font(.jakarta(14)).foregroundStyle(theme.ink)
                    }
                }
                .padding(.top, 24)
                .liftTransition()
            }

            Spacer()

            VStack(spacing: 8) {
                if importResult != nil {
                    IslandButton("Continue", systemImage: "arrow.up.right") { onFinished() }
                } else {
                    IslandButton(isImporting ? "Importing…" : "Import from CSV", systemImage: "square.and.arrow.down", isBusy: isImporting) {
                        isPickingFile = true
                    }
                    if !isImporting {
                        Button { onFinished() } label: {
                            Text("Start fresh")
                                .font(.jakarta(15, .semibold))
                                .foregroundStyle(theme.ink)
                                .frame(maxWidth: .infinity, minHeight: 54)
                                .background(Capsule().fill(theme.pillBg))
                        }
                        .buttonStyle(PressableStyle())
                        .transition(.opacity)
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 32)
        .background(theme.bg.ignoresSafeArea())
        .motion(Motion.spring, value: isImporting)
        .motion(Motion.spring, value: importResult?.added)
        .motion(Motion.spring, value: errorMessage)
        .fileImporter(
            isPresented: $isPickingFile,
            allowedContentTypes: [.commaSeparatedText, .plainText],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case let .success(urls):
                if let url = urls.first { importFile(at: url) }
            case let .failure(error):
                errorMessage = "File selection failed: \(error.localizedDescription)"
            }
        }
    }

    private func importFile(at url: URL) {
        errorMessage = nil
        isImporting = true
        Task {
            do {
                let content = try CSVImportService.readFile(at: url)
                importResult = try await importService.importCSV(content: content, into: transactionStore, cardLookup: { cardStore.card(forLabel: $0, includeInactive: true)?.id })
            } catch {
                errorMessage = error.localizedDescription
            }
            isImporting = false
        }
    }
}

#Preview {
    WelcomeView(onFinished: {})
        .environmentObject(TransactionStore())
        .environmentObject(CardStore())
        .environmentObject(ThemeManager())
}
