import CoreLocation
import Foundation
import HealthKit

/// Writes finished walks and rides to Apple Health as real workouts — route attached —
/// so a night ride closes rings and shows its trail in the Fitness app. Drives are
/// never logged. Reads body weight (once, most recent sample) to ground the calorie
/// estimate; falls back to 70 kg if Health has none.
@MainActor
final class HealthStore {
    private let store = HKHealthStore()

    var available: Bool { HKHealthStore.isHealthDataAvailable() }

    func requestAuthorization() async {
        guard available else { return }
        let share: Set<HKSampleType> = [
            .workoutType(),
            HKQuantityType(.activeEnergyBurned),
            HKQuantityType(.distanceCycling),
            HKQuantityType(.distanceWalkingRunning),
            HKSeriesType.workoutRoute()
        ]
        let read: Set<HKObjectType> = [HKQuantityType(.bodyMass)]
        do {
            try await store.requestAuthorization(toShare: share, read: read)
            DebugLog.shared.log("Health: authorization requested")
        } catch {
            DebugLog.shared.log("Health: auth failed — \(error.localizedDescription)")
        }
    }

    /// Log a finished journey. `modeNoun` is "walk" / "ride"; a "drive" is ignored.
    func saveWorkout(modeNoun: String, start: Date, end: Date, distanceM: Double, locations: [CLLocation]) async {
        guard available, end.timeIntervalSince(start) > 120, distanceM > 100 else { return }
        let activity: HKWorkoutActivityType
        let distanceType: HKQuantityType
        switch modeNoun {
        case "walk":
            activity = .walking
            distanceType = HKQuantityType(.distanceWalkingRunning)
        case "ride":
            activity = .cycling
            distanceType = HKQuantityType(.distanceCycling)
        default:
            return // a drive is not a workout
        }

        do {
            let config = HKWorkoutConfiguration()
            config.activityType = activity
            config.locationType = .outdoor

            let builder = HKWorkoutBuilder(healthStore: store, configuration: config, device: .local())
            try await builder.beginCollection(at: start)

            var samples: [HKSample] = [
                HKQuantitySample(
                    type: distanceType,
                    quantity: HKQuantity(unit: .meter(), doubleValue: distanceM),
                    start: start, end: end
                )
            ]
            let kcal = Self.estimatedKcal(
                modeNoun: modeNoun, distanceM: distanceM,
                duration: end.timeIntervalSince(start),
                bodyMassKg: await bodyMassKg()
            )
            if kcal > 0 {
                samples.append(HKQuantitySample(
                    type: HKQuantityType(.activeEnergyBurned),
                    quantity: HKQuantity(unit: .kilocalorie(), doubleValue: kcal),
                    start: start, end: end
                ))
            }
            try await builder.addSamples(samples)
            try await builder.endCollection(at: end)
            guard let workout = try await builder.finishWorkout() else {
                DebugLog.shared.log("Health: finishWorkout returned nil")
                return
            }

            if locations.count >= 2 {
                let route = HKWorkoutRouteBuilder(healthStore: store, device: .local())
                try await route.insertRouteData(locations)
                try await route.finishRoute(with: workout, metadata: nil)
            }
            DebugLog.shared.log("Health: logged \(modeNoun) — \(Int(distanceM)) m, \(Int(kcal)) kcal, \(locations.count) route points")
        } catch {
            DebugLog.shared.log("Health: save failed — \(error.localizedDescription)")
        }
    }

    // MARK: - Calories

    /// Most recent body weight in Health, or a 70 kg fallback.
    private func bodyMassKg() async -> Double {
        await withCheckedContinuation { cont in
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)
            let query = HKSampleQuery(
                sampleType: HKQuantityType(.bodyMass), predicate: nil,
                limit: 1, sortDescriptors: [sort]
            ) { _, results, _ in
                let kg = (results?.first as? HKQuantitySample)?
                    .quantity.doubleValue(for: .gramUnit(with: .kilo)) ?? 70
                cont.resume(returning: kg)
            }
            store.execute(query)
        }
    }

    /// Speed-banded MET estimate — good enough for an ambient app, never shown as gospel.
    static func estimatedKcal(modeNoun: String, distanceM: Double, duration: TimeInterval, bodyMassKg: Double = 70) -> Double {
        guard duration > 120, distanceM > 100 else { return 0 }
        let kmh = distanceM / 1000 / (duration / 3600)
        let met: Double
        switch modeNoun {
        case "walk": met = kmh < 4.0 ? 2.8 : (kmh < 5.6 ? 3.5 : 4.3)
        case "ride": met = kmh < 16 ? 5.8 : (kmh < 19 ? 6.8 : (kmh < 22 ? 8.0 : 10.0))
        default: return 0
        }
        return met * bodyMassKg * (duration / 3600)
    }
}
