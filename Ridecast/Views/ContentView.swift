import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        NavigationStack {
            ZStack {
                backgroundGradient

                VStack(spacing: 0) {
                    header
                        .padding(.top, 8)
                        .padding(.bottom, 12)

                    nowPlayingBanner
                        .padding(.bottom, nowPlayingPOI != nil ? 10 : 0)
                        .animation(.spring(duration: 0.35), value: nowPlayingPOI?.id)

                    poiList

                    Spacer()

                    VStack(spacing: 10) {
                        chattinessRow
                        rideButton
                    }
                    .padding(.bottom, 12)

                    debugConsole
                        .padding(.bottom, 16)
                }
                .padding(.horizontal)
            }
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    // MARK: - Background

    private var backgroundGradient: some View {
        MeshGradient(
            width: 3, height: 3,
            points: [
                [0, 0], [0.5, 0], [1, 0],
                [0, 0.5], [0.5, 0.5], [1, 0.5],
                [0, 1], [0.5, 1], [1, 1]
            ],
            colors: [
                .indigo.opacity(0.3), .purple.opacity(0.15), .blue.opacity(0.2),
                .black.opacity(0.5), .clear, .indigo.opacity(0.1),
                .clear, .purple.opacity(0.1), .clear
            ]
        )
        .ignoresSafeArea()
    }

    // MARK: - Header

    private var header: some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "bicycle")
                    .font(.title2)
                    .foregroundStyle(.purple.opacity(0.85))
                Text("Ridecast")
                    .font(.title.bold())
                locationStatusDot
            }
            Text("Toronto Night Ride")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var locationStatusDot: some View {
        let color: Color = switch appState.locationEngine.authorizationStatus {
        case .authorizedAlways: .green
        case .authorizedWhenInUse: .yellow
        case .denied, .restricted: .red
        default: .gray
        }
        return Circle()
            .fill(color)
            .frame(width: 8, height: 8)
    }

    // MARK: - Now Playing Banner

    private var nowPlayingPOI: POI? {
        guard let id = appState.rideEngine?.currentlyPlayingPOIId else { return nil }
        return appState.pois.first { $0.id == id }
    }

    @ViewBuilder
    private var nowPlayingBanner: some View {
        if let poi = nowPlayingPOI {
            HStack(spacing: 8) {
                Image(systemName: "waveform")
                    .symbolEffect(.variableColor.iterative)
                    .foregroundStyle(.blue)
                Text(poi.name)
                    .font(.caption.weight(.semibold))
                Spacer()
                Text("playing")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .glassEffect(.regular.tint(.blue), in: .rect(cornerRadius: 12))
        }
    }

    // MARK: - POI List

    private var sortedPOIs: [POI] {
        guard appState.isRiding else { return appState.pois }
        return appState.pois.sorted {
            let da = appState.poiDistances[$0.id] ?? .infinity
            let db = appState.poiDistances[$1.id] ?? .infinity
            return da < db
        }
    }

    private var poiList: some View {
        ScrollView {
            VStack(spacing: 8) {
                ForEach(sortedPOIs) { poi in
                    POIRow(
                        poi: poi,
                        distanceM: appState.poiDistances[poi.id],
                        prefetchState: appState.rideEngine?.poiStates[poi.id],
                        isPlaying: appState.rideEngine?.currentlyPlayingPOIId == poi.id,
                        onForcePrefetch: { appState.forcePrefetch(poi) },
                        onForcePlay: { appState.forcePlay(poi) },
                        onReset: { appState.resetPOI(poi) }
                    )
                }
            }
        }
    }

    // MARK: - Chattiness Row

    private var chattinessRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "bubble.left.and.bubble.right")
                .font(.caption)
                .foregroundStyle(.secondary)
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
    }

    // MARK: - Ride Button

    private var rideButton: some View {
        Button {
            if appState.isRiding { appState.stopRide() } else { appState.startRide() }
        } label: {
            Label(
                appState.isRiding ? "Stop Ride" : "Start Ride",
                systemImage: appState.isRiding ? "stop.circle.fill" : "play.circle.fill"
            )
            .font(.headline)
            .padding(.horizontal, 32)
            .padding(.vertical, 14)
        }
        .glassEffect(appState.isRiding ? .regular.tint(.red) : .regular.tint(.green), in: .capsule)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Debug Console

    private var debugConsole: some View {
        DisclosureGroup("Console (\(DebugLog.shared.entries.count))") {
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
                .frame(height: 160)
                .onChange(of: DebugLog.shared.entries.count) {
                    if let last = DebugLog.shared.entries.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
    }
}

// MARK: - POI Row

private struct POIRow: View {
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
