import SwiftUI
import WidgetKit

@main
struct RidecastWidgetBundle: WidgetBundle {
    var body: some Widget {
        RideLiveActivity()
        LastJourneyWidget()
    }
}
