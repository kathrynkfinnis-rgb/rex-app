import UIKit
import SwiftUI

/// Dec 6 — the pins, drawn.
///
/// MapKit gave us `MKMarkerAnnotationView`: a balloon, a tint, a glyph and a
/// collision box, all for free. Google gives you a `UIImage` and a point on it
/// to pin to the map, so everything that balloon did has to be drawn here.
///
/// The style is "Light", from the pin sheet: a white disc with a coloured ring
/// and a coloured icon, and the place itself marked by a small coloured dot
/// below it. The disc floats; the dot is the address. It is the quietest of
/// the options and the one closest to a map whose job is to let you see the
/// streets under the pins — which matters more here than on most maps, because
/// Rex's basemap has had its own points of interest taken off it (see
/// GoogleMapView.applyStyle) and the pins are now the only marks on it.
///
/// Every piece of art is cached. A London map is several hundred markers and
/// each asks for its image on every reclustering pass; rendering a disc that
/// many times a second is the kind of thing that makes a map feel cheap. The
/// cache key is exactly what the drawing depends on and nothing else, so two
/// pins the same colour with the same glyph share one bitmap.
enum RexMapMarkerArt {

    /// An image and where on it the map's coordinate sits, as Google wants it:
    /// a unit square, (0,0) top-left, (1,1) bottom-right.
    struct Art {
        let image: UIImage
        let anchor: CGPoint
    }

    // MARK: - Geometry

    private static let disc: CGFloat = 32
    private static let ring: CGFloat = 2.5
    /// The dot below the disc, which is the thing actually standing on the
    /// place. Everything else hangs off it.
    private static let dot: CGFloat = 7
    private static let dotGap: CGFloat = 3
    /// Room for the disc's shadow, which would otherwise be clipped by the
    /// edge of the bitmap.
    private static let shadowPad: CGFloat = 3
    /// The focus ring, outside the disc — 9 points of clearance each side.
    private static let ringPad: CGFloat = 9
    private static let labelGap: CGFloat = 6
    private static let labelMaxWidth: CGFloat = 112

    private static var cache: [String: Art] = [:]

    private static var pinHeight: CGFloat { disc + dotGap + dot }

    // MARK: - A place

    /// One pin: white disc, coloured ring, coloured glyph, coloured dot — and
    /// optionally a focus ring around it and a name beside it.
    ///
    /// The name is drawn into the same bitmap rather than carried on a second
    /// marker. Two markers would be two things for Google to lay out, two
    /// things to tap, and two things that can drift apart; one bitmap cannot.
    static func pin(
        tint: UIColor,
        symbol: String?,
        focused: Bool,
        name: String?
    ) -> Art {
        let key = "p|\(tint.rexKey)|\(symbol ?? "-")|\(focused)|\(name ?? "-")"
        if let hit = cache[key] { return hit }

        let label: NSAttributedString? = name.map {
            NSAttributedString(string: $0, attributes: [
                .font: UIFont.systemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: UIColor(RexColor.foreground),
            ])
        }
        var labelSize = label?.size() ?? .zero
        labelSize.width = min(labelSize.width, labelMaxWidth)
        let plateWidth = labelSize.width > 0 ? labelSize.width + 12 : 0
        let plateHeight = labelSize.height > 0 ? labelSize.height + 6 : 0

        let pad = shadowPad + (focused ? ringPad : 0)
        let canvas = CGSize(
            width: pad * 2 + disc + (plateWidth > 0 ? labelGap + plateWidth : 0),
            height: max(pad * 2 + pinHeight, plateHeight)
        )
        let originX = pad
        let originY = (canvas.height - pinHeight) / 2
        let centre = CGPoint(x: originX + disc / 2, y: originY + disc / 2)
        let dotCentre = CGPoint(x: centre.x, y: originY + disc + dotGap + dot / 2)

        let image = UIGraphicsImageRenderer(size: canvas).image { context in
            if focused {
                // Nov 29 — "when you click view on map from a place card, the
                // pin is not highlighted, so it is not obvious which pin it
                // is." A ring in the pin's own colour, behind everything.
                let halo = CGRect(
                    x: centre.x - (disc / 2 + ringPad),
                    y: centre.y - (disc / 2 + ringPad),
                    width: disc + ringPad * 2,
                    height: disc + ringPad * 2
                )
                let path = UIBezierPath(ovalIn: halo)
                tint.withAlphaComponent(0.16).setFill()
                path.fill()
                tint.withAlphaComponent(0.55).setStroke()
                path.lineWidth = 3
                path.stroke()
            }

            if plateWidth > 0, let label {
                let plate = CGRect(
                    x: originX + disc + labelGap,
                    y: centre.y - plateHeight / 2,
                    width: plateWidth,
                    height: plateHeight
                )
                let rounded = UIBezierPath(roundedRect: plate, cornerRadius: 7)
                UIColor(RexColor.card).withAlphaComponent(0.95).setFill()
                rounded.fill()
                label.draw(in: plate.insetBy(dx: 6, dy: 3))
            }

            // The dot first, so the disc's shadow falls across it rather than
            // the dot sitting on top of the shadow.
            tint.setFill()
            UIBezierPath(ovalIn: CGRect(
                x: dotCentre.x - dot / 2, y: dotCentre.y - dot / 2,
                width: dot, height: dot
            )).fill()

            // A white disc on a near-white basemap needs both the ring and a
            // little shadow to read at all; the ring alone looks like a hole.
            let body = UIBezierPath(ovalIn: CGRect(
                x: originX, y: originY, width: disc, height: disc
            ))
            context.cgContext.saveGState()
            context.cgContext.setShadow(
                offset: CGSize(width: 0, height: 1),
                blur: 3,
                color: UIColor.black.withAlphaComponent(0.22).cgColor
            )
            UIColor.white.setFill()
            body.fill()
            context.cgContext.restoreGState()

            tint.setStroke()
            body.lineWidth = ring
            body.stroke()

            if let symbol,
               let glyph = UIImage(systemName: symbol)?
                .withConfiguration(UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold))
                .withTintColor(tint, renderingMode: .alwaysOriginal) {
                glyph.draw(in: CGRect(
                    x: centre.x - glyph.size.width / 2,
                    y: centre.y - glyph.size.height / 2,
                    width: glyph.size.width,
                    height: glyph.size.height
                ))
            }
        }

        let art = Art(
            image: image,
            anchor: CGPoint(x: dotCentre.x / canvas.width, y: dotCentre.y / canvas.height)
        )
        cache[key] = art
        return art
    }

    // MARK: - A group

    /// The numbered bubble, in the same clothes as a pin: white disc, Rex
    /// green ring, green count, green dot. Same shape language, so a map of
    /// pins and bubbles reads as one system rather than two.
    static func cluster(count: Int) -> Art {
        let text = count > 99 ? "99+" : "\(count)"
        let key = "c|\(text)"
        if let hit = cache[key] { return hit }

        let tint = UIColor(RexColor.primary)
        let canvas = CGSize(
            width: disc + shadowPad * 2,
            height: pinHeight + shadowPad * 2
        )
        let originX = shadowPad
        let originY = shadowPad
        let centre = CGPoint(x: originX + disc / 2, y: originY + disc / 2)
        let dotCentre = CGPoint(x: centre.x, y: originY + disc + dotGap + dot / 2)

        let image = UIGraphicsImageRenderer(size: canvas).image { context in
            tint.setFill()
            UIBezierPath(ovalIn: CGRect(
                x: dotCentre.x - dot / 2, y: dotCentre.y - dot / 2,
                width: dot, height: dot
            )).fill()

            let body = UIBezierPath(ovalIn: CGRect(
                x: originX, y: originY, width: disc, height: disc
            ))
            context.cgContext.saveGState()
            context.cgContext.setShadow(
                offset: CGSize(width: 0, height: 1),
                blur: 3,
                color: UIColor.black.withAlphaComponent(0.22).cgColor
            )
            UIColor.white.setFill()
            body.fill()
            context.cgContext.restoreGState()

            tint.setStroke()
            body.lineWidth = ring
            body.stroke()

            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: count > 99 ? 11 : 13, weight: .bold),
                .foregroundColor: tint,
            ]
            let measured = text.size(withAttributes: attributes)
            text.draw(
                at: CGPoint(
                    x: centre.x - measured.width / 2,
                    y: centre.y - measured.height / 2
                ),
                withAttributes: attributes
            )
        }

        let art = Art(
            image: image,
            anchor: CGPoint(x: dotCentre.x / canvas.width, y: dotCentre.y / canvas.height)
        )
        cache[key] = art
        return art
    }

    // MARK: - A branch nobody has been to

    /// Oct 5 — "a branch nobody's been to should read as 'here, but nobody
    /// vouches for it' at a glance." A dashed ring on nothing, which no other
    /// thing on the map uses: shape carries where tint does not, and it keeps
    /// working for anyone who cannot separate the two colours.
    ///
    /// It was already a white disc with a coloured ring, which is why it needs
    /// no restyling to sit beside the new pins — the dashes are what say it is
    /// a different kind of claim.
    static func ghost(tint: UIColor) -> Art {
        let key = "g|\(tint.rexKey)"
        if let hit = cache[key] { return hit }

        let size = CGSize(width: 18, height: 18)
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            let path = UIBezierPath(
                ovalIn: CGRect(origin: .zero, size: size).insetBy(dx: 2.5, dy: 2.5)
            )
            UIColor.white.withAlphaComponent(0.9).setFill()
            path.fill()
            path.lineWidth = 2
            path.setLineDash([3, 2.5], count: 2, phase: 0)
            tint.setStroke()
            path.stroke()
        }
        let art = Art(image: image, anchor: CGPoint(x: 0.5, y: 0.5))
        cache[key] = art
        return art
    }
}

private extension UIColor {
    /// A stable string for a colour, for cache keys. `description` is not
    /// promised to be stable across OS versions; the components are.
    var rexKey: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "%.3f-%.3f-%.3f-%.3f", r, g, b, a)
    }
}
