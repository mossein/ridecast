import MapKit
import SwiftUI

struct JourneysView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if appState.journeys.journeys.isEmpty {
                    empty
                } else {
                    List {
                        ForEach(appState.journeys.journeys) { journey in
                            ZStack {
                                JourneyRow(journey: journey)
                                // Invisible link so the card keeps its clean edge (no chevron).
                                NavigationLink { JourneyDetailView(journey: journey) } label: { EmptyView() }
                                    .opacity(0)
                            }
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    withAnimation {
                                        appState.journeys.deleteJourney(journey.id)
                                    }
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .background(Theme.night)
            .navigationTitle("Journeys")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }.tint(Theme.accent)
                }
            }
        }
        .fontDesign(.rounded)
        .presentationBackground(Theme.night)
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "moon.stars")
                .font(.system(size: 40))
                .foregroundStyle(Theme.accent.opacity(0.7))
            Text("No journeys yet")
                .font(.headline)
                .foregroundStyle(Theme.textPrimary)
            Text("Start moving and Ridecast will remember your path and the stories along it.")
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
        }
    }
}

private struct JourneyRow: View {
    let journey: Journey

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: modeIcon)
                .font(.title3)
                .foregroundStyle(Theme.accent)
                .frame(width: 44, height: 44)
                .background(Theme.accent.opacity(0.12), in: .circle)

            VStack(alignment: .leading, spacing: 3) {
                Text(journey.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    .foregroundStyle(Theme.textPrimary)
                Text(journey.start.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text(distance).font(.subheadline.weight(.medium)).foregroundStyle(Theme.textPrimary)
                Text("\(journey.pins.count) stories").font(.caption).foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(14)
        .nightCard(18)
    }

    private var distance: String {
        journey.distanceM < 1000 ? "\(Int(journey.distanceM)) m"
            : String(format: "%.1f km", journey.distanceM / 1000)
    }
    private var modeIcon: String {
        switch journey.mode {
        case "walk": "figure.walk"
        case "drive": "car.fill"
        default: "bicycle"
        }
    }
}

private struct JourneyDetailView: View {
    let journey: Journey

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                miniMap
                    .frame(height: 220)
                    .clipShape(.rect(cornerRadius: 18))

                HStack(spacing: 18) {
                    stat(distance, "distance")
                    stat("\(journey.pins.count)", "stories")
                    if estimatedKcal > 0 {
                        stat("\(estimatedKcal)", "kcal est.")
                    } else {
                        stat(journey.mode.capitalized, "mode")
                    }
                }

                Text("STORIES").font(.caption.weight(.semibold)).foregroundStyle(Theme.textSecondary)
                ForEach(journey.pins) { pin in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(pin.place).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.textPrimary)
                        Text(pin.fact).font(.callout).foregroundStyle(Theme.textPrimary.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                        if let song = pin.song {
                            Label(song, systemImage: "music.note")
                                .font(.caption2).foregroundStyle(Theme.textTertiary)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .nightCard(16)
                }
            }
            .padding(16)
        }
        .background(Theme.night)
        .navigationTitle(journey.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var miniMap: some View {
        Map(interactionModes: []) {
            MapPolyline(coordinates: journey.trail.map(\.coordinate))
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            ForEach(journey.pins) { pin in
                Annotation("", coordinate: pin.coordinate) {
                    Circle().fill(Theme.accent).frame(width: 9, height: 9)
                        .overlay(Circle().stroke(Theme.night, lineWidth: 2))
                        .shadow(color: Theme.accentGlow, radius: 4)
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.headline).foregroundStyle(Theme.textPrimary)
            Text(label).font(.caption2).foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .nightCard(14)
    }

    private var distance: String {
        journey.distanceM < 1000 ? "\(Int(journey.distanceM)) m"
            : String(format: "%.1f km", journey.distanceM / 1000)
    }

    private var estimatedKcal: Int {
        guard let end = journey.end else { return 0 }
        return Int(HealthStore.estimatedKcal(
            modeNoun: journey.mode, distanceM: journey.distanceM,
            duration: end.timeIntervalSince(journey.start)
        ))
    }
}
