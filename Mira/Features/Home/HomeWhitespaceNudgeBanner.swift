import SwiftUI

struct HomeWhitespaceNudgeBanner: View {
    let nudge: WhitespaceGoalNudge
    let palette: MiraThemePalette

    private var fill: Color { palette.accentSoft.opacity(0.65) }

    var body: some View {
        Group {
            if palette.isCatSkin {
                HStack(spacing: MiraSpacing.sm) {
                    MiraCatView(mood: .thinking, size: 38)
                        .accessibilityHidden(true)
                    copy
                        .padding(.horizontal, MiraSpacing.md)
                        .padding(.vertical, MiraSpacing.sm)
                        .background(fill, in: RoundedRectangle(cornerRadius: MiraRadius.small))
                        .background(alignment: .leading) {
                            BubbleTail()
                                .fill(fill)
                                .frame(width: 7, height: 10)
                                .offset(x: -7)
                        }
                }
            } else {
                HStack(spacing: MiraSpacing.sm) {
                    Image(systemName: "sparkles")
                        .font(.subheadline)
                        .foregroundStyle(palette.accent)
                        .accessibilityHidden(true)
                    copy
                }
                .padding(.horizontal, MiraSpacing.md)
                .padding(.vertical, MiraSpacing.sm)
                .background(fill, in: RoundedRectangle(cornerRadius: MiraRadius.small))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("homeWhitespaceNudgeBanner")
    }

    private var copy: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(nudge.message)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.primaryText)
            if let detail = nudge.detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct BubbleTail: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.closeSubpath()
        }
    }
}
