import SwiftUI
import CoreLocation
import MapKit

/// Places and events on a Google map, matching the web app's basemap.
/// Opens centred on the user with a 10-mile radius; falls back to fitting the
/// pins when location isn't available.
struct RexMapView: View {
    /// Bumped by MainTabView every time this tab becomes active — TabView
    /// keeps tabs alive rather than recreating them, so without this a
    /// deleted item's pin would sit on the map until the app relaunched.
    var refreshSignal: Int = 0
    /// #133 "view on map" — set by MainTabView when a card's map icon is
    /// tapped elsewhere in the app. Carries its own nonce so tapping the
    /// same card's icon twice in a row still re-centres.
    var focusRequest: MapFocusRequest? = nil

    @State private var places: [MapPlace] = []
    /// Dec 27 - anonymised pins from friends of friends. Kept apart from
    /// `places` for the same reason the want-to-try pins are: nothing
    /// downstream should be able to mistake one for the other.
    @State private var friendOfFriendPlaces: [AnonymousMapPlace] = []
    @State private var selectedAnonymousPlace: AnonymousMapPlace?
    @State private var isLoading = true
    @State private var errorMessage: String?
    /// Sept 9 — the map's three sheets as one value. Stacking `.sheet`
    /// modifiers on the same view silently drops all but one of them (see
    /// FeedView.ActiveSheet), so "follow a trip" and long-press-to-add
    /// were both dead. Derived from the three existing states rather than
    /// replacing them, so every call site that sets one still reads the
    /// way it did.
    private enum MapSheet: Identifiable {
        case place(MapPlace)
        case tripSearch
        /// Dec 6 — "I want to be able to search on the map for a place."
        case placeSearch
        case newRex(RexSearchHit)
        /// Oct 14 — several places at one point, which no zoom can separate.
        case pickOne([MapPlace])
        /// Oct 18 — "fix the edit from a map pin function."
        ///
        /// This was its own `.sheet(item:)` alongside the one below, which is
        /// the exact arrangement the note on that binding warns about: a
        /// second sheet on the same view loses to the one already showing.
        /// And the editor is always opened from inside the place sheet, so it
        /// was always the one losing. Editing takes priority here, because
        /// you asked for it from the sheet it replaces.
        case edit(FeedRecommendation)
        /// Dec 27 - a place a friend of a friend Rex'd. Its own case rather
        /// than a `.place` with the names stripped, because the two carry
        /// different types: there is no person in an AnonymousMapPlace to
        /// strip, which is the point.
        case anonymous(AnonymousMapPlace)

        init?(place: MapPlace?, tripSearch: Bool, placeSearch: Bool, hit: RexSearchHit?, stacked: [MapPlace], editing: FeedRecommendation?, anonymous: AnonymousMapPlace?) {
            if let editing { self = .edit(editing) }
            else if let place { self = .place(place) }
            else if let anonymous { self = .anonymous(anonymous) }
            else if !stacked.isEmpty { self = .pickOne(stacked) }
            else if placeSearch { self = .placeSearch }
            else if tripSearch { self = .tripSearch }
            else if let hit { self = .newRex(hit) }
            else { return nil }
        }

        var id: String {
            switch self {
            case .place(let place): return "place-\(place.id)"
            case .tripSearch: return "tripSearch"
            case .placeSearch: return "placeSearch"
            case .newRex(let hit): return "newRex-\(hit.id)"
            case .pickOne(let places): return "pickOne-" + places.map(\.id).joined(separator: "-")
            case .edit(let rec): return "edit-\(rec.id)"
            case .anonymous(let place): return "anonymous-\(place.id)"
            }
        }
    }

    @State private var selectedPlace: MapPlace?
    /// Places sharing one point, offered as a list because zooming cannot
    /// pull them apart.
    @State private var stackedPlaces: [MapPlace] = []
    /// See GoogleMapView.fitToPlacesNonce.
    @State private var tripFitNonce = 0
    @State private var userCoordinate: CLLocationCoordinate2D?
    @State private var areaName: String?
    /// Oct 16 — "I want to be able to press the location in the top left and
    /// select a place to find Rex", and 15 Oct, "can we make it so that you
    /// can change this place if you're looking for Rex in a specific town /
    /// village / part of London?"
    ///
    /// Somewhere chosen by hand, which outranks where the phone says you are
    /// until it's cleared. Every pin is already loaded — fetchMapPlaces has
    /// no radius — so this only ever moves the camera and renames the header.
    @State private var chosenArea: MapArea?
    @State private var showingAreaPicker = false
    /// Where the camera has been told to go, separately from the label: the
    /// clear button renames the header back to "near you" *and* flies home,
    /// and those are two different pieces of state.
    @State private var cameraTarget: MapRecentre?
    @State private var recentreToken = 0

    private func recentre(on coordinate: CLLocationCoordinate2D) {
        recentreToken += 1
        cameraTarget = MapRecentre(
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            token: recentreToken
        )
    }
    /// Sept 15 — location declined (or restricted). The map works without
    /// it — it centres on the pins instead — but the header shouldn't claim
    /// "near you", and there should be a way to change your mind.
    @State private var locationDenied = false
    @State private var filter: RexCategory?
    /// Sept 5 — sub-category ("Restaurant", "Bar", …) and person filters,
    /// replacing/joining the old Places-vs-Events chips.
    @State private var subFilter: String?
    @State private var personFilter: String?
    /// Oct 3 — show only places you've marked want-to-try.
    @State private var wantsOnly = false
    /// Oct 4 — what the camera is currently looking at, so the map can offer
    /// the trips that belong to wherever you have panned to.
    @State private var visibleRegion: MKCoordinateRegion?
    /// Oct 5 — branches of chains your friends rate that nobody has been to.
    /// Kept apart from `places` so nothing downstream can mistake one for a
    /// recommendation.
    @State private var unvisitedBranches: [MapPlace] = []
    /// Recommendation id of the trip we're following, if any.
    @State private var tripFilter: String?
    /// Set alongside tripFilter whenever we follow a trip, so the "Following
    /// X" banner doesn't depend on tripTitles having that trip in it (see
    /// focusedTripPlaces below for why that's no longer a safe assumption).
    @State private var followingTripTitle: String?
    @State private var tripTitles: [String: String] = [:]
    /// A followed trip's own stops, fetched directly rather than filtered
    /// out of `places` — that array is only the most-recently-added 200
    /// places overall, which was fine when the only way to follow a trip was
    /// tapping a chip built from that same sample. TripSearchView lets you
    /// pick any trip, so a followed trip needs a guaranteed-complete fetch.
    @State private var focusedTripPlaces: [MapPlace]?
    @State private var openTrip: TripRoute?
    @State private var showingTripSearch = false
    @State private var showingPlaceSearch = false
    /// A focus this screen raised itself — picking a place out of search.
    /// Kept apart from the `focusRequest` the tab bar hands in, so one does
    /// not overwrite the other, and merged at the point the map is built.
    @State private var ownFocus: MapFocusRequest?
    @State private var ownFocusNonce = 0
    /// The place being filed into a trip from its own pin.
    @State private var addingToTrip: MapPlace?
    /// Oct 3 — editing your own Rex straight from the map's place card. The
    /// card carries only a stub of each Rex, so the full row is fetched when
    /// the button is pressed rather than on every pin tap.
    @State private var editingRec: FeedRecommendation?
    @State private var isOpeningEditor = false
    /// Which height the place sheet is at — summary, or the full page.
    @State private var placeSheetDetent: PresentationDetent = .fraction(0.5)
    /// Oct 3 — the catalogue row behind the open pin, for the content the
    /// resting card now shows: its photos, what it is, and today's hours.
    @State private var sheetItem: RexItem?
    /// Drives the chevron's slow float on the "more below" bar.
    @State private var nudge: CGFloat = -3
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// #106 — a list alongside the map, for when scanning names beats
    /// panning pins around, plus a sort the map itself has no use for.
    @State private var showingList = false
    @State private var sortMode: MapSortMode = .recent
    /// topBar floats over the map (by design — the map should still be
    /// visible/pannable underneath it), but the list needs to know its
    /// actual height to avoid starting underneath it. Measured rather than
    /// guessed since the bar's height changes (trip banner, sort row).
    @State private var topBarHeight: CGFloat = 160
    /// #167 — "add a Rex by finding a place on the map first": long-press
    /// drops a pin, reverse-geocodes it (same CLGeocoder already used for
    /// areaName below) into a real address, then opens Add a Rex prefilled.
    @State private var isResolvingLongPress = false
    @State private var pendingPlaceHit: RexSearchHit?
    @State private var longPressError: String?

    enum MapSortMode: String, CaseIterable {
        case recent = "Most recent"
        case mostRexd = "Most Rex'd"
    }

    /// fetchMapPlaces already orders by the item's created_at descending, so
    /// "most recent" is just the array's existing order — no extra fetch or
    /// model field needed. "Most Rex'd" sorts by how many recommendations
    /// are embedded per place, which is already fetched too.
    private var sortedVisiblePlaces: [MapPlace] {
        switch sortMode {
        case .recent: return visiblePlaces
        case .mostRexd: return visiblePlaces.sorted { $0.recommendations.count > $1.recommendations.count }
        }
    }

    private static let milesToMeters = 1609.34
    private var radiusMeters: Double { 10 * Self.milesToMeters }

    private var visiblePlaces: [MapPlace] {
        // Following a trip shows only its stops, the way the web map does —
        // from their own dedicated fetch, not filtered out of the general
        // sample (see focusedTripPlaces).
        var out = tripFilter != nil ? (focusedTripPlaces ?? []) : places
        if let filter { out = out.filter { RexCategory(rawType: $0.type) == filter } }
        if let subFilter {
            out = out.filter { place in
                if subFilter == "Event" { return RexCategory(rawType: place.type) == .event }
                return splitGenres(place.genre).contains { $0.caseInsensitiveCompare(subFilter) == .orderedSame }
            }
        }
        // Sept 5 — "filter map by people". A place stays if anyone whose Rex
        // put it on the map is the person picked; one pin can carry several
        // people's Rex, so this is "contains", not "belongs to".
        if let personFilter {
            out = out.filter { $0.recommendations.contains { $0.user_id == personFilter } }
        }
        // Oct 3 — a want-to-try filter. A want carries the synthetic "want-"
        // id fetchMapWants gives it, which is also how the merge in load()
        // tells the two apart when one place is both.
        if wantsOnly {
            out = out.filter { $0.recommendations.contains { $0.id.hasPrefix("want-") } }
        }
        return out
    }

    /// Everyone whose Rex appears on the map right now, for the people
    /// filter — built from the pins themselves rather than the friends list,
    /// so it only ever offers someone who actually has something to show.
    private var peopleOnMap: [(id: String, name: String)] {
        var byId: [String: String] = [:]
        for place in places {
            for rec in place.recommendations {
                guard let profile = rec.profiles else { continue }
                byId[rec.user_id] = profile.display_name ?? profile.username
            }
        }
        return byId
            .map { (id: $0.key, name: $0.value) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// How many places and events have no coordinates, so aren't on this map
    /// at all. Counted rather than listed here — the list is its own screen.
    ///
    /// Oct 7 — admins only. It is a repair job on everybody's data, not a
    /// feature: the screen it leads to edits items other people posted, and
    /// an ordinary user has no reason to be handed a list of two hundred
    /// chores. Counted only when the check passes, so nobody else pays for
    /// the query either.
    @State private var pinlessCount = 0
    @State private var isAdmin = false

    /// The cuisines worth offering right now: only once a food-serving shape
    /// is the active filter, and only those actually on the map. A cuisine row
    /// under "Museum" would be thirteen chips that filter to nothing.
    ///
    /// A cuisine stays listed while it is itself the filter, or the row would
    /// vanish underneath the chip you just tapped.
    private var cuisinesBelow: [String] {
        let foodShapes = ["Restaurant", "Pub", "Bar", "Caf\u{00E9}", "Bakery"]
        guard let active = subFilter else { return [] }
        guard foodShapes.contains(active)
                || rexCuisines.contains(active)
                || rexDishes.contains(active) else { return [] }
        return cuisinesOnMap
    }

    /// The cuisines present among the places currently loaded, in Kathryn's
    /// order rather than whatever order they were found in.
    private var cuisinesOnMap: [String] {
        var inUse = Set<String>()
        for place in places {
            for genre in splitGenres(place.genre) { inUse.insert(genre.lowercased()) }
        }
        // Oct 14 — dishes read the same way as cuisines here: both are just
        // words in the genre string, and both answer the same question.
        return (rexCuisines + rexDishes).filter { inUse.contains($0.lowercased()) }
    }

    /// A sub-category chip, tinted with the colour its pins use.
    private func subcategoryChip(_ name: String) -> some View {
        let color = rexSubcategoryColor(
            genre: name == "Event" ? nil : name,
            type: name == "Event" ? "event" : "place"
        )
        let active = subFilter == name
        return Button {
            subFilter = active ? nil : name
            filter = nil
        } label: {
            HStack(spacing: 5) {
                // Dec 6 — "and repeat the icons here." The chips carried a
                // 7-point dot in the sub-category's colour, which said what
                // colour to look for but not what shape. The pins carry an
                // icon as well as a colour, so the key that reads them should
                // too — a fork and knife beside "Restaurant" is the same mark
                // you are hunting for on the map, and colour alone was asking
                // people to tell amber from gold.
                Image(systemName: rexSubcategorySymbol(
                    genre: name == "Event" ? nil : name,
                    type: name == "Event" ? "event" : "place"
                ))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(color)
                Text(name)
            }
            .font(RexFont.text(12.5, weight: .medium))
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(active ? color.opacity(0.16) : RexColor.card)
            .foregroundStyle(active ? color : RexColor.foreground)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(active ? color : RexColor.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    /// Centre on the user if we have them, otherwise on where their Rex
    /// actually are.
    ///
    /// Oct 2 — "for me the map always starts in Mali?". It did. This used to
    /// take the midpoint of the bounding box of every pin, and a collection
    /// spanning London, Lisbon, Seattle, Vancouver and Athens has its box
    /// centred in the Atlantic off West Africa. The midpoint of a global
    /// spread is reliably somewhere nobody has ever been.
    ///
    /// The median is the right average here: it lands wherever most of the
    /// pins are and ignores the handful on another continent, which is what
    /// "where are my places" means in practice.
    private var center: CLLocationCoordinate2D? {
        // A zero coordinate is what Core Location hands back before it has a
        // fix, and 0,0 is in the Gulf of Guinea — the same failure wearing a
        // different hat.
        if let userCoordinate, CLLocationCoordinate2DIsValid(userCoordinate),
           abs(userCoordinate.latitude) > 0.0001 || abs(userCoordinate.longitude) > 0.0001 {
            return userCoordinate
        }
        let coords = visiblePlaces.compactMap { p -> CLLocationCoordinate2D? in
            guard let lat = p.lat, let lng = p.lng else { return nil }
            return CLLocationCoordinate2D(latitude: lat, longitude: lng)
        }
        guard !coords.isEmpty else { return nil }
        func median(_ values: [Double]) -> Double {
            let sorted = values.sorted()
            return sorted[sorted.count / 2]
        }
        return CLLocationCoordinate2D(
            latitude: median(coords.map(\.latitude)),
            longitude: median(coords.map(\.longitude))
        )
    }

    var body: some View {
        ZStack(alignment: .top) {
            RexColor.background.ignoresSafeArea()

            if isLoading {
                ProgressView()
            } else if let errorMessage {
                errorState(errorMessage)
            } else if showingList {
                placesList
            } else {
                GoogleMapView(
                    places: visiblePlaces,
                    center: center,
                    radiusMeters: radiusMeters,
                    focusRequest: ownFocus ?? focusRequest,
                    onSelect: { selectedPlace = $0 },
                    onSelectMany: { stackedPlaces = $0 },
                    // Dec 27 - hidden under the same two filters as the
                    // unvisited branches below. Someone narrowing to one
                    // trip, or to their own want-to-try list, is asking a
                    // specific question that an anonymous pin cannot answer.
                    friendOfFriendPlaces: wantsOnly || tripFilter != nil ? [] : friendOfFriendPlaces,
                    onSelectAnonymous: { selectedAnonymousPlace = $0 },
                    onLongPress: { coordinate in Task { await resolveLongPress(coordinate) } },
                    highlightGenre: subFilter,
                    onRegionChange: { visibleRegion = $0 },
                    unvisitedBranches: wantsOnly || tripFilter != nil ? [] : unvisitedBranches,
                    fitToPlacesNonce: tripFitNonce,
                    recentreOn: cameraTarget
                )
                .ignoresSafeArea(edges: .bottom)
                .overlay(alignment: .bottom) { tripsInViewBar }
            }

            if isResolvingLongPress {
                VStack(spacing: RexSpacing.sm) {
                    ProgressView().tint(.white)
                    Text("Finding this place…")
                        .font(RexFont.text(13, weight: .medium))
                        .foregroundStyle(.white)
                }
                .padding(RexSpacing.lg)
                .background(Color.black.opacity(0.65))
                .clipShape(RoundedRectangle(cornerRadius: RexRadius.card, style: .continuous))
            }

            topBar
        }
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle("")
        .toolbar(.hidden, for: .navigationBar)
        .task {
            async let placesTask: () = load()
            async let locationTask: () = resolveLocation()
            _ = await (placesTask, locationTask)
            isAdmin = await RexAPI.shared.isAdmin()
            if isAdmin {
                pinlessCount = await RexAPI.shared.fetchPlacesWithoutPin().count
            }
        }
        .onChange(of: refreshSignal) { _, _ in
            // Not isLoading = true here — that would blank the map behind
            // the spinner every time you just glance at the tab. Places
            // swap in once the fresh fetch lands; nothing visible changes
            // if nothing actually changed server-side.
            Task { await load() }
        }
        // .task(id:) rather than .onChange — this needs to fire for
        // whatever focusRequest MainTabView already set *before* this view
        // first appeared (tapping a card's map icon switches tabs and sets
        // the request in the same action), not only for later changes.
        .task(id: focusRequest) { await focusOn(focusRequest) }
        // Its own modifier rather than a case in MapSheet below: that binding
        // exists to stop three sheets fighting over the same slot, and this
        // one is opened from the header, never at the same time as a pin.
        .sheet(isPresented: $showingAreaPicker) {
            MapAreaPickerView(near: chosenArea?.coordinate ?? center) { area in
                chosenArea = area
                recentre(on: area.coordinate)
            }
        }
        // Sept 9 — one sheet modifier, not three; see FeedView.ActiveSheet.
        // "Follow a trip" and long-press-to-add-a-place were both losing to
        // the place sheet above them.
        .sheet(item: Binding(
            get: { MapSheet(place: selectedPlace, tripSearch: showingTripSearch, placeSearch: showingPlaceSearch, hit: pendingPlaceHit, stacked: stackedPlaces, editing: editingRec, anonymous: selectedAnonymousPlace) },
            set: { next in
                if next == nil {
                    selectedPlace = nil
                    selectedAnonymousPlace = nil
                    stackedPlaces = []
                    placeSheetDetent = .fraction(0.5)
                    showingTripSearch = false
                    showingPlaceSearch = false
                    pendingPlaceHit = nil
                    editingRec = nil
                }
            }
        )) { sheet in
            switch sheet {
            case .anonymous(let place):
                AnonymousPlaceSheet(place: place)
                    .presentationDetents([.fraction(0.4)])
            case .pickOne(let places):
                // Oct 14 — "these pins are not separating." They are at the
                // same address, so they never will. Naming them is the answer
                // the map could never give by zooming.
                NavigationStack {
                    List(places) { place in
                        Button {
                            stackedPlaces = []
                            selectedPlace = place
                        } label: {
                            // Dec 7 — "when you click on it should have the
                            // icons next to so you can tell what it is."
                            //
                            // This is the list that opens when two places
                            // share an address, and it was the one place on
                            // the map where a thing was named and not marked:
                            // the pins carry an icon, the filter chips carry
                            // the same icon, and then the list you reach by
                            // tapping a pin dropped it. Same symbol, same
                            // colour, so a row and the pin behind it look
                            // like each other.
                            HStack(spacing: RexSpacing.md) {
                                Image(systemName: rexSubcategorySymbol(
                                    genre: place.genre, type: place.type
                                ))
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(rexSubcategoryColor(
                                    genre: place.genre, type: place.type
                                ))
                                .frame(width: 26)

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(place.title)
                                        .font(RexFont.text(16, weight: .bold))
                                        .foregroundStyle(RexColor.foreground)
                                    if let genre = place.genre, !genre.isEmpty {
                                        Text(genre)
                                            .font(RexFont.text(13))
                                            .foregroundStyle(RexColor.mutedForeground)
                                    }
                                    if let address = place.address, !address.isEmpty {
                                        Text(address)
                                            .font(RexFont.text(12))
                                            .foregroundStyle(RexColor.mutedForeground)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .listStyle(.plain)
                    .navigationTitle("\(places.count) here")
                    .navigationBarTitleDisplayMode(.inline)
                }
                .presentationDetents([.medium])
            case .place(let place):
                // Oct 2 — "remove the details button and just go straight to
                // what we see when we click the button, then you swipe up on
                // the card and it takes you to the page for that place."
                //
                // So the sheet is the place now. Resting height is the
                // summary; drag it to full and it becomes the item's own page,
                // which is where the button used to send you.
                Group {
                    if placeSheetDetent == .large {
                        ItemDetailView(itemId: place.id, showsTitle: false)
                    } else {
                        placeSheet(place)
                    }
                }
                .presentationDetents([.fraction(0.5), .large], selection: $placeSheetDetent)
            case .placeSearch:
                MapPlaceSearchView(places: places) { place in
                    // Clear anything that could be hiding the very pin being
                    // jumped to — the same guard focusOn uses.
                    filter = nil
                    subFilter = nil
                    if tripFilter != nil { unfollowTrip() }
                    ownFocusNonce += 1
                    // Goes through the focus path rather than just moving the
                    // camera, so the pin is pulled out of its cluster and
                    // drawn with its ring. Finding the place you searched for
                    // and then having to work out which pin it is would be
                    // the 29 November complaint all over again.
                    ownFocus = MapFocusRequest(itemId: place.id, nonce: ownFocusNonce)
                    selectedPlace = place
                }
            case .tripSearch:
                TripSearchView(onSelect: { id, title in followTrip(id: id, title: title) })
            case .newRex(let hit):
                AddRexView(onDone: { pendingPlaceHit = nil; Task { await load() } }, initialPlaceHit: hit)
            case .edit(let rec):
                EditRexView(
                    rec: rec,
                    onSaved: { editingRec = nil; Task { await load() } },
                    onDeleted: { editingRec = nil; selectedPlace = nil; Task { await load() } }
                )
            }
        }
        .navigationDestination(item: $openTrip) { TripDetailView(route: $0) }
        .sheet(item: $addingToTrip) { place in
            AddToTripView(itemId: place.id, itemTitle: place.title, onDone: {})
        }
        .alert("Couldn't find that place", isPresented: Binding(
            get: { longPressError != nil },
            set: { if !$0 { longPressError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(longPressError ?? "")
        }
    }

    /// Follows a trip on the map, fetching its stops directly rather than
    /// hoping they're already in `places` (see focusedTripPlaces).
    private func followTrip(id: String, title: String) {
        tripFilter = id
        followingTripTitle = title
        focusedTripPlaces = nil
        // Other filters could hide the trip's own stops — clear them so
        // "just the pins for that trip" means all of them.
        filter = nil
        subFilter = nil
        personFilter = nil
        Task {
            focusedTripPlaces = (try? await RexAPI.shared.fetchMapPlaces(forTrip: id, tripName: title)) ?? []
            // Frame every stop once they've arrived — see GoogleMapView.
            tripFitNonce += 1
        }
    }

    private func unfollowTrip() {
        tripFilter = nil
        followingTripTitle = nil
        focusedTripPlaces = nil
    }

    /// #133 "view on map" — jumps straight to one place regardless of
    /// whatever filter or followed trip the map was already showing, and
    /// pops its info sheet the same as tapping the pin directly would.
    private func focusOn(_ request: MapFocusRequest?) async {
        guard let request else { return }
        // Dec 17 — "when you click 'view on map' in the feed, it does not
        // take you to the location of a place."
        //
        // ownFocus is set when you pick somewhere out of the map's own
        // search, and nothing ever cleared it. The map is built with
        // `ownFocus ?? focusRequest`, so from the first time you used that
        // search until the app restarted, every later jump from a feed card
        // handed GoogleMapView the stale request and the camera stayed put.
        // The place card still opened — this function runs off the incoming
        // request either way — which is what made it look like the button
        // half-worked rather than like it was being ignored.
        //
        // Cleared for a trip as well as a place: both arrive from the tab
        // bar, both are a new instruction, and a trip fit followed by a
        // stale jump to one pin would be the same bug wearing a hat.
        ownFocus = nil
        if let tripId = request.tripId {
            selectedPlace = nil
            followTrip(id: tripId, title: request.tripTitle ?? "Trip")
            return
        }
        guard let place = try? await RexAPI.shared.fetchMapPlace(itemId: request.itemId) else { return }
        // A category filter or a followed trip could hide the very place
        // being jumped to — clear both so it's guaranteed visible.
        filter = nil
        if tripFilter != nil { unfollowTrip() }
        if let idx = places.firstIndex(where: { $0.id == place.id }) {
            places[idx] = place
        } else {
            places.append(place)
        }
        selectedPlace = place
    }

    /// Location indicator + category filters, floating over the map.
    private var topBar: some View {
        VStack(alignment: .leading, spacing: RexSpacing.sm) {
            HStack(spacing: RexSpacing.sm) {
                // Oct 16 — the heading is the control now. A chevron rather
                // than a button-looking button: it sits over the map, and the
                // place name reading as tappable is the whole affordance.
                Button {
                    showingAreaPicker = true
                } label: {
                    HStack(spacing: RexSpacing.sm) {
                        Image(systemName: chosenArea == nil ? "location.fill" : "mappin.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(RexColor.primary)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        Text(chosenArea?.name
                            ?? areaName
                            ?? (locationDenied ? "Places" : "Places near you"))
                            .font(RexFont.display(18, weight: .semibold))
                            .foregroundStyle(RexColor.foreground)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(RexColor.mutedForeground)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Change the area")

                // Only while somewhere is chosen — "near you" has nothing to
                // go back to.
                if chosenArea != nil {
                    Button {
                        chosenArea = nil
                        // Clearing has to move the camera too, or the header
                        // says "near you" over a map of Margate. Nowhere to
                        // go if we never got a fix — then it just renames.
                        if let userCoordinate { recentre(on: userCoordinate) }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(RexColor.mutedForeground)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Back to places near you")
                }

                Spacer()
                // Nov 22 — the count pill that sat here is gone. It answered
                // a question nobody asks: the pins are on screen and visibly
                // countable, and a number that changes every time the map
                // moves reads as something to watch rather than something to
                // ignore. The area name next to it already says what you are
                // looking at.

                Button {
                    withAnimation(.snappy) { showingList.toggle() }
                } label: {
                    Image(systemName: showingList ? "map" : "list.bullet")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(RexColor.primary)
                        .frame(width: 30, height: 30)
                        .background(RexColor.badgeBackground)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showingList ? "Show map" : "Show list")
            }

            // Declined location: the map still works (it centres on the
            // pins), so this is an offer, not a blocker.
            if locationDenied, let settings = URL(string: UIApplication.openSettingsURLString) {
                Link(destination: settings) {
                    Label("Turn on location to centre the map on you", systemImage: "location.slash")
                        .font(RexFont.text(12, weight: .medium))
                        .foregroundStyle(RexColor.mutedForeground)
                }
            }

            if tripFilter != nil, let title = followingTripTitle {
                HStack(spacing: RexSpacing.sm) {
                    Image(systemName: "suitcase.fill").font(.system(size: 11))
                    Text("Following \(title)")
                        .font(RexFont.text(13, weight: .medium))
                        .lineLimit(1)
                    Spacer()
                    Button("Show all") { unfollowTrip() }
                        .font(RexFont.text(12, weight: .semibold))
                }
                .foregroundStyle(RexColor.primary)
                .padding(.horizontal, RexSpacing.sm + 2)
                .padding(.vertical, 7)
                .background(RexColor.badgeBackground)
                .clipShape(Capsule())
            } else {
                // The trip chip row on the map itself doesn't scale once
                // there are many trips — this is the dedicated search/browse
                // screen instead.
                // Dec 2 — "I want to be able to search on the map for a
                // place", and "this bar is weirdly fat".
                //
                // Both are this row. It searched trips and only trips, while
                // sitting across the top of a screen covered in places, which
                // is why somebody looking for one typed nothing into it. And
                // it was 58 points tall because the magnifying glass carried
                // `.frame(minHeight: 44)` — a tap target on a glyph inside a
                // button that was already the target, so the 44 bought
                // nothing and cost the row 25 points of height.
                //
                // Two controls now, each saying what it does: the long one
                // searches the places on the map, the suitcase still goes to
                // trips.
                HStack(spacing: RexSpacing.sm) {
                    Button {
                        showingPlaceSearch = true
                    } label: {
                        HStack(spacing: RexSpacing.sm) {
                            Image(systemName: "magnifyingglass").font(.system(size: 11))
                            Text("Search for a place")
                                .font(RexFont.text(13, weight: .medium))
                            Spacer()
                        }
                        .foregroundStyle(RexColor.mutedForeground)
                        .padding(.horizontal, RexSpacing.sm + 2)
                        .padding(.vertical, 10)
                        .background(RexColor.card)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(RexColor.border, lineWidth: 1))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        showingTripSearch = true
                    } label: {
                        Image(systemName: "suitcase.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(RexColor.mutedForeground)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(RexColor.card)
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(RexColor.border, lineWidth: 1))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Find a trip")
                }
            }

            // Oct 7 — "I'm in 74 and I can't see the chip to update the
            // unpinned locations."
            //
            // Because it was the twenty-eighth chip in a scrolling row, behind
            // every place type and every cuisine. It is a repair job rather
            // than a filter, so it never belonged among them: it sits on its
            // own line now, the same shape as "Looking for a trip?" above,
            // where there is nothing to scroll past.
            // Oct 9 — "we can remove this bit now", circling this row. It has
            // done its job: 198 places with no pin down to 18. What is left is
            // the tail that needs looking up one at a time, which is not worth
            // a permanent row on the screen you use most.
            //
            // Kept, but only once there is enough of a backlog to be worth an
            // interruption. Under twenty it waits; the screen itself is still
            // there and still reachable from Explore.
            if isAdmin, pinlessCount >= 20 {
                NavigationLink(value: PlacesWithoutPinRoute()) {
                    HStack(spacing: RexSpacing.sm) {
                        // Same 44-in-a-row bug as the search bar above it:
                        // the row is the button, so the glyph's own frame was
                        // only ever making this 25 points taller.
                        Image(systemName: "mappin.slash").font(.system(size: 11))
                        Text("\(pinlessCount) \(pinlessCount == 1 ? "place isn't" : "places aren't") on the map")
                            .font(RexFont.text(13, weight: .medium))
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(RexColor.mutedForeground)
                    .padding(.horizontal, RexSpacing.sm + 2)
                    .padding(.vertical, 10)
                    .background(RexColor.card)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(RexColor.border, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }

            // Oct 17 — after the Google incident, and admins only.
            //
            // The quota that protects the bill is invisible until it bites,
            // and when it bites it looks like the app being broken. This is
            // the gauge: what this phone has spent against its own daily
            // ceiling. It stays quiet until the day is half gone, because a
            // counter nobody needs to read is just clutter on a map.
            //
            // Per-device, so it does not show the whole account's usage —
            // that lives in the Google console. What it does tell you is
            // whether the device in your hand is the one doing the spending,
            // which is the question worth asking first.
            if isAdmin {
                let places = GoogleBudget.used(.places)
                let geo = GoogleBudget.used(.geocoding)
                if places >= 125 || geo >= 125 {
                    HStack(spacing: RexSpacing.sm) {
                        Image(systemName: geo >= 250 || places >= 250 ? "exclamationmark.triangle.fill" : "gauge.medium")
                            .font(.system(size: 11))
                        Text("Google today: \(places) places, \(geo) geocoding")
                            .font(RexFont.text(13, weight: .medium))
                        Spacer()
                    }
                    .foregroundStyle(geo >= 250 || places >= 250 ? RexColor.primary : RexColor.mutedForeground)
                    .padding(.horizontal, RexSpacing.sm + 2)
                    .padding(.vertical, 7)
                    .background(RexColor.card)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(RexColor.border, lineWidth: 1))
                }
            }

            // Sept 5 — sub-category chips replace Places/Events. They filter,
            // and because each carries its pin's colour they double as the
            // key for the colour-coding — a coloured map with no legend is
            // a guessing game.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: RexSpacing.sm) {
                    chip("All", active: subFilter == nil && filter == nil && !wantsOnly) {
                        subFilter = nil
                        filter = nil
                        wantsOnly = false
                    }
                    // Oct 3 — "a want-to-try filter on the map". Wants have
                    // been drawn on the map since #153 but never separable
                    // from places people have actually been, which is the
                    // distinction you want when you're standing somewhere
                    // deciding what to do: not "where is good" but "what was
                    // I meaning to try".
                    chip("Want to try", active: wantsOnly) { wantsOnly.toggle() }
                    ForEach(rexMapSubcategories, id: \.self) { name in
                        subcategoryChip(name)
                    }
                    // Oct 7 — "need to be able to filter by sub-sub-category
                    // on both the map and the feed." The matching above
                    // already compares against every value in the genre
                    // string, which is where a cuisine lives, so these only
                }
            }

            // Oct 8 — "these filters should appear below restaurants, in the
            // same level."
            //
            // They were in the same row as Restaurant, Pub and Bar, which made
            // thirteen cuisines read as thirteen more kinds of place rather
            // than a division of one of them. A cuisine is a level below a
            // shape, so it sits on a row below and only once you have asked
            // for somewhere that serves food — pick Restaurant and the food
            // appears; pick Museum and it doesn't, because there is nothing
            // there to divide.
            if !cuisinesBelow.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: RexSpacing.sm) {
                        ForEach(cuisinesBelow, id: \.self) { name in
                            subcategoryChip(name)
                        }
                    }
                    .padding(.horizontal, RexSpacing.page)
                }
            }

            // Nov 23 — "remove this layer of pills."
            //
            // The people row, added 5 September for "should be able to filter
            // map by people". It was a row of names that grew with the
            // friend list, stacked under two other rows of pills, and
            // together the three were eating the top of the map — which is
            // the thing the screen is for.
            //
            // personFilter itself stays and is still honoured everywhere it
            // is read; nothing on the map changes for anyone who has not set
            // one. If filtering by person is wanted back, it belongs behind
            // the list button rather than in a permanent third row.

            if showingList {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: RexSpacing.sm) {
                        ForEach(MapSortMode.allCases, id: \.self) { mode in
                            chip(mode.rawValue, active: sortMode == mode) { sortMode = mode }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, RexSpacing.lg)
        .padding(.vertical, RexSpacing.md)
        .background(
            GeometryReader { proxy in
                RexColor.card.opacity(0.96)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(RexColor.border).frame(height: 1)
                    }
                    .ignoresSafeArea(edges: .top)
                    .onAppear { topBarHeight = proxy.size.height }
                    .onChange(of: proxy.size.height) { _, h in topBarHeight = h }
            }
        )
    }

    private var placesList: some View {
        ScrollView {
            VStack(spacing: RexSpacing.md) {
                if sortedVisiblePlaces.isEmpty {
                    Text("Nothing here yet")
                        .font(RexFont.text(14))
                        .foregroundStyle(RexColor.mutedForeground)
                        .padding(.top, RexSpacing.xxl)
                } else {
                    ForEach(sortedVisiblePlaces) { place in
                        Button { selectedPlace = place } label: {
                            listRow(place)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, RexSpacing.page)
            .padding(.top, topBarHeight + RexSpacing.md)
            .padding(.bottom, RexSpacing.xxxl)
        }
    }

    private func listRow(_ place: MapPlace) -> some View {
        HStack(spacing: RexSpacing.md) {
            Group {
                if let urlString = place.image_url, let url = URL(string: urlString) {
                    AsyncImage(url: url) { phase in
                        if let image = phase.image {
                            image.resizable().aspectRatio(contentMode: .fill)
                        } else {
                            RexColor.muted
                        }
                    }
                } else {
                    RexColor.muted.overlay(
                        Image(systemName: RexCategory(rawType: place.type).symbol)
                            .foregroundStyle(RexColor.mutedForeground)
                    )
                }
            }
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: RexRadius.input, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(place.title)
                    .font(RexFont.text(15, weight: .semibold))
                    .foregroundStyle(RexColor.foreground)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if place.recommendations.count == 1 {
                        RexRatingBadge(raw: place.recommendations[0].rating, compact: true)
                    } else {
                        RexRatingAverageBadge(ratings: place.recommendations.map { $0.rating })
                    }
                    Text("\u{00B7} \(place.recommenderSummary)")
                        .font(RexFont.text(12))
                        .foregroundStyle(RexColor.mutedForeground)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: RexSpacing.sm)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(RexColor.mutedForeground)
        }
        .padding(RexSpacing.cardPadding)
        .rexCard()
    }

    private func chip(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(RexFont.text(13, weight: active ? .semibold : .regular))
                .foregroundStyle(active ? RexColor.primaryForeground : RexColor.mutedForeground)
                .padding(.horizontal, RexSpacing.md)
                .padding(.vertical, 6)
                .background(active ? RexColor.primary : RexColor.card)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(active ? RexColor.primary : RexColor.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func load() async {
        // Only the very first load shows the spinner-instead-of-map state —
        // a tab-return refresh (see refreshSignal) should swap places in
        // quietly, not blank the map you're already looking at.
        isLoading = places.isEmpty
        errorMessage = nil
        do {
            let recPlaces = try await RexAPI.shared.fetchMapPlaces()
            // #153 — wants live in a separate table with no recommendations
            // row at all, so they need their own fetch; merged here rather
            // than fought into fetchMapPlaces' own query (same reasoning as
            // fetchFeed's wants/blasts merge). Best-effort: a failure here
            // shouldn't blank the map that already loaded fine.
            let wantPlaces = (try? await RexAPI.shared.fetchMapWants()) ?? []
            // try? deliberately: until migration 20261227150000 is run the
            // RPC does not exist, and the map should lose the anonymous
            // pins rather than fail to draw at all.
            friendOfFriendPlaces = (try? await RexAPI.shared.fetchFriendOfFriendMapPlaces()) ?? []
            var merged: [String: MapPlace] = [:]
            for place in recPlaces { merged[place.id] = place }
            for want in wantPlaces {
                if let existing = merged[want.id] {
                    // Already a real pin (someone's rated it) — fold the
                    // want in as another "recommendation" on it instead of a
                    // second pin, so the count/summary reflects both.
                    merged[want.id] = MapPlace(
                        id: existing.id, title: existing.title, subtitle: existing.subtitle, type: existing.type,
                        genre: existing.genre, address: existing.address, lat: existing.lat, lng: existing.lng,
                        image_url: existing.image_url, recommendations: existing.recommendations + want.recommendations
                    )
                } else {
                    merged[want.id] = want
                }
            }
            let allMerged = Array(merged.values)

            // Oct 5 — the branches of these chains that nobody has been to.
            // After the pins, deliberately: this is context, and the map
            // should be usable before it arrives.
            Task {
                let keys = allMerged.compactMap(\.chain_key)
                guard !keys.isEmpty else { return }
                unvisitedBranches = await RexAPI.shared.unvisitedChainBranches(
                    chainKeys: keys,
                    excludingItemIds: Set(allMerged.map(\.id))
                )
            }
            // Show what's already geocoded immediately; anything still
            // missing lat/lng gets repaired in the background and folded in
            // as it resolves, rather than the map's first load waiting on
            // the whole legacy backlog (see fetchMapPlaces' doc comment —
            // this is the fix for "map takes ages to load").
            places = allMerged.filter { $0.lat != nil && $0.lng != nil }
            RexAPI.shared.repairMissingMapCoords(allMerged) { repaired in
                if let idx = places.firstIndex(where: { $0.id == repaired.id }) {
                    places[idx] = repaired
                } else {
                    places.append(repaired)
                }
            }
            let tripIds = Array(Set(places.flatMap { $0.tripIds }))
            tripTitles = (try? await RexAPI.shared.fetchTripTitles(recommendationIds: tripIds)) ?? [:]
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    /// Gets a location fix (races an 8s timeout so the map never hangs) and
    /// reverse-geocodes it into a place name for the header.
    private func resolveLocation() async {
        let manager = CLLocationManager()
        manager.requestWhenInUseAuthorization()

        let location: CLLocation? = await withTaskGroup(of: CLLocation?.self) { group in
            group.addTask {
                do {
                    for try await update in CLLocationUpdate.liveUpdates() {
                        if let loc = update.location { return loc }
                        if update.authorizationDenied || update.authorizationRestricted {
                            await MainActor.run { locationDenied = true }
                            return nil
                        }
                    }
                } catch {}
                return nil
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }

        guard let location else { return }
        userCoordinate = location.coordinate
        if let placemark = try? await CLGeocoder().reverseGeocodeLocation(location).first {
            areaName = placemark.locality ?? placemark.subAdministrativeArea ?? placemark.administrativeArea
        }
    }

    /// #167, then "tap to Rex... only doesn't let you click on venues
    /// (restaurants/cafes etc) only addresses" — CLGeocoder's reverse
    /// geocode only ever resolves to a street address, never the business
    /// at it, so long-pressing directly on a restaurant's icon added its
    /// street address as the title instead of the restaurant's name. Now
    /// tries RexSearch.nearby() first — the same Google Places catalogue
    /// search() uses, ranked by distance with a tight radius — which finds
    /// the actual venue under the pin; a real Places match, so it's tagged
    /// "google_places" like any other search pick (same createItem dedup
    /// path, same photo/rating/genre). Only falls back to the old
    /// address-only CLGeocoder path (tagged "map_long_press", its own
    /// external source so the dedup lookup doesn't conflate the two) when
    /// nothing's within that radius — a genuinely venue-less spot, the
    /// middle of a park or a random field.
    private func resolveLongPress(_ coordinate: CLLocationCoordinate2D) async {
        isResolvingLongPress = true
        longPressError = nil
        if let hit = await RexSearch.nearby(lat: coordinate.latitude, lng: coordinate.longitude) {
            isResolvingLongPress = false
            pendingPlaceHit = hit
            return
        }
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        let placemark = try? await CLGeocoder().reverseGeocodeLocation(location).first
        isResolvingLongPress = false
        guard let placemark else {
            longPressError = "Couldn't identify a place at that spot — try a different point, or add it manually instead."
            return
        }
        let name = placemark.name ?? placemark.thoroughfare ?? "Dropped pin"
        let address = [placemark.name, placemark.thoroughfare, placemark.locality, placemark.country]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .reduce(into: [String]()) { acc, part in if acc.last != part { acc.append(part) } }
            .joined(separator: ", ")
        pendingPlaceHit = RexSearchHit(
            externalId: "\(coordinate.latitude),\(coordinate.longitude)",
            externalSource: "map_long_press",
            title: name,
            subtitle: nil,
            imageURL: nil,
            genre: nil,
            address: address.isEmpty ? name : address,
            lat: coordinate.latitude,
            lng: coordinate.longitude,
            googleRating: nil,
            googleRatingCount: nil,
            productURL: nil
        )
    }

    /// Pulls back the caller's own full recommendation for this place and
    /// opens the edit sheet on it. Silent on failure beyond clearing the
    /// spinner: the only ways this fails are a dropped connection or the Rex
    /// having just been deleted elsewhere, and neither is worth an alert over
    /// a button they can simply press again.
    /// "3 Rex · Restaurant" — who, then what. The recommender summary comes
    /// first because on this app the people are the point.
    /// Oct 4 — "on the map, if you're looking at a particular country, a bubble
    /// comes up with any trips inputted for that country?"
    ///
    /// Region rather than country: a country is a shape Rex doesn't hold, and
    /// "the trips with stops in what I'm looking at" is both easier to compute
    /// and closer to what someone means — pan to the south of France and the
    /// French trips are what you want, not everything filed under France.
    ///
    /// Only while zoomed out past a city. Closer in, the pins themselves are
    /// the answer and a bar over them is in the way.
    private var tripsInView: [(id: String, title: String, stops: Int)] {
        guard tripFilter == nil, let region = visibleRegion else { return [] }
        let span = region.span.latitudeDelta * 111_000
        guard span > 60_000, span < 4_000_000 else { return [] }

        let halfLat = region.span.latitudeDelta / 2
        let halfLng = region.span.longitudeDelta / 2
        var counts: [String: Int] = [:]
        for place in visiblePlaces {
            guard let lat = place.lat, let lng = place.lng,
                  abs(lat - region.center.latitude) <= halfLat,
                  abs(lng - region.center.longitude) <= halfLng
            else { continue }
            for tripId in place.tripIds { counts[tripId, default: 0] += 1 }
        }
        return counts.compactMap { id, stops in
            guard let title = tripTitles[id] else { return nil }
            return (id: id, title: title, stops: stops)
        }
        .sorted { $0.stops > $1.stops }
        .prefix(4)
        .map { $0 }
    }

    @ViewBuilder
    private var tripsInViewBar: some View {
        let trips = tripsInView
        if !trips.isEmpty, selectedPlace == nil, !showingList {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: RexSpacing.sm) {
                    ForEach(trips, id: \.id) { trip in
                        Button {
                            followTrip(id: trip.id, title: trip.title)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "suitcase.fill").font(.system(size: 11))
                                Text(trip.title)
                                    .font(RexFont.text(13, weight: .semibold))
                                    .lineLimit(1)
                                Text("\(trip.stops)")
                                    .font(RexFont.text(11, weight: .semibold))
                                    .foregroundStyle(RexColor.mutedForeground)
                            }
                            .foregroundStyle(RexColor.foreground)
                            .padding(.horizontal, RexSpacing.md)
                            .padding(.vertical, 9)
                            .background(RexColor.card, in: Capsule())
                            .overlay(Capsule().stroke(RexColor.border, lineWidth: 1))
                            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, RexSpacing.page)
            }
            .padding(.bottom, RexSpacing.lg)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .animation(.snappy, value: trips.map(\.id))
        }
    }

    /// Who has been, with their faces. Named rather than counted — a place
    /// three people liked is a different thing depending which three.
    @ViewBuilder
    private func rexdByRow(_ place: MapPlace) -> some View {
        let people = place.rexers.compactMap { rec -> (String, RexProfile)? in
            guard let profile = rec.profiles else { return nil }
            return (rec.user_id, profile)
        }
        if !people.isEmpty {
            HStack(spacing: RexSpacing.sm) {
                HStack(spacing: -7) {
                    ForEach(Array(people.prefix(4)), id: \.0) { _, profile in
                        UserAvatarView(
                            url: profile.avatar_url,
                            name: profile.display_name ?? profile.username,
                            size: 24
                        )
                        .overlay(Circle().stroke(RexColor.background, lineWidth: 1.5))
                    }
                }
                Text(rexdByNames(people.map { $0.1 }))
                    .font(RexFont.text(13))
                    .foregroundStyle(RexColor.foreground)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
    }

    /// "Rex'd by Phoebe", "…by Phoebe and Gemma", "…by Phoebe, Gemma and 2
    /// others". Two names is where a list stops reading as a sentence.
    private func rexdByNames(_ profiles: [RexProfile]) -> String {
        let names = profiles.map { profile -> String in
            let full = profile.display_name ?? profile.username
            return full.split(separator: " ").first.map(String.init) ?? full
        }
        switch names.count {
        case 0: return "Rex'd by a friend"
        case 1: return "Rex'd by \(names[0])"
        case 2: return "Rex'd by \(names[0]) and \(names[1])"
        default:
            let others = names.count - 2
            return "Rex'd by \(names[0]), \(names[1]) and \(others) other\(others == 1 ? "" : "s")"
        }
    }

    /// What kind of place it is. It used to lead with the recommender — a
    /// name, or "3 Rex" once there was more than one — and since 15 October
    /// the row below says who properly, with their faces. Saying it twice in
    /// two different shapes was worse than either.
    private func placeStandfirst(_ place: MapPlace) -> String {
        guard let genre = place.genre?.trimmingCharacters(in: .whitespaces), !genre.isEmpty else {
            return ""
        }
        return splitGenres(genre).first ?? genre
    }

    /// Google's photos first, then anything a friend attached — same order the
    /// item page uses, so the two screens agree about this place.
    private var sheetPhotoURLs: [String] {
        let google = sheetItem?.google_photo_urls ?? []
        let own = [sheetItem?.image_url].compactMap { $0 }
        let combined = google.isEmpty ? own : google
        return Array(combined.prefix(8))
    }

    private var sheetDetails: RexPlaceDetails? {
        guard let sheetItem else { return nil }
        let details = RexPlaceDetails(
            summary: sheetItem.summary,
            openingHours: sheetItem.opening_hours ?? [],
            photoURLs: sheetItem.google_photo_urls ?? [],
            rating: sheetItem.google_rating,
            ratingCount: sheetItem.google_rating_count,
            websiteURL: sheetItem.link_url
        )
        return details.isEmpty ? nil : details
    }

    /// The cached Google details for whichever pin is open. One fetch per pin
    /// tap, reading columns already filled in by the item page — this never
    /// calls Google itself, so opening pins costs nothing.
    private func loadSheetItem(_ place: MapPlace) async {
        sheetItem = nil
        sheetItem = try? await RexAPI.shared.fetchItem(id: place.id)
    }

    private func openEditor(for place: MapPlace) async {
        isOpeningEditor = true
        defer { isOpeningEditor = false }
        guard let recs = try? await RexAPI.shared.fetchRecommendations(forItem: place.id),
              let mine = recs.first(where: { $0.user_id == RexAPI.shared.currentUserId })
        else { return }
        editingRec = mine
    }

    @ViewBuilder
    private func placeSheet(_ place: MapPlace) -> some View {
        NavigationStack {
            // Phoebe, 16 Sept: "The alignment of the text box here is
            // offkilter. This happened after I had added a Rex from my
            // previous pin." A plain VStack is laid out at its ideal height
            // and centred in the detent, so as soon as a place gained enough
            // content to outgrow 260pt — another Rex, a trip it belongs to —
            // the top of it spilled out above the sheet and sat over the map.
            // Scrolling keeps it inside whatever detent it's in.
            ScrollView {
                VStack(alignment: .leading, spacing: RexSpacing.md) {
                    // Oct 3 — "can we have something like this so you can see a
                    // bit of the content and then it's a swipe up motion."
                    //
                    // The resting card used to open with a category chip and a
                    // title, which is a label rather than an answer, and left
                    // a panel of blank sheet under it. It now leads with the
                    // things that decide whether you go: who rated it, what it
                    // is, whether it's open, and what it looks like. The photo
                    // strip runs deliberately off the right edge and is cut by
                    // the bottom of the detent, so there is never a moment
                    // where the card looks finished.
                    Text(place.title)
                        .font(RexFont.display(24, weight: .semibold))
                        .foregroundStyle(RexColor.foreground)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: RexSpacing.sm) {
                        // Oct 5 — a hollow pin is a branch of a chain somebody
                        // rates that nobody has been to, so it has no rating
                        // and no recommender. Saying so is the point of it;
                        // an average of nothing, or "A friend", would be the
                        // map claiming something nobody said.
                        if place.rexers.isEmpty {
                            Image(systemName: "mappin.circle")
                                .font(.system(size: 14))
                                .foregroundStyle(RexColor.mutedForeground)
                            Text("Nobody's been to this one yet")
                                .font(RexFont.text(13))
                                .foregroundStyle(RexColor.mutedForeground)
                                .lineLimit(1)
                        } else {
                            // Oct 15 — ratings, not rows. A trip-stop row has
                            // a rating of zero because nobody gave it one, and
                            // averaging it in was showing a score nobody said.
                            let ratings = place.realRatings
                            if ratings.count == 1 {
                                RexRatingBadge(raw: ratings[0])
                            } else if ratings.count > 1 {
                                RexRatingAverageBadge(ratings: ratings)
                            }
                            let kind = placeStandfirst(place)
                            if !kind.isEmpty {
                                HStack(spacing: 5) {
                                    // Dec 7 — the same icon the pin and the
                                    // chips carry, so the sheet agrees with
                                    // the thing you tapped to open it.
                                    Image(systemName: rexSubcategorySymbol(
                                        genre: place.genre, type: place.type
                                    ))
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(rexSubcategoryColor(
                                        genre: place.genre, type: place.type
                                    ))
                                    Text(kind)
                                        .font(RexFont.text(13))
                                        .foregroundStyle(RexColor.mutedForeground)
                                        .lineLimit(1)
                                }
                            } else if place.recommendations.contains(
                                where: { $0.user_id == RexAPI.shared.currentUserId }
                            ) {
                                // Dec 7 — "why is this bubble empty? If there
                                // is no classification, then the app should
                                // put one in, but a user should be able to
                                // update it."
                                //
                                // The second half already worked: the editor
                                // has had sub-category chips for months. What
                                // was missing is that nothing ever said the
                                // place had no type, so there was nothing to
                                // act on — you saw a grey pin and no
                                // explanation.
                                //
                                // The app deliberately does not put one in by
                                // itself. Google gave us nothing for this
                                // place, and the rule this codebase keeps for
                                // every other catalogue is that a term which
                                // does not map is dropped rather than
                                // guessed: an unfiled place is a small loss,
                                // one filed as the wrong thing is a wrong
                                // answer that looks right, and it would be
                                // your name on it. So it asks instead.
                                Button {
                                    Task { await openEditor(for: place) }
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "tag")
                                            .font(.system(size: 11, weight: .semibold))
                                        Text("Add a type")
                                            .font(RexFont.text(13, weight: .semibold))
                                    }
                                    .foregroundStyle(RexColor.primary)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(isOpeningEditor)
                            }
                        }
                    }

                    // Oct 15 — "on the pop out for the map when you click on a
                    // pin, please can it say who Rex'd it."
                    //
                    // The line above collapsed to "3 Rex" as soon as more than
                    // one person had been, which is the count and not the
                    // answer: whether you go depends on who liked it. The
                    // faces are already on the pin's own data, so this costs
                    // nothing to fetch — it was only ever being thrown away.
                    if !place.rexers.isEmpty {
                        rexdByRow(place)
                    }

                    if let hours = sheetDetails?.todayHours {
                        HStack(spacing: 5) {
                            Image(systemName: "clock").font(.system(size: 11))
                            Text(hours)
                                .font(RexFont.text(13))
                                .lineLimit(1)
                        }
                        .foregroundStyle(RexColor.mutedForeground)
                    }

                    if !sheetPhotoURLs.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(sheetPhotoURLs, id: \.self) { urlString in
                                    GoogleSafeAsyncImage(url: URL(string: urlString)) { image in
                                        image.resizable().aspectRatio(contentMode: .fill)
                                    } placeholder: {
                                        RexColor.muted
                                    }
                                    .frame(width: 128, height: 118)
                                    .clipped()
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                            }
                        }
                        // Out to the sheet's own edges, so the strip is
                        // visibly cut off rather than politely inset.
                        .padding(.horizontal, -RexSpacing.page)
                        .padding(.horizontal, RexSpacing.page)
                    }

                    if let summary = sheetItem?.summary, !summary.isEmpty {
                        Text(summary)
                            .font(RexFont.text(13))
                            .foregroundStyle(RexColor.foreground.opacity(0.9))
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let address = place.address, !address.isEmpty {
                        Text(address)
                            .font(RexFont.text(12))
                            .foregroundStyle(RexColor.mutedForeground)
                            .lineLimit(2)
                    }

                    // Oct 2 — "build a trip from Rex is unworkable, it gives
                    // you a list of every Rex ever done. It should take you to
                    // the map and you can click on a pin you want to add."
                    //
                    // So the map is the builder. Tap a pin, add it to a trip,
                    // carry on — rather than scrolling a list of everything
                    // you have ever recommended, out of any geographic order.
                    //
                    // A button rather than a long-press on the pin: holding
                    // the map already means "drop a new place here" (#167),
                    // and two long-presses a few pixels apart meaning
                    // different things is a trap.
                    HStack(spacing: RexSpacing.sm) {
                        if RexCategory(rawType: place.type) == .place
                            || RexCategory(rawType: place.type) == .event {
                            Button {
                                addingToTrip = place
                            } label: {
                                HStack(spacing: RexSpacing.sm) {
                                    Image(systemName: "suitcase.fill").font(.system(size: 13))
                                    Text("Add to a trip").font(RexFont.text(14, weight: .semibold))
                                }
                                .foregroundStyle(RexColor.primary)
                                .padding(.horizontal, RexSpacing.md)
                                .padding(.vertical, 9)
                                .overlay(Capsule().stroke(RexColor.primary.opacity(0.45), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }

                        // Oct 3 — "Can't edit from the map's place card." The
                        // full edit sheet did exist on the item page, but only
                        // under "Your take", which from here means swiping the
                        // sheet to full height and then scrolling past
                        // everything else to reach it. If it's your own Rex,
                        // the edit belongs on the card you're already looking
                        // at.
                        if place.recommendations.contains(where: { $0.user_id == RexAPI.shared.currentUserId }) {
                            Button {
                                Task { await openEditor(for: place) }
                            } label: {
                                HStack(spacing: RexSpacing.sm) {
                                    if isOpeningEditor {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Image(systemName: "pencil").font(.system(size: 13))
                                    }
                                    Text("Edit").font(RexFont.text(14, weight: .semibold))
                                }
                                .foregroundStyle(RexColor.primary)
                                .padding(.horizontal, RexSpacing.md)
                                .padding(.vertical, 9)
                                .overlay(Capsule().stroke(RexColor.primary.opacity(0.45), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .disabled(isOpeningEditor)
                        }
                    }
                    .padding(.top, RexSpacing.xs)

                    // A stop usually belongs to a trip — let people jump to the
                    // whole itinerary, or follow it on the map.
                    let trips = place.tripIds.compactMap { id in
                        tripTitles[id].map { (id: id, title: $0) }
                    }
                    if !trips.isEmpty {
                        VStack(alignment: .leading, spacing: RexSpacing.sm) {
                            Text("Part of")
                                .font(RexFont.text(12, weight: .semibold))
                                .foregroundStyle(RexColor.mutedForeground)
                            ForEach(trips, id: \.id) { trip in
                                HStack(spacing: RexSpacing.sm) {
                                    Button {
                                        selectedPlace = nil
                                        openTrip = TripRoute(recommendationId: trip.id, title: trip.title)
                                    } label: {
                                        HStack(spacing: RexSpacing.sm) {
                                            Image(systemName: "suitcase")
                                                .font(.system(size: 13))
                                                .frame(minHeight: 44)
                                                .contentShape(Rectangle())
                                            Text(trip.title)
                                                .font(RexFont.text(14, weight: .medium))
                                                .lineLimit(1)
                                            Spacer()
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 11, weight: .semibold))
                                        }
                                        .foregroundStyle(RexColor.foreground)
                                        .padding(RexSpacing.md)
                                        .contentShape(Rectangle())
                                        .rexCard()
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        followTrip(id: trip.id, title: trip.title)
                                        selectedPlace = nil
                                    } label: {
                                        Text("Map it")
                                            .font(RexFont.text(12, weight: .semibold))
                                            .foregroundStyle(RexColor.primary)
                                            .padding(.horizontal, RexSpacing.sm + 2)
                                            .padding(.vertical, 8)
                                            .overlay(Capsule().stroke(RexColor.primary.opacity(0.4), lineWidth: 1))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(.top, RexSpacing.sm)
                    }

                }
                .padding(RexSpacing.page)
                // Nov 29 — "tiny overlap on screen for map view when you
                // click on a pin before expanding it" (Gemma, on a 14).
                //
                // moreBelowBar paints a 14-point fade ABOVE itself, offset
                // outside its own bounds, so the content above appears to
                // continue under it. safeAreaInset reserves the bar's height
                // but knows nothing about that overhang, so the last thing in
                // the sheet sat in the faded strip and its bottom edge was
                // half-washed out — which on a shorter phone, where the
                // resting detent leaves less room, is where the content tends
                // to land. This is that overhang, given back.
                .padding(.bottom, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .task(id: place.id) { await loadSheetItem(place) }
            .safeAreaInset(edge: .bottom, spacing: 0) { moreBelowBar(place) }
            .background(RexColor.background.ignoresSafeArea())
            .navigationDestination(for: String.self) { ItemDetailView(itemId: $0) }
        }
    }

    /// Oct 3 — "Can we make it clear that more content sits below - maybe even
    /// show a teaser or add a swipe up icon?"
    ///
    /// Dragging the sheet open turns it into the place's own page, which is
    /// the whole reason the "View details" button could go. But at the resting
    /// height there was nothing to say so: a short place left a panel of empty
    /// space under the buttons, which reads as the end of the content rather
    /// than the start of it.
    ///
    /// So a bar sits on the bottom edge, where the content appears to run out.
    /// It's a button as well as a hint, because someone who has understood the
    /// affordance shouldn't then have to perform the gesture — and the
    /// thumbnail, when the place has one, is the teaser: a real piece of the
    /// page above the fold.
    @ViewBuilder
    private func moreBelowBar(_ place: MapPlace) -> some View {
        Button {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) {
                placeSheetDetent = .large
            }
        } label: {
            HStack(spacing: RexSpacing.sm) {
                if let image = place.image_url, let url = URL(string: image) {
                    AsyncImage(url: url) { phase in
                        if case .success(let loaded) = phase {
                            loaded.resizable().scaledToFill()
                        } else {
                            RexColor.badgeBackground
                        }
                    }
                    .frame(width: 38, height: 38)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text("The full page")
                        .font(RexFont.text(13.5, weight: .semibold))
                        .foregroundStyle(RexColor.foreground)
                    // Deliberately describes the gesture rather than listing
                    // what's up there: a place with no note and no photos
                    // would make any promise of "notes and photos" a lie.
                    Text("Swipe up, or tap, to open it")
                        .font(RexFont.text(11.5))
                        .foregroundStyle(RexColor.mutedForeground)
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.up")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(RexColor.primary)
                    .offset(y: nudge)
            }
            .padding(.horizontal, RexSpacing.page)
            .padding(.vertical, RexSpacing.sm + 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(alignment: .top) {
            // A hairline plus a fade, so the content above looks like it
            // continues under the bar rather than stopping at it.
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [RexColor.background.opacity(0), RexColor.background],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 14)
                .offset(y: -14)
                Rectangle().fill(RexColor.border).frame(height: 0.5)
            }
        }
        .background(RexColor.background)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                nudge = 3
            }
        }
        .accessibilityLabel("Open the full page for \(place.title)")
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: RexSpacing.sm) {
            // Kathryn's dejected-Rex illustration, standard for any error
            // state across the app, rather than a plain SF Symbol triangle.
            Image("RexErrorState").resizable().scaledToFit().frame(width: 96, height: 96)
            Text(message).font(RexFont.text(13)).foregroundStyle(RexColor.mutedForeground).multilineTextAlignment(.center)
            Button("Retry") { Task { await load() } }
                .font(RexFont.text(13, weight: .semibold))
                .foregroundStyle(RexColor.primary)
        }
        .padding(RexSpacing.xxl)
        .frame(maxWidth: .infinity)
    }
}

extension MapPlace: Equatable {
    static func == (lhs: MapPlace, rhs: MapPlace) -> Bool { lhs.id == rhs.id }
}
