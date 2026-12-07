import SwiftUI

/// Oct 13 — the rebrand's page header, shared by item pages, trips and
/// collections.
///
/// One shape everywhere: a painted band for the category, a wavy edge where
/// the page's own ground cuts into it, and the thing's own artwork resting on
/// that edge — a book's jacket, a film's poster, a place's photo.
///
/// The artwork sits ON the band rather than beside the title, which is the one
/// decision here worth writing down. Beside it, the title gets whatever width
/// the card leaves: 212pt on a 390pt screen, and "The Correspondent" is 340pt
/// of Archivo Black at the size this design is built around. No type size
/// resolves that — one of the two has to have the width, and on a page whose
/// whole point is a heavy display face, it is the title.
///
/// Every number below is shared on purpose. The thumbnail crosses the wave on
/// every page and stops short of the title's first line on every page, so the
/// four screens line up when you flick between them.
/// Oct 14 — two bands, chosen by what the thing actually has.
///
/// "The picture should be no more than 20% of the screen. Currently looks to be
/// about 40%." It was 330pt, which on a phone is two fifths of everything
/// before you reach a word. A texture needs no more than a fifth.
///
/// "If there are uploaded photos for trips / places, please can you use those
/// in a concertina type effect… might need more space if we are doing that
/// though, perhaps 30%?" Photos earn the room; a flat pattern does not.
enum RexHeaderMetrics {
    /// A texture: one tinted pattern per category, behind the thing's own cover.
    /// Nov 22 — "we want the Rex page to be tighter so the reviews appear
    /// higher up the page."
    ///
    /// Each band loses 20-25 points and the cover's top moves up by exactly
    /// the same amount, so the cover still crosses the fold by the 38 points
    /// it did and still stops where it did relative to the title. The sheet
    /// follows the band down to the point, or the wave detaches from it.
    static let bandHeight: CGFloat = 150
    static let waveHeight: CGFloat = 40
    static let sheetTop: CGFloat = 145
    /// Photographs, folded. Taller because there is something to look at.
    static let photoBandHeight: CGFloat = 225
    static let photoWaveHeight: CGFloat = 52
    static let photoSheetTop: CGFloat = 220

    static let thumbTop: CGFloat = 24
    /// On the taller photo band the card sits lower, so it still crosses the
    /// wave and still stops short of the title's first line.
    static let photoThumbTop: CGFloat = 99
    /// Oct 15 — "the thumbnail can be 30% bigger." 84×126 to 109×164, which
    /// is 30% on each edge rather than 30% of the area — a poster you can
    /// actually read the title off.
    ///
    /// The tops move up by the same 8 points the card has grown past the
    /// wave, so it still crosses the curve by the amount it did and still
    /// clears the title's first line.
    static let thumbWidth: CGFloat = 109
    static let thumbHeight: CGFloat = 164
    /// Measured from the band, which bleeds 16 points past the page on each
    /// side (see the header's negative horizontal padding) — so this has to
    /// carry that 16 as well as the margin it wants, or the card sits four
    /// points from the screen edge and, once it grew, past it.
    static let thumbTrailing: CGFloat = 36

    /// Nov 29 — "title shouldn't go over pic."
    ///
    /// How far the cover hangs below the band, and therefore how far into the
    /// sheet the title has to start to clear it. Both bands are built so the
    /// cover crosses the fold by the same amount — 24 + 164 − 150 on the
    /// plain band, 99 + 164 − 225 on the photo one — so one number covers
    /// both, and it is derived rather than typed so it survives the next time
    /// the band is made tighter.
    ///
    /// Reserving trailing width instead was the other option, and it is the
    /// wrong one here: the cover is 109 points wide and sits 20 from the
    /// page's edge, so a title clearing it horizontally would have 129 points
    /// taken off every line, and "WELL KNEADED + EARLSFIELD SANDWICH CLUB"
    /// would wrap to four. Starting below it costs one gap, once.
    static var coverOverhang: CGFloat { thumbTop + thumbHeight - bandHeight }
    static var photoCoverOverhang: CGFloat { photoThumbTop + thumbHeight - photoBandHeight }

    /// Nov 29 — "can we move this title up to align to the bottom of the wave?
    /// On all cards."
    ///
    /// Starting below the cover (coverOverhang, above) left 38 points of empty
    /// page between the wave and the title, and on the left-hand side — where
    /// the title is — the wave's own curve has already given the ground
    /// another 20 or so, so the gap reads as about 60. The cover is nowhere
    /// near it: it sits in the right-hand 129 points and the title is short
    /// enough to clear it on most pages.
    ///
    /// So: how much width the cover takes out of the sheet, measured from the
    /// page's trailing margin, for a title that wants to sit beside it rather
    /// than below it. thumbTrailing is measured from the band, which bleeds 16
    /// points past the page on each side, so that 16 comes back off here.
    ///
    /// This does not replace coverOverhang — it is the other half of the same
    /// decision. A title that fits in the width this leaves goes up beside the
    /// cover; one that doesn't still starts below it, at full width, because
    /// "WELL KNEADED + EARLSFIELD SANDWICH CLUB" in 232 points wraps to four
    /// lines and the page stops being a page with a title on it.
    static var coverFootprint: CGFloat { thumbWidth + thumbTrailing - 16 }
}

/// The curve that separates the painting from the page.
///
/// Drawn rather than an image so it takes the page's ground colour in both
/// light and dark, and so it stretches to any width without resampling.
struct RexWaveEdge: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let w = rect.width, h = rect.height
        path.move(to: CGPoint(x: 0, y: h * 0.54))
        path.addCurve(
            to: CGPoint(x: w * 0.46, y: h * 0.32),
            control1: CGPoint(x: w * 0.15, y: h * 0.04),
            control2: CGPoint(x: w * 0.31, y: h * 0.04)
        )
        path.addCurve(
            to: CGPoint(x: w, y: h * 0.18),
            control1: CGPoint(x: w * 0.64, y: h * 0.64),
            control2: CGPoint(x: w * 0.82, y: h * 0.64)
        )
        path.addLine(to: CGPoint(x: w, y: h))
        path.addLine(to: CGPoint(x: 0, y: h))
        path.closeSubpath()
        return path
    }
}

/// Oct 14 — "the concertina photo is not working — can we please go back to
/// having the user uploaded photo at the top, with the thumbnail being the
/// Google pic."
///
/// So: one photograph across the band, not four folded. The fold was a nice
/// drawing and a bad photograph — at a quarter of 390pt each panel was about
/// 95pt wide and turned 26° away, which is not enough of a picture to be worth
/// looking at, and the shading that sold the fold darkened the photos as well.
///
/// The hierarchy that replaces it is the right one anyway: the picture someone
/// who went there actually took goes across the top, and Google's goes in the
/// card resting on it. A listing photo supports a personal one; it should not
/// outrank it.
struct RexPhotoBand: View {
    let url: String

    var body: some View {
        ZStack(alignment: .bottom) {
            // Oct 15 — "random crash when scrolling through trips."
            //
            // This was URL(string: url)!, and the string is a photo address
            // out of the database — somebody's upload, with whatever is in
            // its filename. URL(string:) returns nil for a space or any other
            // character that was never percent-encoded, and the force unwrap
            // then takes the app down. Every page with a photograph across
            // the top draws this, so the crash lands wherever the bad photo
            // happens to be, which is exactly how it reads: random, while
            // scrolling.
            //
            // A photo that can't be addressed is a photo we don't have, and
            // the placeholder already knows how to say that.
            GoogleSafeAsyncImage(url: parsed) { image in
                image.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                RexColor.muted
            }
            .frame(width: UIScreen.main.bounds.width, height: RexHeaderMetrics.photoBandHeight)
            .clipped()

            RexWaveEdge()
                .fill(RexColor.background)
                .frame(height: RexHeaderMetrics.photoWaveHeight)
        }
        .frame(height: RexHeaderMetrics.photoBandHeight)
        .frame(maxWidth: .infinity)
        .clipped()
        .accessibilityLabel("A photograph of this place")
    }

    /// Percent-encoding anything the uploader left raw, so a filename with a
    /// space in it is a picture rather than a crash.
    private var parsed: URL? {
        URL(string: url)
            ?? url.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)
                .flatMap(URL.init(string:))
    }
}

/// The painted band plus its wavy edge. Callers overlay their own thumbnail
/// and back button, because what sits on the band differs per page.
struct RexBannerBand: View {
    let category: RexCategory

    var body: some View {
        ZStack(alignment: .bottom) {
            Image(category.bannerImageName)
                .resizable()
                // The paintings are 3:2 and the band is taller than it is
                // wide for its width, so filling crops the sides evenly and
                // keeps the middle of the scene — which is where the dinosaur
                // is hidden in every one of them.
                .aspectRatio(contentMode: .fill)
                .frame(width: UIScreen.main.bounds.width, height: RexHeaderMetrics.bandHeight)
                .clipped()

            RexWaveEdge()
                .fill(RexColor.background)
                .frame(height: RexHeaderMetrics.waveHeight)
        }
        .frame(height: RexHeaderMetrics.bandHeight)
        .frame(maxWidth: .infinity)
        .clipped()
        .accessibilityHidden(true)
    }
}

/// The artwork resting on the band's edge: a jacket, a poster, a photo.
///
/// Falls back to the category's own symbol on a tinted ground rather than an
/// empty rectangle — plenty of things people Rex have no picture, and a hole
/// where the artwork goes reads as broken rather than as absent.
struct RexHeaderThumbnail: View {
    let url: String?
    let category: RexCategory

    var body: some View {
        Group {
            if let url, let parsed = URL(string: url) {
                AsyncImage(url: parsed) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().aspectRatio(contentMode: .fill)
                    default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: RexHeaderMetrics.thumbWidth, height: RexHeaderMetrics.thumbHeight)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .shadow(color: Color.black.opacity(0.28), radius: 13, x: 0, y: 8)
    }

    private var placeholder: some View {
        ZStack {
            RexColor.badgeBackground
            Image(systemName: category.symbol)
                .font(.system(size: 30))
                .foregroundStyle(RexColor.primary)
        }
    }
}

/// The page's own title, placed against the header above it.
///
/// Lives here rather than in ItemDetailView because HeaderHarness used to
/// hand-copy it, and a hand-copied replica is a replica of whatever the page
/// looked like on the day it was written — this one still had the title 12
/// points under the band long after the real page had moved it to 36, which
/// made the harness useless for the one question it exists to answer. One
/// view, both callers, no drift.
struct RexPageTitle: View {
    let title: String

    var body: some View {
        // Nov 29 — "can we move this title up to align to the bottom of the
        // wave? On all cards", then "for long titles, can we just move them up
        // but wrap the text?"
        //
        // So every title starts at the wave, in a column narrow enough to miss
        // the cover. That answers "title shouldn't go over pic" (28 November)
        // differently and better than the old answer did: the title used to
        // start BELOW the cover's overhang, which cleared it but spent 38
        // points of empty page doing it. Clearing it sideways costs nothing
        // vertically, and the only price is that a long title wraps in about
        // 230 points rather than 370.
        let plan = Self.plan(for: title)
        Text(title)
            .font(RexFont.display(plan.size))
            .lineSpacing(-4)
            .foregroundStyle(RexColor.foreground)
            .lineLimit(plan.oneLine ? 1 : nil)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: Self.column, alignment: .leading)
            // Nov 29 — "text needs to move down below the picture." Raising
            // the title raised everything under it, and the standfirst ended
            // up behind the artwork. The title block is what has to clear the
            // cover for them, so it claims the height to do it: enough that
            // whatever the enclosing stack puts next starts below the
            // overhang, whether the title is one line or four.
            .frame(maxWidth: .infinity, minHeight: Self.blockHeight, alignment: .topLeading)
            // The font's own doing. Archivo Black carries a lot of ascent
            // above its cap height, so a title whose BOX starts at the wave
            // still LOOKS like it starts 28 points below it, which was most of
            // the gap being complained about — no amount of moving the box
            // down to zero would have closed it. A 20-point raise reads as
            // touching the curve and 12 still leaves a visible band of
            // nothing; this sits between them.
            .padding(.top, Self.raise)
    }

    // MARK: - Choosing a size

    /// How wide the title may be before it reaches the cover: the page's own
    /// width, less its margins, less the artwork and 10 points of air.
    static var column: CGFloat {
        UIScreen.main.bounds.width - 32 - (RexHeaderMetrics.coverFootprint + 10)
    }

    static let raise: CGFloat = -14

    /// Tall enough that the row after the title clears the cover by 4 points.
    /// The 6 is the enclosing stack's own top padding, already spent; `raise`
    /// is given back because it moves this block up by that much.
    static var blockHeight: CGFloat {
        RexHeaderMetrics.coverOverhang + 4 - 6 - raise
    }

    /// Nov 29 — "can we make the title very slightly smaller and words
    /// shouldn't be broken, so either need to make the text smaller or
    /// hyphenate."
    ///
    /// This used to be three ViewThatFits candidates, which is a fine way to
    /// ask "does the whole title fit on one line" and no way at all to ask
    /// "does the longest WORD fit", because a wrapping Text always fits — it
    /// just breaks the word in half to do it. "Basque cheesecake" came out as
    /// "Basque / cheesecak / e".
    ///
    /// Measuring answers both questions, so it measures. One line at the
    /// largest size that holds the whole title; failing that, the largest size
    /// at which the longest single word still fits the column, which is the
    /// condition for never splitting one.
    static func plan(for title: String) -> (size: CGFloat, oneLine: Bool) {
        let base = size(for: title)
        let column = Self.column

        // 2 points of slack: UIKit measures the string and SwiftUI draws it,
        // and they can disagree by a hair over tracking. A hair is enough to
        // truncate a title that was supposed to fit exactly.
        for size in [base, 26, 21].filter({ $0 <= base }) where
            width(of: title, at: size) <= column - 2 {
            return (size, true)
        }

        // Wrapping. The longest word is the real constraint — everything
        // shorter than it can always find a line to sit on.
        let longest = title
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
            .max(by: { width(of: $0, at: 10) < width(of: $1, at: 10) }) ?? title
        for size in [min(26, base), 23, 21, 18] where
            width(of: longest, at: size) <= column - 2 {
            return (size, false)
        }
        // A single word wider than the column at 18pt is somebody's URL or a
        // chemical. Breaking it is then the honest outcome, and small.
        return (16, false)
    }

    private static func width(of string: String, at size: CGFloat) -> CGFloat {
        (string as NSString)
            .size(withAttributes: [.font: RexFont.displayUIFont(size)])
            .width
    }

    /// Archivo Black is wide, and a 44pt title that runs to five lines stops
    /// being a title. Long names step down rather than wrap forever; short
    /// ones keep the full size, which is the whole reason for the face.
    ///
    /// Oct 14 — "font size can come down quite a bit on both the title and the
    /// description underneath." It was set against the mockup, where a title
    /// sits alone on a wide artboard; on a phone, under a band, above a row of
    /// faces, 44pt of Archivo Black is shouting.
    static func size(for title: String) -> CGFloat {
        switch title.count {
        case ..<18: return 34
        case ..<30: return 30
        case ..<48: return 26
        default: return 23
        }
    }
}

/// The small capitalised label that says what kind of thing this is.
struct RexCategoryPill: View {
    let category: RexCategory

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: category.symbol)
                .font(.system(size: 11, weight: .semibold))
            Text(category.label.uppercased())
                .font(RexFont.text(11, weight: .bold))
                .tracking(1.1)
        }
        .foregroundStyle(RexColor.primary)
        .padding(.leading, 11)
        .padding(.trailing, 13)
        .padding(.vertical, 7)
        .background(RexColor.badgeBackground, in: Capsule())
    }
}
