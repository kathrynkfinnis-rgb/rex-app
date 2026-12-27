import SwiftUI

/// Collections home — three horizontal shelves, per Kathryn's sketch:
///   1. My Wish Lists — everything you've saved, one shelf per category
///   2. My Collections — lists you've made to share
///   3. Friends' Collections — collections you follow or co-edit
/// Each shelf ends in a "See all" tile that opens the full browsing feed
/// (CollectionsSectionListView). Individual collection tiles open straight
/// into that one collection (CollectionDetailView).
struct CollectionsView: View {
    @State private var wants: [WantRow] = []
    @State private var lists: [RexList] = []
    /// Oct 18 — categorising from the Collections screen itself, not only
    /// from inside each collection. See CollectionTopicsView.
    @State private var organisingTopics = false
    @State private var followed: [RexList] = []
    @State private var sharedWithMe: [RexList] = []
    /// Dec 27 - collections sent to you by name, as opposed to ones you can
    /// see because they happen to be friends-visible.
    @State private var sentToMe: [RexSentList] = []
    @State private var owners: [String: RexProfileDetail] = [:]
    /// Contents of each collection, keyed by list id — drives the shelf
    /// thumbnails and the "x items" counts.
    @State private var contents: [String: [SavedPost]] = [:]
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var creatingCollection = false
    @State private var searchQuery = ""

    /// The "friends" shelf is followed + collaborating merged — both are
    /// someone else's collection you have access to, just with different
    /// permissions once you're inside it.
    private var friendsLists: [RexList] { followed + sharedWithMe }

    private var trimmedQuery: String { searchQuery.trimmingCharacters(in: .whitespaces).lowercased() }
    private var isSearching: Bool { !trimmedQuery.isEmpty }

    private var filteredWants: [WantRow] {
        guard isSearching else { return wants }
        return wants.filter { ($0.items?.title.lowercased() ?? "").contains(trimmedQuery) }
    }

    /// A collection matches a search if its own name does, or anything
    /// saved inside it does — "search collections" should find the Rex you
    /// tucked away, not just the folder it's in.
    private func filteredLists(_ items: [RexList]) -> [RexList] {
        guard isSearching else { return items }
        return items.filter { list in
            if list.name.lowercased().contains(trimmedQuery) { return true }
            return (contents[list.id] ?? []).contains {
                ($0.recommendations?.items?.title.lowercased() ?? "").contains(trimmedQuery)
            }
        }
    }

    private var wantsByCategory: [(category: RexCategory, items: [WantRow])] {
        var buckets: [RexCategory: [WantRow]] = [:]
        for want in filteredWants {
            let c = RexCategory(rawType: want.items?.type)
            buckets[c, default: []].append(want)
        }
        return rexAllCategories.compactMap { c in
            guard let items = buckets[c], !items.isEmpty else { return nil }
            return (category: c, items: items)
        }
    }

    private var noSearchResults: Bool {
        isSearching && wantsByCategory.isEmpty && filteredLists(lists).isEmpty && filteredLists(friendsLists).isEmpty
    }

    var body: some View {
        ZStack {
            RexColor.background.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: RexSpacing.xl) {
                    header
                    searchField

                    if let errorMessage, wants.isEmpty && lists.isEmpty {
                        errorState(errorMessage)
                    } else if let errorMessage {
                        HStack(spacing: RexSpacing.sm) {
                            Image(systemName: "exclamationmark.triangle")
                            Text(errorMessage)
                            Spacer()
                            Button("Retry") { Task { await load() } }
                                .font(RexFont.text(13, weight: .semibold))
                        }
                        .font(RexFont.text(13))
                        .foregroundStyle(RexColor.destructive)
                    }

                    if isLoading {
                        ForEach(0..<3, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: RexRadius.card)
                                .fill(RexColor.muted)
                                .frame(height: 148)
                        }
                    } else if noSearchResults {
                        empty("No matches", "Nothing in your collections matches \u{201C}\(searchQuery)\u{201D}.")
                    } else {
                        wishListsShelf
                        myCollectionsShelf
                        sentToMeShelf
                        friendsCollectionsShelf

                        if !isSearching && wants.isEmpty && lists.isEmpty && friendsLists.isEmpty {
                            empty("Nothing here yet",
                                  "Save a Rex with the bookmark button, or make your first collection.")
                        }
                    }
                }
                .padding(.bottom, RexSpacing.xxxl)
            }
            .refreshable { await load() }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $creatingCollection) {
            NewCollectionView { _ in Task { await load() } }
        }
        .sheet(isPresented: $organisingTopics) {
            CollectionTopicsView(lists: lists, followed: followed) { Task { await load() } }
        }
        .task { await load() }
    }

    private var searchField: some View {
        HStack(spacing: RexSpacing.sm) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15))
                .foregroundStyle(RexColor.placeholder)
            TextField("Search your collections\u{2026}", text: $searchQuery)
                .font(RexFont.text(15))
                .foregroundStyle(RexColor.foreground)
                .autocorrectionDisabled()
            if !searchQuery.isEmpty {
                Button { searchQuery = "" } label: {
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
        .padding(.horizontal, RexSpacing.page)
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Collections")
                    .font(RexFont.display(32, weight: .semibold))
                    .foregroundStyle(RexColor.foreground)
                Text("Organise and explore your recommendations")
                    .font(RexFont.text(14))
                    .foregroundStyle(RexColor.mutedForeground)
            }
            Spacer()
            Button { creatingCollection = true } label: {
                VStack(spacing: 4) {
                    Image(systemName: "plus.circle.fill").font(.system(size: 26))
                    Text("New").font(RexFont.text(11, weight: .semibold))
                }
                .foregroundStyle(RexColor.primary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, RexSpacing.page)
        .padding(.top, RexSpacing.sm)
    }

    // MARK: - Shelf 1: Wish Lists

    @ViewBuilder
    private var wishListsShelf: some View {
        // Every category with a want already gets its own tile here — there's
        // never a truncated set, so no "see all" tile to reach the rest.
        if !wantsByCategory.isEmpty {
            shelf(title: "Saved Rex", systemImage: "star.fill") {
                ForEach(wantsByCategory, id: \.category) { group in
                    NavigationLink(value: WishListRoute(category: group.category)) {
                        shelfTile(
                            title: headingFor(group.category),
                            count: group.items.count,
                            symbol: group.category.symbol,
                            thumbnails: group.items.prefix(4).compactMap { $0.items?.image_url }
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Shelf 2: My Collections

    /// Oct 12 — "being able to order and title your collections into topic."
    ///
    /// One shelf per topic, in the order you put them, with everything
    /// ungrouped under "My Collections" at the end. A flat shelf was right at
    /// four collections and stops working at twenty: no shape, and the only
    /// way to find one is to remember where you left it.
    ///
    /// Ungrouped goes last rather than first. It is the pile you haven't
    /// sorted yet, and putting it above the headings you deliberately made
    /// would bury them under it.
    private var myCollectionsByTopic: [(topic: String?, lists: [RexList])] {
        // Oct 18 — "I'd like to be able to put friends collections into my
        // topics." A followed collection you have filed joins your shelves;
        // one you haven't stays below under Friends' Collections rather than
        // landing in your unsorted pile, which is yours alone.
        let filedFromFriends = filteredLists(followed).filter {
            !($0.topic ?? "").trimmingCharacters(in: .whitespaces).isEmpty
        }
        let matched = filteredLists(lists) + filedFromFriends
        var byTopic: [String: [RexList]] = [:]
        var ungrouped: [RexList] = []
        for list in matched {
            if let topic = list.topic?.trimmingCharacters(in: .whitespaces), !topic.isEmpty {
                byTopic[topic, default: []].append(list)
            } else {
                ungrouped.append(list)
            }
        }

        // Null sort_order sorts last within a topic — see the migration — so a
        // collection you haven't placed appears at the end rather than in the
        // middle of an order you arranged.
        func ordered(_ group: [RexList]) -> [RexList] {
            group.sorted {
                ($0.sort_order ?? Int.max, $0.name.lowercased())
                    < ($1.sort_order ?? Int.max, $1.name.lowercased())
            }
        }

        // Topics themselves ordered by the lowest position inside them, so
        // moving a collection to the top of a topic moves the topic up too.
        let topics = byTopic.keys.sorted { a, b in
            let aFirst = byTopic[a]?.compactMap(\.sort_order).min() ?? Int.max
            let bFirst = byTopic[b]?.compactMap(\.sort_order).min() ?? Int.max
            return (aFirst, a.lowercased()) < (bFirst, b.lowercased())
        }

        var out: [(String?, [RexList])] = topics.map { ($0, ordered(byTopic[$0] ?? [])) }
        if !ungrouped.isEmpty || !isSearching {
            out.append((nil, ordered(ungrouped)))
        }
        return out.map { (topic: $0.0, lists: $0.1) }
    }

    @ViewBuilder
    private var myCollectionsShelf: some View {
        let groups = myCollectionsByTopic
        // Search should never hide the way to make a new one.
        if !isSearching || groups.contains(where: { !$0.lists.isEmpty }) {
            ForEach(groups, id: \.topic) { group in
                if !group.lists.isEmpty || group.topic == nil {
                    shelf(
                        title: group.topic ?? "My Collections",
                        systemImage: group.topic == nil ? "folder.fill" : "folder",
                        // Only on the first shelf, so the control appears once
                        // rather than against every topic.
                        action: group.topic == nil && lists.count > 1
                            ? ("Organise", { organisingTopics = true })
                            : nil
                    ) {
                        ForEach(group.lists.prefix(8)) { list in
                            NavigationLink(value: CollectionRoute(listId: list.id, name: list.name, isMine: true)) {
                                shelfTile(
                                    title: list.name,
                                    count: (contents[list.id] ?? []).count,
                                    emoji: list.emoji,
                                    locked: list.visibility == "draft",
                                    thumbnails: (contents[list.id] ?? []).compactMap { $0.recommendations?.items?.image_url }
                                )
                            }
                            .buttonStyle(.plain)
                            // The shortcut for moving this one, alongside the
                            // Organise button for doing several.
                            .contextMenu {
                                Button {
                                    organisingTopics = true
                                } label: {
                                    Label("Organise into topics", systemImage: "folder.badge.gearshape")
                                }
                            }
                        }
                        // Only on the ungrouped shelf: a new collection has no
                        // topic yet, so that is where it would land.
                        if !isSearching, group.topic == nil { newCollectionTile }
                        if group.lists.count > 8 { seeAllTile(destination: .mine) }
                    }
                }
            }
        }
    }

    private var newCollectionTile: some View {
        Button { creatingCollection = true } label: {
            VStack(spacing: RexSpacing.sm) {
                Image(systemName: "plus")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(RexColor.primary)
                Text("New").font(RexFont.text(12, weight: .medium)).foregroundStyle(RexColor.mutedForeground)
            }
            .frame(width: 128, height: 128)
            .background(RexColor.card)
            .clipShape(RoundedRectangle(cornerRadius: RexRadius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: RexRadius.card, style: .continuous)
                    .stroke(RexColor.border, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Shelf 3: Sent to you

    /// Dec 27 — collections somebody sent you, as opposed to ones you can
    /// see because they are friends-visible. The difference is that these
    /// were addressed to you, and that is worth its own shelf: a
    /// notification scrolls away, and without this the only route back to
    /// something Phoebe sent is to remember she sent it.
    ///
    /// Above Friends' Collections rather than below, because the pile you
    /// may browse is less urgent than the one handed to you.
    private var sentToMeShelf: some View {
        // A collection sent by someone who then made it friends-visible
        // would otherwise be on this screen twice.
        let alreadyShown = Set(friendsLists.map(\.id)).union(lists.map(\.id))
        let matched = sentToMe.filter { !alreadyShown.contains($0.list.id) }
        return Group {
            if !matched.isEmpty {
                shelf(title: "Sent to you", systemImage: "paperplane.fill") {
                    ForEach(matched.prefix(8)) { sent in
                        NavigationLink(value: CollectionRoute(listId: sent.list.id,
                                                              name: sent.list.name,
                                                              isMine: false)) {
                            shelfTile(
                                title: sent.list.name,
                                count: 0,
                                emoji: sent.list.emoji,
                                authorInitial: String(sent.senderName.prefix(1)).uppercased(),
                                authorName: sent.senderName,
                                thumbnails: []
                            )
                            .overlay(alignment: .topLeading) {
                                // Unopened, marked the way the rest of the
                                // app marks unread rather than with a word.
                                if sent.isUnseen {
                                    Circle()
                                        .fill(RexColor.primary)
                                        .frame(width: 8, height: 8)
                                        .padding(8)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .simultaneousGesture(TapGesture().onEnded {
                            // Marked seen on the way in, so the dot does not
                            // survive having read it. Failure is silent:
                            // a dot that lingers is a smaller problem than
                            // an error over a collection that opened fine.
                            guard sent.isUnseen else { return }
                            Task { try? await RexAPI.shared.markListShareSeen(sent.id) }
                        })
                    }
                }
            }
        }
    }

    // MARK: - Shelf 4: Friends' Collections

    @ViewBuilder
    private var friendsCollectionsShelf: some View {
        // Anything filed into one of your topics is drawn there instead, so
        // it is not on screen twice.
        let matched = filteredLists(friendsLists).filter {
            ($0.topic ?? "").trimmingCharacters(in: .whitespaces).isEmpty
        }
        if !matched.isEmpty {
            shelf(title: "Friends' Collections", systemImage: "person.2.fill") {
                ForEach(matched.prefix(8)) { list in
                    let isMine = sharedWithMe.contains(where: { $0.id == list.id })
                    let owner = list.user_id.flatMap { owners[$0] }
                    NavigationLink(value: CollectionRoute(listId: list.id, name: list.name, isMine: isMine)) {
                        shelfTile(
                            title: list.name,
                            count: (contents[list.id] ?? []).count,
                            emoji: list.emoji,
                            authorInitial: owner.map { ($0.display_name ?? $0.username).prefix(1).uppercased() },
                            // The corner badge alone was just an initial — no
                            // way to tell which friend without tapping in.
                            // "under Friends Collections it should say
                            // who's collection it is."
                            authorName: owner.map { $0.display_name ?? $0.username },
                            thumbnails: (contents[list.id] ?? []).compactMap { $0.recommendations?.items?.image_url }
                        )
                    }
                    .buttonStyle(.plain)
                }
                if matched.count > 8 { seeAllTile(destination: .friends) }
            }
        }
    }

    // MARK: - Shelf scaffolding

    private func shelf<Content: View>(
        title: String,
        systemImage: String,
        action: (label: String, perform: () -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: RexSpacing.sm) {
            HStack(spacing: RexSpacing.sm) {
                Image(systemName: systemImage)
                    .font(.system(size: 13))
                    .foregroundStyle(RexColor.primary)
                Text(title)
                    .font(RexFont.display(19, weight: .semibold))
                    .foregroundStyle(RexColor.foreground)
                if let action {
                    Spacer(minLength: RexSpacing.sm)
                    Button(action: action.perform) {
                        Text(action.label)
                            .font(RexFont.text(13, weight: .semibold))
                            .foregroundStyle(RexColor.primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, RexSpacing.page)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: RexSpacing.md) {
                    content()
                }
                .padding(.horizontal, RexSpacing.page)
            }
        }
    }

    /// One square tile: title, count, and either a 2x2 grid of thumbnails or
    /// an emoji/symbol placeholder when there's nothing to show yet.
    private func shelfTile(
        title: String,
        count: Int,
        emoji: String? = nil,
        symbol: String? = nil,
        locked: Bool = false,
        authorInitial: String? = nil,
        authorName: String? = nil,
        thumbnails: [String]
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                if thumbnails.isEmpty {
                    RoundedRectangle(cornerRadius: RexRadius.card, style: .continuous)
                        .fill(RexColor.badgeBackground)
                        .overlay(
                            Group {
                                if let emoji { Text(emoji).font(.system(size: 30)) }
                                else if let symbol {
                                    Image(systemName: symbol).font(.system(size: 24)).foregroundStyle(RexColor.primary)
                                }
                            }
                        )
                } else {
                    ThumbnailGridView(urls: thumbnails)
                }
                if locked {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(6)
                        .background(.black.opacity(0.45))
                        .clipShape(Circle())
                        .padding(6)
                }
                if let authorInitial {
                    Text(authorInitial)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(RexColor.primaryForeground)
                        .frame(width: 22, height: 22)
                        .background(RexColor.primary)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(RexColor.card, lineWidth: 2))
                        .padding(6)
                }
            }
            .frame(width: 128, height: 128)
            .clipShape(RoundedRectangle(cornerRadius: RexRadius.card, style: .continuous))

            // #127: was lineLimit(1) — a long collection name just cut off
            // mid-word with an ellipsis. Two lines, with a reserved height
            // so 1-line and 2-line titles still line up across the same
            // horizontal shelf.
            Text(title)
                .font(RexFont.text(13, weight: .semibold))
                .foregroundStyle(RexColor.foreground)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(height: 34, alignment: .top)
            Text(authorName.map { "\(count == 1 ? "1 item" : "\(count) items") · \($0)" } ?? (count == 1 ? "1 item" : "\(count) items"))
                .font(RexFont.text(11))
                .foregroundStyle(RexColor.mutedForeground)
                .lineLimit(1)
        }
        .frame(width: 128, alignment: .leading)
    }

    // thumbnailGrid/gridCell moved to ThumbnailGridView.swift (#131) — now
    // shared with Explore's friend-collection cards instead of living only
    // here.

    private func seeAllTile(destination: CollectionsSectionRoute.Section) -> some View {
        NavigationLink(value: CollectionsSectionRoute(section: destination)) {
            VStack(spacing: 6) {
                Image(systemName: "arrow.right")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(RexColor.primary)
                Text("See all").font(RexFont.text(11, weight: .medium)).foregroundStyle(RexColor.mutedForeground)
            }
            .frame(width: 60, height: 128)
            .frame(maxWidth: .infinity)
            .background(RexColor.card)
            .clipShape(RoundedRectangle(cornerRadius: RexRadius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: RexRadius.card, style: .continuous).stroke(RexColor.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    /// Human headings rather than bare category names.
    private func headingFor(_ c: RexCategory) -> String {
        switch c {
        case .place: return "Places to go"
        case .trip: return "Trips to take"
        case .book: return "Books to read"
        case .movie: return "Films to watch"
        case .tv: return "TV to watch"
        case .podcast: return "Podcasts to listen to"
        case .recipe: return "Recipes to cook"
        case .event: return "Events to attend"
        case .other: return "Other"
        case .list: return "Lists"
        }
    }

    private func empty(_ title: String, _ body: String) -> some View {
        VStack(spacing: RexSpacing.sm) {
            Text(title)
                .font(RexFont.display(20, weight: .semibold))
                .foregroundStyle(RexColor.foreground)
            Text(body)
                .font(RexFont.text(14))
                .foregroundStyle(RexColor.mutedForeground)
                .multilineTextAlignment(.center)
        }
        .padding(RexSpacing.xxl)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, RexSpacing.page)
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: RexSpacing.sm) {
            Image(systemName: "exclamationmark.triangle").font(.title).foregroundStyle(RexColor.destructive)
            Text(message).font(RexFont.text(13)).foregroundStyle(RexColor.mutedForeground).multilineTextAlignment(.center)
            Button("Retry") { Task { await load() } }
                .font(RexFont.text(13, weight: .semibold))
                .foregroundStyle(RexColor.primary)
        }
        .padding(RexSpacing.xxl)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, RexSpacing.page)
    }

    private func load() async {
        isLoading = wants.isEmpty && lists.isEmpty
        errorMessage = nil
        do {
            async let w = RexAPI.shared.fetchWants()
            async let l = RexAPI.shared.fetchLists()
            async let f = RexAPI.shared.fetchFollowedLists()
            async let c = RexAPI.shared.fetchCollaboratingLists()
            let (fw, fl, ff, fc) = try await (w, l, f, c)
            wants = fw
            lists = fl
            followed = ff
            sharedWithMe = fc
            // Not in the group above, and not throwing: this table is new,
            // so a build running against a database where the migration has
            // not been applied yet would otherwise lose the whole screen
            // rather than one shelf.
            sentToMe = (try? await RexAPI.shared.fetchListsSentToMe()) ?? []

            // Credit whoever owns the collections you didn't make.
            let ownerIds = Array(Set((ff + fc).compactMap { $0.user_id }))
            if !ownerIds.isEmpty {
                let profiles = (try? await RexAPI.shared.fetchProfiles(ids: ownerIds)) ?? []
                owners = Dictionary(uniqueKeysWithValues: profiles.map { ($0.id, $0) })
            }

            await loadContents(for: fl + ff + fc)
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    /// Fetch every collection's contents at once so the shelf thumbnails and
    /// counts have something to work with.
    private func loadContents(for allLists: [RexList]) async {
        let fetched = await withTaskGroup(of: (String, [SavedPost]).self) { group in
            for list in allLists {
                group.addTask {
                    let rows = (try? await RexAPI.shared.fetchCollectionItems(listId: list.id)) ?? []
                    return (list.id, rows)
                }
            }
            var result: [String: [SavedPost]] = [:]
            for await (id, rows) in group { result[id] = rows }
            return result
        }
        contents = fetched
    }
}
