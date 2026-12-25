import ActivityKit
import SwiftUI
import WidgetKit

@main
struct ReupLiveBundle: WidgetBundle {
    var body: some Widget { ReupLiveActivity() }
}

struct ReupLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ReupAttributes.self) { ctx in
            LockCard(card: ctx.state.card, look: ctx.state.look)
                .activityBackgroundTint(Color(hex: ctx.state.look.bg).opacity(ctx.state.look.glass ? 0.6 : 1))
                .activitySystemActionForegroundColor(Color(hex: ctx.state.look.ink))
                .widgetURL(link(ctx.state.card))
        } dynamicIsland: { ctx in
            let c = ctx.state.card, l = ctx.state.look
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Tile(card: c, look: l, size: 44) }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(c.right).font(.system(size: 14, weight: .bold, design: .monospaced)).foregroundStyle(.white).padding(.top, 12)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.title).font(.system(size: 15, weight: .bold)).lineLimit(1)
                        Text(c.status).font(.system(size: 13, design: .monospaced)).foregroundStyle(shade(c, l))
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 10) { Bars(card: c, look: l); Buttons(card: c, look: l) }
                }
            } compactLeading: {
                Image("icon-" + l.icon).resizable().frame(width: 22, height: 22).clipShape(RoundedRectangle(cornerRadius: 6))
            } compactTrailing: {
                Text(short(c)).font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundStyle(shade(c, l))
            } minimal: {
                Image("icon-" + l.icon).resizable().frame(width: 22, height: 22).clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .widgetURL(link(c))
            .keylineTint(Color(hex: l.ac))
        }
    }
}

private func link(_ c: Card) -> URL? {
    var u = URLComponents()
    u.scheme = "reup"
    u.host = "open"
    u.queryItems = [URLQueryItem(name: "k", value: c.id)]
    return u.url
}

private func short(_ c: Card) -> String {
    c.kind == "offer" ? c.status.replacingOccurrences(of: "Offer ", with: "") : c.status == "Running low" ? "Low" : c.status == "Complete" ? "Done" : "Sold"
}

private func shade(_ c: Card, _ l: Look) -> Color {
    switch c.kind {
    case "offer": return Color(hex: l.of)
    case "low": return Color(hex: l.warn)
    case "live", "xsold": return Color(hex: l.ok)
    default: return Color(hex: l.ac)
    }
}

/// The same soft grid as the app, with its own strength.
struct GridLines: View {
    var look: Look
    var body: some View {
        Canvas { g, s in
            var p = Path()
            var x: CGFloat = 12
            while x < s.width { p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: s.height)); x += 26 }
            var y: CGFloat = 12
            while y < s.height { p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: s.width, y: y)); y += 26 }
            g.stroke(p, with: .color(Color(hex: look.ac).opacity(Double(look.grid) / 100)), lineWidth: 1)
        }
    }
}

struct Tile: View {
    var card: Card, look: Look, size: CGFloat
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.29)
            .fill(Color(hex: look.bg))
            .overlay(RoundedRectangle(cornerRadius: size * 0.29).fill(Color(hex: look.ac).opacity(0.18)))
            .overlay(Image("art-" + card.art).resizable().renderingMode(.template).foregroundStyle(Color(hex: look.ac)).padding(size * 0.24))
            .frame(width: size, height: size)
            .overlay(alignment: .bottomTrailing) {
                Image("icon-" + look.icon).resizable()
                    .frame(width: size * 0.46, height: size * 0.46)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.12))
                    .overlay(RoundedRectangle(cornerRadius: size * 0.12).stroke(Color(hex: look.bg), lineWidth: 2))
                    .offset(x: 5, y: 5)
            }
    }
}

struct Bars: View {
    var card: Card, look: Look
    var body: some View {
        if card.pct >= 0 {
            GeometryReader { g in
                Capsule().fill(Color(hex: look.ink).opacity(0.18))
                Capsule().fill(shade(card, look)).frame(width: max(6, g.size.width * CGFloat(card.pct) / 100))
            }.frame(height: 6)
        } else {
            HStack(spacing: 4) {
                ForEach(0..<max(1, min(card.seg, 12)), id: \.self) { i in
                    Capsule().fill(fill(i)).frame(height: 6)
                }
            }
        }
    }
    private func fill(_ i: Int) -> Color {
        if card.kind == "low" { return i < card.on ? Color(hex: look.warn) : Color(hex: look.ink).opacity(0.18) }
        if i < card.on { return Color(hex: look.ok) }
        if card.now == 1 && i == card.on { return Color(hex: look.ac) }
        return Color(hex: look.ink).opacity(0.18)
    }
}

struct Buttons: View {
    var card: Card, look: Look
    var body: some View {
        HStack(spacing: 8) {
            if card.kind == "sold" {
                big("Mark reposted", "repost", main: true)
                big("Later", "later", main: false)
            } else if card.kind == "offer" {
                big("Handled", "done", main: false)
            }
        }
    }
    private func big(_ t: String, _ act: String, main: Bool) -> some View {
        Button(intent: ReupButtonIntent(act: act, key: card.id)) {
            Text(t).font(.system(size: 14, weight: main ? .bold : .medium, design: .monospaced))
                .foregroundStyle(Color(hex: main ? look.on : look.ink))
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(RoundedRectangle(cornerRadius: 12).fill(main ? Color(hex: look.btn) : Color(hex: look.ink).opacity(0.12)))
        }.buttonStyle(.plain)
    }
}

struct LockCard: View {
    var card: Card, look: Look
    var body: some View {
        VStack(spacing: 11) {
            HStack(alignment: .center, spacing: 14) {
                Tile(card: card, look: look, size: 48)
                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(card.title).font(.system(size: 16, weight: .bold)).foregroundStyle(Color(hex: look.ink)).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(card.status).font(.system(size: 14, design: .monospaced)).foregroundStyle(shade(card, look)).lineLimit(1).layoutPriority(1)
                    }
                    Bars(card: card, look: look)
                    HStack {
                        Text(card.left).foregroundStyle(Color(hex: look.mute)).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(card.right).fontWeight(.bold).foregroundStyle(Color(hex: look.ink)).lineLimit(1).layoutPriority(1)
                    }.font(.system(size: 13, design: .monospaced))
                }
            }
            if card.kind == "sold" || card.kind == "offer" { Buttons(card: card, look: look) }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .background(GridLines(look: look))
    }
}
