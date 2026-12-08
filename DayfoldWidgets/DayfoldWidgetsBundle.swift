import SwiftUI
import WidgetKit

@main
struct DayfoldWidgetsBundle: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        NextUpWidget()
        HabitsWidget()
    }
}
