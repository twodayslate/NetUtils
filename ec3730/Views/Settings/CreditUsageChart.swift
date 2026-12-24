import Charts
import SwiftUI
import UIKit

enum CreditUsagePalette {
    static func color(_ index: Int) -> Color {
        switch index {
        case 0: .blue
        case 1: .cyan
        case 2: .orange
        default: .secondary
        }
    }
}

struct CreditUsageSpendingCard: View {
    let model: CreditUsageModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            CreditUsageHeadline(period: model.period, bucket: model.selectedBucket,
                                average: model.chart.average, total: model.metric == .uses ? model.report.uses : model.report.credits,
                                metric: model.metric,
                                clearSelection: { model.select(at: nil) })
            CreditUsageChart(data: model.chart, period: model.period,
                             selection: Binding(get: { model.selectedBucket?.start }, set: { model.select(at: $0) }))
                .frame(height: 150)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("credit-usage-chart")
                .accessibilityValue(chartAccessibilityValue)
                .accessibilityHint("Select a bar to see its usage and tool breakdown. Swipe up or down to move between bars.")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: model.moveSelection(by: 1)
                    case .decrement: model.moveSelection(by: -1)
                    @unknown default: break
                    }
                }
            if let detail = model.detailChart, let period = model.detailPeriod {
                VStack(alignment: .leading, spacing: 8) {
                    Text(model.metric == .uses
                        ? (period == .day ? "Hourly usage" : "Daily usage")
                        : (period == .day ? "Hourly spending" : "Daily spending"))
                        .font(.caption).foregroundStyle(.secondary)
                    CreditUsageChart(data: detail, period: period, selection: nil)
                        .frame(height: 100)
                        .accessibilityIdentifier("credit-usage-detail-chart")
                }
            }
            CreditUsageLegend(series: model.chart.series, tools: model.focusedTools, metric: model.metric)
            Divider()
            if model.selectedBucket == nil {
                HStack(alignment: .firstTextBaseline) {
                    Text(model.metric == .uses ? "Total tool uses" : "Total credits spent")
                    Spacer()
                    Text(model.metric == .uses ? model.report.uses : model.report.credits, format: .number)
                        .foregroundStyle(.secondary).monospacedDigit()
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("credit-usage-total")
            }
            Group {
                if model.metric == .uses {
                    if model.lastUpdated != nil {
                        Text("\((model.selectedBucket?.credits ?? model.report.credits).formatted()) credits spent")
                    } else { Text("Credit history unavailable") }
                } else {
                    if model.usageLastUpdated != nil {
                        Text("\((model.selectedBucket?.uses ?? model.report.uses).formatted()) tool uses")
                    } else { Text("Tool use history unavailable") }
                }
            }
            .font(.caption).foregroundStyle(.secondary)
            .accessibilityIdentifier("credit-usage-lookup-count")
        }
        .padding(.vertical, 4)
        .sensoryFeedback(.selection, trigger: model.selectedBucket?.id)
    }

    private var chartAccessibilityValue: Text {
        if let bucket = model.selectedBucket {
            Text("\(bucket.start, format: model.period == .day ? .dateTime.month().day().hour() : .dateTime.month().day().year()), \(model.metric.value(bucket).formatted()) \(model.metric.unit)")
        } else {
            Text("\((model.metric == .uses ? model.report.uses : model.report.credits).formatted()) \(model.metric.unit) in this period")
        }
    }
}

private struct CreditUsageHeadline: View {
    let period: CreditUsagePeriod
    let bucket: CreditUsageBucket?
    let average: Double
    let total: Int
    let metric: UsageMetric
    let clearSelection: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                if let bucket {
                    CreditUsageSelectionLabel(date: bucket.start, period: period)
                } else {
                    switch period {
                    case .day: Text(metric == .uses ? "Tool uses" : "Credits spent")
                    case .week, .month: Text("Daily average")
                    case .year: Text("Monthly average")
                    }
                }
                Spacer(minLength: 8)
                if bucket != nil {
                    Button(action: clearSelection) {
                        switch period {
                        case .day: Text("Show Day")
                        case .week: Text("Show Week")
                        case .month: Text("Show Month")
                        case .year: Text("Show Year")
                        }
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.tint)
                    .accessibilityIdentifier("credit-usage-clear-selection")
                }
            }
            .font(.subheadline).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(bucket.map { Double(metric.value($0)) } ?? (period == .day ? Double(total) : average),
                     format: .number.precision(.fractionLength(0)))
                    .font(.system(.largeTitle, design: .rounded).weight(.bold))
                    .monospacedDigit()
                Text(metric.unit).font(.subheadline).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("credit-usage-headline")
        }
    }
}

private struct CreditUsageSelectionLabel: View {
    let date: Date
    let period: CreditUsagePeriod

    var body: some View {
        switch period {
        case .day: Text(date, format: .dateTime.hour().minute())
        case .week, .month: Text(date, format: .dateTime.weekday(.wide).month(.wide).day())
        case .year: Text(date, format: .dateTime.month(.wide).year())
        }
    }
}

private struct CreditUsageChart: View {
    let data: CreditUsageChartData
    let period: CreditUsagePeriod
    let selection: Binding<Date?>?

    var body: some View {
        Chart {
            ForEach(data.segments) { segment in
                BarMark(x: .value("Date", segment.id.start, unit: period.bucketComponent),
                        y: .value(data.metric == .uses ? "Tool Uses" : "Credits", segment.value), width: .ratio(0.65))
                    .foregroundStyle(color(for: segment))
                    .accessibilityLabel(Text("\(CreditUsageSeries(id: segment.id.seriesID, colorIndex: 0).nameWithSource), \(segment.id.start, format: .dateTime.month().day().hour())"))
                    .accessibilityValue(Text("\(segment.value.formatted()) \(data.metric.unit)"))
            }
            if period != .day, data.average > 0 {
                RuleMark(y: .value("Average", data.average))
                    .foregroundStyle(Color.secondary.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .accessibilityLabel("Average")
                    .accessibilityValue(Text("\(data.average, format: .number.precision(.fractionLength(0))) \(data.metric.unit)"))
            }
        }
        .chartLegend(.hidden)
        .chartXScale(domain: data.interval.start ... data.interval.end)
        .chartYScale(domain: 0 ... max(1, Double(data.buckets.map { data.metric.value($0) }.max() ?? 0) * 1.15))
        .chartXAxis {
            switch period {
            case .day:
                AxisMarks(values: .stride(by: .hour, count: 6)) { _ in
                    AxisValueLabel(format: .dateTime.hour())
                }
            case .week:
                AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.narrow)) }
            case .month:
                AxisMarks(values: .stride(by: .day, count: 7)) { _ in AxisValueLabel(format: .dateTime.day()) }
            case .year:
                AxisMarks(values: .stride(by: .month, count: 2)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated)) }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                AxisValueLabel(format: FloatingPointFormatStyle<Double>.number.notation(.compactName))
            }
        }
        .chartOverlay { proxy in
            CreditUsageChartHitArea(proxy: proxy, selection: selection)
                .accessibilityHidden(true)
        }
    }

    private func color(for segment: CreditUsageSegment) -> Color {
        if let selected = selection?.wrappedValue, segment.id.start != selected { return .secondary.opacity(0.25) }
        let index = data.series.first { $0.id == segment.id.seriesID }?.colorIndex ?? 3
        return CreditUsagePalette.color(index)
    }
}

private struct CreditUsageChartHitArea: View {
    let proxy: ChartProxy
    let selection: Binding<Date?>?

    var body: some View {
        GeometryReader { geometry in
            if selection != nil, let plotFrame = proxy.plotFrame {
                let frame = geometry[plotFrame]
                CreditUsageChartTouchView { select(at: $0, frame: frame) }
            }
        }
    }

    private func select(at location: CGPoint, frame: CGRect) {
        guard frame.width > 0 else { return }
        let x = min(max(location.x - frame.minX, 0), frame.width - 0.5)
        selection?.wrappedValue = proxy.value(atX: x, as: Date.self)
    }
}

/// Reject vertical pans before recognition so the enclosing List can scroll.
/// Ignoring vertical changes in a SwiftUI DragGesture still claims that gesture.
private struct CreditUsageChartTouchView: UIViewRepresentable {
    let onSelect: (CGPoint) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onSelect: onSelect)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isAccessibilityElement = false
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap(_:)))
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        view.addGestureRecognizer(tap)
        view.addGestureRecognizer(pan)
        return view
    }

    func updateUIView(_: UIView, context: Context) {
        context.coordinator.onSelect = onSelect
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onSelect: (CGPoint) -> Void
        init(onSelect: @escaping (CGPoint) -> Void) {
            self.onSelect = onSelect
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y)
        }

        @objc func tap(_ recognizer: UITapGestureRecognizer) {
            if recognizer.state == .ended { onSelect(recognizer.location(in: recognizer.view)) }
        }

        @objc func pan(_ recognizer: UIPanGestureRecognizer) {
            switch recognizer.state {
            case .began, .changed, .ended: onSelect(recognizer.location(in: recognizer.view))
            default: break
            }
        }
    }
}

private struct CreditUsageLegend: View {
    let series: [CreditUsageSeries]
    let tools: [CreditToolUsage]
    let metric: UsageMetric
    @ScaledMetric private var columnWidth = 125

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: columnWidth), alignment: .topLeading)], alignment: .leading, spacing: 12) {
            ForEach(series) { series in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Circle().fill(CreditUsagePalette.color(series.colorIndex)).frame(width: 7, height: 7)
                        HostServiceTitle(serviceName: series.name, sourceName: series.sourceLabel)
                    }
                    .font(.caption)
                    Text(amount(for: series), format: .number).font(.subheadline).monospacedDigit()
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("credit-usage-series-\(series.id)")
            }
        }
    }

    private func amount(for series: CreditUsageSeries) -> Int {
        let leading = Set(self.series.filter { $0.id != CreditUsageSeries.otherID }.map(\.id))
        return tools.filter { series.id == CreditUsageSeries.otherID ? !leading.contains($0.id) : $0.id == series.id }
            .reduce(0) { $0 + metric.value($1) }
    }
}
