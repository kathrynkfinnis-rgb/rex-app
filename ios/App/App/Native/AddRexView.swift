import SwiftUI

/// v1 scope: category picker → manual entry form → post.
/// Skips live external search (Google/TMDB/etc — those are our own server functions over a
/// different RPC protocol, not plain Supabase REST) and skips Trips (needs the stops builder).
/// "Enter details manually" is exactly the fallback path the web app already offers, so this
/// is a real, working subset of Add a Rex rather than a stub.
struct AddRexView: View {
    var onDone: () -> Void

    /// #167 — "add a Rex by finding a place on the map first": the map
    /// already resolves a tapped point to a real place (reverse-geocoded,
    /// same as the "type of place" header does elsewhere), so this reuses
    /// the exact same picked-hit path a Google Places search result takes
    /// (see apply(_:)) rather than inventing a second prefill mechanism —
    /// jumping straight past the category picker and the search box into
    /// the already-filled-in form.
    /// `taggingFriend` opens the form with someone already tagged — used
    /// from a friend's empty page, where the useful thing to do is send them
    /// something rather than ask the world for a recommendation.
    /// Oct 3 — "This is a podcast, not a place, but I found it through the
    /// Ask Rex function and it has pre-filled it as if it is a place… and now
    /// this podcast has saved as a place."
    ///
    /// The parameter was named initialPlaceHit and hard-coded `.place`,
    /// because the only caller was the map, where everything is a place. Ask
    /// Rex then reused it for every kind of suggestion it makes, so a podcast,
    /// a film or a book arrived here as a place and saved as one — wrong
    /// category, wrong icon, and a pin on the map for a podcast.
    ///
    /// `initialCategory` carries the kind through. It still defaults to
    /// `.place` so the map's call is unchanged.
    init(
        onDone: @escaping () -> Void,
        initialPlaceHit: RexSearchHit? = nil,
        initialCategory: RexCategory = .place,
        taggingFriend: String? = nil
    ) {
        self.onDone = onDone
        if let taggingFriend { _taggedFriendIds = State(initialValue: [taggingFriend]) }
        if let hit = initialPlaceHit {
            _category = State(initialValue: initialCategory)
            _picked = State(initialValue: hit)
            _title = State(initialValue: hit.title)
            // Only a place or an event has an address field to fill; a book's
            // "address" would be nonsense, and its subtitle is the author.
            if initialCategory == .place || initialCategory == .event {
                _address = State(initialValue: hit.address ?? "")
            } else if let subtitle = hit.subtitle, !subtitle.isEmpty {
                _subtitle = State(initialValue: subtitle)
            }
        }
    }

    /// Sept 5 — "ensure that the layout of the input page then mirrors
    /// (exactly) the other input page". A document import used to end at
    /// its own review screen, which could only toggle and delete rows; now
    /// it lands here, on the identical Add-a-trip form, pre-filled — so
    /// adding a stop the document never mentioned, adding a heading, and
    /// dragging things around all work exactly as they do when building a
    /// trip by hand, because it *is* the same screen.
    ///
    /// Same shape as initialPlaceHit above: open straight on one category's
    /// form rather than the picker.
    init(
        onDone: @escaping () -> Void,
        initialTripName: String,
        initialTripEntries: [ItineraryEntry]
    ) {
        self.onDone = onDone
        _category = State(initialValue: .trip)
        _manualEntry = State(initialValue: true)
        _title = State(initialValue: initialTripName)
        _tripEntries = State(initialValue: initialTripEntries)
    }

    /// Sept 5 — "when it comes to editing a trip after submission, it
    /// should take you to the same page as the input page". Same form,
    /// pre-filled from what was posted; save updates in place rather than
    /// creating a second trip (see saveTripEdits).
    init(onDone: @escaping () -> Void, editingTrip trip: FeedRecommendation, stops: [FeedRecommendation]) {
        self.onDone = onDone
        _category = State(initialValue: .trip)
        _manualEntry = State(initialValue: true)
        _editingTripRecId = State(initialValue: trip.id)
        // Oct 18 — the tag picker opens showing who is actually tagged.
        let tagged = Set(trip.taggedFriends.map { $0.id })
        _taggedFriendIds = State(initialValue: tagged)
        _originalTaggedFriendIds = State(initialValue: tagged)
        _editingTripItemId = State(initialValue: trip.item_id)
        _title = State(initialValue: trip.items?.title ?? "")
        _note = State(initialValue: trip.note ?? "")
        _rating = State(initialValue: trip.rating > 0 ? trip.rating : 10)
        // Oct 16 — "cover photo isn't saving or showing up when you save it
        // on a trip." It saved; the next edit erased it.
        //
        // A trip's cover lives on the *item* as its thumbnail, not on the
        // recommendation — saveTripEdits says so at the point it writes it,
        // and posting does the same. This rehydrated from photo_urls, which
        // is deliberately empty for a trip, so the editor always opened with
        // an empty Cover photo box. Then saving wrote that empty box back
        // over items.image_url. Open the editor, press Save, lose the cover.
        _photoURLs = State(initialValue: [trip.items?.image_url].compactMap { $0 })
        _subcategories = State(initialValue: Set(splitGenres(trip.items?.genre)))

        let draftStops = stops.map { rec in
            DraftStop(
                type: RexCategory(rawType: rec.items?.type),
                title: rec.items?.title ?? "",
                subtitle: rec.items?.subtitle,
                address: rec.items?.address,
                lat: nil,
                lng: nil,
                genre: rec.items?.genre,
                imageURL: rec.items?.image_url,
                externalId: nil,
                externalSource: nil,
                rating: rec.rating,
                note: rec.note ?? "",
                section: rec.trip_section,
                photoURL: rec.photo_urls?.first,
                existingRecId: rec.id,
                existingItemId: rec.item_id
            )
        }
        _tripEntries = State(initialValue: .fromStops(draftStops))
        _originalStopRecIds = State(initialValue: Set(stops.map { $0.id }))
        // Sept 29 — "when we edit a trip and save it, it saves every single
        // stop all over again rather than just the new stops". Keeping how
        // each stop looked on the way in is what makes it possible to write
        // back only what actually changed.
        _originalStops = State(initialValue: Dictionary(
            uniqueKeysWithValues: draftStops.compactMap { stop in
                stop.existingRecId.map { ($0, stop) }
            }
        ))
        _originalStopOrder = State(initialValue: stops.map { $0.id })

        // The date lives in the item's subtitle ("March 2026"); parse it
        // back into the two wheels so editing doesn't silently drop it.
        if let subtitle = trip.items?.subtitle, !subtitle.isEmpty {
            let parts = subtitle.split(separator: " ").map(String.init)
            let months = Calendar.current.monthSymbols
            for part in parts {
                if let monthIndex = months.firstIndex(where: { $0.caseInsensitiveCompare(part) == .orderedSame }) {
                    _tripMonth = State(initialValue: monthIndex + 1)
                } else if let year = Int(part), year > 1900, year < 2200 {
                    _tripYear = State(initialValue: year)
                }
            }
        }
    }

    /// Sept 14 — editing a posted list in the same form it was made in.
    init(onDone: @escaping () -> Void, editingList list: FeedRecommendation, items: [FeedRecommendation], longNote: String?) {
        self.onDone = onDone
        _category = State(initialValue: .list)
        _manualEntry = State(initialValue: true)
        _editingListRecId = State(initialValue: list.id)
        // Oct 18 — the tag picker opens showing who is actually tagged.
        let tagged = Set(list.taggedFriends.map { $0.id })
        _taggedFriendIds = State(initialValue: tagged)
        _originalTaggedFriendIds = State(initialValue: tagged)
        _editingListItemId = State(initialValue: list.item_id)
        _title = State(initialValue: list.items?.title ?? "")
        _note = State(initialValue: list.note ?? "")
        _rating = State(initialValue: list.rating > 0 ? list.rating : 10)
        // A cover that's one of Rex's drawings comes back as the sentinel, not
        // a photo — it belongs in the icon picker, not the photo picker, or
        // editing a list would show it as a broken grey tile.
        let existingCover = list.items?.image_url
        let existingIcon = rexIconAssetName(existingCover)
        _listIcon = State(initialValue: existingIcon)
        _photoURLs = State(initialValue: existingIcon == nil ? [existingCover].compactMap { $0 } : [])
        _listNotes = State(initialValue: longNote ?? "")
        if let kind = list.items?.genre, !kind.isEmpty {
            _listKind = State(initialValue: kind)
        }

        let draftItems = items.map { rec in
            DraftStop(
                type: RexCategory(rawType: rec.items?.type),
                title: rec.items?.title ?? "",
                subtitle: rec.items?.subtitle,
                address: rec.items?.address,
                lat: rec.items?.lat,
                lng: rec.items?.lng,
                genre: rec.items?.genre,
                imageURL: rec.items?.image_url,
                externalId: nil,
                externalSource: nil,
                rating: rec.rating,
                note: rec.note ?? "",
                section: rec.list_section,
                photoURL: rec.photo_urls?.first,
                linkURL: rec.items?.link_url,
                existingRecId: rec.id,
                existingItemId: rec.item_id
            )
        }
        _listEntries = State(initialValue: .fromStops(draftItems))
        _originalListItemRecIds = State(initialValue: Set(items.map { $0.id }))
    }

    // Trip sits second, as on the web. A trip is created as a normal Rex here
    // and stops get added to it afterwards from the trip screen. List sits
    // right after — same "container + its own items" shape as Trip — for
    // building one by hand, right here, rather than only ever arriving via
    // "Import from doc" (#118). That importer is still the fast path for a
    // list that already exists somewhere as text; this tile is for a list
    // that doesn't fit any other category and is being made up as you go.
    private let creatableCategories: [RexCategory] = [.place, .trip, .list, .book, .movie, .tv, .podcast, .recipe, .event, .other]

    /// A list can hold any kind of Rex — that's the whole point of it being
    /// the catch-all container — unlike a trip's stops, which are almost
    /// always a place.
    private let listItemTypes: [RexCategory] = [.book, .movie, .tv, .place, .recipe, .event, .podcast, .other]

    private enum Mode { case rated, want }

    @State private var category: RexCategory?
    @State private var mode: Mode = .rated
    @State private var title = ""
    @State private var subtitle = ""
    @State private var address = ""
    /// Nov 22 — "do not auto select reaction on Rex input page."
    ///
    /// Started at 10, so every Rex opened with Obsessed already chosen and
    /// posting without thinking about it recorded the top of the scale. The
    /// ratings people actually meant and the ratings nobody touched were
    /// indistinguishable afterwards.
    ///
    /// 0 is the picker's own "nothing chosen" state, which it already draws
    /// — see RexRatingPicker.selectedTier. It is NOT a valid thing to post:
    /// FeedRecommendation.tier renders 0 as no opinion at all, which is the
    /// 15 September bug. Hence the gate on the Post button below.
    @State private var rating: Double = 0
    @State private var note = ""
    /// Sept 10 — a list's free-text Notes, at the bottom of the form. See
    /// RexAPI.updateLongNote for why it isn't `note`.
    @State private var listNotes = ""
    @State private var isSaving = false
    /// Posting a trip is several sequential network calls (the trip itself,
    /// then each stop) — without this it just looks stuck for however many
    /// stops there are.
    @State private var postingProgress: String?
    @State private var anonymous = false
    /// Oct 4 — post it without putting it in anybody's feed.
    @State private var hiddenFromFeed = false
    /// Sept 18 — "a Rex profile, that we can start automatically posting
    /// recommendations to keep the feed interesting". Admins only, and only
    /// visible once the Rex account actually exists on this project.
    @State private var isAdmin = false
    @State private var officialAccountId: String?
    /// Sept 21 — "I just lost a whole trip by accident, because I scrolled
    /// down." A swipe on the sheet threw away a half-built trip with no
    /// warning and nothing to undo it.
    @State private var confirmingClose = false
    /// This compose session's draft id — so typing updates one draft rather
    /// than writing over whatever else was unfinished.
    @State private var draftId = UUID()
    @State private var postAsRex = false
    @State private var scheduleRexPost = false
    @State private var rexPostDate = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
    @State private var errorMessage: String?
    @State private var didPost = false
    /// Sept 15 — the Rex just posted, for sharing it from the success
    /// screen, and your running totals for congratulating you on it.
    @State private var lastPostedRecId: String?
    /// Oct 3 — the item just posted, for the two follow-up offers on the
    /// success screen (other branches of a small chain, and "is this part of
    /// a trip?"). Both are places-only and both are ignorable.
    @State private var lastPostedItemId: String?
    @State private var chainBranches: [RexSearchHit] = []
    @State private var showingChains = false
    @State private var addingToTripItemId: RexItemRef?
    @State private var postStats: (count: Int, weekStreak: Int)?
    @State private var didWant = false
    /// Trips only, for now — see AddRexView's "Save as draft" button.
    @State private var didSaveDraft = false
    /// The item just saved as "want to try" — kept around so the success
    /// screen can offer an immediate undo. RexAPI already had removeWant for
    /// this; there was just nowhere in Add-a-Rex that called it, so tapping
    /// "Want to try" was a one-way door until you went and found it again in
    /// Collections to swipe it away.
    @State private var lastWantItemId: String?
    @State private var isUndoingWant = false

    // Search-as-you-type against the external catalogues.
    @State private var hits: [RexSearchHit] = []
    @State private var isSearching = false
    @State private var picked: RexSearchHit?
    /// Oct 3 — the untouched notes, kept while an organised version is on
    /// screen so "back to how I wrote it" is exact rather than approximate.
    /// Oct 4 — an earlier Rex of this same thing, found at post time. Holding
    /// it here is what lets the prompt quote what you said last time.
    @State private var existingRex: FeedRecommendation?
    @State private var confirmedSecondRex = false
    /// The earlier Rex, opened in the editor when they'd rather change it than
    /// add a second.
    @State private var editingExisting: FeedRecommendation?
    @State private var notesBeforeOrganising: String?
    @State private var isOrganisingNotes = false
    @State private var organiseMessage: String?
    /// Oct 3 — a Rex drawing chosen as a list's cover, when no photo was
    /// uploaded. Stored as the "rex://icon/<asset>" sentinel in the same
    /// image_url column a photo would use.
    @State private var listIcon: String?
    /// Oct 3 — lowercased titles of your own Rex matching the current search,
    /// so a result you've already Rex'd says so before you add it twice.
    @State private var alreadyRexdTitles: Set<String> = []
    @State private var searchTask: Task<Void, Never>?
    @State private var photoURLs: [String] = []
    /// Nov 8 — "tagging also not working when I'm in a rex myself. It should
    /// be suggesting names to you like it does in WhatsApp."
    ///
    /// Blast replies and a Rex's comments have both offered the @ picker for
    /// weeks. Composing the Rex itself never has — so the one screen where
    /// you are most likely to name who you went with was the one that
    /// wouldn't help you spell it, and a typed "@phoebe" stayed plain text
    /// that notified nobody.
    ///
    /// Picking a name does two things, and the second is the point: the
    /// username goes into the note, and the friend goes into taggedFriendIds
    /// — the same set the "Tag friends" picker below writes, saved through
    /// the same setTaggedFriends, which is what already notifies them and
    /// draws their faces on the card. An @ that only coloured some text
    /// would have been a second, worse mechanism beside one that works.
    @State private var friends: [RexProfileDetail] = []
    @State private var taggedFriendIds: Set<String> = []
    /// The town the place search is biased to. See RexNearby for why the form
    /// asks rather than reading the device's location. Starts at whatever was
    /// used last, which is usually still right.
    @State private var searchNear = RexNearby.remembered
    @State private var nearCoord: (lat: Double, lng: Double)?
    @State private var nearTask: Task<Void, Never>?
    /// When tickets for this event drop, if anybody knows yet. Optional
    /// because most events either have no ticket to wait for or no announced
    /// time, and an unanswerable question on a form is worse than no question.
    @State private var ticketsOnSaleAt: Date?
    @State private var editingTicketsOnSale = false
    @State private var draftTicketsOnSale = Date()
    /// Oct 18 — "editing a trip untags Danny."
    ///
    /// Both editors opened with an empty tag picker, because neither init
    /// rehydrated it, and neither save path wrote tags at all. So editing a
    /// trip showed nobody tagged, and tagging somebody *while* editing was
    /// discarded on save. The rows themselves survived in the database, which
    /// is why this reads as "untagged" rather than "lost".
    ///
    /// Kept alongside the live set so a save only rewrites tags that actually
    /// changed. setTaggedFriends deletes and re-inserts, and an insert fires
    /// the notification trigger — rewriting them on every save would tell
    /// Danny he had been tagged again each time the trip was touched.
    @State private var originalTaggedFriendIds: Set<String> = []

    /// Oct 18 — "when you click close on a trip after clicking edit and
    /// haven't made any edits it shouldn't give you the option to save as
    /// draft or discard."
    ///
    /// hasUnsavedWork only ever asked "is there anything in this form", which
    /// is true the moment an editor opens, because an editor opens full. So
    /// opening a trip and closing it again always asked whether to keep it.
    /// Captured at init and compared on close, so the question is asked about
    /// changes rather than about content.
    private struct EditSnapshot: Equatable {
        var title = ""
        var note = ""
        var listNotes = ""
        var rating: Double = 0
        var photoURLs: [String] = []
        var subcategories: Set<String> = []
        var dateText: String?
        var listKind = ""
        var tripEntries: [ItineraryEntry] = []
        var listEntries: [ItineraryEntry] = []
        var tagged: Set<String> = []
    }

    @State private var originalEdit: EditSnapshot?

    private var currentEdit: EditSnapshot {
        EditSnapshot(
            title: title, note: note, listNotes: listNotes, rating: rating,
            photoURLs: photoURLs, subcategories: subcategories,
            dateText: tripDateText, listKind: listKind,
            tripEntries: tripEntries, listEntries: listEntries,
            tagged: taggedFriendIds
        )
    }
    @State private var subcategories: Set<String> = []
    /// Oct 4 — keeping the note box above the keyboard as it grows.
    @FocusState private var noteFocused: Bool
    private static let noteFieldID = "rex-note-field"
    private static let successID = "rex-success"
    /// Oct 7 — the cuisine, for somewhere you eat. Stored in the same genre
    /// string as the shape; held apart here so the two chip rows don't fight.
    @State private var cuisines: Set<String> = []
    /// Oct 14 — "would it be good to break it down also by steak, pizza,
    /// burger etc." A dish alongside the cuisine, not instead of it.
    @State private var dishes: Set<String> = []

    /// The place shapes where a type of food is worth asking about.
    ///
    /// Dec 27 — "the bar that says Japanese etc should only come up if you
    /// click restaurant" (Phoebe, build 121), with a screenshot of this form:
    /// Accommodation and Bar were ticked, and "Type of food" was offering
    /// Japanese, Mexican, Thai underneath. A cuisine divides restaurants. On
    /// a rooftop bar it is a row nobody fills in, which is the same reason
    /// the Nov 22 note below gives for dropping the dish row.
    private var servesFood: Bool {
        subcategories.contains("Restaurant")
    }

    /// The shape and the cuisine, as the one comma-separated string items.genre
    /// has always been. Sorted within each half, shape first — the map colours
    /// by shape and the card leads with it.
    /// Bottom-anchored on purpose: the caret is at the end of what you are
    /// writing, so the bottom of the box is the part that has to stay visible.
    ///
    /// Oct 8 — "when you try and type, the box at the bottom gets shunted down
    /// so you can't see what you're typing." The first attempt at this scrolled
    /// the instant the field took focus, which is before the keyboard has
    /// finished coming up — so it scrolled against the full-height scroll view
    /// and the keyboard then covered the result. The screenshot showed it
    /// exactly: the "Note" label sitting on the keyboard line with the box
    /// underneath it.
    ///
    /// Waiting for the keyboard to settle first means the scroll view has
    /// already been inset for it, so the same scrollTo lands where it should.
    /// The delay is longer than the system animation on purpose; being a
    /// moment late is invisible, being early is the bug.
    /// The linked page's own picture, for anything the catalogue couldn't
    /// give a cover. Debounced, because this fires on every keystroke of a
    /// pasted URL, and best-effort throughout: no picture is the state we
    /// were already in.
    private func lookUpLinkedImage(_ link: String) async {
        let trimmed = link.trimmingCharacters(in: .whitespaces)
        linkedImageURL = nil
        guard let url = URL(string: trimmed), url.scheme?.hasPrefix("http") == true else { return }
        try? await Task.sleep(nanoseconds: 600_000_000)
        // Typed on since; a later keystroke owns the answer.
        guard productLink.trimmingCharacters(in: .whitespaces) == trimmed else { return }
        let found = await RexSearch.openGraphImage(for: url)
        guard productLink.trimmingCharacters(in: .whitespaces) == trimmed else { return }
        linkedImageURL = found
    }

    private func scrollToNote(_ proxy: ScrollViewProxy, settle: Bool = true) {
        Task { @MainActor in
            if settle { try? await Task.sleep(nanoseconds: 350_000_000) }
            withAnimation(.easeOut(duration: 0.18)) {
                proxy.scrollTo(Self.noteFieldID, anchor: .bottom)
            }
        }
    }

    private var genreValue: String? {
        let shape = subcategories.sorted()
        let food = rexCuisines.filter { cuisines.contains($0) }
        let dish = rexDishes.filter { dishes.contains($0) }
        let all = shape + food + dish
        return all.isEmpty ? nil : all.joined(separator: ", ")
    }
    @State private var productLink = ""
    /// A picture lifted from the linked page, when nothing else supplied one.
    /// Fetched as the link is typed so posting never waits on the network.
    @State private var linkedImageURL: String?
    /// Sept 2 trips rebuild — a trip's itinerary is an ordered list of
    /// headings and stops now (see ItineraryEntry), not a flat [DraftStop]
    /// with a heading string on each. It flattens back to that shape on
    /// save (resolvedTripStops), which is what actually gets posted.
    @State private var tripEntries: [ItineraryEntry] = []
    @State private var tripMonth: Int?
    @State private var tripYear: Int?
    /// Non-nil when this form is editing an already-posted trip rather than
    /// building a new one — see init(onDone:editingTrip:stops:).
    @State private var editingTripRecId: String?
    @State private var editingTripItemId: String?
    /// What the trip had when the editor opened, so stops deleted during
    /// the edit can be told from ones that were never there.
    @State private var originalStopRecIds: Set<String> = []
    /// Each stop as it was when the editor opened, so saving can tell what
    /// the user actually touched.
    @State private var originalStops: [String: DraftStop] = [:]
    /// And the order they were in, so created_at is only re-stamped when
    /// the itinerary has genuinely been rearranged — re-stamping resets
    /// every stop's "posted" time, which is visible on every card.
    @State private var originalStopOrder: [String] = []
    /// Sept 14 — the list equivalents of the three above. "The two edit
    /// buttons take you to different pages — they should be the same":
    /// a list's own page opened an in-place editor while its feed card
    /// opened the single-Rex editor. Both open this form now, the way a
    /// trip's do.
    @State private var editingListRecId: String?
    @State private var editingListItemId: String?
    @State private var originalListItemRecIds: Set<String> = []
    @State private var listItems: [DraftStop] = []
    /// Sept 5 — a list's items are an ordered heading/item list now, the
    /// same shape a trip's itinerary uses. listItems above is still what
    /// gets posted; this flattens into it on save.
    @State private var listEntries: [ItineraryEntry] = []
    @State private var customListKind = ""
    @State private var showingCustomListKind = false
    @State private var listKind = rexListKinds.first ?? "Other"
    @State private var recipeText = ""
    /// Searchable categories open on a search field; the full form only
    /// appears once something's picked or you choose to type it in manually.
    @State private var manualEntry = false
    /// Every sheet this screen can present, as one value — see the single
    /// .sheet modifier in `body` for why they can't be separate modifiers.
    private enum ActiveSheet: Identifiable {
        case editListItem(ItineraryEntry)
        case editTripStop(ItineraryEntry)
        case documentImport
        case linkImport
        case buildTripFromRex
        case addTripStop
        case addListItem

        var id: String {
            switch self {
            case .editListItem(let e): return "listItem-\(e.id)"
            case .editTripStop(let e): return "tripStop-\(e.id)"
            case .documentImport: return "documentImport"
            case .linkImport: return "linkImport"
            case .buildTripFromRex: return "buildTripFromRex"
            case .addTripStop: return "addTripStop"
            case .addListItem: return "addListItem"
            }
        }
    }

    @State private var activeSheet: ActiveSheet?
    /// Sept 7 — an in-progress trip or list is written to disk as you build
    /// it, and offered back if the app was killed mid-way. See TripDraftStore.
    @StateObject private var keyboard = RexKeyboardHeight()
    @State private var restorableDraft: TripDraft?
    @State private var showingRestorePrompt = false

    var body: some View {
        NavigationStack {
            ZStack {
                RexColor.background.ignoresSafeArea()
                // Oct 4 — "if I went over two lines of text I couldn't scroll
                // down and see what I was writing."
                //
                // The note box grows as you type, but a growing field inside a
                // ScrollView doesn't move the view with it: the box got taller
                // downwards, under the keyboard, and the caret went with it.
                // The reader below scrolls the field back into sight whenever
                // it takes focus and whenever the text grows while it has it.
                ScrollView {
                    ScrollViewReader { proxy in
                        Group {
                            if didPost {
                                successState
                                    .id(Self.successID)
                            } else if let category {
                                form(for: category)
                            } else {
                                categoryPicker
                            }
                        }
                        // Oct 15 — the room the scroll needs. See
                        // RexKeyboardHeight: the ZStack's background ignores
                        // the safe area, which expands the frame this lays
                        // out in, so SwiftUI's own avoidance left the bottom
                        // of the form behind the keyboard and scrollTo had
                        // nowhere left to go. Padding by the measured height
                        // gives it somewhere.
                        .padding(.bottom, keyboard.height)
                        // Oct 15 — Danny: "this sometimes happens if I add a
                        // Rex. If I scroll down the completed a Rex comes
                        // down." His screenshot is an Add a place sheet with
                        // nothing on it at all.
                        //
                        // The form is long and he had scrolled down it to
                        // reach Post. Posting swaps the content for the
                        // success screen, which is short — and a ScrollView
                        // keeps its offset across that swap, so it stays
                        // scrolled to where a form used to be and now nothing
                        // is. Hence a blank sheet, with the thing he was
                        // looking for below him.
                        .onChange(of: didPost) { _, posted in
                            guard posted else { return }
                            withAnimation(.easeOut(duration: 0.2)) {
                                proxy.scrollTo(Self.successID, anchor: .top)
                            }
                        }
                        .onChange(of: noteFocused) { _, focused in
                            guard focused else { return }
                            scrollToNote(proxy)
                        }
                        .onChange(of: keyboard.height) { _, height in
                            // The padding arrives with the keyboard, so the
                            // scroll has to run again once there is room.
                            guard noteFocused, height > 0 else { return }
                            scrollToNote(proxy, settle: false)
                        }
                        .onChange(of: note) { _, _ in
                            // Already typing, so the keyboard is up and there
                            // is nothing to wait for — a delay here would make
                            // every keystroke lag.
                            guard noteFocused else { return }
                            scrollToNote(proxy, settle: false)
                        }
                    }
                }
            }
            .navigationTitle(category == nil ? "What are you Rexing?" : "Add \(category!.withArticle)")
            .rexDismissableKeyboard()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // No Back while editing a posted trip or list: it returns
                // to the category picker and clears the form, which for an
                // edit means throwing away what was loaded. Close is the
                // way out.
                if category != nil && !didPost && editingTripRecId == nil && editingListRecId == nil {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Back") {
                            withAnimation {
                                category = nil
                                resetDraftFields()
                            }
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") {
                        if hasUnsavedWork { confirmingClose = true } else { onDone() }
                    }
                }
            }
        }
        // A half-built trip is easy to swipe away by accident and there's no
        // undo for it, so while there's something worth keeping the sheet
        // only closes deliberately, through the Close button and the
        // question below. An empty form still swipes away freely.
        .interactiveDismissDisabled(hasUnsavedWork)
        .confirmationDialog(
            "Keep this \(closeNoun)?",
            isPresented: $confirmingClose,
            titleVisibility: .visible
        ) {
            if canSaveDraft {
                Button("Save as draft") {
                    Task {
                        await post(category: category ?? .other, asDraft: true)
                        if errorMessage == nil { onDone() }
                    }
                }
            }
            Button("Discard", role: .destructive) {
                TripDraftStore.clear(id: draftId)
                onDone()
            }
            Button("Keep editing", role: .cancel) {}
        } message: {
            Text(canSaveDraft
                 ? "A draft only you can see, that you can finish and publish later."
                 : "Discarding loses what you've typed.")
        }
        // Sept 9 — "import from doc on list and trip still not working".
        // This whole chain used to hang off `categoryPicker`, which is only
        // in the hierarchy while `category == nil`. The moment you picked
        // Trip or List the picker was replaced by the form — and the sheet
        // modifier went with it, so every button on those forms set
        // `activeSheet` with nothing left listening. It looked exactly like
        // the stacked-sheet bug fixed on 5 Sept, which is why consolidating
        // them there didn't fix this. On the NavigationStack it survives the
        // switch.
        // "If you click on each rex, [it] should take you to the same style
        // of 'add a stop' [sheet] as in the manual add a trip process."
        // Sept 7 — one sheet modifier, not four.
        //
        // "The import from doc button on the list page isn't working" was
        // this: SwiftUI does not reliably support several .sheet modifiers
        // stacked on the same view. There were four here (edit a list item,
        // edit a trip stop, import a document, build from your Rex) and in
        // practice one of them wins — the document importer was the one
        // losing, so its button set a flag that nothing was listening to.
        // Routing every sheet through a single enum-driven presentation is
        // the documented way to have more than one.
        .onAppear {
            // Oct 18 — what the editor opened with, so closing it can tell a
            // change from a form that was simply already full. Only when
            // editing; a fresh post keeps the old "is there anything here"
            // test, which is the right question for it.
            if originalEdit == nil, editingTripRecId != nil || editingListRecId != nil {
                originalEdit = currentEdit
            }
        }
        .onChange(of: tripEntries) { _, _ in persistDraft() }
        .onChange(of: listEntries) { _, _ in persistDraft() }
        .onChange(of: title) { _, _ in persistDraft() }
        .onChange(of: note) { _, _ in persistDraft() }
        .onChange(of: listNotes) { _, _ in persistDraft() }
        .task {
            // Both cached in RexAPI, so this costs one request per launch
            // however many times the add screen is opened. Non-admins never
            // see the section and never learn the Rex account exists.
            isAdmin = await RexAPI.shared.isAdmin()
            if isAdmin { officialAccountId = await RexAPI.shared.officialAccountId() }
            // Nov 8 — for the @ picker over the note. See mentionableFriends.
            friends = (try? await RexAPI.shared.fetchAcceptedFriendProfiles()) ?? []
        }
        .onAppear {
            // Only offered when this is a fresh compose — an edit of a
            // posted trip, or a form already pre-filled from an import, has
            // its own content and shouldn't be talked out of it.
            guard editingTripRecId == nil, editingListRecId == nil, tripEntries.isEmpty, listEntries.isEmpty,
                  title.trimmingCharacters(in: .whitespaces).isEmpty,
                  let draft = TripDraftStore.load()
            else { return }
            restorableDraft = draft
            showingRestorePrompt = true
        }
        .alert("Pick up where you left off?", isPresented: $showingRestorePrompt, presenting: restorableDraft) { draft in
            Button("Discard", role: .destructive) {
                TripDraftStore.clear(id: draftId)
                restorableDraft = nil
            }
            Button("Restore") { restore(draft) }
        } message: { draft in
            let what = draft.isList ? "list" : "trip"
            let name = draft.title.trimmingCharacters(in: .whitespaces)
            Text(name.isEmpty
                 ? "You have an unfinished \(what) with \(draft.entries.count) items."
                 : "\u{201C}\(name)\u{201D} was left unfinished.")
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .editListItem(let entry):
                if let item = entry.stop {
                    ListItemSheet(existing: item) { updated in
                        if let index = listEntries.firstIndex(where: { $0.id == entry.id }) {
                            listEntries[index].kind = .stop(updated)
                        }
                    }
                }
            case .editTripStop(let entry):
                TripStopSheet(
                    subcategories: rexOrderedSubcategories(.place),
                    existing: entry.stop,
                    near: tripCentre
                ) { updated in
                    guard let index = tripEntries.firstIndex(where: { $0.id == entry.id }) else { return }
                    tripEntries[index].kind = .stop(updated)
                }
            case .linkImport:
                LinkImportView { found in
                    activeSheet = nil
                    apply(found)
                }
            case .documentImport:
                ListsImportView(
                    onDone: { activeSheet = nil; onDone() },
                    // A document imported as a trip or a list fills in this
                    // form rather than posting itself — see the .trip and
                    // .list cases in ImportReviewView.save().
                    onExtractedAsTrip: { name, entries in
                        activeSheet = nil
                        category = .trip
                        manualEntry = true
                        if title.trimmingCharacters(in: .whitespaces).isEmpty { title = name }
                        tripEntries = entries
                    },
                    onExtractedAsList: { name, kind, entries in
                        activeSheet = nil
                        category = .list
                        manualEntry = true
                        if title.trimmingCharacters(in: .whitespaces).isEmpty { title = name }
                        if !kind.isEmpty { listKind = kind }
                        listEntries = entries
                    },
                    // Sept 10 — the other half of "if the app can't work out
                    // what is in the list": the text you pasted doesn't have
                    // to be thrown away when extraction finds nothing useful.
                    // Only offered from the list form, which is the only
                    // place with a Notes box to put it in.
                    onUseAsNotes: category == .list ? { text in
                        activeSheet = nil
                        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        listNotes = listNotes.isEmpty ? trimmed : listNotes + "\n\n" + trimmed
                    } : nil
                )
            case .addTripStop:
                TripStopSheet(subcategories: rexOrderedSubcategories(.place), near: tripCentre) { stop in
                    tripEntries.append(ItineraryEntry(kind: .stop(stop)))
                }
            case .addListItem:
                ListItemSheet(searchCategory: .other) { item in
                    listEntries.append(ItineraryEntry(kind: .stop(item)))
                }
            case .buildTripFromRex:
                BuildTripFromRexView(onDone: {
                    activeSheet = nil
                    onDone()
                })
            }
        }
        .tint(RexColor.primary)
    }

    private var categoryPicker: some View {
        VStack(spacing: 16) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ForEach(creatableCategories, id: \.self) { cat in
                    Button {
                        withAnimation { category = cat }
                    } label: {
                        HStack(spacing: 0) {
                            // Left accent bar — the one colour cue that
                            // reads before the icon/label even register,
                            // same trick the reference picker uses.
                            Rectangle()
                                .fill(cat.tintColor)
                                .frame(width: 5)

                            HStack(spacing: 10) {
                                Image(systemName: cat.symbol)
                                    .font(.system(size: 20))
                                    .foregroundStyle(cat.tintColor)
                                Text(cat.label)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(RexColor.foreground)
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 16)
                            .padding(.horizontal, 14)
                        }
                        .background(RexColor.card)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(RexColor.border, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            // #109 — same entry point the web offers ("Import a collection"),
            // but this one runs the extraction itself rather than deep
            // -linking to the web importer: paste text in, review what came
            // out, save as a Trip or a Collection.
            importCard(
                icon: "doc.text",
                title: "Import from doc",
                detail: "Paste from Notes, a Word doc, or an itinerary."
            ) { activeSheet = .documentImport }

            // Oct 12 — "can we paste in a link to an insta or tiktok video and
            // pull out a Rex (e.g. recipes)." Beside the document import
            // because it is the same move: something you already have,
            // somewhere else, turned into the start of a Rex.
            importCard(
                icon: "link",
                title: "Import from a link",
                detail: "An Instagram or TikTok post \u{2014} recipes, places, anything."
            ) { activeSheet = .linkImport }
        }
        .padding(16)
    }

    /// Both importers look the same because they are the same offer: something
    /// you already have, somewhere else, turned into the start of a Rex.
    ///
    /// Extracted because two of these inline put categoryPicker past what the
    /// type checker will solve — the second card was enough to tip it into
    /// "unable to type-check this expression in reasonable time".
    private func importCard(
        icon: String,
        title: String,
        detail: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: RexSpacing.md) {
                ZStack {
                    RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous)
                        .fill(RexColor.badgeBackground)
                    Image(systemName: icon)
                        .font(.system(size: 20))
                        .foregroundStyle(RexColor.primary)
                }
                .frame(width: 48, height: 48)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(RexFont.display(17, weight: .semibold))
                        .foregroundStyle(RexColor.foreground)
                    Text(detail)
                        .font(RexFont.text(13))
                        .foregroundStyle(RexColor.mutedForeground)
                }
                Spacer()
            }
            .padding(RexSpacing.md)
            .rexCard()
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func form(for category: RexCategory) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            let searchable: Set<RexCategory> = [.place, .event, .book, .movie, .tv, .podcast, .other]
            let searchFirst = searchable.contains(category) && picked == nil && !manualEntry

            // Sept 2 — "rename title → 'Name your trip'". Only trips: for
            // everything else "Title" is still the right word, since you're
            // naming a thing that already exists rather than christening
            // something of your own.
            field(searchFirst ? "Search" : (category == .trip ? "Name your trip" : category == .list ? "Name your list" : "Title"), text: $title,
                  placeholder: searchFirst
                      // Phoebe, 17 Sept: "Shouldn't be 'tvs' should be 'tv'".
                      // Appending an s to the singular label was wrong for
                      // exactly the categories that don't take one.
                      //
                      // Oct 22 — "can we replace the text in the search box
                      // from 'search other' to 'paste a link or search'", then
                      // "unlikely you'd paste a link for podcasts", then
                      // "perhaps 'search or paste a link' for everything other
                      // than 'other'."
                      //
                      // Which is the right shape: both are offered everywhere,
                      // and the order says which one to reach for. A podcast,
                      // a book, a film or a place is found by typing its name,
                      // so search leads and the paste is a quieter second
                      // option. Other is the category whose catalogue is
                      // weakest — it is losing Custom Search entirely — so
                      // there the paste leads.
                      ? (category == .other
                         ? "Paste a link or search…"
                         : "Search \(category.pluralLabel.lowercased()) or paste a link…")
                      : "e.g. \(placeholderTitle(for: category))")
                .onChange(of: title) { _, _ in scheduleSearch(for: category) }

            // Only where a name can mean somewhere — a book called Lisbon is
            // the same book wherever you are. Only while searching, so it is
            // not one more empty box greeting you on a form you have already
            // filled in by hand.
            if searchFirst, category == .place || category == .event {
                nearField(for: category)
            }

            suggestions(for: category)

            if searchFirst {
                // Oct 17 — after the Google incident. A quota refusal and
                // "there is genuinely nothing called that" produced the same
                // empty list, so a working cap looked like a broken app and
                // nobody would ever have reported it. Only shown when the
                // search came back empty *and* Google turned us away, so it
                // never contradicts results that are on screen.
                if hits.isEmpty, !title.trimmingCharacters(in: .whitespaces).isEmpty,
                   !isSearching, GoogleAvailability.isRefusingUs {
                    HStack(alignment: .top, spacing: RexSpacing.sm) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 12))
                            .foregroundStyle(RexColor.mutedForeground)
                        Text("Place search is unavailable right now. You can still add it by hand below \u{2014} everything else works as normal.")
                            .font(RexFont.text(12.5))
                            .foregroundStyle(RexColor.mutedForeground)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, RexSpacing.md)
                    .padding(.vertical, RexSpacing.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RexColor.badgeBackground)
                    .clipShape(RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous))
                }

                // Escape hatch for anything the catalogues don't have.
                Button {
                    manualEntry = true
                } label: {
                    HStack(spacing: RexSpacing.sm) {
                        Image(systemName: "square.and.pencil").font(.system(size: 12))
                        Text("Can't find it? Enter the details manually")
                            .font(RexFont.text(13, weight: .medium))
                    }
                    .foregroundStyle(RexColor.primary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, RexSpacing.md)
                    .background(RexColor.badgeBackground)
                    .clipShape(RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            secondRexPrompt

            if !searchFirst {
            // A list's "kind" chip already says what it's about — a second,
            // generic "Subtitle" box under the name would just be a blank
            // field nobody knows what to put in. Sept 2: a trip drops it
            // too — "Remove Subtitle" — since the date and the itinerary
            // now say everything the subtitle used to.
            //
            // Oct 3 — "I thought we had removed subtitle from Adds?" A place
            // was still showing it, and it's the same blank field: every
            // other category labels it something answerable (Author, Year or
            // director, Venue), while a place got the literal word
            // "Subtitle" sitting directly above the Address box that holds
            // the only thing you'd have put in it.
            if category != .list && category != .trip && category != .place {
                field(subtitleLabel(for: category), text: $subtitle, placeholder: "Optional")
            }

            if category == .place || category == .event {
                field("Address", text: $address, placeholder: "Optional")
            }

            if category == .list {
                listKindChips
            }

            if category == .trip {
                // Sept 2 — "add an optional 'date travelled' field", to the
                // month rather than the day: nobody remembers (or wants to
                // pick) the exact date they got back from Rome, and "March
                // 2026" is what a trip is actually filed under.
                TripDateTravelledField(month: $tripMonth, year: $tripYear)

                VStack(alignment: .leading, spacing: RexSpacing.xs) {
                    Text("Cover photo").font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(RexColor.foreground)
                    PhotoPickerView(photoURLs: $photoURLs, maxPhotos: 1)
                    Text("Just a thumbnail — the trip's card leads with its map.")
                        .font(RexFont.text(11.5))
                        .foregroundStyle(RexColor.mutedForeground)
                }

                TripItineraryBuilderView(
                    entries: $tripEntries,
                    onEditStop: { entry in activeSheet = .editTripStop(entry) },
                    onAddStop: { activeSheet = .addTripStop }
                )

                // The old stops builder carried these two entry points and
                // the new one doesn't, which quietly removed the only way
                // into a document import from the Trip form itself. Same
                // two buttons, moved out here — and the import one now
                // lands back on this very screen, pre-filled, rather than
                // posting a trip behind your back.
                Button {
                    activeSheet = .documentImport
                } label: {
                    Label("Import a trip from a document", systemImage: "doc.text")
                        .font(RexFont.text(13, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, RexSpacing.md)
                        .background(RexColor.badgeBackground)
                        .clipShape(RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous))
                }
                .buttonStyle(.plain)
                .foregroundStyle(RexColor.primary)

                Button {
                    activeSheet = .buildTripFromRex
                } label: {
                    Label("Build a trip from your Rex", systemImage: "square.stack")
                        .font(RexFont.text(13, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, RexSpacing.md)
                        .background(RexColor.badgeBackground)
                        .clipShape(RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous))
                }
                .buttonStyle(.plain)
                .foregroundStyle(RexColor.primary)
            }

            // Nov 22 — "the place form should get the same button the trip
            // form has." The importer pulls several recommendations out of a
            // document and that is as true of a list of places somebody sent
            // you as of an itinerary; the trip form has offered it since
            // #109 and the place form, where most of those lists end up, did
            // not. Same sheet, same destination, worded for places.
            if category == .place {
                Button {
                    activeSheet = .documentImport
                } label: {
                    Label("Import places from a document", systemImage: "doc.text")
                        .font(RexFont.text(13, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, RexSpacing.md)
                        .background(RexColor.badgeBackground)
                        .clipShape(RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous))
                }
                .buttonStyle(.plain)
                .foregroundStyle(RexColor.primary)
            }

            if category == .list {
                // Sept 5 — "update the list inputs so it's similar to the
                // trip input: headings and items in draggable boxes". Same
                // builder the trip uses, in its list mode — the structure
                // is identical, only the wording and the item sheet differ.
                VStack(alignment: .leading, spacing: RexSpacing.xs) {
                    Text("Cover photo").font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(RexColor.foreground)
                    PhotoPickerView(photoURLs: $photoURLs, maxPhotos: 1)
                    rexIconPicker
                }

                TripItineraryBuilderView(
                    entries: $listEntries,
                    mode: .list,
                    onEditStop: { entry in activeSheet = .editListItem(entry) },
                    onAddStop: { activeSheet = .addListItem },
                    // Oct 1 — "free text list, the text is coming up twice in
                    // the first box and again in notes."
                    //
                    // It was: this binding and the Notes box further down were
                    // the same $listNotes, so whatever you typed appeared in
                    // both, and a long paste read as though it had been
                    // duplicated. The Notes box below is the one that stays —
                    // it's labelled, it explains itself, and it's where the
                    // feature was asked for on 10 Sept.
                    freeText: nil
                )

                Button {
                    activeSheet = .documentImport
                } label: {
                    Label("Import a list from a document", systemImage: "doc.text")
                        .font(RexFont.text(13, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, RexSpacing.md)
                        .background(RexColor.badgeBackground)
                        .clipShape(RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous))
                }
                .buttonStyle(.plain)
                .foregroundStyle(RexColor.primary)
            }

            if category == .recipe {
                RecipeEditorView(recipeText: $recipeText, title: $title)
            }

            if case let options = rexOrderedSubcategories(category), !options.isEmpty {
                Text(category == .place ? "Type of place" : "Type")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(RexColor.foreground)
                FlowChips(options: options, selected: $subcategories)
            }

            // Oct 7 — "for restaurants, please can we have a sub-sub-category
            // filter… they should be types of food."
            //
            // Only for somewhere you eat. A cuisine on a museum is a box
            // nobody fills in, and the shapes below are the ones where asking
            // is worth the row. Two is allowed — "things can belong to two
            // sub-sub-categories" — which the chips give for free.
            if category == .place, servesFood {
                Text("Type of food")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(RexColor.foreground)
                FlowChips(options: rexCuisines, selected: $cuisines)

                // Nov 22 — "remove 'dish' line of pills." Type of place and
                // type of food say what somewhere is; a dish is what you
                // happened to order, which belongs in what you wrote about it
                // rather than in a row of chips on the way in. `dishes` is
                // still read and still written by anything that already has
                // one, so nothing already tagged loses its tag.
            }

            // A link to the thing itself: the point of Other (products,
            // services) and useful for places and events. Books, films, TV and
            // podcasts come from a catalogue with their own page, so a link
            // field there is just another box to ignore. A list isn't a single
            // thing to link to either.
            // Sept 2: a trip drops it as well — "remove link (that can be
            // inputted through notes)".
            if ![.book, .movie, .tv, .podcast, .list, .trip].contains(category) {
                field("Link (optional)", text: $productLink, placeholder: "https://…")
                    .onChange(of: productLink) { _, link in
                        Task { await lookUpLinkedImage(link) }
                    }
                    .textInputAutocapitalization(.never)
            }

            // Nov 9 — "No option to add an alert for tickets here."
            //
            // Ticket reminders have been built end to end since 12 October —
            // the column, the cron job, the push copy, a "Remind me" button —
            // and had been used exactly zero times. Not because nobody wanted
            // them: because the only place to enter an on-sale time was a
            // quiet text button on the event's own page, which you reach by
            // posting the event and then going back into it. The intent is
            // here, at the moment somebody is typing in an event they are
            // excited about, so the field is here too.
            if category == .event {
                ticketsOnSaleField
            }

            // A list is always just "posted" — there's no done-vs-want-to-try
            // state for a container, and ListDetailView never shows the
            // container's own rating, only its items'. So it gets its own
            // simple note field instead of the full rated/want picker below.
            if category == .list {
                Text("Why are you Rex\u{2019}ing it?").font(.system(size: 14, weight: .semibold)).foregroundStyle(RexColor.foreground)
                TextField("What's this list for?", text: $note, axis: .vertical)
                    .lineLimit(2...4)
                    .padding(12)
                    .background(RexColor.card)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(RexColor.border, lineWidth: 1))
                noteMentionPicker

                // Sept 10 — "a free text 'Notes' box at the bottom of lists
                // so if the app can't work out what is in the list as it is
                // misc, you have the opportunity to post free text instead".
                // Last thing before Post on purpose: it's the catch-all for
                // whatever the items above couldn't hold. A list can be all
                // notes and no items, and still posts.
                VStack(alignment: .leading, spacing: RexSpacing.xs) {
                    Text("Notes").font(.system(size: 14, weight: .semibold)).foregroundStyle(RexColor.foreground)
                    Text("Anything that doesn't fit an item — tips, commentary, the whole story. Shows on the list's page.")
                        .font(RexFont.text(12))
                        .foregroundStyle(RexColor.mutedForeground)
                    TextField("Write as much as you like…", text: $listNotes, axis: .vertical)
                        .lineLimit(5...20)
                        .padding(12)
                        .background(RexColor.card)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(RexColor.border, lineWidth: 1))

                    organiseNotesControls
                }
                .padding(.top, RexSpacing.sm)

                // Oct 5 — "enable admins to post all types of content as Rex
                // (incl lists and trips)." This toggle only ever existed in
                // the branch below, which trips and lists never reach — so the
                // two kinds of post the Rex account most wants to make, a
                // curated list and an itinerary, were the two it couldn't.
                if isAdmin, officialAccountId != nil {
                    postAsRexSection
                }
            } else {

            modePicker(for: category)

            if mode == .want {
                Text("Why? (optional)").font(.system(size: 14, weight: .semibold)).foregroundStyle(RexColor.foreground)
                // Oct 4 — "a little buggy when I was typing in my
                // descriptions — if I went over two lines of text I couldn't
                // scroll down and see what I was writing as I was typing."
                // The box stopped growing after four lines and then scrolled
                // its own contents under the caret. Letting it grow to twelve
                // means almost nothing hits the ceiling, and the form scrolls
                // to follow it the way it does for every other field.
                TextField("Who told you about it, what caught your eye…", text: $note, axis: .vertical)
                    .lineLimit(2...12)
                    .padding(12)
                    .background(RexColor.card)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(RexColor.border, lineWidth: 1))
                noteMentionPicker
                Text("This goes in your friends' feed so they can chime in.")
                    .font(RexFont.text(12))
                    .foregroundStyle(RexColor.mutedForeground)

                // Nov 8 — the tag list, which a want did not have.
                //
                // Oct 15 said it should: "also need to be able to tag someone
                // in a want to try", and argued the want is the more useful
                // half — "went here with Phoebe" is a fact you record
                // afterwards, "shall we go, Phoebe?" is why you wrote the
                // want down at all. The picker was never actually moved, so
                // it stayed inside the rated branch.
                //
                // It has to be here now rather than later, because the @
                // picker above writes into the same set. Without this, an @
                // on a want would tag somebody with nothing on screen saying
                // so and no way to take it back.
                Text("Tag friends (optional)")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(RexColor.foreground)
                FriendTagPickerView(selectedIds: $taggedFriendIds)

                // Oct 3 — "Can't add a photo to a want-to-try." A want is the
                // kind of Rex most likely to start life as a screenshot — a
                // menu someone sent you, a book cover, a shopfront — and it
                // was the only kind with nowhere to put one.
                Text("Photos (optional)")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(RexColor.foreground)
                PhotoPickerView(photoURLs: $photoURLs)
            }

            if mode == .rated {
                Text("Your rating").font(.system(size: 14, weight: .semibold)).foregroundStyle(RexColor.foreground)
                RexRatingPicker(value: $rating)

                Text("Note").font(.system(size: 14, weight: .semibold)).foregroundStyle(RexColor.foreground)
                // See the note box above — a description that outgrew five
                // lines started scrolling under the caret.
                // Nov 16 — "you still can't tag people in comments", and
                // "when I'm typing the box of text is hidden by the keyboard".
                // One bug, reported twice.
                //
                // The id used to be on the TextField alone, and scrollToNote
                // anchors it .bottom — the field's bottom edge to the bottom
                // of the visible area. The picker renders immediately below
                // that edge, so it was scrolled exactly off-screen every
                // time: present, laid out, drawn, and never once visible.
                // Typing @ did nothing because nothing appeared to do it.
                //
                // Both carry the id now, so what gets anchored is the field
                // and whatever is under it. With no @ part-typed the group is
                // just the field again and the behaviour is unchanged.
                VStack(alignment: .leading, spacing: RexSpacing.xs) {
                    TextField("What did you love about it?", text: $note, axis: .vertical)
                        .lineLimit(3...14)
                        .focused($noteFocused)
                        .padding(12)
                        .background(RexColor.card)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(RexColor.border, lineWidth: 1))
                    noteMentionPicker
                }
                .id(Self.noteFieldID)

                // A trip already set its single cover photo up top, and its
                // carousel is built from its stops' photos — so no second,
                // contradictory multi-photo picker down here.
                if category != .trip {
                    Text("Photos").font(.system(size: 14, weight: .semibold)).foregroundStyle(RexColor.foreground)
                    PhotoPickerView(photoURLs: $photoURLs)
                }

                if isAdmin, officialAccountId != nil {
                    postAsRexSection
                }

                // Oct 15 — "also need to be able to tag someone in a want to
                // try." This sat inside the rated-only half of the form, so a
                // want had no way to say who you want to go with — which is
                // arguably the more useful half: "went here with Phoebe" is a
                // fact you record afterwards, "shall we go, Phoebe?" is why
                // you wrote the want down at all.
                Text("Tag friends (optional)").font(.system(size: 14, weight: .semibold)).foregroundStyle(RexColor.foreground)
                FriendTagPickerView(selectedIds: $taggedFriendIds)

                Toggle(isOn: $anonymous) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Post anonymously")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(RexColor.foreground)
                        Text("Your name won't show. It still counts toward your Rex.")
                            .font(RexFont.text(12))
                            .foregroundStyle(RexColor.mutedForeground)
                    }
                }
                .tint(RexColor.primary)

                // Oct 4 — "want a 'hide from feed' toggle on all cards."
                //
                // show_in_feed has existed on the table since lists were
                // built, where every imported item is hidden so one document
                // doesn't post forty cards. It was never offered for an
                // ordinary Rex, so the only way to record something privately
                // was not to record it. Keeping a note of somewhere you went
                // isn't always an announcement.
                Toggle(isOn: $hiddenFromFeed) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Keep it off the feed")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(RexColor.foreground)
                        Text("Still yours, still on your map and in your collections — just not announced.")
                            .font(RexFont.text(12))
                            .foregroundStyle(RexColor.mutedForeground)
                    }
                }
                .tint(RexColor.primary)
            }
            }

            if let errorMessage {
                Text(errorMessage).font(.footnote).foregroundStyle(RexColor.destructive)
            }

            if let postingProgress {
                Text(postingProgress).font(.footnote).foregroundStyle(RexColor.mutedForeground)
            }

            Button(action: { Task { await post(category: category) } }) {
                if isSaving {
                    ProgressView().tint(RexColor.primaryForeground).frame(maxWidth: .infinity)
                } else {
                    Text(editingTripRecId != nil || editingListRecId != nil
                         ? "Save changes"
                         : (mode == .rated ? "Post" : addToWantLabel(for: category)))
                        .fontWeight(.semibold).frame(maxWidth: .infinity)
                }
            }
            .frame(height: 48)
            .background(canPost ? RexColor.primary : RexColor.primary.opacity(0.4))
            .foregroundStyle(RexColor.primaryForeground)
            .clipShape(Capsule())
            .disabled(isSaving || !canPost)
            .padding(.top, 6)

            // Trips and lists only: both are built up over several sittings
            // and published when they're finished. A single Rex is a one-shot
            // post; there's nothing to draft. (Sept 18 — "need to be able to
            // save lists as drafts".)
            if (category == .trip || category == .list) && mode == .rated,
               // Not while editing — see canSaveDraft for why.
               editingTripRecId == nil, editingListRecId == nil {
                Button {
                    Task { await post(category: category, asDraft: true) }
                } label: {
                    Text("Save as draft").font(RexFont.text(14, weight: .semibold))
                }
                .foregroundStyle(RexColor.primary)
                .disabled(isSaving || title.trimmingCharacters(in: .whitespaces).isEmpty)
                .frame(maxWidth: .infinity)
                .padding(.top, 4)
            }
            }
        }
        .padding(16)
    }

    /// Posting as Rex, for the three of us. Deliberately plain and a little
    /// stark — it should never be possible to post as Rex by accident, or to
    /// not notice that you have.
    private var postAsRexSection: some View {
        VStack(alignment: .leading, spacing: RexSpacing.sm) {
            Toggle(isOn: $postAsRex.animation()) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Post as Rex")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(RexColor.foreground)
                    Text("Posts from the Rex account instead of yours. Everyone sees it.")
                        .font(RexFont.text(12))
                        .foregroundStyle(RexColor.mutedForeground)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(RexColor.primary)

            if postAsRex {
                Toggle(isOn: $scheduleRexPost.animation()) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Schedule it")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(RexColor.foreground)
                        Text("Held back until then, then posted for you.")
                            .font(RexFont.text(12))
                            .foregroundStyle(RexColor.mutedForeground)
                    }
                }
                .tint(RexColor.primary)

                if scheduleRexPost {
                    DatePicker(
                        "Goes out",
                        selection: $rexPostDate,
                        in: Date()...,
                        displayedComponents: [.date, .hourAndMinute]
                    )
                    .font(RexFont.text(14))
                    .tint(RexColor.primary)
                    // It publishes on the quarter hour, so a time is a
                    // promise of "around then", not to the minute.
                    Text("Goes out within about fifteen minutes of that time.")
                        .font(RexFont.text(12))
                        .foregroundStyle(RexColor.mutedForeground)
                }
            }
        }
        .padding(RexSpacing.md)
        .background(RexColor.badgeBackground)
        .clipShape(RoundedRectangle(cornerRadius: RexRadius.card, style: .continuous))
    }

    /// Live results from the external catalogues. Hidden once the user picks
    /// something, so the form stops nagging.
    @ViewBuilder
    private func suggestions(for category: RexCategory) -> some View {
        let searchable: Set<RexCategory> = [.place, .event, .book, .movie, .tv, .podcast, .other]

        if searchable.contains(category) {
            if let picked {
                HStack(spacing: RexSpacing.md) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(RexColor.primary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(picked.title)
                            .font(RexFont.text(14, weight: .semibold))
                            .foregroundStyle(RexColor.foreground)
                            .lineLimit(1)
                        if let sub = picked.address ?? picked.subtitle, !sub.isEmpty {
                            Text(sub)
                                .font(RexFont.text(12))
                                .foregroundStyle(RexColor.mutedForeground)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    Button("Change") {
                        self.picked = nil
                        hits = []
                    }
                    .font(RexFont.text(12, weight: .semibold))
                    .foregroundStyle(RexColor.primary)
                }
                .padding(RexSpacing.md)
                .background(RexColor.badgeBackground)
                .clipShape(RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous))
            } else if isSearching || !hits.isEmpty {
                VStack(spacing: 0) {
                    if isSearching && hits.isEmpty {
                        HStack(spacing: RexSpacing.sm) {
                            ProgressView().controlSize(.small)
                            Text("Searching…")
                                .font(RexFont.text(13))
                                .foregroundStyle(RexColor.mutedForeground)
                            Spacer()
                        }
                        .padding(RexSpacing.md)
                    }
                    // "You should be able to scroll down the list of
                    // suggestions if it's a generic title and the initial
                    // one doesn't come up" — this used to hard-cap at 6 with
                    // no way to reach anything past that, silently dropping
                    // real results a search provider (up to 15 from
                    // OpenLibrary/iTunes, 10 from Places) already returned.
                    // Capped-height ScrollView instead of a bare list: all
                    // of `hits` is reachable now, without letting a big
                    // result set push the rest of the form far off-screen.
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(hits) { hit in
                                Button {
                                    apply(hit)
                                } label: {
                                    HStack(spacing: RexSpacing.md) {
                                        thumb(hit)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(hit.title)
                                                .font(RexFont.text(14, weight: .medium))
                                                .foregroundStyle(RexColor.foreground)
                                                .lineLimit(1)
                                            if let sub = hit.address ?? hit.subtitle, !sub.isEmpty {
                                                Text(sub)
                                                    .font(RexFont.text(12))
                                                    .foregroundStyle(RexColor.mutedForeground)
                                                    .lineLimit(1)
                                            }
                                        }
                                        Spacer(minLength: RexSpacing.sm)
                                        // Oct 3 — "An already-Rex'd place
                                        // isn't flagged while typing. It
                                        // should come up as already Rex'd,
                                        // like in trips." Trips and lists have
                                        // shown this since they were built;
                                        // the main Add form, which is where
                                        // most Rex are made, never did — so
                                        // the one screen most likely to
                                        // produce a duplicate was the one
                                        // place that didn't warn you.
                                        if alreadyRexdTitles.contains(hit.title.lowercased()) {
                                            Text("Already Rex'd")
                                                .font(RexFont.text(10, weight: .semibold))
                                                .foregroundStyle(RexColor.badgeForeground)
                                                .padding(.horizontal, 7).padding(.vertical, 3)
                                                .background(RexColor.badgeBackground)
                                                .clipShape(Capsule())
                                        }
                                    }
                                    .padding(.horizontal, RexSpacing.md)
                                    .padding(.vertical, RexSpacing.sm)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if hit.id != hits.last?.id {
                                    Rectangle().fill(RexColor.divider).frame(height: 1)
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 280)
                }
                .background(RexColor.card)
                .clipShape(RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous)
                        .stroke(RexColor.border, lineWidth: 1)
                )
            }
        }
    }

    @ViewBuilder
    private func thumb(_ hit: RexSearchHit) -> some View {
        Group {
            if let s = hit.imageURL, let url = URL(string: s) {
                // Plain AsyncImage silently never loads a Google Places
                // photo — see GoogleSafeAsyncImage for why.
                GoogleSafeAsyncImage(url: url) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    RexColor.muted
                }
            } else {
                RexColor.muted
            }
        }
        .frame(width: 34, height: 34)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func apply(_ hit: RexSearchHit) {
        searchTask?.cancel()
        searchTask = nil
        picked = hit
        // Google returns the place name in displayName, so its "subtitle" is
        // the address rather than an author/year.
        if hit.externalSource == "google_places" {
            address = hit.address ?? ""
            // Nov 9 — "the play should be the dominant title, not the
            // theatre."
            //
            // For a place, the place is the thing, so the venue's name is the
            // title and overwriting what was typed is right. For an event it
            // is the opposite: the venue is where the event is, not what it
            // is. Picking "Young Vic" off the search was replacing the event
            // somebody had typed, so the feed card led with the theatre and
            // pushed "Eurotrash Play" into the grey line underneath.
            //
            // The venue goes where the form already asks for it — the field
            // labelled "Venue, date, or type" for events, which is subtitle —
            // and only when it is empty, so a typed "Thursday 7pm" survives
            // being given an address.
            let typedTitle = title.trimmingCharacters(in: .whitespaces)
            if category == .event, !typedTitle.isEmpty {
                if subtitle.trimmingCharacters(in: .whitespaces).isEmpty {
                    subtitle = hit.title
                }
            } else {
                title = hit.title
                subtitle = ""
            }
        } else {
            title = hit.title
            subtitle = hit.subtitle ?? ""
        }
        // #73 — a picked web result for "Other"/Stuff carries its own page
        // link; everything else leaves productLink alone (nil for them).
        if let productURL = hit.productURL {
            productLink = productURL
        }
        hits = []
    }

    /// Oct 12 — fills this form in from a pasted Instagram or TikTok post.
    ///
    /// Fills in, rather than posts. Everything here came from a caption read
    /// by a model, and the person is better placed than either of us to say
    /// whether it got the dish right — so it lands in the same fields they
    /// would have typed, with the post kept as the link so the Rex can always
    /// be traced back to where it came from.
    ///
    /// A place is the exception and goes into the search box rather than the
    /// title: a caption says "this spot in Lisbon", and what we want on the
    /// map is the real venue with its address and coordinates, which only the
    /// normal place search can give. So the name is typed in for them and the
    /// search runs itself.
    private func apply(_ found: ExtractedLink) {
        let incoming = RexCategory(rawType: found.category)
        if category == nil { category = incoming }

        if incoming == .place, let hint = found.searchHint, !hint.isEmpty {
            title = hint
            scheduleSearch(for: .place)
        } else {
            title = found.title
        }

        if let recipe = found.recipeText, !recipe.isEmpty {
            recipeText = recipe
        }
        if let incomingNote = found.note, !incomingNote.isEmpty, note.isEmpty {
            note = incomingNote
        }
        if productLink.isEmpty { productLink = found.sourceUrl }

        // Instagram publishes only the first 400 characters of a caption to
        // anything reading the page, so a long method arrives cut off. Said
        // here because the alternative is a recipe that looks whole and ends
        // halfway through step four.
        if found.truncated {
            errorMessage = "Instagram only gives out the first part of a caption \u{2014} check the end of this one and paste anything missing."
        }
    }

    /// Oct 14 — where this trip already is: the first stop that has
    /// coordinates. Enough to put a search in the right country, which is the
    /// whole complaint, and cheaper than averaging a route that may span one.
    private var tripCentre: (lat: Double, lng: Double)? {
        for entry in tripEntries {
            if case .stop(let stop) = entry.kind, let lat = stop.lat, let lng = stop.lng {
                return (lat, lng)
            }
        }
        return nil
    }

    /// "Near" — the town the search should lean towards.
    ///
    /// Sits under the search box rather than beside it: a name and a place
    /// side by side on a phone gives both of them half a line, and the name
    /// is the one people type most of.
    @ViewBuilder
    private func nearField(for category: RexCategory) -> some View {
        VStack(alignment: .leading, spacing: RexSpacing.xs) {
            HStack(spacing: RexSpacing.sm) {
                Image(systemName: "mappin.and.ellipse")
                    .font(.system(size: 13))
                    .foregroundStyle(RexColor.mutedForeground)
                TextField("Near (e.g. London)", text: $searchNear)
                    .font(RexFont.text(14))
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                if !searchNear.isEmpty {
                    Button {
                        searchNear = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(RexColor.mutedForeground)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(RexColor.card)
            .clipShape(RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous)
                    .stroke(RexColor.border, lineWidth: 1)
            )
        }
        .onChange(of: searchNear) { _, town in
            nearTask?.cancel()
            // Cleared on purpose: back to the Europe rectangle, and don't
            // offer the old town again next time.
            if town.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                nearCoord = nil
                RexNearby.remembered = ""
                scheduleSearch(for: category)
                return
            }
            nearTask = Task {
                // Apple's geocoder is rate-limited at about a request a
                // second, so this waits longer than the search debounce: a
                // town is typed once and the search behind it can wait for it.
                try? await Task.sleep(nanoseconds: 700_000_000)
                if Task.isCancelled { return }
                let found = await RexNearby.coordinate(for: town)
                if Task.isCancelled { return }
                await MainActor.run {
                    nearCoord = found
                    // Only somewhere we could actually place is worth
                    // offering back next time — "Lond" helps nobody.
                    if found != nil { RexNearby.remembered = town }
                    // Whatever is already typed, now with somewhere to be.
                    scheduleSearch(for: category)
                }
            }
        }
        .task {
            // The remembered town arrives as text; it needs resolving once
            // before the first search can use it.
            if nearCoord == nil, !searchNear.isEmpty {
                nearCoord = await RexNearby.coordinate(for: searchNear)
            }
        }
    }

    /// Debounced so we're not firing a request per keystroke.
    private func scheduleSearch(for category: RexCategory) {
        searchTask?.cancel()
        guard picked == nil else { return }
        let term = title
        guard term.trimmingCharacters(in: .whitespaces).count >= 2 else {
            hits = []
            isSearching = false
            return
        }
        isSearching = true
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if Task.isCancelled { return }
            // Your own Rex are looked up alongside the catalogue, on the same
            // debounce, so the badge arrives with the rows rather than
            // flickering in a moment later.
            // nil is "no hint", not a failure: the search still runs and
            // falls back to the Europe rectangle, exactly as it did before
            // this box existed.
            async let catalogue = RexSearch.search(category: category, query: term, near: nearCoord)
            async let mine = (try? await RexAPI.shared.searchMyRexItems(query: term)) ?? []
            let (results, myHits) = await (catalogue, mine)
            if Task.isCancelled { return }
            let myTitles = Set(myHits.map { $0.hit.title.lowercased() })
            await MainActor.run {
                // Sept 23 — a result that lands after something was picked is
                // stale, and putting the list back is what made people tap a
                // suggestion twice. See AddTripStopSheet for the full note.
                isSearching = false
                guard picked == nil else { return }
                hits = results
                alreadyRexdTitles = myTitles
            }
        }
    }

    @ViewBuilder
    private func modePicker(for category: RexCategory) -> some View {
        let wantLabel: String = {
            switch category {
            case .place: return "Want to visit"
            case .movie, .tv: return "Want to watch"
            default: return "Want to try"
            }
        }()
        HStack(spacing: 8) {
            modeButton("I've done it", isSelected: mode == .rated) { mode = .rated }
            modeButton(wantLabel, isSelected: mode == .want) { mode = .want }
        }
    }

    private func modeButton(_ label: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 13, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(isSelected ? RexColor.primary : RexColor.card)
                .foregroundStyle(isSelected ? RexColor.primaryForeground : RexColor.foreground)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(RexColor.border, lineWidth: isSelected ? 0 : 1))
        }
        .buttonStyle(.plain)
    }

    // Same single-select chip row as ImportReviewView's "What kind of list
    // is this?" — kept visually and behaviorally identical so a list looks
    // the same whether it was typed by hand here or came in from a pasted
    // document.
    private var listKindChips: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("What kind of list is this?")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(RexColor.foreground)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: RexSpacing.sm) {
                    // Sept 5 — "under 'what kind of list is this?' allow a
                    // free text box". The stock kinds cover the common
                    // cases; anything you've typed yourself joins them as a
                    // chip so it can be selected and deselected like the rest.
                    ForEach(offeredListKinds, id: \.self) { kind in
                        let isOn = listKind == kind
                        Button(kind) { listKind = kind }
                            .font(RexFont.text(13, weight: isOn ? .semibold : .regular))
                            .foregroundStyle(isOn ? RexColor.primaryForeground : RexColor.foreground)
                            .padding(.horizontal, RexSpacing.md)
                            .padding(.vertical, 7)
                            .background(isOn ? RexColor.primary : RexColor.card)
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(isOn ? RexColor.primary : RexColor.border, lineWidth: 1))
                    }
                    Button("+ Add your own") { showingCustomListKind = true }
                        .font(RexFont.text(13))
                        .foregroundStyle(RexColor.primary)
                        .padding(.horizontal, RexSpacing.md)
                        .padding(.vertical, 7)
                        .background(RexColor.card)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(RexColor.border, lineWidth: 1))
                }
            }
            if showingCustomListKind {
                HStack(spacing: RexSpacing.sm) {
                    TextField("e.g. Baby shower", text: $customListKind)
                        .padding(10)
                        .background(RexColor.card)
                        .clipShape(RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous)
                                .stroke(RexColor.border, lineWidth: 1)
                        )
                    Button("Add") {
                        let trimmed = customListKind.trimmingCharacters(in: .whitespaces)
                        guard !trimmed.isEmpty else { return }
                        listKind = trimmed
                        customListKind = ""
                        showingCustomListKind = false
                    }
                    .font(RexFont.text(14, weight: .semibold))
                    .foregroundStyle(RexColor.primary)
                }
            }
        }
    }

    /// The stock kinds, plus a custom one already chosen so it stays visible.
    private var offeredListKinds: [String] {
        rexListKinds.contains(listKind) ? rexListKinds : rexListKinds + [listKind]
    }

    private func field(_ label: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 14, weight: .semibold)).foregroundStyle(RexColor.foreground)
            TextField(placeholder, text: text)
                .padding(12)
                .background(RexColor.card)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(RexColor.border, lineWidth: 1))
        }
    }

    private func subtitleLabel(for category: RexCategory) -> String {
        switch category {
        case .book: return "Author"
        case .movie, .tv: return "Year or director"
        case .podcast: return "Host or network"
        case .recipe: return "Cookbook, chef, or source"
        case .event: return "Venue, date, or type"
        default: return "Subtitle"
        }
    }

    private func addToWantLabel(for category: RexCategory) -> String {
        switch category {
        case .place: return "Add to want to visit"
        case .movie, .tv: return "Add to want to watch"
        default: return "Add to want to try"
        }
    }

    /// Sept 2 — "add an optional 'date travelled' field ... (but perhaps to
    /// the month / year)". Two wheels rather than a full date picker: a
    /// trip is remembered as "March 2026", and asking for a day you'd have
    /// to look up is friction for no gain. Clears back to nothing, since
    /// the whole field is optional.
    private struct TripDateTravelledField: View {
        @Binding var month: Int?
        @Binding var year: Int?

        private static let monthNames = Calendar.current.monthSymbols
        private var years: [Int] {
            let thisYear = Calendar.current.component(.year, from: Date())
            return Array((thisYear - 30)...(thisYear + 2)).reversed()
        }

        var body: some View {
            VStack(alignment: .leading, spacing: RexSpacing.xs) {
                HStack {
                    Text("Date travelled").font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(RexColor.foreground)
                    Text("optional").font(RexFont.text(13)).foregroundStyle(RexColor.placeholder)
                    Spacer()
                    if month != nil || year != nil {
                        Button("Clear") { month = nil; year = nil }
                            .font(RexFont.text(13, weight: .medium))
                            .foregroundStyle(RexColor.primary)
                    }
                }
                HStack(spacing: RexSpacing.sm) {
                    Menu {
                        ForEach(Array(Self.monthNames.enumerated()), id: \.offset) { index, name in
                            Button(name) { month = index + 1 }
                        }
                    } label: {
                        pickerLabel(month.map { Self.monthNames[$0 - 1] } ?? "Month")
                    }
                    Menu {
                        ForEach(years, id: \.self) { y in
                            Button(String(y)) { year = y }
                        }
                    } label: {
                        pickerLabel(year.map(String.init) ?? "Year")
                    }
                }
            }
        }

        private func pickerLabel(_ text: String) -> some View {
            HStack {
                Text(text)
                    .font(RexFont.text(15))
                    .foregroundStyle(text == "Month" || text == "Year" ? RexColor.placeholder : RexColor.foreground)
                Spacer()
                Image(systemName: "chevron.down").font(.system(size: 11)).foregroundStyle(RexColor.mutedForeground)
            }
            .padding(12)
            .background(RexColor.card)
            .clipShape(RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous)
                    .stroke(RexColor.border, lineWidth: 1)
            )
        }
    }

    private func placeholderTitle(for category: RexCategory) -> String {
        switch category {
        case .place: return "Dishoom"
        case .book: return "The Hobbit"
        case .movie: return "Inception"
        case .tv: return "Breaking Bad"
        case .podcast: return "This American Life"
        case .recipe: return "Koshari"
        case .event: return "Glastonbury"
        case .trip: return "Rome Weekend with the Girls"
        default: return "Title"
        }
    }

    /// The itinerary flattened back to stops, each tagged with whichever
    /// heading sits above it. Empty headings drop out here — see
    /// ItineraryEntry.resolvedStops.
    private var resolvedTripStops: [DraftStop] { tripEntries.resolvedStops }

    /// Saves an edit to an already-posted trip: the trip's own fields, then
    /// the itinerary as a diff against what it had when the editor opened.
    ///
    /// Deliberately not a delete-and-recreate: a stop is a real Rex with
    /// its own likes, comments and saves attached, so rebuilding the trip
    /// from scratch every save would quietly destroy all of that. Stops
    /// that survived are updated in place, only genuinely removed ones are
    /// deleted, and order is re-stamped across the lot (created_at is what
    /// orders stops — see TripDetailView.moveStop, which has always worked
    /// this way).
    private func saveTripEdits() async {
        guard let tripRecId = editingTripRecId, let tripItemId = editingTripItemId else { return }
        isSaving = true
        errorMessage = nil
        do {
            postingProgress = "Saving trip…"
            // Oct 18 — tags, only when they changed. setTaggedFriends
            // deletes and re-inserts, and an insert fires the notify
            // trigger, so an unconditional rewrite would tell someone
            // they had been tagged again every time the trip was saved.
            if taggedFriendIds != originalTaggedFriendIds {
                try? await RexAPI.shared.setTaggedFriends(
                    recommendationId: tripRecId, userIds: Array(taggedFriendIds)
                )
                originalTaggedFriendIds = taggedFriendIds
            }
            let trimmedTitle = title.trimmingCharacters(in: .whitespaces)
            try await RexAPI.shared.updateItemTitle(itemId: tripItemId, title: trimmedTitle)
            try await RexAPI.shared.updateItemSubtitle(itemId: tripItemId, subtitle: tripDateText)
            try await RexAPI.shared.updateItemGenre(
                itemId: tripItemId,
                genre: genreValue
            )
            // Cover photo lives on the item (the thumbnail), not on the
            // recommendation — same rule as posting, see post().
            try await RexAPI.shared.updateItemImageURL(itemId: tripItemId, imageURL: photoURLs.first)
            try await RexAPI.shared.updateRecommendation(
                id: tripRecId,
                rating: rating,
                note: note.isEmpty ? nil : note,
                photoURLs: [],
                tags: []
            )

            let stops = resolvedTripStops
            let keptIds = Set(stops.compactMap { $0.existingRecId })
            for removed in originalStopRecIds.subtracting(keptIds) {
                try? await RexAPI.shared.deleteRecommendation(id: removed)
            }

            // created_at drives stop order, so a rearranged itinerary needs
            // re-stamping onto an increasing sequence. Only a rearranged one,
            // though: re-stamping resets every stop's posted time, which shows
            // on every card, so doing it on every save was rewriting history
            // for stops nobody had touched.
            let orderNow = stops.compactMap { $0.existingRecId }
            let orderChanged = orderNow != originalStopOrder.filter { keptIds.contains($0) }
                || stops.contains { $0.existingRecId == nil }
            let base = Date().addingTimeInterval(-Double(stops.count))
            let formatter = ISO8601DateFormatter()
            for (index, stop) in stops.enumerated() {
                let stamp = formatter.string(from: base.addingTimeInterval(Double(index)))
                if let recId = stop.existingRecId, let itemId = stop.existingItemId {
                    // Only what actually changed. Five writes per stop on every
                    // save meant a twenty-stop trip made a hundred requests and
                    // crawled through "Saving stop 1 of 20…" whether or not
                    // anything had been edited.
                    let before = originalStops[recId]
                    var wrote = false
                    if before?.title != stop.title {
                        try? await RexAPI.shared.updateItemTitle(itemId: itemId, title: stop.title)
                        wrote = true
                    }
                    if before?.genre != stop.genre {
                        try? await RexAPI.shared.updateItemGenre(itemId: itemId, genre: stop.genre)
                        wrote = true
                    }
                    if before?.rating != stop.rating || before?.note != stop.note
                        || before?.photoURL != stop.photoURL {
                        try? await RexAPI.shared.updateRecommendation(
                            id: recId,
                            rating: stop.rating,
                            note: stop.note.isEmpty ? nil : stop.note,
                            photoURLs: [stop.photoURL].compactMap { $0 },
                            tags: []
                        )
                        wrote = true
                    }
                    if before?.section != stop.section {
                        try? await RexAPI.shared.setTripSection(recommendationId: recId, section: stop.section)
                        wrote = true
                    }
                    if orderChanged {
                        try? await RexAPI.shared.setRecommendationCreatedAt(id: recId, createdAt: stamp)
                        wrote = true
                    }
                    if wrote { postingProgress = "Saving stop \(index + 1) of \(stops.count)…" }
                } else {
                    let stop = await geocodedIfNeeded(stop)
                    let newItemId = try await RexAPI.shared.createItem(
                        type: stop.type.rawValue,
                        title: stop.title,
                        subtitle: stop.subtitle,
                        address: stop.address,
                        genre: stop.genre,
                        externalId: stop.externalId,
                        externalSource: stop.externalSource,
                        imageURL: stop.imageURL,
                        lat: stop.lat,
                        lng: stop.lng
                    )
                    let newRecId = try await RexAPI.shared.createRecommendation(
                        itemId: newItemId,
                        rating: stop.rating,
                        note: stop.note.isEmpty ? nil : stop.note,
                        photoURLs: [stop.photoURL].compactMap { $0 },
                        tripId: tripRecId,
                        tripSection: stop.section,
                        returningId: true
                    )
                    try? await RexAPI.shared.setRecommendationCreatedAt(id: newRecId, createdAt: stamp)
                }
            }
            postingProgress = nil
            onDone()
        } catch {
            postingProgress = nil
            errorMessage = error.localizedDescription
        }
        isSaving = false
    }

    /// Same shape as saveTripEdits, for a list: items that survived are
    /// updated in place (each is a real Rex with its own likes and saves),
    /// removed ones deleted, new ones created, and order re-stamped onto
    /// created_at, which is what fetchListItems orders by.
    private func saveListEdits() async {
        guard let listRecId = editingListRecId, let listItemId = editingListItemId else { return }
        isSaving = true
        errorMessage = nil
        do {
            postingProgress = "Saving list…"
            // Oct 18 — tags, only when they changed. setTaggedFriends
            // deletes and re-inserts, and an insert fires the notify
            // trigger, so an unconditional rewrite would tell someone
            // they had been tagged again every time the list was saved.
            if taggedFriendIds != originalTaggedFriendIds {
                try? await RexAPI.shared.setTaggedFriends(
                    recommendationId: listRecId, userIds: Array(taggedFriendIds)
                )
                originalTaggedFriendIds = taggedFriendIds
            }
            try await RexAPI.shared.updateItemTitle(itemId: listItemId, title: title.trimmingCharacters(in: .whitespaces))
            try await RexAPI.shared.updateItemGenre(itemId: listItemId, genre: listKind)
            try await RexAPI.shared.updateItemImageURL(itemId: listItemId, imageURL: photoURLs.first ?? listIconURL)
            try await RexAPI.shared.updateRecommendation(
                id: listRecId,
                rating: rating,
                note: note.isEmpty ? nil : note,
                photoURLs: [],
                tags: []
            )
            try? await RexAPI.shared.updateLongNote(recommendationId: listRecId, text: listNotes)

            let items = listEntries.resolvedStops
            let keptIds = Set(items.compactMap { $0.existingRecId })
            for removed in originalListItemRecIds.subtracting(keptIds) {
                try? await RexAPI.shared.deleteRecommendation(id: removed)
            }

            let base = Date().addingTimeInterval(-Double(items.count))
            let formatter = ISO8601DateFormatter()
            for (index, item) in items.enumerated() {
                postingProgress = "Saving item \(index + 1) of \(items.count)…"
                let stamp = formatter.string(from: base.addingTimeInterval(Double(index)))
                if let recId = item.existingRecId, let itemId = item.existingItemId {
                    try? await RexAPI.shared.updateItemTitle(itemId: itemId, title: item.title)
                    try? await RexAPI.shared.updateItemImageURL(itemId: itemId, imageURL: item.photoURL ?? item.imageURL)
                    try? await RexAPI.shared.setListSection(recommendationId: recId, section: item.section)
                    try? await RexAPI.shared.setRecommendationCreatedAt(id: recId, createdAt: stamp)
                } else {
                    let item = await geocodedIfNeeded(item)
                    let newItemId = try await RexAPI.shared.createItem(
                        type: item.type.rawValue,
                        title: item.title,
                        subtitle: item.subtitle,
                        address: item.address,
                        genre: item.genre,
                        linkURL: item.linkURL,
                        externalId: item.externalId,
                        externalSource: item.externalSource,
                        imageURL: item.photoURL ?? item.imageURL,
                        lat: item.lat,
                        lng: item.lng
                    )
                    let newRecId = try await RexAPI.shared.createRecommendation(
                        itemId: newItemId,
                        rating: item.rating,
                        note: item.note.isEmpty ? nil : item.note,
                        listId: listRecId,
                        listSection: item.section,
                        showInFeed: false,
                        returningId: true
                    )
                    try? await RexAPI.shared.setRecommendationCreatedAt(id: newRecId, createdAt: stamp)
                }
            }
            postingProgress = nil
            onDone()
        } catch {
            postingProgress = nil
            errorMessage = error.localizedDescription
        }
        isSaving = false
    }

    /// "March 2026", "2026", or nothing — every combination the two
    /// optional wheels can be left in.
    private var tripDateText: String? {
        switch (tripMonth, tripYear) {
        case let (month?, year?): return "\(Calendar.current.monthSymbols[month - 1]) \(year)"
        case let (month?, nil): return Calendar.current.monthSymbols[month - 1]
        case let (nil, year?): return String(year)
        case (nil, nil): return nil
        }
    }

    /// Writes whatever's on the form to disk, so a backgrounded app that
    /// iOS then terminates doesn't take the work with it.
    /// Anything typed that would be lost by closing. A picked category on
    /// its own doesn't count — that's one tap to redo.
    private var hasUnsavedWork: Bool {
        guard !didPost, !isSaving else { return false }
        // Editing: the form is full by definition, so the only thing worth
        // asking about is whether any of it moved.
        if let originalEdit { return currentEdit != originalEdit }
        return !title.trimmingCharacters(in: .whitespaces).isEmpty
            || !note.trimmingCharacters(in: .whitespaces).isEmpty
            || !listNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !photoURLs.isEmpty
            || !tripEntries.isEmpty
            || !listEntries.isEmpty
    }

    /// Only trips and lists have somewhere to be saved to — see DraftsView.
    /// Oct 18 — the other half of "'Save as draft' currently publishes."
    ///
    /// Editing an already-posted trip or list routes through saveTripEdits /
    /// saveListEdits, which update in place and never look at asDraft. So the
    /// draft button, offered while editing, saved the changes live — the exact
    /// thing it says it won't do. Hiding it there rather than teaching those
    /// paths to unpublish: taking something back off the feed after people
    /// have seen and commented on it is a different feature, and not one this
    /// button should quietly perform. A thing that is already a draft stays
    /// one when you press Save changes, because neither path touches
    /// published_at.

    /// A title, and — where the form asks for one — a rating somebody chose.
    ///
    /// Nov 22: the rating half is new. Nothing was auto-selected any more, so
    /// without this the Post button would happily write a Rex at 0, which the
    /// feed renders as no opinion at all. A want-to-try has no rating to give,
    /// and a draft is unfinished by definition, so neither is gated on it.
    private var canPost: Bool {
        guard !title.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        guard mode == .rated else { return true }
        return rating > 0
    }

    private var canSaveDraft: Bool {
        (category == .trip || category == .list)
            && editingTripRecId == nil && editingListRecId == nil
            && !title.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// The picker, shown under whichever note box is on screen while an @ is
    /// part-typed. One builder rather than three copies: the form has three
    /// note fields — a list's "what's this list for", a want's, and a rated
    /// Rex's — and they all bind to `note`, so they all need the same thing
    /// underneath and must not drift apart.
    @ViewBuilder
    private var noteMentionPicker: some View {
        if let query = MentionDraft.inProgress(in: note), !friends.isEmpty {
            MentionPicker(query: query, friends: friends) { friend in
                note = MentionDraft.complete(note, with: friend.username)
                // The half that makes this a tag rather than decoration.
                taggedFriendIds.insert(friend.id)
            }
        }
    }

    /// The on-sale row for an event. A line of text until it's filled in,
    /// rather than a date picker sitting open on today's date — an unset
    /// optional and "today" have to look different, or every event gets an
    /// on-sale time of whenever it happened to be added.
    @ViewBuilder
    private var ticketsOnSaleField: some View {
        VStack(alignment: .leading, spacing: RexSpacing.xs) {
            Text("Tickets on sale (optional)")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(RexColor.foreground)
            Button {
                draftTicketsOnSale = ticketsOnSaleAt ?? Date()
                editingTicketsOnSale = true
            } label: {
                HStack(spacing: RexSpacing.sm) {
                    Image(systemName: ticketsOnSaleAt == nil ? "bell.badge" : "bell.fill")
                    Text(ticketsOnSaleAt.map { $0.formatted(date: .abbreviated, time: .shortened) }
                         ?? "Know when they drop? Add it")
                        .font(RexFont.text(14, weight: .medium))
                    Spacer()
                    if ticketsOnSaleAt != nil {
                        Button("Clear") { ticketsOnSaleAt = nil }
                            .font(RexFont.text(12))
                            .foregroundStyle(RexColor.mutedForeground)
                            .buttonStyle(.plain)
                    }
                }
                .foregroundStyle(RexColor.primary)
                .padding(12)
                .background(RexColor.card)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(RexColor.border, lineWidth: 1))
            }
            .buttonStyle(.plain)
            Text("We'll remind you and anyone else waiting, half an hour before.")
                .font(RexFont.text(12))
                .foregroundStyle(RexColor.mutedForeground)
        }
        .sheet(isPresented: $editingTicketsOnSale) {
            NavigationStack {
                VStack(alignment: .leading, spacing: RexSpacing.md) {
                    DatePicker(
                        "On sale",
                        selection: $draftTicketsOnSale,
                        displayedComponents: [.date, .hourAndMinute]
                    )
                    .datePickerStyle(.graphical)
                    .tint(RexColor.primary)
                    Spacer()
                }
                .padding(RexSpacing.page)
                .background(RexColor.background.ignoresSafeArea())
                .navigationTitle("When do tickets drop?")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Cancel") { editingTicketsOnSale = false }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Save") {
                            ticketsOnSaleAt = draftTicketsOnSale
                            editingTicketsOnSale = false
                        }
                        .font(RexFont.text(15, weight: .semibold))
                    }
                }
            }
            .tint(RexColor.primary)
        }
    }

    private var closeNoun: String {
        switch category {
        case .trip: return "trip"
        case .list: return "list"
        default: return "Rex"
        }
    }

    private func persistDraft() {
        guard editingTripRecId == nil, editingListRecId == nil, category == .trip || category == .list else { return }
        TripDraftStore.save(TripDraft(
            id: draftId,
            isList: category == .list,
            title: title,
            note: note,
            rating: rating,
            listKind: listKind,
            tripMonth: tripMonth,
            tripYear: tripYear,
            photoURLs: photoURLs,
            entries: category == .list ? listEntries : tripEntries,
            savedAt: Date(),
            longNote: category == .list ? listNotes : nil
        ))
    }

    private func restore(_ draft: TripDraft) {
        draftId = draft.id
        category = draft.isList ? .list : .trip
        manualEntry = true
        title = draft.title
        note = draft.note
        rating = draft.rating
        listKind = draft.listKind
        tripMonth = draft.tripMonth
        tripYear = draft.tripYear
        photoURLs = draft.photoURLs
        if draft.isList { listEntries = draft.entries } else { tripEntries = draft.entries }
        listNotes = draft.longNote ?? ""
        restorableDraft = nil
    }

    /// Sept 7 — "I uploaded a list of places... none of the locations came
    /// up", and the same for imported trips: nothing on the map.
    ///
    /// A stop typed into the stop sheet gets geocoded there, but one that
    /// arrived from a document import never was — fromStagingRows has no
    /// coordinates to give it — so imported stops were created with no
    /// lat/lng at all and simply had no pin. Geocoding here, at save, is the
    /// one place both routes pass through.
    ///
    /// Best-effort by design: somewhere that can't be found still saves, it
    /// just doesn't get a pin, which is better than refusing the whole post.
    private func geocodedIfNeeded(_ stop: DraftStop) async -> DraftStop {
        guard stop.lat == nil || stop.lng == nil else { return stop }
        // Only places and events go on a map. A pram bag or a book in a
        // list has no business being geocoded to a town that shares a word
        // with its name — which is how Phoebe's list items picked up US
        // addresses (15 Sept).
        guard stop.type == .place || stop.type == .event else { return stop }
        // The trip or list's own name is the context that stops "The Ivy"
        // resolving to the wrong city (see RexSearch.locate).
        let context = title.trimmingCharacters(in: .whitespaces)
        guard let located = await RexSearch.locate(
            name: stop.title, address: stop.address, context: [stop.subtitle, context]
        ) else { return stop }
        var result = stop
        result.lat = located.lat
        result.lng = located.lng
        if (result.address ?? "").isEmpty { result.address = located.address }
        return result
    }

    private func post(category: RexCategory, asDraft: Bool = false) async {
        // Editing an already-posted trip updates it in place instead of
        // creating a second one.
        if editingTripRecId != nil {
            await saveTripEdits()
            return
        }
        if editingListRecId != nil {
            await saveListEdits()
            return
        }
        isSaving = true
        errorMessage = nil
        postingProgress = nil
        do {
            let itemId = try await RexAPI.shared.createItem(
                type: category.rawValue,
                title: title.trimmingCharacters(in: .whitespaces),
                // A trip has no subtitle field any more; the date travelled
                // takes that slot instead, which is also exactly where the
                // card already renders a line under the title.
                subtitle: category == .trip ? tripDateText : (subtitle.isEmpty ? nil : subtitle),
                address: (category == .place || category == .event) && !address.isEmpty ? address : nil,
                hit: picked,
                // The "genre" column is where approveStagingAsList already
                // stores a list's kind (Book/Place/Trip/...) — same column,
                // same meaning, whichever route created the list.
                genre: category == .list ? listKind : genreValue,
                linkURL: productLink.trimmingCharacters(in: .whitespaces).isEmpty ? nil : productLink.trimmingCharacters(in: .whitespaces),
                // #21/#154 "guaranteed image", generalized beyond recipes:
                // whenever the catalogue hasn't already supplied a cover
                // (no search result picked, or the picked one had no photo —
                // recipes always land here since they never have a hit at
                // all), promote whatever photo the post itself carries
                // instead of leaving every card on the generic placeholder
                // icon. A real photo, when there is one, beats no photo.
                // Oct 15 — and when there is still nothing, the page you
                // linked to has a picture of the thing: og:image is the shot
                // the shop itself chose for sharing. Checked live — John
                // Lewis gives it up, Amazon and Waterstones serve a bot page
                // and don't, so this fills some gaps rather than all of
                // them. It costs one request and nothing when it fails.
                imageURL: (picked?.imageURL?.isEmpty ?? true)
                    ? (photoURLs.first ?? listIconURL ?? linkedImageURL)
                    : nil,
                recipeText: category == .recipe && !recipeText.isEmpty ? recipeText : nil
            )
            // Trip stops become their own Rex, linked to the trip.
            if category == .trip, !resolvedTripStops.isEmpty {
                let tripStops = resolvedTripStops
                let tripRecId = try await RexAPI.shared.createRecommendation(
                    itemId: itemId,
                    rating: rating,
                    note: note.isEmpty ? nil : note,
                    // Sept 7 — "uploaded a thumbnail for a trip but it became
                    // the card pic". The cover photo was being written to both
                    // the item (which draws the small thumbnail) and the
                    // recommendation's photos (which draws the full-width
                    // carousel), and the carousel won. A trip's card is meant
                    // to lead with its map, so the cover photo stays on the
                    // item only — see the imageURL argument to createItem.
                    photoURLs: [],
                    returningId: true,
                    asDraft: asDraft,
                    // Oct 5 — admins can post a trip as Rex. Oct 12 — and so
                    // do its stops now. The note here used to argue they could
                    // stay under the admin because they are children of the
                    // trip and never shown alone. They are shown alone: a stop
                    // is a Rex of a place, it appears on that place's page and
                    // against that place's pin, with whoever posted it.
                    postAs: postAsRex ? officialAccountId : nil,
                    // Oct 18 — "scheduling still not working."
                    //
                    // The timer never left the device. scheduledAt was passed
                    // only by the single-Rex branch, so a trip or a list
                    // scheduled as Rex was created with scheduled_at null and
                    // published_at set — out immediately, timer ignored. The
                    // 7 October fix added the cron that publishes the queue;
                    // nothing was ever reaching the queue from here.
                    scheduledAt: postAsRex && scheduleRexPost ? rexPostDate : nil
                )
                // Posting is several sequential network calls; if one stop
                // partway through fails, the trip used to just be left half
                // -built with no way to retry cleanly. Track what's been
                // created so a failure can roll it all back instead.
                var createdStopRecIds: [String] = []
                do {
                    for (index, stop) in tripStops.enumerated() {
                        postingProgress = tripStops.count > 1
                            ? "Adding stop \(index + 1) of \(tripStops.count)…" : "Adding stop…"
                        let stop = await geocodedIfNeeded(stop)
                        let stopItemId = try await RexAPI.shared.createItem(
                            type: stop.type.rawValue,
                            title: stop.title,
                            subtitle: stop.subtitle,
                            address: stop.address,
                            genre: stop.genre,
                            externalId: stop.externalId,
                            externalSource: stop.externalSource,
                            imageURL: stop.imageURL,
                            lat: stop.lat,
                            lng: stop.lng
                        )
                        let stopRecId = try await RexAPI.shared.createRecommendation(
                            itemId: stopItemId,
                            rating: stop.rating,
                            note: stop.note.isEmpty ? nil : stop.note,
                            // A stop's one photo rides along on its own Rex,
                            // which is what feeds the trip's carousel.
                            photoURLs: [stop.photoURL].compactMap { $0 },
                            tripId: tripRecId,
                            tripSection: stop.section,
                            returningId: true,
                            asDraft: asDraft,
                            // Oct 12 — the same fault the list items had: a
                            // trip posted as Rex kept every stop under the
                            // admin who posted it, so the trip said Rex and
                            // each place in it said Phoebe.
                            postAs: postAsRex ? officialAccountId : nil
                        )
                        createdStopRecIds.append(stopRecId)
                    }
                } catch {
                    postingProgress = "Undoing partial trip…"
                    // Best-effort: these are cleanup after a failure we're
                    // about to report anyway, so a second error here
                    // shouldn't replace the one the user needs to see.
                    for id in createdStopRecIds { try? await RexAPI.shared.deleteRecommendation(id: id) }
                    try? await RexAPI.shared.deleteRecommendation(id: tripRecId)
                    postingProgress = nil
                    throw error
                }
                postingProgress = nil
                // Oct 16 — "people aren't getting notifications when you tag
                // them in a trip."
                //
                // They weren't getting tagged at all. This branch returns
                // before the `.rated` case below, and the only
                // setTaggedFriends call was down there — so tagging someone
                // on a trip with stops wrote nothing: no row, no name on the
                // card, and no notification, because the notification is a
                // trigger on the insert that never happened. A trip with no
                // stops falls through to `.rated` and has always worked,
                // which is why this looked intermittent rather than total.
                if !taggedFriendIds.isEmpty {
                    try? await RexAPI.shared.setTaggedFriends(
                        recommendationId: tripRecId, userIds: Array(taggedFriendIds)
                    )
                }
                didSaveDraft = asDraft || (postAsRex && scheduleRexPost)
                lastPostedRecId = tripRecId
                // Posted (or saved as a server-side draft) — the local
                // unfinished copy is spent either way. See the note further down.
                TripDraftStore.clear(id: draftId)
                withAnimation { didPost = true }
                isSaving = false
                return
            }

            // List items become their own Rex, linked to the list — the
            // same shape as trip stops above, just addressed by
            // list_id/list_section/show_in_feed instead of trip_id
            // /trip_section (#118). Every item defaults to visible on the
            // feed, same as a fresh import; the toggle to hide one lives in
            // ListDetailView after the fact.
            // Sept 5 — a list's items come from the ordered heading/item
            // builder now, same as a trip's itinerary.
            let listItems = listEntries.resolvedStops
            if category == .list, !listItems.isEmpty {
                let listRecId = try await RexAPI.shared.createRecommendation(
                    itemId: itemId,
                    rating: rating,
                    note: note.isEmpty ? nil : note,
                    returningId: true,
                    // Oct 18 — "'Save as draft' currently publishes."
                    //
                    // For a list it did, every time. The trip branch above has
                    // passed asDraft since drafts existed; this one never took
                    // the argument at all, so it defaulted to false and a list
                    // saved as a draft went straight onto everyone's feed. The
                    // button did the one thing it promised not to.
                    asDraft: asDraft,
                    // Oct 5 — admins can post a list as Rex. Its items stay
                    // under the admin's own account for the same reason a
                    // trip's stops do: they aren't posts of their own.
                    postAs: postAsRex ? officialAccountId : nil,
                    // The same omission as the trip branch above — see its
                    // note. A list scheduled as Rex went out immediately.
                    scheduledAt: postAsRex && scheduleRexPost ? rexPostDate : nil
                )
                if !listNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    try? await RexAPI.shared.updateLongNote(recommendationId: listRecId, text: listNotes)
                }
                var createdItemRecIds: [String] = []
                // Oct 3 — a list keeps recommendations_unique_list_item, so
                // the same item twice in one list is refused by the database
                // and used to take the whole list down with it (see
                // 20261003100000_trips_can_revisit_a_place.sql for the trip
                // half of this). A document with the same book or restaurant
                // named twice is an ordinary thing to import, so the repeat is
                // dropped here instead of becoming a failed import.
                var addedItemIds = Set<String>()
                do {
                    for (index, draftItem) in listItems.enumerated() {
                        postingProgress = listItems.count > 1
                            ? "Adding item \(index + 1) of \(listItems.count)…" : "Adding item…"
                        let draftItem = await geocodedIfNeeded(draftItem)
                        let childItemId = try await RexAPI.shared.createItem(
                            type: draftItem.type.rawValue,
                            title: draftItem.title,
                            subtitle: draftItem.subtitle,
                            address: draftItem.address,
                            genre: draftItem.genre,
                            linkURL: draftItem.linkURL,
                            externalId: draftItem.externalId,
                            externalSource: draftItem.externalSource,
                            imageURL: draftItem.photoURL ?? draftItem.imageURL,
                            lat: draftItem.lat,
                            lng: draftItem.lng
                        )
                        guard addedItemIds.insert(childItemId).inserted else { continue }
                        let childRecId = try await RexAPI.shared.createRecommendation(
                            itemId: childItemId,
                            rating: draftItem.rating,
                            note: draftItem.note.isEmpty ? nil : draftItem.note,
                            listId: listRecId,
                            listSection: draftItem.section,
                            // Sept 5 — "each item becomes its own Rex as well
                            // as part of the list but only the list will be
                            // visible in the feed". Was true, which is what
                            // put every imported item on the feed as its own
                            // card.
                            showInFeed: false,
                            returningId: true,
                            // A draft list's items are part of the draft. The
                            // list itself was the visible half of this bug;
                            // these would have stayed published underneath it.
                            asDraft: asDraft,
                            // Oct 12 — "ensure the individual Rex don't come
                            // under our own accounts (see Phoebe's Halloween
                            // list)." They did. The list itself was posted as
                            // Rex and every item inside it under whoever was
                            // signed in, so the collection said Rex and all
                            // fifteen things in it said Phoebe.
                            //
                            // My note on 5 October said the items "aren't
                            // posts of their own" and so could stay under the
                            // admin. That was wrong about what they are: each
                            // carries a user_id, and that user_id is whose
                            // face appears against it everywhere it is shown.
                            postAs: postAsRex ? officialAccountId : nil
                        )
                        createdItemRecIds.append(childRecId)
                    }
                } catch {
                    postingProgress = "Undoing partial list…"
                    for id in createdItemRecIds { try? await RexAPI.shared.deleteRecommendation(id: id) }
                    try? await RexAPI.shared.deleteRecommendation(id: listRecId)
                    postingProgress = nil
                    throw error
                }
                postingProgress = nil
                // The same defect as the trip branch above, same cause: this
                // returns before the `.rated` case, so a list with items in
                // it dropped whoever you tagged on the floor.
                if !taggedFriendIds.isEmpty {
                    try? await RexAPI.shared.setTaggedFriends(
                        recommendationId: listRecId, userIds: Array(taggedFriendIds)
                    )
                }
                lastPostedRecId = listRecId
                // Posted (or saved as a server-side draft) — the local
                // unfinished copy is spent either way. See the note further down.
                TripDraftStore.clear(id: draftId)
                withAnimation { didPost = true }
                isSaving = false
                return
            }

            switch mode {
            case .rated:
                // Oct 4 — "allow you to add another review so if you go twice,
                // or the podcast she listened to a specific episode."
                //
                // The database used to refuse this outright. It is allowed now,
                // so the asking moves here: a second Rex of the same thing is
                // usually deliberate (you went back) and occasionally a slip,
                // and only the person knows which. Skipped once they have
                // answered, so confirming doesn't ask again.
                if !confirmedSecondRex, let earlier = await RexAPI.shared.existingStandaloneRex(itemId: itemId) {
                    existingRex = earlier
                    isSaving = false
                    return
                }
                let newRecId = try await RexAPI.shared.createRecommendation(
                    itemId: itemId,
                    rating: rating,
                    note: note.isEmpty ? nil : note,
                    // A trip's cover photo is a thumbnail, not a card photo —
                    // see the trip branch above.
                    photoURLs: category == .trip ? [] : photoURLs,
                    // Oct 4 — nil rather than true when it isn't hidden, so a
                    // database without the column still takes the insert; see
                    // createRecommendation, which only sends what it's given.
                    showInFeed: hiddenFromFeed ? false : nil,
                    anonymous: anonymous,
                    // Always: the success screen shares the new Rex.
                    returningId: true,
                    asDraft: asDraft,
                    postAs: postAsRex ? officialAccountId : nil,
                    scheduledAt: postAsRex && scheduleRexPost ? rexPostDate : nil
                )
                lastPostedRecId = newRecId
                // A list that's all notes and no items lands here rather
                // than in the list branch above.
                if category == .list, !listNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    try? await RexAPI.shared.updateLongNote(recommendationId: newRecId, text: listNotes)
                }
                if !taggedFriendIds.isEmpty {
                    try? await RexAPI.shared.setTaggedFriends(recommendationId: newRecId, userIds: Array(taggedFriendIds))
                }
                didWant = false
                // A scheduled Rex post hasn't gone anywhere yet, so the
                // success screen shouldn't offer to share it.
                didSaveDraft = asDraft || (postAsRex && scheduleRexPost)
            case .want:
                let newWantId = try await RexAPI.shared.createWant(
                    itemId: itemId,
                    note: note.trimmingCharacters(in: .whitespaces).isEmpty ? nil : note,
                    // Added from scratch, not bookmarked off someone's Rex —
                    // this is the kind that posts to the feed.
                    source: "add",
                    // Oct 3 — "Can't add a photo to a want-to-try."
                    photoURLs: photoURLs,
                    // Oct 5 — and a want can be kept off the feed like
                    // anything else. Wants keep their own table, so this is
                    // their own column rather than recommendations'.
                    showInFeed: hiddenFromFeed ? false : nil
                )
                if let newWantId, !taggedFriendIds.isEmpty {
                    try? await RexAPI.shared.setTaggedWantFriends(
                        wantId: newWantId, userIds: Array(taggedFriendIds)
                    )
                }
                didWant = true
                lastWantItemId = itemId
            }
            // After both branches, because an on-sale time belongs to the
            // event itself and holds whether you've been or are only hoping
            // to. Best-effort: the Rex is posted either way, and the time can
            // still be set from the event's own page.
            if category == .event, let onSale = ticketsOnSaleAt {
                try? await RexAPI.shared.setTicketsOnSale(itemId: itemId, at: onSale)
            }
            RexSubcategoryUsage.record(category, Array(subcategories))
            // Phoebe, 21 Sept: the "pick up where you left off?" prompt kept
            // offering a trip that had already been posted. The saved draft
            // was only cleared by startAnother() — post and close the sheet
            // instead of tapping "Add another", and it outlived the thing it
            // was a draft of. Posting is what makes a draft spent, so it's
            // cleared here, where the post actually succeeds.
            TripDraftStore.clear(id: draftId)
            lastPostedItemId = itemId
            withAnimation { didPost = true }
            // After the success screen is already up, so the Rex never waits
            // on a web lookup. If it finds nothing, nothing appears.
            // Oct 14 — "a restaurant that I went to is suggesting churches of
            // the same name are linked." St Anselm in Brooklyn, offered three
            // St Anselm's churches.
            //
            // There were two branch finders in the app. The item page used
            // the one that matches on the brand's own web domain — the test
            // this file already concluded was the only honest one, because a
            // name cannot tell Bancone's five sites from thirty unrelated
            // Crowns. This path used the older one, which matched on the name
            // and the kind of place, and let anything through when it didn't
            // know the kind. A restaurant picked without a type behind it
            // opened the gate to every St Anselm in the country.
            //
            // One finder now, the domain one. No website on the place means
            // no key, which means no offer — saying nothing is the right
            // answer to a question we can't answer, when the alternative is
            // copying somebody's review onto a church.
            if category == .place,
               let key = RexSearch.chainKey(
                   name: title.trimmingCharacters(in: .whitespaces),
                   websiteURL: picked?.websiteURL
               ) {
                chainBranches = await RexSearch.chainBranches(
                    name: title.trimmingCharacters(in: .whitespaces),
                    key: key,
                    excludingPlaceId: picked?.externalId
                )
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isSaving = false
    }

    /// Oct 3 — "choose a photo or a Rex-drawn icon as a list thumbnail."
    ///
    /// Most lists have no obvious photograph — a list of baby essentials, or
    /// books to read — and the generic list drawing on every one of them makes
    /// Collections look like a filing cabinet. Picking the drawing that suits
    /// the list is the cheap version of a cover, and it costs no upload.
    ///
    /// Stored in the same column a photo would use, so every screen that draws
    /// a thumbnail already draws this. See GoogleSafeAsyncImage.iconAssetName.
    /// Oct 3 — "Let Rex suggest structure for a free-text list ... with a way
    /// back to the original, since it's the author's text."
    ///
    /// The way back is the whole reason this is safe to offer: the untouched
    /// text is kept in `notesBeforeOrganising` and Undo simply restores it.
    /// Nothing is saved until the form is posted either way.
    @ViewBuilder
    private var organiseNotesControls: some View {
        let hasEnough = listNotes.components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count >= 3
        if hasEnough {
            HStack(spacing: RexSpacing.md) {
                if let notesBeforeOrganising {
                    Button {
                        listNotes = notesBeforeOrganising
                        self.notesBeforeOrganising = nil
                    } label: {
                        Label("Back to how I wrote it", systemImage: "arrow.uturn.backward")
                            .font(RexFont.text(12.5, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(RexColor.primary)
                } else {
                    Button {
                        Task { await organiseNotes() }
                    } label: {
                        if isOrganisingNotes {
                            HStack(spacing: 5) {
                                ProgressView().controlSize(.mini)
                                Text("Reading it…").font(RexFont.text(12.5))
                            }
                        } else {
                            Label("Let Rex add headings and bullets", systemImage: "wand.and.stars")
                                .font(RexFont.text(12.5, weight: .semibold))
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(RexColor.primary)
                    .disabled(isOrganisingNotes)
                }
                Spacer(minLength: 0)
            }

            if let organiseMessage {
                Text(organiseMessage)
                    .font(RexFont.text(11.5))
                    .foregroundStyle(RexColor.mutedForeground)
            } else if notesBeforeOrganising == nil {
                Text("It only marks headings and bullets \u{2014} your words aren't changed.")
                    .font(RexFont.text(11.5))
                    .foregroundStyle(RexColor.mutedForeground)
            }
        }
    }

    /// Applies the marks to this copy of the lines. The server returns line
    /// numbers, so every word written back here is a word that was already
    /// there — a heading gains a colon and a bullet gains a dash, which is
    /// exactly what RexNotesParser already reads when a paste arrives with
    /// structure in it.
    private func organiseNotes() async {
        let original = listNotes
        let lines = original.components(separatedBy: .newlines)
        isOrganisingNotes = true
        organiseMessage = nil
        defer { isOrganisingNotes = false }

        guard let marks = try? await RexAPI.shared.organiseListStructure(lines: lines) else {
            organiseMessage = "Couldn't read those notes just now."
            return
        }
        guard !marks.headings.isEmpty || !marks.bullets.isEmpty else {
            organiseMessage = "Nothing obvious to group \u{2014} left as you wrote it."
            return
        }

        let rebuilt = lines.enumerated().map { index, line -> String in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return line }
            if marks.headings.contains(index) {
                // A colon is what the reader treats as a heading, and it's the
                // least destructive mark available: one character, and the
                // author's own words are untouched either side of it.
                return trimmed.hasSuffix(":") ? trimmed : trimmed + ":"
            }
            if marks.bullets.contains(index) {
                return "- " + trimmed
            }
            return line
        }

        notesBeforeOrganising = original
        listNotes = rebuilt.joined(separator: "\n")
        organiseMessage = "Grouped into \(marks.headings.count) heading\(marks.headings.count == 1 ? "" : "s"). Undo if it's got it wrong."
    }

    /// "2 months ago". Same formatter DraftsView uses.
    private func relativeDate(_ iso: String) -> String {
        guard let date = ISO8601DateFormatter.rexDate(from: iso) else { return "before" }
        return RelativeDateTimeFormatter().localizedString(for: date, relativeTo: Date())
    }

    private var listIconURL: String? {
        listIcon.map { "rex://icon/\($0)" }
    }

    @ViewBuilder
    private var rexIconPicker: some View {
        let icons = RexCategory.allCases.map(\.placeholderImageName)
        VStack(alignment: .leading, spacing: RexSpacing.xs) {
            Text(photoURLs.isEmpty ? "Or pick one of Rex's drawings." : "A photo wins over a drawing.")
                .font(RexFont.text(11.5))
                .foregroundStyle(RexColor.mutedForeground)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: RexSpacing.sm) {
                    ForEach(icons, id: \.self) { icon in
                        let isPicked = listIcon == icon
                        Button {
                            // Picking the same one again clears it, so there's
                            // always a way back to no cover at all.
                            listIcon = isPicked ? nil : icon
                        } label: {
                            Image(icon)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .padding(6)
                                .frame(width: 56, height: 56)
                                .background(RexColor.card)
                                .clipShape(RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous)
                                        .stroke(isPicked ? RexColor.primary : RexColor.border,
                                                lineWidth: isPicked ? 2 : 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 1)
            }
        }
    }

    private var chainOfferLabel: String {
        let name = title.trimmingCharacters(in: .whitespaces)
        if chainBranches.count == 1 { return "There's another \(name) \u{2014} Rex it too?" }
        return "\(chainBranches.count) other \(name)s \u{2014} Rex them too?"
    }

    /// Oct 3 — two things worth asking right after a place goes up, both
    /// optional and both ignorable: whether it belongs on a trip, and whether
    /// the chain's other branches should go up with it. They live here rather
    /// than in the form because neither is a decision about the Rex you were
    /// making — they're only worth asking once it exists.
    ///
    /// The sheets hang off this subview rather than the main body: AddRexView's
    /// modifier chain is long enough that two more pushed the type-checker
    /// over its limit.
    /// Oct 4 — asked when you post a Rex of something you have already Rex'd.
    /// Quotes what you said last time, because "you've Rex'd this before" is
    /// not enough to decide on: whether you meant to add another depends on
    /// what the first one was.
    @ViewBuilder
    private var secondRexPrompt: some View {
        Color.clear
            .frame(height: 0)
            .confirmationDialog(
                existingRex.map { earlier in
                    let when = relativeDate(earlier.created_at)
                    return "You Rex'd \(title) \(when)."
                } ?? "",
                isPresented: Binding(
                    get: { existingRex != nil },
                    set: { if !$0 { existingRex = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Add another Rex") {
                    confirmedSecondRex = true
                    let posting = existingRex
                    existingRex = nil
                    if let category { Task { await post(category: category) } }
                    _ = posting
                }
                Button("Open the one I wrote") {
                    // Oct 12 — "make sure the 'open the one I wrote' button
                    // works when you add a Rex to a list." It didn't, and the
                    // wiring was never the problem: this set the sheet's item
                    // and the sheet was bound to it correctly.
                    //
                    // A sheet asked for from inside a confirmationDialog
                    // button is asked for while that dialog is still
                    // dismissing, and SwiftUI drops the second presentation
                    // rather than queueing it. So the dialog closed and
                    // nothing opened — which looks exactly like a dead button.
                    //
                    // Letting the dialog finish first is the whole fix.
                    let rec = existingRex
                    existingRex = nil
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 350_000_000)
                        editingExisting = rec
                    }
                }
                Button("Cancel", role: .cancel) { existingRex = nil }
            } message: {
                if let note = existingRex?.note, !note.isEmpty {
                    Text("\u{201C}\(note)\u{201D}")
                }
            }
    }

    @ViewBuilder
    private var followUpOffers: some View {
        if didPost, !didWant, !didSaveDraft, category == .place {
            VStack(spacing: 10) {
                if !chainBranches.isEmpty {
                    offerButton(chainOfferLabel, icon: "building.2") { showingChains = true }
                }
                if let lastPostedItemId {
                    offerButton("Is this part of a trip?", icon: "suitcase") {
                        addingToTripItemId = RexItemRef(id: lastPostedItemId)
                    }
                }
            }
            .sheet(isPresented: $showingChains) {
                SmallChainsView(
                    branches: chainBranches,
                    originalTitle: title.trimmingCharacters(in: .whitespaces),
                    originalAddress: address.isEmpty ? picked?.address : address,
                    rating: rating,
                    // Offered once: having Rex'd the other branches, the
                    // prompt has done its job and shouldn't sit there
                    // inviting a repeat.
                    onDone: { chainBranches = [] }
                )
            }
            .sheet(item: $addingToTripItemId) { ref in
                AddToTripView(itemId: ref.id, itemTitle: title, onDone: {})
            }
            .sheet(item: $editingExisting) { rec in
                EditRexView(rec: rec, onSaved: { onDone() }, onDeleted: { onDone() })
            }
        }
    }

    private func offerButton(_ label: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(label, systemImage: icon)
                .font(RexFont.text(14, weight: .semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .foregroundStyle(RexColor.primary)
                .overlay(Capsule().stroke(RexColor.primary.opacity(0.45), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    /// Clear the form but keep the category — you're usually adding another of
    /// the same kind. Tags deliberately don't carry over; that was a bug once.
    private func undoWant() async {
        guard let itemId = lastWantItemId else { return }
        isUndoingWant = true
        do {
            try await RexAPI.shared.removeWant(itemId: itemId)
            onDone()
        } catch {
            errorMessage = error.localizedDescription
        }
        isUndoingWant = false
    }

    private func startAnother() {
        withAnimation {
            lastPostedRecId = nil
            postStats = nil
            didPost = false
            didWant = false
            didSaveDraft = false
            lastWantItemId = nil
            resetDraftFields()
        }
    }

    /// Everything typed into the form for one category, cleared whenever
    /// that draft is abandoned — either by posting (startAnother) or by
    /// backing out to the category picker to start a different kind of Rex.
    /// The Back button used to only clear category/manualEntry/picked/hits,
    /// which is how a list ended up carrying a trip's leftover subtitle:
    /// pick Trip, type a title and subtitle, hit Back, pick List instead —
    /// subtitle (and address/tripStops/listItems/etc, none of which mean
    /// the same thing for a List) rode along into the post untouched, and
    /// since ListDetailView has no subtitle field to fix it afterwards, it
    /// was stuck there for good.
    private func resetDraftFields() {
        title = ""
        note = ""
        listNotes = ""
        productLink = ""
        photoURLs = []
        subcategories = []
        cuisines = []
        dishes = []
        taggedFriendIds = []
        anonymous = false
        rating = 8
        picked = nil
        hits = []
        manualEntry = false
        errorMessage = nil
        subtitle = ""
        address = ""
        tripEntries = []
        tripMonth = nil
        tripYear = nil
        listItems = []
        listEntries = []
        TripDraftStore.clear(id: draftId)
        customListKind = ""
        showingCustomListKind = false
        recipeText = ""
    }

    /// "Posted" became a moment rather than a receipt (Danny, 15 Sept):
    /// a little bounce, your running total, a streak once you have one, and
    /// the share button he asked for — sending a Rex to someone not on the
    /// app yet is the most natural thing to do right after posting it.
    private var isRealPost: Bool { !didWant && !didSaveDraft }

    private var shareURL: URL? {
        lastPostedRecId.flatMap {
            RexShareLink.url(recommendationId: $0, type: category?.rawValue)
        }
    }

    private static func ordinal(_ n: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .ordinal
        return formatter.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    private var successState: some View {
        VStack(spacing: 16) {
            // Sept 15 — Kathryn's party Rex for a real post. Checked by
            // name so the screen still works (with the plain seal) in any
            // build where the artwork isn't in the asset catalogue yet.
            if isRealPost, UIImage(named: "RexParty") != nil {
                Image("RexParty")
                    .resizable()
                    .scaledToFit()
                    .frame(height: 170)
                    .accessibilityHidden(true)
                    .symbolEffect(.bounce, value: didPost)
                    .scaleEffect(didPost ? 1 : 0.6)
                    .animation(.spring(response: 0.45, dampingFraction: 0.55), value: didPost)
            } else {
                Image(systemName: didWant ? "bookmark.fill" : didSaveDraft ? "doc.text" : "checkmark.seal.fill")
                    .font(.system(size: isRealPost ? 56 : 44))
                    .foregroundStyle(RexColor.primary)
                    .symbolEffect(.bounce, value: didPost)
            }
            Text(didWant ? "Saved" : didSaveDraft ? "Saved as draft" : "Rex\u{2019}d!")
                .font(RexFont.display(isRealPost ? 30 : 26, weight: .semibold))
                .foregroundStyle(RexColor.foreground)

            if isRealPost, let stats = postStats, stats.count > 0 {
                VStack(spacing: 6) {
                    Text(stats.count == 1
                         ? "Your first Rex \u{2014} welcome to Rex."
                         : "That\u{2019}s your \(Self.ordinal(stats.count)) Rex. Thank you for sharing it.")
                        .font(RexFont.text(15, weight: .medium))
                        .foregroundStyle(RexColor.foreground)
                        .multilineTextAlignment(.center)
                    if stats.weekStreak >= 2 {
                        Label("\(stats.weekStreak) weeks in a row", systemImage: "flame.fill")
                            .font(RexFont.text(13, weight: .semibold))
                            .foregroundStyle(RexColor.accent)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(RexColor.accent.opacity(0.12))
                            .clipShape(Capsule())
                    }
                }
                .transition(.opacity)
            }
            Text(
                didWant ? "\"\(title)\" is on your want-to list."
                : didSaveDraft ? "\"\(title)\" is saved in Drafts. Nobody sees it until you publish."
                : "\"\(title)\" is in your feed."
            )
                .font(.system(size: 15))
                .foregroundStyle(RexColor.mutedForeground)
                .multilineTextAlignment(.center)
            // "Could you also add an option to share with friends or post to
            // WhatsApp etc?" — the system share sheet covers WhatsApp,
            // Messages, Instagram and the rest in one button.
            if isRealPost, let shareURL, let recId = lastPostedRecId {
                RexShareButton(
                    kind: category == .trip ? "trip" : "rec",
                    targetId: recId,
                    fallbackURL: shareURL,
                    message: RexShareLink.message("I just Rex'd \u{201C}\(title)\u{201D}", url: shareURL)
                ) {
                    Label("Share with friends", systemImage: "square.and.arrow.up")
                        .font(RexFont.text(16, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(RexColor.primary)
                        .foregroundStyle(RexColor.primaryForeground)
                        .clipShape(Capsule())
                }
                .padding(.top, 8)
            }

            // Oct 3 — two things worth asking right after a place goes up,
            // both optional and both ignorable: whether it belongs on a trip,
            // and whether the chain's other branches should go up with it.
            // They sit here rather than in the form because neither is a
            // decision about the Rex you were making — they're only worth
            // asking once it exists.
            followUpOffers

            // People rarely add just one, so offer to go again without
            // having to come back in through the + button.
            // Sept 15 — "If I add a Rex through the map, the 'add another'
            // button doesn't work". The frame and capsule were applied to the
            // outside of a Button("Add another"), which only makes the words
            // themselves tappable — a tap anywhere else on the pill did
            // nothing. The whole pill is the button now.
            Button {
                startAnother()
            } label: {
                Text("Add another")
                    .font(RexFont.text(16, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(isRealPost && shareURL != nil ? RexColor.card : RexColor.primary)
                    .foregroundStyle(isRealPost && shareURL != nil ? RexColor.primary : RexColor.primaryForeground)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(RexColor.primary, lineWidth: isRealPost && shareURL != nil ? 1.5 : 0))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, isRealPost && shareURL != nil ? 0 : 8)

            Button {
                onDone()
            } label: {
                Text("Back to feed")
                    .font(RexFont.text(15, weight: .semibold))
                    .foregroundStyle(RexColor.primary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Tapping "Want to try" used to be a one-way door — the only
            // way back was finding it in Collections and swiping it away.
            if didWant, lastWantItemId != nil {
                Button {
                    Task { await undoWant() }
                } label: {
                    if isUndoingWant {
                        ProgressView().tint(RexColor.destructive)
                    } else {
                        Text("Undo").font(RexFont.text(14, weight: .semibold))
                    }
                }
                .foregroundStyle(RexColor.destructive)
                .disabled(isUndoingWant)

                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(RexColor.destructive)
                        .multilineTextAlignment(.center)
                }
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity)
        .padding(.top, 80)
        .task(id: didPost) {
            guard didPost, isRealPost else { return }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            let stats = await RexAPI.shared.fetchMyPostStats()
            withAnimation { postStats = stats }
        }
    }
}
