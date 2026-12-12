import AppKit
import SwiftUI
import SpacesCore

/// Settings → Time: status + pause, totals per Space / app (Today / Yesterday / This Week / All), history,
/// idle threshold, excluded Spaces, CSV export.
struct TimeSettingsView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var range = Box(TimeTracker.Range.today)
    var body: some View {
        TimelineView(.periodic(from: .now, by: 10)) { _ in content }
    }

    private var content: some View {
        let _ = model.tick
        let tt = TimeTracker.shared
        let s = tt.sessions(range.v)
        let total = s.reduce(0) { $0 + $1.duration }
        let spaces = TimeMath.totals(s, by: \.space)
        let apps = TimeMath.totals(s, by: \.bundle)
        let maxS = spaces.first?.seconds ?? 1
        return Form {
            Section("Tracking") {
                HStack {
                    Circle().fill(tt.tracking && tt.current != nil ? Color.green : Color.secondary).frame(width: 8, height: 8)
                    Text(tt.statusLine).lineLimit(1)
                    Spacer()
                    Button(tt.paused ? "Resume" : "Pause") { tt.paused ? tt.resume() : tt.pause() }.fixedSize()
                }
                Stepper(value: Binding(get: { model.settings.idleThresholdMinutes },
                                       set: { model.settings.idleThresholdMinutes = min(60, max(1, $0.rounded())) }), in: 1...60) {
                    Text("Stop counting after \(Int(model.settings.idleThresholdMinutes)) min without input")
                }
            }
            Section {
                Picker("", selection: $range.v) {
                    ForEach(TimeTracker.Range.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
                HStack {
                    Text("Total").fontWeight(.medium)
                    Spacer()
                    Text(TimeFormat.short(total)).monospacedDigit().fontWeight(.medium)
                }
                if spaces.isEmpty { Text("Nothing tracked yet.").foregroundStyle(.secondary) }
                ForEach(spaces, id: \.key) { t in
                    let color = Color(nsColor: SpaceVisuals.color(SpaceManager.shared.record(t.key)))
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(tt.spaceName(t.key)).lineLimit(1)
                            Spacer()
                            Text(TimeFormat.short(t.seconds)).monospacedDigit().foregroundStyle(.secondary)
                        }
                        GeometryReader { g in
                            RoundedRectangle(cornerRadius: 3).fill(color)
                                .frame(width: max(4, g.size.width * t.seconds / maxS))
                        }
                        .frame(height: 6)
                    }
                }
            } header: { Text("Spaces") }
            if !apps.isEmpty {
                Section("Apps") {
                    ForEach(apps.prefix(8), id: \.key) { t in
                        HStack(spacing: 8) {
                            AppIcon(bundle: t.key).frame(width: 16, height: 16)
                            Text(tt.appName(t.key)).lineLimit(1)
                            Spacer()
                            Text(TimeFormat.short(t.seconds)).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section("History") {
                let hist = Array(TimeMath.merged(tt.sessions(.week)).filter { $0.duration >= 1 }.reversed().prefix(40))
                if hist.isEmpty { Text("No sessions this week.").foregroundStyle(.secondary) }
                ForEach(Array(hist.enumerated()), id: \.offset) { _, x in
                    HStack(spacing: 8) {
                        Circle().fill(Color(nsColor: SpaceVisuals.color(SpaceManager.shared.record(x.space)))).frame(width: 7, height: 7)
                        Text(Self.when(x)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).frame(width: 205, alignment: .leading)
                        Text(tt.spaceName(x.space)).lineLimit(1)
                        if !x.bundle.isEmpty { Text("· \(tt.appName(x.bundle))").foregroundStyle(.secondary).lineLimit(1) }
                        Spacer()
                        Text(TimeFormat.short(x.duration)).monospacedDigit()
                    }
                    .font(.callout)
                }
            }
            Section("Excluded Spaces") {
                Text("Time on these Spaces isn't counted.").font(.caption).foregroundStyle(.secondary)
                ForEach(SpaceManager.shared.allSpaces.filter { !$0.isFullscreen }, id: \.uuid) { sp in
                    Toggle(isOn: Binding(get: { SpaceManager.shared.record(sp.uuid)?.timeExcluded ?? false },
                                         set: { v in SpaceManager.shared.update(sp.uuid) { $0.timeExcluded = v } })) {
                        HStack(spacing: 6) {
                            Circle().fill(Color(nsColor: SpaceVisuals.color(SpaceManager.shared.record(sp.uuid)))).frame(width: 8, height: 8)
                            Text(SpaceManager.shared.name(for: sp))
                        }
                    }
                }
            }
            Section("Export") {
                HStack {
                    Text("CSV: date, start, end, duration, space, app")
                    Spacer()
                    Button("Export \(range.v.label)…") { tt.exportWithPanel(range.v) }.fixedSize()
                }
            }
        }
        .formStyle(.grouped)
    }

    static func when(_ x: TimeSession) -> String {
        let a = Date(timeIntervalSince1970: x.start), b = Date(timeIntervalSince1970: x.end)
        let day = Calendar.current.isDateInToday(a) ? "Today" : a.formatted(.dateTime.weekday(.abbreviated))
        return "\(day) \(a.formatted(date: .omitted, time: .shortened))–\(b.formatted(date: .omitted, time: .shortened))"
    }
}

private struct AppIcon: NSViewRepresentable {
    let bundle: String
    func makeNSView(context: Context) -> NSImageView { NSImageView() }
    func updateNSView(_ v: NSImageView, context: Context) {
        v.image = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle).map { NSWorkspace.shared.icon(forFile: $0.path) }
    }
}
