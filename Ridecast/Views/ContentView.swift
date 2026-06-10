import MapKit
import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var appState
    @Namespace private var glassNamespace
    @State private var camera: MapCameraPosition = .userLocation(
        fallback: .region(MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 43.6532, longitude: -79.3832),
            span: MKCoordinateSpan(latitudeDelta: 0.06, longitudeDelta: 0.06)
        ))
    )
    @State private var selectedPin: FactPin?
    @State private var showJourneys = false
    @State private var showSettings = false

    private var story: RideEngine.ActiveStory? { appState.rideEngine?.currentStory }

    var body: some View {
        ZStack(alignment: .bottom) {
            map
            bottomGlow
            topBar
            bottomStack
        }
        .fontDesign(.rounded)
        .sheet(item: $selectedPin) { PinCard(pin: $0) }
        .sheet(isPresented: $showJourneys) { JourneysView() }
        .sheet(isPresented: $showSettings) { SettingsView() }
        // The city tells you where you are — when it does, lean the map toward the place.
        .onChange(of: story?.id) { recenterForStory() }
        // Haptics: ride toggle, story arrival, pin selection.
        .sensoryFeedback(trigger: appState.isRiding) { _, riding in
            riding ? .impact(weight: .heavy) : .success
        }
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.9), trigger: story?.id)
        .sensoryFeedback(.selection, trigger: selectedPin?.id)
    }

    // MARK: - Map (the living city, after dark)

    private var map: some View {
        Map(position: $camera) {
            UserAnnotation()

            // Explored trails — past dim embers, the live one bright sodium.
            ForEach(Array(appState.journeys.allTrails.enumerated()), id: \.offset) { _, trail in
                MapPolyline(coordinates: trail.map(\.coordinate))
                    .stroke(Theme.ember, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            }
            if let live = appState.journeys.current?.trail, live.count > 1 {
                MapPolyline(coordinates: live.map(\.coordinate))
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
            }

            // Collected stories — each a streetlight.
            ForEach(appState.journeys.allPins) { pin in
                Annotation("", coordinate: pin.coordinate) {
                    PinDot(highlighted: selectedPin?.id == pin.id)
                        .onTapGesture { selectedPin = pin }
                }
            }

            // The place being narrated right now — a live beacon while the voice speaks.
            if let story, let c = story.coordinate {
                Annotation("", coordinate: c.coordinate) {
                    ActiveStoryBeacon()
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll, showsTraffic: false))
        .mapControlVisibility(.hidden)
        // Darken the top/bottom edges so the floating glass has deep contrast to refract.
        .overlay(
            LinearGradient(
                stops: [
                    .init(color: Theme.night.opacity(0.55), location: 0),
                    .init(color: .clear, location: 0.18),
                    .init(color: .clear, location: 0.72),
                    .init(color: Theme.night.opacity(0.65), location: 1)
                ],
                startPoint: .top, endPoint: .bottom
            )
            .allowsHitTesting(false)
        )
        .ignoresSafeArea()
    }

    /// A soft violet city-glow rising from the bottom — gives the floating glass real,
    /// varied colour to refract (glass over a flat fill reads as a dead tinted rectangle).
    private var bottomGlow: some View {
        VStack {
            Spacer()
            RadialGradient(
                colors: [Theme.accent.opacity(0.22), Theme.accentDeep.opacity(0.10), .clear],
                center: .center, startRadius: 0, endRadius: 260
            )
            .frame(height: 360)
            .blur(radius: 50)
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }

    // MARK: - Top bar (glass cluster)

    private var topBar: some View {
        VStack {
            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 10) {
                    HStack(spacing: 7) {
                        Image(systemName: "circle.circle")
                            .foregroundStyle(Theme.accent)
                        Text("\(appState.journeys.litCount)")
                            .font(.subheadline.weight(.semibold))
                            .contentTransition(.numericText())
                        Text("blocks")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .glassEffect(.regular, in: .capsule)

                    Spacer()

                    roundButton("book.closed") { showJourneys = true }
                    roundButton("slider.horizontal.3") { showSettings = true }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            Spacer()
        }
    }

    private func roundButton(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.glass)
    }

    // MARK: - Bottom control layer (story bloom + control panel, one glass container)

    private var bottomStack: some View {
        GlassEffectContainer(spacing: 16) {
            VStack(spacing: 12) {
                if let story {
                    StoryBloomCard(story: story)
                        .glassEffect(.regular.tint(Theme.glassTintAccent), in: .rect(cornerRadius: 22))
                        .glassEffectID("story", in: glassNamespace)
                        .transition(.scale(0.86, anchor: .bottom).combined(with: .opacity))
                }

                controlPanel
                    .glassEffect(.regular, in: .rect(cornerRadius: Theme.Radius.panel))
                    .glassEffectID("panel", in: glassNamespace)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
        }
        .animation(.spring(.bouncy(duration: 0.55)), value: story?.id)
        .animation(.smooth(duration: 0.45), value: appState.isRiding)
    }

    private var controlPanel: some View {
        VStack(spacing: 14) {
            if appState.isRiding {
                ridingHeader
            } else {
                Text("Ride, walk, or drive — the city tells you where you are.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            startStopButton
            chattiness
        }
        .padding(18)
        .frame(maxWidth: .infinity)
    }

    private var ridingHeader: some View {
        HStack(spacing: 8) {
            Circle().fill(Theme.accent).frame(width: 8, height: 8)
                .shadow(color: Theme.accentGlow, radius: 5)
            Text(appState.rideEngine?.travelMode.label ?? "Moving")
                .font(.headline)
                .foregroundStyle(Theme.textPrimary)
            Text("· listening")
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
            Spacer()
        }
    }

    private var startStopButton: some View {
        Button {
            if appState.isRiding { appState.stopRide() } else { appState.startRide() }
        } label: {
            Label(appState.isRiding ? "End" : "Start",
                  systemImage: appState.isRiding ? "stop.fill" : "dot.radiowaves.left.and.right")
                .font(.headline.weight(.semibold))
                .foregroundStyle(appState.isRiding ? Theme.textPrimary : .white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background {
                    if appState.isRiding {
                        Capsule().fill(Theme.nightHigh)
                            .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 1))
                    } else {
                        BreathingCapsule()
                    }
                }
        }
    }

    private var chattiness: some View {
        Picker("Chattiness", selection: Binding(
            get: { appState.chattiness },
            set: { appState.chattiness = $0 }
        )) {
            ForEach(Chattiness.allCases) { Text($0.label).tag($0) }
        }
        .pickerStyle(.segmented)
    }

    // MARK: - Map choreography

    private func recenterForStory() {
        if let c = story?.coordinate {
            withAnimation(.smooth(duration: 1.6)) {
                camera = .region(MKCoordinateRegion(
                    center: c.coordinate,
                    span: MKCoordinateSpan(latitudeDelta: 0.008, longitudeDelta: 0.008)
                ))
            }
        } else if appState.isRiding {
            // Story ended — drift back to following the rider.
            withAnimation(.smooth(duration: 1.6)) {
                camera = .userLocation(fallback: camera)
            }
        }
    }
}

// MARK: - Breathing Start button

/// A living indigo→violet capsule that slowly breathes — a soft sheen drifts across
/// while the glow swells and fades, like the button is inhaling. Drives the idle CTA.
private struct BreathingCapsule: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let phase = (sin(t * 0.9) + 1) / 2          // 0…1, ~7s full breath
            let drift = CGFloat((sin(t * 0.6)))         // -1…1 sheen travel

            Capsule()
                .fill(Theme.accentGradient)
                .overlay {
                    Capsule().fill(
                        LinearGradient(
                            colors: [.clear, Theme.accentBright.opacity(0.55), .clear],
                            startPoint: .leading, endPoint: .trailing
                        )
                    )
                    .scaleEffect(x: 0.5, y: 1, anchor: .center)
                    .offset(x: drift * 120)
                    .blur(radius: 8)
                    .blendMode(.screen)
                    .mask(Capsule())
                }
                .shadow(color: Theme.accentGlow.opacity(0.45 + 0.4 * phase),
                        radius: 10 + 14 * phase, y: 2)
                .scaleEffect(0.992 + 0.008 * phase)
        }
    }
}

// MARK: - Active story beacon (the place the voice is talking about, right now)

private struct ActiveStoryBeacon: View {
    @State private var pulsing = false

    var body: some View {
        ZStack {
            // Expanding ping, like the narration radiating from the place.
            Circle()
                .stroke(Theme.accent.opacity(pulsing ? 0 : 0.7), lineWidth: 2)
                .frame(width: 46, height: 46)
                .scaleEffect(pulsing ? 1.7 : 0.5)
            Circle()
                .fill(Theme.accent)
                .frame(width: 22, height: 22)
                .shadow(color: Theme.accentGlow, radius: 9)
            Image(systemName: "waveform")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
        }
        .onAppear {
            withAnimation(.easeOut(duration: 1.5).repeatForever(autoreverses: false)) {
                pulsing = true
            }
        }
        .transition(.scale.combined(with: .opacity))
    }
}

// MARK: - Pin dot (a story, glowing like a streetlight)

private struct PinDot: View {
    let highlighted: Bool
    var body: some View {
        ZStack {
            Circle().fill(Theme.night)
                .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 1))
                .frame(width: highlighted ? 22 : 16, height: highlighted ? 22 : 16)
            Circle().fill(Theme.accent).frame(width: highlighted ? 14 : 10, height: highlighted ? 14 : 10)
        }
        .shadow(color: Theme.accentGlow, radius: highlighted ? 6 : 3)
        .animation(.spring(duration: 0.3), value: highlighted)
    }
}

// MARK: - Pin card (a collected story) — solid dark sheet, not glass

private struct PinCard: View {
    let pin: FactPin

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Capsule().fill(Theme.nightHigh).frame(width: 40, height: 5).frame(maxWidth: .infinity)

            HStack(spacing: 8) {
                Image(systemName: modeIcon).foregroundStyle(Theme.accent)
                Text(pin.place).font(.title3.weight(.semibold)).foregroundStyle(Theme.textPrimary)
            }

            Text(pin.fact)
                .font(.body)
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 14) {
                Label(pin.date.formatted(date: .abbreviated, time: .shortened), systemImage: "clock")
                if let song = pin.song {
                    Label(song, systemImage: "music.note").lineLimit(1)
                }
            }
            .font(.caption)
            .foregroundStyle(Theme.textTertiary)

            Spacer()
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fontDesign(.rounded)
        .presentationDetents([.medium])
        .presentationDragIndicator(.hidden)
        .presentationBackground(Theme.nightRaised)
    }

    private var modeIcon: String {
        switch pin.mode {
        case "walk": "figure.walk"
        case "drive": "car.fill"
        default: "bicycle"
        }
    }
}
