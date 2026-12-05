// BROKE/Views/MascotView.swift
// Original penguin and dragon, drawn in a 100×100 space to match the design canvas "Mascot" board.
import SwiftUI

enum MascotMood: CaseIterable { case happy, sleepy, alert, worried, celebrate }

/// Idle motion per mood: body bob (x, y, seconds per cycle) and wing/flipper swing (degrees, seconds).
struct MascotMotion: Equatable {
    let bobX, bobY, bobPeriod, flapDegrees, flapPeriod: Double

    static func params(_ mood: MascotMood, reduceMotion: Bool) -> MascotMotion {
        let m: MascotMotion
        switch mood {
        case .happy:     m = MascotMotion(bobX: 0, bobY: -2.5, bobPeriod: 2.6, flapDegrees: 10, flapPeriod: 1.4)
        case .alert:     m = MascotMotion(bobX: 0, bobY: -5, bobPeriod: 0.9, flapDegrees: 16, flapPeriod: 0.6)
        case .sleepy:    m = MascotMotion(bobX: 0, bobY: 1.5, bobPeriod: 4, flapDegrees: 3, flapPeriod: 4)
        case .worried:   m = MascotMotion(bobX: -1.6, bobY: 0, bobPeriod: 0.22, flapDegrees: 4, flapPeriod: 0.5)
        case .celebrate: m = MascotMotion(bobX: 0, bobY: -9, bobPeriod: 0.6, flapDegrees: 28, flapPeriod: 0.35)
        }
        guard reduceMotion else { return m }
        return MascotMotion(bobX: 0, bobY: 0, bobPeriod: m.bobPeriod, flapDegrees: 0, flapPeriod: m.flapPeriod)
    }
}

/// One-shot whole-body reaction when the mood changes: hop (pt, negative is up), stretch (extra y scale,
/// negative squashes), sideways shake (pt) and spin (degrees).
struct MascotReaction: Equatable {
    let hop, stretch, shake, spin: Double

    static let none = MascotReaction(hop: 0, stretch: 0, shake: 0, spin: 0)

    static func `for`(_ mood: MascotMood, reduceMotion: Bool) -> MascotReaction {
        guard !reduceMotion else { return .none }
        switch mood {
        case .happy:     return MascotReaction(hop: -8, stretch: 0.08, shake: 0, spin: 0)
        case .alert:     return MascotReaction(hop: -11, stretch: 0.14, shake: 0, spin: 0)
        case .celebrate: return MascotReaction(hop: -18, stretch: 0.12, shake: 0, spin: 14)
        case .worried:   return MascotReaction(hop: 0, stretch: -0.06, shake: 4, spin: 0)
        case .sleepy:    return MascotReaction(hop: 3, stretch: -0.1, shake: 0, spin: 0)
        }
    }
}

private struct MascotPose {
    var x = 0.0, y = 0.0, scaleY = 1.0, spin = 0.0
}

struct MascotView: View {
    @EnvironmentObject var theme: ThemeManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var size: CGFloat = 36
    var mood: MascotMood = .happy
    var onTap: (() -> Void)? = nil
    /// Draw this character instead of the current theme's (theme previews).
    var kind: ThemeCharacter? = nil
    @State private var hops = 0

    private var character: ThemeCharacter { kind ?? theme.character }

    var body: some View {
        if character != .normal {
            figure
                .keyframeAnimator(initialValue: MascotPose(), trigger: mood) { content, pose in
                    content
                        .scaleEffect(x: 2 - pose.scaleY, y: pose.scaleY, anchor: .bottom)
                        .rotationEffect(.degrees(pose.spin), anchor: .bottom)
                        .offset(x: pose.x, y: pose.y)
                } keyframes: { _ in
                    let r = MascotReaction.for(mood, reduceMotion: reduceMotion)
                    KeyframeTrack(\.y) {
                        CubicKeyframe(r.hop, duration: 0.18)
                        CubicKeyframe(0, duration: 0.16)
                        SpringKeyframe(0, duration: 0.25)
                    }
                    KeyframeTrack(\.scaleY) {
                        CubicKeyframe(1 + r.stretch, duration: 0.18)
                        CubicKeyframe(1 - r.stretch * 0.5, duration: 0.14)
                        SpringKeyframe(1, duration: 0.3)
                    }
                    KeyframeTrack(\.spin) {
                        CubicKeyframe(r.spin, duration: 0.18)
                        CubicKeyframe(-r.spin * 0.4, duration: 0.16)
                        SpringKeyframe(0, duration: 0.3)
                    }
                    KeyframeTrack(\.x) {
                        LinearKeyframe(r.shake, duration: 0.06)
                        LinearKeyframe(-r.shake, duration: 0.08)
                        LinearKeyframe(r.shake * 0.6, duration: 0.08)
                        LinearKeyframe(-r.shake * 0.3, duration: 0.08)
                        LinearKeyframe(0, duration: 0.08)
                    }
                }
                .keyframeAnimator(initialValue: 0.0, trigger: hops) { content, y in
                    content.offset(y: y)
                } keyframes: { _ in
                    KeyframeTrack {
                        CubicKeyframe(-14, duration: 0.2)
                        CubicKeyframe(0, duration: 0.25)
                    }
                }
                .frame(width: 100, height: 100)
                .scaleEffect(size / 100)
                .frame(width: size, height: size)
                .id(character)
                .reducibleTransition(.scale(scale: 0.8).combined(with: .opacity))
                .contentShape(Rectangle())
                .onTapGesture {
                    guard let onTap else { return }
                    if !reduceMotion { hops += 1 }
                    onTap()
                }
                // Without its own tap action the mascot must not swallow taps meant for an enclosing button.
                .allowsHitTesting(onTap != nil)
                .accessibilityElement()
                .accessibilityLabel("\(character == .dragon ? "Dragon" : "Penguin"), \(String(describing: mood))")
                .accessibilityAddTraits(onTap == nil ? [] : .isButton)
        }
    }

    @ViewBuilder private var figure: some View {
        let motion = MascotMotion.params(mood, reduceMotion: reduceMotion)
        if character == .dragon {
            DragonFigure(mood: mood, motion: motion, still: reduceMotion)
        } else {
            PenguinFigure(mood: mood, motion: motion, still: reduceMotion)
        }
    }
}

// MARK: - Penguin

private struct PenguinFigure: View {
    let mood: MascotMood
    let motion: MascotMotion
    let still: Bool
    private let ink = Color(hex: "1E2630")

    var body: some View {
        ZStack {
            ZStack {
                ellipse(21, 62, 7.5, 15, rotation: 22).fill(Color(hex: "3F6590"))
                    .swing(motion.flapDegrees, pivot: (26, 49), period: motion.flapPeriod)
                ellipse(79, 62, 7.5, 15, rotation: -22).fill(Color(hex: "3F6590"))
                    .swing(-motion.flapDegrees, pivot: (74, 49), period: motion.flapPeriod)
                ellipse(40, 91, 8.5, 4.5).fill(Color(hex: "F2A65A"))
                ellipse(60, 91, 8.5, 4.5).fill(Color(hex: "F2A65A"))
                ellipse(50, 55, 31, 36).fill(Color(hex: "4E78A6"))
                Path { p in
                    p.move(to: pt(50, 21)); p.addQuadCurve(to: pt(57, 14), control: pt(51, 14))
                }
                .stroke(Color(hex: "4E78A6"), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                ellipse(41.5, 45, 12.5, 12).fill(.white)
                ellipse(58.5, 45, 12.5, 12).fill(.white)
                ellipse(50, 66, 21, 22).fill(.white)
                ellipse(35, 53, 4.5, 2.8).fill(Color(hex: "F5A7B8"))
                ellipse(65, 53, 4.5, 2.8).fill(Color(hex: "F5A7B8"))
                Path { p in
                    p.move(to: pt(45.5, 50))
                    p.addQuadCurve(to: pt(54.5, 50), control: pt(50, 47))
                    p.addQuadCurve(to: pt(45.5, 50), control: pt(50, 55.5))
                    p.closeSubpath()
                }
                .fill(Color(hex: "F2A65A"))
                MoodFace(mood: mood, ink: ink, eyes: (41.5, 58.5), eyeY: 45, alertY: 44, alertR: 3.6,
                         dotR: 2.6, brows: [(36.5, 39.5, 43.5, 37), (63.5, 39.5, 56.5, 37)],
                         sweat: (80, 28), mouth: nil, still: still)
                    .id(mood)
                    .transition(.opacity)
            }
            .bob(motion)
            Extras(mood: mood, sparkle: Color(hex: "F2C94C"), z: Color(hex: "7E95B0"),
                   sparkles: [(12, 16, 1), (88, 22, 0.8), (90, 70, 0.65), (9, 66, 0.65)], zAt: (77, 20), still: still)
        }
        .motion(Motion.snappy, value: mood)
    }
}

// MARK: - Dragon

private struct DragonFigure: View {
    let mood: MascotMood
    let motion: MascotMotion
    let still: Bool
    private let ink = Color(hex: "3A2A12")
    private let wing = Color(hex: "ECB630")

    var body: some View {
        ZStack {
            ZStack {
                Path { p in
                    p.move(to: pt(74, 76))
                    p.addCurve(to: pt(88, 58), control1: pt(90, 80), control2: pt(96, 66))
                    p.addCurve(to: pt(76, 68), control1: pt(90, 66), control2: pt(84, 70))
                    p.closeSubpath()
                }
                .fill(wing)
                .swing(motion.flapDegrees * 0.6, pivot: (76, 70), period: 1.8)
                Path { p in
                    p.move(to: pt(22, 44))
                    p.addCurve(to: pt(12, 56), control1: pt(10, 36), control2: pt(6, 50))
                    p.addCurve(to: pt(24, 54), control1: pt(14, 50), control2: pt(18, 50))
                    p.closeSubpath()
                }
                .fill(wing)
                .swing(motion.flapDegrees, pivot: (23, 50), period: motion.flapPeriod)
                Path { p in
                    p.move(to: pt(78, 44))
                    p.addCurve(to: pt(88, 56), control1: pt(90, 36), control2: pt(94, 50))
                    p.addCurve(to: pt(76, 54), control1: pt(86, 50), control2: pt(82, 50))
                    p.closeSubpath()
                }
                .fill(wing)
                .swing(-motion.flapDegrees, pivot: (77, 50), period: motion.flapPeriod)
                ellipse(36, 23, 5, 8.5, rotation: -18).fill(Color(hex: "EE9E36"))
                ellipse(64, 23, 5, 8.5, rotation: 18).fill(Color(hex: "EE9E36"))
                ellipse(37, 91, 9, 4.8).fill(wing)
                ellipse(63, 91, 9, 4.8).fill(wing)
                ellipse(50, 57, 35, 34).fill(Color(hex: "F6CF4A"))
                ellipse(50, 24, 3.5, 3.5).fill(Color(hex: "EE9E36"))
                ellipse(50, 71, 20, 17).fill(Color(hex: "FFF1C4"))
                Path { p in
                    p.move(to: pt(40, 68)); p.addLine(to: pt(60, 68))
                    p.move(to: pt(38, 75)); p.addLine(to: pt(62, 75))
                }
                .stroke(Color(hex: "F1DC93"), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                ellipse(31, 56, 5, 3).fill(Color(hex: "F7A98E"))
                ellipse(69, 56, 5, 3).fill(Color(hex: "F7A98E"))
                ellipse(47, 54, 1, 1).fill(Color(hex: "C99A2A"))
                ellipse(53, 54, 1, 1).fill(Color(hex: "C99A2A"))
                MoodFace(mood: mood, ink: ink, eyes: (39, 61), eyeY: 48, alertY: 46, alertR: 3.8,
                         dotR: 2.7, brows: [(34, 41.5, 41, 39), (66, 41.5, 59, 39)],
                         sweat: (83, 34), mouth: 58.5, still: still)
                    .id(mood)
                    .transition(.opacity)
            }
            .bob(motion)
            Extras(mood: mood, sparkle: Color(hex: "F29E38"), z: Color(hex: "B08A2E"),
                   sparkles: [(12, 16, 1), (90, 18, 0.8), (94, 84, 0.65), (7, 72, 0.65)], zAt: (79, 18), still: still)
        }
        .motion(Motion.snappy, value: mood)
    }
}

// MARK: - Face and extras

/// Eyes, brows, sweat and (dragon only) mouth for one mood. `eyes` are the two eye centre x values.
private struct MoodFace: View {
    let mood: MascotMood
    let ink: Color
    let eyes: (Double, Double)
    let eyeY: Double
    let alertY: Double
    let alertR: Double
    let dotR: Double
    let brows: [(Double, Double, Double, Double)]
    let sweat: (Double, Double)
    /// Baseline y of the smile; nil = no mouth (penguin).
    let mouth: Double?
    let still: Bool

    var body: some View {
        ZStack {
            switch mood {
            case .happy, .celebrate:
                arcs(y: eyeY)
            case .sleepy:
                Path { p in
                    for x in [eyes.0, eyes.1] { p.move(to: pt(x - 3.5, alertY + 1)); p.addLine(to: pt(x + 3.5, alertY + 1)) }
                }
                .stroke(ink, style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
            case .alert:
                ZStack {
                    ellipse(eyes.0, alertY, alertR, alertR).fill(ink)
                    ellipse(eyes.1, alertY, alertR, alertR).fill(ink)
                }
                .blink(anchorY: alertY, still: still)
                ellipse(eyes.0 + 1.2, alertY - 1.2, 1.2, 1.2).fill(.white)
                ellipse(eyes.1 + 1.2, alertY - 1.2, 1.2, 1.2).fill(.white)
            case .worried:
                ellipse(eyes.0, alertY + 1, dotR, dotR).fill(ink)
                ellipse(eyes.1, alertY + 1, dotR, dotR).fill(ink)
                Path { p in
                    for b in brows { p.move(to: pt(b.0, b.1)); p.addLine(to: pt(b.2, b.3)) }
                }
                .stroke(ink, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                Path { p in
                    p.move(to: pt(sweat.0, sweat.1))
                    p.addQuadCurve(to: pt(sweat.0, sweat.1 + 8), control: pt(sweat.0 + 3.5, sweat.1 + 5.5))
                    p.addQuadCurve(to: pt(sweat.0, sweat.1), control: pt(sweat.0 - 3.5, sweat.1 + 5.5))
                    p.closeSubpath()
                }
                .fill(Color(hex: "9CD3F5"))
            }
            if let mouth {
                if mood == .worried {
                    Path { p in
                        p.move(to: pt(45, mouth + 1.5))
                        p.addQuadCurve(to: pt(50, mouth + 1.5), control: pt(47.5, mouth - 0.5))
                        p.addQuadCurve(to: pt(55, mouth + 1.5), control: pt(52.5, mouth + 3.5))
                    }
                    .stroke(ink, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                } else {
                    Path { p in
                        p.move(to: pt(45, mouth)); p.addQuadCurve(to: pt(55, mouth), control: pt(50, mouth + 4))
                    }
                    .stroke(ink, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                }
            }
        }
    }

    private func arcs(y: Double) -> some View {
        Path { p in
            for x in [eyes.0, eyes.1] {
                p.move(to: pt(x - 3.5, y)); p.addQuadCurve(to: pt(x + 3.5, y), control: pt(x, y - 4.5))
            }
        }
        .stroke(ink, style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
    }
}

/// Celebrate sparkles and sleepy z's, outside the bobbing body.
private struct Extras: View {
    let mood: MascotMood
    let sparkle: Color
    let z: Color
    let sparkles: [(Double, Double, Double)]
    let zAt: (Double, Double)
    let still: Bool

    var body: some View {
        ZStack {
            if mood == .celebrate {
                ForEach(sparkles.indices, id: \.self) { i in
                    star(sparkles[i].0, sparkles[i].1, sparkles[i].2).fill(sparkle)
                }
                .twinkle(still: still)
                .transition(.opacity)
            }
            if mood == .sleepy {
                ZStack {
                    Text("z").font(.system(size: 11, weight: .bold)).position(x: zAt.0, y: zAt.1)
                    Text("z").font(.system(size: 8, weight: .bold)).position(x: zAt.0 + 8, y: zAt.1 - 9)
                }
                .foregroundStyle(z)
                .floatUp(still: still)
                .transition(.opacity)
            }
        }
    }
}

// MARK: - Idle loops

private extension View {
    func bob(_ m: MascotMotion) -> some View {
        Group {
            if m.bobX == 0 && m.bobY == 0 {
                self
            } else {
                self.phaseAnimator([false, true]) { content, up in
                    content.offset(x: up ? m.bobX : 0, y: up ? m.bobY : 0)
                } animation: { _ in Motion.loop(period: m.bobPeriod) }
            }
        }
    }

    func swing(_ degrees: Double, pivot: (Double, Double), period: Double) -> some View {
        Group {
            if degrees == 0 {
                self
            } else {
                self.phaseAnimator([false, true]) { content, out in
                    content.rotationEffect(.degrees(out ? degrees : 0), anchor: UnitPoint(x: pivot.0 / 100, y: pivot.1 / 100))
                } animation: { _ in Motion.loop(period: period) }
            }
        }
    }

    func blink(anchorY: Double, still: Bool) -> some View {
        Group {
            if still {
                self
            } else {
                self.keyframeAnimator(initialValue: 1.0, repeating: true) { content, s in
                    content.scaleEffect(x: 1, y: s, anchor: UnitPoint(x: 0.5, y: anchorY / 100))
                } keyframes: { _ in
                    KeyframeTrack {
                        LinearKeyframe(1, duration: 3.06)
                        LinearKeyframe(0.1, duration: 0.17)
                        LinearKeyframe(1, duration: 0.17)
                    }
                }
            }
        }
    }

    func twinkle(still: Bool) -> some View {
        Group {
            if still {
                self
            } else {
                self.phaseAnimator([1.0, 0.3]) { content, o in content.opacity(o) } animation: { _ in Motion.loop(period: 0.9) }
            }
        }
    }

    func floatUp(still: Bool) -> some View {
        Group {
            if still {
                self
            } else {
                self.keyframeAnimator(initialValue: 0.0, repeating: true) { content, t in
                    content.offset(x: 6 * t, y: -10 * t).opacity(t < 0.5 ? t * 2 : (1 - t) * 2)
                } keyframes: { _ in
                    KeyframeTrack { LinearKeyframe(1, duration: 3) }
                }
            }
        }
    }
}

// MARK: - Geometry helpers (100×100 space)

private func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }

private func ellipse(_ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double, rotation: Double = 0) -> Path {
    let p = Path(ellipseIn: CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2))
    guard rotation != 0 else { return p }
    let t = CGAffineTransform(translationX: cx, y: cy).rotated(by: rotation * .pi / 180).translatedBy(x: -cx, y: -cy)
    return p.applying(t)
}

/// Four-point sparkle whose top tip is at (x, y), scaled by k (k = 1 → 16 pt tall).
private func star(_ x: Double, _ y: Double, _ k: Double) -> Path {
    let steps: [(Double, Double)] = [(1.6, 4), (4, 1.6), (-4, 1.6), (-1.6, 4), (-1.6, -4), (-4, -1.6), (4, -1.6)]
    var p = Path()
    var cur = pt(x, y)
    p.move(to: cur)
    for s in steps {
        cur = pt(cur.x + s.0 * k, cur.y + s.1 * k)
        p.addLine(to: cur)
    }
    p.closeSubpath()
    return p
}

#Preview("Mascot moods") {
    let penguin = ThemeManager()
    penguin.character = .penguin
    let dragon = ThemeManager()
    dragon.character = .dragon
    return VStack(spacing: 24) {
        HStack { ForEach(MascotMood.allCases, id: \.self) { MascotView(size: 64, mood: $0) } }.environmentObject(penguin)
        HStack { ForEach(MascotMood.allCases, id: \.self) { MascotView(size: 64, mood: $0) } }.environmentObject(dragon)
    }
    .padding()
}
