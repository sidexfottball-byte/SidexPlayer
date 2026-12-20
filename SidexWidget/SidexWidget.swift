import WidgetKit
import SwiftUI
import AppIntents

struct NowPlayingEntry: TimelineEntry {
    let date: Date
    let title: String?
    let subtitle: String?
    let isPlaying: Bool
}

struct NowPlayingProvider: TimelineProvider {
    func placeholder(in context: Context) -> NowPlayingEntry {
        NowPlayingEntry(date: Date(), title: "SidexPlayer", subtitle: "Музыка и Коран", isPlaying: false)
    }

    func getSnapshot(in context: Context, completion: @escaping (NowPlayingEntry) -> Void) {
        completion(current())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NowPlayingEntry>) -> Void) {
        completion(Timeline(entries: [current()], policy: .never))
    }

    private func current() -> NowPlayingEntry {
        let np = SharedNowPlaying.read()
        return NowPlayingEntry(date: Date(), title: np.title, subtitle: np.subtitle, isPlaying: np.isPlaying)
    }
}

struct NowPlayingWidgetView: View {
    let entry: NowPlayingEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if family == .systemSmall {
            VStack(alignment: .leading, spacing: 6) {
                SDMark(size: 38, ink: Theme.ink)
                Spacer(minLength: 0)
                info
                controls(spacing: 0)
            }
        } else {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.ink)
                    SDMark(size: 82, ink: Theme.paper)
                }
                .frame(width: 112, height: 112)
                VStack(alignment: .leading, spacing: 8) {
                    info
                    Spacer(minLength: 0)
                    controls(spacing: 22)
                }
            }
        }
    }

    private var info: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(entry.title ?? "SidexPlayer")
                .font(.headline).foregroundStyle(Theme.ink).lineLimit(2)
            Text(entry.subtitle ?? "Нажми ▶︎, чтобы слушать")
                .font(.caption).foregroundStyle(Theme.inkSoft).lineLimit(1)
        }
    }

    private func controls(spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            Button(intent: PreviousTrackIntent()) {
                Image(systemName: "backward.fill").font(.title3).foregroundStyle(Theme.ink)
            }
            if spacing == 0 { Spacer(minLength: 0) }
            Button(intent: TogglePlaybackIntent()) {
                Image(systemName: entry.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3.weight(.bold)).foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Theme.red))
            }
            if spacing == 0 { Spacer(minLength: 0) }
            Button(intent: NextTrackIntent()) {
                Image(systemName: "forward.fill").font(.title3).foregroundStyle(Theme.ink)
            }
        }
        .buttonStyle(.plain)
    }
}

struct SidexNowPlayingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "SidexNowPlaying", provider: NowPlayingProvider()) { entry in
            NowPlayingWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    LinearGradient(colors: [Theme.paper, Theme.paperDeep], startPoint: .topLeading, endPoint: .bottomTrailing)
                }
        }
        .configurationDisplayName("SidexPlayer")
        .description("Что играет и управление плеером.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct SidexWidgetBundle: WidgetBundle {
    var body: some Widget {
        SidexNowPlayingWidget()
    }
}
