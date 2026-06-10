import ActivityKit
import Foundation

@MainActor
final class LiveActivityController {
    private var activity: Activity<RideActivityAttributes>?
    private var state = RideActivityAttributes.ContentState(
        statusText: "Listening for places",
        detailText: "Toronto, after dark",
        isPlaying: false,
        headingDegrees: nil
    )

    func start() {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            DebugLog.shared.log("LiveActivity: disabled in Settings")
            return
        }
        guard activity == nil else { return }

        state = .init(
            statusText: "Listening for places",
            detailText: "Toronto, after dark",
            isPlaying: false,
            headingDegrees: nil
        )
        do {
            activity = try Activity.request(
                attributes: RideActivityAttributes(),
                content: .init(state: state, staleDate: nil)
            )
            DebugLog.shared.log("LiveActivity: started")
        } catch {
            DebugLog.shared.log("LiveActivity: start failed — \(error.localizedDescription)")
        }
    }

    func update(statusText: String, detailText: String, isPlaying: Bool) {
        state.statusText = statusText
        state.detailText = detailText
        state.isPlaying = isPlaying
        push()
    }

    func updateHeading(_ degrees: Double?) {
        state.headingDegrees = degrees
        push()
    }

    func end() {
        guard let activity else { return }
        self.activity = nil
        Task {
            await activity.end(nil, dismissalPolicy: .immediate)
            DebugLog.shared.log("LiveActivity: ended")
        }
    }

    private func push() {
        guard let activity else { return }
        let snapshot = state
        Task {
            await activity.update(.init(state: snapshot, staleDate: nil))
        }
    }
}
