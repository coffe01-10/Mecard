import SwiftUI
import WidgetKit

@main
struct MecardWidgetsBundle: WidgetBundle {
  var body: some Widget {
    MecardStudyWidget()
    #if canImport(ActivityKit)
    if #available(iOS 16.2, *) {
      MecardStudyLiveActivity()
    }
    #endif
  }
}
