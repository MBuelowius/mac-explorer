// Licensed under the MIT License.

import ActivityKit
import SwiftUI
import WidgetKit

@main
struct FileOperationWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FileOperationActivity.self) { context in
            progress(context.state)
                .widgetURL(FileOperationActivityState.statusCenterURL)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    progress(context.state)
                }
            } compactLeading: {
                glyph
            } compactTrailing: {
                if let percent = context.state.percent {
                    Text(percent, format: .percent.scale(1)).monospacedDigit()
                } else {
                    Text(context.state.count, format: .number).monospacedDigit()
                }
            } minimal: {
                glyph
            }
            .widgetURL(FileOperationActivityState.statusCenterURL)
        }
    }

    private var glyph: some View {
        Image(systemName: "folder").accessibilityLabel("Refiles")
    }

    private func progress(_ state: FileOperationActivityState) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(state.count == 1 ? "File operation" : "\(state.count) file operations", systemImage: "folder")
            if let percent = state.percent {
                ProgressView(value: Double(percent), total: 100)
            } else {
                ProgressView()
            }
        }
        .padding()
    }
}
