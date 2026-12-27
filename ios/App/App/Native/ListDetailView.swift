import SwiftUI

/// Route marker so a List card can navigate to its own page rather than the
/// generic item screen — mirrors TripRoute exactly. Addressed by the list's
/// own *recommendation* id, since that's what an item's list_id points at.
struct ListRoute: Hashable, Identifiable {
    let recommendationId: String
    let title: String

    var id: String { recommendationId }
}

/// A List's own page: every item, grouped under its optional heading, in
/// the order it was added. Mirrors TripDetailView, with one addition that
/// Trip doesn't have — each item stays editable indefinitely (not just
/// during the original import review), and its "show on feed" visibility
/// can be flipped here too.
///
/// Aug 28 — "editing the heading doesn't work" and "I want to add a heading
/// between cards two and three ... but I can't" were both this: a List only
/// ever got TripStopsBuilderView's up-front builder, never #122's
/// after-the-fact editing tools (rename heading, reorder, add mid-list)
/// TripDetailView got at the same time. Ported over, same shapes.
struct ListDetailView: View {
    let route: ListRoute

    @State private var items: [FeedRecommendation] = []
    /// Oct 18 — "Profiles should be clickable."
    ///
    /// The card hands the author tap back up rather than pushing itself (the
    /// whole card is one target so it can swipe — see onAuthorTap), and only
    /// the feed was catching it. Everywhere else the name did nothing.
    @State private var authorRoute: UserProfileRoute?
    @State private var isLoading = true
    @State private var errorMessage: String?
    /// Sept 9 — one sheet modifier, not several. Stacking `.sheet`
    /// modifiers on the same view silently drops all but one of them; see
    /// FeedView.ActiveSheet.
    private enum ActiveSheet: Identifiable {
        case addItem
        case edit(FeedRecommendation)
        case editNotes
        var id: String {
            switch self {
            case .addItem: return "addItem"
            case .edit(let rec): return "edit-\(rec.id)"
            case .editNotes: return "editNotes"
            }
        }
    }
    /// Sept 10 — the list's free-text Notes (RexAPI.fetchLongNote).
    @State private var longNote = ""
    @State private var activeSheet: ActiveSheet?

    @State private var isOwner = false
    /// Sept 18 — "need to be able to save lists as drafts". A draft is a
    /// list with no published_at: yours to build up, invisible to everyone
    /// else, until you publish it from the banner below.
    @State private var isDraft = false
    @State private var isPublishing = false
    /// Nov 6 — the other direction. See the toolbar menu.
    @State private var confirmingUnpost = false
    @State private var isUnposting = false
    @State private var publishError: String?
    @State private var isEditing = false
    /// Sept 14 — the list's own row, for opening it in the input form.
    @State private var listRec: FeedRecommendation?
    @State private var showingListEditor = false
    /// Sept 10 — expanded (full cards) or compact (the edit view's rows).
    /// Shared with TripDetailView; see ItineraryCompactViews.
    @AppStorage(ItineraryViewMode.storageKey) private var compact = false
    /// Oct 14 — "for a list of places, can we have a map view?" State rather
    /// than AppStorage: see the note on ItineraryViewToggle.
    @State private var mapped = false
    /// Oct 14 — "users should be able to show Lists as full titles if it's
    /// more of a 'to do' list format rather than a list of Rexes." Stored on
    /// the list, not the device: everyone reading it is reading the same list.
    @State private var fullTitles = false
    @State private var isSettingTitles = false
    @State private var isMutating = false
    @State private var mutationError: String?
    @State private var renamingHeading: String?
    @State private var renameDraft = ""
    @State private var addItemSection = ""
    /// Aug 29 — "Phoebe's list has adopted the subtitle of a draft trip and
    /// she can't edit it": a list's underlying item can carry a subtitle
    /// (shown right under the title on its feed card, same as any other
    /// category), but nothing anywhere ever gave a List its own field to set
    /// or clear one — see AddRexView.resetDraftFields for how a stale one
    /// gets there in the first place. This is that missing field.
    @State private var listItemId: String?
    @State private var subtitle = ""
    @State private var editingSubtitle = false
    @State private var subtitleDraft = ""

    /// Whether a map is worth offering: at least one place or event on the
    /// list. A list of books has nowhere to put a pin.
    private var hasMappableItems: Bool {
        items.contains { ["place", "event"].contains($0.items?.type ?? "") }
    }

    /// Items grouped by heading, preserving the order both groups and items
    /// first appear in — same rule TripDetailView's groups already follow.
    private var groups: [(heading: String, items: [FeedRecommendation])] {
        var result: [(heading: String, items: [FeedRecommendation])] = []
        for item in items {
            let heading = (item.list_section ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if let idx = result.firstIndex(where: { $0.heading.caseInsensitiveCompare(heading) == .orderedSame }) {
                result[idx].items.append(item)
            } else {
                result.append((heading: heading, items: [item]))
            }
        }
        return result
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header

                if !items.isEmpty {
                    ItineraryViewToggle(compact: $compact, showsMap: hasMappableItems, mapped: $mapped)
                }

                if mapped, !items.isEmpty, !isEditing {
                    ListMapSection(
                        listRecommendationId: route.recommendationId,
                        listName: route.title
                    )
                } else if isLoading {
                    ForEach(0..<3, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 16).fill(RexColor.muted).frame(height: 90)
                    }
                } else if let errorMessage {
                    errorState(errorMessage)
                } else if items.isEmpty && !longNote.isEmpty {
                    // A list that's all notes — the Notes section below is
                    // the content, so no "nothing here" box above it.
                    EmptyView()
                } else if items.isEmpty {
                    Text("Nothing on this list yet.")
                        .font(.footnote)
                        .foregroundStyle(RexColor.mutedForeground)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                        .background(RexColor.card)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                    if isEditing {
                        addItemButton(heading: "")
                    }
                } else {
                    if let mutationError {
                        Text(mutationError)
                            .font(RexFont.text(12))
                            .foregroundStyle(RexColor.destructive)
                    }
                    ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                        VStack(alignment: .leading, spacing: 8) {
                            if compact && !isEditing {
                                if !group.heading.isEmpty { CompactHeadingRow(text: group.heading) }
                            } else if !group.heading.isEmpty || isEditing {
                                HStack(spacing: RexSpacing.sm) {
                                    Text(group.heading.isEmpty ? "No heading" : group.heading)
                                        .font(.system(size: 18, weight: .semibold, design: .rounded))
                                        .foregroundStyle(group.heading.isEmpty ? RexColor.mutedForeground : RexColor.foreground)
                                        .padding(.top, 4)
                                    if isEditing {
                                        Button {
                                            renamingHeading = group.heading
                                            renameDraft = group.heading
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
                            }
                            ForEach(Array(group.items.enumerated()), id: \.element.id) { index, item in
                                VStack(alignment: .leading, spacing: 4) {
                                    if isEditing {
                                        HStack(spacing: RexSpacing.lg) {
                                            Button {
                                                Task { await moveItem(item, in: group, direction: -1) }
                                            } label: {
                                                Image(systemName: "chevron.up")
                                            }
                                            .disabled(isMutating || index == 0)
                                            Button {
                                                Task { await moveItem(item, in: group, direction: 1) }
                                            } label: {
                                                Image(systemName: "chevron.down")
                                            }
                                            .disabled(isMutating || index == group.items.count - 1)
                                            Spacer()
                                            Button(role: .destructive) {
                                                Task { await removeItem(item) }
                                            } label: {
                                                Image(systemName: "trash")
                                            }
                                            .disabled(isMutating)
                                        }
                                        .font(.system(size: 14))
                                        .foregroundStyle(RexColor.mutedForeground)
                                        .padding(.horizontal, RexSpacing.sm)
                                    }
                                    itemRow(item)
                                }
                            }
                            if isEditing {
                                addItemButton(heading: group.heading)
                            }
                        }
                    }
                }

                if !isLoading, errorMessage == nil, !longNote.isEmpty || isOwner {
                    notesSection
                }

                // Sept 14 — "I currently can't comment on someone else's
                // list". A list's (and a trip's) own page had no likes or
                // comments anywhere, and the comment icon on its feed card
                // opens this page — so there was no way to reply at all. The
                // same block every other Rex's page carries.
                if !isLoading, errorMessage == nil {
                    VStack(alignment: .leading, spacing: RexSpacing.sm) {
                        Text("Comments")
                            .font(.system(size: 18, weight: .semibold, design: .rounded))
                            .foregroundStyle(RexColor.foreground)
                        LikesCommentsView(recommendationId: route.recommendationId)
                    }
                    .padding(RexSpacing.cardPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RexColor.card)
                    .clipShape(RoundedRectangle(cornerRadius: RexRadius.card, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: RexRadius.card, style: .continuous)
                            .stroke(RexColor.border, lineWidth: 1)
                    )
                    .padding(.top, RexSpacing.sm)
                }
            }
            .padding(12)
        }
        .background(RexColor.background.ignoresSafeArea())
        .navigationTitle("List")
        // Scoped to this screen with navigationDestination(item:) rather
        // than registering UserProfileRoute on the whole stack, which an
        // ancestor may already have claimed.
        .navigationDestination(item: $authorRoute) { UserProfileView(route: $0) }
        .navigationBarTitleDisplayMode(.inline)
        .rexDismissableKeyboard()
        .toolbar {
            if isOwner {
                // Sept 5 — "a dedicated 'add a Rex' button inside a list".
                // Adding an item used to mean entering Edit mode first and
                // finding the inline button under a heading; this is the
                // same action, always one tap away.
                ToolbarItem(placement: .topBarTrailing) {
                    // Sept 15 — "When you add an item after the list has been
                    // published it should be the same format as when you are
                    // adding it for the first time ie take you back to the
                    // original page where you can add product link etc"
                    // (Phoebe). It opened the old add-a-stop sheet, which has
                    // no product link and no thumbnail. It opens the list's
                    // own form now, same as Edit — "Add an item" is right there.
                    Button {
                        showingListEditor = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .disabled(listRec == nil)
                    .accessibilityLabel("Add an item")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    // Sept 14 — "the two edit buttons take you to different
                    // pages, they should be the same". This one toggled an
                    // in-place editor; the "…" on the list's feed card opened
                    // the single-Rex editor. Both open the list in the form
                    // it was made in now — headings, drag to reorder, add and
                    // remove items, notes — the same way a trip's Edit does.
                    Button("Edit") { showingListEditor = true }
                        .disabled(listRec == nil)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    // Oct 14 — what kind of list this is. Only its author can
                    // answer that, and the answer travels with the list.
                    Menu {
                        Button {
                            Task { await setFullTitles(!fullTitles) }
                        } label: {
                            Label(
                                fullTitles ? "Shorten long titles" : "Show full titles",
                                systemImage: fullTitles ? "text.alignleft" : "text.justify"
                            )
                        }
                        .disabled(isSettingTitles)

                        // Nov 6 — "(and list as well?)". Same place and same
                        // wording as the trip screen's, and hidden once the
                        // list is a draft: the Publish banner at the foot of
                        // the screen covers that direction.
                        if !isDraft {
                            Button {
                                confirmingUnpost = true
                            } label: {
                                Label("Move to drafts", systemImage: "tray.and.arrow.down")
                            }
                            .disabled(isUnposting || listRec == nil)
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
        .task { await load() }
        .confirmationDialog(
            "Move this list back to drafts?",
            isPresented: $confirmingUnpost,
            titleVisibility: .visible
        ) {
            Button("Move to drafts") { Task { await moveToDrafts() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "It comes off the feed and only you will see it. "
                + "Every item, note and heading is kept — "
                + "publish the list again from here whenever you're ready."
            )
        }
        .fullScreenCover(isPresented: $showingListEditor) {
            if let listRec {
                ListEditorLoader(list: listRec) {
                    showingListEditor = false
                    Task { await load() }
                }
            }
        }
        .alert("Rename heading", isPresented: Binding(
            get: { renamingHeading != nil },
            set: { if !$0 { renamingHeading = nil } }
        )) {
            TextField("Heading", text: $renameDraft)
            Button("Cancel", role: .cancel) { renamingHeading = nil }
            Button("Save") { Task { await renameHeading() } }
        } message: {
            Text("Applies to every item under this heading.")
        }
        .alert("Edit subtitle", isPresented: $editingSubtitle) {
            TextField("Subtitle", text: $subtitleDraft)
            Button("Cancel", role: .cancel) {}
            Button("Save") { Task { await saveSubtitle() } }
        } message: {
            Text("Shown under the list's title, including on its feed card.")
        }
        .sheet(item: $activeSheet, onDismiss: { Task { await load() } }) { sheet in
            switch sheet {
            case .addItem:
                AddTripStopSheet(listId: route.recommendationId, listName: route.title, initialSection: addItemSection, onAdded: {})
            case .edit(let rec):
                EditRexView(
                    rec: rec,
                    onSaved: { Task { await load() } },
                    onDeleted: { Task { await load() } }
                )
            case .editNotes:
                ListNotesEditor(recommendationId: route.recommendationId, initialText: longNote) { saved in
                    longNote = saved
                }
            }
        }
    }

    private func addItemButton(heading: String) -> some View {
        Button {
            addItemSection = heading
            activeSheet = .addItem
        } label: {
            Label(heading.isEmpty ? "Add an item" : "Add to \(heading)", systemImage: "plus")
                .font(RexFont.text(13, weight: .medium))
        }
        .padding(.top, 2)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: RexCategory.list.symbol).font(.system(size: 10))
                Text("LIST").font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(RexColor.primary)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(RexColor.primary.opacity(0.1))
            .clipShape(Capsule())

            Text(route.title)
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .foregroundStyle(RexColor.foreground)

            if !isLoading, !subtitle.isEmpty || isOwner {
                HStack(spacing: 6) {
                    Text(subtitle.isEmpty ? "Add a subtitle" : subtitle)
                        .font(.system(size: 15))
                        .foregroundStyle(subtitle.isEmpty ? RexColor.mutedForeground.opacity(0.7) : RexColor.mutedForeground)
                        .italic(subtitle.isEmpty)
                    if isOwner {
                        Button {
                            subtitleDraft = subtitle
                            editingSubtitle = true
                        } label: {
                            Image(systemName: "pencil")
                                .font(.system(size: 11))
                                .foregroundStyle(RexColor.mutedForeground)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                    }
                }
            }

            if !isLoading {
                Text("\(items.count) \(items.count == 1 ? "item" : "items")")
                    .font(.footnote)
                    .foregroundStyle(RexColor.mutedForeground)
            }

            if isDraft {
                draftBanner
            }
        }
    }

    /// Mirrors TripDetailView's banner — a list and a trip are drafted and
    /// published the same way, so they shouldn't look or read differently.
    private var draftBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "doc.text").font(.system(size: 12))
                Text("Draft — only you can see this")
                    .font(RexFont.text(13, weight: .medium))
                Spacer()
            }
            .foregroundStyle(RexColor.mutedForeground)

            Button {
                Task { await publish() }
            } label: {
                if isPublishing {
                    ProgressView().tint(RexColor.primaryForeground).frame(maxWidth: .infinity)
                } else {
                    Text("Publish list").fontWeight(.semibold).frame(maxWidth: .infinity)
                }
            }
            .frame(height: 44)
            .background(RexColor.primary)
            .foregroundStyle(RexColor.primaryForeground)
            .clipShape(Capsule())
            .disabled(isPublishing || (items.isEmpty && longNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))

            if items.isEmpty, longNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("Add an item or some notes before publishing.")
                    .font(RexFont.text(12))
                    .foregroundStyle(RexColor.mutedForeground)
            }

            if let publishError {
                Text(publishError)
                    .font(RexFont.text(12))
                    .foregroundStyle(RexColor.destructive)
            }
        }
        .padding(12)
        .background(RexColor.badgeBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .padding(.top, 8)
    }

    private func publish() async {
        isPublishing = true
        publishError = nil
        do {
            try await RexAPI.shared.publishDraft(recommendationId: route.recommendationId)
            isDraft = false
        } catch {
            publishError = error.localizedDescription
        }
        isPublishing = false
    }

    /// Nov 6 — the reverse of publish(), reported through the same
    /// `publishError` banner, matching what TripDetailView does. A list has
    /// no stops to carry, so this is the one row, but it goes through the
    /// same call for the same reason: one description of what unposting means.
    private func moveToDrafts() async {
        isUnposting = true
        publishError = nil
        do {
            try await RexAPI.shared.moveToDrafts(recommendationId: route.recommendationId)
            isDraft = true
        } catch {
            publishError = error.localizedDescription
        }
        isUnposting = false
    }

    /// The list's Notes, under everything else — the same place the Notes
    /// box sits on the form. Selectable, and links are tappable, since a
    /// page of commentary is exactly where people paste them.
    private var notesSection: some View {
        VStack(alignment: .leading, spacing: RexSpacing.sm) {
            HStack(spacing: RexSpacing.sm) {
                Text("Notes")
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                    .foregroundStyle(RexColor.foreground)
                Spacer()
                if isOwner {
                    Button {
                        activeSheet = .editNotes
                    } label: {
                        Label(longNote.isEmpty ? "Add notes" : "Edit", systemImage: "pencil")
                            .font(RexFont.text(12, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(RexColor.primary)
                }
            }
            if longNote.isEmpty {
                Text("Tips, commentary, anything that doesn't fit an item.")
                    .font(RexFont.text(13))
                    .foregroundStyle(RexColor.mutedForeground)
            } else {
                // Oct 1 — headings and bullets that were already in the text
                // now survive to the screen. See RexNotesText.
                // Dec 27 — a friend tagged in the note is now reachable
                // from it. authorRoute is the same destination the card's
                // own author tap uses, so a mention and a byline land in
                // the same place.
                RexNotesText(text: longNote) { username in
                    Task {
                        guard let id = await RexAPI.shared.profileId(forUsername: username) else { return }
                        authorRoute = UserProfileRoute(userId: id, name: username)
                    }
                }
            }
        }
        .padding(RexSpacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RexColor.card)
        .clipShape(RoundedRectangle(cornerRadius: RexRadius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: RexRadius.card, style: .continuous)
                .stroke(RexColor.border, lineWidth: 1)
        )
        .padding(.top, RexSpacing.sm)
    }

    private func linkifiedNotes(_ text: String) -> AttributedString {
        var attributed = AttributedString(text)
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return attributed }
        let ns = text as NSString
        for match in detector.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard let url = match.url,
                  let range = Range(match.range, in: text),
                  let lower = AttributedString.Index(range.lowerBound, within: attributed),
                  let upper = AttributedString.Index(range.upperBound, within: attributed) else { continue }
            attributed[lower..<upper].link = url
        }
        return attributed
    }

    @ViewBuilder
    private func itemRow(_ item: FeedRecommendation) -> some View {
        if compact && !isEditing {
            NavigationLink(value: item.item_id) {
                CompactItemRow(rec: item, showsFullTitle: fullTitles)
            }
            .buttonStyle(.plain)
            // The expanded view's Edit button is the one thing a compact
            // row has no room for; on your own list it's a long-press away.
            .contextMenu {
                if isOwner {
                    Button { activeSheet = .edit(item) } label: { Label("Edit", systemImage: "pencil") }
                }
            }
        } else {
            expandedItemRow(item)
        }
    }

    private func expandedItemRow(_ item: FeedRecommendation) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            NavigationLink(value: item.item_id) {
                RecommendationCardView(rec: item, onAuthorTap: { id, name in
                    authorRoute = UserProfileRoute(userId: id, name: name)
                }, showsFullTitle: fullTitles)
            }
            .buttonStyle(.plain)

            // Sept 7 — "I can still edit the individual items on someone
            // else's list, there shouldn't be a pencil icon. There is also a
            // 'show on feed' button — this should be removed."
            //
            // The row was drawn the same for everyone: the whole block had
            // no isOwner check, so a friend's list offered you an Edit
            // button on every item. The toggle is gone outright — list items
            // no longer post to the feed individually, so it had nothing
            // left to control.
            //
            // Edit stays available forever on your own list, not just during
            // the original import review — "need to be able to edit the Rex
            // within the import once they are live" was explicit in the ask.
            if isOwner {
                HStack {
                    Spacer()
                    Button {
                        activeSheet = .edit(item)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "pencil")
                            Text("Edit")
                        }
                        .font(RexFont.text(12, weight: .semibold))
                        .foregroundStyle(RexColor.primary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, RexSpacing.cardPadding)
                .padding(.vertical, RexSpacing.sm)
            }
        }
        .background(RexColor.card)
        .clipShape(RoundedRectangle(cornerRadius: RexRadius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: RexRadius.card, style: .continuous)
                .stroke(RexColor.border, lineWidth: 1)
        )
    }

    private func showInFeedBinding(_ item: FeedRecommendation) -> Binding<Bool> {
        Binding(
            get: { item.show_in_feed ?? true },
            set: { newValue in
                guard let idx = items.firstIndex(where: { $0.id == item.id }) else { return }
                items[idx] = FeedRecommendation(
                    id: item.id, rating: item.rating, note: item.note, created_at: item.created_at,
                    photo_url: item.photo_url, photo_urls: item.photo_urls, tags: item.tags,
                    user_id: item.user_id, item_id: item.item_id, items: item.items,
                    profiles: item.profiles, creators: item.creators, trip_section: item.trip_section,
                    is_anonymous: item.is_anonymous, list_section: item.list_section, show_in_feed: newValue,
                    recommendation_tags: item.recommendation_tags
                )
                Task { try? await RexAPI.shared.updateShowInFeed(recommendationId: item.id, showInFeed: newValue) }
            }
        )
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        do {
            items = try await RexAPI.shared.fetchListItems(listRecommendationId: route.recommendationId)
            // Best-effort, same reasoning as TripDetailView's ownerTask —
            // not knowing who owns this list should hide the Edit button,
            // not break loading the page.
            let listRec = try? await RexAPI.shared.fetchRecommendation(id: route.recommendationId)
            self.listRec = listRec
            isOwner = listRec?.user_id == RexAPI.shared.currentUserId
            listItemId = listRec?.item_id
            subtitle = listRec?.items?.subtitle ?? ""
            longNote = await RexAPI.shared.fetchLongNote(recommendationId: route.recommendationId) ?? ""
            fullTitles = await RexAPI.shared.listShowsFullTitles(recommendationId: route.recommendationId)
            // Best-effort, same as isOwner: not knowing shows no banner
            // rather than breaking the page. Kept out of an `&&` — its
            // right-hand side is an autoclosure, which can't be awaited.
            if isOwner {
                isDraft = (try? await RexAPI.shared.isDraft(recommendationId: route.recommendationId)) ?? false
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func setFullTitles(_ on: Bool) async {
        isSettingTitles = true
        defer { isSettingTitles = false }
        let was = fullTitles
        // Flip first: this is a reading preference, and waiting on a round
        // trip to see the list redraw makes the menu feel broken.
        withAnimation(.snappy) { fullTitles = on }
        do {
            try await RexAPI.shared.setListShowsFullTitles(recommendationId: route.recommendationId, on)
        } catch {
            withAnimation(.snappy) { fullTitles = was }
            mutationError = error.localizedDescription
        }
    }

    /// Bulk-renames a heading across every item under it (see
    /// RexAPI.renameListSection — a heading is just a repeated string, not
    /// its own row).
    private func renameHeading() async {
        guard let from = renamingHeading else { return }
        let to = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        renamingHeading = nil
        guard to.caseInsensitiveCompare(from) != .orderedSame else { return }
        isMutating = true
        mutationError = nil
        do {
            try await RexAPI.shared.renameListSection(
                listId: route.recommendationId,
                from: from.isEmpty ? nil : from,
                to: to.isEmpty ? nil : to
            )
            await load()
        } catch {
            mutationError = error.localizedDescription
        }
        isMutating = false
    }

    private func saveSubtitle() async {
        guard let listItemId else { return }
        let trimmed = subtitleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != subtitle else { return }
        isMutating = true
        mutationError = nil
        do {
            try await RexAPI.shared.updateItemSubtitle(itemId: listItemId, subtitle: trimmed)
            subtitle = trimmed
        } catch {
            mutationError = error.localizedDescription
        }
        isMutating = false
    }

    private func removeItem(_ item: FeedRecommendation) async {
        isMutating = true
        mutationError = nil
        do {
            try await RexAPI.shared.deleteRecommendation(id: item.id)
            await load()
        } catch {
            mutationError = error.localizedDescription
        }
        isMutating = false
    }

    /// Swaps this item's created_at with its neighbour — same trick
    /// TripDetailView's moveStop uses, see its own doc comment.
    private func moveItem(_ item: FeedRecommendation, in group: (heading: String, items: [FeedRecommendation]), direction: Int) async {
        guard let idx = group.items.firstIndex(where: { $0.id == item.id }) else { return }
        let otherIdx = idx + direction
        guard group.items.indices.contains(otherIdx) else { return }
        let a = group.items[idx]
        let b = group.items[otherIdx]
        isMutating = true
        mutationError = nil
        do {
            try await RexAPI.shared.setRecommendationCreatedAt(id: a.id, createdAt: b.created_at)
            try await RexAPI.shared.setRecommendationCreatedAt(id: b.id, createdAt: a.created_at)
            await load()
        } catch {
            mutationError = error.localizedDescription
        }
        isMutating = false
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle").font(.title).foregroundStyle(RexColor.destructive)
            Text(message).font(.footnote).foregroundStyle(RexColor.mutedForeground).multilineTextAlignment(.center)
            Button("Retry") { Task { await load() } }.font(.footnote.weight(.semibold)).foregroundStyle(RexColor.primary)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }
}


/// Sept 10 — editing a list's Notes after it's posted. A sheet with a real
/// multi-line editor rather than an alert's one-line field: the whole
/// point of Notes is that there can be a lot of it.
struct ListNotesEditor: View {
    let recommendationId: String
    let initialText: String
    var onSaved: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var isSaving = false
    @State private var errorMessage: String?
    /// Oct 22 — "how can we build links into lists like this? tap to
    /// hyperlink (like in comments)?"
    ///
    /// Links already worked: RexNotesText has run every bullet and paragraph
    /// through linkified() since the notes section was built, so a pasted
    /// address has always been tappable and [words](address) has always come
    /// out as a hyperlink on the words. Nobody knew, because this editor was
    /// a bare box that said nothing, and writing the bracket form by hand on
    /// a phone is miserable even when you do know.
    ///

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: RexSpacing.md) {
                TextEditor(text: $text)
                    .font(RexFont.text(15))
                    .scrollContentBackground(.hidden)
                    .padding(RexSpacing.sm)
                    .background(RexColor.card)
                    .clipShape(RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous)
                            .stroke(RexColor.border, lineWidth: 1)
                    )
                Text("Paste a web address and it becomes a link. For a link on words instead, write it as [words](address) \u{2014} the button below starts you off.")
                    .font(RexFont.text(12))
                    .foregroundStyle(RexColor.mutedForeground)
                    .fixedSize(horizontal: false, vertical: true)

                if let errorMessage {
                    Text(errorMessage)
                        .font(RexFont.text(13))
                        .foregroundStyle(RexColor.destructive)
                }
            }
            .padding(RexSpacing.page)
            .background(RexColor.background.ignoresSafeArea())
            .navigationTitle("Notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                // Keyboard rather than the navigation bar: it belongs next to
                // the writing, and the nav bar already has Cancel and Save.
                ToolbarItem(placement: .keyboard) {
                    Button {
                        appendLinkTemplate()
                    } label: {
                        Label("Add a link", systemImage: "link")
                            .font(RexFont.text(14, weight: .semibold))
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await save() }
                    } label: {
                        if isSaving { ProgressView() } else { Text("Save").fontWeight(.semibold) }
                    }
                    .disabled(isSaving)
                }
            }
        }
        .tint(RexColor.primary)
        .onAppear { if text.isEmpty { text = initialText } }
    }

    /// Inserts the bracket form at the end, ready to be filled in.
    ///
    /// It wrapped the highlighted words at first, which is the version worth
    /// having — but TextEditor reports its selection in AttributedString
    /// indices while the text behind it is a String, and converting between
    /// them is both fiddly and liable to shift under an SDK update. A
    /// convenience button is not worth a crash in somebody's notes, so this
    /// does the dull reliable thing instead.
    ///
    /// Deliberately not a dialog asking for the address. It is nearly always
    /// on the clipboard already — copied from the shop a moment ago — so the
    /// useful thing is a gap to paste into, not another box to fill in.
    private func appendLinkTemplate() {
        let needsSpace = !text.isEmpty && !text.hasSuffix("\n") && !text.hasSuffix(" ")
        text += (needsSpace ? " " : "") + "[words](address)"
    }

    private func save() async {
        isSaving = true
        errorMessage = nil
        do {
            try await RexAPI.shared.updateLongNote(recommendationId: recommendationId, text: text)
            onSaved(text.trimmingCharacters(in: .whitespacesAndNewlines))
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
        isSaving = false
    }
}
