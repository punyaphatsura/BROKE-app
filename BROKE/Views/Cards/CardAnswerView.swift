//
//  CardAnswerView.swift
//  BROKE
//

import SwiftUI

/// The Cards tab answer: a card face for the winning card, then its cap, backup and minimum-spend lines.
struct CardAnswerView: View {
    let answer: CardAnswer
    @EnvironmentObject var theme: ThemeManager

    var body: some View {
        BezelShell {
            VStack(alignment: .leading, spacing: 0) {
                if let asset = answer.artAsset { artFace(asset) } else { face }
                if answer.capText != nil || answer.minSpendText != nil {
                    VStack(alignment: .leading, spacing: 4) {
                        if let fraction = answer.capFraction { capBar(fraction) }
                        if let cap = answer.capText { line(cap) }
                        if let min = answer.minSpendText { line(min) }
                    }
                    .padding(.top, 14)
                }
                if let backup = answer.backupText {
                    Rectangle().fill(theme.line).frame(height: 1).padding(.top, 14)
                    Text(backup)
                        .font(.jakarta(13.5, .semibold))
                        .foregroundStyle(theme.ink)
                        .padding(.top, 12)
                        .padding(.horizontal, 2)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .bezelCore()
        }
    }

    private var face: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(answer.cardName)
                .font(.jakarta(13, .semibold))
                .foregroundStyle(.white.opacity(0.75))
                .lineLimit(1)
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: "D8C48A"), Color(hex: "9C8650")],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 34, height: 26)
                .opacity(0.85)
                .padding(.top, 10)
            Spacer(minLength: 8)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(answer.rateText)
                    .font(.jakarta(56, .heavy))
                    .tracking(-2)
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                Text(answer.rewardKind)
                    .font(.jakarta(18, .semibold))
                    .foregroundStyle(.white.opacity(0.7))
            }
            if let detail = answer.detail {
                Text(detail)
                    .font(.jakarta(13.5))
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(2)
                    .padding(.top, 6)
            }
        }
        .padding(EdgeInsets(top: 18, leading: 18, bottom: 16, trailing: 18))
        .frame(maxWidth: .infinity, alignment: .leading)
        .aspectRatio(1.586, contentMode: .fit)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: "1D2A55"), Color(hex: "121A36"), Color(hex: "0D1328")],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [.white.opacity(0.18), .clear],
                                                     startPoint: .top, endPoint: .center), lineWidth: 1)
                )
        )
        .shadow(color: .black.opacity(0.45), radius: 20, y: 18)
        .accessibilityElement(children: .combine)
    }

    /// Layout A: the real card art with nothing over it, then name, rate and detail below.
    private func artFace(_ asset: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear
                .aspectRatio(1.586, contentMode: .fit)
                .overlay(Image(decorative: asset).resizable().scaledToFill())
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [.white.opacity(0.18), .clear],
                                                     startPoint: .top, endPoint: .center), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.45), radius: 20, y: 18)
            Text(answer.cardName)
                .font(.jakarta(14, .bold))
                .foregroundStyle(theme.ink)
                .lineLimit(1)
                .padding(.top, 14)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(answer.rateText)
                    .font(.jakarta(48, .heavy))
                    .tracking(-2)
                    .monospacedDigit()
                    .foregroundStyle(theme.ink)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                Text(answer.rewardKind)
                    .font(.jakarta(16, .semibold))
                    .foregroundStyle(theme.muted)
            }
            .padding(.top, 6)
            if let detail = answer.detail {
                Text(detail)
                    .font(.jakarta(13.5))
                    .foregroundStyle(theme.ink.opacity(0.8))
                    .lineLimit(2)
                    .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func capBar(_ fraction: Double) -> some View {
        Capsule().fill(theme.line)
            .frame(height: 4)
            .overlay(alignment: .leading) {
                GeometryReader { geo in
                    Capsule().fill(theme.accent).frame(width: geo.size.width * fraction)
                }
            }
            .padding(.bottom, 4)
            .accessibilityHidden(true)
    }

    private func line(_ text: String) -> some View {
        Text(text).font(.jakarta(12.5)).foregroundStyle(theme.muted)
    }
}

/// "น่าจะเป็น 7-Eleven (ร้านสะดวกซื้อ)" over the answer, with "ไม่ใช่?" when the shop was a guess.
struct ShopResultLine: View {
    let match: ShopMatch
    let onCorrect: () -> Void
    @EnvironmentObject var theme: ThemeManager

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(match.label)
                .font(.jakarta(13.5, .medium))
                .foregroundStyle(theme.ink)
            if match.isGuess {
                Button("ไม่ใช่?", action: onCorrect)
                    .font(.jakarta(13.5, .semibold))
                    .foregroundStyle(theme.accentText)
                    .frame(minHeight: 44)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
    }
}
