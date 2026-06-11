import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    testButton
                    healthSection
                    spotifySection
                    #if DEBUG
                    replaySection
                    #endif
                    voiceSection
                    console
                }
                .padding(16)
            }
            .background(Theme.night)
            .navigationTitle("Settings")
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

    // MARK: - Test

    private var testButton: some View {
        let running = appState.rideEngine?.isTestRunning ?? false
        return Button {
            appState.narrateSurroundings()
        } label: {
            HStack(spacing: 8) {
                if running { ProgressView().controlSize(.small).tint(Theme.night) }
                else { Image(systemName: "sparkles") }
                Text(running ? "Listening…" : "Narrate my surroundings")
                    .font(.subheadline.weight(.medium))
            }
            .foregroundStyle(Theme.night)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(Theme.accent, in: .capsule)
        }
        .disabled(running)
    }

    // MARK: - Health

    private var healthSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("RIDES").font(.caption.weight(.semibold)).foregroundStyle(Theme.textSecondary)
            Toggle(isOn: Binding(
                get: { appState.healthSync },
                set: { appState.healthSync = $0 }
            )) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Log to Apple Health")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Walks and rides count as workouts, route included")
                        .font(.caption2)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .tint(Theme.accent)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .nightCard(18)
    }

    // MARK: - Spotify

    private var spotifySection: some View {
        let auth = appState.spotifyAuth
        return VStack(alignment: .leading, spacing: 10) {
            Text("MUSIC").font(.caption.weight(.semibold)).foregroundStyle(Theme.textSecondary)
            HStack(spacing: 12) {
                Image(systemName: auth.isConnected ? "checkmark.circle.fill" : "music.note")
                    .foregroundStyle(auth.isConnected ? Theme.accent : Theme.textTertiary)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Spotify")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text(auth.isConnected
                         ? "Connected — your music can color the stories"
                         : "Connect to weave what you're playing into narration")
                        .font(.caption2)
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                if auth.isConnecting {
                    ProgressView().controlSize(.small).tint(Theme.accent)
                } else if auth.isConnected {
                    Button("Disconnect") { auth.disconnect() }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .buttonStyle(.plain)
                } else {
                    Button("Connect") { auth.connect() }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.night)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Theme.accent, in: .capsule)
                        .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .nightCard(18)
    }

    // MARK: - Replay (DEBUG)

    #if DEBUG
    private var replaySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("REPLAY (DEBUG)").font(.caption.weight(.semibold)).foregroundStyle(Theme.textSecondary)
            Toggle(isOn: Binding(
                get: { ReplayController.shared.isActive },
                set: { appState.setReplay($0) }
            )) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Replay route.gpx")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Simulate the Toronto night ride — no GPS, APIs stubbed")
                        .font(.caption2)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .tint(Theme.accent)

            Picker("Speed", selection: Binding(
                get: { ReplayController.shared.speed },
                set: { ReplayController.shared.speed = $0 }
            )) {
                ForEach(ReplayController.Speed.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .disabled(ReplayController.shared.isActive)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .nightCard(18)
    }
    #endif

    // MARK: - Voice

    private var voiceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("VOICE").font(.caption.weight(.semibold)).foregroundStyle(Theme.textSecondary)
            ForEach(appState.voiceOptions) { option in
                let selected = appState.selectedVoiceID == option.id
                let previewing = appState.previewingVoiceID == option.id
                HStack(spacing: 12) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? Theme.accent : Theme.textTertiary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(option.name).font(.subheadline.weight(.medium)).foregroundStyle(Theme.textPrimary)
                        Text(option.blurb).font(.caption2).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    Button {
                        appState.previewVoice(option)
                    } label: {
                        Image(systemName: previewing ? "stop.circle.fill" : "play.circle")
                            .font(.body)
                            .foregroundStyle(previewing ? Theme.accent : Theme.textTertiary)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(.plain)
                }
                .contentShape(Rectangle())
                .onTapGesture { appState.selectVoice(option.id) }
                .padding(.vertical, 5)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .nightCard(18)
    }

    // MARK: - Console

    private var console: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("CONSOLE (\(DebugLog.shared.entries.count))")
                .font(.caption.weight(.semibold)).foregroundStyle(Theme.textSecondary)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(DebugLog.shared.entries) { entry in
                            Text(entry.formattedLine)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(Theme.textTertiary)
                                .id(entry.id)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                }
                .frame(height: 220)
                .background(Theme.nightHigh, in: .rect(cornerRadius: 12))
                .onChange(of: DebugLog.shared.entries.count) {
                    if let last = DebugLog.shared.entries.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .nightCard(18)
    }
}
