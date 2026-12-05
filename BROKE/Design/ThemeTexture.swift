// BROKE/Design/ThemeTexture.swift
// Faint per-theme pattern behind hero and empty-state content: ice crystals for Penguin, scales and embers
// for Dragon, nothing for Normal. Static (no animation), so it costs one draw per layout.
import SwiftUI

/// Stable 0..1 noise for grid cell (i, j) and channel k, so the pattern never reshuffles between renders.
func textureNoise(_ i: Int, _ j: Int, _ k: Int) -> Double {
    let v = sin(Double(i * 127 + j * 311 + k * 74)) * 43758.5453
    return v - v.rounded(.down)
}

struct ThemeTexture: View {
    @EnvironmentObject var theme: ThemeManager
    var cornerRadius: CGFloat = 23

    var body: some View {
        if theme.hasMascot {
            Canvas { ctx, size in
                if theme.character == .penguin {
                    drawIce(&ctx, size)
                } else {
                    drawScales(&ctx, size)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func drawIce(_ ctx: inout GraphicsContext, _ size: CGSize) {
        let step: CGFloat = 34
        let stroke = theme.accent.opacity(0.1)
        for i in 0...Int(size.width / step) + 1 {
            for j in 0...Int(size.height / step) + 1 where textureNoise(i, j, 0) > 0.45 {
                let c = CGPoint(x: CGFloat(i) * step + CGFloat(textureNoise(i, j, 1) - 0.5) * step * 0.7,
                                y: CGFloat(j) * step + CGFloat(textureNoise(i, j, 2) - 0.5) * step * 0.7)
                let r = 2.5 + 3.5 * CGFloat(textureNoise(i, j, 3))
                let turn = textureNoise(i, j, 4) * .pi / 3
                var flake = Path()
                for arm in 0..<3 {
                    let a = turn + Double(arm) * .pi / 3
                    let dx = CGFloat(cos(a)) * r, dy = CGFloat(sin(a)) * r
                    flake.move(to: CGPoint(x: c.x - dx, y: c.y - dy))
                    flake.addLine(to: CGPoint(x: c.x + dx, y: c.y + dy))
                }
                ctx.stroke(flake, with: .color(stroke), style: StrokeStyle(lineWidth: 1, lineCap: .round))
            }
        }
    }

    private func drawScales(_ ctx: inout GraphicsContext, _ size: CGSize) {
        let r: CGFloat = 12
        let stroke = theme.accent.opacity(0.05)
        var scales = Path()
        for row in 0...Int(size.height / r) + 1 {
            let y = CGFloat(row) * r
            let shift = row.isMultiple(of: 2) ? 0 : r
            for col in -1...Int(size.width / (2 * r)) + 1 {
                let x = CGFloat(col) * 2 * r + shift
                scales.move(to: CGPoint(x: x + r, y: y))
                scales.addArc(center: CGPoint(x: x, y: y), radius: r, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
            }
        }
        ctx.stroke(scales, with: .color(stroke), lineWidth: 1)
        // A few embers drifting up the right side, brightest near the bottom.
        let ember = Color(hex: "FF7A1A")
        for k in 0..<10 {
            let x = size.width * CGFloat(0.55 + 0.45 * textureNoise(k, 7, 1))
            let y = size.height * CGFloat(textureNoise(k, 7, 2))
            let d = 1.5 + 2 * CGFloat(textureNoise(k, 7, 3))
            let alpha = 0.12 + 0.28 * (y / max(size.height, 1))
            ctx.fill(Path(ellipseIn: CGRect(x: x - d / 2, y: y - d / 2, width: d, height: d)), with: .color(ember.opacity(alpha)))
        }
    }
}
