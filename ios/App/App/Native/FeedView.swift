import SwiftUI

struct NotificationsRoute: Hashable {}
/// "I would prefer the profile to always be a new screen. not a pop up. in
/// an existing screen." — was a `.sheet`; pushed onto this stack now
/// instead, same as everywhere else Feed navigates to.
struct ProfileRoute: Hashable {}

struct FeedView: View {
    var onSignedOut: () -> Void
    /// Incremented by the tab bar when Feed is tapped while already active.
    var popToRootSignal: Int = 0
    /// Friends moved up here from the bottom tab bar, per Kathryn's ask —
    /// Friends is still a real tab (MainTabView keeps it alive so its own
    /// scroll position/state survive), this just switches `selection` to
    /// it instead of being reachable from the bottom bar directly.
    var onFriendsTap: () -> Void = {}
    /// Bumped by MainTabView's raised "+" button (Add-a-Rex moved back
    /// there, per Kathryn's ask) whenever that sheet dismisses, so the feed
    /// picks up whatever was just posted the same way it always has.
    var addRexRefreshSignal: Int = 0
    /// #133 "view on map" — MainTabView switches to the Map tab and jumps
    /// to this item's pin.
    var onViewOnMap: ((String) -> Void)? = nil
    /// Trip id and title — see MainTabView.focusMap(onTrip:title:).
    var onViewTripOnMap: ((String, String) -> Void)? = nil

    @State private var path = NavigationPath()
    /// Oct 5 — where a tapped push notification wants to go. The feed owns the
    /// navigation stack that can reach all of it, so MainTabView switches to
    /// this tab and hands the destination over rather than trying to drive a
    /// stack it doesn't own.
    @ObservedObject private var pushRouter = RexPushRouter.shared

    @State private var recommendations: [FeedRecommendation] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    /// Was a single optional category — "filter two things at once, ie if
    /// you're only interested in books and films" needed real multi-select,
    /// not a picker that replaces itself on every tap.
    @State private var selectedCategories: Set<RexCategory> = []
    @State private var subFilter: String?
    /// The cuisine row, separate from `subFilter` so that narrowing Restaurant
    /// to Italian keeps Restaurant lit. One filter that both rows wrote to
    /// would mean picking a cuisine silently let go of the shape above it.
    @State private var cuisineFilter: String?
    @State private var blastsOnly = false
    /// Nov 9 — sorting the feed by hotness.
    ///
    /// Not the same as most liked, which counts hearts on one post. Hot
    /// counts how many people Rex'd the *thing* — the number next to the dino
    /// on every card — so the restaurant four friends swear by rises above
    /// the one that got four hearts from the same crowd.
    ///
    /// "Hot means 3+ friends", which is the threshold RecommendationCardView
    /// has always used for its flame badge. So this sorts on exactly what
    /// that badge counts and the word means one thing on the screen. A
    /// time-decayed version was considered and turned down: it would have
    /// ranked a card above another that visibly says it is hotter.
    private enum SortMode: String { case recent, mostLiked, hot }
    /// Nov 22 — "persist sort and position". Position is the reload above;
    /// this is the sort. It was @State, so choosing Hot lasted until the
    /// next launch and then quietly became Most recent again — which reads
    /// as the app forgetting rather than as a default.
    @AppStorage("rex.feedSortMode") private var sortModeRaw: String = SortMode.recent.rawValue
    private var sortMode: SortMode {
        get { SortMode(rawValue: sortModeRaw) ?? .recent }
        nonmutating set { sortModeRaw = newValue.rawValue }
    }
    @State private var likeCounts: [String: Int] = [:]
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    @State private var noInspirationFor: RexCategory?
    @State private var myProfile: RexProfileDetail?
    /// Sept 9 — one sheet modifier, not three. Stacking `.sheet` modifiers
    /// on the same view silently drops all but one of them: "add to
    /// collection" and "add to trip" from a card's context menu were both
    /// dead, losing to the edit sheet above them. Same fault, same fix as
    /// AddRexView (5 Sept), CollectionDetailView and WishListCategoryView.
    private enum ActiveSheet: Identifiable {
        case edit(FeedRecommendation)
        /// Nov 22 — the same sheet, opened already flipped from want to rated.
        case markBeen(FeedRecommendation)
        case collection(FeedRecommendation)
        case wantCollection(FeedRecommendation)
        case trip(FeedRecommendation)
        case comments(FeedRecommendation)
        case report(ReportSubject)
        var id: String {
            switch self {
            case .report(let subject): return "report-\(subject.id)"
            case .edit(let rec): return "edit-\(rec.id)"
            case .markBeen(let rec): return "been-\(rec.id)"
            case .collection(let rec): return "collection-\(rec.id)"
            case .wantCollection(let rec): return "wantcollection-\(rec.id)"
            case .trip(let rec): return "trip-\(rec.id)"
            case .comments(let rec): return "comments-\(rec.id)"
            }
        }
    }
    @State private var activeSheet: ActiveSheet?

    /// #129/live report — a category filter or search query used to just
    /// re-slice `recommendations`, which fetchFeed() caps at 50 unfiltered
    /// rows. Filtering to a rare category ("only 1 film") or searching for
    /// anything older than the last 50 posts ("recent Rex's also don't
    /// come up") came back near-empty even though the content exists. When
    /// this is non-nil, it's a dedicated wider server-side fetch for the
    /// active filter/search, and takes over from `recommendations` as
    /// `matching`'s base; nil means no filter/search is active, so the
    /// normal capped feed is exactly what should show.
    @State private var filteredRecommendations: [FeedRecommendation]?
    @State private var isLoadingFiltered = false
    @State private var filterFetchTask: Task<Void, Never>?

    /// Paging for the unfiltered feed — see loadMore().
    private let feedPageSize = 50
    @State private var feedOffset = 0
    @State private var hasMoreFeed = true
    @State private var isLoadingMore = false

    /// Every category, always offered — not just the ones present in the
    /// currently-loaded page.
    ///
    /// This used to filter down to Set(recommendations...) so we wouldn't
    /// show a filter that would return nothing. That reasoning held when
    /// the feed loaded in full, but fetchFeed() caps at 50 rows (see
    /// RexAPI.fetchFeed) — so a category with real posts just outside that
    /// window would silently lose its chip. TestFlight caught this
    /// directly: "The filter has lost some of the filters including movie
    /// tv show podcast recipe stuff etc." A tapped category with nothing
    /// in the current page now lands on the existing noMatchesState
    /// ("Nothing matches") instead of the chip vanishing, which is the
    /// same honest outcome without the disappearing-button confusion.
    private var availableCategories: [RexCategory] { rexAllCategories }

    /// Subcategories (genres) within the selected category, mirroring the
    /// web. Only offered for a single selected category — genre doesn't
    /// mean the same thing across, say, Books and Films at once, so this
    /// stays out of the way once more than one category is picked.
    /// Oct 5 — "'mujeres en china' is the third subcategory when you filter by
    /// books." It was: this built the row from every distinct genre string in
    /// the feed, and `genre` holds two different things. When somebody picks a
    /// sub-category in the Add form it holds one of ours — Fiction, Thriller —
    /// but when an item comes from a catalogue it holds whatever that
    /// catalogue called it, and OpenLibrary's subjects are closer to library
    /// index terms than genres: "mujeres en china", "fiction in spanish",
    /// "accessible book".
    ///
    /// A filter row is a set of choices, so it can only offer values that mean
    /// something to choose between. It's now the curated list for that
    /// category, narrowed to the ones actually present, in the curated order —
    /// so it reads the same way every time rather than reshuffling
    /// alphabetically as new things arrive. Catalogue strings still sit on the
    /// item and still show on its card; they just aren't offered as filters.
    private var availableSubcategories: [String] {
        guard selectedCategories.count == 1, let filter = selectedCategories.first else { return [] }
        var inUse = Set<String>()
        for rec in recommendations where RexCategory(rawType: rec.items?.type) == filter {
            for genre in splitGenres(rec.items?.genre) { inUse.insert(genre.lowercased()) }
        }
        let shapes = rexOrderedSubcategories(filter).filter { inUse.contains($0.lowercased()) }

        return shapes
    }

    /// Shapes that have a cuisine worth dividing them by.
    private static let foodShapes = ["Restaurant", "Pub", "Bar", "Caf\u{00E9}", "Bakery"]

    /// Oct 7 — "need to be able to filter by sub-sub-category on both the map
    /// and the feed." A cuisine lives in the same genre string as the shape, so
    /// the matching already handles it; it only needed offering.
    ///
    /// Oct 8 — "these filters should appear below restaurants, in the same
    /// level", which was read as "in the same row" and implemented by appending
    /// the cuisines to the shapes. That row is already ten chips wide and
    /// scrolls horizontally, so the cuisines landed off the right-hand edge,
    /// past Bakery and Activity — present, and invisible unless you went
    /// looking.
    ///
    /// Oct 12 — "in the feed, can we add a third layer of filters under the
    /// restaurant with the cuisine type?" Their own row, which is what a level
    /// below actually looks like: a cuisine divides a shape rather than
    /// standing beside one. Offered only once a shape that serves food is the
    /// filter, and still offered while a cuisine itself is — otherwise the row
    /// would vanish under the chip you just tapped.
    private var availableCuisines: [String] {
        guard selectedCategories.count == 1, selectedCategories.first == .place else { return [] }
        guard let active = subFilter, Self.foodShapes.contains(active) else { return [] }
        var inUse = Set<String>()
        for rec in recommendations where RexCategory(rawType: rec.items?.type) == .place {
            for genre in splitGenres(rec.items?.genre) { inUse.insert(genre.lowercased()) }
        }
        // Oct 14 — dishes alongside the cuisines, in the same row. Both are
        // answers to "what do you fancy", and splitting them into two rows
        // would make you read twice to find one chip.
        return (rexCuisines + rexDishes).filter { inUse.contains($0.lowercased()) }
    }

    /// Bursts the reader has chosen to see in full.
    @State private var expandedBursts: Set<String> = []
    /// How many people have Rex'd each item, and what's already on your list.
    @State private var rexCounts: [String: Int] = [:]
    /// Dec 27 - the faces behind those counts, keyed the same way.
    @State private var rexerFaces: [String: [RexProfileDetail]] = [:]
    /// Oct 7 — who wants to try each item, for the faces on a want card.
    @State private var wanters: [String: [RexProfileDetail]] = [:]
    /// Oct 12 — collections matching the search box, and who owns them.
    @State private var matchingCollections: [RexList] = []
    @State private var collectionOwnerNames: [String: String] = [:]
    @State private var myWantItemIds: Set<String> = []
    /// Oct 12 — friends waiting on a ticket release, and which of those you
    /// are waiting on yourself.
    @State private var ticketReminderRows: [TicketReminderRow] = []
    @State private var myTicketReminderItemIds: Set<String> = []
    /// Oct 13 — blasts you have already answered, and ones you have dismissed
    /// by hand. Either takes a blast off the top; it stays in the feed in
    /// ordinary date order, because answering a question is not a reason to
    /// hide it.
    @State private var answeredBlastIds: Set<String> = []
    @State private var dismissedBlastIds: Set<String> = BlastPinStore.dismissed()

    /// A mass import — someone's whole Goodreads or IMDb history in one go —
    /// otherwise buries everyone else. More than five in a row from the same
    /// person in the same minute collapses to five plus a "show the rest".
    ///
    /// #152 — this used to run unconditionally, even over an active search
    /// or filter. A search for a specific title that happened to land
    /// inside someone's >5-item import burst (e.g. their note field is the
    /// same "Imported from Goodreads" boilerplate on every book, which the
    /// search also matches on) got folded into "+N more" instead of shown
    /// directly — indistinguishable from not matching at all unless you
    /// happened to tap through. A search/filter already narrows results
    /// down to what you're looking for on purpose; collapsing them again
    /// on top of that just hides the thing you searched for.
    private var visible: [FeedRow] {
        let rows = sorted
        guard selectedCategories.isEmpty, subFilter == nil, cuisineFilter == nil, !blastsOnly,
              query.trimmingCharacters(in: .whitespaces).isEmpty
        else { return rows.map { FeedRow.rex($0) } }
        // Nov 28 — stack first, then look for bursts among what is left. A
        // group is one card from here on, so the burst rule counts cards
        // rather than Rex and stops collapsing something already collapsed.
        let groups = stacking(rows)
        var out: [FeedRow] = []
        var index = 0
        while index < groups.count {
            let key = burstKey(groups[index][0])
            var run = index
            while run < groups.count, burstKey(groups[run][0]) == key { run += 1 }
            let burst = Array(groups[index..<run])
            if burst.count > 5, !expandedBursts.contains(key) {
                out.append(contentsOf: burst.prefix(5).map(FeedRow.make))
                let who = burst[0][0].profiles?.display_name ?? burst[0][0].profiles?.username
                out.append(.more(key: key, count: burst.count - 5, by: who ?? "They"))
            } else {
                out.append(contentsOf: burst.map(FeedRow.make))
            }
            index = run
        }
        return withTicketReminders(out)
    }

    /// Oct 12 — ticket reminders, at the top of an unfiltered feed.
    ///
    /// At the top because they are the only thing here with a deadline: a Rex
    /// from Tuesday is just as good read on Friday, and a ticket release you
    /// scrolled past is gone. Soonest first for the same reason.
    ///
    /// One per event, not one per friend — three people waiting on the same
    /// release is one fact, and three identical cards is the Explore shelf
    /// mistake again. Yours are left out: you already know, and a card telling
    /// you about your own alarm is clutter where it matters most.
    private func withTicketReminders(_ rows: [FeedRow]) -> [FeedRow] {
        guard !ticketReminderRows.isEmpty else { return rows }
        var seenItems = Set<String>()
        let cards: [FeedRow] = ticketReminderRows.compactMap { reminder in
            guard let itemId = reminder.items?.id,
                  reminder.profiles?.id != RexAPI.shared.currentUserId,
                  seenItems.insert(itemId).inserted
            else { return nil }
            return .ticketReminder(reminder)
        }
        return cards + rows
    }

    /// Same person, same minute — close enough to call one import.
    private func burstKey(_ rec: FeedRecommendation) -> String {
        "\(rec.user_id)|\(rec.created_at.prefix(16))"
    }

    /// Nov 28 — "when several friends Rex the same THING at the same time:
    /// one card in the feed, not one per friend."
    ///
    /// Two rules, in this order.
    ///
    /// **Same thing, same day.** Three people Rex'ing El Pastor on Tuesday is
    /// one fact about El Pastor, not three cards. A want and a Rex stay apart
    /// — "I went" and "I'd like to go" are different statements about the
    /// same place, which is also why collapsingDuplicates keys on isWant.
    ///
    /// **One person, one category, one day, more than three.** "If someone
    /// adds more than 3 Rex's in a row of the same thing (e.g. books), put
    /// them in stacked mode." Past three because two or three books in an
    /// evening still read as somebody reading; eight is an import.
    ///
    /// Different days stay separate, as asked: the day is part of both keys.
    ///
    /// Blasts never stack. Each is a question, and two people asking about
    /// tapas on the same day are not one question with two answers.
    ///
    /// This does not replace the "+N more" burst row below it, which catches
    /// a different thing — forty rows written in the same *minute*, across
    /// every category, which is an import rather than an evening. Stacking
    /// runs first and usually leaves that rule nothing to do.
    private func stacking(_ rows: [FeedRecommendation]) -> [[FeedRecommendation]] {
        let calendar = Calendar.current
        func day(_ rec: FeedRecommendation) -> String {
            guard let date = rec.createdDate else { return rec.id }
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            return "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
        }

        var groups: [[FeedRecommendation]] = []
        var consumed = Set<String>()

        var byItemDay: [String: [FeedRecommendation]] = [:]
        for rec in rows where !rec.isBlast {
            byItemDay["\(rec.item_id)|\(day(rec))|\(rec.isWant)", default: []].append(rec)
        }
        for bucket in byItemDay.values where bucket.count > 1 {
            bucket.forEach { consumed.insert($0.id) }
            groups.append(bucket)
        }

        var byPersonCategoryDay: [String: [FeedRecommendation]] = [:]
        for rec in rows where !rec.isBlast && !consumed.contains(rec.id) {
            let key = "\(rec.user_id)|\(rec.items?.type ?? "")|\(day(rec))"
            byPersonCategoryDay[key, default: []].append(rec)
        }
        for bucket in byPersonCategoryDay.values where bucket.count > 3 {
            bucket.forEach { consumed.insert($0.id) }
            groups.append(bucket)
        }

        for rec in rows where !consumed.contains(rec.id) {
            groups.append([rec])
        }

        // "The top review is the most recent", and a stack sits in the feed
        // where its newest member would have. Dictionary iteration has no
        // order of its own, so both sorts are doing real work.
        return groups
            .map { $0.sorted { $0.created_at > $1.created_at } }
            .sorted { ($0.first?.created_at ?? "") > ($1.first?.created_at ?? "") }
    }

    /// Collections whose name matches the search, shown above the results.
    @ViewBuilder
    private var matchingCollectionsRow: some View {
        if !matchingCollections.isEmpty {
            VStack(alignment: .leading, spacing: RexSpacing.xs) {
                Text("COLLECTIONS")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(RexColor.badgeForeground)

                ForEach(matchingCollections) { list in
                    NavigationLink(value: CollectionRoute(
                        listId: list.id,
                        name: list.name,
                        isMine: list.user_id == RexAPI.shared.currentUserId
                    )) {
                        HStack(spacing: RexSpacing.sm) {
                            Text(list.emoji ?? "\u{1F4D2}").font(.system(size: 18))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(list.name)
                                    .font(RexFont.text(14.5, weight: .medium))
                                    .foregroundStyle(RexColor.foreground)
                                    .lineLimit(1)
                                if let owner = collectionOwnerNames[list.user_id ?? ""] {
                                    Text(owner)
                                        .font(RexFont.text(11.5))
                                        .foregroundStyle(RexColor.mutedForeground)
                                }
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(RexColor.placeholder)
                        }
                        .padding(RexSpacing.md)
                        .background(RexColor.card)
                        .clipShape(RoundedRectangle(cornerRadius: RexRadius.card, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: RexRadius.card, style: .continuous)
                                .stroke(RexColor.border, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, RexSpacing.page)
            .padding(.bottom, RexSpacing.sm)
        }
    }

    private var matching: [FeedRecommendation] {
        (filteredRecommendations ?? recommendations).filter { rec in
            if blastsOnly { return rec.isBlast }
            if rec.isBlast { return selectedCategories.isEmpty } // never in a category filter
            if !selectedCategories.isEmpty, !selectedCategories.contains(RexCategory(rawType: rec.items?.type)) { return false }
            // Case-insensitively: a catalogue can hand back "fiction" where the
            // chip says "Fiction", and the two are the same choice.
            if let subFilter,
               !splitGenres(rec.items?.genre).contains(where: { $0.caseInsensitiveCompare(subFilter) == .orderedSame }) {
                return false
            }
            if let cuisineFilter,
               !splitGenres(rec.items?.genre).contains(where: { $0.caseInsensitiveCompare(cuisineFilter) == .orderedSame }) {
                return false
            }
            if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                let q = query.lowercased()
                let haystack = [
                    rec.items?.title, rec.items?.subtitle, rec.note,
                    rec.profiles?.username, rec.profiles?.display_name,
                ].compactMap { $0 }.joined(separator: " ").lowercased()
                if !haystack.contains(q) { return false }
            }
            return true
        }
    }

    /// Nov 9 — "please can we remove the rule that if two people rex the
    /// same thing, it removes the original rex from the feed."
    ///
    /// #165 folded every Rex of an item down to a single card. Two different
    /// things were wrapped up in that, and only one of them was ever a
    /// duplicate. The same person's item showing twice — once standalone and
    /// again as a trip stop — is one fact posted twice, and still collapses
    /// below. Two *people* Rex'ing the same book is two facts, and is the
    /// premise of the whole app: what Phoebe wrote about it and what Gemma
    /// wrote about it are the content, not noise to be folded away. The
    /// "Also Rex'd by" footer counts heads; it never carried what anybody
    /// said, so it was never the substitute #165 assumed it was.
    ///
    /// The cost of being wrong here is asymmetric and that is the argument:
    /// a repeated card is a scroll, a swallowed one is a Rex your friend
    /// wrote that you never see.
    ///
    /// So the collapse key is (item, person) now rather than (item).
    /// Blasts are left alone — a question isn't a duplicate of anything.
    ///
    /// Wants used to be left alone too, on the reasoning that "wants to
    /// try" and "actually Rex'd it" are different facts. Sept 1 — "if
    /// someone makes a card as a want to try, it shouldn't appear the feed
    /// twice (mine or theirs)": in practice a want sitting right next to a
    /// real Rex of the same item (anyone's, not just the same person's)
    /// just reads as the same thing posted twice, not two facts worth
    /// separate cards. A real Rex is strictly more informative than "wants
    /// to try" it, so once one exists for an item, every want for that
    /// same item folds away — same "nothing's lost, just not repeated"
    /// reasoning as above, since isOnMyList/rexCounts already carry the
    /// want signal for your own card.
    private func collapseDuplicateItems(_ rows: [FeedRecommendation]) -> [FeedRecommendation] {
        let myId = RexAPI.shared.currentUserId
        func collapseKey(_ rec: FeedRecommendation) -> String {
            "\(rec.item_id)|\(rec.user_id)"
        }
        var primaryIdByItemPerson: [String: String] = [:]
        for rec in rows where !rec.isWant && !rec.isBlast {
            guard let existingId = primaryIdByItemPerson[collapseKey(rec)],
                  let existing = rows.first(where: { $0.id == existingId })
            else {
                primaryIdByItemPerson[collapseKey(rec)] = rec.id
                continue
            }
            // Within one person there is no "mine vs theirs" to prefer, so
            // the most recent telling wins and that is the whole rule.
            if rec.created_at > existing.created_at {
                primaryIdByItemPerson[collapseKey(rec)] = rec.id
            }
        }
        // Deliberately still item-level, and no longer derivable from the
        // keys above now that those carry a user id: a want folds away when
        // *anybody* has really Rex'd the item, which Sept 1 asked for and
        // this change does not touch.
        let itemsWithARealRex = Set(
            rows.filter { !$0.isWant && !$0.isBlast }.map(\.item_id)
        )

        // Oct 18 — "these are the same thing, the cards should be combined."
        //
        // Searching "Elsinor" returned Elsinore twice: Kathryn wanting to try
        // it and Phoebe wanting to try it, back to back, identical but for
        // the name at the bottom. Wants only folded away when a *real* Rex of
        // the item existed, so two wants and no Rex left both standing — the
        // one case the rule above never covered.
        //
        // Same preference as a Rex: mine if I have one, else the most recent.
        // Nothing is lost by collapsing, because the card already carries how
        // many people want it (see the wanted-by badge).
        var primaryWantByItem: [String: String] = [:]
        for rec in rows where rec.isWant && !itemsWithARealRex.contains(rec.item_id) {
            guard let existingId = primaryWantByItem[rec.item_id],
                  let existing = rows.first(where: { $0.id == existingId })
            else {
                primaryWantByItem[rec.item_id] = rec.id
                continue
            }
            let recIsMine = rec.user_id == myId
            let existingIsMine = existing.user_id == myId
            if recIsMine && !existingIsMine {
                primaryWantByItem[rec.item_id] = rec.id
            } else if recIsMine == existingIsMine, rec.created_at > existing.created_at {
                primaryWantByItem[rec.item_id] = rec.id
            }
        }

        return rows.filter { rec in
            if rec.isBlast { return true }
            if rec.isWant {
                guard !itemsWithARealRex.contains(rec.item_id) else { return false }
                return primaryWantByItem[rec.item_id] == rec.id
            }
            return primaryIdByItemPerson[collapseKey(rec)] == rec.id
        }
    }

    /// The window a pinned blast and `isRecent` both work in. Named for the
    /// tagged-me boost it was introduced for on #171; that boost was removed
    /// on 18 October (see the ordering above) but the window it defined is
    /// still what "recent" means here.
    private var taggedBoostThreshold: Date {
        Calendar.current.date(byAdding: .day, value: -3, to: Date()) ?? .distantPast
    }


    /// Newest-first is already how loadFeed merges everything, so only
    /// "Most liked" needs an actual re-sort here.
    private var sorted: [FeedRecommendation] {
        let base: [FeedRecommendation]
        switch sortMode {
        case .mostLiked:
            base = matching.sorted { a, b in
                let la = likeCounts[a.id] ?? 0, lb = likeCounts[b.id] ?? 0
                if la != lb { return la > lb }
                return a.created_at > b.created_at // tie-break: newest first
            }
        case .hot:
            // Keyed on item_id, not id: the count belongs to the thing, so
            // two friends' Rexes of the same restaurant carry the same number
            // and sit together rather than one of them floating off.
            //
            // rexCounts is already loaded for the dino on every card — fetched
            // for the whole page in loadFeed and topped up as more arrives —
            // so this costs no request of its own. A count that has not landed
            // yet reads as 0 and sorts low until it does, same as Most liked.
            base = matching.sorted { a, b in
                let ra = rexCounts[a.item_id] ?? 0, rb = rexCounts[b.item_id] ?? 0
                if ra != rb { return ra > rb }
                return a.created_at > b.created_at
            }
        case .recent:
            base = matching
        }
        // Same reasoning as visible()'s own guard: once a filter/search has
        // deliberately narrowed things down, collapsing duplicates again on
        // top of that risks reading as "my search lost the result" even
        // though the match is technically still folded into the footer.
        let noActiveFilter = selectedCategories.isEmpty && subFilter == nil && cuisineFilter == nil && !blastsOnly
            && query.trimmingCharacters(in: .whitespaces).isEmpty
        let deduped = noActiveFilter ? collapseDuplicateItems(base) : base

        // Sept 5 — "see friends' recent blasts at the top of the feed". A
        // blast is a question someone's waiting on an answer to, so it goes
        // stale in a way a Rex doesn't: useful today, pointless by the time
        // it's scrolled past. Same bounded-boost shape as the tagged-me one
        // above rather than a permanent pin — after a few days it drops
        // back into chronological order with everything else.
        // Oct 18 — "why are these two posts pinned to the top of the feed? I
        // guess cos I'm tagged in them, but they shouldn't be. I should just
        // get a notification."
        //
        // The tagged-me boost (#171) is gone. The reasoning for it was that a
        // Rex you are tagged on is worth surfacing even if chronology would
        // bury it — but being tagged already sends a notification, and that
        // is the right place for "this is about you". Reordering someone's
        // feed on top of it says the same thing twice, and louder, in the one
        // place they expect to be chronological.
        //
        // Blasts keep theirs: a question nobody has answered yet goes stale
        // in a way a Rex does not, and the person who asked is waiting.
        var blasts: [FeedRecommendation] = []
        var rest: [FeedRecommendation] = []
        for rec in deduped {
            if rec.isBlast, isPinnedBlast(rec) {
                blasts.append(rec)
            } else {
                rest.append(rec)
            }
        }
        return blasts + rest
    }

    /// Within the same few days the tagged-me boost uses.
    private func isRecent(_ rec: FeedRecommendation) -> Bool {
        guard let created = rec.createdDate else { return false }
        return created > taggedBoostThreshold
    }

    /// Oct 13 — "once you've seen and replied to a blast, it should no longer
    /// be pinned. Users should also be able to unpin a blast. And the blast
    /// should only be pinned for 48 hours."
    ///
    /// Three ways to stop being asked, and they are three different kinds of
    /// done. You answered it, so it is no longer a question for you. You said
    /// not now, which is an answer about you rather than about the blast. Or
    /// two days passed, by which time whoever asked has either been helped or
    /// given up — a blast is a question somebody is waiting on, and nothing
    /// anybody is still waiting on is two days old.
    ///
    /// None of these hide the blast. It drops into date order with everything
    /// else, so it is still there to scroll to and still there to answer late.
    private func isPinnedBlast(_ rec: FeedRecommendation) -> Bool {
        guard let created = rec.createdDate, created > blastPinThreshold else { return false }
        if answeredBlastIds.contains(rec.id) { return false }
        if dismissedBlastIds.contains(rec.id) { return false }
        // Your own blast stays up while it is live: it is the thing you are
        // waiting on answers to.
        return true
    }

    /// 48 hours, not the tagged-me boost's three days. A blast asks for
    /// something now in a way a tag never does.
    private var blastPinThreshold: Date {
        Date().addingTimeInterval(-48 * 60 * 60)
    }

    private func dismissBlast(_ rec: FeedRecommendation) {
        dismissedBlastIds.insert(rec.id)
        BlastPinStore.dismiss(rec.id)
    }

    /// Like counts are fetched on demand, not on every feed load — most
    /// visits never touch "Most liked", so there's no reason to pay for a
    /// second network round trip they'll never see.
    private func loadLikeCountsIfNeeded() async {
        guard likeCounts.isEmpty else { return }
        let ids = recommendations.filter { !$0.isWant && !$0.isBlast }.map { $0.id }
        let state = (try? await RexAPI.shared.fetchLikeState(recommendationIds: ids)) ?? [:]
        likeCounts = state.mapValues { $0.count }
    }

    /// Explicit scroll-position tracking rather than relying on SwiftUI to
    /// infer it — tapping into a Rex and pressing back was landing you at
    /// the top of the feed instead of where you'd scrolled to.
    @State private var scrolledRowID: String?
    /// #176 — badge dot on the bell icon. Refreshed alongside the feed
    /// itself (loadFeed) rather than its own separate polling loop.
    @State private var unreadNotificationCount = 0

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                RexColor.background.ignoresSafeArea()

                ScrollView {
                    LazyVStack(spacing: RexSpacing.betweenCards, pinnedViews: [.sectionHeaders]) {
                        topBar
                            .id("top")

                        // Oct 12 — collections that match what you typed,
                        // above the Rex. A collection is a thing somebody
                        // deliberately named, so a search for that name should
                        // find it before it finds things that merely mention it.
                        matchingCollectionsRow

                        Section {
                        if isLoading {
                            ForEach(0..<3, id: \.self) { _ in
                                RoundedRectangle(cornerRadius: RexRadius.card)
                                    .fill(RexColor.muted)
                                    .frame(height: 130)
                            }
                        } else if let errorMessage {
                            errorState(errorMessage)
                        } else if recommendations.isEmpty {
                            emptyState
                        } else if isLoadingFiltered {
                            // Filtering/searching just triggered a fresh,
                            // wider server fetch (see filteredRecommendations) —
                            // without this, the old capped page's client-side
                            // filter result flashes "Nothing matches" for a
                            // moment before the real answer arrives.
                            ForEach(0..<3, id: \.self) { _ in
                                RoundedRectangle(cornerRadius: RexRadius.card)
                                    .fill(RexColor.muted)
                                    .frame(height: 130)
                            }
                        } else if visible.isEmpty {
                            noMatchesState
                        } else {
                            if selectedCategories.isEmpty && subFilter == nil && cuisineFilter == nil && query.isEmpty {
                                askForRexCard
                            }
                            ForEach(visible) { row in
                              switch row {
                              case .more(let key, let count, let by):
                                Button {
                                    expandedBursts.insert(key)
                                } label: {
                                    HStack(spacing: RexSpacing.sm) {
                                        Image(systemName: "square.stack")
                                            .font(.system(size: 13))
                                            .frame(minHeight: 44)
                                            .contentShape(Rectangle())
                                        Text("\(by) added \(count) more at once")
                                            .font(RexFont.text(14, weight: .medium))
                                        Spacer()
                                        Text("Show all")
                                            .font(RexFont.text(13, weight: .semibold))
                                    }
                                    .foregroundStyle(RexColor.mutedForeground)
                                    .padding(RexSpacing.md)
                                    .contentShape(Rectangle())
                                    .rexCard()
                                }
                                .buttonStyle(.plain)

                              case .ticketReminder(let reminder):
                                ticketReminderCard(reminder)

                              case .stack(let group):
                                stackCard(group)

                              case .rex(let rec):
                              // Swiping only offers to delete your own Rex.
                              // There's nothing sensible to remove on someone
                              // else's, so those don't swipe at all.
                              SwipeIfMine(
                                rec: rec,
                                onTap: { open(rec) },
                                onDelete: { await deleteRex(rec) }
                              ) {
                                Group {
                                    // Oct 14 — "should disappear if I reply,
                                    // if I 'x' it, or after 48 hours."
                                    //
                                    // The unpin existed, but only as a
                                    // long-press menu item, which is not an
                                    // "x" and is not findable. A pinned blast
                                    // is the one card on the feed that claims
                                    // a place it wasn't given, so it carries
                                    // the control to give it back.
                                    if rec.isBlast, isPinnedBlast(rec) {
                                        ZStack(alignment: .topTrailing) {
                                            card(for: rec)
                                            Button {
                                                withAnimation { dismissBlast(rec) }
                                            } label: {
                                                Image(systemName: "xmark")
                                                    .font(.system(size: 11, weight: .bold))
                                                    .foregroundStyle(RexColor.mutedForeground)
                                                    .frame(width: 26, height: 26)
                                                    .background(RexColor.card, in: Circle())
                                                    .overlay(Circle().stroke(RexColor.border, lineWidth: 1))
                                                    .contentShape(Circle())
                                            }
                                            .buttonStyle(.plain)
                                            .padding(10)
                                            .accessibilityLabel("Unpin this blast")
                                        }
                                    } else {
                                        card(for: rec)
                                    }
                                }
                                .modifier(EditableIfMine(rec: rec, onEdit: { activeSheet = .edit($0) }, onChanged: { Task { await loadFeed() } }))
                                // No .draggable() here: Collections isn't
                                // visible at the same time as the feed (they're
                                // different tabs), so there's never a drop
                                // target on screen to drag onto — it did
                                // nothing useful except win the gesture
                                // conflict against SwipeToRemove's plain
                                // DragGesture and silently break swiping.
                                // One menu only — a second `.contextMenu` replaces
                                // the first rather than adding to it.
                                .contextMenu {
                                    // Oct 13 — "users should also be able to
                                    // unpin a blast." Offered only while it is
                                    // actually pinned: an unpin on something
                                    // sitting in date order would do nothing
                                    // and look broken.
                                    if rec.isBlast, isPinnedBlast(rec) {
                                        Button {
                                            withAnimation { dismissBlast(rec) }
                                        } label: {
                                            Label("Unpin this blast", systemImage: "pin.slash")
                                        }
                                    }
                                    // A want has no recommendation row, so
                                    // there's nothing for saved_posts to
                                    // reference — this silently 404'd before.
                                    // Sept 17 — report/block whoever posted it.
                                    if rec.user_id != RexAPI.shared.currentUserId {
                                        Button {
                                            activeSheet = .report(.rex(rec))
                                        } label: {
                                            Label("Report", systemImage: "flag")
                                        }
                                        Button(role: .destructive) {
                                            Task { await block(rec) }
                                        } label: {
                                            Label("Block \(rec.profiles?.display_name ?? rec.profiles?.username ?? "this person")",
                                                  systemImage: "hand.raised")
                                        }
                                    }
                                    // Sept 18 — "can we also make sure you
                                    // can add 'want to try's to collections".
                                    // A want has no recommendation row, so it
                                    // goes through wants.list_id rather than
                                    // saved_posts — same menu item, different
                                    // sheet. Only your own: you can't file
                                    // someone else's want in your collection.
                                    if rec.isWant, rec.user_id == RexAPI.shared.currentUserId {
                                        Button {
                                            activeSheet = .wantCollection(rec)
                                        } label: {
                                            Label("Add to collection", systemImage: "folder.badge.plus")
                                        }
                                    }
                                    if !rec.isWant {
                                        Button {
                                            activeSheet = .collection(rec)
                                        } label: {
                                            Label("Add to collection", systemImage: "folder.badge.plus")
                                        }
                                    }
                                    // Places only (#104) — a trip is a
                                    // sequence of places, so "add this to a
                                    // trip" only makes sense for the same
                                    // category TripStopsBuilderView deals in.
                                    if !rec.isWant, RexCategory(rawType: rec.items?.type) == .place {
                                        Button {
                                            activeSheet = .trip(rec)
                                        } label: {
                                            Label("Add to trip", systemImage: "bag.badge.plus")
                                        }
                                    }
                                    if rec.user_id == RexAPI.shared.currentUserId {
                                        Button { activeSheet = .edit(rec) } label: {
                                            Label("Edit", systemImage: "pencil")
                                        }
                                    }
                                }
                              }
                              }
                            }
                        }
                        } header: {
                            filterChipsBar
                        }

                        // Sept 5 — infinite scroll. Reaching this marker is
                        // what asks for the next page; it only exists while
                        // there's more to fetch and no filter/search is
                        // active (those already pull a much wider set in
                        // one go, so there's nothing to page through).
                        if hasMoreFeed, filteredRecommendations == nil, !visible.isEmpty {
                            HStack {
                                Spacer()
                                ProgressView().controlSize(.small)
                                Spacer()
                            }
                            .padding(.vertical, RexSpacing.lg)
                            .onAppear { Task { await loadMore() } }
                        }
                    }
                    .padding(.horizontal, RexSpacing.page)
                    .padding(.bottom, RexSpacing.xxl)
                    // Nov 22 — the page margin is not negotiable any more.
                    //
                    // Twice today the feed has lost its margins, both times
                    // because one card asked for more width than the screen
                    // had. A VStack is as wide as its widest child, and a
                    // vertical ScrollView centres content it cannot fit, so a
                    // single greedy row moved the whole column left and took
                    // everyone's margins with it — including the cards that
                    // were behaving. Gemma saw the second shape of it:
                    // "width of posts on feed isn't uniform."
                    //
                    // Pinning the column to the container's width makes that
                    // structurally impossible. A child that insists on more
                    // now overflows and is clipped by the scroll view, which
                    // is a local, visible fault in one card rather than a
                    // silent one across the whole screen. The margin stays.
                    .containerRelativeFrame(.horizontal)
                }
                .scrollPosition(id: $scrolledRowID)
                .refreshable { await loadFeed() }
            }
            .navigationBarTitleDisplayMode(.inline)
            .rexDismissableKeyboard()
            .navigationDestination(for: String.self) { itemId in
                ItemDetailView(itemId: itemId)
            }
            .navigationDestination(for: RankedLibraryRoute.self) { route in
                RankedLibraryView(route: route)
            }
            .navigationDestination(for: TripRoute.self) { route in
                TripDetailView(route: route)
            }
            .navigationDestination(for: ListRoute.self) { route in
                ListDetailView(route: route)
            }
            // Nov 19 — "when I click onto a friend's profile and her
            // collections are at the top, I still can't click into those
            // collections", and "the Look inside button doesn't work".
            //
            // CollectionRoute was registered in exactly one place: the
            // Collections tab's own NavigationStack in MainTabView. A
            // NavigationLink only resolves against a destination registered
            // in the stack it is pushed into, so every link to a collection
            // outside that one tab pointed at nothing and silently did
            // nothing — no error, no animation, no clue.
            //
            // That is two separate broken journeys. UserProfileView's
            // collection shelf, reached by tapping a person from the feed,
            // and this screen's own links to a collection. Both worked when
            // the same screen was reached from the Collections tab, which is
            // what made it look intermittent.
            .navigationDestination(for: CollectionRoute.self) { route in
                CollectionDetailView(route: route)
            }
            .navigationDestination(for: BlastRoute.self) { route in
                BlastDetailView(route: route)
            }
            .navigationDestination(for: UserProfileRoute.self) { r in
                UserProfileView(route: r)
            }
            .navigationDestination(for: NotificationsRoute.self) { _ in
                NotificationsView()
            }
            .navigationDestination(for: NotificationPreferencesRoute.self) { _ in
                NotificationPreferencesView()
            }
            .navigationDestination(for: AuthorRoute.self) { r in
                AuthorBooksView(route: r)
            }
            .navigationDestination(for: PersonRoute.self) { r in
                PersonCreditsView(route: r)
            }
            .navigationDestination(for: FriendsRoute.self) { _ in
                FriendsView()
            }
            .navigationDestination(for: ContactsRoute.self) { _ in
                ContactsFriendFinderView()
            }
            .navigationDestination(for: FeedbackRoute.self) { _ in
                FeedbackView()
            }
            .navigationDestination(for: AskRoute.self) { _ in
                AskForRexView()
            }
            // Aug 30 — the Profile blank-warning-triangle bug: this one
            // used to sit after the .sheet modifiers below, OUTSIDE this
            // NavigationStack's own content closure — every other
            // navigationDestination here is inside it. A
            // navigationDestination declared after a .sheet in the same
            // modifier chain silently fails to register (a known SwiftUI
            // gotcha), so pushing ProfileRoute had no matching destination
            // to find; SwiftUI's fallback for that is exactly the bare
            // yellow warning-triangle glyph this bug reports. Moving it up
            // here, alongside its siblings, is the fix.
            .navigationDestination(for: ProfileRoute.self) { _ in
                ProfileView(onSignedOut: onSignedOut, path: $path)
            }
            .toolbar { feedToolbarContent }
            // Sept 29 — "when you scroll, you can see the previous text
            // behind here. Makes it a little cluttered".
            //
            // iOS 26 draws the navigation bar as clear glass by default and
            // lets content run under it, so cards scrolling past showed
            // through around the wordmark. Pin an opaque bar instead: the
            // filter chips below it are already opaque for the same reason,
            // and the two now read as one solid header.
            .toolbarBackground(RexColor.background, for: .navigationBar)
            .toolbarBackgroundVisibility(.visible, for: .navigationBar)
        }
        .tint(RexColor.primary)
        .onChange(of: popToRootSignal) { _, _ in
            path = NavigationPath()
            withAnimation { scrolledRowID = "top" }
        }
        .onChange(of: selectedCategories) { _, _ in scheduleFilteredFetch() }
        .onChange(of: query) { _, _ in scheduleFilteredFetch(debounced: true) }
        .onChange(of: addRexRefreshSignal) { _, _ in Task { await loadFeed() } }
        // Popping back to the feed root (e.g. from Notifications, after
        // marking things read) is the moment the badge count is stalest —
        // cheap enough to just refetch rather than plumb a callback through.
        .onChange(of: path) { _, newValue in
            if newValue.isEmpty {
                // Was Profile's own sheet onDismiss — now that it's pushed
                // onto this same path instead, popping back to root is the
                // equivalent moment (also covers returning from Notifications,
                // Drafts, etc., which is a fine superset of the old behavior).
                // Nov 22 — the badge count only. The loadFeed() that used
                // to sit here is why "I clicked on something, went back and
                // my whole feed changed" and why adding a friend reloads the
                // page: every return to the root refetched and re-sorted,
                // so the card you had just been reading moved or vanished
                // and your place in the list went with it.
                //
                // Nothing goes stale by dropping it. Editing, hiding,
                // unposting and deleting all reload through their own
                // onChanged callbacks; adding a Rex comes back on
                // addRexRefreshSignal; and pull-to-refresh is there for
                // everything else. What this did on top of all that was
                // reload the feed because you looked at a notification.
                Task {
                    unreadNotificationCount = await RexAPI.shared.fetchUnreadNotificationCount()
                }
            }
        }
        .task {
            await loadFeed()
            myProfile = try? await RexAPI.shared.fetchMyProfile()
        }
        // A tap can land before any of this exists — a cold launch from a
        // notification routes before the first view appears — so handle
        // whatever is already pending as well as anything that arrives later.
        .task(id: pushRouter.pending) { await handlePushDestination() }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .report(let subject):
                // Sept 17 — report the content, and optionally block whoever
                // posted it, from the menu the card already has.
                ReportSheet(subject: subject, onBlocked: { Task { await loadFeed() } })
            case .comments(let rec):
                CommentsSheet(rec: rec)
            case .collection(let rec):
                AddToCollectionView(rec: rec, onDone: {})
            case .wantCollection(let rec):
                AddWantToListView(
                    wantId: String(rec.id.dropFirst("want-".count)),
                    title: rec.items?.title,
                    itemType: rec.items?.type,
                    onChange: { _ in }
                )
            case .trip(let rec):
                AddToTripView(itemId: rec.item_id, itemTitle: rec.items?.title ?? "This place", onDone: {})
            case .markBeen(let rec):
                EditRexView(
                    rec: rec,
                    startAsRated: true,
                    onSaved: { activeSheet = nil; Task { await loadFeed() } },
                    onDeleted: { activeSheet = nil; Task { await loadFeed() } }
                )
            case .edit(let rec):
            // Sept 5 — "the edit button on the feed takes you to the old
            // edit page". A trip is edited in the Add-a-trip form now, not
            // EditRexView (which can only touch a single Rex's own fields
            // and knows nothing about an itinerary). Branching here rather
            // than at each pencil/context-menu call site so every route
            // into editing gets it.
            if RexCategory(rawType: rec.items?.type) == .trip {
                TripEditorLoader(trip: rec) {
                    activeSheet = nil
                    Task { await loadFeed() }
                }
            } else if RexCategory(rawType: rec.items?.type) == .list {
                // Sept 14 — same form the list's own page opens.
                ListEditorLoader(list: rec) {
                    activeSheet = nil
                    Task { await loadFeed() }
                }
            } else {
                EditRexView(
                    rec: rec,
                    onSaved: { Task { await refreshOneRex(id: rec.id) } },
                    onDeleted: { Task { await loadFeed() } }
                )
            }
            }
        }
    }

    /// Non-interactive — Explore has its own tab now (see MainTabView), so
    /// the logo doesn't need to do anything. The supplied wordmark artwork,
    /// used without distortion per the brand guidelines. Wrapped in a
    /// disabled plain Button rather than a bare Image: iOS 26's toolbar
    /// otherwise auto-wraps a bare leading-item Image in its own circular
    /// "Liquid Glass" badge, which is exactly the "Rex in a circle" Kathryn
    /// asked to remove — the plain button style plus hiding the shared
    /// background opts out of that chrome. Pulled into its own property
    /// (rather than inline in .toolbar) because the compiler choked trying
    /// to type-check it as part of this view's already-large body.
    private var wordmarkToolbarItem: some View {
        Button {} label: {
            HStack(spacing: 6) {
                // Explicit width, not just height — once the text next to
                // it went .fixedSize(), the toolbar's tight width proposal
                // started giving this image whatever was left over, which
                // was nothing (it disappeared entirely). Both siblings now
                // demand their own space instead of one starving the other.
                Image("RexDinoLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 34, height: 36)
                // Real Text rather than the wordmark image — the image's
                // .frame(height:) was getting clamped to the toolbar's own
                // fixed ~44pt height no matter what value we gave it; text
                // isn't bound by that the same way, so this actually reads
                // bigger.
                // Oct 13 — "Rex logo shouldn't be in the new font, it should
                // be as per previous designs." The rebrand changed RexFont
                // rather than each screen, which is what let the whole app
                // pick up the new type at once — and swept the wordmark along
                // with it. A logo is not body copy with a different size: it
                // is a fixed drawing of a name, and it does not change because
                // the typography around it did.
                Text("Rex")
                    .font(.system(size: 24, weight: .bold, design: .serif))
                    .foregroundStyle(RexColor.primary)
                    .fixedSize()
            }
        }
        .buttonStyle(.plain)
        .disabled(true)
        .accessibilityLabel("Rex")
    }

    /// Pulled out of body for the same reason as wordmarkToolbarItem above —
    /// the compiler choked type-checking this inline. .sharedBackgroundVisibility
    /// on the leading item is what actually suppresses iOS 26's automatic
    /// circular "Liquid Glass" badge around it; the plain button style alone
    /// wasn't enough once the leading item held two images instead of one.
    @ToolbarContentBuilder
    private var feedToolbarContent: some ToolbarContent {
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: .topBarLeading) {
                wordmarkToolbarItem
            }
            .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .topBarLeading) {
                wordmarkToolbarItem
            }
        }

        ToolbarItem(placement: .topBarTrailing) {
            HStack(spacing: RexSpacing.lg) {
                // + is back on the bottom tab bar's raised centre
                // button, per Kathryn's ask — see MainTabView.
                // Friends moved up here in its place.
                Button {
                    path.append(FriendsRoute())
                } label: {
                    Image(systemName: "person.2")
                        .font(.system(size: 18))
                        .foregroundStyle(RexColor.mutedForeground)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Friends")

                // Nov 22 — feedback moved to Profile, beside drafts,
                // notification settings and settings. The feed is the screen
                // people read rather than manage, and one fewer icon here
                // gives the three that remain more room to be hit.

                NavigationLink(value: NotificationsRoute()) {
                    Image(systemName: "bell")
                        .font(.system(size: 18))
                        .foregroundStyle(RexColor.mutedForeground)
                        .overlay(alignment: .topTrailing) {
                            if unreadNotificationCount > 0 {
                                Circle()
                                    .fill(Color.red)
                                    .frame(width: 8, height: 8)
                                    .offset(x: 3, y: -2)
                            }
                        }
                        // Nov 22 — the one the sweep could not do on its own:
                        // the badge overlay is a trailing closure, so the
                        // modifiers go after it by hand. Same 44pt target as
                        // everything else.
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(unreadNotificationCount > 0 ? "Notifications, unread" : "Notifications")

                // Your own picture, not a generic glyph. Pushed onto
                // this same stack now — "I would prefer the profile
                // to always be a new screen. not a pop up." Used to
                // be a sheet specifically because ProfileView owned
                // its own separate NavigationStack (nesting one
                // NavigationStack inside another is unsupported in
                // SwiftUI, a real blank-screen-and-dead-back-button
                // bug this session already hit once) — ProfileView
                // no longer does that (see its `path` doc comment),
                // so pushing it here is safe now.
                Button {
                    path.append(ProfileRoute())
                } label: {
                    UserAvatarView(
                        url: myProfile?.avatar_url,
                        name: myProfile?.display_name ?? myProfile?.username ?? "?",
                        size: 28
                    )
                }
                .accessibilityLabel("Your profile")
            }
        }
    }

    private var topBar: some View {
        VStack(alignment: .leading, spacing: RexSpacing.md) {
            // No "Your feed" heading — the feed is the home screen, so naming
            // it just eats vertical space above the content.
            HStack(spacing: RexSpacing.sm) {
                searchField
                Menu {
                    Button {
                        sortMode = .recent
                    } label: {
                        Label("Most recent", systemImage: sortMode == .recent ? "checkmark" : "")
                    }
                    Button {
                        sortMode = .mostLiked
                        Task { await loadLikeCountsIfNeeded() }
                    } label: {
                        Label("Most liked", systemImage: sortMode == .mostLiked ? "checkmark" : "")
                    }
                    // No counterpart to loadLikeCountsIfNeeded: rex counts
                    // ride along with the feed itself for the dino on every
                    // card, so they are already here.
                    //
                    // Nov 9 — "Hot means 3+ friends." Named to match the badge
                    // a card already wears (RecommendationCardView: flame and
                    // "Hot — 4 friends Rex'd this" at three or more), so the
                    // word means one thing on this screen. Sorting by the same
                    // count puts every card carrying that badge at the top.
                    Button {
                        sortMode = .hot
                    } label: {
                        Label("Hot", systemImage: sortMode == .hot ? "checkmark" : "")
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(RexColor.foreground)
                        .frame(width: 46, height: 46)
                        .background(RexColor.card)
                        .clipShape(RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous)
                                .stroke(RexColor.border, lineWidth: 1)
                        )
                }
            }

            // Tapping the empty search bar offers a shortcut past "type the
            // exact thing you want" — pick a category, get handed a random
            // Rex from it instead.
            if searchFocused && query.isEmpty {
                inspirationPanel
            }
        }
        .padding(.top, RexSpacing.sm)
    }

    /// Split out of what used to be one `header` view — "the filter bar
    /// [should] pop back up when you scroll up so that you can filter
    /// without having to go right back to the top of your feed". Pinned
    /// as a Section header (see body) instead: rather than a hide-on-
    /// scroll-down/reveal-on-scroll-up animation, which needs its own
    /// scroll-offset tracking to get right, this just stays put once
    /// you've scrolled to it, the same way a table's section headers do —
    /// solves the same "don't lose access to the filters" complaint with
    /// a much simpler, sturdier mechanism.
    /// Oct 12 — "have a card on the feed that has a special button — 'Gemma has
    /// set a reminder for tickets'."
    ///
    /// The button is the point. Everything else in the feed is something to
    /// read; this is something to do, and the window to do it in closes. So it
    /// says who, what, when, and offers the one action that matters — and once
    /// you have taken it, it stops offering and starts confirming, because a
    /// button you can press twice on something this time-sensitive is a way to
    /// end up unsure whether you pressed it at all.
    @ViewBuilder
    private func ticketReminderCard(_ reminder: TicketReminderRow) -> some View {
        let who = reminder.profiles?.display_name ?? reminder.profiles?.username ?? "A friend"
        let onSale = reminder.items?.tickets_on_sale_at.flatMap { ISO8601DateFormatter.rexDate(from: $0) }
        let mine = myTicketReminderItemIds.contains(reminder.items?.id ?? "")

        VStack(alignment: .leading, spacing: RexSpacing.sm) {
            HStack(spacing: RexSpacing.sm) {
                UserAvatarView(
                    url: reminder.profiles?.avatar_url,
                    name: who,
                    size: 28
                )
                Text("\(who) has set a reminder for tickets")
                    .font(RexFont.text(13))
                    .foregroundStyle(RexColor.mutedForeground)
                Spacer(minLength: 0)
            }

            NavigationLink(value: reminder.items?.id ?? "") {
                Text(reminder.items?.title ?? "")
                    .font(RexFont.display(17, weight: .semibold))
                    .foregroundStyle(RexColor.foreground)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
            }
            .buttonStyle(.plain)

            if let onSale {
                Text("On sale \(onSale.formatted(date: .abbreviated, time: .shortened))")
                    .font(RexFont.text(13))
                    .foregroundStyle(RexColor.foreground)
            }

            Button {
                guard let itemId = reminder.items?.id, let onSale else { return }
                Task {
                    do {
                        if mine {
                            try await RexAPI.shared.cancelTicketReminder(itemId: itemId)
                            myTicketReminderItemIds.remove(itemId)
                        } else {
                            try await RexAPI.shared.setTicketReminders(
                                itemId: itemId,
                                onSaleAt: onSale,
                                leads: RexAPI.defaultTicketLeads
                            )
                            myTicketReminderItemIds.insert(itemId)
                        }
                    } catch {
                        // A reminder that didn't save shouldn't look saved.
                        myTicketReminderItemIds = await RexAPI.shared.myTicketReminderItemIds()
                    }
                }
            } label: {
                HStack(spacing: RexSpacing.sm) {
                    Image(systemName: mine ? "bell.fill" : "bell")
                    Text(mine ? "You'll be told too" : "Remind me too")
                        .font(RexFont.text(14, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(mine ? RexColor.badgeBackground : RexColor.primary)
                .foregroundStyle(mine ? RexColor.primary : RexColor.primaryForeground)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(RexSpacing.md)
        .rexCard()
    }

    private var filterChipsBar: some View {
        VStack(alignment: .leading, spacing: RexSpacing.md) {
            if !availableCategories.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: RexSpacing.sm) {
                        filterChip(title: "All", isActive: selectedCategories.isEmpty && !blastsOnly) {
                            selectedCategories = []; subFilter = nil; cuisineFilter = nil; blastsOnly = false
                        }
                        if recommendations.contains(where: \.isBlast) {
                            filterChip(title: "Blasts", isActive: blastsOnly) {
                                blastsOnly.toggle()
                                selectedCategories = []; subFilter = nil; cuisineFilter = nil
                            }
                        }
                        // Nov 22 — "please make it so we can only filter by
                        // one category in the feed." One at a time: tapping a
                        // chip replaces the selection, tapping the active one
                        // clears it back to All.
                        //
                        // This reverses an earlier request — "should be able
                        // to filter two things at once, ie books and films" —
                        // so it is written down rather than quietly flipped.
                        // Multi-select was never fully wired anyway: the
                        // shelves above this row (see the two `count == 1`
                        // guards) only ever worked with exactly one category
                        // chosen, so picking two quietly turned half the
                        // screen off.
                        //
                        // selectedCategories stays a Set so none of the
                        // downstream filtering has to change; it simply never
                        // holds more than one now.
                        ForEach(availableCategories, id: \.self) { category in
                            filterChip(title: category.pluralLabel, isActive: selectedCategories.contains(category)) {
                                selectedCategories = selectedCategories.contains(category) ? [] : [category]
                                subFilter = nil; cuisineFilter = nil; blastsOnly = false
                            }
                        }
                    }
                    .padding(.horizontal, 1)
                }
            }

            if !availableSubcategories.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: RexSpacing.sm) {
                        ForEach(availableSubcategories, id: \.self) { genre in
                            filterChip(title: genre, isActive: subFilter == genre, small: true) {
                                subFilter = (subFilter == genre) ? nil : genre
                                // Changing or dropping the shape drops the
                                // cuisine under it — "Restaurant, Italian"
                                // becoming "Café, Italian" is not what tapping
                                // Café asked for.
                                cuisineFilter = nil
                            }
                        }
                    }
                    .padding(.horizontal, 1)
                }
            }

            if !availableCuisines.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: RexSpacing.sm) {
                        ForEach(availableCuisines, id: \.self) { cuisine in
                            filterChip(title: cuisine, isActive: cuisineFilter == cuisine, small: true) {
                                cuisineFilter = (cuisineFilter == cuisine) ? nil : cuisine
                            }
                        }
                    }
                    .padding(.horizontal, 1)
                }
            }
        }
        .padding(.vertical, RexSpacing.sm)
        // Opaque, not just a color fill with default blending — this sits
        // pinned above cards scrolling underneath it once you're past the
        // top, so it needs to actually hide them, not let them show through.
        .background(RexColor.background)
    }

    private var askForRexCard: some View {
        NavigationLink(value: AskRoute()) {
            HStack(spacing: RexSpacing.md) {
                ZStack {
                    Circle().fill(RexColor.badgeBackground)
                    // Nov 23 — "this is the AI icon again, please replace
                    // with eg a megaphone." Sparkles mean "generated by a
                    // machine" everywhere else on a phone, and a blast is
                    // the opposite of that: it is you asking your friends.
                    // Same reason the Other category gave its sparkles up on
                    // the 22nd.
                    Image(systemName: "megaphone")
                        .font(.system(size: 15))
                        .foregroundStyle(RexColor.primary)
                }
                .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Ask friends for a Rex")
                        .font(RexFont.text(15, weight: .semibold))
                        .foregroundStyle(RexColor.foreground)
                    Text("Put out a blast — friends can chime in.")
                        .font(RexFont.text(13))
                        .foregroundStyle(RexColor.mutedForeground)
                }
                Spacer()
                Image(systemName: "plus")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(RexColor.primary)
            }
            .padding(RexSpacing.cardPadding)
            .rexCard()
        }
        .buttonStyle(.plain)
    }

    /// "Need Inspiration Fast?" — a shortcut for when you know the vibe you
    /// want but not the specific thing, picking a random already-Rex'd item
    /// from a category rather than making you scroll or type anything.
    private var inspirationPanel: some View {
        VStack(alignment: .leading, spacing: RexSpacing.sm) {
            Text("Need Inspiration Fast?")
                .font(RexFont.text(15, weight: .semibold))
                .foregroundStyle(RexColor.foreground)
            Text("Pick a category and we'll hand you a random Rex.")
                .font(RexFont.text(13))
                .foregroundStyle(RexColor.mutedForeground)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: RexSpacing.sm) {
                    ForEach(availableCategories, id: \.self) { category in
                        filterChip(title: category.label, isActive: noInspirationFor == category) {
                            surpriseMe(in: category)
                        }
                    }
                }
                .padding(.horizontal, 1)
            }

            if noInspirationFor != nil {
                Text("Nothing left to surprise you with there yet.")
                    .font(RexFont.text(12))
                    .foregroundStyle(RexColor.mutedForeground)
            }
        }
        .padding(RexSpacing.cardPadding)
        .rexCard()
    }

    /// A random non-blast, non-want Rex from the given category. Drawn from
    /// what's already loaded in the feed rather than a fresh query — this is
    /// meant to feel instant, and everything it could surface is already in
    /// memory.
    private func surpriseMe(in category: RexCategory) {
        let candidates = recommendations.filter {
            !$0.isBlast && !$0.isWant && RexCategory(rawType: $0.items?.type) == category
        }
        guard let pick = candidates.randomElement() else {
            noInspirationFor = category
            return
        }
        noInspirationFor = nil
        searchFocused = false
        open(pick)
    }

    private var searchField: some View {
        HStack(spacing: RexSpacing.sm) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15))
                .foregroundStyle(RexColor.placeholder)
            TextField("Search Rex, people, places…", text: $query)
                .font(RexFont.text(15))
                .foregroundStyle(RexColor.foreground)
                .autocorrectionDisabled()
                .focused($searchFocused)
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(RexColor.placeholder)
                }
            }
        }
        .padding(.horizontal, RexSpacing.lg)
        .frame(height: 46)
        .background(RexColor.card)
        .clipShape(RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous)
                .stroke(RexColor.border, lineWidth: 1)
        )
    }

    private func filterChip(
        title: String,
        isActive: Bool,
        small: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(RexFont.text(small ? 12 : 13, weight: isActive ? .semibold : .regular))
                .foregroundStyle(isActive ? RexColor.primaryForeground : RexColor.mutedForeground)
                .padding(.horizontal, RexSpacing.md)
                .padding(.vertical, small ? 5 : 7)
                .background(isActive ? RexColor.primary : RexColor.card)
                .clipShape(Capsule())
                .overlay(
                    Capsule().stroke(isActive ? RexColor.primary : RexColor.border, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    /// Trips open their itinerary; everything else opens the item screen.
    private func open(_ rec: FeedRecommendation) {
        print("DEBUG open() called for rec.id=\(rec.id) isBlast=\(rec.isBlast)")
        // #132 — a blast has no item, but it does now have somewhere to go:
        // its own screen, to read and add responses.
        if rec.isBlast {
            let requestId = String(rec.id.dropFirst("blast-".count))
            path.append(BlastRoute(requestId: requestId, title: rec.items?.title ?? "Blast"))
            return
        }
        // "also can't click on a 'want to try'" — a want has no responses
        // mechanism of its own, but it does point at a real catalogue item
        // (the place/book/etc. someone wants to try), so there's a real
        // item screen to show — friends' actual Rex of it, if any, same as
        // tapping through from any other card. This guard predates wants
        // reliably showing in the feed at all (see #184's fetchWantsFeed
        // fix), written back when the question of "what happens when you
        // tap one" barely came up in practice.
        switch RexCategory(rawType: rec.items?.type) {
        case .trip:
            path.append(TripRoute(recommendationId: rec.id, title: rec.items?.title ?? "Trip"))
        case .list:
            path.append(ListRoute(recommendationId: rec.id, title: rec.items?.title ?? "List"))
        default:
            path.append(rec.item_id)
        }
    }

    /// Blocking from the feed: they leave it straight away.
    private func block(_ rec: FeedRecommendation) async {
        do {
            try await RexAPI.shared.blockUser(id: rec.user_id)
            await loadFeed()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteRex(_ rec: FeedRecommendation) async {
        recommendations.removeAll { $0.id == rec.id }
        do {
            try await RexAPI.shared.deleteRecommendation(id: rec.id)
        } catch {
            // Put it back rather than pretending it's gone.
            await loadFeed()
        }
    }

    /// #129/live report — see filteredRecommendations' doc comment. Runs a
    /// dedicated, wider server-side fetch whenever a category filter or
    /// search query is active; clears back to the normal capped feed when
    /// both are off. Debounced for search so it isn't firing on every
    /// keystroke, immediate for a category chip tap.
    private func scheduleFilteredFetch(debounced: Bool = false) {
        filterFetchTask?.cancel()
        // One category string per selected chip — fetchFeed/fetchWantsFeed
        // only ever take one category each (a plain items.type=eq. filter
        // server-side), so multi-select fans out one fetch per category
        // and merges, the same shape the search path already uses to fan
        // out one request per matched field. `[nil]` (no categories) still
        // runs a single pass so search-only filtering keeps working.
        let categories: [String?] = selectedCategories.isEmpty ? [nil] : selectedCategories.map { $0.rawValue }
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !selectedCategories.isEmpty || !text.isEmpty else {
            filteredRecommendations = nil
            matchingCollections = []
            isLoadingFiltered = false
            return
        }
        filterFetchTask = Task {
            if debounced {
                try? await Task.sleep(nanoseconds: 350_000_000)
                if Task.isCancelled { return }
            }
            isLoadingFiltered = true

            // Oct 12 — collections matching the same words, on the same
            // debounce. Cheap enough to ride along: one indexed name lookup.
            let lists = await RexAPI.shared.searchCollections(text)
            if !Task.isCancelled {
                matchingCollections = lists
                let owners = Array(Set(lists.compactMap(\.user_id)))
                let profiles = (try? await RexAPI.shared.fetchProfiles(ids: owners)) ?? []
                collectionOwnerNames = Dictionary(
                    uniqueKeysWithValues: profiles.map {
                        ($0.id, $0.display_name ?? $0.username)
                    }
                )
            }
            // #184 — this used to be fetchFeed() alone, which only ever
            // queries recommendations: a want-to-try has no row there at
            // all, so the moment a category chip or search query went
            // active, every want vanished outright — reproduced concretely
            // by adding one and then searching for it. fetchWantsFeed now
            // takes the same category/searchText fetchFeed does, merged in
            // here the same way loadFeed() merges wants into the unfiltered
            // feed.
            async let rexPages: [FeedRecommendation] = withTaskGroup(of: [FeedRecommendation].self) { group in
                for category in categories {
                    group.addTask { (try? await RexAPI.shared.fetchFeed(category: category, searchText: text.isEmpty ? nil : text)) ?? [] }
                }
                var all: [FeedRecommendation] = []
                for await page in group { all.append(contentsOf: page) }
                return all
            }
            async let wantsPages: [FeedRecommendation] = withTaskGroup(of: [FeedRecommendation].self) { group in
                for category in categories {
                    group.addTask { (try? await RexAPI.shared.fetchWantsFeed(category: category, searchText: text.isEmpty ? nil : text)) ?? [] }
                }
                var all: [FeedRecommendation] = []
                for await page in group { all.append(contentsOf: page) }
                return all
            }
            let rexResult = await rexPages
            let wants = await wantsPages
            if Task.isCancelled { return }
            var seen = Set<String>()
            var merged: [FeedRecommendation] = []
            for rec in (rexResult + wants) where !seen.contains(rec.id) {
                seen.insert(rec.id)
                merged.append(rec)
            }
            filteredRecommendations = merged.sorted { $0.created_at > $1.created_at }
            // Regression from this fix itself: a filtered/searched card can
            // surface an item never in the original unfiltered 50-row page,
            // so rexCounts had nothing for it — "Also Rex'd by" silently
            // never showed on any filtered or searched result. Merge in
            // counts for whatever just loaded rather than replacing
            // rexCounts outright, so the unfiltered feed's own counts
            // (already showing) aren't lost switching back to it.
            let itemIds = Array(Set(merged.map { $0.item_id }))
            if let newCounts = try? await RexAPI.shared.fetchRexCounts(itemIds: itemIds) {
                for (id, count) in newCounts { rexCounts[id] = count }
            }
            // Merged rather than replaced, for the same reason the counts
            // above are: a filtered page must not drop what the unfiltered
            // feed already has on screen.
            if let newFaces = try? await RexAPI.shared.fetchRexerFaces(itemIds: itemIds) {
                for (id, people) in newFaces { rexerFaces[id] = people }
            }
            isLoadingFiltered = false
        }
    }

    /// Oct 5 — opens whatever a tapped notification pointed at.
    ///
    /// A recommendation id isn't an item id, and ItemDetailView takes the
    /// latter — passing the wrong one is what used to 404, which is why
    /// NotificationsView resolves it too. Same resolution here.
    private func handlePushDestination() async {
        guard let destination = pushRouter.pending else { return }
        // Oct 14 — "if you click the link when someone has shared to WhatsApp,
        // it just takes you to notifications."
        //
        // This used to clear `pending` here, before doing any of the work
        // below. The work runs inside `.task(id: pushRouter.pending)`, so
        // clearing it changed the id, and changing the id cancels the task
        // that is running — this one. Anything after the first `await` was
        // then executing in a cancelled task, every network call came back
        // nil through its `try?`, and every branch fell to its "couldn't
        // resolve" fallback, which is Notifications.
        //
        // Verified with her own link: find-rex.com/s/nxwee5q resolves to kind
        // "rec" and a real id, and the web redirect works. Nothing was ever
        // wrong with the link or with what it pointed at. The handler was
        // cancelling itself and then reporting the failure it had caused.
        //
        // So `pending` is cleared at the end, and the share-code case hands
        // straight on to this same routing rather than going back through the
        // binding to ask for another pass.
        await route(destination)
        pushRouter.pending = nil
    }

    private func route(_ destination: RexPushRouter.Destination) async {
        switch destination {
        case .item(let itemId):
            path.append(itemId)
        case .profile(let userId):
            // A push carries a user id and no name. Passing a placeholder put the
            // literal word "Profile" in the title, the avatar and the empty state;
            // UserProfileView fetches the real one and says nothing until it has it.
            path.append(UserProfileRoute(userId: userId, name: ""))
        case .blast(let requestId):
            path.append(BlastRoute(requestId: requestId, title: "Blast"))
        case .notifications:
            path.append(NotificationsRoute())
        case .want(let wantId):
            // Oct 5 — "please can you fix want to try." A want has no page of
            // its own, so the item it is about is the destination: somebody
            // liked your want-to-try, and tapping it shows you what they liked.
            // This used to land on the notifications list, which is where you
            // had just tapped from.
            if let itemId = await RexAPI.shared.fetchItemIds(forWants: [wantId])[wantId] {
                path.append(itemId)
            } else {
                path.append(NotificationsRoute())
            }
        case .shareCode(let code):
            // Resolve, then hand straight back to this same function with
            // whatever it turned out to be — a short link is an alias, not a
            // fifth kind of destination.
            guard let (kind, id) = await RexAPI.shared.resolveShareCode(code) else {
                path.append(NotificationsRoute())
                return
            }
            switch kind {
            case "want": await route(.want(id))
            case "list": await route(.collection(id))
            default: await route(.recommendation(id))
            }
        case .friendship(let friendshipId):
            // The other person in that friendship — the one the notification
            // was about. If we can't resolve it (declined, or withdrawn), the
            // notifications list still says what happened.
            guard let me = RexAPI.shared.currentUserId else {
                path.append(NotificationsRoute())
                return
            }
            if let f = (try? await RexAPI.shared.fetchFriendships())?
                .first(where: { $0.id == friendshipId }),
               let other = [f.requester_id, f.addressee_id].first(where: { $0 != me }) {
                path.append(UserProfileRoute(userId: other, name: ""))
            } else {
                path.append(NotificationsRoute())
            }
        case .collection(let listId):
            // The collection loads its own name, so the link doesn't need one.
            path.append(CollectionRoute(listId: listId, name: "Collection", isMine: false))
        case .recommendation(let recId):
            if let rec = (try? await RexAPI.shared.fetchRecommendations(ids: [recId]))?.first {
                switch RexCategory(rawType: rec.items?.type) {
                case .trip:
                    path.append(TripRoute(recommendationId: rec.id, title: rec.items?.title ?? "Trip"))
                // Oct 14 — "if you click the link from WhatsApp, it takes you
                // to the list but doesn't show the content."
                //
                // It took you to the list's *item*, which is a different page
                // that happens to share its name and photo: title, a Rexes
                // heading and a box to rate it, with none of the things on
                // the list. A trip had a case here and a list never did, so
                // it fell through to the generic item page — the same reason
                // tapping a list from the feed did it too.
                case .list:
                    path.append(ListRoute(
                        recommendationId: rec.id,
                        title: rec.items?.title ?? "List"
                    ))
                default:
                    path.append(rec.item_id)
                }
            } else if let shared = await RexAPI.shared.fetchSharedItemId(recommendationId: recId) {
                // Oct 14 — a link shared to WhatsApp and opened by somebody who
                // isn't your friend: RLS hides the row, the fetch above finds
                // nothing, and this used to give up and show Notifications —
                // the one screen that has nothing to do with what was shared.
                // get_shared_recommendation reads it regardless, which is how
                // the web page has rendered for strangers since July.
                switch RexCategory(rawType: shared.type) {
                case .trip:
                    path.append(TripRoute(recommendationId: recId, title: "Trip"))
                case .list:
                    path.append(ListRoute(recommendationId: recId, title: shared.title ?? "List"))
                default:
                    path.append(shared.itemId)
                }
            } else {
                // Genuinely gone: deleted, or a link that was never valid.
                // Notifications still says what happened.
                path.append(NotificationsRoute())
            }
        }
    }

    /// One feed card. Lifted out of the list above because adding the wanters
    /// argument tipped that expression past what the type-checker would solve
    /// in reasonable time — the same thing that happened to the Add sheet's
    /// modifier chain and the comment row. Nothing about the card changed.
    /// A stack of reviews of the same thing. Lifted out of the feed's body
    /// for the same reason card(for:) was: adding the see-all closure tipped
    /// that switch past what the type-checker would solve in reasonable time.
    ///
    /// The closure is handed whichever Rex is on top, so the swipe, the tap
    /// and the "…" follow the card you can see. Wiring them to group[0]
    /// instead would mean tapping the third review opened the first.
    @ViewBuilder
    private func stackCard(_ group: [FeedRecommendation]) -> some View {
        StackedFeedCard(
            recs: group,
            // Past three, the last step out of the stack is the item's own
            // page rather than another lap of it.
            onSeeAll: { open($0) }
        ) { rec, footer in
            SwipeIfMine(
                rec: rec,
                onTap: { open(rec) },
                onDelete: { await deleteRex(rec) }
            ) {
                card(for: rec, footer: footer)
                    .modifier(EditableIfMine(
                        rec: rec,
                        onEdit: { activeSheet = .edit($0) },
                        onChanged: { Task { await loadFeed() } }
                    ))
            }
        }
    }

    @ViewBuilder
    private func card(for rec: FeedRecommendation, footer: AnyView? = nil) -> some View {
        RecommendationCardView(
            rec: rec,
            rexCount: rexCounts[rec.item_id] ?? 0,
            isOnMyList: myWantItemIds.contains(rec.item_id),
            wanters: wanters[rec.item_id] ?? [],
            rexerFaces: rexerFaces[rec.item_id] ?? [],
            onAuthorTap: { userId, name in
                path.append(UserProfileRoute(userId: userId, name: name))
            },
            onBookAuthorTap: { author in
                path.append(AuthorRoute(author: author))
            },
            // Blasts keep their own screen, which is where their responses live.
            onCommentTap: { rec.isBlast ? open(rec) : (activeSheet = .comments(rec)) },
            onMarkBeen: { activeSheet = .markBeen(rec) },
            onViewOnMap: onViewOnMap,
            onViewTripOnMap: onViewTripOnMap,
            stackFooter: footer,
            // Nov 29 — a stop in a trip's row, or an item in a list's,
            // opens that place rather than the collection it sits on.
            onOpenItem: { path.append($0) }
        )
    }

    /// Nov 22 — "why is this on the feed twice?" (Phoebe), with the same
    /// Rex appearing as two identical cards.
    ///
    /// One person cannot Rex one thing twice: recommendations_unique stops
    /// it. But that index is partial — it only applies while trip_id AND
    /// list_id are both null — so a stop on a trip is deliberately allowed
    /// to exist alongside the standalone Rex of the same place, and the feed
    /// hides stops rather than relying on them not being there.
    ///
    /// Which means a row whose trip_id goes back to null stops being hidden
    /// and starts being a duplicate. Phoebe's own guess was "I added it to a
    /// trip after I Rex'd it", and trip_id is declared
    /// `REFERENCES recommendations(id) ON DELETE SET NULL`, so a trip that
    /// is deleted hands every one of its stops back to the feed. I have not
    /// been able to confirm that is what happened to this row — it needs a
    /// look at the data — so this does not pretend to fix the cause.
    ///
    /// It fixes the symptom, and safely: any two rows from the same person
    /// for the same item, of the same kind, are a thing the database would
    /// not have allowed on purpose. The newest wins, which is the one
    /// carrying whatever was most recently edited — on Phoebe's pair, the
    /// one that knows Emma was there.
    private func collapsingDuplicates(_ rows: [FeedRecommendation]) -> [FeedRecommendation] {
        var seen = Set<String>()
        return rows.filter { rec in
            // Blasts are questions and can legitimately repeat; a want and a
            // Rex for the same thing are different statements.
            guard !rec.isBlast else { return true }
            let key = "\(rec.user_id)|\(rec.item_id)|\(rec.isWant)"
            return seen.insert(key).inserted
        }
    }

    private func loadFeed() async {
        // Nov 29 — a trip's stops and a list's items are cached between
        // cards; a feed reload is the moment to stop trusting them.
        CardChildrenCache.shared.forgetAll()
        // Sept 17 — who's blocked, in either direction; everything below
        // is filtered against it (RexAPI.filterHidden).
        await RexAPI.shared.refreshHiddenUsers()
        isLoading = recommendations.isEmpty
        errorMessage = nil
        do {
            // Friends' wants sit in the feed alongside Rex, newest first, so
            // "I want to try this" is something people can answer.
            async let rex = RexAPI.shared.fetchFeed()
            async let wantsFeed = RexAPI.shared.fetchWantsFeed()
            async let blastsFeed = RexAPI.shared.fetchBlastsFeed()
            let merged = (try await rex)
                + ((try? await wantsFeed) ?? [])
                + ((try? await blastsFeed) ?? [])
            recommendations = collapsingDuplicates(
                RexAPI.shared.filterHidden(merged).sorted { $0.created_at > $1.created_at }
            )
            // A fresh load resets paging; a full page back means there's
            // probably more behind it (see loadMore).
            let rexRows = try await rex
            feedOffset = rexRows.count
            hasMoreFeed = rexRows.count >= feedPageSize

            let itemIds = Array(Set(recommendations.map { $0.item_id }))
            async let counts = RexAPI.shared.fetchRexCounts(itemIds: itemIds)
            async let wants = RexAPI.shared.fetchWants()
            rexCounts = (try? await counts) ?? [:]
            wanters = await RexAPI.shared.fetchWanters(itemIds: itemIds)
            myWantItemIds = Set(((try? await wants) ?? []).compactMap { $0.items?.id })
            unreadNotificationCount = await RexAPI.shared.fetchUnreadNotificationCount()
            ticketReminderRows = await RexAPI.shared.upcomingTicketReminders()
            myTicketReminderItemIds = await RexAPI.shared.myTicketReminderItemIds()
            // Oct 14 — "the rules for blasts don't appear to be in effect."
            // This line was the reply rule, and it had been spliced into the
            // ticket-reminder button's catch block, where it ran only if
            // saving a reminder failed. The feed never once loaded it.
            answeredBlastIds = await RexAPI.shared.myAnsweredBlastIds()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    /// Sept 5 — "if you get to the bottom of the feed, you should be able to
    /// keep loading more content". The feed loads 50 at a time and simply
    /// stopped there; anything older than your last 50 was unreachable
    /// except through search.
    ///
    /// Only the Rex query pages. Wants and blasts are both far smaller sets
    /// that already load in full, so paging them too would mean three
    /// cursors to keep in step for no practical gain.
    private func loadMore() async {
        guard hasMoreFeed, !isLoadingMore, filteredRecommendations == nil else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        guard let older = try? await RexAPI.shared.fetchFeed(offset: feedOffset) else {
            hasMoreFeed = false
            return
        }
        feedOffset += older.count
        hasMoreFeed = older.count >= feedPageSize
        guard !older.isEmpty else { return }

        var seen = Set(recommendations.map { $0.id })
        let fresh = older.filter { seen.insert($0.id).inserted }
        guard !fresh.isEmpty else { return }
        recommendations = RexAPI.shared.filterHidden(recommendations + fresh).sorted { $0.created_at > $1.created_at }

        // Same two follow-up fetches loadFeed does, for the new rows only.
        let newItemIds = Array(Set(fresh.map { $0.item_id }))
        if let counts = try? await RexAPI.shared.fetchRexCounts(itemIds: newItemIds) {
            for (id, count) in counts { rexCounts[id] = count }
        }
    }

    /// #138 — splice one refreshed row back into the existing array instead
    /// of calling loadFeed(), which replaces the whole thing and reset
    /// scroll to the top even though the edited row's id and sort position
    /// hadn't moved. Falls back to a full reload if the targeted fetch
    /// fails for any reason (e.g. the edit also changed something that
    /// affects what should be visible) rather than leaving the feed stale.
    private func refreshOneRex(id: String) async {
        do {
            let updated = try await RexAPI.shared.fetchRecommendation(id: id)
            if let index = recommendations.firstIndex(where: { $0.id == id }) {
                recommendations[index] = updated
            } else {
                await loadFeed()
            }
        } catch {
            await loadFeed()
        }
    }

    /// Oct 19 — "new joiners land with an empty app and no obvious way to
    /// find anyone". This screen said "Add friends or follow a creator" and
    /// then offered no way to do either: no button, nothing tappable, and
    /// the only route to people was a small two-person icon in the toolbar.
    ///
    /// So the first thing a new person sees now carries the three routes
    /// that actually work on day one, in the order they work in. Contacts
    /// first, because matching addresses is the only mechanism that finds
    /// anyone when you have no friends at all — Suggested-for-you on the
    /// Friends screen is friends-of-friends, and with zero friends it
    /// returns nothing. Then the invite link, for when nobody you know has
    /// joined yet. Then search, which needs a username you probably don't
    /// have.
    ///
    /// Top Rexxers sits underneath: real people on Rex, tappable through to
    /// their profiles, and the quickest way to a feed that isn't empty.
    private var emptyState: some View {
        VStack(spacing: RexSpacing.lg) {
            VStack(spacing: RexSpacing.sm) {
                Text("Your feed is empty")
                    .font(RexFont.display(22, weight: .semibold))
                    .foregroundStyle(RexColor.foreground)
                Text("Rex works best with the people you actually ask. Find them, and their picks land here.")
                    .font(RexFont.text(14))
                    .foregroundStyle(RexColor.mutedForeground)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: RexSpacing.sm) {
                NavigationLink(value: ContactsRoute()) {
                    Text("See who you know on Rex")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(RexColor.primaryForeground)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(RexColor.primary)
                        .clipShape(RoundedRectangle(cornerRadius: RexRadius.button, style: .continuous))
                }
                .buttonStyle(.plain)

                ShareLink(item: RexInvite.link, message: Text(RexInvite.message)) {
                    Text("Invite a friend")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(RexColor.primary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .overlay(
                            RoundedRectangle(cornerRadius: RexRadius.button, style: .continuous)
                                .stroke(RexColor.primary, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)

                NavigationLink(value: FriendsRoute()) {
                    Text("Search by name")
                        .font(RexFont.text(14, weight: .semibold))
                        .foregroundStyle(RexColor.mutedForeground)
                        .frame(height: 32)
                }
                .buttonStyle(.plain)
            }

            TopRexxersView()
        }
        .padding(.horizontal, RexSpacing.page)
        .padding(.vertical, RexSpacing.xl)
        .frame(maxWidth: .infinity)
    }

    private var noMatchesState: some View {
        VStack(spacing: RexSpacing.sm) {
            Text("Nothing matches")
                .font(RexFont.display(20, weight: .semibold))
                .foregroundStyle(RexColor.foreground)
            Text("Try a different filter or search.")
                .font(RexFont.text(14))
                .foregroundStyle(RexColor.mutedForeground)
        }
        .padding(RexSpacing.xxl)
        .frame(maxWidth: .infinity)
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: RexSpacing.sm) {
            // Kathryn's dejected-Rex illustration, standard for any error
            // state across the app, rather than a plain SF Symbol triangle.
            Image("RexErrorState")
                .resizable()
                .scaledToFit()
                .frame(width: 96, height: 96)
            Text(message)
                .font(RexFont.text(13))
                .foregroundStyle(RexColor.mutedForeground)
                .multilineTextAlignment(.center)
            Button("Retry") { Task { await loadFeed() } }
                .font(RexFont.text(13, weight: .semibold))
                .foregroundStyle(RexColor.primary)
        }
        .padding(RexSpacing.xxl)
        .frame(maxWidth: .infinity)
        .padding(.top, RexSpacing.xxl)
    }
}

/// Genres are stored comma-separated on items, same as the web splitGenres().
func splitGenres(_ raw: String?) -> [String] {
    (raw ?? "")
        .split(separator: ",")
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
}

/// A feed row is either a Rex or the tail of a collapsed mass import.
enum FeedRow: Identifiable {
    case rex(FeedRecommendation)
    /// Nov 28 — several Rex sharing one card. See FeedView.stacking.
    case stack([FeedRecommendation])
    case more(key: String, count: Int, by: String)
    /// Oct 12 — a friend waiting on a ticket release. Its own case rather than
    /// a dressed-up Rex, because it is not one: nobody is recommending
    /// anything, and the useful response is to set your own alarm.
    case ticketReminder(TicketReminderRow)

    var id: String {
        switch self {
        case .rex(let r): return r.id
        case .stack(let group): return "stack-\(group.first?.id ?? "")"
        case .more(let key, _, _): return "more-\(key)"
        case .ticketReminder(let r): return "ticket-\(r.id)"
        }
    }

    /// One Rex is a card; several are a stack. Written once so the two places
    /// that build rows cannot disagree about where the boundary is.
    static func make(_ group: [FeedRecommendation]) -> FeedRow {
        group.count > 1 ? .stack(group) : .rex(group[0])
    }
}

/// Nov 28 — stacked reviews, option 1.
///
/// Holds which of the stack is showing, which is per-card state and so cannot
/// live in the feed. The content closure is handed the Rex currently on top,
/// so everything wrapped round the card — the tap that opens it, the swipe
/// that deletes it, the "…" menu — follows the one you can actually see
/// rather than staying pinned to the first.
struct StackedFeedCard<Content: View>: View {
    let recs: [FeedRecommendation]
    /// Nov 29 — "when there's more than 3 does it say see more to open up
    /// page for that book." It does now; this is how it gets there. Declared
    /// before `content` so the view still takes its card builder as a
    /// trailing closure.
    var onSeeAll: ((FeedRecommendation) -> Void)? = nil
    let content: (FeedRecommendation, AnyView?) -> Content

    @State private var index = 0

    /// Past this many, paging through them one at a time in a feed card is
    /// the wrong way to read them, and the item's own page — which lists
    /// every review at once — is the right one. At three or fewer, wrapping
    /// back round is less work than leaving the feed and coming back.
    private var pageThreshold: Int { 3 }

    private var offersSeeAll: Bool {
        recs.count > pageThreshold && onSeeAll != nil
    }

    /// Only on the last one. Before that "Next review" is still the thing you
    /// want, and two buttons in a 30pt strip is one too many.
    private var atEnd: Bool { index == recs.count - 1 }

    private var current: FeedRecommendation { recs[min(index, recs.count - 1)] }
    private var tint: Color { RexCategory(rawType: current.items?.type).tintColor }

    var body: some View {
        content(current, AnyView(strip))
    }

    private var strip: some View {
        HStack(spacing: 9) {
            // Capped. Nine dots is not a count anybody reads, and the
            // sentence beside them says the number anyway.
            HStack(spacing: 4) {
                // Five, not six — the back button below needs the width more
                // than a sixth dot does, and past five the sentence beside
                // them is what anybody actually reads.
                ForEach(0..<min(recs.count, 5), id: \.self) { dot in
                    Capsule()
                        .fill(tint.opacity(dot == index ? 1 : 0.3))
                        .frame(width: dot == index ? 16 : 6, height: 6)
                }
            }
            Text("\(index + 1) of \(recs.count) reviews")
                .font(RexFont.text(12))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 0)

            // Dec 1 — "I want to be able to scroll backwards on these reviews
            // as well."
            //
            // The note on the forward button used to say there was no
            // "previous" to pair it with, which was true and was the problem:
            // getting to the fourth of ten reviews and wanting the third
            // meant going round all ten. It appears only once there is
            // something behind you, so the strip stays one button wide on the
            // first review, which is where most cards sit.
            if index > 0 {
                Button {
                    withAnimation(.snappy) { index -= 1 }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(tint)
                        .frame(width: 30, height: 30)
                        .background(RexColor.card, in: Circle())
                        .overlay(Circle().stroke(tint.opacity(0.5), lineWidth: 1))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Show the previous review")
            }
            // Nov 29 — "when there's more than 3 does it say see more to open
            // up page for that book."
            //
            // At the end of a long stack, "Back to first" offers you another
            // lap of the thing you have just read. Past three reviews the
            // honest next step is the item's own page, where they are all
            // listed at once and nothing has to be paged through.
            let seeAll = offersSeeAll && atEnd
            Button {
                if seeAll {
                    onSeeAll?(current)
                } else {
                    withAnimation(.snappy) { index = (index + 1) % recs.count }
                }
            } label: {
                HStack(spacing: 5) {
                    // Wraps round to the first rather than stopping dead on
                    // the last — a button that is sometimes a no-op reads as
                    // broken. It keeps wrapping now that a back button exists
                    // beside it, because at the end of a short stack another
                    // lap is still a more useful offer than a dead control.
                    // Dec 27 — "should be on one line" (Kathryn, build 121),
                    // circled round this capsule: "Next review" was breaking
                    // after "Next".
                    //
                    // Nothing stopped it wrapping, and it only ever had to
                    // once the back button existed to squeeze it — which is
                    // why the screenshot is of the fifth of eleven reviews and
                    // not the first, where the strip is one button wide and it
                    // fits. Held on one line at its natural width; the
                    // sentence to the left already yields, with lineLimit(1)
                    // and a scale factor of its own.
                    Text(seeAll
                         ? "See all \(recs.count)"
                         : (atEnd ? "Back to first" : "Next review"))
                        .font(RexFont.text(12, weight: .bold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Image(systemName: seeAll
                          ? "arrow.up.right"
                          : (atEnd ? "arrow.counterclockwise" : "chevron.right"))
                        .font(.system(size: 10, weight: .bold))
                }
                .foregroundStyle(tint)
                .padding(.horizontal, 11)
                .frame(minHeight: 30)
                .background(RexColor.card, in: Capsule())
                .overlay(Capsule().stroke(tint.opacity(0.5), lineWidth: 1))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(seeAll
                                ? "See all \(recs.count) reviews"
                                : "Show the next of \(recs.count) reviews")
        }
    }
}

/// Swipe-to-delete, but only on your own Rex — other people's cards scroll
/// normally rather than offering an action that would do nothing.
struct SwipeIfMine<Content: View>: View {
    let rec: FeedRecommendation
    let onTap: () -> Void
    let onDelete: () async -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        if rec.user_id == RexAPI.shared.currentUserId {
            SwipeToRemove(
                label: "Delete",
                systemImage: "trash",
                confirmMessage: "Delete this Rex? It'll disappear from your friends' feeds too.",
                onTap: onTap,
                action: onDelete,
                content: content
            )
        } else {
            content()
                .contentShape(Rectangle())
                .onTapGesture(perform: onTap)
        }
    }
}

/// Adds an edit affordance to a card, but only on your own Rex.
struct EditableIfMine: ViewModifier {
    let rec: FeedRecommendation
    /// Sept 9 — a closure rather than a binding to the edit target. The
    /// feed drives every sheet it can show through one modifier now (see
    /// ActiveSheet), so there's no single `editing` state left to bind to.
    let onEdit: (FeedRecommendation) -> Void
    /// Called after hiding or unhiding, so the list it sits in can reload.
    var onChanged: (() -> Void)? = nil

    private var isMine: Bool { rec.user_id == RexAPI.shared.currentUserId }

    /// Oct 7 — "you can't edit posts by Rex."
    ///
    /// Admins have been able to post as the Rex account since 5 October, and
    /// then couldn't touch what they'd posted: the "…" is gated on the Rex
    /// being yours, and a Rex posted as Rex belongs to the official account
    /// rather than to you. So the one kind of post that is nobody's personal
    /// opinion was the one kind nobody could correct.
    ///
    /// Deliberately narrow. An admin gets the menu on Rex's own posts, and on
    /// nothing else — being on the team is not a licence to edit what your
    /// friends wrote about a restaurant.
    @State private var canEditAsRex = false
    /// Nov 16 — one dialog driven by this, rather than a second
    /// .confirmationDialog beside the first. Same reasoning as the note on
    /// CollectionDetailView's ActiveSheet: stacking two presentation
    /// modifiers on one view is how a control ends up silently doing nothing.
    private enum PendingConfirm {
        case unpost, deleteBlast
    }
    @State private var pendingConfirm: PendingConfirm?

    private var editable: Bool { isMine || canEditAsRex }

    /// Nov 6 — "make it so you can return a posted trip to drafts (and list
    /// as well?)". Unposting was admin-only for three weeks because the only
    /// reason to want it was reposting as Rex. Changing your mind about a
    /// trip you have published is a better one, and the mechanism is the same
    /// one column either way.
    ///
    /// Nov 16 — "I want to be able to move a Rex back to drafts and then
    /// repost it."
    ///
    /// This was trips and lists only, and the reason was never that a single
    /// Rex is different in kind. It was the way back: fetchDrafts read only
    /// trip and list types, and only TripDetailView and ListDetailView carry
    /// a Publish button, so unposting a single Rex would have filed it where
    /// no screen looked — indistinguishable from losing it.
    ///
    /// DraftsView publishes a single Rex from its own row now, so the way
    /// back exists and the restriction has nothing left to protect. Every
    /// kind can be unposted.
    ///
    /// Still your own only. "Hide from the feed" stays where it is: it is the
    /// lighter thing, for when you want something off the feed but still in
    /// your own collections and searches, which drafting is not.
    private var canUnpost: Bool { isMine }

    func body(content: Content) -> some View {
        if editable {
            content
                .overlay(alignment: .topTrailing) {
                    // Oct 4 — "want a 'hide from feed' toggle on all cards."
                    // The "…" was a single button straight into the editor;
                    // it's a menu now, so hiding something you've already
                    // posted doesn't mean opening a form to do it.
                    Menu {
                        Button { onEdit(rec) } label: {
                            Label("Edit", systemImage: "pencil")
                        }
                        // Oct 14 — written under your own name when it was
                        // meant to come from Rex. Deleting and retyping loses
                        // the note, the photos, the rating and the tags; this
                        // keeps all of it and puts the row back where an
                        // unposted one lives, ready to go out as Rex.
                        if canUnpost {
                            // Nov 6 — asks first. Everything else in this
                            // menu is either reversible in a tap or opens a
                            // form; this one takes something off your
                            // friends' feeds, and "Move to drafts" sitting
                            // under "Edit" is easy to hit by accident.
                            Button {
                                pendingConfirm = .unpost
                            } label: {
                                Label("Move to drafts", systemImage: "tray.and.arrow.down")
                            }
                        }
                        // Nov 16 — "I can't delete the blast." There was no
                        // delete on a blast anywhere in the app: this menu
                        // offered Edit and Hide from the feed, and that was
                        // all of it. Only your own, and only a blast — a Rex
                        // is deleted from its editor, and "Hide from the
                        // feed" is the reversible thing for everything else.
                        if rec.isBlast, isMine {
                            Button(role: .destructive) {
                                pendingConfirm = .deleteBlast
                            } label: {
                                Label("Delete blast", systemImage: "trash")
                            }
                        }
                        Button {
                            Task {
                                try? await RexAPI.shared.updateShowInFeed(
                                    recommendationId: rec.id,
                                    showInFeed: rec.show_in_feed == false
                                )
                                onChanged?()
                            }
                        } label: {
                            Label(
                                rec.show_in_feed == false ? "Put back on the feed" : "Hide from the feed",
                                systemImage: rec.show_in_feed == false ? "eye" : "eye.slash"
                            )
                        }
                    } label: {
                        // Sept 7 — "the edit button is too small, I can't get
                        // it to work 8/10 times". The visible circle is only
                        // ~26pt and sat inside a 10pt margin, well under the
                        // 44pt Apple asks for — and it's surrounded by the
                        // card's own tap target, so every miss opened the Rex
                        // instead. The circle looks the same; the tappable
                        // area around it is now a full 44pt square.
                        // Sept 10 — "…" rather than a pencil, from the new
                        // card mock-up: it sits beside the rating in the
                        // corner, and reads as "more" rather than competing
                        // with it as a second glyph.
                        // Nov 16 — "there is a circle inside a circle on this
                        // blast."
                        //
                        // Both real, drawn by different things. Ours is the
                        // inner one, a stroke around the padded glyph at
                        // roughly 29pt; the outer is iOS 26 putting its own
                        // circular Liquid Glass badge around the menu at the
                        // full 44pt tap target — the same chrome the toolbar
                        // wordmark had to opt out of above, except
                        // .sharedBackgroundVisibility only applies to a
                        // ToolbarItem and this is a Menu on a card.
                        //
                        // So ours goes, on 26 only. The system's ring is
                        // better placed anyway: it traces the 44pt area that
                        // is actually tappable rather than the glyph inside
                        // it. Below 26 nothing draws a ring for us, so the
                        // stroke stays there.
                        Image(systemName: "ellipsis")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(RexColor.mutedForeground)
                            .padding(8)
                            .background(RexColor.card)
                            .clipShape(Circle())
                            .modifier(RexLegacyCircleBorder())
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("More")
                    // Nov 22 — "the '…' is obscuring the emoji — can we
                    // please move it down to the top right of the box below
                    // the banner."
                    //
                    // The banner's trailing end carries the rating now, and
                    // this was sitting on top of it. Dropped by the banner's
                    // height, it lands in the white box underneath, where it
                    // has the corner to itself. titleTrailingReserve still
                    // applies: it is beside the title now rather than above
                    // it, which is the corner that reserve was always for.
                    .padding(.top, 28)
                    .padding(.trailing, 2)
                }
                // Oct 14 — this ran only on the branch for somebody else's
                // post, because until now there was nothing to work out about
                // your own. Unposting is a question about yours.
                .task { await checkRexPost() }
                .confirmationDialog(
                    pendingConfirm == .deleteBlast
                        ? "Delete this blast?" : "Move this back to drafts?",
                    isPresented: Binding(
                        get: { pendingConfirm != nil },
                        set: { if !$0 { pendingConfirm = nil } }
                    ),
                    titleVisibility: .visible
                ) {
                    if pendingConfirm == .deleteBlast {
                        Button("Delete", role: .destructive) {
                            Task {
                                // rec.id for a blast is "blast-<uuid>" — the
                                // synthetic id the feed gives it. The row in
                                // `requests` is what is underneath.
                                let requestId = String(rec.id.dropFirst("blast-".count))
                                try? await RexAPI.shared.deleteRequest(id: requestId)
                                onChanged?()
                            }
                        }
                    } else {
                        Button("Move to drafts") {
                            Task {
                                try? await RexAPI.shared.moveToDrafts(recommendationId: rec.id)
                                onChanged?()
                            }
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    if pendingConfirm == .deleteBlast {
                        // request_comments cascades on delete, so this is not
                        // only your own writing going.
                        Text("Every suggestion your friends left on it goes too. This can't be undone.")
                    } else {
                        Text(
                            "It comes off the feed and only you will see it. "
                            + "The note, the photos, the rating, the tags and every stop are kept — "
                            + "publish it again whenever you like, from Drafts on your profile."
                        )
                    }
                }
        } else {
            content
                .task { await checkRexPost() }
        }
    }

    /// Both lookups are cached on RexAPI after their first call, so this costs
    /// one round trip per session rather than one per card.
    private func checkRexPost() async {
        // Nov 16 — your own post asks nothing now. This used to find out
        // whether you were an admin, because admins could unpost any type
        // while everyone else was held to trips and lists. Everyone can
        // unpost anything, so there is nothing left to establish, and the
        // admin lookup is skipped on your own cards entirely.
        if isMine { return }
        guard !canEditAsRex else { return }
        guard await RexAPI.shared.isAdmin() else { return }
        canEditAsRex = rec.user_id == (await RexAPI.shared.officialAccountId())
    }
}

/// The ring around a card's "…" menu, on the versions that need one.
///
/// Nov 16 — see the ellipsis label in RexCardMenu above. iOS 26 draws its own
/// circular badge around a Menu, so adding ours produced two rings at
/// different radii; before 26 it draws nothing and the glyph needs an edge to
/// read as a button. Hence the version check rather than deleting the stroke.
struct RexLegacyCircleBorder: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
        } else {
            content.overlay(Circle().stroke(RexColor.border, lineWidth: 1))
        }
    }
}
