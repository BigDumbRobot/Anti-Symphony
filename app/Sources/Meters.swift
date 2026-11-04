import SwiftUI

/// Input meters from the box (about 15 updates a second) and DAW playback meters measured on the
/// Mac. Separate from Store so meter updates only redraw meter views. Both run only while a view
/// shows them.
final class Meters: ObservableObject {
    /// dBFS per input: board 1's 16 inputs (Analog In 1–8, Optical In 1–8), then board 2's.
    @Published private(set) var input: [Double] = Array(repeating: -120, count: 32)
    /// dBFS per DAW playback channel 1–16 (routing sources 0xC0–0xCF).
    @Published private(set) var playback: [Double] = Array(repeating: -120, count: PlaybackTap.channels)
    private var viewers = 0
    private var timer: Timer?
    private var playbackTimer: Timer?
    private let tap = PlaybackTap()
    var subscribe: (() -> Void)?

    func update(_ values: [Double]) {
        if values.count >= 16 { input = values }
    }

    /// Level for a routing source ID if it's measured: a board input (0x20–0x3F) or DAW playback
    /// (0xC0–0xCF). Otherwise nil.
    func level(forSource id: Int) -> Double? {
        if (0x20...0x3F).contains(id) { return input[id - 0x20] }
        if (0xC0...0xCF).contains(id) { return tap.running ? playback[id - 0xC0] : nil }
        return nil
    }

    func viewerAppeared() {
        viewers += 1
        if timer == nil {
            subscribe?()
            tap.ensureRunning()
            timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
                self?.subscribe?()
                self?.tap.ensureRunning()   // picks the Symphony up again after a reconnect
            }
            playbackTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 15, repeats: true) { [weak self] _ in
                self?.readPlayback()
            }
        }
    }

    func viewerDisappeared() {
        viewers = max(0, viewers - 1)
        if viewers == 0 {
            timer?.invalidate()
            timer = nil
            playbackTimer?.invalidate()
            playbackTimer = nil
            tap.stop()
            input = Array(repeating: -120, count: 32)
            playback = Array(repeating: -120, count: PlaybackTap.channels)
        }
    }

    /// Falls about 20 dB a second, like the box's front-panel meters, so peaks stay readable.
    private func readPlayback() {
        let fresh = tap.takeLevels() ?? Array(repeating: Levels.silent, count: PlaybackTap.channels)
        let fall = 20.0 / 15
        var next = playback
        for i in next.indices { next[i] = max(fresh[i], next[i] - fall, Levels.silent) }
        if next != playback { playback = next }
    }
}

private func meterColor(_ db: Double) -> Color { db >= -3 ? .red : db >= -12 ? .yellow : .green }
private func meterFraction(_ db: Double) -> Double { min(max((db + 60) / 60, 0), 1) }   // -60 … 0 dBFS

/// Horizontal level meter, −60 to 0 dBFS.
struct MeterBar: View {
    let db: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(meterColor(db)).frame(width: g.size.width * meterFraction(db))
            }
        }
        .frame(height: 6)
        .animation(.linear(duration: 0.07), value: db)
        .help(db <= -119 ? "−∞" : String(format: "%.1f dBFS", db))
        .accessibilityLabel("Level")
        .accessibilityValue(db <= -119 ? "silent" : String(format: "%.0f dB", db))
    }
}

/// Vertical level meter for mixer strips.
struct VerticalMeter: View {
    let db: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .bottom) {
                Capsule().fill(.quaternary)
                Capsule().fill(meterColor(db)).frame(height: g.size.height * meterFraction(db))
            }
        }
        .frame(width: 5)
        .animation(.linear(duration: 0.07), value: db)
        .accessibilityLabel("Level")
        .accessibilityValue(db <= -119 ? "silent" : String(format: "%.0f dB", db))
    }
}

/// Asks symphonyd for meters while the view is on screen.
struct WantsMeters: ViewModifier {
    @EnvironmentObject var meters: Meters
    func body(content: Content) -> some View {
        content.onAppear { meters.viewerAppeared() }.onDisappear { meters.viewerDisappeared() }
    }
}

extension View {
    func wantsMeters() -> some View { modifier(WantsMeters()) }
}
