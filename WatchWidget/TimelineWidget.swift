import SwiftUI
import WidgetKit

/// The Pebble's timeline: the pin on now or next, and the one after it. For the Smart Stack and
/// the large slot of the Modular faces.
struct TimelineWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "StoneFruitTimeline", provider: PinsProvider()) { entry in
            TimelineWidgetView(entry: entry)
                .containerBackground(.clear, for: .widget)
        }
        .contentMarginsDisabled()
        .configurationDisplayName("Timeline")
        .description("Your Pebble's next events.")
        .supportedFamilies([.accessoryRectangular, .accessoryInline])
    }
}

struct PinsProvider: TimelineProvider {
    struct Entry: TimelineEntry {
        let date: Date
        let pins: [TimelinePin]
        var relevance: TimelineEntryRelevance?
        /// PebbleOS's own Quick View for this moment, if the app has drawn it.
        var frame: QuickViews.Frame?
    }

    func placeholder(in context: Context) -> Entry {
        Entry(date: .now, pins: [TimelinePin(id: "", title: "Lunch", detail: "Café", start: .now.addingTimeInterval(1800),
                                             minutes: 60, allDay: false)])
    }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        let pins = TimelinePins.load()
        completion(pins.isEmpty && context.isPreview ? placeholder(in: context) : Entry(date: .now, pins: pins))
    }

    /// An entry now and whenever a pin starts or ends, so the widget moves on by itself; each is
    /// more relevant to the Smart Stack the sooner its pin starts.
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let now = Date()
        let pins = TimelinePins.load(now: now).filter { !$0.allDay }
        var dates = Set([now])
        for pin in pins.prefix(10) {
            if pin.start > now { dates.insert(pin.start.addingTimeInterval(-3600)); dates.insert(pin.start) }
            dates.insert(pin.end)
        }
        let frames = QuickViews.load(now: now)
        dates.formUnion(frames.map(\.date))
        let entries = dates.filter { $0 >= now }.sorted().prefix(400).map { date in
            let upcoming = pins.filter { $0.end > date }
            var relevance: TimelineEntryRelevance?
            if let next = upcoming.first {
                let soon = next.start.timeIntervalSince(date)
                relevance = TimelineEntryRelevance(score: soon <= 3600 ? 100 : 10,
                                                   duration: max(60, next.end.timeIntervalSince(date)))
            }
            let frame = frames.last { $0.date <= date }.flatMap { $0.color.isEmpty ? nil : $0 }
            return Entry(date: date, pins: upcoming, relevance: relevance, frame: frame)
        }
        completion(Timeline(entries: Array(entries), policy: .atEnd))
    }
}

struct TimelineWidgetView: View {
    let entry: PinsProvider.Entry
    @Environment(\.widgetFamily) private var family

    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.widgetContentMargins) private var margins

    var body: some View {
        let pins = Array(entry.pins.prefix(2))
        if family == .accessoryRectangular, let frame = entry.frame, let image = quickView(frame) {
            if renderingMode == .fullColor {
                QuickViewCard(image: image, raw: frame.raw ?? false)
            } else {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(frame.raw ?? false ? .none : .high)
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(margins)
            }
        } else if family == .accessoryInline {
            if let pin = pins.first {
                Text("\(time(pin)) \(pin.title)")
            } else {
                Text("No events")
            }
        } else if let pin = pins.first {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    PebbleIcon(id: pin.icon ?? 4)
                    Text(time(pin)).font(.headline)
                }
                .widgetAccentable()
                Text(pin.title).font(.headline).lineLimit(1)
                if pins.count > 1 {
                    Text("\(time(pins[1])) \(pins[1].title)").foregroundStyle(.secondary).lineLimit(1)
                } else if let detail = pin.detail {
                    Text(detail).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(margins)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    PebbleIcon(id: 96)
                    Text("Timeline").font(.headline)
                }
                .widgetAccentable()
                Text("No events").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(margins)
        }
    }

    /// The frame in color in the Smart Stack; on a watch face, which keeps only an image's shape,
    /// its text and icon alone.
    private func quickView(_ frame: QuickViews.Frame) -> UIImage? {
        let name = renderingMode == .fullColor ? frame.color : frame.shape
        guard let url = QuickViews.directory?.appendingPathComponent(name) else { return nil }
        return UIImage(contentsOfFile: url.path)
    }

    /// "Now" while it's on, otherwise its start time ("All day" for all-day pins).
    private func time(_ pin: TimelinePin) -> String {
        if pin.allDay { return "All day" }
        if pin.start <= entry.date { return "Now" }
        return pin.start.formatted(date: .omitted, time: .shortened)
    }
}

/// Quick View filling the Smart Stack's card: the bar across its width, its top and bottom rows
/// carried on to the card's edges.
struct QuickViewCard: View {
    let image: UIImage
    let raw: Bool

    var body: some View {
        GeometryReader { geo in
            let barHeight = min(geo.size.height, image.size.height * geo.size.width / image.size.width)
            let gap = (geo.size.height - barHeight) / 2
            VStack(spacing: 0) {
                row(0).frame(height: gap)
                Image(uiImage: image).resizable().interpolation(raw ? .none : .high).frame(height: barHeight)
                row(Int(image.size.height * image.scale) - 1).frame(height: gap)
            }
        }
    }

    /// One row of the bar, stretched.
    private func row(_ y: Int) -> some View {
        Group {
            if let cg = image.cgImage, let strip = cg.cropping(to: CGRect(x: 0, y: y, width: cg.width, height: 1)) {
                Image(decorative: strip, scale: 1).resizable().interpolation(.none)
            }
        }
    }
}

/// One of PebbleOS's timeline icons (TimelineIcons, from scripts/gen-timeline-icons.py), the
/// height of a headline, or the generic pin's where there's no image for the id.
struct PebbleIcon: View {
    let id: Int
    @ScaledMetric(relativeTo: .headline) private var size = 17

    var body: some View {
        let name = UIImage(named: "timeline-\(id)") == nil ? "timeline-4" : "timeline-\(id)"
        Image(name).resizable().frame(width: size, height: size)
    }
}

#Preview(as: .accessoryRectangular) {
    TimelineWidget()
} timeline: {
    PinsProvider.Entry(date: .now, pins: [
        TimelinePin(id: "1", title: "Design review", detail: "Studio 2", start: .now.addingTimeInterval(1500),
                    minutes: 60, allDay: false, icon: 21),
        TimelinePin(id: "2", title: "Lunch with Sam", detail: nil, start: .now.addingTimeInterval(9000),
                    minutes: 60, allDay: false, icon: 30),
    ], frame: QuickViews.load().first)
}
