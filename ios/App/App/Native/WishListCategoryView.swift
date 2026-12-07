import SwiftUI

/// Where a "My Wish Lists" shelf tile leads — every want in one category, as
/// a plain swipe-to-remove list.
struct WishListRoute: Hashable {
    let category: RexCategory
}

struct WishListCategoryView: View {
    let route: WishListRoute

    @State private var wants: [WantRow] = []
    @State private var isLoading = true
    @State private var pushedItemId: String?
    /// Sept 9 — one sheet modifier, not two. Stacking `.sheet` modifiers
    /// on the same view silently drops all but one of them, which is why
    /// "Rate it" appeared to do nothing: the collection sheet below it won.
    /// Same fault, same fix as AddRexView (5 Sept) and CollectionDetailView
    /// (8 Sept).
    private enum ActiveSheet: Identifiable {
        case edit(FeedRecommendation)
        case collection(WantRow)
        /// Sept 29, Gemma planning Cornwall: "I want to add 'want to try'
        /// places to a trip, order them by day, and once I'm there scroll
        /// through and add my take to the ones I actually go to."
        ///
        /// Everything that needs existed already — AddToTripView takes an
        /// item id and creates an unrated stop, which is exactly a place you
        /// plan to go and haven't been to yet. It was just never offered on a
        /// want, so a wish list was a dead end.
        case trip(WantRow)
        var id: String {
            switch self {
            case .edit(let rec): return "edit-\(rec.id)"
            case .collection(let want): return "collection-\(want.id)"
            case .trip(let want): return "trip-\(want.id)"
            }
        }
    }
    @State private var activeSheet: ActiveSheet?
    /// The context-menu buy goes through RexOutboundLink.open, which needs the
    /// environment's opener — the row button uses RexOutboundLinkButton, which
    /// has its own.
    @Environment(\.openURL) private var openURL
    /// Sept 7 — "need to be able to edit from want to try to rating once the
    /// book has been read". This screen had no edit path at all: you could
    /// remove a want or open the item, and that was it — so there was
    /// nowhere to say you'd actually done the thing. EditRexView already
    /// knows how to convert a want into a rated Rex (see its wantRowId), it
    /// just needed reaching from here.
    /// Sub-category filter (genre) within this one category — same idea as
    /// the feed's own subcategory row, just scoped to what's actually saved
    /// here rather than the whole feed.
    @State private var subFilter: String?
    /// Dec 2 — "I want to be able to see this view on a map."
    ///
    /// Lists and collections have had a Map segment since 14 October; the
    /// saved list never got one, which is odd given it is the screen most
    /// likely to be read as a shape — twelve places you mean to get to, and
    /// the useful question is which of them are near each other.
    ///
    /// Not remembered between visits, for the same reason the list's own
    /// toggle isn't: whether you want the map is a question about what you
    /// are looking at now, not a habit.
    @State private var mapped = false

    private var availableSubcategories: [String] {
        var set = Set<String>()
        for want in wants {
            set.formUnion(splitGenres(want.items?.genre))
        }
        return set.sorted()
    }

    private var visibleWants: [WantRow] {
        guard let subFilter else { return wants }
        return wants.filter { splitGenres($0.items?.genre).contains(subFilter) }
    }

    /// The saved places that can actually go on a map. Books and films
    /// cannot, and neither can a place Google never gave us a pin for, so the
    /// toggle only appears when there is something to show.
    private var mappablePlaces: [MapPlace] {
        var seen = Set<String>()
        return visibleWants.compactMap { want -> MapPlace? in
            guard let item = want.items,
                  ["place", "event"].contains(item.type),
                  let lat = item.lat, let lng = item.lng,
                  seen.insert(item.id).inserted
            else { return nil }
            return MapPlace(
                id: item.id, title: item.title, subtitle: item.subtitle,
                type: item.type, genre: item.genre, address: item.address,
                lat: lat, lng: lng, image_url: item.image_url,
                // A want is not a recommendation — nobody has been yet — but
                // MapPlace needs one row to draw a pin, so this carries the
                // want's own id and no rating. rating 0 is what the schema
                // uses for "not rated", per migration 20260815095959.
                recommendations: [MapRecStub(
                    id: want.id, rating: 0, user_id: "",
                    trip_id: nil, profiles: nil
                )]
            )
        }
    }

    private var title: String {
        switch route.category {
        case .place: return "Places to go"
        case .trip: return "Trips to take"
        case .book: return "Books to read"
        case .movie: return "Films to watch"
        case .tv: return "TV to watch"
        case .podcast: return "Podcasts to listen to"
        case .recipe: return "Recipes to cook"
        case .event: return "Events to attend"
        case .other: return "Other"
        // A "want to try" for a List doesn't really make sense (you don't
        // want-to-try a list of things, you'd want the things on it) — kept
        // for exhaustiveness rather than because this is reachable today.
        case .list: return "Lists"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RexSpacing.sm) {
                if isLoading {
                    ForEach(0..<4, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: RexRadius.card)
                            .fill(RexColor.muted)
                            .frame(height: 66)
                    }
                } else if wants.isEmpty {
                    empty()
                } else {
                    if !availableSubcategories.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: RexSpacing.sm) {
                                ForEach(availableSubcategories, id: \.self) { genre in
                                    filterChip(genre, isSelected: subFilter == genre) {
                                        subFilter = (subFilter == genre) ? nil : genre
                                    }
                                }
                            }
                            .padding(.horizontal, 1)
                        }
                        .padding(.bottom, RexSpacing.xs)
                    }

                    // Dec 2 — "I want to be able to see this view on a map."
                    // Offered only where there is something to put on one, so
                    // Books to read never grows a button that can only
                    // disappoint — the same rule the list's own toggle uses.
                    if !mappablePlaces.isEmpty {
                        Picker("", selection: $mapped) {
                            Text("List").tag(false)
                            Text("Map").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .padding(.bottom, RexSpacing.xs)
                    }

                    if mapped, !mappablePlaces.isEmpty {
                        ListMapSection(
                            suppliedPlaces: mappablePlaces,
                            listName: title,
                            height: 460
                        )
                    } else {
                    if visibleWants.isEmpty {
                        Text("Nothing matches that filter.")
                            .font(RexFont.text(13))
                            .foregroundStyle(RexColor.mutedForeground)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                    }
                    ForEach(visibleWants) { want in
                        if let item = want.items {
                            SwipeToRemove(
                                label: "Remove",
                                systemImage: "bookmark.slash",
                                onTap: { pushedItemId = item.id },
                                action: { await remove(want) }
                            ) {
                                HStack(spacing: RexSpacing.md) {
                                    thumb(item)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.title)
                                            .font(RexFont.text(15, weight: .medium))
                                            .foregroundStyle(RexColor.foreground)
                                            .lineLimit(1)
                                        if let sub = item.subtitle ?? item.address, !sub.isEmpty {
                                            Text(sub)
                                                .font(RexFont.text(12))
                                                .foregroundStyle(RexColor.mutedForeground)
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer()

                                    // Sept 9 — "you should be able to edit
                                    // a want to try as well as a Rex". It
                                    // opens the same editor a Rex gets —
                                    // rate it, fix the title, correct the
                                    // address, delete it — so the label
                                    // says Edit rather than only naming the
                                    // one thing it used to be for.
                                    // Oct 22 — "can we then find a way to
                                    // build a 'buy my want to reads'."
                                    //
                                    // A want-to-read list is a list of things
                                    // you have decided you want and not yet
                                    // got, which is a shopping list wearing
                                    // another name. Buying one meant opening
                                    // it, finding the pill, coming back, and
                                    // doing it again — so a list of twelve was
                                    // thirty-six taps and nobody would.
                                    //
                                    // A cart rather than the words, because
                                    // Edit already has the room in this row
                                    // and two bordered capsules side by side
                                    // start to look like a toolbar. The full
                                    // label is in the long-press menu below,
                                    // where there is space to say which of
                                    // Buy, Rent or Find this actually is.
                                    if let amazonURL = RexOutboundLink.amazonSearch(
                                        forTitle: item.title,
                                        subtitle: item.subtitle,
                                        category: route.category
                                    ) {
                                        RexOutboundLinkButton(url: amazonURL) {
                                            Image(systemName: "cart")
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundStyle(RexColor.primary)
                                                .frame(width: 32, height: 32)
                                                .overlay(Circle().stroke(RexColor.primary, lineWidth: 1))
                                        }
                                        .accessibilityLabel(RexOutboundLink.amazonLabel(for: route.category))
                                    }

                                    Button {
                                        activeSheet = .edit(asRecommendation(want))
                                    } label: {
                                        Text("Edit")
                                            .font(RexFont.text(12, weight: .semibold))
                                            .foregroundStyle(RexColor.primary)
                                            .padding(.horizontal, RexSpacing.md)
                                            .padding(.vertical, 7)
                                            .overlay(Capsule().stroke(RexColor.primary, lineWidth: 1))
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(RexSpacing.md)
                                .rexCard()
                                // A folder badge when it's already in one —
                                // otherwise there was no way to tell without
                                // opening the sheet.
                                .overlay(alignment: .topTrailing) {
                                    if want.list_id != nil {
                                        Image(systemName: "folder.fill")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(RexColor.primaryForeground)
                                            .padding(5)
                                            .background(RexColor.primary)
                                            .clipShape(Circle())
                                            .padding(6)
                                    }
                                }
                            }
                            .contextMenu {
                                if let amazonURL = RexOutboundLink.amazonSearch(
                                    forTitle: item.title,
                                    subtitle: item.subtitle,
                                    category: route.category
                                ) {
                                    Button {
                                        Task { await RexOutboundLink.open(amazonURL, using: openURL) }
                                    } label: {
                                        Label(RexOutboundLink.amazonLabel(for: route.category), systemImage: "cart")
                                    }
                                }
                                Button {
                                    activeSheet = .edit(asRecommendation(want))
                                } label: {
                                    Label("Edit", systemImage: "pencil")
                                }
                                Button {
                                    activeSheet = .collection(want)
                                } label: {
                                    Label(
                                        want.list_id != nil ? "Change collection" : "Add to collection",
                                        systemImage: "folder.badge.plus"
                                    )
                                }
                                // Only places and events can be stops on a
                                // trip — a book you want to read isn't
                                // somewhere you go.
                                if want.items.map({ RexCategory(rawValue: $0.type) == .place
                                        || RexCategory(rawValue: $0.type) == .event }) == true {
                                    Button {
                                        activeSheet = .trip(want)
                                    } label: {
                                        Label("Add to a trip", systemImage: "suitcase")
                                    }
                                }
                            }
                        }
                    }
                    } // end of the list branch; the map is the other one
                }

                // Only where the carts above actually appear — a wish list of
                // places has no Amazon links and nothing to declare.
                if RexOutboundLink.amazonLabelApplies(to: route.category) {
                    AmazonDisclosure()
                }
            }
            .padding(.horizontal, RexSpacing.page)
            .padding(.vertical, RexSpacing.lg)
        }
        .background(RexColor.background.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        // Oct 22 — "let's make the shareable wish list." Only on a list
        // somebody could buy from, and only when there is something on it:
        // sharing an empty page is sending a 404.
        .toolbar {
            if RexOutboundLink.amazonLabelApplies(to: route.category),
               !wants.isEmpty,
               let me = RexAPI.shared.currentUserId,
               let link = RexShareLink.wishListURL(userId: me, category: route.category.rawValue) {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: link, message: Text(shareMessage)) {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
            }
        }
        .navigationDestination(item: $pushedItemId) { ItemDetailView(itemId: $0) }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .edit(let rec):
                EditRexView(
                    rec: rec,
                    onSaved: { Task { await load() } },
                    onDeleted: { Task { await load() } }
                )
            case .collection(let want):
                AddWantToListView(want: want) { newListId in
                    if let index = wants.firstIndex(where: { $0.id == want.id }) {
                        wants[index].list_id = newListId
                    }
                }
            case .trip(let want):
                // The want stays where it is. It's a thing you still haven't
                // done; the trip stop is the plan to do it, and rating the
                // stop later is what marks it done.
                AddToTripView(
                    itemId: want.item_id,
                    itemTitle: want.items?.title ?? "This place",
                    onDone: {}
                )
            }
        }
        .task { await load() }
    }

    private func filterChip(_ label: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 13, weight: .medium))
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(isSelected ? RexColor.primary : RexColor.card)
                .foregroundStyle(isSelected ? RexColor.primaryForeground : RexColor.foreground)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(RexColor.border, lineWidth: isSelected ? 0 : 1))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func thumb(_ item: RexItem) -> some View {
        Group {
            if let s = item.image_url, let url = URL(string: s) {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().aspectRatio(contentMode: .fill)
                    } else { RexColor.muted }
                }
            } else {
                RexColor.muted.overlay(
                    Image(systemName: RexCategory(rawType: item.type).symbol)
                        .foregroundStyle(RexColor.mutedForeground)
                )
            }
        }
        .frame(width: 46, height: 46)
        .clipShape(RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous))
    }

    private func empty() -> some View {
        VStack(spacing: RexSpacing.sm) {
            Text("Nothing here yet")
                .font(RexFont.display(20, weight: .semibold))
                .foregroundStyle(RexColor.foreground)
            Text("Tap the bookmark on any Rex and it'll land here.")
                .font(RexFont.text(14))
                .foregroundStyle(RexColor.mutedForeground)
                .multilineTextAlignment(.center)
        }
        .padding(RexSpacing.xxl)
        .frame(maxWidth: .infinity)
    }

    /// The same synthetic shape fetchWantsFeed produces for a want, so
    /// EditRexView recognises it as one (it keys off the "want-" prefix) and
    /// offers the want/rated switch.
    private func asRecommendation(_ want: WantRow) -> FeedRecommendation {
        FeedRecommendation(
            id: "want-\(want.id)",
            rating: 0,
            note: nil,
            created_at: want.created_at,
            photo_url: nil,
            photo_urls: nil,
            tags: nil,
            user_id: RexAPI.shared.currentUserId ?? "",
            item_id: want.item_id,
            items: want.items,
            profiles: nil,
            creators: nil,
            trip_section: nil,
            is_anonymous: false,
            list_section: nil,
            show_in_feed: nil,
            recommendation_tags: nil
        )
    }

    private func remove(_ want: WantRow) async {
        guard let itemId = want.items?.id else { return }
        wants.removeAll { $0.id == want.id }
        try? await RexAPI.shared.removeWant(itemId: itemId)
    }

    /// Words only. ShareLink appends the URL itself, so a message carrying it
    /// too sends the link twice — the same mistake RexInvite's note warns
    /// about.
    private var shareMessage: String {
        switch route.category {
        case .book: return "Here's what I'm hoping to read \u{2014} if you're ever stuck for a present."
        case .movie, .tv: return "Here's what I'm hoping to watch."
        default: return "Here's what I'm after at the moment."
        }
    }

    private func load() async {
        isLoading = true
        let all = (try? await RexAPI.shared.fetchWants()) ?? []
        wants = all.filter { RexCategory(rawType: $0.items?.type) == route.category }
        isLoading = false
    }
}
