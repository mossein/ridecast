import MapKit
import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var appState
    @State private var showDebug = false
    @State private var pulse = false
    @State private var mapCamera: MapCameraPosition = .userLocation(
        fallback: .region(MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 43.6510, longitude: -79.3830),
            span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)
        ))
    )

    var body: some View {
        ZStack {
            background
            rippleField
            mainColumn
            debugCorner
        }
        .preferredColorScheme(.dark)
        .onAppear { pulse = true }
        .sheet(isPresented: $showDebug) { DebugSheet() }
    }

    // MARK: - Background (ambient map, tinted by hour)

    private var background: some View {
        ZStack {
            Map(position: $mapCamera) {
                UserAnnotation()
                ForEach(appState.pois) { poi in
                    Annotation("", coordinate: CLLocationCoordinate2D(latitude: poi.lat, longitude: poi.lon)) {
                        Circle()
                            .fill(Color.teal.opacity(0.85))
                            .frame(width: 7, height: 7)
                    }
                }
            }
            .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll, showsTraffic: false))
            .mapControlVisibility(.hidden)
            .allowsHitTesting(false)

            LinearGradient(colors: hourTint, startPoint: .top, endPoint: .bottom)
                .opacity(0.82)

            Circle()
                .fill(Color.teal.opacity(0.15))
                .frame(width: 360, height: 360)
                .blur(radius: 90)
        }
        .ignoresSafeArea()
    }

    /// Calming overlay palette that shifts with the time of day.
    private var hourTint: [Color] {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<8:   // dawn — indigo lifting into warm rose
            [Color(red: 0.10, green: 0.09, blue: 0.20),
             Color(red: 0.24, green: 0.14, blue: 0.25),
             Color(red: 0.42, green: 0.24, blue: 0.21)]
        case 8..<17:  // day — soft slate blues
            [Color(red: 0.10, green: 0.16, blue: 0.28),
             Color(red: 0.12, green: 0.22, blue: 0.33),
             Color(red: 0.14, green: 0.29, blue: 0.34)]
        case 17..<21: // dusk — violet into ember
            [Color(red: 0.11, green: 0.08, blue: 0.22),
             Color(red: 0.26, green: 0.13, blue: 0.24),
             Color(red: 0.36, green: 0.19, blue: 0.16)]
        default:      // night — deep midnight into teal
            [Color(red: 0.05, green: 0.06, blue: 0.15),
             Color(red: 0.08, green: 0.12, blue: 0.24),
             Color(red: 0.09, green: 0.20, blue: 0.24)]
        }
    }

    // MARK: - Breathing ripples (echoes the app mark; active while riding)

    private var rippleField: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .stroke(Color.teal.opacity(0.30), lineWidth: 2)
                    .frame(width: 190, height: 190)
                    .scaleEffect(pulse ? 2.3 : 0.7)
                    .opacity(pulse ? 0 : 0.55)
                    .animation(
                        .easeOut(duration: 4).repeatForever(autoreverses: false)
                            .delay(Double(i) * 1.3),
                        value: pulse
                    )
            }
        }
        .opacity(appState.isRiding ? 1 : 0)
        .animation(.easeInOut(duration: 0.6), value: appState.isRiding)
        .allowsHitTesting(false)
    }

    // MARK: - Main column

    private var mainColumn: some View {
        VStack(spacing: 0) {
            Spacer()

            rideButton

            Text(statusLine)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.7))
                .multilineTextAlignment(.center)
                .padding(.top, 26)
                .padding(.horizontal, 40)

            nowPlayingPill
                .padding(.top, 14)
                .animation(.spring(duration: 0.35), value: narrationTitle)

            testButton
                .padding(.top, 18)

            Spacer()

            chattinessPicker
                .padding(.horizontal, 36)
                .padding(.bottom, 40)
        }
    }

    // MARK: - Ride Button

    private var rideButton: some View {
        Button {
            if appState.isRiding { appState.stopRide() } else { appState.startRide() }
        } label: {
            VStack(spacing: 10) {
                Image(systemName: appState.isRiding ? "stop.fill" : "bicycle")
                    .font(.system(size: 42, weight: .medium))
                Text(appState.isRiding ? "End" : "Ride")
                    .font(.title3.weight(.semibold))
            }
            .foregroundStyle(.white)
            .frame(width: 176, height: 176)
        }
        .glassEffect(
            appState.isRiding ? .regular.tint(.pink.opacity(0.45)) : .regular.tint(.teal.opacity(0.5)),
            in: .circle
        )
        .animation(.spring(duration: 0.3), value: appState.isRiding)
    }

    private var statusLine: String {
        if !appState.isRiding { return "Narrations play on their own while you ride" }
        switch appState.locationEngine.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            return "Riding — listening for places"
        case .denied, .restricted:
            return "Location denied — enable it in Settings"
        default:
            return "Waiting for location permission…"
        }
    }

    // MARK: - Now Playing

    private var narrationTitle: String? {
        appState.rideEngine?.currentNarrationTitle
    }

    @ViewBuilder
    private var nowPlayingPill: some View {
        if let title = narrationTitle {
            HStack(spacing: 8) {
                Image(systemName: "waveform")
                    .symbolEffect(.variableColor.iterative)
                Text(title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .glassEffect(.regular.tint(.teal.opacity(0.55)), in: .capsule)
        }
    }

    // MARK: - Test Button

    @ViewBuilder
    private var testButton: some View {
        let running = appState.rideEngine?.isTestRunning ?? false
        Button {
            appState.narrateSurroundings()
        } label: {
            HStack(spacing: 7) {
                if running {
                    ProgressView().controlSize(.small).tint(.white)
                } else {
                    Image(systemName: "sparkles")
                }
                Text(running ? "Listening to the night…" : "Narrate my surroundings")
                    .font(.subheadline.weight(.medium))
            }
            .foregroundStyle(.white.opacity(0.9))
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
        }
        .glassEffect(.regular, in: .capsule)
        .disabled(running)
    }

    // MARK: - Chattiness

    private var chattinessPicker: some View {
        Picker(
            "Chattiness",
            selection: Binding(
                get: { appState.chattiness },
                set: { appState.chattiness = $0 }
            )
        ) {
            ForEach(Chattiness.allCases) { c in
                Text(c.label).tag(c)
            }
        }
        .pickerStyle(.segmented)
    }

    // MARK: - Debug corner

    private var debugCorner: some View {
        VStack {
            HStack {
                Spacer()
                Button {
                    showDebug = true
                } label: {
                    Image(systemName: "wrench.adjustable")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.5))
                        .padding(10)
                }
                .glassEffect(.regular, in: .circle)
                .padding(.trailing, 20)
                .padding(.top, 8)
            }
            Spacer()
        }
    }
}

// MARK: - Debug Sheet

private struct DebugSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    voicePicker

                    ForEach(appState.pois) { poi in
                        POIDebugRow(
                            poi: poi,
                            distanceM: appState.poiDistances[poi.id],
                            prefetchState: appState.rideEngine?.poiStates[poi.id],
                            isPlaying: appState.rideEngine?.currentlyPlayingPOIId == poi.id,
                            onForcePrefetch: { appState.forcePrefetch(poi) },
                            onForcePlay: { appState.forcePlay(poi) },
                            onReset: { appState.resetPOI(poi) }
                        )
                    }

                    console
                        .padding(.top, 8)
                }
                .padding(.horizontal)
                .padding(.top, 8)
            }
            .navigationTitle("Debug")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var voicePicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Voice")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            ForEach(appState.voiceOptions) { option in
                let selected = appState.selectedVoiceID == option.id
                let previewing = appState.previewingVoiceID == option.id
                HStack(spacing: 10) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? .green : .secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(option.name).font(.subheadline.weight(.medium))
                        Text(option.blurb).font(.caption2).foregroundStyle(.tertiary)
                    }
                    Spacer()
                    Button {
                        appState.previewVoice(option)
                    } label: {
                        Image(systemName: previewing ? "speaker.wave.2.fill" : "play.circle")
                            .font(.body)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(previewing ? .blue : .secondary)
                    .disabled(appState.previewingVoiceID != nil)
                }
                .contentShape(Rectangle())
                .onTapGesture { appState.selectVoice(option.id) }
                .padding(.vertical, 4)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
    }

    private var console: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Console (\(DebugLog.shared.entries.count))")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(DebugLog.shared.entries) { entry in
                            Text(entry.formattedLine)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .id(entry.id)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                }
                .frame(height: 240)
                .onChange(of: DebugLog.shared.entries.count) {
                    if let last = DebugLog.shared.entries.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
        }
        .padding(12)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
    }
}

// MARK: - POI Debug Row

private struct POIDebugRow: View {
    let poi: POI
    let distanceM: Double?
    let prefetchState: RideEngine.POIPrefetchState?
    let isPlaying: Bool
    let onForcePrefetch: () -> Void
    let onForcePlay: () -> Void
    let onReset: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(poi.name)
                            .font(.subheadline.weight(.medium))
                        if isPlaying {
                            Image(systemName: "waveform")
                                .font(.caption2)
                                .foregroundStyle(.blue)
                                .symbolEffect(.variableColor.iterative)
                        }
                    }
                    HStack(spacing: 4) {
                        priorityBadge
                        Text("\(poi.facts.count) facts")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                Spacer()
                Text(distanceText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                prefetchStateView
                Spacer()
                debugButtons
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassEffect(isPlaying ? .regular.tint(.blue) : .regular, in: .rect(cornerRadius: 14))
    }

    @ViewBuilder
    private var prefetchStateView: some View {
        if case .prefetching = prefetchState {
            Label("fetching…", systemImage: "arrow.clockwise")
                .font(.caption2).foregroundStyle(.blue)
        } else if case .ready = prefetchState {
            Label("cached", systemImage: "checkmark.circle.fill")
                .font(.caption2).foregroundStyle(.green)
        } else if case .failed(let msg) = prefetchState {
            Label("failed", systemImage: "xmark.circle")
                .font(.caption2).foregroundStyle(.red)
                .help(msg)
        } else {
            Label("idle", systemImage: "circle")
                .font(.caption2).foregroundStyle(.tertiary)
        }
    }

    @ViewBuilder
    private var debugButtons: some View {
        if case .ready = prefetchState {
            if !isPlaying {
                HStack(spacing: 6) {
                    Button { onForcePlay() } label: {
                        Image(systemName: "play.fill")
                    }
                    .font(.caption2)
                    .glassEffect(.regular.tint(.blue), in: .capsule)

                    Button("Reset") { onReset() }
                        .font(.caption2)
                        .glassEffect(.regular.tint(.orange), in: .capsule)
                }
            }
        } else if case .prefetching = prefetchState {
            EmptyView()
        } else {
            Button("Prefetch") { onForcePrefetch() }
                .font(.caption2)
                .glassEffect(.regular, in: .capsule)
        }
    }

    private var distanceText: String {
        guard let d = distanceM else { return "— m" }
        return d < 1000 ? "\(Int(d.rounded())) m" : String(format: "%.1f km", d / 1000)
    }

    private var priorityBadge: some View {
        let (label, color): (String, Color) = switch poi.effectivePriority {
        case 1: ("P1", .orange)
        case 3: ("P3", .gray)
        default: ("P2", .blue)
        }
        return Text(label)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
    }
}
