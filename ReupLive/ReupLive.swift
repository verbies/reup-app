import ActivityKit
import SwiftUI
import WidgetKit

@main
struct ReupLiveBundle: WidgetBundle {
    var body: some Widget { ReupHub() }
}

struct ReupHub: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ReupCard.self) { ctx in
            let cards = current(ctx.state.cards, ctx.isStale)
            Group {
                if let c = cards.first { LockCard(card: c, more: cards.count - 1, look: ctx.state.look) } else { Idle(look: ctx.state.look) }
            }
            .activityBackgroundTint(Color(hex: ctx.state.look.bg).opacity(ctx.state.look.glass ? 0.6 : 1))
            .activitySystemActionForegroundColor(Color(hex: ctx.state.look.ink))
            .widgetURL(link(cards.first))
        } dynamicIsland: { ctx in
            let cards = current(ctx.state.cards, ctx.isStale), c = cards.first, l = ctx.state.look
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Tile(card: c, look: l, size: 44) }
                DynamicIslandExpandedRegion(.center) {
                    Text(c?.headline ?? "Watching for sales").font(.system(size: 15, weight: .bold)).lineLimit(3).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if let c { VStack(spacing: 9) { Detail(card: c, more: cards.count - 1, look: l); Buttons(card: c, look: l) } }
                }
            } compactLeading: {
                Badge(look: l, size: 22)
            } compactTrailing: {
                if let c {
                    Text(short(c)).font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundStyle(shade(c, l))
                } else {
                    Circle().fill(Color(hex: l.ok)).frame(width: 7, height: 7)
                }
            } minimal: {
                Badge(look: l, size: 22)
            }
            .widgetURL(link(c))
            .keylineTint(Color(hex: l.ac))
        }
    }
}

/// iPhone redraws the card by itself when an offer's time is up, even if Reup is asleep.
private func current(_ c: [Card], _ stale: Bool) -> [Card] { stale ? c.filter { ($0.exp ?? 0) == 0 } : c }

private func link(_ c: Card?) -> URL? {
    var u = URLComponents()
    u.scheme = "reup"
    u.host = "open"
    u.queryItems = [URLQueryItem(name: "k", value: c?.id ?? ""), URLQueryItem(name: "t", value: c.map { $0.kind == "offer" || $0.kind == "msg" ? "msg" : $0.act == "repost" ? "make" : "" } ?? "")]
    return u.url
}

private func shade(_ c: Card, _ l: Look) -> Color { Color(hex: ["offer": l.of, "msg": l.ac, "fb": l.warn][c.kind] ?? l.ok) }
private func symbol(_ c: Card) -> String? { ["msg": "bubble.left.fill", "fb": "star.fill"][c.kind] }
private func short(_ c: Card) -> String { ["offer": "Offer", "msg": "Message", "fb": "Feedback"][c.kind] ?? (c.count > 1 ? "Sold \(c.count)" : "Sold") }

struct Badge: View {
    let look: Look
    let size: CGFloat
    var body: some View { Image("icon-" + look.icon).resizable().frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: size * 0.26)) }
}

/// The same soft grid as the app, with its own strength.
struct GridLines: View {
    let look: Look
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
    let card: Card?
    let look: Look
    let size: CGFloat
    var body: some View {
        if let card {
            RoundedRectangle(cornerRadius: size * 0.29)
                .fill(Color(hex: look.bg))
                .overlay(RoundedRectangle(cornerRadius: size * 0.29).fill(Color(hex: look.ac).opacity(0.18)))
                .overlay {
                    if let s = symbol(card) {
                        Image(systemName: s).font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(shade(card, look))
                    } else {
                        Image("art-" + card.art).resizable().renderingMode(.template).foregroundStyle(Color(hex: look.ac)).padding(size * 0.24)
                    }
                }
                .frame(width: size, height: size)
                .overlay(alignment: .bottomTrailing) {
                    Badge(look: look, size: size * 0.44).padding(2).background(RoundedRectangle(cornerRadius: size * 0.14).fill(Color(hex: look.bg))).offset(x: 5, y: 5)
                }
                .overlay(alignment: .topLeading) {
                    if card.count > 1 {
                        Text("\(card.count)").font(.system(size: 12, weight: .heavy, design: .monospaced)).foregroundStyle(Color(hex: look.on))
                            .frame(minWidth: 20, minHeight: 20).background(Capsule().fill(Color(hex: look.btn))).offset(x: -6, y: -6)
                    }
                }
        } else { Badge(look: look, size: size) }
    }
}

struct Detail: View {
    let card: Card
    let more: Int
    let look: Look
    var body: some View {
        VStack(spacing: 6) {
            if card.pct >= 0 {
                GeometryReader { g in
                    Capsule().fill(Color(hex: look.ink).opacity(0.18))
                    Capsule().fill(shade(card, look)).frame(width: max(6, g.size.width * CGFloat(card.pct) / 100))
                }.frame(height: 5)
            }
            HStack {
                Text(card.left).foregroundStyle(Color(hex: look.mute)).lineLimit(card.kind == "msg" || card.kind == "fb" ? 2 : 1)
                Spacer(minLength: 8)
                Text(more > 0 ? "\(card.right) +\(more) more" : card.right).fontWeight(.bold).foregroundStyle(Color(hex: look.ink)).lineLimit(1).layoutPriority(1)
            }.font(.system(size: 13, design: .monospaced))
        }
    }
}

struct Buttons: View {
    let card: Card
    let look: Look
    var body: some View {
        HStack(spacing: 8) {
            if card.act == "repost" {
                big("Mark reposted", "repost", main: true)
                big("Later", "later", main: false)
            } else {
                big(card.kind == "offer" ? "Handled" : card.kind == "msg" ? "Got it" : "Nice", "done", main: false)
            }
        }
    }
    private func big(_ t: String, _ act: String, main: Bool) -> some View {
        Button(intent: ReupButtonIntent(act: act, key: card.id)) {
            Text(t).font(.system(size: 14, weight: main ? .bold : .medium, design: .monospaced))
                .foregroundStyle(Color(hex: main ? look.on : look.ink))
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(RoundedRectangle(cornerRadius: 12).fill(main ? Color(hex: look.btn) : Color(hex: look.ink).opacity(0.12)))
        }.buttonStyle(.plain)
    }
}

struct Idle: View {
    let look: Look
    var body: some View {
        HStack(spacing: 10) {
            Badge(look: look, size: 26)
            Text("Watching for sales and offers").font(.system(size: 14, design: .monospaced)).foregroundStyle(Color(hex: look.mute))
            Spacer(minLength: 0)
            Circle().fill(Color(hex: look.ok)).frame(width: 7, height: 7)
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        .background(GridLines(look: look))
    }
}

struct LockCard: View {
    let card: Card
    let more: Int
    let look: Look
    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .center, spacing: 14) {
                Tile(card: card, look: look, size: 46)
                VStack(alignment: .leading, spacing: 6) {
                    Text(card.headline).font(.system(size: 16, weight: .bold)).foregroundStyle(Color(hex: look.ink)).lineLimit(2).minimumScaleFactor(0.85)
                    Detail(card: card, more: more, look: look)
                }
            }
            Buttons(card: card, look: look)
        }
        .padding(.horizontal, 16).padding(.vertical, 13)
        .background(GridLines(look: look))
    }
}
