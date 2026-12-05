// BROKE/Design/CelebrationLayer.swift
// Full-screen, touch-through burst for mascot themes: snow for Penguin, embers and sparks for Dragon.
// Driven by FeedbackCenter.celebration; skipped under Reduce Motion (the haptic and mascot still react).
import SwiftUI

struct CelebrationLayer: View {
    @EnvironmentObject var feedback: FeedbackCenter
    @EnvironmentObject var theme: ThemeManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bursts: [Burst] = []

    private struct Burst: Identifiable {
        let id = UUID()
        let start = Date()
        let character: ThemeCharacter
        let seed: Int
    }

    static let duration: Double = 1.8
    private static let count = 40

    var body: some View {
        TimelineView(.animation(paused: bursts.isEmpty)) { timeline in
            Canvas { ctx, size in
                for burst in bursts {
                    let t = timeline.date.timeIntervalSince(burst.start)
                    guard t >= 0, t < Self.duration else { continue }
                    let origin = CGPoint(x: size.width / 2, y: size.height * 0.27)
                    for k in 0..<Self.count {
                        if burst.character == .penguin {
                            drawFlake(&ctx, k, burst.seed, t, origin)
                        } else {
                            drawEmber(&ctx, k, burst.seed, t, origin)
                        }
                    }
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: feedback.celebration) {
            guard !reduceMotion, theme.hasMascot else { return }
            let burst = Burst(character: theme.character, seed: feedback.celebration)
            bursts.append(burst)
            Task {
                try? await Task.sleep(for: .seconds(Self.duration))
                bursts.removeAll { $0.id == burst.id }
            }
        }
    }

    /// Fade over the last 40% of the burst.
    private func fade(_ t: Double) -> Double { min(1, max(0, (Self.duration - t) / (Self.duration * 0.4))) }

    private func drawFlake(_ ctx: inout GraphicsContext, _ k: Int, _ seed: Int, _ t: Double, _ o: CGPoint) {
        let angle = -Double.pi * (0.1 + 0.8 * textureNoise(k, seed, 1)) // upward fan
        let speed = 140 + 220 * textureNoise(k, seed, 2)
        let gravity = 320.0
        let sway = 10 * sin(t * 5 + 6 * textureNoise(k, seed, 3))
        let x = o.x + CGFloat(cos(angle) * speed * t + sway)
        let y = o.y + CGFloat(sin(angle) * speed * t + 0.5 * gravity * t * t)
        let r = 2.5 + 3.5 * textureNoise(k, seed, 4)
        let spin = t * 3 + textureNoise(k, seed, 5) * .pi
        var flake = Path()
        for arm in 0..<3 {
            let a = spin + Double(arm) * .pi / 3
            let dx = CGFloat(cos(a) * r), dy = CGFloat(sin(a) * r)
            flake.move(to: CGPoint(x: x - dx, y: y - dy))
            flake.addLine(to: CGPoint(x: x + dx, y: y + dy))
        }
        let color = textureNoise(k, seed, 6) > 0.4 ? Color.white : theme.accent
        ctx.stroke(flake, with: .color(color.opacity(0.9 * fade(t))), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
    }

    private func drawEmber(_ ctx: inout GraphicsContext, _ k: Int, _ seed: Int, _ t: Double, _ o: CGPoint) {
        let angle = -Double.pi * (0.05 + 0.9 * textureNoise(k, seed, 1))
        let speed = 120 + 240 * textureNoise(k, seed, 2)
        let drag = exp(-1.6 * t)                      // embers slow down, then float up
        let travel = speed * (1 - drag) / 1.6
        let rise = -40 * t * t
        let x = o.x + CGFloat(cos(angle) * travel + 6 * sin(t * 9 + Double(k)))
        let y = o.y + CGFloat(sin(angle) * travel + rise)
        let flicker = 0.65 + 0.35 * sin(t * 22 + Double(k) * 1.7)
        let palette = [Color(hex: "FFB800"), Color(hex: "FF7A1A"), Color(hex: "FFD66B")]
        let color = palette[k % palette.count]
        let d = 2 + 3 * textureNoise(k, seed, 4)
        let alpha = fade(t) * flicker
        ctx.fill(Path(ellipseIn: CGRect(x: x - d * 1.6, y: y - d * 1.6, width: d * 3.2, height: d * 3.2)),
                 with: .color(color.opacity(0.18 * alpha)))
        ctx.fill(Path(ellipseIn: CGRect(x: x - d / 2, y: y - d / 2, width: d, height: d)),
                 with: .color(color.opacity(alpha)))
    }
}
