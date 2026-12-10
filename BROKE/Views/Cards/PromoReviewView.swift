//
//  PromoReviewView.swift
//  BROKE
//

import SwiftUI
import WebKit

/// Reads the store from the environment and owns the view-model. Presented from a user tap only.
struct PromoReviewView: View {
    @EnvironmentObject var cardStore: CardStore
    var body: some View { PromoReviewContent(cardStore: cardStore) }
}

private struct PromoReviewContent: View {
    @EnvironmentObject var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss
    @StateObject private var vm: PromoReviewViewModel
    @State private var editing: EditTarget?

    private struct EditTarget: Identifiable {
        let rule: CardRule
        let cap: Double?
        var id: UUID { rule.id }
    }

    init(cardStore: CardStore, vm: PromoReviewViewModel? = nil) {
        _vm = StateObject(wrappedValue: vm ?? PromoReviewViewModel(cardStore: cardStore))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    ForEach(vm.activeCards) { card in cardSection(card) }
                }
                .padding(16)
            }
            .background(theme.bg.ignoresSafeArea())
            .navigationTitle("ตรวจโปรโมชั่น")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("เสร็จ") { vm.finish(); dismiss() }
                }
            }
        }
        .task { if vm.states.isEmpty { vm.start() } }
        .sheet(item: $editing) { target in
            CardRuleEditor(rule: target.rule, capTHB: target.cap) { rule, cap in
                vm.update(rule, capTHB: cap)
            }
        }
    }

    @ViewBuilder
    private func cardSection(_ card: CreditCard) -> some View {
        BezelShell {
            VStack(alignment: .leading, spacing: 10) {
                Eyebrow(card.shortName)
                switch vm.states[card.id] ?? .loading {
                case .loading:
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("กำลังค้นหาโปรโมชั่น...").font(.jakarta(13)).foregroundStyle(theme.muted)
                    }
                case .failed(let message):
                    Text(message).font(.jakarta(13)).foregroundStyle(theme.danger)
                    Button("ลองอีกครั้ง") { vm.retry(card.id) }
                        .font(.jakarta(14, .semibold))
                case .loaded(let fetch):
                    loaded(fetch)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .bezelCore()
        }
    }

    @ViewBuilder
    private func loaded(_ fetch: PromoFetch) -> some View {
        if vm.seedsCardFields(fetch) {
            VStack(alignment: .leading, spacing: 2) {
                if let day = fetch.statementDay {
                    Text("วันตัดรอบ: วันที่ \(day)").font(.jakarta(12)).foregroundStyle(theme.muted)
                }
                if let v = fetch.pointValueTHB {
                    Text("มูลค่าแต้ม: \(PromoReviewViewModel.num(v))฿/แต้ม").font(.jakarta(12)).foregroundStyle(theme.muted)
                }
            }
        }
        if fetch.rules.isEmpty {
            Text("ไม่พบโปรโมชั่น").font(.jakarta(13)).foregroundStyle(theme.muted)
        }
        ForEach(fetch.rules) { rule in ruleRow(rule, in: fetch) }
        if !fetch.rules.isEmpty {
            Button("อนุมัติทั้งหมด") { vm.approveAll(fetch.cardId) }
                .font(.jakarta(14, .semibold))
        }
        if !fetch.sources.isEmpty {
            Text("แหล่งที่มา").font(.jakarta(12, .bold)).foregroundStyle(theme.muted)
            ForEach(fetch.sources, id: \.uri) { source in
                if let url = URL(string: source.uri) {
                    Link(source.title, destination: url).font(.jakarta(12)).lineLimit(1)
                }
            }
        }
        if let html = fetch.searchSuggestionsHTML, !html.isEmpty {
            SearchSuggestionsView(html: html).frame(height: 60)
        }
    }

    private func ruleRow(_ rule: CardRule, in fetch: PromoFetch) -> some View {
        let issue = vm.issue(for: rule, in: fetch)
        let duplicate = vm.isDuplicate(rule)
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(vm.describe(rule, in: fetch)).font(.jakarta(14, .medium)).foregroundStyle(theme.ink)
                if duplicate {
                    Text("ยังใช้ได้ (อนุมัติแล้ว)").font(.jakarta(12)).foregroundStyle(theme.okFg)
                } else if let issue {
                    Text(issue).font(.jakarta(12)).foregroundStyle(theme.danger)
                }
                if let s = rule.sourceURL, let url = URL(string: s) {
                    Link("แหล่งที่มา", destination: url).font(.jakarta(11))
                }
            }
            Spacer(minLength: 4)
            if !duplicate {
                Toggle("อนุมัติ", isOn: Binding(
                    get: { vm.approved.contains(rule.id) },
                    set: { _ in vm.toggle(rule.id) }
                ))
                .labelsHidden()
                .disabled(issue != nil)
            }
            Button { editing = EditTarget(rule: rule, cap: capValue(rule, in: fetch)) } label: {
                Image(systemName: "pencil").frame(width: 32, height: 32)
            }
            .accessibilityLabel("แก้ไข")
            Button(role: .destructive) { vm.delete(rule.id) } label: {
                Image(systemName: "trash").frame(width: 32, height: 32)
            }
            .accessibilityLabel("ลบ")
        }
        .buttonStyle(.borderless)
        .padding(.top, 8)
        .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
    }

    private func capValue(_ rule: CardRule, in fetch: PromoFetch) -> Double? {
        guard let id = rule.capGroupId else { return nil }
        return (fetch.capGroups + vm.cardStore.capGroups).first { $0.id == id }?.rewardCapTHB
    }
}

// MARK: - Search suggestions

/// Google's required Search-suggestions widget (`searchEntryPoint.renderedContent`).
struct SearchSuggestionsView: UIViewRepresentable {
    let html: String

    func makeUIView(context: Context) -> WKWebView {
        let web = WKWebView()
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.scrollView.isScrollEnabled = false
        web.navigationDelegate = context.coordinator
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        if context.coordinator.html != html {
            context.coordinator.html = html
            web.loadHTMLString(html, baseURL: URL(string: "https://www.google.com"))
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator: NSObject, WKNavigationDelegate {
        var html: String?

        /// Suggestion chips open in Search (Google's terms), never inside the 60pt view.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .linkActivated, let url = action.request.url {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
        }
    }
}

// MARK: - Rule editor

/// Edits every `CardRule` field. Reused by the rule table screen.
struct CardRuleEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var rule: CardRule
    @State private var merchants: String
    @State private var rewardIsPoints: Bool
    @State private var rewardValue: Double
    @State private var minSpend: Double?
    @State private var cap: Double?
    @State private var hasFrom: Bool
    @State private var hasTo: Bool
    @State private var from: Date
    @State private var to: Date
    let onSave: (CardRule, Double?) -> Void

    init(rule: CardRule, capTHB: Double?, onSave: @escaping (CardRule, Double?) -> Void) {
        _rule = State(initialValue: rule)
        _merchants = State(initialValue: rule.merchants.joined(separator: ", "))
        if case .pointsPerTHB(let v)? = rule.reward {
            _rewardIsPoints = State(initialValue: true); _rewardValue = State(initialValue: v)
        } else if case .cashbackPercent(let v)? = rule.reward {
            _rewardIsPoints = State(initialValue: false); _rewardValue = State(initialValue: v)
        } else {
            _rewardIsPoints = State(initialValue: false); _rewardValue = State(initialValue: 0)
        }
        _minSpend = State(initialValue: rule.minSpendPerTxn)
        _cap = State(initialValue: capTHB)
        _hasFrom = State(initialValue: rule.validFrom != nil)
        _hasTo = State(initialValue: rule.validTo != nil)
        _from = State(initialValue: rule.validFrom ?? Date())
        _to = State(initialValue: rule.validTo ?? Date())
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("ประเภท", selection: $rule.kind) {
                    Text("ปกติ").tag(RuleKind.base)
                    Text("โปรโมชั่น").tag(RuleKind.promo)
                    Text("อื่นๆ").tag(RuleKind.info)
                }
                Picker("หมวด", selection: $rule.spendCategory) {
                    ForEach(SpendCategory.allCases) { Text($0.thaiName).tag($0) }
                }
                TextField("ร้านค้า (คั่นด้วยจุลภาค)", text: $merchants)
                Picker("รางวัล", selection: $rewardIsPoints) {
                    Text("เงินคืน %").tag(false)
                    Text("แต้ม/บาท").tag(true)
                }
                .pickerStyle(.segmented)
                TextField("ค่ารางวัล", value: $rewardValue, format: .number).keyboardType(.decimalPad)
                Toggle("เพิ่มจากปกติ", isOn: $rule.stacksOnBase)
                TextField("ขั้นต่ำต่อรายการ (฿)", value: $minSpend, format: .number).keyboardType(.decimalPad)
                TextField("เพดานต่อรอบ (฿)", value: $cap, format: .number).keyboardType(.decimalPad)
                Toggle("เริ่มใช้", isOn: $hasFrom)
                if hasFrom { DatePicker("ตั้งแต่", selection: $from, displayedComponents: .date) }
                Toggle("สิ้นสุด", isOn: $hasTo)
                if hasTo { DatePicker("ถึง", selection: $to, displayedComponents: .date) }
                Toggle("ต้องลงทะเบียน", isOn: $rule.requiresRegistration)
                TextField("หมายเหตุ", text: $rule.note, axis: .vertical)
            }
            .navigationTitle("แก้ไขโปรโมชั่น")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("ยกเลิก") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("บันทึก") { save() } }
            }
        }
    }

    private func save() {
        var r = rule
        r.merchants = merchants.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if r.kind == .info && rewardValue <= 0 {
            r.reward = nil
        } else {
            r.reward = rewardIsPoints ? .pointsPerTHB(rewardValue) : .cashbackPercent(rewardValue)
        }
        r.minSpendPerTxn = minSpend
        r.validFrom = hasFrom ? from : nil
        r.validTo = hasTo ? to : nil
        onSave(r, cap)
        dismiss()
    }
}
