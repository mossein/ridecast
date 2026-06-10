import ActivityKit
import SwiftUI
import WidgetKit

// Twilight violet — dusk bleeding into night. Must stay in sync with Theme.accent.
private let amber = Color(red: 0.545, green: 0.486, blue: 0.965)     // #8B7CF6
private let nightRaised = Color(red: 0.071, green: 0.078, blue: 0.122)  // = Theme.nightRaised

struct RideLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RideActivityAttributes.self) { context in
            LockScreenView(state: context.state)
                .activityBackgroundTint(nightRaised)
                .activitySystemActionForegroundColor(amber)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 8) {
                        RippleGlyph(active: context.state.isPlaying)
                            .frame(width: 26, height: 26)
                        Text("Ridecast")
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if context.state.isPlaying {
                        Image(systemName: "waveform")
                            .font(.system(size: 15))
                            .foregroundStyle(amber)
                            .symbolEffect(.variableColor.iterative, isActive: true)
                    } else if let heading = context.state.headingDegrees {
                        CompassView(degrees: heading, size: 28)
                    } else {
                        Image(systemName: "ear")
                            .font(.system(size: 15))
                            .foregroundStyle(.secondary)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.state.statusText)
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .foregroundStyle(context.state.isPlaying ? amber : .primary)
                        Text(context.state.detailText)
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                RippleGlyph(active: context.state.isPlaying)
                    .frame(width: 16, height: 16)
            } compactTrailing: {
                if context.state.isPlaying {
                    Image(systemName: "waveform")
                        .font(.system(size: 13))
                        .foregroundStyle(amber)
                        .symbolEffect(.variableColor.iterative, isActive: true)
                } else if let heading = context.state.headingDegrees {
                    CompassView(degrees: heading, size: 17)
                } else {
                    Image(systemName: "ear")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
            } minimal: {
                RippleGlyph(active: context.state.isPlaying)
                    .frame(width: 14, height: 14)
            }
            .keylineTint(amber)
        }
    }
}

// MARK: - Lock Screen

private struct LockScreenView: View {
    let state: RideActivityAttributes.ContentState

    var body: some View {
        HStack(spacing: 14) {
            RippleGlyph(active: state.isPlaying)
                .frame(width: 38, height: 38)

            VStack(alignment: .leading, spacing: 3) {
                Text(state.statusText)
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .foregroundStyle(state.isPlaying ? amber : .white)
                Text(state.detailText)
                    .font(.system(size: 13, design: .rounded))
                    .foregroundStyle(.white.opacity(0.55))
            }

            Spacer()

            if state.isPlaying {
                Image(systemName: "waveform")
                    .font(.system(size: 22))
                    .foregroundStyle(amber)
                    .symbolEffect(.variableColor.iterative, isActive: true)
            } else if let heading = state.headingDegrees {
                CompassView(degrees: heading, size: 32)
            } else {
                Image(systemName: "ear")
                    .font(.system(size: 22))
                    .foregroundStyle(.white.opacity(0.45))
            }
        }
        .padding(18)
    }
}

// MARK: - Compass (just the direction, no needle)

private struct CompassView: View {
    let degrees: Double
    var size: CGFloat = 20

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.25), lineWidth: 1.5)
            Text(cardinal(degrees))
                .font(.system(size: size * 0.40, weight: .bold, design: .rounded))
                .foregroundStyle(amber)
                .contentTransition(.numericText())
        }
        .frame(width: size, height: size)
        .animation(.smooth(duration: 0.5), value: cardinal(degrees))
    }

    private func cardinal(_ degrees: Double) -> String {
        let dirs = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        let idx = Int(((degrees + 22.5).truncatingRemainder(dividingBy: 360)) / 45)
        return dirs[max(0, min(7, idx))]
    }
}

// MARK: - Ripple Glyph (mini app mark)

private struct RippleGlyph: View {
    let active: Bool

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.35), lineWidth: 2)
                .scaleEffect(0.95)
            Circle()
                .stroke(Color.white.opacity(0.6), lineWidth: 2)
                .scaleEffect(0.6)
            Circle()
                .fill(active ? amber : .white)
                .frame(width: 7, height: 7)
        }
    }
}
