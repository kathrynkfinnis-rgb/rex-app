import SwiftUI
import UniformTypeIdentifiers

struct CollectionRoute: Hashable, Identifiable {
    let listId: String
    let name: String
    let isMine: Bool

    var id: String { listId }
}

/// One collection, opened up. Yours can be renamed, shared wider, or emptied;
/// someone else's is read-only.
struct CollectionDetailView: View {
    let route: CollectionRoute

    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var emoji: String
    /// Oct 12 — this collection's topic, and everybody's, for the menu.
    @State private var topic: String?
    @State private var allMyLists: [RexList] = []
    @State private var namingTopic = false
    @State private var newTopicDraft = ""
    @State private var visibility: String = "draft"
    @State private var rows: [SavedPost] = []
    /// Oct 13 — "ensure you can click on a collection to review it before you
    /// save it yourself." You could already open somebody's collection and
    /// read it; saving was only ever offered on the tile you came from, so
    /// reviewing it first meant going back to decide. Nil until we know.
    @State private var isSaved: Bool?
    @State private var savingFollow = false
    /// Sept 21 — "build a list view and expanded view on collections (like
    /// we have for trips and lists)". Same @AppStorage key as those, so the
    /// choice carries across all three rather than being three settings.
    @AppStorage(ItineraryViewMode.storageKey) private var compact = false
    /// Oct 18 — "please can we add the view on map toggle like we have in
    /// lists?" Not remembered between visits, for the same reason a list's
    /// isn't: whether you want the map is a question about the collection in
    /// front of you, not a habit.
    @State private var mapped = false
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var renaming = false
    /// One sheet modifier, not two — stacking `.sheet(item:)` and
    /// `.sheet(isPresented:)` on the same view silently drops all but one
    /// of them, which is what made the list page's own import button do
    /// nothing on 5 Sept.
    private enum ActiveSheet: Identifiable {
        case edit(FeedRecommendation)
        case documentImport
        case sendToFriend
        case addRex
        /// Nov 16 — Share joins this rather than bringing a second `.sheet`,
        /// for exactly the reason the note above records.
        case share(SharePayload)
        var id: String {
            switch self {
            case .edit(let rec): return "edit-\(rec.id)"
            case .documentImport: return "documentImport"
            case .sendToFriend: return "sendToFriend"
            case .addRex: return "addRex"
            case .share(let payload): return "share-\(payload.id)"
            }
        }
    }
    @State private var activeSheet: ActiveSheet?
    @State private var draftName = ""
    @State private var draftEmoji = ""
    @State private var confirmingDelete = false
    /// Dec 27 — what to say after a collection goes out. Nil when there is
    /// nothing to say, which is most of the time.
    @State private var sentConfirmation: String?
    @State private var pushedItemId: String?

    /// Sept 8 — collections gained headings and a real order, so they need
    /// the two things trips already have: somewhere to put a heading, and
    /// a way to move something up.
    ///
    /// Chevrons rather than drag, deliberately, and the same choice
    /// TripDetailView made: a card in here is already draggable — that's
    /// how you copy it into another collection — and already carries a
    /// horizontal swipe to remove. A third gesture on the same card would
    /// be fighting the other two for every touch. The drag-and-drop
    /// arranging lives in the importer, where a row is only a row.
    @State private var isArranging = false
    @State private var isMutating = false
    @State private var mutationError: String?
    @State private var renamingSection: String?
    @State private var sectionDraft = ""
    /// Oct 18 — "Profiles should be clickable."
    ///
    /// The card hands the author tap back up rather than pushing itself (the
    /// whole card is one target so it can swipe — see onAuthorTap), and only
    /// the feed was catching it. Everywhere else the name did nothing.
    @State private var authorRoute: UserProfileRoute?
    /// Oct 14 — "I would also like to be able to add a short note alongside
    /// each item on a list." The row being annotated, and what is being typed.
    @State private var notingRow: SavedPost?
    @State private var noteDraft = ""

    /// Rows in stored order, grouped under their headings. Sections come
    /// out in the order they're first encountered rather than
    /// alphabetically, so the arrangement you saved is the one you see.
    private var groups: [(heading: String, rows: [SavedPost])] {
        var order: [String] = []
        var byHeading: [String: [SavedPost]] = [:]
        for row in rows {
            let heading = row.section?.trimmingCharacters(in: .whitespaces) ?? ""
            if byHeading[heading] == nil { order.append(heading) }
            byHeading[heading, default: []].append(row)
        }
        return order.map { ($0, byHeading[$0] ?? []) }
    }

    /// Every topic this person already uses, so moving a collection into one
    /// is a choice rather than a spelling test — two collections under "London"
    /// and "london" would be two topics, and nobody meant that.
    /// The collection's places, as pins. Built from rows already in memory
    /// — a collection is not a recommendation, so there is nothing to fetch
    /// it by, and nothing that needs fetching.
    private var mappablePlaces: [MapPlace] {
        var seen = Set<String>()
        return rows.compactMap { row -> MapPlace? in
            guard let rec = row.recommendations, let item = rec.items,
                  ["place", "event"].contains(item.type),
                  let lat = item.lat, let lng = item.lng,
                  seen.insert(item.id).inserted
            else { return nil }
            return MapPlace(
                id: item.id, title: item.title, subtitle: item.subtitle,
                type: item.type, genre: item.genre, address: item.address,
                lat: lat, lng: lng, image_url: item.image_url,
                recommendations: [MapRecStub(
                    id: rec.id, rating: rec.rating, user_id: rec.user_id,
                    trip_id: nil, profiles: nil
                )]
            )
        }
    }

    private var existingTopics: [String] {
        Array(Set(allMyLists.compactMap {
            $0.topic?.trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty })).sorted { $0.lowercased() < $1.lowercased() }
    }

    private func setTopic(_ value: String?) async {
        do {
            try await RexAPI.shared.setCollectionTopic(id: route.listId, topic: value)
            topic = value
            await loadMyLists()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadMyLists() async {
        allMyLists = (try? await RexAPI.shared.fetchLists()) ?? []
        topic = allMyLists.first { $0.id == route.listId }?.topic
    }

    init(route: CollectionRoute) {
        self.route = route
        _name = State(initialValue: route.name)
        _emoji = State(initialValue: "\u{1F4D2}")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RexSpacing.lg) {
                headerBlock

                // Not while arranging: the compact rows have no move handles,
                // so switching mid-rearrange would take the controls away.
                // Oct 13 — "make collections like lists so you can
                // subcategorise and reorder." They always could, since 8
                // September: it is the arranging mode below. It sat seven
                // items down a ••• menu under the word "headings", which is
                // not the word anybody reaches for, so it may as well not
                // have existed. The feature is fine; this is where it should
                // have been all along, next to the other control that changes
                // how the list is laid out.
                if !rows.isEmpty {
                    HStack(spacing: RexSpacing.sm) {
                        if !isArranging {
                            ItineraryViewToggle(
                                compact: $compact,
                                showsMap: !mappablePlaces.isEmpty,
                                mapped: $mapped
                            )
                        }
                        Spacer(minLength: 0)
                        if route.isMine {
                            Button {
                                withAnimation(.snappy) { isArranging.toggle() }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: isArranging ? "checkmark" : "arrow.up.arrow.down")
                                        .font(.system(size: 12, weight: .semibold))
                                    Text(isArranging ? "Done" : "Arrange")
                                        .font(RexFont.text(13, weight: .semibold))
                                }
                                .padding(.horizontal, RexSpacing.md)
                                .padding(.vertical, 8)
                                .background(isArranging ? RexColor.primary : RexColor.card)
                                .foregroundStyle(isArranging ? RexColor.primaryForeground : RexColor.primary)
                                .clipShape(Capsule())
                                .overlay(
                                    Capsule().stroke(isArranging ? Color.clear : RexColor.border, lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Said once, while arranging, because "tap a heading to name
                // it" is not guessable from a pencil.
                if isArranging {
                    Text("Arrows move things. Tap a heading to name it \u{2014} naming the \u{201C}No heading\u{201D} group is how you make the first one.")
                        .font(RexFont.text(12))
                        .foregroundStyle(RexColor.mutedForeground)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                // A failed refresh shouldn't wipe out what's already on screen —
                // show it as a line above the contents, not instead of them.
                if let errorMessage {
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

                if mapped, !mappablePlaces.isEmpty, !isArranging {
                    // Same section a list uses, handed the pins rather than
                    // an id to go and fetch them with.
                    ListMapSection(suppliedPlaces: mappablePlaces, listName: name)
                } else if isLoading {
                    ForEach(0..<3, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: RexRadius.card)
                            .fill(RexColor.muted)
                            .frame(height: 88)
                    }
                } else if rows.isEmpty && errorMessage == nil {
                    VStack(spacing: RexSpacing.sm) {
                        Text("Nothing in here yet")
                            .font(RexFont.display(20, weight: .semibold))
                            .foregroundStyle(RexColor.foreground)
                        Text(route.isMine
                             ? "Add one of your own, import a document, or long-press any Rex in your feed."
                             : "Nothing's been added to this one yet.")
                            .font(RexFont.text(14))
                            .foregroundStyle(RexColor.mutedForeground)
                            .multilineTextAlignment(.center)
                        if route.isMine {
                            Button { activeSheet = .addRex } label: {
                                Text("Add a Rex").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(RexPrimaryButtonStyle())
                            .padding(.top, RexSpacing.sm)
                        }
                    }
                    .padding(RexSpacing.xxl)
                    .frame(maxWidth: .infinity)
                } else {
                    if let mutationError {
                        Text(mutationError)
                            .font(RexFont.text(12))
                            .foregroundStyle(RexColor.destructive)
                    }
                    ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                      VStack(alignment: .leading, spacing: RexSpacing.md) {
                        if !group.heading.isEmpty || isArranging {
                            HStack(spacing: RexSpacing.sm) {
                                Text(group.heading.isEmpty ? "No heading" : group.heading)
                                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                                    .foregroundStyle(group.heading.isEmpty ? RexColor.mutedForeground : RexColor.foreground)
                                if isArranging {
                                    // Naming the "No heading" group is also
                                    // how you create the first one — there's
                                    // no separate "add a heading" step,
                                    // because there's nothing to add it to
                                    // until something sits under it.
                                    Button {
                                        renamingSection = group.heading
                                        sectionDraft = group.heading
                                    } label: {
                                        Image(systemName: "pencil")
                                            .font(.system(size: 12))
                                            .foregroundStyle(RexColor.mutedForeground)
                                            .frame(minWidth: 44, minHeight: 44)
                                            .contentShape(Rectangle())
                                    }
                                }
                                Spacer()
                            }
                            .padding(.top, RexSpacing.xs)
                        }
                        ForEach(Array(group.rows.enumerated()), id: \.element.id) { index, row in
                            collectionItemRow(index: index, row: row)
                        }
                      }
                    }
                }
            }
            .padding(.horizontal, RexSpacing.page)
            .padding(.bottom, RexSpacing.xxxl)
        }
        .background(RexColor.background.ignoresSafeArea())
        .navigationTitle(name)
        // Scoped to this screen with navigationDestination(item:) rather
        // than registering UserProfileRoute on the whole stack, which an
        // ancestor may already have claimed.
        .navigationDestination(item: $authorRoute) { UserProfileView(route: $0) }
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $pushedItemId) { ItemDetailView(itemId: $0) }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .edit(let rec):
                EditRexView(
                    rec: rec,
                    onSaved: { Task { await load() } },
                    onDeleted: { Task { await load() } }
                )
            case .sendToFriend:
                SendCollectionSheet(listId: route.listId, listName: name) { count in
                    sentConfirmation = count == 1 ? "Sent" : "Sent to \(count) friends"
                }
            case .documentImport:
                // Sept 8 — "make sure we can upload a doc straight to a
                // collection, [with] the same import style that we have
                // just built for trips and lists". Same two screens a trip
                // or a list import goes through — paste, then review each
                // row and fix whatever the extraction got wrong — with the
                // destination already decided, since you're standing in it.
                ListsImportView(
                    onDone: { Task { await load() } },
                    intoCollection: (id: route.id, name: name)
                )
            case .addRex:
                CollectionAddRexSheet(
                    listId: route.id,
                    collectionName: name,
                    existingIds: Set(rows.map { $0.recommendation_id }),
                    startingSortOrder: (rows.compactMap { $0.sort_order }.max() ?? -1) + 1,
                    onAdded: { Task { await load() } }
                )
            case .share(let payload):
                RexActivitySheet(payload: payload)
            }
        }
        .toolbar {
            // Someone else's collection: the decision you came here to make,
            // next to the menu rather than buried in it. Your own has no such
            // button, because following your own collection is meaningless.
            if !route.isMine, let isSaved {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await toggleFollow(currently: isSaved) }
                    } label: {
                        if savingFollow {
                            ProgressView().controlSize(.small)
                        } else {
                            Label(isSaved ? "Saved" : "Save", systemImage: isSaved ? "bookmark.fill" : "bookmark")
                                .font(RexFont.text(14, weight: .semibold))
                                .labelStyle(.titleAndIcon)
                        }
                    }
                    .disabled(savingFollow)
                }
            }
            // Shown for any collection, not just your own — there's no
            // public web page for a collection yet (task #108), so this is
            // a text summary rather than a link, but sharing a friend's
            // list is just as reasonable as sharing your own.
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if route.isMine {
                        Button { startRename() } label: { Label("Rename", systemImage: "pencil") }

                        Button { activeSheet = .addRex } label: {
                            Label("Add a Rex", systemImage: "plus")
                        }

                        // Dec 27 — sending it to one named person, which
                        // the visibility enum and the iOS share sheet
                        // between them could not do: one is a standing
                        // rule about who may look, the other leaves Rex
                        // with a link. Only on your own collections —
                        // sending somebody else's is not yours to do.
                        Button { activeSheet = .sendToFriend } label: {
                            Label("Send to a friend", systemImage: "paperplane")
                        }

                        Button { activeSheet = .documentImport } label: {
                            Label("Import from doc", systemImage: "doc.text")
                        }

                        Button {
                            withAnimation(.snappy) { isArranging.toggle() }
                        } label: {
                            Label(isArranging ? "Done arranging" : "Sections & order",
                                  systemImage: isArranging ? "checkmark" : "arrow.up.arrow.down")
                        }

                        Menu("Who can see it") {
                            visibilityButton("draft", "Only me", "lock")
                            visibilityButton("friends", "Friends", "person.2")
                            visibilityButton("public", "Anyone on Rex", "globe")
                        }

                        // Oct 12 — "being able to order and title your
                        // collections into topic." The topics you already have
                        // are offered first, because almost every move is into
                        // one that exists; typing a new one is the rarer case
                        // and sits at the bottom.
                        Menu("Topic") {
                            ForEach(existingTopics, id: \.self) { existing in
                                Button {
                                    Task { await setTopic(existing) }
                                } label: {
                                    Label(existing, systemImage: topic == existing ? "checkmark" : "folder")
                                }
                            }
                            if topic != nil {
                                Button {
                                    Task { await setTopic(nil) }
                                } label: {
                                    Label("No topic", systemImage: "folder.badge.minus")
                                }
                            }
                            Button {
                                newTopicDraft = ""
                                namingTopic = true
                            } label: {
                                Label("New topic\u{2026}", systemImage: "plus")
                            }
                        }
                    }

                    if let shareURL {
                        // Not RexShareButton: this is inside the "…" Menu,
                        // and a sheet attached to a menu item never presents
                        // because tapping it dismisses the menu first. See
                        // RexShare. The sheet goes on the view body instead.
                        Button {
                            Task {
                                activeSheet = .share(await RexShare.payload(
                                    kind: "list", targetId: route.listId,
                                    fallbackURL: shareURL, message: shareText
                                ))
                            }
                        } label: {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                    } else {
                        ShareLink(item: shareText) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                    }

                    if route.isMine {
                        Button(role: .destructive) { confirmingDelete = true } label: {
                            Label("Delete collection", systemImage: "trash")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .alert("Note", isPresented: Binding(
            get: { notingRow != nil },
            set: { if !$0 { notingRow = nil } }
        )) {
            TextField("Get the crab sandwich\u{2026}", text: $noteDraft)
            Button("Cancel", role: .cancel) { notingRow = nil }
            Button("Save") { Task { await saveItemNote() } }
        } message: {
            Text("A short note beside this one on the list \u{2014} what to do about it, not what you thought of it.")
        }
        .alert("Heading", isPresented: Binding(
            get: { renamingSection != nil },
            set: { if !$0 { renamingSection = nil } }
        )) {
            TextField("Heading", text: $sectionDraft)
            Button("Cancel", role: .cancel) { renamingSection = nil }
            Button("Save") { Task { await renameSection() } }
        } message: {
            Text("Applies to everything under this heading. Leave it empty to remove it.")
        }
        // Dec 27 — an alert rather than a toast because this screen has no
        // toast and three alerts; one more of what is already here beats a
        // new mechanism for one message.
        .alert(sentConfirmation ?? "Sent", isPresented: Binding(
            get: { sentConfirmation != nil },
            set: { if !$0 { sentConfirmation = nil } }
        )) {
            Button("OK", role: .cancel) { sentConfirmation = nil }
        } message: {
            Text("They'll see it as you edit it \u{2014} it's your collection, not a copy.")
        }
        .alert("Rename collection", isPresented: $renaming) {
            TextField("Name", text: $draftName)
            TextField("Emoji", text: $draftEmoji)
            Button("Cancel", role: .cancel) {}
            Button("Save") { Task { await saveName() } }
        }
        .alert("Delete \u{201C}\(name)\u{201D}?", isPresented: $confirmingDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { Task { await deleteCollection() } }
        } message: {
            Text("The Rex themselves stay put — only the collection goes.")
        }
        .refreshable { await load() }
        .task { await load() }
        .task { await loadMyLists() }
        .alert("New topic", isPresented: $namingTopic) {
            TextField("Topic", text: $newTopicDraft)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let name = newTopicDraft.trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty else { return }
                Task { await setTopic(name) }
            }
        } message: {
            Text("A heading to group this collection under \u{2014} \u{201C}London\u{201D}, \u{201C}Baby\u{201D}, \u{201C}To read\u{201D}.")
        }
    }

    /// Oct 13 — the rebrand's header, the same shape the item pages use.
    ///
    /// A collection has no cover art of its own, so the card resting on the
    /// band carries what it does have: the first few things inside it. That is
    /// also the most useful thing it could show — what a collection is for is
    /// what is in it.
    ///
    /// The band bleeds past the page's own padding, which is what the negative
    /// horizontal padding is doing. Everything under it keeps the margin.
    private var headerBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topTrailing) {
                RexBannerBand(category: .list)
                collectionArtwork
                    .frame(width: RexHeaderMetrics.thumbWidth, height: RexHeaderMetrics.thumbHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .shadow(color: Color.black.opacity(0.28), radius: 13, x: 0, y: 8)
                    .padding(.trailing, RexHeaderMetrics.thumbTrailing)
                    .padding(.top, RexHeaderMetrics.thumbTop)
            }
            .frame(height: RexHeaderMetrics.bandHeight, alignment: .top)
            .padding(.horizontal, -RexSpacing.page)

            VStack(alignment: .leading, spacing: 0) {
                RexCategoryPill(category: .list)

                // The topic sits above the name: it is the shelf this is
                // filed on, and reading "Books to read / Winter list" top to
                // bottom is how somebody would say it out loud.
                if let topic, !topic.isEmpty {
                    Text(topic.uppercased())
                        .font(RexFont.text(11, weight: .bold))
                        .tracking(0.9)
                        .foregroundStyle(RexColor.mutedForeground)
                        .padding(.top, 14)
                }

                Text(name)
                    .font(RexFont.display(name.count < 18 ? 38 : name.count < 30 ? 32 : 28))
                    .foregroundStyle(RexColor.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, topic?.isEmpty == false ? 5 : 12)

                Text("\(rows.count) \(rows.count == 1 ? "Rex" : "Rex") \u{00B7} \(visibilityLabel)")
                    .font(RexFont.editorial(21))
                    .foregroundStyle(RexColor.primary)
                    .padding(.top, 7)
            }
            .padding(.top, 10)
        }
    }

    /// The first few things inside, or the emoji when there is nothing to show
    /// yet. ThumbnailGridView is the same 2x2 the Collections tab and Explore
    /// already use, so a collection looks like itself wherever you meet it.
    @ViewBuilder
    private var collectionArtwork: some View {
        let urls = rows.compactMap { $0.recommendations?.items?.image_url }.prefix(4)
        if urls.isEmpty {
            ZStack {
                RexColor.badgeBackground
                Text(emoji).font(.system(size: 40))
            }
        } else {
            ThumbnailGridView(urls: Array(urls))
        }
    }

    /// Oct 5 — "I just tried to share a collection, and it's just the list of
    /// places truncated."
    ///
    /// It was: there was no public page for a collection, so the share pasted
    /// the first twelve titles and "...and 9 more" — nothing to open, nothing
    /// to preview, and no way in for someone without the app. /c/<id> exists
    /// now, so this is a link like every other share.
    private var shareURL: URL? {
        RexShareLink.collectionURL(listId: route.listId)
    }

    private var shareText: String {
        let count = rows.count
        let lead = "\(emoji) \(name) \u{2014} \(count) \(count == 1 ? "thing" : "things") on Rex"
        return RexShareLink.message(lead, url: shareURL)
    }

    private var visibilityLabel: String {
        switch visibility {
        case "public": return "Anyone on Rex"
        case "friends": return "Friends"
        default: return "Only me"
        }
    }

    private func visibilityButton(_ value: String, _ label: String, _ symbol: String) -> some View {
        Button {
            Task { await setVisibility(value) }
        } label: {
            Label(visibility == value ? "\(label) \u{2713}" : label, systemImage: symbol)
        }
    }

    /// One row of a collection: the arrange handles, the note, and the card
    /// itself inside its swipe-to-remove wrapper.
    ///
    /// Nov 17 — lifted out of the ForEach that used to hold it inline. The
    /// body had grown to 122 lines and adding the share fix tipped it over
    /// the type-checker's budget: "the compiler is unable to type-check this
    /// expression in reasonable time". It built on Xcode 27 and failed on the
    /// 26.6 that CI runs, which is the kind of difference that only shows up
    /// once somebody else builds it. Nothing about the view changed; a
    /// function signature is a place for Swift to stop inferring.
    @ViewBuilder
    private func collectionItemRow(index: Int, row: SavedPost) -> some View {
        if let rec = row.recommendations {
            if isArranging {
                HStack(spacing: RexSpacing.lg) {
                    Button {
                        Task { await move(row, by: -1) }
                    } label: {
                        // Nov 22 — these take their 14pt from the HStack
                        // below, so the glyph is the whole target. Reordering
                        // a collection means hitting them repeatedly, which
                        // is the worst case for a small one.
                        Image(systemName: "chevron.up")
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .disabled(isMutating || rows.first?.id == row.id)
                    Button {
                        Task { await move(row, by: 1) }
                    } label: {
                        Image(systemName: "chevron.down")
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .disabled(isMutating || rows.last?.id == row.id)
                    Spacer()
                    Text(rec.items?.title ?? "Untitled")
                        .font(RexFont.text(13, weight: .medium))
                        .foregroundStyle(RexColor.mutedForeground)
                        .lineLimit(1)
                }
                .font(.system(size: 14))
                .foregroundStyle(RexColor.mutedForeground)
                .padding(.horizontal, RexSpacing.sm)
                .padding(.top, index == 0 ? 0 : RexSpacing.sm)
            }
            // Oct 14 — the note sits under the thing it is
            // about, in the editorial face, because it is
            // somebody speaking rather than a label. Shown to
            // everyone who can see the collection: a note
            // saying "get the crab sandwich" is most of why
            // you would share the list at all.
            if let itemNote = row.note, !itemNote.isEmpty {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "text.bubble")
                        .font(.system(size: 11))
                        .foregroundStyle(RexColor.primary)
                        .padding(.top, 3)
                    Text(itemNote)
                        .font(RexFont.editorial(18))
                        .foregroundStyle(RexColor.foreground.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, RexSpacing.sm)
                .padding(.top, 2)
            }
            SwipeToRemove(
                label: "Remove",
                systemImage: "minus.circle",
                onTap: { pushedItemId = rec.item_id },
                action: {
                    guard route.isMine else { return }
                    await remove(rec.id)
                }
            ) {
                if compact && !isArranging {
                    CompactItemRow(rec: rec)
                } else {
                RecommendationCardView(rec: rec, onAuthorTap: { id, name in
                    authorRoute = UserProfileRoute(userId: id, name: name)
                })
                    // Drag a card out to drop it into another
                    // collection. Dropping copies — a Rex can
                    // live in several lists.
                    .draggable(rec.id) {
                        dragPreview(rec)
                    }
                    .contextMenu {
                        // Sept 7 — "if I open my own collection
                        // I can't update the location, so some
                        // don't appear on the map". A card in a
                        // collection had no way into the editor
                        // at all; a wrong address could only be
                        // fixed by finding the Rex somewhere
                        // else. Only your own Rex — a
                        // collection can hold other people's.
                        if rec.user_id == RexAPI.shared.currentUserId {
                            Button {
                                activeSheet = .edit(rec)
                            } label: {
                                Label("Edit", systemImage: "pencil")
                            }
                        }
                        if route.isMine {
                            Button {
                                notingRow = row
                                noteDraft = row.note ?? ""
                            } label: {
                                Label(
                                    (row.note ?? "").isEmpty ? "Add a note" : "Edit the note",
                                    systemImage: "text.bubble"
                                )
                            }
                            Button(role: .destructive) {
                                Task { await remove(rec.id) }
                            } label: {
                                Label("Remove from collection", systemImage: "minus.circle")
                            }
                        }
                    }
                    // The same affordance the feed and profile
                    // use, so it's discoverable without
                    // knowing to long-press.
                    .overlay(alignment: .topTrailing) {
                        if rec.user_id == RexAPI.shared.currentUserId {
                            Button {
                                activeSheet = .edit(rec)
                            } label: {
                                Image(systemName: "pencil")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(RexColor.mutedForeground)
                                    .padding(8)
                                    .background(RexColor.card)
                                    .clipShape(Circle())
                                    .overlay(Circle().stroke(RexColor.border, lineWidth: 1))
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .padding(2)
                        }
                    }
                }
            }
        }
    }

    private func dragPreview(_ rec: FeedRecommendation) -> some View {
        HStack(spacing: RexSpacing.sm) {
            Image(systemName: RexCategory(rawType: rec.items?.type).symbol)
                .foregroundStyle(RexColor.primary)
            Text(rec.items?.title ?? "Rex")
                .font(RexFont.text(14, weight: .medium))
                .lineLimit(1)
        }
        .padding(RexSpacing.sm)
        .background(RexColor.card)
        .clipShape(RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous))
    }

    // MARK: - Actions

    private func startRename() {
        draftName = name
        draftEmoji = emoji
        renaming = true
    }

    private func saveName() async {
        let trimmed = draftName.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        let newEmoji = draftEmoji.trimmingCharacters(in: .whitespaces)
        do {
            try await RexAPI.shared.renameCollection(id: route.listId, name: trimmed, emoji: newEmoji)
            name = trimmed
            if !newEmoji.isEmpty { emoji = newEmoji }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func setVisibility(_ value: String) async {
        let previous = visibility
        visibility = value
        do {
            try await RexAPI.shared.setCollectionVisibility(id: route.listId, visibility: value)
        } catch {
            visibility = previous
            errorMessage = error.localizedDescription
        }
    }

    /// Moves one row one place through the collection's flat order,
    /// crossing a heading boundary if that's where the next slot is —
    /// which is also how you move something into a heading, without a
    /// separate "change section" control for it.
    private func move(_ row: SavedPost, by direction: Int) async {
        guard let from = rows.firstIndex(where: { $0.id == row.id }) else { return }
        let to = from + direction
        guard rows.indices.contains(to) else { return }

        var reordered = rows
        let moved = reordered.remove(at: from)
        // Crossing into the neighbour's group takes its heading; staying
        // put keeps your own.
        let neighbourSection = rows[to].section
        var landed = moved
        if neighbourSection != moved.section { landed.section = neighbourSection }
        reordered.insert(landed, at: to)
        for index in reordered.indices { reordered[index].sort_order = index }

        let previous = rows
        withAnimation(.snappy) { rows = reordered }
        isMutating = true
        mutationError = nil
        do {
            try await RexAPI.shared.setCollectionOrder(
                reordered.map { (savedPostId: $0.id, section: $0.section, sortOrder: $0.sort_order ?? 0) }
            )
        } catch {
            // Put it back rather than showing an order that isn't saved.
            rows = previous
            mutationError = error.localizedDescription
        }
        isMutating = false
    }

    /// Oct 14 — writes the note, and puts it on screen without a reload: the
    /// row is already in hand and refetching the whole collection to show six
    /// words is a lot of work for a small change.
    private func saveItemNote() async {
        guard let target = notingRow else { return }
        let text = noteDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        notingRow = nil
        isMutating = true
        mutationError = nil
        do {
            try await RexAPI.shared.setCollectionItemNote(savedPostId: target.id, note: text)
            if let index = rows.firstIndex(where: { $0.id == target.id }) {
                rows[index].note = text.isEmpty ? nil : text
            }
        } catch {
            mutationError = error.localizedDescription
        }
        isMutating = false
    }

    private func renameSection() async {
        guard let renamingSection else { return }
        let to = sectionDraft.trimmingCharacters(in: .whitespaces)
        self.renamingSection = nil
        isMutating = true
        mutationError = nil
        do {
            try await RexAPI.shared.renameCollectionSection(
                listId: route.id, from: renamingSection, to: to
            )
            await load()
        } catch {
            mutationError = error.localizedDescription
        }
        isMutating = false
    }

    private func remove(_ recommendationId: String) async {
        rows.removeAll { $0.recommendations?.id == recommendationId }
        try? await RexAPI.shared.removeFromCollection(recommendationId: recommendationId, listId: route.listId)
    }

    private func deleteCollection() async {
        do {
            try await RexAPI.shared.deleteCollection(id: route.listId)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Saving is the whole point of the button, so it reads as done the
    /// instant it is tapped and only goes back if the write fails — a
    /// bookmark that waits on a round trip feels broken on a slow train.
    private func toggleFollow(currently saved: Bool) async {
        savingFollow = true
        isSaved = !saved
        do {
            if saved {
                try await RexAPI.shared.unfollowList(listId: route.listId)
            } else {
                try await RexAPI.shared.followList(listId: route.listId)
            }
        } catch {
            isSaved = saved
            errorMessage = error.localizedDescription
        }
        savingFollow = false
    }

    private func load() async {
        isLoading = rows.isEmpty
        errorMessage = nil
        do {
            rows = try await RexAPI.shared.fetchCollectionItems(listId: route.listId)
            if !route.isMine {
                let followed = (try? await RexAPI.shared.fetchFollowedLists()) ?? []
                isSaved = followed.contains { $0.id == route.listId }
            }
            // The list's own name/emoji can have changed on another device.
            if let mine = try? await RexAPI.shared.fetchLists(),
               let match = mine.first(where: { $0.id == route.listId }) {
                name = match.name
                emoji = match.emoji ?? "\u{1F4D2}"
                visibility = match.visibility ?? "draft"
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}
