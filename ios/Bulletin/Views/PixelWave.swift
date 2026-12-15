import SwiftUI

/// One pass of the pixel wave, from the moment `start`: a ring of square pixels that grows from the bottom of the
/// card, trailing sparks, and thins out as it goes. It never takes touches.
struct PixelWave: View {
    static let duration: TimeInterval = 1.8
    let start: Date

    var body: some View {
        TimelineView(.animation) { timeline in
            let progress = min(1, max(0, timeline.date.timeIntervalSince(start) / Self.duration))
            Canvas { context, size in Self.draw(in: &context, size: size, progress: progress) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static let pitch: CGFloat = 3
    private static let alphaSteps = 20
    private static let hueSteps = 28

    /// How strong the whole wave is: it is a soft touch, never louder than the words under it ("Whisper" in the prototype).
    private static let strength = 0.3

    /// Bulletin blue fading to pale blue, with a little of the sticky-note mint, blended round into one ring.
    private static let colors: [Color] = {
        let hues: [(Double, Double, Double)] = [(0, 120, 252), (90, 166, 253), (169, 205, 252), (174, 224, 206),
                                                (127, 196, 232), (169, 205, 252), (90, 166, 253)]
        return (0..<hueSteps).map { step in
            let at = Double(step) / Double(hueSteps) * Double(hues.count)
            let a = hues[Int(at) % hues.count], b = hues[(Int(at) + 1) % hues.count]
            let t = at - at.rounded(.down)
            return Color(red: (a.0 + (b.0 - a.0) * t) / 255, green: (a.1 + (b.1 - a.1) * t) / 255,
                         blue: (a.2 + (b.2 - a.2) * t) / 255)
        }
    }()

    /// Ordered dither: each pixel's own place in a 4 x 4 order, 0 to 1.
    private static let order: [Double] = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5].map { ($0 + 0.5) / 16 }

    private static func chance(_ x: Int, _ y: Int, _ beat: Int) -> Double {
        let v = sin(Double(x) * 12.9898 + Double(y) * 78.233 + Double(beat) * 37.719) * 43758.5453
        return v - v.rounded(.down)
    }

    private static func draw(in context: inout GraphicsContext, size: CGSize, progress: Double) {
        let origin = CGPoint(x: size.width / 2, y: size.height - 24)
        let reach = hypot(size.width * 0.4, size.height) + 90
        // eases off the mark, glides, and settles
        let front = reach * smooth(progress)
        let fade = 1 - smooth((progress - 0.65) / 0.35)
        let beat = Int(progress * 14)

        // one path per colour and strength, so thousands of pixels are only a few fills
        var paths = [Int: Path]()
        for row in 0..<Int(size.height / pitch) {
            for column in 0..<Int(size.width / pitch) {
                let dx = (CGFloat(column) * pitch + pitch / 2 - origin.x) * 0.72     // wider than tall
                let dy = CGFloat(row) * pitch + pitch / 2 - origin.y
                let distance = hypot(dx, dy)
                // the sway moves the ring by 8 at most, so everything outside this is dark
                guard distance - front < 100, front - distance < 130 else { continue }

                let angle = atan2(dy, dx)
                let sway = 8 * (0.6 * sin(2 * angle + progress * 5) + 0.4 * sin(3 * angle - progress * 7))
                let ahead = distance - front + sway
                let band = ahead >= 0 ? 1 - smooth(ahead / 30) : pow(1 - min(1, -ahead / (50 + 70 * strength)), 2)

                var alpha = order[(row % 4) * 4 + column % 4] <= band * 0.9 ? (0.35 + 0.5 * band) * fade : 0
                if chance(column, row, beat) > 1 - 0.015 * strength { alpha = max(alpha, (1 - smooth((abs(ahead) - 20) / 70)) * fade) }
                let level = Int((alpha * strength * Double(alphaSteps)).rounded())
                guard level > 0 else { continue }

                var turn = angle / (2 * .pi) + progress * 0.4 + distance * 0.0015
                turn -= turn.rounded(.down)
                let hue = Int(turn * Double(hueSteps)) % hueSteps
                paths[hue * (alphaSteps + 1) + level, default: Path()]
                    .addRect(CGRect(x: CGFloat(column) * pitch, y: CGFloat(row) * pitch, width: pitch, height: pitch))
            }
        }
        for (key, path) in paths {
            let alpha = Double(key % (alphaSteps + 1)) / Double(alphaSteps)
            context.fill(path, with: .color(colors[key / (alphaSteps + 1)].opacity(alpha)))
        }
    }

    private static func smooth(_ x: Double) -> Double {
        let t = min(1, max(0, x))
        return t * t * (3 - 2 * t)
    }
}
