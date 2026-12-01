import SwiftUI

struct MetricsView: View {
    @ObservedObject var model: CaptureModel
    @Environment(\.dismiss) private var dismiss

    private static func percentiles(_ samples: LatencySamples, target: Double) -> String {
        guard samples.count > 0 else { return "no samples yet" }
        return String(format: "%.1f / %.1f ms (n=%d, target p95 ≤ %.0f)", samples.percentile(0.5), samples.percentile(0.95),
                      samples.totalCount, target)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Performance Baseline").font(.title2.bold())
            Group {
                LabeledContent("UI RSS · CPU", value: String(format: "%.0f MB · %.1f%%", model.usage.uiMB, model.usage.uiCPU))
                LabeledContent("Engine RSS · CPU", value: String(format: "%.0f MB · %.1f%%", model.usage.engineMB, model.usage.engineCPU))
                LabeledContent("Preview storage", value: "\(ByteCountFormatter.string(fromByteCount: Int64(model.previewDiskBytes), countStyle: .binary)) · \(model.retainedPreviewFiles.formatted()) files")
                LabeledContent("UI + engine RSS (total)", value: model.memory)
                LabeledContent("Captured requests", value: model.total.formatted())
            }
            Divider()
            Group {
                LabeledContent("Last batch apply", value: String(format: "%.2f ms", model.lastBatchMilliseconds))
                LabeledContent("Filter, model only (last)", value: String(format: "%.2f ms", model.filterMilliseconds))
                LabeledContent("Filter end-to-end p50 / p95", value: Self.percentiles(model.filterEndToEndSamples, target: 100))
                LabeledContent("Detail fetch + prepare (last)", value: String(format: "%.2f ms", model.detailMilliseconds))
                LabeledContent("Selection-to-render p50 / p95", value: Self.percentiles(model.selectionRenderSamples, target: 250))
            }
            Text("RSS includes the UI and engine descendants and may double count shared pages. CPU comes from ps as a decaying average. Selection-to-render ends when text layout finishes in every visible inspector pane; filter end-to-end ends when the table finishes reloading. Neither measures scroll/frame hitches — use Instruments for those.")
                .font(.caption).foregroundStyle(.secondary)
            Text("Initial targets (to be confirmed against the baseline): p95 filter ≤ 100 ms at 10,000 rows, p95 selection-to-render ≤ 250 ms for previews ≤ 256 KiB. Workload: 1–2 clients, 10 requests/second, 10,000 retained rows.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Export Snapshot…", action: model.exportMetrics)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 560)
    }
}
