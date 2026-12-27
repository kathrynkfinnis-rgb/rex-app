import SwiftUI

struct RecommendationCardView: View {
    let rec: FeedRecommendation
    /// Total people who've Rex'd this item, including the author.
    var rexCount: Int = 0
    /// Already on your list — you want to go/read/watch it.
    var isOnMyList: Bool = false
    /// Oct 7 — everyone who wants to try this, oldest first. Only drawn on a
    /// want card, where "how many other people fancy this" is the whole point.
    var wanters: [RexProfileDetail] = []
    /// Dec 27 - which of YOUR friends also Rex'd this, for the name plate.
    /// Per-viewer by nature: a friend of yours who is a stranger to the
    /// author still belongs here, because you are the one looking. So it
    /// arrives from the feed rather than riding on the card's own data.
    var rexerFaces: [RexProfileDetail] = []
    /// Opening the author's profile. The card is one tap target now (so it can
    /// swipe), so the author row can't be its own NavigationLink — the parent
    /// swallowed it. The feed hands the push back in through here.
    var onAuthorTap: ((String, String) -> Void)? = nil
    /// Tapping a book's author (in the subtitle) opens everyone's other Rex'd
    /// books by them. Same nested-tap-gesture trick as onAuthorTap, and the
    /// same reason it has to be handed back up rather than pushed here.
    var onBookAuthorTap: ((String) -> Void)? = nil
    /// #130 — the comment icon used to rely on allowsHitTesting(false) to
    /// let its tap fall through to the card's own onTap, which turned out
    /// not to reliably happen on a card this gesture-laden (same class of
    /// issue as #120's swipe conflict). Same explicit hand-back-up pattern
    /// as onAuthorTap/onBookAuthorTap instead of relying on pass-through.
    var onCommentTap: (() -> Void)? = nil
    /// Nov 22 — "been?" on a want card. Only wired on screens that own an
    /// edit sheet; elsewhere the button is simply not drawn rather than
    /// drawn and dead.
    var onMarkBeen: (() -> Void)? = nil
    /// #133 — jumps to this item's pin on the map. Only meaningful for
    /// place/event categories (anything else has no coordinates at all), so
    /// the locality row below only becomes tappable when both this is
    /// provided and the category actually has one.
    var onViewOnMap: ((String) -> Void)? = nil
    /// Sept 10 — "when you click on the map in a trip card in the feed, it
    /// should take you to a filtered view of the map with just the pins for
    /// that trip". Trip recommendation id and title.
    var onViewTripOnMap: ((String, String) -> Void)? = nil
    /// Oct 14 — "users should be able to show Lists as full titles if it's
    /// more of a 'to do' list format rather than a list of Rexes." Set by the
    /// list page when its author has said so; off everywhere else, where the
    /// three-line cut is what keeps a column of cards readable.
    var showsFullTitle: Bool = false
    /// Nov 28 — stacked reviews, option 1: "dots, '1 of 3 reviews' and Next
    /// review in the card underneath."
    ///
    /// Passed in rather than built here because the card renders one Rex and
    /// knows nothing about the others — which one is showing, and how many
    /// there are, belongs to whatever is doing the stacking. It is drawn
    /// inside the coloured frame and below the white inset, which is the one
    /// place only this view can put it.
    var stackFooter: AnyView? = nil
    /// Nov 29 — a stop or a list item opens the thing itself, not the trip
    /// it happens to sit on. Without this a tap anywhere in the strip fell
    /// through to the card and opened the trip, which is the one page you
    /// were already looking at the contents of.
    var onOpenItem: ((String) -> Void)? = nil
    /// The trip's stops or the list's items, when the caller already has
    /// them. Only the layout harness does; on the feed they are fetched (and
    /// cached) by `loadChildren` below. It exists so the two cards that are
    /// made of other cards can be rendered without a signed-in session.
    var presetChildren: [FeedRecommendation]? = nil
    /// How many answers a blast has, when the caller already knows — the
    /// layout harness, which has no session to count with.
    var presetBlastResponses: Int? = nil
    /// A like count for the harness, so the clickable number can be looked
    /// at without a session. Nothing on the feed passes it.
    var presetLikes: Int? = nil

    /// Nov 28 — "allow users to click on the thumbnail to enlarge it."
    ///
    /// Identifiable rather than a bool and a separate array, so the list being
    /// shown and the fact that something is being shown cannot disagree —
    /// the same reason ItemDetailView's viewer is shaped this way.
    private struct PhotoRoute: Identifiable {
        let urls: [String]
        var id: String { urls.first ?? "" }
    }
    @State private var viewingPhotos: PhotoRoute?

    @State private var noteExpanded = false
    /// Nov 22 — who else has Rex'd this. Opened from the "Also Rex'd by N
    /// friends" chip now that the action row's dino has gone.
    @State private var showingRexers = false
    /// How tall the note wants to be, and how tall it is allowed to be — the
    /// difference is whether it has been cut off. See noteIsClipped.
    @State private var fullNoteHeight: CGFloat = 0
    @State private var shownNoteHeight: CGFloat = 0
    /// A trip's stops or a list's items. nil until the fetch answers, which
    /// is the difference between "no stops" and "not asked yet" — the first
    /// draws nothing, the second draws nothing *and* leaves the count line
    /// off rather than claiming "0 items".
    @State private var loadedChildren: [FeedRecommendation]?
    /// Nov 29 — "I want to see how many responses have been submitted on a
    /// blast." nil until asked; 0 is a real answer and says so.
    @State private var blastResponses: Int?

    private var category: RexCategory { RexCategory(rawType: rec.items?.type) }

    /// Which collection this card is, if it is one. Trips and lists are the
    /// only two cards whose subject is other cards.
    private var childSource: CardChildStrip.Source? {
        switch category {
        case .trip: return .trip(rec.id)
        case .list: return .list(rec.id)
        default: return nil
        }
    }

    /// Everything the strip and the count line read. The preset wins so the
    /// harness never waits on a network it has no session for; otherwise it
    /// is whatever the cache already holds, so a card scrolled off and back
    /// draws complete on the first frame instead of growing a strip again.
    private var children: [FeedRecommendation]? {
        if let presetChildren { return presetChildren }
        if let loadedChildren { return loadedChildren }
        guard let childSource else { return nil }
        return CardChildrenCache.shared.cached(childSource)
    }

    /// Nov 28 deck, the list page — "'12 items' under the title". A trip's
    /// stops get the same line: same frame, same slot, and "4 stops" is the
    /// one fact about a trip card that the title never carries.
    ///
    /// Only once the children are actually known. A count that starts absent,
    /// appears, and shifts the title block down is worse than a count that
    /// arrives with the strip it is counting — which is why both wait on the
    /// same fetch.
    private var childCountLine: String? {
        guard let childSource, let children, !children.isEmpty else { return nil }
        let n = children.count
        switch childSource {
        case .trip: return "\(n) stop\(n == 1 ? "" : "s")"
        case .list: return "\(n) item\(n == 1 ? "" : "s")"
        }
    }

    /// The bare `requests.id` behind a blast card, or nil for anything else.
    /// The feed carries it as "blast-<uuid>"; request_comments keys on the
    /// uuid alone.
    private var blastRequestId: String? {
        guard rec.isBlast else { return nil }
        return String(rec.id.dropFirst("blast-".count))
    }

    /// What the card needs that the feed row doesn't already carry. One task
    /// rather than three, so a card makes at most one extra round trip.
    private func loadCardExtras() async {
        if presetChildren == nil, let childSource {
            loadedChildren = await CardChildrenCache.shared.load(childSource)
        }
        if let blastRequestId, presetBlastResponses == nil {
            let counts = try? await RexAPI.shared
                .fetchBlastResponseCounts(requestIds: [blastRequestId])
            if let counts { blastResponses = counts[blastRequestId] ?? 0 }
        }
    }

    private var blastResponseCount: Int? { presetBlastResponses ?? blastResponses }

    /// How much trailing space the title needs to clear for whatever sits
    /// in the top-right corner — the status label or rating, and the "…"
    /// button on your own cards (EditableIfMine, applied outside this view).
    ///
    /// Sept 10 — the new card design puts "Wants to try" back in that
    /// corner, as its only appearance on the card (the copy in the tags row
    /// is gone). Reserving width for it is what keeps a long title wrapping
    /// short of the label instead of running underneath it, which is what
    /// the 9 Sept screenshots were showing.
    /// A couple of points of slack, so a rounding difference between the two
    /// measurements doesn't put "Read more" under a note that isn't clipped.
    private var noteIsClipped: Bool {
        fullNoteHeight > shownNoteHeight + 2
    }

    private var titleTrailingReserve: CGFloat {
        // Sept 29 — "the title should run to the end of the card".
        //
        // This reserved 104pt on a want-to-try and 72pt on a blast for
        // corner labels that haven't been there since 21 Sept, when "Wants
        // to try" moved down into the status row. cornerLabel draws nothing
        // in either case now, so the title was wrapping early to make room
        // for empty space — "Mackerel Sky Seafood Bar" taking two lines in
        // a card with a third of its width spare.
        //
        // Reserve what's actually in the corner, and nothing else.
        //
        // Oct 1 — "can we get the 100 to go under the …, and keep the title
        // going across one line to the … as far as possible". They used to
        // sit side by side, so a card of your own reserved 66pt and pushed
        // every title into an early wrap. Stacked, the corner is only ever as
        // wide as the wider of the two.
        // Nov 22 — the rating is no longer in this corner; it rides on the
        // thumbnail, which now ends the row and takes its own width out of
        // the text column. So nothing has to be reserved for it. What is
        // still up there is the "…" on your own cards, and only on those.
        let isMine = rec.user_id == RexAPI.shared.currentUserId
        return isMine ? 36 : 0
    }

    /// The rail down the left edge, and the hairline round the rest: the
    /// category's own colour, softened to a pastel so it frames the card
    /// rather than competing with the photo inside it.
    /// Nov 29 — "blasts should be their own colour."
    ///
    /// Every coloured thing on the card reads this rather than the category
    /// directly: the strip, the frame, the pill. A blast is a question, not a
    /// Rex of a place, and borrowing the place's green said the opposite.
    /// What the strip still says in words is the category — the colour tells
    /// you it is a blast, the word tells you what about, and the right-hand
    /// end has said "Asking" all along.
    private var accent: Color { rec.isBlast ? RexColor.blast : category.tintColor }

    private var railColor: Color { accent.opacity(0.38) }
    /// How far the white card is sunk inside the coloured frame, and how round
    /// its own corners are. Both deliberately smaller than the outer radius so
    /// the inset reads as one card inside another rather than two edges that
    /// nearly line up.
    private static let inset: CGFloat = 5
    private static let innerRadius: CGFloat = 14

    /// Sept 22 — the feed never showed when anything was posted. Written to
    /// the Instagram rule Kathryn picked: relative while relative still means
    /// something, then a plain date once nobody counts in that unit any more.
    /// "4h" tells you something; "36w ago" makes you do arithmetic.
    private static let dayMonth: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("d MMM")
        return f
    }()

    private static let dayMonthYear: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("d MMM yyyy")
        return f
    }()

    private var relativeTime: String {
        guard let date = rec.createdDate else { return "" }
        let seconds = Date().timeIntervalSince(date)
        // A clock skew between phone and server shouldn't read "in 2 minutes".
        guard seconds > 0 else { return "now" }
        switch seconds {
        case ..<60: return "now"
        case ..<3_600: return "\(Int(seconds / 60))m ago"
        case ..<86_400: return "\(Int(seconds / 3_600))h ago"
        case ..<604_800: return "\(Int(seconds / 86_400))d ago"
        default:
            let calendar = Calendar.current
            let sameYear = calendar.component(.year, from: date)
                == calendar.component(.year, from: Date())
            return sameYear
                ? Self.dayMonth.string(from: date)
                : Self.dayMonthYear.string(from: date)
        }
    }

    var body: some View {
        guard let item = rec.items else { return AnyView(EmptyView()) }
        return AnyView(
            // Sept 10 — "can we try this version of the visuals for the
            // feed". From Kathryn's mock-up: a pastel rail in the category's
            // colour down the left edge, a hairline in the same colour round
            // the rest, and a white card sitting inside it. Everything about
            // the item — title, what it is, where, why — stays in one column
            // beside the thumbnail; the map (or photos) run the full width
            // beneath; the author and actions close it off.
            //
            // Replaces option D (a top cap and a tinted wash behind the
            // title block). The colour now lives only at the edges, so the
            // text and photos sit on plain white.
            VStack(alignment: .leading, spacing: 0) {
                typeStrip

                // Nov 28 — the white card, inset inside the coloured frame.
                //
                // "All cards need to have the same design and formatting vis a
                // vis surround design, font size and bottom bar size and
                // placement." Every category now draws this same shape: a flat
                // strip across the top, a white card with rounded corners sunk
                // 5pt inside it, and the identical footer at the bottom. What
                // changes between categories is what goes in the middle, and
                // nothing else.
                VStack(alignment: .leading, spacing: 0) {

                // Nov 22 — "put thumbnails on the right instead of the left
                // so you have a nice clean line down the left hand side and
                // the thumbnail sits in the natural white space on the
                // right."
                //
                // The text column leads now and the thumbnail closes the row.
                // Every title, subtitle, tag row and locality starts on the
                // same vertical line, which is the point: the eye runs down
                // one edge instead of stepping around a 60pt square.
                //
                // The rating moves with it. cornerLabel used to float at the
                // card's top-trailing corner, which is exactly where the
                // thumbnail now sits — see the overlay below, which hangs the
                // badge off the image instead of colliding with it.
                // One column for the whole card body, so the header row and
                // everything under it share the same left edge and the same
                // padding. They were briefly two siblings with the padding on
                // only one of them, which indented the note 16pt past the
                // title.
                VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: RexSpacing.md) {
                    VStack(alignment: .leading, spacing: 6) {
                        // Nov 22 — "make sure the text runs through the top
                        // of the card": the title should use the whole width
                        // before it wraps.
                        //
                        // It was wrapping with room to spare. "TYCOZ -
                        // CRÊPERIE & OYSTER BAR" broke after the ampersand
                        // and left the rest of the line empty, because
                        // Archivo Black is wide and the title came to within
                        // a few points of the card — close enough that
                        // SwiftUI took the second line rather than the last
                        // word. It only looked right on build 107, where the
                        // card was wider than the screen.
                        //
                        // ViewThatFits asks for the single line first and
                        // falls back to the wrapping version only when it
                        // genuinely does not fit, so a marginal title gets
                        // its line and a long one still wraps to three.
                        // Three tries, in order. A single line at full size;
                        // a single line one step down, for the titles that
                        // miss by a few points — this one wants about 323pt
                        // and the card has 310, so it was taking a whole
                        // second line to carry "OYSTER BAR"; and only then
                        // the wrapping version, for titles that are genuinely
                        // long. ViewThatFits takes the first that fits, and
                        // each of the first two demands its natural width, so
                        // neither can be chosen unless it really does fit.
                        ViewThatFits(in: .horizontal) {
                            titleText(item, size: 17)
                                .lineLimit(1)
                                .fixedSize()
                            titleText(item, size: 15)
                                .lineLimit(1)
                                .fixedSize()
                            titleText(item, size: 17)
                                .lineLimit(showsFullTitle ? nil : 3)
                                .fixedSize(horizontal: false, vertical: showsFullTitle)
                                .truncationMode(.tail)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.trailing, titleTrailingReserve)

                        // Nov 22 — "crêperie and paris should be next to
                        // each other." They were two stacked rows, each
                        // holding a few words and a whole line of card.
                        //
                        // A subtitle that only repeats the title is not a
                        // subtitle, either: "Minnie-Mae Studio / Minnie-Mae
                        // Studio" and "Instinct / Instinct" are both live on
                        // the feed, from items whose two fields were filled
                        // from the same string. Compared loosely, since the
                        // title is set in caps and the year comes out of the
                        // subtitle, so the two rarely match byte for byte
                        // even when they are the same words.
                        let subtitleLine: String? = {
                            guard let raw = item.subtitle, !raw.isEmpty,
                                  !isJustTheTitleAgain(raw, title: item.title)
                            else { return nil }
                            let stripped = withoutYear(raw)
                            return stripped.isEmpty ? nil : stripped
                        }()
                        let locality = shortLocality(item.address)

                        if category == .book, let onBookAuthorTap, let subtitleLine {
                            // Oct 8 — "the authors' names need to be
                            // truncated", again. A book's author is tappable,
                            // so it keeps a row of its own rather than
                            // sitting in a line with something that isn't.
                            bookSubtitleRow(subtitleLine, onTap: onBookAuthorTap)
                                .padding(.trailing, titleTrailingReserve)
                            if let locality { localityRow(locality) }
                        } else if let count = childCountLine {
                            // Nov 29 — how big the collection is, under its
                            // title, where a film's year and a place's
                            // locality sit. The deck asks for it on the list
                            // card by name; a trip gets it for the same
                            // reason, and both read it off the fetch the
                            // strip below is already making.
                            metaRow(icon: category == .trip
                                    ? "mappin.and.ellipse" : "list.bullet",
                                    text: count)
                        } else if let release = releaseLine(item) {
                            // Nov 28 — "add the year of release under the
                            // title". Screen and audio categories only: a
                            // film's year is a fact about the film, where a
                            // restaurant's would be a fact about the row.
                            //
                            // The year has been stripped out of every subtitle
                            // since 22 Nov ("remove publish / release dates
                            // from the main feed"), which is still right for
                            // the subtitle — it was arriving mid-sentence as
                            // "· 2021 ·". Here it gets its own line with a
                            // calendar beside it, which is what was asked for.
                            metaRow(icon: "calendar", text: release)
                        } else if subtitleLine != nil || locality != nil {
                            HStack(spacing: RexSpacing.sm) {
                                if let subtitleLine {
                                    Text(subtitleLine)
                                        .font(RexFont.text(13))
                                        .foregroundStyle(RexColor.mutedForeground)
                                        .lineLimit(1)
                                }
                                if let locality { localityRow(locality) }
                            }
                            // Oct 3 — "author line needs to be truncated so
                            // doesn't interfere with the rating."
                            .padding(.trailing, titleTrailingReserve)
                        }

                        // Nov 28 — one pill under the heading, in the same
                        // place on every card: "View on map" on a place,
                        // "Seen? Rate it" on a film where "View on map" sits
                        // on the place card, "Also Rex'd by N friends" on
                        // anything with neither.
                        //
                        // It used to be three different things in three
                        // different places — the map was a strip across the
                        // bottom, "Been? Rate it" had a row of its own under
                        // the footer, and "Also Rex'd" sat below the note.
                        // One slot is what makes the categories look like one
                        // set rather than five layouts.
                        actionPill(item: item)
                    }

                    // The thumbnail closes the header row. The rating rides
                    // on it: cornerLabel used to float at the card's
                    // top-trailing corner and that is this square now, so the
                    // badge hangs off the image's bottom edge where it reads
                    // as belonging to the thing in the picture.
                    // Nov 22 — "if pictures, no thumbnail for trips."
                    //
                    // A trip has no catalogue picture, so its thumbnail falls
                    // back to the first of its own photographs — which is now
                    // page one of the carousel directly below it. The same
                    // image twice, 60pt of it stealing width from the title
                    // ("Paris Pour Le Weeke…") to say nothing the card was
                    // not already saying much better.
                    //
                    // So no thumbnail on a trip at all. The condition in the
                    // note holds either way: a trip's media strip always
                    // carries something, its stops' photographs when there
                    // are any and a map of them when there are not, and both
                    // beat a 60pt square. Every other category keeps its
                    // thumbnail, where the picture IS catalogue art — a
                    // jacket, a poster — and is not repeated below.
                    //
                    // No rating badge on it any more either; that has moved
                    // up to the author's line. What still floats in this
                    // corner is the "…" on your own Rex, put there from
                    // outside by EditableIfMine.
                    if showsThumbnail {
                        thumbnail(item: item)
                    }
                }

                // Nov 22 — "text should run all the way along to the end of
                // the tab."
                //
                // The note used to sit in the same column as the title, so it
                // wrapped at the thumbnail's edge and left a 60pt channel of
                // white down the right of every line — even though the
                // thumbnail is only 60pt tall and had stopped three lines
                // earlier. The thumbnail shortens the title now, and nothing
                // else: everything below it has the whole card to run in.
                        // Why.
                        //
                        // Oct 4 — "want to be able to expand the review in the
                        // feed rather than having to open the card."
                        //
                        // It could already, but only past 140 characters — a
                        // guess at how much fills three lines. A note of 110
                        // characters on a narrow card overflows three lines
                        // just as easily, and those got the ellipsis with no
                        // "Read more" and no tap: truncated with no way to see
                        // the rest. The gate is now whether the text is
                        // actually clipped, measured rather than guessed.
                        if let note = rec.note, !note.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(linkified("\u{201C}\(note)\u{201D}"))
                                    .font(RexFont.text(14))
                                    .foregroundStyle(RexColor.foreground.opacity(0.88))
                                    .tint(RexColor.primary)
                                    .lineLimit(noteExpanded ? nil : 3)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .background {
                                        // The same text, unclamped and
                                        // invisible, purely to find out how
                                        // tall it wants to be.
                                        Text(linkified("\u{201C}\(note)\u{201D}"))
                                            .font(RexFont.text(14))
                                            .fixedSize(horizontal: false, vertical: true)
                                            .background {
                                                GeometryReader { full in
                                                    Color.clear.preference(
                                                        key: NoteHeightKey.self,
                                                        value: full.size.height
                                                    )
                                                }
                                            }
                                            .hidden()
                                    }
                                    .overlay {
                                        GeometryReader { shown in
                                            Color.clear.preference(
                                                key: NoteShownHeightKey.self,
                                                value: shown.size.height
                                            )
                                        }
                                    }
                                if !noteExpanded, noteIsClipped {
                                    Text("Read more")
                                        .font(RexFont.text(12, weight: .semibold))
                                        .foregroundStyle(RexColor.primary)
                                }
                            }
                            // Clear of the MAP tab on a place card; nothing at
                            // all on every other card, which has no tab.
                            .padding(.trailing, mapTabReserve)
                            .onPreferenceChange(NoteHeightKey.self) { fullNoteHeight = $0 }
                            .onPreferenceChange(NoteShownHeightKey.self) { shownNoteHeight = $0 }
                            // The note is what the person wrote, links and
                            // all. See rexOutboundLinks().
                            .rexOutboundLinks()
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if noteIsClipped || noteExpanded {
                                    withAnimation(.snappy) { noteExpanded.toggle() }
                                }
                            }
                            // Clipped (so there's something to open), already
                            // open (so there's something to close), or
                            // carrying a link to tap.
                            .allowsHitTesting(
                                noteIsClipped || noteExpanded
                                    || note.contains("http") || note.contains("www.")
                            )
                        }

                        TaggedFriendsRow(friends: rec.taggedFriends)

                        rexdByRow

                        // Nov 22 — "remove the hashtags." The tags a
                        // poster adds are still stored and still searched on;
                        // they were just repeating words already in the note
                        // and the category, three capsules at a time.
                }
                // Widened before the overlay so the corner label is measured
                // against the card's real right edge — see the 6 Sept
                // "floating in the middle" fix.
                .frame(maxWidth: .infinity, alignment: .leading)
                // Nov 22 — the rating used to hang here. It is on the
                // thumbnail now (see above), which is what sits in this
                // corner since the row flipped. The "…" for your own Rex
                // still floats here, applied from outside by EditableIfMine.
                .padding(.horizontal, RexSpacing.cardPadding)
                .padding(.top, RexSpacing.cardPadding)
                .padding(.bottom, RexSpacing.md)

                media(item: item)

                // Nov 28 — the hairline above the footer is now on every card
                // rather than only the ones with nothing above it. "One footer
                // for every card": the rule it closes off has to be there
                // every time too, or the footer sits at a different distance
                // from the content on half the feed.
                Rectangle()
                    .fill(RexColor.divider)
                    .frame(height: 1)
                    .padding(.horizontal, RexSpacing.cardPadding)

                // Oct 1 — "put the icons back in one line with the name and
                // have the 'now' or '7min ago' under the name. Set a default
                // length so a really long username turns into a … to allow
                // the icons to remain where they are."
                //
                // On 29 Sept I fixed truncated names by letting the icons drop
                // to their own row, which worked but moved them about from
                // card to card. Stacking the time under the name buys back the
                // width that was the real problem, so one row holds again —
                // and a genuinely long name now truncates rather than pushing
                // anything, which keeps the icons in the same place on every
                // card.
                // Nov 28 — one row, and the same one on every card: "avatar,
                // name, time, then likes, comments, save and send on one row."
                //
                // The time used to sit under the name, stacked, to buy back
                // the width the row kept running out of. The width came back
                // from somewhere better: "Been? Rate it" has gone up into the
                // pill under the heading, where the deck puts it, so this row
                // holds a name and four icons and nothing else.
                HStack(spacing: RexSpacing.sm) {
                    // Blasts are questions, not Rex — no like/save row.
                    let actions = Group {
                        if !rec.isBlast {
                            RexCardActions(
                                rec: rec,
                                rexCount: rexCount,
                                onCommentTap: onCommentTap,
                                presetLikeCount: presetLikes
                            )
                            .fixedSize(horizontal: true, vertical: false)
                            .layoutPriority(1)
                        }
                    }
                    // Nov 29 — "can we remove the 'liked by…' but make the
                    // number clickable so you can see it?" So this row is a
                    // name and four icons again, and the sentence that was
                    // squeezing the name out of existence is gone with the
                    // problem it caused.
                    authorRow
                    Spacer(minLength: RexSpacing.sm)
                    actions
                }
                .padding(.horizontal, RexSpacing.cardPadding)
                .padding(.vertical, RexSpacing.md)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RexColor.card)
                .clipShape(RoundedRectangle(cornerRadius: Self.innerRadius, style: .continuous))
                .padding(.horizontal, Self.inset)
                .padding(.bottom, stackFooter == nil ? Self.inset : 0)

                // Below the white card, on the coloured frame itself, which
                // is what makes the stack read as more of the same card
                // rather than a separate control under it.
                if let stackFooter {
                    stackFooter
                        .padding(.horizontal, 13)
                        .padding(.top, 7)
                        .padding(.bottom, 9)
                }
            }
            // Nov 28 — the rail down the left edge and the hairline round the
            // rest are gone. The frame is one flat block of the category's
            // colour with the white card sitting in it, which is what every
            // card in the deck does and what made them look like one set.
            .background(railColor)
            .clipShape(RoundedRectangle(cornerRadius: RexRadius.card, style: .continuous))
            // Every card the same width, whatever's inside — see the 5 Sept
            // trip-card fix.
            .frame(maxWidth: .infinity)
            // One fetch per card for both the strip and the count above it,
            // so the two can never disagree about how many stops there are.
            .task(id: rec.id) { await loadCardExtras() }
            .sheet(isPresented: $showingRexers) {
                RexersSheetView(itemId: rec.item_id, itemTitle: item.title)
            }
            .fullScreenCover(item: $viewingPhotos) {
                PhotoFullScreenView(urls: $0.urls, initialIndex: 0)
            }
        )
    }

    /// Full-width, edge to edge inside the card: your photos if there are
    /// any, else a trip's map of its stops, else a place's own map strip.
    /// Nov 28 — the deck took the full-width strip off every card except the
    /// two that hold a collection of other things.
    ///
    /// Places lost their map (option 3: "drops the map and puts a 'View on
    /// map' pill under the location"). Everything else lost its photo
    /// carousel: the first photograph is the thumbnail now, and tapping it
    /// opens all of them full screen. What is left is the trip's stops and
    /// the list's items, which are not pictures of the card's subject — they
    /// are the card's subject.
    @ViewBuilder
    private func media(item: RexItem) -> some View {
        if let childSource, let children, !children.isEmpty {
            // Trips take option 2 — "a swipeable row of three photos under
            // the review, with each stop's name underneath"; lists take the
            // third column, "three bigger thumbnails across instead of four,
            // still swipeable for the rest". One view, one tile width apart.
            CardChildStrip(
                children: children,
                category: category,
                tileWidth: childSource.isTrip ? 106 : 98,
                onOpen: onOpenItem
            )
        }
    }

    /// Social proof and your own state with this item, both of which are the
    /// point of Rex and were previously buried.
    /// Oct 7 — "the 'want to try' and 'on your list' is still duplicative.
    /// Only need one."
    ///
    /// It was worse than duplicative, it was triplicated: a want card carried
    /// a bookmark chip saying "Wants to try", a near-identical bookmark chip
    /// saying "On your list", and the action bar underneath already showed
    /// "Saved" on the control you'd actually use to change it. "On your list"
    /// is gone — the Saved button says it, in the place you can act on it.
    ///
    /// What replaces it is the thing that was missing: how many people want
    /// this. A want card could only ever say "Wants to try" no matter whether
    /// one friend or six had saved it, because the count beside it was
    /// rexCount — people who had *been*, which on a want is usually nobody.
    @ViewBuilder
    private var rexdByRow: some View {
        let others = max(0, rexCount - 1)
        // Oct 18 — "making clear if others have also wanted to try something
        // on the feed like if there were multiple rex's."
        //
        // A want card has carried its own count for a while. A Rex card
        // carried none: somebody had been, three friends meant to go, and the
        // card mentioned only the visit. Not on a want card, where the badge
        // beside it already says this, and not counting yourself — the Saved
        // button in the action bar says that, and saying it twice is the
        // mistake the bookmark pair already made once.
        let alsoWant = rec.isWant || rec.isBlast
            ? []
            : wanters.filter { $0.id != RexAPI.shared.currentUserId }
        if others > 0 || rec.isWant || rec.isBlast || !alsoWant.isEmpty {
            HStack(spacing: RexSpacing.sm) {
                if rec.isWant {
                    // Only when it says more than the banner does — the
                    // faces and "N want to try this". A lone "Wants to try"
                    // is now in the bar at the top.
                    if wanters.count > 1 { wantedByBadge }
                }
                // Nov 29 — the gold "📢 Asking" chip that used to sit here is
                // gone. The strip at the top of the card has said "Asking" on
                // its right-hand end since the 28th, in the slot every other
                // card uses for its stance, and the card is now in the blast
                // colour besides. Three ways of saying the same word.

                // Kept on a want card too. "You want to try it, and two
                // friends have actually been" is a different sentence from
                // "six people want to try it" — it was the bookmark pair that
                // said the same thing twice, not this.
                // Nov 28 — only when the pill slot above is already taken by
                // the map or a rate-it prompt. Otherwise this chip is up there
                // under the heading, and drawing it in both places is how the
                // bookmark pair said the same thing twice in October.
                if others > 0, pillIsTakenByAction {
                    // Nov 22 — this is the "who else Rex'd this" entry point
                    // now. The dino and its count came out of the action row
                    // ("can we remove the Rex icon to give more space to the
                    // name"), and that button was the only way in. Putting it
                    // here loses nothing and gains a lot: it says the same
                    // thing in words, it is already where the eye goes, and
                    // a capsule is a far bigger target than a 15pt glyph was.
                    Button {
                        showingRexers = true
                    } label: {
                        HStack(spacing: 4) {
                            // Three or more people is worth calling hot.
                            Image(systemName: others >= 3 ? "flame.fill" : "person.2.fill")
                                .font(.system(size: 10))
                            Text(others >= 3
                                 ? "Hot — \(others + 1) friends Rex'd this"
                                 : "Also Rex'd by \(others) \(others == 1 ? "friend" : "friends")")
                                .font(RexFont.text(12, weight: .semibold))
                        }
                        // Nov 22 — "also rex'd should be in the same blue
                        // colour as the outline." It was Rex green on a grey
                        // capsule, the one thing in the card body wearing a
                        // colour that had nothing to do with the card. The
                        // category's own tint is what draws the rail, the
                        // hairline and the bar across the top, so the chip
                        // joins them. "Hot" keeps the gold: that is a
                        // different thing being said, and it should not look
                        // like the ordinary case.
                        .foregroundStyle(others >= 3 ? RexColor.accent : accent)
                        .padding(.horizontal, RexSpacing.sm)
                        .padding(.vertical, 4)
                        .background(others >= 3
                                    ? RexColor.accent.opacity(0.1)
                                    : accent.opacity(0.14))
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(others + 1) people have Rex'd this — see who")
                }

                if !alsoWant.isEmpty { alsoWantedBadge(alsoWant) }

                // Nov 16 — "tried to move this book to drafts and it's not
                // working. It stays on the feed and doesn't go."
                //
                // It had gone. What she did next was search for it to check,
                // and fetchFeed deliberately drops the show_in_feed filter
                // when the feed is searched or filtered — hidden means "don't
                // broadcast this", not "make this unfindable". So the card
                // came back looking exactly as it had before, and the control
                // looked broken by doing precisely what it promised.
                //
                // Saying so on the card is the missing half. Only you ever
                // see this: a hidden Rex is already out of everybody else's
                // feed, so there is nobody else to show it to.
                if rec.show_in_feed == false {
                    HStack(spacing: 4) {
                        Image(systemName: "eye.slash").font(.system(size: 10))
                        Text("Hidden").font(RexFont.text(12, weight: .semibold))
                    }
                    .foregroundStyle(RexColor.mutedForeground)
                    .padding(.horizontal, RexSpacing.sm)
                    .padding(.vertical, 4)
                    .background(RexColor.muted)
                    .clipShape(Capsule())
                }

                Spacer(minLength: 0)
            }
            .padding(.top, RexSpacing.xs)
        }
    }

    /// The same sentence a want card makes, in the quieter register a Rex
    /// card can spare: the Rex is the headline, the wants are context.
    @ViewBuilder
    private func alsoWantedBadge(_ people: [RexProfileDetail]) -> some View {
        HStack(spacing: RexSpacing.xs) {
            facePile(people)
            Text(people.count == 1 ? "wants to try" : "\(people.count) want to try")
                .font(RexFont.text(11, weight: .medium))
                .foregroundStyle(RexColor.mutedForeground)
        }
    }

    /// The want card's one label, carrying the count and — from three people
    /// up — the same flame a Rex card gets, because a thing six friends all
    /// mean to try is exactly as interesting as one six friends have done.
    @ViewBuilder
    private var wantedByBadge: some View {
        let count = max(wanters.count, 1)
        let hot = count >= 3

        HStack(spacing: RexSpacing.xs) {
            if !wanters.isEmpty {
                wanterFaces
            }

            HStack(spacing: 4) {
                Image(systemName: hot ? "flame.fill" : "bookmark")
                    .font(.system(size: 10))
                Text(count == 1
                     ? "Wants to try"
                     : "\(count) want to try this")
                    .font(RexFont.text(hot ? 12 : 11, weight: hot ? .semibold : .medium))
            }
            .foregroundStyle(hot ? RexColor.accent : RexColor.mutedForeground)
            .padding(.horizontal, hot ? RexSpacing.sm : 0)
            .padding(.vertical, hot ? 4 : 0)
            .background(hot ? RexColor.accent.opacity(0.1) : .clear, in: Capsule())
        }
    }

    /// Overlapping faces rather than the item page's scrolling strip: a card
    /// has one line to spare, and four faces and a number say "a few people"
    /// faster than a row you have to swipe. Tapping the card still opens the
    /// page, where the full strip lives.
    @ViewBuilder
    private var wanterFaces: some View { facePile(wanters) }

    @ViewBuilder
    private func facePile(_ people: [RexProfileDetail]) -> some View {
        let shown = Array(people.prefix(4))
        HStack(spacing: -7) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, profile in
                UserAvatarView(
                    url: profile.avatar_url,
                    name: profile.display_name ?? profile.username,
                    size: 20
                )
                .overlay(Circle().stroke(RexColor.card, lineWidth: 1.5))
                .zIndex(Double(shown.count - index))
            }
        }
    }

    /// A book's subtitle is "Author Name · 2022" (see RexSearch's
    /// OpenLibrary import) — only the author part should read as tappable,
    /// not the publication year tacked on after it, so this splits on the
    /// " · " separator rather than making the whole string one tap target.
    private func bookSubtitleRow(_ subtitle: String, onTap: @escaping (String) -> Void) -> some View {
        let parts = subtitle.components(separatedBy: " · ")
        let author = parts.first ?? subtitle
        let rest = parts.count > 1 ? " · " + parts.dropFirst().joined(separator: " · ") : ""
        return HStack(spacing: 0) {
            Text(author)
                .font(RexFont.text(13))
                .foregroundStyle(RexColor.primary)
                .underline()
                .lineLimit(1)
                .contentShape(Rectangle())
                .onTapGesture { onTap(author) }
            if !rest.isEmpty {
                Text(rest)
                    .font(RexFont.text(13))
                    .foregroundStyle(RexColor.mutedForeground)
                    .lineLimit(1)
            }
        }
    }

    /// Nov 22 — "make the bar along the top a bit thicker and put the name
    /// of the category in the bar."
    ///
    /// There was already a bar along the top: the category-coloured hairline
    /// that runs round the card, 1.5pt of it. This gives that edge a job.
    /// The category used to be a capsule in the chip row below, which is now
    /// gone, so the colour and the word arrive together at the top of the
    /// card instead of being a tint in one place and a label in another.
    /// Nov 28 — the redesign deck. A flat strip: the type on the left, the
    /// poster's stance on the right, and nothing else in it.
    ///
    /// Two things left this bar. The wave, because "make the curve like in
    /// option 1" is the rounded white inset below — no feed card in the deck
    /// has a wave, and the detail page still does. And the rating, because
    /// "remove the 3.0/5 rating on every card".
    private var typeStrip: some View {
        HStack(spacing: 5) {
            Image(systemName: category.symbol)
                .font(.system(size: 11, weight: .semibold))
            Text(category.label.uppercased())
                // Nov 28 — "no text smaller than 11pt: type labels, dates,
                // thumbnail names and counts." This was 10.5.
                .font(.system(size: 11, weight: .bold))
                .tracking(0.9)
            Spacer(minLength: 0)
            stance
        }
        .foregroundStyle(accent)
        .padding(.horizontal, 13)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// What the poster means by this — been and loved it, or means to go.
    ///
    /// Confirmed 28 Nov: the heart on the strip is the *poster's* stance, not
    /// the viewer's own like. The viewer's like is the heart in the footer,
    /// which is the one that counts and the one that can be tapped.
    @ViewBuilder
    private var stance: some View {
        if rec.isBlast {
            // Nov 23 — sparkles are the "made by a machine" icon everywhere
            // else on a phone, and a blast is the opposite: a person asking
            // their friends.
            stanceLabel(icon: "megaphone", text: "Asking")
        } else if rec.isWant {
            stanceLabel(icon: "bookmark", text: "Wants to try")
        } else {
            // Nov 29 — "Phoebe had rated this 100 so why is it just heart?"
            //
            // Because the rating badge used to ride on the thumbnail and came
            // off with it on the 28th, and nothing took its place. A heart
            // says the poster liked it; 💯 Obsessed says how much, which is
            // the whole point of rating something.
            //
            // Nov 29, later — "unrated should not have an icon at all." The
            // heart was the fallback for rating 0, and that was the wrong
            // reading of what a 0 is: you cannot post a Rex without a rating
            // (AddRexView's canPost is `rating > 0`), so a 0 is never a Rex
            // somebody chose not to score. It is a trip stop or a list item,
            // which the schema has allowed to be unrated since 15 August, and
            // a heart on one of those claims an opinion nobody gave.
            //
            // RexRatingBadge already draws nothing below 1, so this is the
            // whole fix: ask it, and let it stay silent.
            //
            // Compact — the emoji alone. It went up as "💯 Obsessed" to
            // match the item page, and the word is the wrong trade on a feed
            // card: the strip's left-hand end already carries the category in
            // words, and a second word on the right turns a coloured bar into
            // a sentence. The emoji reads at a glance and the page still
            // spells it out when you get there.
            RexRatingBadge(raw: rec.rating, compact: true)
        }
    }

    /// Nov 29 — "remove this button."
    ///
    /// The ‹ MAP tab hung off the card's right edge at the review's height
    /// (deck, place option 3: "hinting you can swipe left to see the map").
    /// It went because the same card already carries "View on map" as the
    /// pill under the title, so the tab was a second control to the same
    /// place, sitting over the review and costing it 40pt of every line.
    ///
    /// Nothing is lost: the pill is the route, and the locality under the
    /// title is still tappable for the same jump.
    private var mapTabReserve: CGFloat { 0 }

    private func stanceLabel(icon: String, text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 10))
            Text(text)
                .font(.system(size: 11, weight: .bold))
                .tracking(0.4)
        }
    }

    /// Oct 3 — "The dino drawing is used as the thumbnail even when there's a
    /// real image."
    ///
    /// Two separate causes, both ending at the dino. The thumbnail only ever
    /// looked at `item.image_url`, so a Rex whose own photographs were sitting
    /// right there in the card's carousel still drew the mascot in the corner
    /// — the photo was on the recommendation, not the catalogue item. And a
    /// Google Places URL can't be loaded by AsyncImage at all (it needs the
    /// bundle-id header), so those failed into the mascot too.
    ///
    /// Nov 28 — which of the two wins now depends on the category. On a place
    /// the poster's own photograph is the better picture and is what the
    /// deck's place card shows; on a book or a film the catalogue art is, and
    /// somebody's photo of their own television is not.
    private func thumbnailURL(item: RexItem) -> URL? {
        let catalogueArtWins = category == .book || category == .tv
            || category == .movie || category == .podcast
        if !catalogueArtWins, let photo = rec.photo_urls?.first,
           let url = URL(string: photo) { return url }
        if let urlString = item.image_url, let url = URL(string: urlString) { return url }
        if let photo = rec.photo_urls?.first, let url = URL(string: photo) { return url }
        if let photo = rec.photo_url, let url = URL(string: photo) { return url }
        return nil
    }

    /// A jacket is portrait and a photograph is square, and forcing one into
    /// the other's box is why covers used to arrive cropped through the title.
    private var thumbnailSize: CGSize {
        category == .book
            ? CGSize(width: 74, height: 96)
            : CGSize(width: 76, height: 76)
    }


    /// Where it is. Shares a line with the subtitle now, so it is a view of
    /// its own rather than a row.
    @ViewBuilder
    private func localityRow(_ locality: String) -> some View {
        let canViewOnMap = onViewOnMap != nil && (category == .place || category == .event)
        HStack(spacing: 3) {
            Image(systemName: "mappin")
                .font(.system(size: 9))
            Text(locality)
                .font(RexFont.text(12.5, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(RexColor.mutedForeground)
        .contentShape(Rectangle())
        .onTapGesture {
            if canViewOnMap { onViewOnMap?(rec.item_id) }
        }
        // Sept 15 — "Can't click through to the details in this section, the
        // whole tile should bring me through" (Danny). It only takes the tap
        // when there is something for it to do; otherwise it falls through
        // to the card.
        .allowsHitTesting(canViewOnMap)
    }

    /// A line of secondary information under the title — a date, a year, a
    /// count. Set the same way wherever it appears, which is the whole point:
    /// "same title, date and review fonts" across every category.
    private func metaRow(icon: String, text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 10))
            Text(text)
                .font(RexFont.text(12.5, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(RexColor.mutedForeground)
    }

    /// Nov 28 — "add the year of release under the title, and for tv add how
    /// many series there are along with the year it was released."
    ///
    /// The year is the half that exists. It is baked into `items.subtitle` when
    /// the item is created — "2021 · Drama" for a film, "Madeline Miller ·
    /// 2011" for a book — so it comes back out here rather than by rewriting
    /// rows other screens still read.
    ///
    /// The series count does not exist anywhere: no column on `items`, and
    /// nothing has ever fetched one. That is a migration plus a lookup at
    /// import time, not a layout change, so it is deliberately absent rather
    /// than guessed. A card that says "6 series" because the card decided is
    /// worse than one that only says 2015.
    private func releaseLine(_ item: RexItem) -> String? {
        switch category {
        case .tv, .movie, .podcast: break
        default: return nil
        }
        return item.subtitle?
            .components(separatedBy: CharacterSet.decimalDigits.inverted)
            .first { part in
                guard part.count == 4, let n = Int(part) else { return false }
                return (1900...2099).contains(n)
            }
    }

    /// How many people other than the author have Rex'd this item.
    private var otherRexers: Int { max(0, rexCount - 1) }

    /// Whether the pill slot is already spoken for by something the category
    /// owns, in which case "Also Rex'd by N" stays where it has always been,
    /// in the row under the note.
    private var pillIsTakenByAction: Bool {
        if category == .place || category == .event,
           let item = rec.items, item.lat != nil, item.lng != nil,
           onViewOnMap != nil { return true }
        // A trip's route to the map takes the same slot — see actionPill.
        if category == .trip, onViewTripOnMap != nil, rec.items != nil { return true }
        if rec.isWant, onMarkBeen != nil,
           rec.user_id == RexAPI.shared.currentUserId { return true }
        return false
    }

    /// What "rate it" is called depends on what you'd have done with the
    /// thing. You are not "been" to a film.
    private var rateItPrompt: String {
        switch category {
        case .tv, .movie, .podcast: return "Seen? Rate it"
        case .book: return "Read it? Rate it"
        // Nov 29 — "recipes should say 'made it? Rate it'". You have not
        // "been" to a Basque cheesecake either.
        case .recipe: return "Made it? Rate it"
        default: return "Been? Rate it"
        }
    }

    /// The one pill under the heading. At most one, deliberately: two pills is
    /// two things asking to be tapped in a card whose whole surface is already
    /// a tap target, and every card in the deck shows exactly one.
    @ViewBuilder
    private func actionPill(item: RexItem) -> some View {
        if rec.isBlast {
            // Nov 29 — "I want to see how many responses have been submitted
            // on a blast." A blast is the one card with no action row along
            // the bottom (it is a question, not something to like or save),
            // so until now the card said nothing at all about whether anyone
            // had answered. This is the slot every other card keeps for its
            // one action, and on a blast the action is reading the answers.
            //
            // Drawn only once the count is known: a pill that says "No
            // answers yet" and then changes its mind is worse than one that
            // arrives a beat late with the truth.
            if let count = blastResponseCount {
                pill(icon: "bubble.left.and.bubble.right",
                     text: count == 0
                        ? "No answers yet"
                        : "\(count) \(count == 1 ? "answer" : "answers")") {
                    onCommentTap?()
                }
                .disabled(onCommentTap == nil)
            }
        } else if category == .place || category == .event,
           item.lat != nil, item.lng != nil, let onViewOnMap {
            // Nov 28 — places lost their map strip (option 3), so this pill
            // and the MAP tab on the card's edge are now the two ways to it.
            pill(icon: "map", text: "View on map") { onViewOnMap(rec.item_id) }
        } else if category == .trip, let onViewTripOnMap, let item = rec.items {
            // Nov 29 — a trip's only route to the map used to be the map
            // tile on the card, and option 2 replaced that tile with the
            // stops. Sept 10 — "when you click on the map in a trip card in
            // the feed, it should take you to a filtered view of the map with
            // just the pins for that trip" — so the route goes back in the
            // one slot every card keeps for it, rather than disappearing with
            // the picture it happened to be attached to.
            pill(icon: "map", text: "See the route") {
                onViewTripOnMap(rec.id, item.title)
            }
        } else if rec.isWant, let onMarkBeen,
                  rec.user_id == RexAPI.shared.currentUserId {
            // Nov 22 — "been?" on a want card, which had a row of its own
            // under the footer and now sits where the map pill does.
            pill(icon: "star", text: rateItPrompt, action: onMarkBeen)
        } else if otherRexers > 0 {
            HStack(spacing: 6) {
                pill(icon: otherRexers >= 3 ? "flame.fill" : "person.2.fill",
                     text: alsoRexdLabel,
                     tint: otherRexers >= 3 ? RexColor.accent : nil) {
                    showingRexers = true
                }
                // Dec 27 - the faces behind the number. Only people whose
                // names you could already see by tapping the pill, so this
                // reveals nothing new; it just saves the tap.
                //
                // The count and the faces can disagree, on purpose: the
                // count includes anyone who Rex'd anonymously, and they
                // have no face. "Also Rex'd by 3 friends" beside two faces
                // is correct, not a bug - the third chose not to be named.
                if !rexerFaces.isEmpty {
                    facePile(rexerFaces)
                        .onTapGesture { showingRexers = true }
                        .accessibilityLabel(facePileLabel)
                }
            }
        }
    }

    /// Spoken aloud, where a row of overlapping circles says nothing.
    private var facePileLabel: String {
        let names = rexerFaces.prefix(4).map { $0.display_name ?? $0.username }
        guard !names.isEmpty else { return "" }
        return names.count == 1
            ? "Also Rex'd by \(names[0])"
            : "Also Rex'd by " + names.dropLast().joined(separator: ", ") + " and " + names.last!
    }

    /// Three or more people is worth calling hot.
    private var alsoRexdLabel: String {
        otherRexers >= 3
            ? "Hot — \(otherRexers + 1) friends Rex'd this"
            : "Also Rex'd by \(otherRexers) \(otherRexers == 1 ? "friend" : "friends")"
    }

    private func pill(icon: String, text: String, tint: Color? = nil,
                      action: @escaping () -> Void) -> some View {
        let colour = tint ?? accent
        return Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 11))
                Text(text).font(RexFont.text(12, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(colour)
            .padding(.horizontal, 10)
            // Short of the 44pt tap target the rest of the app holds to: the
            // deck's pills are a third of the card's heading block and a 44pt
            // capsule there would be taller than the title beside it. 32 with
            // the row's own spacing around it is the compromise.
            .frame(minHeight: 32)
            .background(colour.opacity(0.14))
            .clipShape(Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    /// The card's title, before the line-breaking decision is made about it.
    private func titleText(_ item: RexItem, size: CGFloat) -> some View {
        Text(item.title)
            // Nov 28 — DM Sans Bold, not Archivo Black. Archivo is the
            // display face: it is very heavy and very wide, which is right
            // for a screen heading and the wordmark and wrong for a title
            // sitting beside a 76pt thumbnail. "TYCOZ - CRÊPERIE & OYSTER
            // BAR" took two lines in Archivo at any size the card could
            // afford. The whole deck sets card titles in the body face.
            .font(RexFont.text(size, weight: .bold))
            .foregroundStyle(RexColor.foreground)
    }

    /// Whether a subtitle is only saying the title over again.
    ///
    /// Case and punctuation are ignored, and the year is stripped first, so
    /// "Instinct" against "Instinct" matches and so would "Instinct (2024)".
    private func isJustTheTitleAgain(_ subtitle: String, title: String) -> Bool {
        func bare(_ text: String) -> String {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }
                .joined()
        }
        let stripped = bare(withoutYear(subtitle))
        return !stripped.isEmpty && stripped == bare(title)
    }

    /// Nov 22 — "remove publish / release dates from the main feed."
    ///
    /// The year is not a separate column; it is baked into items.subtitle
    /// when the item is created — "2021 · Drama" for a film, "Madeline
    /// Miller · 2011" for a book. So it comes out here, at the point of
    /// display, rather than by rewriting rows that other screens still want
    /// it on.
    ///
    /// Only a standalone four-digit year in the 19xx/20xx range, so "Sgt.
    /// Pepper 1967" keeps its title and "Catch-22" keeps its number. The
    /// separators either side go with it, or a stripped subtitle reads
    /// "· Drama".
    private func withoutYear(_ subtitle: String) -> String {
        let parts = subtitle
            .components(separatedBy: CharacterSet(charactersIn: "\u{00B7}|"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { part in
                guard part.count == 4, let n = Int(part) else { return !part.isEmpty }
                return !(1900...2099).contains(n)
            }
        return parts.joined(separator: " \u{00B7} ")
    }

    /// Nov 22 — "if map or user uploaded photo, then hero (across card). If
    /// stock image, then just thumbnail." And: "if hero pic, then no
    /// thumbnail."
    ///
    /// Two different kinds of picture were being treated as one. A film's
    /// poster and a book's jacket are stock: they are what the thing looks
    /// like, the same for everybody, and a 60pt square beside the title is
    /// exactly the right amount of them. A photograph somebody took is about
    /// this Rex in particular, and it deserves the width of the card.
    ///
    /// So a photograph becomes the hero and the thumbnail goes, because they
    /// would otherwise be the same image twice, 60pt of it stealing room
    /// from the title — "Paris Pour Le Weeke…".
    ///
    /// A map is a hero too, but it does not displace the thumbnail: a map
    /// and a picture of the place answer different questions, which is why a
    /// restaurant keeps its photograph beside the title and its map across
    /// the card below.
    ///
    /// Trips never show one. They have no catalogue art at all, so their
    /// thumbnail could only ever be the first of their own photographs —
    /// page one of the carousel directly beneath it.
    /// Nov 28 — the deck replaces all of the above with a simpler rule, and
    /// the rule is the reason the cards now look like one set: every card gets
    /// a thumbnail in the same corner at the same size.
    ///
    /// The hero went with the place card's map (option 3). A photograph that
    /// used to run the width of the card is now the thumbnail itself, and
    /// tapping it opens every photo full screen — which is what "allow users
    /// to click on the thumbnail to enlarge it" asks for, and is where the
    /// rest of the pictures went.
    private var showsThumbnail: Bool {
        // A blast is a question, not a thing, so there is nothing to
        // picture — it was showing the category's mascot, which is 46pt of
        // decoration holding the title away from the question underneath.
        if rec.isBlast { return false }
        // A trip shows its stops in a row underneath and a list shows its
        // items; either would otherwise repeat its own first photograph a
        // few points further up.
        if category == .trip || category == .list { return false }
        return true
    }

    @ViewBuilder
    private func thumbnail(item: RexItem) -> some View {
        Group {
            if let url = thumbnailURL(item: item) {
                // GoogleSafeAsyncImage, not AsyncImage: see thumbnailURL.
                GoogleSafeAsyncImage(url: url) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    // Sept 7 — "thumbnails aren't loading well on the feed".
                    // A dead or slow image URL left a plain grey square; the
                    // category's own illustration is a better answer than a
                    // blank tile, and it's what a Rex with no image at all
                    // already shows.
                    Image(category.placeholderImageName)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .background(RexColor.muted)
                }
                // Places added before the URL fix never render — whichever
                // card sees it first repairs it for everyone, since items
                // aren't per-user.
                .task {
                    if let urlString = item.image_url {
                        await RexAPI.shared.repairPlacePhotoIfNeeded(itemId: item.id, imageURL: urlString)
                    }
                }
            } else {
                // Kathryn's illustrated mascot, one per category, rather
                // than a plain tinted SF Symbol tile.
                Image(category.placeholderImageName)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .background(RexColor.muted)
                // #141 — backfill a thumbnail for pre-v10 Rex that predate
                // any category having automatic photo lookup.
                .task {
                    await RexAPI.shared.repairMissingThumbnailIfNeeded(
                        itemId: item.id, type: item.type, title: item.title, subtitle: item.subtitle
                    )
                }
            }
        }
        // Nov 23 — "too much blank space, needs to move up", twice, both
        // times on a card whose text column is a single line. The header row
        // is as tall as the taller of its two sides, and that was always the
        // thumbnail: 60pt of it against a 24pt title left 36pt of nothing
        // between the title and the note underneath. 46 takes most of that
        // back without the picture stopping being a picture.
        // Nov 28 — 46 was sized for a card where a photograph ran full width
        // underneath and the thumbnail was only ever catalogue art. It is the
        // only picture on the card now, so it takes the deck's size.
        .frame(width: thumbnailSize.width, height: thumbnailSize.height)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture {
            // "Allow users to click on the thumbnail to enlarge it."
            let photos = rec.photo_urls ?? []
            if !photos.isEmpty { viewingPhotos = PhotoRoute(urls: photos) }
        }
        // A card with no photographs of its own has nothing to enlarge — the
        // tap should fall through and open the item instead.
        .allowsHitTesting(!(rec.photo_urls ?? []).isEmpty)
    }

    @ViewBuilder
    private var authorRow: some View {
        if let creator = rec.creators {
            HStack(spacing: RexSpacing.xs) {
                Text(creator.emoji ?? "\u{1F3A4}")
                Text(creator.name).font(RexFont.text(12, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, RexSpacing.sm)
            .padding(.vertical, 3)
            .background(Color(hex: creator.color.replacingOccurrences(of: "#", with: "")))
            .clipShape(Capsule())
        } else if rec.is_anonymous == true, rec.user_id != RexAPI.shared.currentUserId {
            // Posted anonymously — no name, no link to the profile. It still
            // counts toward their tally, we just don't say whose it is.
            HStack(spacing: RexSpacing.sm) {
                Image(systemName: "person.fill.questionmark")
                    .font(.system(size: 12))
                    .foregroundStyle(RexColor.mutedForeground)
                    .frame(width: 24, height: 24)
                    .background(RexColor.muted)
                    .clipShape(Circle())
                Text("Anonymous")
                    .font(RexFont.text(13, weight: .medium))
                    .foregroundStyle(RexColor.mutedForeground)
            }
        } else if let author = rec.profiles {
            // Tapping the author opens their profile. A nested tap gesture wins
            // over the card's, which a NavigationLink here did not.
            HStack(spacing: RexSpacing.sm) {
                UserAvatarView(
                    url: author.avatar_url,
                    name: author.display_name ?? author.username,
                    size: 24
                )
                // Nov 29 — "move the time posted under the user name so [you]
                // can always see enough of the name."
                //
                // Build 115 put them side by side, on the theory that the
                // pill slot had bought this row enough width. It had not: the
                // time was pinned to its natural size and the name was the
                // only thing left that could give, so it gave all of it —
                // "gem…", "p", and on one card a bare "|" where a name should
                // have been ("can't see user name anymore"). Stacked, the
                // name has the whole column to itself and the row's width
                // stops being a fight it can lose.
                VStack(alignment: .leading, spacing: 1) {
                    Text(author.display_name ?? author.username)
                        .font(RexFont.text(13, weight: .medium))
                        .foregroundStyle(RexColor.foreground)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if !relativeTime.isEmpty {
                        Text(relativeTime)
                            .font(RexFont.text(11))
                            .foregroundStyle(RexColor.mutedForeground)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                onAuthorTap?(rec.user_id, author.display_name ?? author.username)
            }
        } else {
            Text("Someone")
                .font(RexFont.text(13, weight: .medium))
                .foregroundStyle(RexColor.foreground)
        }
    }
}

private struct NoteHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct NoteShownHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Nov 28 — the row of children on a trip or a list card.
///
/// "A swipeable row of pub photos with each pub's name underneath, and an
/// arrow on the right hinting there are more." Trips take the same row with
/// their stops in itinerary order (option 2); lists take three bigger ones.
///
/// Both sources already existed and both return whole `FeedRecommendation`s,
/// so the photograph and the name arrive together in one request —
/// `fetchTripStops` and `fetchListItems`. No new endpoint, and no second
/// round trip for the pictures.
///
/// It replaces TripMapTileView on the card. The map has not gone: it is still
/// what the trip's own page draws, and still what the map tab filters. What
/// went is a map of Paris standing in for the eight places the trip is about.
struct CardChildStrip: View {
    enum Source: Equatable, Hashable {
        case trip(String)
        case list(String)

        var id: String {
            switch self {
            case .trip(let id), .list(let id): return id
            }
        }

        var isTrip: Bool {
            if case .trip = self { return true }
            return false
        }
    }

    /// Already loaded, by the card above. This view does no fetching of its
    /// own: the count line under the title needs the same answer, and two
    /// views asking separately is two requests that can disagree.
    let children: [FeedRecommendation]
    let category: RexCategory
    var tileWidth: CGFloat = 98
    var tileHeight: CGFloat = 74
    var onOpen: ((String) -> Void)? = nil

    /// How wide the strip actually got. The arrow is drawn from this rather
    /// than from a guess at how many tiles fit: 98pt tiles fit three on a
    /// 393pt iPhone and four on a 440pt one, and an arrow promising a fifth
    /// that is already on screen is the complaint from build 111 ("this says
    /// there are photos to scroll to the right to see but there aren't").
    @State private var availableWidth: CGFloat = 0
    /// How far it has been scrolled. The arrow is a promise, so it goes away
    /// once it has been kept — an arrow still pointing right at the end of
    /// the row is the same wrong claim as one drawn over a row that fits.
    @State private var scrolled: CGFloat = 0

    /// Capped. A list of sixty pubs reads fine as "the first dozen, swipe for
    /// more", and every extra tile is another image request on a card that
    /// may well scroll past before anyone looks at it. The count line above
    /// still says sixty, because it counts the fetch and not the strip.
    private var shown: [FeedRecommendation] { Array(children.prefix(12)) }

    private var contentWidth: CGFloat {
        let n = CGFloat(shown.count)
        return n * tileWidth + max(0, n - 1) * 9 + RexSpacing.cardPadding * 2
    }

    private var hasMore: Bool {
        // Unmeasured means unknown, and an arrow drawn on a guess is the bug
        // it is there to avoid. It appears on the next layout pass.
        guard availableWidth > 0 else { return false }
        // A point of slack at each end: a scroll that lands a hair short of
        // the end should not leave an arrow pointing at nothing, and a row
        // that overflows by less than a point is a rounding difference.
        return contentWidth - availableWidth - scrolled > 1
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 9) {
                ForEach(shown) { child in
                    tileColumn(child)
                }
            }
            .padding(.horizontal, RexSpacing.cardPadding)
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: StripOffsetKey.self,
                        value: -proxy.frame(in: .named(Self.space)).minX
                    )
                }
            )
        }
        .coordinateSpace(name: Self.space)
        // #120 — a horizontal drag here is a scroll through the stops, not a
        // swipe that takes the card off the feed.
        .swipeToRemoveExclusionZone()
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: StripWidthKey.self,
                                       value: proxy.size.width)
            }
        )
        .onPreferenceChange(StripWidthKey.self) { availableWidth = $0 }
        .onPreferenceChange(StripOffsetKey.self) { scrolled = $0 }
        .overlay(alignment: .trailing) {
            // "An arrow on the right hinting there are more." Only when there
            // genuinely are: tiles that all fit need no affordance, and one
            // drawn anyway is a promise of something that is not there.
            if hasMore {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(RexColor.foreground)
                    .frame(width: 26, height: 26)
                    .background(RexColor.card, in: Circle())
                    .shadow(color: .black.opacity(0.16), radius: 3, y: 1)
                    .padding(.trailing, 6)
                    // Centred on the pictures rather than on the whole
                    // column, so it does not sit over a stop's name.
                    .offset(y: -(nameHeight / 2))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: hasMore)
        .padding(.bottom, RexSpacing.md)
    }

    /// The name line's share of the column's height, used to centre the arrow
    /// on the tiles. 11pt type plus the 5pt gap above it.
    private var nameHeight: CGFloat { 19 }

    private static let space = "CardChildStrip"

    /// One stop. A button, not a picture: tapping a stop opens that place,
    /// which is the whole reason for showing its face on the card.
    @ViewBuilder
    private func tileColumn(_ child: FeedRecommendation) -> some View {
        let name = child.items?.title ?? ""
        let column = VStack(alignment: .leading, spacing: 5) {
            tile(child)
                .frame(width: tileWidth, height: tileHeight)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            Text(name)
                // "No text smaller than 11pt: type labels, dates, thumbnail
                // names and counts."
                .font(RexFont.text(11))
                .foregroundStyle(RexColor.mutedForeground)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: tileWidth, alignment: .leading)
        }
        .contentShape(Rectangle())

        if let onOpen {
            Button { onOpen(child.item_id) } label: { column }
                .buttonStyle(.plain)
                .accessibilityLabel(name.isEmpty ? "Open this stop" : "Open \(name)")
        } else {
            // No destination wired (the layout harness, a share preview):
            // drawn, and left to fall through to the card rather than drawn
            // as a button that does nothing.
            column
        }
    }

    @ViewBuilder
    private func tile(_ child: FeedRecommendation) -> some View {
        // The stop's own photograph first, then the catalogue picture.
        // Nov 28 deck, the list page — "ensure the thumbnail images for
        // products or places are being properly inputted": photo_url is the
        // older single-photo column and plenty of rows still only have that
        // one, so it is tried too rather than falling to the dino.
        let urlString = child.photo_urls?.first
            ?? child.photo_url
            ?? child.items?.image_url
        if let urlString, !urlString.isEmpty, let url = URL(string: urlString) {
            // GoogleSafeAsyncImage, not AsyncImage: a Google Places photo
            // needs the bundle-id header and fails into the placeholder
            // otherwise. See thumbnailURL.
            GoogleSafeAsyncImage(url: url) { image in
                image.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                placeholder
            }
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        // The child's own category, when it has one: a list of books and a
        // list of restaurants are both lists, and the parent's mascot on
        // every tile says only which card you are looking at.
        Image(category.placeholderImageName)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .background(RexColor.muted)
    }
}

private struct StripWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct StripOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Nov 29 — one fetch per trip or list, shared by every card showing it.
///
/// The strip used to fetch inside itself, which meant a feed with the same
/// trip in two places asked twice, and a card scrolled off the screen and
/// back asked again and grew its strip from nothing a second time. Neither is
/// visible as a bug so much as a feed that keeps rearranging itself under
/// your thumb.
///
/// Held briefly rather than for the session: a stop added to a trip should
/// show up when you come back to the feed, not after a restart.
@MainActor
final class CardChildrenCache {
    static let shared = CardChildrenCache()

    private struct Entry {
        let children: [FeedRecommendation]
        let at: Date
    }

    private var entries: [CardChildStrip.Source: Entry] = [:]
    private var inFlight: [CardChildStrip.Source: Task<[FeedRecommendation]?, Never>] = [:]
    private let ttl: TimeInterval = 120

    func cached(_ source: CardChildStrip.Source) -> [FeedRecommendation]? {
        guard let entry = entries[source],
              Date().timeIntervalSince(entry.at) < ttl else { return nil }
        return entry.children
    }

    /// nil when the fetch failed, which is not the same as a trip with no
    /// stops: a failure is retried on the next appearance, an empty trip is
    /// remembered as empty and draws no strip.
    func load(_ source: CardChildStrip.Source) async -> [FeedRecommendation]? {
        if let hit = cached(source) { return hit }
        if let running = inFlight[source] { return await running.value }

        let task = Task<[FeedRecommendation]?, Never> {
            switch source {
            case .trip(let id):
                return try? await RexAPI.shared.fetchTripStops(tripRecommendationId: id)
            case .list(let id):
                return try? await RexAPI.shared.fetchListItems(listRecommendationId: id)
            }
        }
        inFlight[source] = task
        let fetched = await task.value
        inFlight[source] = nil
        if let fetched { entries[source] = Entry(children: fetched, at: Date()) }
        return fetched
    }

    /// After anything that changes what is on a trip or a list, so the feed
    /// does not keep showing the row as it was two minutes ago.
    func forget(_ source: CardChildStrip.Source) {
        entries[source] = nil
    }

    /// Dropped whenever the feed itself reloads. A card already on screen
    /// keeps what it fetched — its own `.task` has run and will not run again
    /// until the row is recycled — so this is not an instant refresh; it is
    /// what stops a stop added five minutes ago from still being missing when
    /// you scroll back up to the trip. The 120s window covers the rest.
    func forgetAll() {
        entries.removeAll()
    }
}
