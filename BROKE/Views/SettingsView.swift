//
//  SettingsView.swift
//  BROKE
//

import PhotosUI
import SwiftUI

struct SettingsView: View {
    @StateObject private var viewModel = SettingsViewModel()
    @EnvironmentObject var transactionStore: TransactionStore
    @EnvironmentObject var cardStore: CardStore
    @EnvironmentObject var theme: ThemeManager
    @EnvironmentObject var feedback: FeedbackCenter
    @EnvironmentObject var geminiCredit: GeminiCreditStore
    @AppStorage("userName") private var userName: String = ""
    @State private var isRequestingAccess = false
    @State private var isImportingFile = false
    @State private var isShowingCardSettings = false
    @State private var isShowingPromoReview = false
    @State private var isShowingTopUp = false
    @State private var isShowingCosts = false
    @State private var exportedFileURL: URL?
    @State private var isShareSheetPresented = false
    @State private var photoStatus: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Namespace private var ns

    private var dateFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }

    private var photoAllowed: Bool { photoStatus == .authorized || photoStatus == .limited }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                profile
                themeSection
                scanningSection
                cardsSection
                creditSection
                dataSection
                Text("BROKE \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
                    .font(.jakarta(12))
                    .foregroundStyle(theme.muted)
                    .padding(.top, 4)
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 110)
        }
        .background(theme.bg.ignoresSafeArea())
        .onAppear {
            viewModel.fetchQuota()
            photoStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        }
        .smoothSheet(isPresented: $isRequestingAccess, source: "photo", in: ns, onDismiss: {
            withMotion { photoStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite) }
        }) {
            RequestPhotoAccessView()
        }
        .smoothSheet(isPresented: $isShareSheetPresented, source: "export", in: ns, detents: [.medium, .large], onDismiss: {
            exportedFileURL = nil
        }) {
            if let url = exportedFileURL {
                ShareSheet(activityItems: [url])
            }
        }
        .fileImporter(
            isPresented: $isImportingFile,
            allowedContentTypes: [.commaSeparatedText, .plainText],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case let .success(urls):
                if let url = urls.first {
                    viewModel.importCSV(from: url, into: transactionStore, cardStore: cardStore)
                }
            case let .failure(error):
                viewModel.errorMessage = "File selection failed: \(error.localizedDescription)"
            }
        }
        .motion(Motion.spring, value: viewModel.isImporting)
        .motion(Motion.spring, value: viewModel.importMessage)
        .motion(Motion.spring, value: viewModel.errorMessage)
    }

    // MARK: - Sections

    private var profile: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle().fill(theme.core)
                if theme.hasMascot {
                    MascotView(size: 66, mood: .happy)
                } else {
                    Text(String(userName.first ?? "B").uppercased())
                        .font(.jakarta(32, .heavy))
                        .foregroundStyle(theme.ink)
                }
            }
            .frame(width: 84, height: 84)
            .padding(5)
            .background(Circle().fill(theme.shell))
            .overlay(Circle().strokeBorder(theme.ring, lineWidth: 1))
            Text(userName.isEmpty ? "Me" : userName)
                .font(.jakarta(24, .heavy))
                .tracking(-0.7)
                .foregroundStyle(theme.ink)
            Eyebrow("\(transactionStore.getAllTransactions().count.formattedWithSeparator) transactions")
        }
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    private var themeSection: some View {
        BezelShell(title: "Theme") {
            VStack(spacing: 5) {
                HStack(spacing: 5) {
                    ForEach(ThemeCharacter.allCases, id: \.self) { option in
                        themeCard(option)
                    }
                }
                PillSegmented(selection: Binding(
                    get: { theme.appearance },
                    set: { mode in withWindowCrossfade { theme.appearance = mode } }
                ), options: [(.light, "Light"), (.dark, "Dark"), (.system, "System")])
                .disabled(theme.character == .normal)
                .opacity(theme.character == .normal ? 0.4 : 1)
                if theme.character == .normal {
                    Text("Normal is always dark")
                        .font(.jakarta(12))
                        .foregroundStyle(theme.muted)
                        .padding(.bottom, 4)
                        .liftTransition()
                }
            }
        }
    }

    private func themeCard(_ option: ThemeCharacter) -> some View {
        let selected = theme.character == option
        let swatch: String = option == .normal ? "111317" : (option == .penguin ? "E3EBF6" : "FAF0D2")
        return Button {
            guard option != theme.character else { return }
            withWindowCrossfade { theme.character = option }
            // The new character greets you, so the old one's line ("Rawr!") never lingers.
            feedback.react(.open(Date()), character: option)
        } label: {
            VStack(spacing: 8) {
                ZStack {
                    Circle().fill(Color(hex: swatch))
                    if option == .normal {
                        Circle().fill(Color(hex: "6E8BFF")).frame(width: 22, height: 22)
                    } else {
                        MascotView(size: 48, mood: .happy, kind: option)
                    }
                }
                .frame(width: 60, height: 60)
                Text(option.rawValue.capitalized)
                    .font(.jakarta(13, .bold))
                    .foregroundStyle(theme.ink)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 10)
            .padding(.bottom, 12)
            .bezelCore()
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 23, style: .continuous).strokeBorder(theme.accent, lineWidth: 2)
                }
            }
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("\(option.rawValue.capitalized) theme")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var scanningSection: some View {
        BezelShell(title: "Slip scanning") {
            VStack(spacing: 0) {
                Button { isRequestingAccess = true } label: {
                    row("Photo access") {
                        Eyebrow(photoAllowed ? "Allowed" : "Not allowed", tone: photoAllowed ? .ok : .warn)
                    }
                }
                .buttonStyle(.plain)
                .matchedTransitionSource(id: "photo", in: ns)
                divider
                row("Scan slips from") {
                    Text("\(viewModel.scanStartDate, formatter: dateFormatter)")
                        .font(.jakarta(14))
                        .foregroundStyle(theme.muted)
                }
                divider
                row("Bank apps watched") {
                    Text("\(PhotoService.albumNames.count) apps").font(.jakarta(14)).foregroundStyle(theme.muted)
                }
                divider
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("QR checks left").font(.jakarta(14, .medium)).foregroundStyle(theme.ink)
                        Text("SlipOK, this month").font(.jakarta(12)).foregroundStyle(theme.muted)
                    }
                    Spacer()
                    if let quota = viewModel.slipOKQuota {
                        Text("\(quota)")
                            .font(.jakarta(22, .heavy))
                            .monospacedDigit()
                            .foregroundStyle(quota < 10 ? theme.danger : theme.ink)
                            .rollingNumber(Double(quota))
                    } else {
                        Text("-").font(.jakarta(22, .heavy)).foregroundStyle(theme.muted)
                    }
                    Button { viewModel.fetchQuota() } label: {
                        ZStack {
                            Circle().fill(theme.pillBg)
                            if viewModel.isLoadingQuota {
                                ProgressView().transition(.opacity)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(theme.ink)
                                    .transition(.opacity)
                            }
                        }
                        .frame(width: 40, height: 40)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                        .motion(Motion.snappy, value: viewModel.isLoadingQuota)
                    }
                    .buttonStyle(PressableStyle())
                    .disabled(viewModel.isLoadingQuota)
                    .accessibilityLabel("Refresh QR checks")
                }
                .frame(minHeight: 60)
                if let error = viewModel.errorMessage {
                    Text(error)
                        .font(.jakarta(12))
                        .foregroundStyle(theme.danger)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.bottom, 10)
                        .liftTransition()
                }
            }
            .padding(.horizontal, 16)
            .bezelCore()
        }
    }

    private var cardsSection: some View {
        BezelShell(title: "บัตรเครดิต") {
            VStack(spacing: 0) {
                Button { isShowingCardSettings = true } label: {
                    row("บัตรเครดิต") {
                        Image(systemName: "chevron.right").font(.jakarta(12, .semibold)).foregroundStyle(theme.muted)
                    }
                }
                .buttonStyle(.plain)
                divider
                // Presented from this tap only: opening it starts a billed Gemini fetch.
                Button { isShowingPromoReview = true } label: {
                    row("อัปเดตโปร") {
                        Image(systemName: "chevron.right").font(.jakarta(12, .semibold)).foregroundStyle(theme.muted)
                    }
                }
                .buttonStyle(.plain)
                if cardStore.approvedRules.isEmpty {
                    Text("ยังไม่มีข้อมูลบัตร · อัปเดตโปร")
                        .font(.jakarta(12)).foregroundStyle(theme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.bottom, 12)
                }
            }
            .padding(.horizontal, 16)
            .bezelCore()
        }
        .sheet(isPresented: $isShowingCardSettings) { CreditCardSettingsView() }
        .sheet(isPresented: $isShowingPromoReview) { PromoReviewView() }
    }

    private var creditSection: some View {
        let low = (geminiCredit.remainingTHB ?? .infinity) < GeminiCreditStore.lowThresholdTHB
        return BezelShell(title: "เครดิต Gemini (ประมาณ)") {
            VStack(spacing: 0) {
                Text(GeminiCreditStore.remainingText(geminiCredit.remainingTHB) + " · " + GeminiCreditStore.runOutText(geminiCredit.projectedRunOutDate()))
                    .font(.jakarta(13, .medium))
                    .foregroundStyle(low ? theme.warnFg : theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
                    .accessibilityIdentifier("geminiCreditSummary")
                divider
                Button { isShowingTopUp = true } label: {
                    row("บันทึกการเติมเงิน") {
                        Image(systemName: "chevron.right").font(.jakarta(12, .semibold)).foregroundStyle(theme.muted)
                    }
                }
                .buttonStyle(.plain)
                divider
                Button { isShowingCosts = true } label: {
                    row("ค่าใช้จ่ายต่อครั้ง") {
                        Image(systemName: "chevron.right").font(.jakarta(12, .semibold)).foregroundStyle(theme.muted)
                    }
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .bezelCore()
        }
        .sheet(isPresented: $isShowingTopUp) { GeminiTopUpSheet() }
        .sheet(isPresented: $isShowingCosts) { GeminiCostSheet() }
    }

    private var dataSection: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button { isImportingFile = true } label: {
                    HStack {
                        Text(viewModel.isImporting ? "Importing…" : "Import CSV")
                            .font(.jakarta(14, .semibold))
                            .contentTransition(.opacity)
                        Spacer(minLength: 4)
                        ZStack {
                            Circle().fill(theme.pillBg)
                            if viewModel.isImporting {
                                ProgressView().transition(.opacity)
                            } else {
                                Image(systemName: "square.and.arrow.down")
                                    .font(.system(size: 15, weight: .medium))
                                    .transition(.opacity)
                            }
                        }
                        .frame(width: 44, height: 44)
                    }
                    .padding(.leading, 18)
                    .padding(.trailing, 5)
                    .frame(height: 54)
                    .foregroundStyle(theme.ink)
                    .background(Capsule().fill(theme.core))
                    .overlay(Capsule().strokeBorder(theme.ring, lineWidth: 1))
                }
                .buttonStyle(PressableStyle())
                .disabled(viewModel.isImporting)

                Button {
                    if let url = viewModel.exportData(store: transactionStore, cardStore: cardStore) {
                        exportedFileURL = url
                        isShareSheetPresented = true
                    }
                } label: {
                    HStack {
                        Text("Export CSV").font(.jakarta(14, .semibold))
                        Spacer(minLength: 4)
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(theme.onAccent)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(theme.accent))
                    }
                    .padding(.leading, 18)
                    .padding(.trailing, 5)
                    .frame(height: 54)
                    .foregroundStyle(theme.bg)
                    .background(Capsule().fill(theme.ink))
                }
                .buttonStyle(PressableStyle())
                .matchedTransitionSource(id: "export", in: ns)
            }
            if let msg = viewModel.importMessage, !viewModel.isImporting {
                Text(msg)
                    .font(.jakarta(13, .medium))
                    .foregroundStyle(theme.okFg)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(theme.okBg))
                    .liftTransition()
            }
        }
    }

    // MARK: - Helpers

    private var divider: some View {
        Rectangle().fill(theme.line).frame(height: 1)
    }

    private func row<Trailing: View>(_ title: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack {
            Text(title).font(.jakarta(14, .medium)).foregroundStyle(theme.ink)
            Spacer()
            trailing()
        }
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}
