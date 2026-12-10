import SwiftUI

enum BTSpacing {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 20
    static let xxl: CGFloat = 24
    static let xxxl: CGFloat = 32
}

enum BTRadius {
    static let sm: CGFloat = 6
    static let md: CGFloat = 10
    static let lg: CGFloat = 14
    static let xl: CGFloat = 20
    static let full: CGFloat = 999
}

// MARK: - BlockTalk icon set

import UIKit

/// BlockTalk's own line icons, drawn on a 24-point grid with one stroke weight
/// and rounded ends. They take the color of the text around them, and replace
/// the system emoji that used to sit in headings and labels.
enum BTIcon: CaseIterable {
    case pin, map, dice, flame, bolt, inbox, queued, locate

    /// Outlines, in 24x24 coordinates.
    var strokePath: Path {
        var p = Path()
        switch self {
        case .pin:
            p.move(to: CGPoint(x: 12, y: 21.5))
            p.addCurve(to: CGPoint(x: 5.5, y: 10.5), control1: CGPoint(x: 12, y: 21.5), control2: CGPoint(x: 5.5, y: 15.6))
            p.addArc(center: CGPoint(x: 12, y: 10.5), radius: 6.5, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
            p.addCurve(to: CGPoint(x: 12, y: 21.5), control1: CGPoint(x: 18.5, y: 15.6), control2: CGPoint(x: 12, y: 21.5))
            p.closeSubpath()
        case .map:
            p.addLines([CGPoint(x: 3.5, y: 6.5), CGPoint(x: 9, y: 4.5), CGPoint(x: 15, y: 6.5), CGPoint(x: 20.5, y: 4.5),
                        CGPoint(x: 20.5, y: 17.5), CGPoint(x: 15, y: 19.5), CGPoint(x: 9, y: 17.5), CGPoint(x: 3.5, y: 19.5)])
            p.closeSubpath()
            p.move(to: CGPoint(x: 9, y: 4.5)); p.addLine(to: CGPoint(x: 9, y: 17.5))
            p.move(to: CGPoint(x: 15, y: 6.5)); p.addLine(to: CGPoint(x: 15, y: 19.5))
        case .dice:
            p.addRoundedRect(in: CGRect(x: 4, y: 4, width: 16, height: 16), cornerSize: CGSize(width: 4.5, height: 4.5))
        case .flame:
            p.move(to: CGPoint(x: 12.4, y: 2.8))
            p.addCurve(to: CGPoint(x: 17.5, y: 13), control1: CGPoint(x: 12.9, y: 6), control2: CGPoint(x: 17.5, y: 7.8))
            p.addArc(center: CGPoint(x: 12, y: 13), radius: 5.5, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
            p.addCurve(to: CGPoint(x: 8.7, y: 8.2), control1: CGPoint(x: 6.5, y: 10.9), control2: CGPoint(x: 7.5, y: 9.3))
            p.addCurve(to: CGPoint(x: 10.7, y: 11.1), control1: CGPoint(x: 8.8, y: 9.8), control2: CGPoint(x: 9.6, y: 10.8))
            p.addCurve(to: CGPoint(x: 12.4, y: 2.8), control1: CGPoint(x: 10.4, y: 8.1), control2: CGPoint(x: 10.9, y: 5.1))
            p.closeSubpath()
        case .bolt:
            p.addLines([CGPoint(x: 13.5, y: 2.5), CGPoint(x: 5.5, y: 13.5), CGPoint(x: 11, y: 13.5), CGPoint(x: 10, y: 21.5),
                        CGPoint(x: 18, y: 10.5), CGPoint(x: 12.5, y: 10.5)])
            p.closeSubpath()
        case .inbox:
            p.addLines([CGPoint(x: 4, y: 13.5), CGPoint(x: 6.4, y: 5.5), CGPoint(x: 17.6, y: 5.5), CGPoint(x: 20, y: 13.5),
                        CGPoint(x: 20, y: 19.5), CGPoint(x: 4, y: 19.5)])
            p.closeSubpath()
            p.move(to: CGPoint(x: 4, y: 13.5)); p.addLine(to: CGPoint(x: 8.7, y: 13.5))
            p.addArc(center: CGPoint(x: 12, y: 13.5), radius: 3.3, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: true)
            p.addLine(to: CGPoint(x: 20, y: 13.5))
        case .queued:
            p.addEllipse(in: CGRect(x: 3.5, y: 3.5, width: 17, height: 17))
            p.move(to: CGPoint(x: 12, y: 7.5)); p.addLine(to: CGPoint(x: 12, y: 12)); p.addLine(to: CGPoint(x: 15, y: 14))
        case .locate:
            p.addEllipse(in: CGRect(x: 5.5, y: 5.5, width: 13, height: 13))
            p.move(to: CGPoint(x: 12, y: 2.5)); p.addLine(to: CGPoint(x: 12, y: 5.5))
            p.move(to: CGPoint(x: 12, y: 18.5)); p.addLine(to: CGPoint(x: 12, y: 21.5))
            p.move(to: CGPoint(x: 2.5, y: 12)); p.addLine(to: CGPoint(x: 5.5, y: 12))
            p.move(to: CGPoint(x: 18.5, y: 12)); p.addLine(to: CGPoint(x: 21.5, y: 12))
        }
        return p
    }

    /// Solid details (dots), in 24x24 coordinates. Empty for most icons.
    var fillPath: Path {
        var p = Path()
        func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
            p.addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
        }
        switch self {
        case .pin: dot(12, 10.5, 2.1)
        case .dice: dot(8.6, 8.6, 1.25); dot(12, 12, 1.25); dot(15.4, 15.4, 1.25)
        case .locate: dot(12, 12, 2)
        default: break
        }
        return p
    }

    /// Stroke weight for an icon drawn at `size` points. Never thinner than
    /// about a point, so the small label sizes still read.
    static func lineWidth(for size: CGFloat) -> CGFloat { max(1.75 * size / 24, 1.1) }

    /// The icon as a template image, for use inside a `Text` run. It is tinted
    /// by the text's foreground color.
    func inlineImage(size: CGFloat) -> Image {
        let scale = size / 24
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size))
        let image = renderer.image { context in
            let c = context.cgContext
            var t = CGAffineTransform(scaleX: scale, y: scale)
            c.setLineWidth(Self.lineWidth(for: size))
            c.setLineCap(.round)
            c.setLineJoin(.round)
            c.setStrokeColor(UIColor.black.cgColor)
            c.setFillColor(UIColor.black.cgColor)
            if let stroke = strokePath.cgPath.copy(using: &t) { c.addPath(stroke); c.strokePath() }
            if let fill = fillPath.cgPath.copy(using: &t) { c.addPath(fill); c.fillPath() }
        }
        return Image(uiImage: image.withRenderingMode(.alwaysTemplate)).renderingMode(.template)
    }
}

/// One icon from the set, sized in points, in the current foreground color.
struct BTIconView: View {
    let icon: BTIcon
    var size: CGFloat = 16

    var body: some View {
        let t = CGAffineTransform(scaleX: size / 24, y: size / 24)
        ZStack {
            icon.strokePath.applying(t)
                .stroke(style: StrokeStyle(lineWidth: BTIcon.lineWidth(for: size), lineCap: .round, lineJoin: .round))
            icon.fillPath.applying(t).fill()
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// An icon followed by a title. Font, tracking and color set on the label
/// apply to both, so it drops in where a `Text` with an emoji used to be.
struct BTIconLabel: View {
    let icon: BTIcon
    let title: String
    var iconSize: CGFloat = 16
    var spacing: CGFloat = 6
    /// Tints the icon alone. Nil keeps it the same color as the title.
    var iconColor: Color? = nil

    var body: some View {
        HStack(spacing: spacing) {
            if let iconColor {
                BTIconView(icon: icon, size: iconSize).foregroundStyle(iconColor)
            } else {
                BTIconView(icon: icon, size: iconSize)
            }
            Text(title)
        }
    }
}

#Preview("Icon set") {
    ZStack {
        Color.btBg.ignoresSafeArea()
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                ForEach(Array(BTIcon.allCases.enumerated()), id: \.offset) { _, icon in
                    BTIconView(icon: icon, size: 28)
                }
            }
            .foregroundStyle(Color.btLime)
            BTIconLabel(icon: .flame, title: "All of NYC", iconSize: 17, spacing: 7)
                .font(BTFont.bodyBold(size: 16)).foregroundStyle(Color.btText)
            BTIconLabel(icon: .bolt, title: "AUTHORITY", iconSize: 11, spacing: 5)
                .font(BTFont.monoBold(size: 10)).tracking(1).foregroundStyle(Color.btText3)
        }
        .padding()
    }
}
