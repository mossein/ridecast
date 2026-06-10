import SwiftUI

/// The signature event: when the city starts telling you about a place, this card
/// blooms in over the map. Lives on the floating glass control layer (its glass
/// effect is applied by the caller in ContentView's GlassEffectContainer).
struct StoryBloomCard: View {
    let story: RideEngine.ActiveStory

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "waveform")
                .font(.title3)
                .foregroundStyle(Theme.accent)
                .symbolEffect(.variableColor.iterative, options: .repeating)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 3) {
                Text("Tonight's story")
                    .font(.caption.weight(.semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(Theme.accent.opacity(0.85))
                Text(story.place)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
