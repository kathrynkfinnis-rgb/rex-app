import SwiftUI

/// Edit or delete one of your own Rex — rating, note, tags and photos.
/// Mirrors the web EditRecommendationDialog.
struct EditRexView: View {
    let rec: FeedRecommendation
    var onSaved: () -> Void
    var onDeleted: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var title: String
    @State private var wantToTry: Bool
    @State private var rating: Double
    @State private var note: String
    @State private var photoURLs: [String]
    @State private var tags: [String]
    @State private var tagDraft = ""
    /// #125 — the item's own shared thumbnail (its catalogue cover, shown on
    /// every card and the item page), not the "Photos" section above which is
    /// this one take's own attached photos. Same shared-catalogue model as
    /// title editing. A single-element array so PhotoPickerView's existing
    /// add/remove UI works unmodified with maxPhotos: 1.
    @State private var thumbnailURLs: [String]
    /// #134 — was List-items-only (ListDetailView's own toggle); the
    /// underlying column already lived on every recommendation regardless
    /// of type, it just only ever got set explicitly for list items. Any
    /// Rex can hide from the main feed now while still showing wherever it
    /// was deliberately looked up (your own profile, this item's page).
    @State private var showInFeed: Bool
    /// #45 — same shared-catalogue model as title/thumbnail. Only offered
    /// for the same categories AddRexView itself offers it to at creation
    /// (everything except book/movie/tv/podcast/list — those come from a
    /// catalogue with their own page, or aren't a single thing to link to).
    @State private var linkURL: String
    /// #162 — friends tagged on this Rex.
    @State private var taggedFriendIds: Set<String>
    /// #172 — recipe ingredients/method, previously only editable at
    /// creation. RecipeEditorView's own parse()/serialize() round-trip
    /// the same free-text format createItem already stores.
    @State private var recipeText: String
    /// #183 — a place/event's address, and the coordinates geocoded from
    /// it, used to only ever get set once (a live search pick at creation,
    /// or the map's own self-heal). This is the first way to fix either
    /// after the fact — a stop added by hand with a typo, a place that's
    /// moved, or a pin that geocoded to the wrong branch entirely.
    @State private var address: String
    @State private var lat: Double?
    @State private var lng: Double?
    @State private var isGeocoding = false
    @State private var geocodeError: String?
    /// "When you go to edit one of your stops... it doesn't come up with
    /// the ability to auto populate from Google etc" — AddRexView/
    /// AddTripStopSheet both search-as-you-type against the same live
    /// catalogue; editing only ever had a plain text field plus a manual
    /// "re-check" against whatever's already typed. This is that same
    /// live search, added here too.
    @State private var addressHits: [RexSearchHit] = []
    @State private var addressSearchTask: Task<Void, Never>?
    /// #183 — AddRexView's own subcategory chips (e.g. Restaurant/Activity
    /// for a place), stored as the same sorted comma-joined string
    /// splitGenres() reads everywhere. Free-text here rather than
    /// rebuilding that chip picker — same format, editable after the fact.
    @State private var genre: String
    /// Oct 7 — the "change which book this is" picker.
    @State private var repicking = false
    @State private var repickError: String?

    /// Bridges the chips (a set) to `genre` (the comma-joined string the
    /// database has always held), so the storage format is untouched.
    /// The cuisines inside `genre`, as their own chip row. Writing back keeps
    /// the shape in front and the cuisines in Kathryn's order, so the stored
    /// string stays "Restaurant, Italian" rather than drifting into whatever
    /// order a Set happened to iterate in.
    private var cuisineSelection: Binding<Set<String>> {
        Binding(
            get: { Set(rexCuisinesIn(genre)) },
            set: { picked in
                // Strip only the cuisines, not every food word: dishes live in
                // the same string now, and rexGenreWithoutCuisines takes both
                // out — using it here would clear the dish every time you
                // touched a cuisine.
                let rest = splitGenres(genre).filter { part in
                    !rexCuisines.contains(where: { $0.lowercased() == part.lowercased() })
                }
                let food = rexCuisines.filter { picked.contains($0) }
                genre = (rest + food).joined(separator: ", ")
            }
        )
    }

    /// Oct 14 — the dish half of the same string. Same shape as the cuisine
    /// binding above: read the dishes out of the genre, write them back in
    /// the vocabulary's own order, leaving everything else in place.
    private var dishSelection: Binding<Set<String>> {
        Binding(
            get: { Set(rexDishesIn(genre)) },
            set: { picked in
                let rest = splitGenres(genre).filter { part in
                    !rexDishes.contains(where: { $0.lowercased() == part.lowercased() })
                }
                let dish = rexDishes.filter { picked.contains($0) }
                genre = (rest + dish).joined(separator: ", ")
            }
        )
    }

    /// The place shapes where a type of food is worth asking about.
    ///
    /// Dec 27 — narrowed to Restaurant with AddRexView.servesFood, and for
    /// its reason; the two forms ask the same question and must not disagree
    /// about when it is worth asking.
    ///
    /// A place already carrying a cuisine keeps the row whatever its shape,
    /// or editing a bar that someone filed as Japanese would hide the chip
    /// that is set — leaving a value you can see on the card and cannot
    /// reach. Clearing it is then what removes the row, next time.
    private var servesFood: Bool {
        let shape = Set(rexGenreWithoutCuisines(genre))
        if shape.contains("Restaurant") { return true }
        return !Set(splitGenres(genre)).isDisjoint(with: Set(rexCuisines))
    }

    private var subcategorySelection: Binding<Set<String>> {
        Binding(
            get: { Set(splitGenres(genre)) },
            set: { genre = $0.sorted().joined(separator: ", ") }
        )
    }

    /// The standard chips, plus whatever this item already has that isn't one
    /// of them. Without that second half, opening the editor on a Rex whose
    /// subcategory was typed by hand — or set by an import, or renamed since —
    /// would show it as unselected, and saving would silently drop it.
    private func chipOptions(_ options: [String]) -> [String] {
        let existing = splitGenres(genre)
        return options + existing.filter { current in
            !options.contains { $0.caseInsensitiveCompare(current) == .orderedSame }
        }
    }
    @State private var isSaving = false
    @State private var confirmDelete = false
    @State private var errorMessage: String?

    private var category: RexCategory { RexCategory(rawType: rec.items?.type) }
    private var offersLink: Bool {
        !([.book, .movie, .tv, .podcast, .list] as [RexCategory]).contains(category)
    }
    private var offersAddress: Bool { category == .place || category == .event }

    /// wants and recommendations are two separate tables (see fetchWantsFeed) —
    /// a want has no rating, no photos, no tags of its own, so there's a real
    /// row-id underneath the synthetic "want-<id>" this card carries. #124:
    /// Kathryn wants to flip between "still want to try" and "done, rate it"
    /// from the same edit sheet, which means creating a row in the other
    /// table and deleting this one, not just patching a column.
    private var wantRowId: String? {
        guard rec.isWant, rec.id.hasPrefix("want-") else { return nil }
        return String(rec.id.dropFirst("want-".count))
    }

    /// Nov 22 — "want to → done: just want to make the flow smoother."
    ///
    /// Turning something you meant to try into something you have been took
    /// four steps: the "…" menu, Edit, find the "still want to try" switch,
    /// turn it off, then rate it. Three of those are navigation and only the
    /// last is the thing you came to do.
    ///
    /// Opened with this true, the sheet arrives already flipped, with the
    /// title, note and everything else carried across as it always was — so
    /// what is in front of you is the rating picker and the note you wrote
    /// when you wanted to go. The toggle is still there to flip back.
    init(
        rec: FeedRecommendation,
        startAsRated: Bool = false,
        onSaved: @escaping () -> Void,
        onDeleted: @escaping () -> Void
    ) {
        self.rec = rec
        self.onSaved = onSaved
        self.onDeleted = onDeleted
        _title = State(initialValue: rec.items?.title ?? "")
        _wantToTry = State(initialValue: rec.isWant && !startAsRated)
        _rating = State(initialValue: rec.rating)
        _note = State(initialValue: rec.note ?? "")
        _photoURLs = State(initialValue: rec.photo_urls ?? (rec.photo_url.map { [$0] } ?? []))
        _tags = State(initialValue: rec.tags ?? [])
        _thumbnailURLs = State(initialValue: rec.items?.image_url.map { [$0] } ?? [])
        _showInFeed = State(initialValue: rec.show_in_feed ?? true)
        _linkURL = State(initialValue: rec.items?.link_url ?? "")
        _taggedFriendIds = State(initialValue: Set(rec.taggedFriends.map { $0.id }))
        _recipeText = State(initialValue: rec.items?.recipe_text ?? "")
        _address = State(initialValue: rec.items?.address ?? "")
        _lat = State(initialValue: rec.items?.lat)
        _lng = State(initialValue: rec.items?.lng)
        _genre = State(initialValue: rec.items?.genre ?? "")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: RexSpacing.xl) {
                    if rec.items != nil {
                        VStack(alignment: .leading, spacing: RexSpacing.sm) {
                            Text("Title").font(RexFont.text(14, weight: .semibold))
                            // This is the shared catalogue entry's title, not
                            // just your own take on it — anyone who's Rex'd
                            // the same thing sees the fix too, same as
                            // correcting a place's address does. Worth it:
                            // there was previously no way to fix a typo'd
                            // title at all, short of deleting and re-adding.
                            TextField("Title", text: $title)
                                .font(RexFont.display(22, weight: .semibold))
                                .foregroundStyle(RexColor.foreground)
                        }

                        // #125 — same shared-catalogue model as the title
                        // above: this is the cover shown on every card and
                        // the item page, not this take's own "Photos" below.
                        VStack(alignment: .leading, spacing: RexSpacing.sm) {
                            Text("Thumbnail").font(RexFont.text(14, weight: .semibold))
                            PhotoPickerView(photoURLs: $thumbnailURLs, maxPhotos: 1)
                        }

                        // #45 — was write-once at creation (AddRexView's own
                        // "Link" field); this is the same shared-catalogue
                        // field, just now fixable after the fact too.
                        if offersLink {
                            VStack(alignment: .leading, spacing: RexSpacing.sm) {
                                Text("Link").font(RexFont.text(14, weight: .semibold))
                                TextField("https://…", text: $linkURL)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .font(RexFont.text(15))
                                    .padding(RexSpacing.md)
                                    .background(RexColor.card)
                                    .clipShape(RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous)
                                            .stroke(RexColor.border, lineWidth: 1)
                                    )
                            }
                        }
                    }

                    // #183 — same shared-catalogue model as title/link:
                    // fixes an address typo, or a place that's moved, for
                    // everyone who's Rex'd it — not just this take. Coords
                    // only ever move together with a fresh geocode, never
                    // edited directly, so they can't drift out of sync with
                    // whatever address is actually showing.
                    if offersAddress {
                        VStack(alignment: .leading, spacing: RexSpacing.sm) {
                            Text("Address").font(RexFont.text(14, weight: .semibold))
                            TextField("Address", text: $address, axis: .vertical)
                                .font(RexFont.text(15))
                                .padding(RexSpacing.md)
                                .background(RexColor.card)
                                .clipShape(RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous)
                                        .stroke(RexColor.border, lineWidth: 1)
                                )
                                .onChange(of: address) { _, _ in scheduleAddressSearch() }

                            if !addressHits.isEmpty {
                                VStack(spacing: 0) {
                                    ForEach(addressHits) { hit in
                                        Button {
                                            applyAddressHit(hit)
                                        } label: {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(hit.title)
                                                    .font(RexFont.text(14, weight: .medium))
                                                    .foregroundStyle(RexColor.foreground)
                                                if let sub = hit.address ?? hit.subtitle, !sub.isEmpty {
                                                    Text(sub)
                                                        .font(RexFont.text(12))
                                                        .foregroundStyle(RexColor.mutedForeground)
                                                        .lineLimit(1)
                                                }
                                            }
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(RexSpacing.sm)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        if hit.id != addressHits.last?.id {
                                            Rectangle().fill(RexColor.divider).frame(height: 1)
                                        }
                                    }
                                }
                                .background(RexColor.card)
                                .clipShape(RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous)
                                        .stroke(RexColor.border, lineWidth: 1)
                                )
                            }

                            HStack(spacing: RexSpacing.sm) {
                                Button {
                                    Task { await recheckLocation() }
                                } label: {
                                    if isGeocoding {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Label("Re-check location", systemImage: "mappin.and.ellipse")
                                    }
                                }
                                .font(RexFont.text(13, weight: .medium))
                                .disabled(isGeocoding || address.trimmingCharacters(in: .whitespaces).isEmpty)
                                if lat != nil, lng != nil {
                                    Label("Pin set", systemImage: "checkmark.circle.fill")
                                        .font(RexFont.text(12))
                                        .foregroundStyle(RexColor.mutedForeground)
                                }
                            }
                            // "This recheck location button doesn't work" —
                            // it was correctly disabled (nothing to geocode
                            // with an empty address — common for a
                            // document-imported place, which never gets one
                            // set at all, per #135), just silently, with no
                            // way to tell "disabled, type an address first"
                            // apart from "broken."
                            if address.trimmingCharacters(in: .whitespaces).isEmpty {
                                Text("Type an address above, then re-check to set the pin.")
                                    .font(RexFont.text(12))
                                    .foregroundStyle(RexColor.mutedForeground)
                            }
                            if let geocodeError {
                                Text(geocodeError)
                                    .font(RexFont.text(12))
                                    .foregroundStyle(RexColor.destructive)
                            }
                        }
                    }

                    // #183 — "Type of place"/"Type" at creation (AddRexView's
                    // FlowChips, keyed by rexSubcategories) was write-once
                    // too, so this screen added a free-text box for it.
                    //
                    // Oct 3 — "Sub-categories are free text, should be chips.
                    // They drive the map's pin colours and the filter row, so
                    // typos quietly produce uncoloured pins." Exactly right,
                    // and this box was the only way to produce one: the Add
                    // form has always been chips, so every typo'd subcategory
                    // in the database came through here. Same chips now, with
                    // the comma-joined string as the storage format either
                    // way, so nothing about what's written changes.
                    if case let options = rexOrderedSubcategories(category), !options.isEmpty {
                        VStack(alignment: .leading, spacing: RexSpacing.sm) {
                            Text(category == .place ? "Type of place" : "Type")
                                .font(RexFont.text(14, weight: .semibold))
                            FlowChips(options: chipOptions(options), selected: subcategorySelection)
                        }
                    }

                    // Oct 7 — "should be able to amend the link." Retyping the
                    // title never fixed a wrong match: the cover, the author
                    // and the genre all come from the catalogue entry, so a
                    // Rex attached to the wrong book stayed attached to it
                    // under a corrected name. Only for the categories that
                    // have a catalogue behind them — a place you typed in has
                    // nothing to re-pick from.
                    if [.book, .movie, .tv, .podcast].contains(category) {
                        Button {
                            repicking = true
                        } label: {
                            Label("Change which \(category.label.lowercased()) this is",
                                  systemImage: "arrow.triangle.2.circlepath")
                                .font(RexFont.text(13, weight: .semibold))
                                .foregroundStyle(RexColor.primary)
                        }
                        .buttonStyle(.plain)
                    }

                    // Oct 7 — the cuisine, editable for the same reason the
                    // shape is: the backfill guessed a lot of these from what
                    // Google called the place, and a guess you can't correct is
                    // worse than no guess.
                    if category == .place, servesFood {
                        VStack(alignment: .leading, spacing: RexSpacing.sm) {
                            Text("Type of food")
                                .font(RexFont.text(14, weight: .semibold))
                            FlowChips(options: rexCuisines, selected: cuisineSelection)

                            Text("Dish")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(RexColor.foreground)
                            FlowChips(options: rexDishes, selected: dishSelection)
                        }
                    }

                    // #172 — was write-once at creation, same gap
                    // title/link/thumbnail had before their own fixes.
                    if category == .recipe {
                        RecipeEditorView(recipeText: $recipeText, title: $title)
                    }

                    // #124: a want and a Rex are different tables underneath,
                    // so this switch is what decides which one saving writes
                    // to — not just a display toggle.
                    VStack(alignment: .leading, spacing: RexSpacing.sm) {
                        Text("Status").font(RexFont.text(14, weight: .semibold))
                        Picker("Status", selection: $wantToTry) {
                            Text("Rated").tag(false)
                            Text("Still want to try").tag(true)
                        }
                        .pickerStyle(.segmented)
                        if wantToTry {
                            Text("Photos and tags don't carry over to a want-to-try — rate it once you've actually been.")
                                .font(RexFont.text(12))
                                .foregroundStyle(RexColor.mutedForeground)
                        }
                    }

                    // Oct 7 — not for a list. A list is a container for other
                    // people's Rex, so the ratings belong to the things inside
                    // it; offering one here is what let a list wear a 👌 in the
                    // first place. The same reason trips and lists are created
                    // unrated (see approveStagingAsList).
                    if !wantToTry, category != .list {
                        VStack(alignment: .leading, spacing: RexSpacing.sm) {
                            Text("Your rating").font(RexFont.text(14, weight: .semibold))
                            RexRatingPicker(value: $rating, clearable: true)
                        }
                    }

                    VStack(alignment: .leading, spacing: RexSpacing.sm) {
                        Text("Note").font(RexFont.text(14, weight: .semibold))
                        // Oct 4 — same ceiling problem as the Add form's
                        // note box: past six lines it scrolled under the caret.
                        TextField("What did you think?", text: $note, axis: .vertical)
                            .font(RexFont.text(15))
                            .lineLimit(3...14)
                            .padding(RexSpacing.md)
                            .background(RexColor.card)
                            .clipShape(RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous)
                                    .stroke(RexColor.border, lineWidth: 1)
                            )
                    }

                    if !wantToTry {
                    VStack(alignment: .leading, spacing: RexSpacing.sm) {
                        Text("Tags").font(RexFont.text(14, weight: .semibold))
                        if !tags.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: RexSpacing.xs) {
                                    ForEach(tags, id: \.self) { tag in
                                        HStack(spacing: 4) {
                                            Text("#\(tag)").font(RexFont.text(12, weight: .medium))
                                            Button {
                                                tags.removeAll { $0 == tag }
                                            } label: {
                                                Image(systemName: "xmark").font(.system(size: 9))
                                            }
                                            .buttonStyle(.plain)
                                        }
                                        .foregroundStyle(RexColor.badgeForeground)
                                        .padding(.horizontal, RexSpacing.sm)
                                        .padding(.vertical, 4)
                                        .background(RexColor.badgeBackground)
                                        .clipShape(Capsule())
                                    }
                                }
                            }
                        }
                        TextField("Add a tag, press return", text: $tagDraft)
                            .font(RexFont.text(15))
                            .autocorrectionDisabled()
                            .onSubmit(addTag)
                            .padding(RexSpacing.md)
                            .background(RexColor.card)
                            .clipShape(RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous)
                                    .stroke(RexColor.border, lineWidth: 1)
                            )
                    }
                    }

                    if !wantToTry {
                    VStack(alignment: .leading, spacing: RexSpacing.sm) {
                        Text("Tag friends").font(RexFont.text(14, weight: .semibold))
                        FriendTagPickerView(selectedIds: $taggedFriendIds)
                    }
                    }

                    if !wantToTry {
                        VStack(alignment: .leading, spacing: RexSpacing.sm) {
                            Text("Photos").font(RexFont.text(14, weight: .semibold))
                            PhotoPickerView(photoURLs: $photoURLs)
                        }
                    }

                    // #134 — was List-items-only. Anything you've Rex'd can
                    // sit off the main feed (still on your profile, still on
                    // the item's own page) without needing to delete it.
                    if !wantToTry {
                        Toggle(isOn: $showInFeed) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Show on feed").font(RexFont.text(14, weight: .semibold))
                                Text("Still shows on your profile and this item's page either way.")
                                    .font(RexFont.text(12))
                                    .foregroundStyle(RexColor.mutedForeground)
                            }
                        }
                        .tint(RexColor.primary)
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(RexFont.text(13))
                            .foregroundStyle(RexColor.destructive)
                    }

                    Button {
                        Task { await save() }
                    } label: {
                        if isSaving {
                            ProgressView().tint(RexColor.primaryForeground)
                        } else {
                            Text("Save changes")
                        }
                    }
                    .buttonStyle(RexPrimaryButtonStyle())
                    .disabled(isSaving)

                    Button("Delete this Rex", role: .destructive) { confirmDelete = true }
                        .font(RexFont.text(14, weight: .semibold))
                        .foregroundStyle(RexColor.destructive)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, RexSpacing.xl)
                }
                .padding(RexSpacing.page)
            }
            .background(RexColor.background.ignoresSafeArea())
            .navigationTitle("Edit Rex")
            .rexDismissableKeyboard()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
            .alert("Delete this Rex?", isPresented: $confirmDelete) {
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) { Task { await deleteRex() } }
            } message: {
                Text("This can't be undone.")
            }
            .sheet(isPresented: $repicking) {
                RepickItemSheet(
                    category: category,
                    currentTitle: rec.items?.title ?? title
                ) { hit in
                    await repoint(to: hit)
                }
            }
            .alert("Couldn't change it", isPresented: Binding(
                get: { repickError != nil },
                set: { if !$0 { repickError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(repickError ?? "")
            }
        }
        .tint(RexColor.primary)
    }

    /// Moves this Rex onto the catalogue entry that was picked, creating that
    /// entry if nobody has Rex'd it yet — createItem dedupes on the external
    /// id, so picking a book a friend already has reuses their row and the two
    /// of you end up on the same page rather than on two copies of it.
    ///
    /// The item itself is never rewritten: it is shared by everyone who has
    /// Rex'd it, and editing one to be a different book would silently change
    /// what they said they read.
    private func repoint(to hit: RexSearchHit) async {
        do {
            let itemId = try await RexAPI.shared.createItem(
                type: category.rawValue,
                title: hit.title,
                subtitle: hit.subtitle,
                address: hit.address,
                hit: hit
            )
            guard itemId != rec.item_id else { return }
            try await RexAPI.shared.repointRecommendation(id: rec.id, toItemId: itemId)
            onSaved()
            dismiss()
        } catch {
            repickError = error.localizedDescription
        }
    }

    /// Same debounced search-as-you-type AddTripStopSheet's own address
    /// field uses. category is always .place or .event here (offersAddress
    /// gates the whole section on exactly those), matching what
    /// RexSearch.search expects.
    private func scheduleAddressSearch() {
        addressSearchTask?.cancel()
        let term = address
        guard term.trimmingCharacters(in: .whitespaces).count >= 2 else { addressHits = []; return }
        addressSearchTask = Task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if Task.isCancelled { return }
            let results = await RexSearch.search(category: category, query: term)
            if Task.isCancelled { return }
            await MainActor.run { addressHits = results }
        }
    }

    /// A picked suggestion already carries real coordinates — no need for
    /// the separate "re-check" geocode round-trip a hand-typed address
    /// still needs.
    private func applyAddressHit(_ hit: RexSearchHit) {
        address = hit.address ?? hit.title
        if let hitLat = hit.lat, let hitLng = hit.lng {
            lat = hitLat
            lng = hitLng
        }
        addressHits = []
        geocodeError = nil
    }

    /// #183 — re-geocodes whatever's currently typed in the address field.
    /// Doesn't save anything itself (that's still "Save changes", same as
    /// every other field here) — just updates lat/lng in memory so you can
    /// see it worked (or didn't) before committing.
    private func recheckLocation() async {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isGeocoding = true
        geocodeError = nil
        // Oct 13 — through pinpoint rather than geocode: this asks Places for
        // the venue by name first, and refuses an answer in the wrong country.
        // The old call went straight to the Geocoding API, which is built for
        // street addresses and carried a Europe bias, so the button faithfully
        // re-fetched the same wrong pin.
        if let located = await RexSearch.pinpoint(name: title, address: trimmed) {
            lat = located.lat
            lng = located.lng
            // Google's own wording for the place, which is usually tidier than
            // what was typed and is what the pin actually refers to.
            if let resolved = located.address, !resolved.isEmpty { address = resolved }
        } else {
            geocodeError = "Couldn't place that one. Check the address names the town and country, then try again."
        }
        isGeocoding = false
    }

    private func addTag() {
        let t = tagDraft.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "")
        guard !t.isEmpty, !tags.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }), tags.count < 8 else {
            tagDraft = ""
            return
        }
        tags.append(t)
        tagDraft = ""
    }

    private func save() async {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            errorMessage = "Title can't be empty."
            return
        }
        // A want turning into a Rex needs an actual rating — otherwise
        // "still want to try" -> "rated" would silently create a Rex nobody
        // rated, which is exactly the state this switch is meant to avoid.
        if wantRowId != nil, !wantToTry, rating <= 0 {
            errorMessage = "Pick a rating to mark this as done."
            return
        }
        isSaving = true
        errorMessage = nil
        // Commit a tag the user typed but didn't submit, so it isn't silently lost.
        addTag()
        do {
            // Only actually hits the network if it changed — every other
            // card sharing this item doesn't need a write on every save.
            if let item = rec.items, trimmedTitle != item.title {
                try await RexAPI.shared.updateItemTitle(itemId: rec.item_id, title: trimmedTitle)
            }
            let newThumbnail = thumbnailURLs.first
            if newThumbnail != rec.items?.image_url {
                try await RexAPI.shared.updateItemImageURL(itemId: rec.item_id, imageURL: newThumbnail)
            }
            if offersLink {
                let trimmedLink = linkURL.trimmingCharacters(in: .whitespaces)
                let newLink = trimmedLink.isEmpty ? nil : trimmedLink
                if newLink != rec.items?.link_url {
                    try await RexAPI.shared.updateItemLinkURL(itemId: rec.item_id, linkURL: newLink)
                }
            }
            if category == .recipe, recipeText != (rec.items?.recipe_text ?? "") {
                try await RexAPI.shared.updateItemRecipeText(itemId: rec.item_id, recipeText: recipeText)
            }
            if offersAddress {
                let trimmedAddress = address.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmedAddress != (rec.items?.address ?? "") || lat != rec.items?.lat || lng != rec.items?.lng {
                    try await RexAPI.shared.updateItemAddressAndCoords(itemId: rec.item_id, address: trimmedAddress, lat: lat, lng: lng)
                }
            }
            if rexSubcategories[category] != nil {
                let trimmedGenre = genre.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmedGenre != (rec.items?.genre ?? "") {
                    try await RexAPI.shared.updateItemGenre(itemId: rec.item_id, genre: trimmedGenre)
                }
            }

            switch (wantRowId, wantToTry) {
            case (_?, true):
                // Still a want, nothing to convert — just the note. Upserts
                // on (user_id, item_id), same row as before.
                // Deliberately turning your own Rex back into a want — the
                // kind that posts, not a bookmark of someone else's.
                try await RexAPI.shared.createWant(itemId: rec.item_id, note: note.isEmpty ? nil : note, source: "add")
            case (let id?, false):
                // Want -> rated: this row moves tables. Create the
                // recommendation first — if that fails, the want is still
                // there rather than the Rex vanishing into neither table.
                let newRecId = try await RexAPI.shared.createRecommendation(
                    itemId: rec.item_id, rating: rating,
                    note: note.isEmpty ? nil : note,
                    photoURLs: photoURLs, tags: tags,
                    showInFeed: showInFeed,
                    returningId: !taggedFriendIds.isEmpty
                )
                if !taggedFriendIds.isEmpty {
                    try? await RexAPI.shared.setTaggedFriends(recommendationId: newRecId, userIds: Array(taggedFriendIds))
                }
                try await RexAPI.shared.deleteWant(id: id)
            case (nil, true):
                // Rated -> want: same ordering logic, create then delete.
                // Deliberately turning your own Rex back into a want — the
                // kind that posts, not a bookmark of someone else's.
                try await RexAPI.shared.createWant(itemId: rec.item_id, note: note.isEmpty ? nil : note, source: "add")
                try await RexAPI.shared.deleteRecommendation(id: rec.id)
            case (nil, false):
                try await RexAPI.shared.updateRecommendation(
                    id: rec.id, rating: rating,
                    note: note.isEmpty ? nil : note,
                    photoURLs: photoURLs, tags: tags
                )
                // Separate call rather than folding into updateRecommendation
                // — that function is shared with every other Rex edit path
                // (want<->rated conversion aside) and #134 is the first
                // caller that ever needs this column touched.
                if showInFeed != (rec.show_in_feed ?? true) {
                    try await RexAPI.shared.updateShowInFeed(recommendationId: rec.id, showInFeed: showInFeed)
                }
                if taggedFriendIds != Set(rec.taggedFriends.map { $0.id }) {
                    try? await RexAPI.shared.setTaggedFriends(recommendationId: rec.id, userIds: Array(taggedFriendIds))
                }
            }
            onSaved()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
        isSaving = false
    }

    private func deleteRex() async {
        do {
            if let wantRowId {
                try await RexAPI.shared.deleteWant(id: wantRowId)
            } else {
                try await RexAPI.shared.deleteRecommendation(id: rec.id)
            }
            onDeleted()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
