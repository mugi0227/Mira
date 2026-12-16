import SwiftUI

enum HomeConcept: String {
    case standard, journal, lake

    static var launchSelection: Self? {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-homeConcept"), arguments.indices.contains(index + 1) {
            return Self(rawValue: arguments[index + 1])
        }
        #endif
        return nil
    }

    func paper(_ palette: MiraThemePalette) -> Color {
        if self == .standard || palette.isDark { return palette.background }
        return self == .journal ? Color(hex: 0xFFFCF5) : Color(hex: 0xF4F9FF)
    }
}

struct ConceptMasthead<StandardHeading: View, Actions: View>: View {
    let style: HomeConcept
    let palette: MiraThemePalette
    let month: Date
    let vertical: Bool
    let changeMonth: (Int) -> Void
    let today: () -> Void
    @ViewBuilder let standardHeading: () -> StandardHeading
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(spacing: 0) {
            if style == .standard {
                standardHeading()
            } else {
                heading
                    .layoutPriority(1)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(month.japaneseMonthTitle)
                    .accessibilityIdentifier("homeMonthHeading")
            }
            if style == .journal {
                PressedLeaf()
                    .frame(maxWidth: .infinity, maxHeight: 68)
                    .accessibilityHidden(true)
            } else {
                Spacer(minLength: 4)
            }
            VStack(alignment: .trailing, spacing: 0) {
                HStack(spacing: 4, content: actions)
                    .fixedSize()
                    .padding(.leading, style == .lake ? 8 : 0)
                    .background(palette.surface.opacity(style == .lake ? 0.9 : 0), in: Capsule())
                HStack(spacing: 0) {
                    pager(-1)
                    Button("今日", action: today)
                        .font(.subheadline.bold())
                        .frame(minWidth: 48, minHeight: 44)
                    pager(1)
                }
                .foregroundStyle(style == .lake ? .white : palette.accent)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 4)
        .background {
            if style == .lake {
                LakeSunrise().ignoresSafeArea(edges: .top)
            }
        }
        .overlay(alignment: .bottom) {
            if style == .journal {
                Rectangle().fill(palette.primaryText).frame(height: 1).padding(.horizontal, 12)
            }
        }
    }

    @ViewBuilder private var heading: some View {
        let number = Calendar.mira.component(.month, from: month)
        let year = DateFormatter.mira("yyyy").string(from: month)
        if style == .journal {
            HStack(alignment: .center, spacing: 8) {
                Text(String(format: "%02d", number))
                    .font(.custom("BodoniSvtyTwoITCTT-Book", fixedSize: 60))
                    .tracking(-3)
                    .fixedSize()
                VStack(alignment: .leading, spacing: 3) {
                    Text(year)
                        .font(.system(size: 13, weight: .semibold, design: .serif))
                        .tracking(2)
                        .foregroundStyle(palette.secondaryText)
                    Text(month.formatted(.dateTime.month(.wide).locale(Locale(identifier: "en_US"))))
                        .font(.system(size: 16, weight: .medium, design: .serif).italic())
                }
            }
            .foregroundStyle(palette.primaryText)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Text(year)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .tracking(3)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("\(number)").font(.system(size: 46, weight: .bold, design: .rounded))
                    Text("月").font(.title2.bold())
                }
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.22), radius: 5)
        }
    }

    private func pager(_ offset: Int) -> some View {
        Button { changeMonth(offset) } label: {
            Image(systemName: vertical
                ? (offset < 0 ? "chevron.up" : "chevron.down")
                : (offset < 0 ? "chevron.left" : "chevron.right"))
                .font(.subheadline.bold())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(offset < 0 ? "前の月" : "次の月")
    }
}

private struct PressedLeaf: View {
    var body: some View {
        Canvas { context, size in
            let scale = min(1, size.width / 56)
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.scaleBy(x: scale, y: scale)
            context.rotate(by: .degrees(23))
            var stem = Path()
            stem.move(to: CGPoint(x: -3, y: 32))
            stem.addQuadCurve(to: CGPoint(x: 0, y: -19), control: CGPoint(x: 4, y: 7))
            context.stroke(stem, with: .color(Color(hex: 0x99824D)), lineWidth: 1)
            for (index, angle) in [62.0, -53, 46, -58, 5].enumerated() {
                var leaf = context
                leaf.translateBy(x: 1, y: 15 - CGFloat(index) * 8)
                leaf.rotate(by: .degrees(angle))
                let height = CGFloat(-24 + index * 2)
                var outline = Path()
                outline.move(to: .zero)
                outline.addQuadCurve(to: CGPoint(x: 0, y: height), control: CGPoint(x: 10, y: -11))
                outline.addQuadCurve(to: .zero, control: CGPoint(x: -8, y: -8))
                leaf.fill(outline, with: .color(Color(hex: index.isMultiple(of: 2) ? 0x879C82 : 0xC7A96E)))
                leaf.stroke(Path(CGRect(x: 0, y: height + 4, width: 0.3, height: -height - 4)),
                            with: .color(.white.opacity(0.6)), lineWidth: 0.5)
            }
        }
    }
}

private struct LakeSunrise: View {
    var body: some View {
        Canvas { context, size in
            let width = size.width
            let horizon = size.height * 0.78
            let sun = CGPoint(x: width * 0.44, y: horizon - 19)
            let sky = Path(CGRect(origin: .zero, size: size))
            context.fill(sky, with: .linearGradient(
                Gradient(colors: [Color(hex: 0x294C83), Color(hex: 0x798DD2), Color(hex: 0xFFBC9C)]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: horizon)
            ))
            context.fill(sky, with: .radialGradient(
                Gradient(colors: [Color(hex: 0xFFE8AE), .clear]),
                center: sun, startRadius: 14, endRadius: 90
            ))
            context.fill(Path(ellipseIn: CGRect(x: sun.x - 15, y: sun.y - 15, width: 30, height: 30)),
                         with: .color(Color(hex: 0xFFFADE)))
            for offset in [CGPoint(x: -29, y: -23), CGPoint(x: -15, y: -27), CGPoint(x: -38, y: -33)] {
                let x = sun.x + offset.x
                let y = sun.y + offset.y
                var wings = Path()
                wings.move(to: CGPoint(x: x - 5, y: y - 1))
                wings.addQuadCurve(to: CGPoint(x: x, y: y + 1), control: CGPoint(x: x - 1, y: y - 1))
                wings.addQuadCurve(to: CGPoint(x: x + 5, y: y - 2), control: CGPoint(x: x + 2, y: y - 2))
                context.stroke(wings, with: .color(Color(hex: 0x294C83)), lineWidth: 1)
            }

            func ridge(_ points: [(CGFloat, CGFloat)], color: UInt32) {
                guard let start = points.first, let end = points.last else { return }
                var path = Path()
                path.move(to: CGPoint(x: width * start.0, y: size.height))
                for (x, y) in points { path.addLine(to: CGPoint(x: width * x, y: horizon - y)) }
                path.addLine(to: CGPoint(x: width * end.0, y: size.height))
                context.fill(path, with: .color(Color(hex: color)))
            }
            ridge([(0, 54), (0.14, 60), (0.24, 35), (0.28, 40), (0.39, 13), (0.45, 8),
                   (0.52, 14), (0.57, 25), (0.61, 20), (0.7, 44), (0.8, 26), (1, 60)], color: 0x958CB6)
            ridge([(0, 59), (0.18, 40), (0.25, 23), (0.32, 21), (0.47, 0),
                   (0.59, 9), (0.71, 23), (0.83, 19), (1, 55)], color: 0x556FA5)
            let water = CGRect(x: 0, y: horizon, width: width, height: size.height - horizon)
            context.fill(Path(water), with: .linearGradient(
                Gradient(colors: [Color(hex: 0x8CBFE1), Color(hex: 0x386696)]),
                startPoint: CGPoint(x: 0, y: horizon), endPoint: CGPoint(x: 0, y: size.height)
            ))
            for index in 0..<10 {
                let length = CGFloat((index * 17) % 36 + 6)
                let rect = CGRect(x: sun.x - length / 2 + sin(CGFloat(index) * 4) * 6,
                                  y: horizon + CGFloat(index) * 3, width: length, height: 1)
                context.fill(Path(rect), with: .color(.white.opacity(0.7)))
            }
            ridge([(0, 50), (0.1, 34), (0.18, 31), (0.27, 10), (0.36, -4),
                   (0.24, -10), (0.3, -13), (0.16, -22), (0.11, -40)], color: 0x304E7A)
            ridge([(0.63, -40), (0.53, -24), (0.61, -17), (0.49, -9), (0.63, 7),
                   (0.74, 26), (0.83, 21), (1, 52)], color: 0x243E68)
        }
        .accessibilityHidden(true)
    }
}

struct LakeDayWater: View {
    let fraction: Double
    let palette: MiraThemePalette
    let isToday: Bool

    var body: some View {
        Canvas { context, size in
            let y = size.height * (1 - fraction)
            var path = Path()
            path.move(to: CGPoint(x: 0, y: y))
            let wave = min(10, y, size.height - y)
            path.addCurve(to: CGPoint(x: size.width, y: y),
                          control1: CGPoint(x: size.width * 0.4, y: y - wave),
                          control2: CGPoint(x: size.width * 0.6, y: y + wave))
            path.addLine(to: CGPoint(x: size.width, y: size.height))
            path.addLine(to: CGPoint(x: 0, y: size.height))
            path.closeSubpath()
            context.fill(path, with: .linearGradient(
                Gradient(colors: [Color(hex: 0x76DAD3), Color(hex: 0x5096F1)]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)
            ))
        }
        .opacity(isToday ? 0.54 : 0.25)
        .background(isToday ? palette.accentSoft : palette.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct LakeDayReading: View {
    let whitespace: DayWhitespace
    let items: [CalendarItemSnapshot]
    let tentativeCount: Int
    let palette: MiraThemePalette
    let direction: WhitespaceMeterDirection

    var body: some View {
        let minutes = direction == .remaining ? whitespace.availableMinutes
            : whitespace.awakeMinutes - whitespace.availableMinutes
        VStack(spacing: 4) {
            Text(minutes % 60 == 0 ? "\(minutes / 60)h" : String(format: "%d:%02d", minutes / 60, minutes % 60))
                .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(palette.accent)
            HStack(spacing: 3) {
                ForEach(items.prefix(3)) { item in
                    Circle().fill(item.colorTag.map(palette.bar(for:)) ?? palette.success)
                        .frame(width: 6, height: 6)
                }
                if tentativeCount > 0 {
                    Circle().strokeBorder(palette.warning, lineWidth: 1.5).frame(width: 6, height: 6)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }
}
