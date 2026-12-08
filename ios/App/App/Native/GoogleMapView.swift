import SwiftUI
import GoogleMaps
import CoreLocation
import MapKit

/// Dec 6 — the map is Google's again.
///
/// It was Google until 29 September, when a cost review moved it to MapKit.
/// Two things that review got right still hold: Static Maps cost real money
/// (one billed request per card per scroll) and those tiles stay on the
/// device, drawn by RexMapSnapshot. What it got wrong is in AppDelegate: it
/// believed keying the SDK started a Dynamic Maps billing relationship. A map
/// load bills only when it carries a MAP ID, and this view holds none — it
/// styles itself with GMSMapStyle from a JSON string, locally. Loads without a
/// map ID fall under the Maps SDK SKU, whose free usage cap is "Unlimited".
///
/// So this is a port, not a revert. The GoogleMapView deleted in September was
/// 175 lines and did almost none of what the map does now: clustering, the
/// list that opens when pins share an address, hollow branches, glyphs that
/// arrive with the zoom, names that arrive later still, the ring on a pin you
/// asked to be shown, region reporting, and three different ways the camera
/// gets told where to go. All of that is here.
///
/// The public surface is deliberately identical to AppleMapView's, so the
/// screens that draw a map needed one word changed.
struct GoogleMapView: UIViewRepresentable {
    let places: [MapPlace]
    /// Centre point and radius (metres) to show on first load.
    var center: CLLocationCoordinate2D?
    var radiusMeters: Double
    /// Jump straight to one place, overriding wherever the map currently sits.
    var focusRequest: MapFocusRequest?
    var onSelect: (MapPlace) -> Void
    /// Oct 14 — "these pins are not separating", "still have to zoom in way
    /// too much." Called instead of zooming when a group's members sit on top
    /// of each other, where zooming can never help.
    var onSelectMany: ([MapPlace]) -> Void = { _ in }
    /// #167 — "add a Rex by finding a place on the map first".
    var onLongPress: ((CLLocationCoordinate2D) -> Void)? = nil
    /// Phoebe, 16 Sept: "I have filtered by restaurant, but still other types
    /// of pins are coming up". While a filter is on, every pin is drawn in
    /// that filter's colour: they all match it, and the colour then says why
    /// the pin is there.
    var highlightGenre: String? = nil
    /// Oct 4 — "on the map, if you're looking at a particular country, a
    /// bubble comes up with any trips inputted for that country."
    ///
    /// Still an MKCoordinateRegion, though nothing MapKit draws this map any
    /// more: it is the shape every caller already speaks, and converting here
    /// costs four lines against changing five screens.
    var onRegionChange: ((MKCoordinateRegion) -> Void)? = nil
    /// Oct 5 — branches of a chain somebody rates that nobody has been to.
    var unvisitedBranches: [MapPlace] = []
    /// Bumped whenever the camera should frame every pin currently shown.
    var fitToPlacesNonce: Int = 0
    /// Oct 16 — "I want to be able to press the location in the top left and
    /// select a place to find Rex."
    var recentreOn: MapRecentre? = nil

    /// Oct 2 — "the new map seems to have deleted lots of stuff, missing many
    /// pins". Seven kilometres is the honest middle: your own area, a
    /// borough's worth of pins in frame, nothing hidden behind the edge.
    static let openingSpanMeters: CLLocationDistance = 7_000
    /// Dec 7 — "why is this bubble empty?" (Katy) and "blank pins feel odd"
    /// (Gemma), both of a pin with a coloured ring and nothing inside it.
    ///
    /// There used to be a glyphSpanMeters of 5km, above which pins dropped
    /// their icon and were left to colour alone. That was a fair trade when
    /// MapKit drew a solid coloured balloon: no glyph still left a confident
    /// mark. The Light style inverts it — a white disc with a coloured ring —
    /// and an empty one of those does not read as "zoomed out", it reads as
    /// broken, which is exactly how two people described it.
    ///
    /// So the glyph is always drawn. It is also the only thing on the pin
    /// that says what the place IS, and wanting to know that does not begin
    /// at five kilometres.
    /// And closer still, names beside them.
    static let nameSpanMeters: CLLocationDistance = 1_200

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> GMSMapView {
        let options = GMSMapViewOptions()
        // No mapID, deliberately and permanently. See the note at the top:
        // the map ID is the thing that bills.
        options.camera = GMSCameraPosition(
            latitude: center?.latitude ?? 51.5074,
            longitude: center?.longitude ?? -0.1278,
            zoom: Self.zoom(
                forSpan: Self.openingSpanMeters,
                at: center?.latitude ?? 51.5074
            )
        )
        let mapView = GMSMapView(options: options)
        mapView.delegate = context.coordinator
        mapView.isMyLocationEnabled = true
        mapView.settings.myLocationButton = true
        mapView.settings.compassButton = true
        mapView.settings.rotateGestures = false
        mapView.settings.tiltGestures = false
        // The map's header (area name, the "Following" bar and two rows of
        // filter chips) floats over the top ~244pt; padding keeps Google's own
        // controls, and the camera's idea of centre, clear of it.
        mapView.padding = UIEdgeInsets(top: 244, left: 0, bottom: 90, right: 0)
        Self.applyStyle(to: mapView)

        let longPress = UILongPressGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleLongPress(_:))
        )
        longPress.minimumPressDuration = 0.45
        // Google has its own long-press delegate, but it competes with the
        // map's own gestures and fires inconsistently under a scroll view.
        // The recogniser is what AppleMapView used and it behaves.
        mapView.addGestureRecognizer(longPress)

        return mapView
    }

    func updateUIView(_ mapView: GMSMapView, context: Context) {
        context.coordinator.parent = self

        let ids = places.map(\.id).joined(separator: ",") + "|"
            + unvisitedBranches.map(\.id).joined(separator: ",") + "|" + (highlightGenre ?? "")
        if context.coordinator.renderedIds != ids {
            context.coordinator.markersById.removeAll()
            // Dec 7 — "this says the number two, but when I scroll in,
            // there's only 1 restaurant there" (Katy), and "this says 2 pins
            // but when zoom in it's empty" (Phoebe).
            //
            // The same place arriving twice. A bubble counts annotations, so
            // two rows for one restaurant is a "2"; both annotations then sit
            // on the identical coordinate, draw on top of each other, and no
            // amount of zooming ever makes them two things, because they are
            // not two things. ("Why are these posts not merged?", the same
            // day, is the other face of this — duplicate rows have been
            // reported since 22 November and belong upstream of here.)
            //
            // Whatever is making them, the map should not count a place
            // twice. First one wins: they are the same row.
            var seen = Set<String>()
            var clusterable: [RexPlaceAnnotation] = []
            for place in places {
                guard let lat = place.lat, let lng = place.lng,
                      seen.insert(place.id).inserted else { continue }
                clusterable.append(RexPlaceAnnotation(
                    id: place.id,
                    title: place.title,
                    subtitle: place.recommenderSummary,
                    coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lng),
                    tint: markerColor(for: place),
                    symbol: rexSubcategorySymbol(genre: place.genre, type: place.type)
                ))
                context.coordinator.markersById[place.id] = place
            }

            // Branches nobody has been to never group: they are a note on the
            // map rather than a recommendation, and three of them should not
            // add up to a bubble saying "3" as though somebody had been.
            var ghosts: [RexPlaceAnnotation] = []
            for branch in unvisitedBranches {
                guard let lat = branch.lat, let lng = branch.lng,
                      seen.insert(branch.id).inserted else { continue }
                ghosts.append(RexPlaceAnnotation(
                    id: branch.id,
                    title: branch.title,
                    subtitle: "Nobody's been to this one",
                    coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lng),
                    tint: markerColor(for: branch),
                    symbol: rexSubcategorySymbol(genre: branch.genre, type: branch.type),
                    isUnvisitedBranch: true
                ))
                context.coordinator.markersById[branch.id] = branch
            }

            context.coordinator.setSource(
                clusterable: clusterable, ghosts: ghosts, on: mapView
            )
            context.coordinator.renderedIds = ids
        }

        if let center, !context.coordinator.didCenter {
            mapView.animate(to: GMSCameraPosition(
                target: center,
                zoom: Self.zoom(forSpan: Self.openingSpanMeters, at: center.latitude)
            ))
            context.coordinator.didCenter = true
        }

        // Only once the pins are there to frame — a nonce that arrives before
        // its places would otherwise be spent on an empty map.
        if fitToPlacesNonce != context.coordinator.lastFitNonce {
            let coords = places.compactMap { p -> CLLocationCoordinate2D? in
                guard let lat = p.lat, let lng = p.lng else { return nil }
                return CLLocationCoordinate2D(latitude: lat, longitude: lng)
            }
            if coords.count == 1 {
                // Fitting one point zooms to street level; a single stop reads
                // better with some neighbourhood around it.
                mapView.animate(to: GMSCameraPosition(
                    target: coords[0],
                    zoom: Self.zoom(forSpan: 3_000, at: coords[0].latitude)
                ))
                context.coordinator.lastFitNonce = fitToPlacesNonce
            } else if coords.count > 1 {
                var bounds = GMSCoordinateBounds()
                for coord in coords { bounds = bounds.includingCoordinate(coord) }
                // Generous at the top, where the floating header is; the
                // bottom clears the tab bar and the + button.
                mapView.animate(with: GMSCameraUpdate.fit(
                    bounds,
                    with: UIEdgeInsets(top: 250, left: 50, bottom: 130, right: 50)
                ))
                context.coordinator.lastFitNonce = fitToPlacesNonce
            }
        }

        if let focusRequest, focusRequest != context.coordinator.lastFocusRequest,
           let place = places.first(where: { $0.id == focusRequest.itemId }),
           let lat = place.lat, let lng = place.lng {
            // "Show me this one place", not "show me the neighbourhood".
            mapView.animate(to: GMSCameraPosition(
                target: CLLocationCoordinate2D(latitude: lat, longitude: lng),
                zoom: Self.zoom(forSpan: 1_600, at: lat)
            ))
            context.coordinator.lastFocusRequest = focusRequest
            // Nov 29 — "the pin is not highlighted, so it is not obvious which
            // pin it is." Set before the recluster below, so the pin is pulled
            // out of whatever bubble it was in and drawn with its ring in the
            // same frame the camera arrives.
            context.coordinator.focusedItemId = focusRequest.itemId
            context.coordinator.recluster(mapView, force: true)
        }

        // Last, so choosing somewhere wins over the opening centre and over a
        // trip fit that may have landed in the same pass.
        if let recentreOn, recentreOn != context.coordinator.lastRecentre {
            mapView.animate(to: GMSCameraPosition(
                target: CLLocationCoordinate2D(
                    latitude: recentreOn.latitude, longitude: recentreOn.longitude
                ),
                zoom: Self.zoom(forSpan: Self.openingSpanMeters, at: recentreOn.latitude)
            ))
            context.coordinator.lastRecentre = recentreOn
            // Otherwise the opening centre, which may not have arrived yet
            // when somebody picks a place fast, would snap them back.
            context.coordinator.didCenter = true
        }

        context.coordinator.recluster(mapView)
    }

    /// Sept 5 — keyed to the place's own sub-category, so dinner, drinks and
    /// somewhere to stay read apart at a glance.
    private func markerColor(for place: MapPlace) -> UIColor {
        if let highlightGenre {
            return UIColor(rexSubcategoryColor(
                genre: highlightGenre == "Event" ? nil : highlightGenre,
                type: highlightGenre == "Event" ? "event" : "place"
            ))
        }
        return UIColor(rexSubcategoryColor(genre: place.genre, type: place.type))
    }

    // MARK: - Camera maths

    /// A Google zoom level that puts `span` metres across the screen.
    ///
    /// Google states zoom against 256-point tiles, where one point is worth
    /// `156543.03392 · cos(latitude) / 2^zoom` metres. Turning that around for
    /// zoom is the whole of this. The latitude term matters: 7km across the
    /// screen is a different zoom in London than on the equator, and the
    /// version of this that shipped in September left it out.
    static func zoom(forSpan span: CLLocationDistance, at latitude: CLLocationDegrees) -> Float {
        let width = Double(max(UIScreen.main.bounds.width, 1))
        let metresPerPoint = max(span, 1) / width
        let z = log2(156_543.03392 * cos(latitude * .pi / 180) / metresPerPoint)
        return Float(min(max(z, 2), 20))
    }

    // MARK: - Style

    /// Dec 6 — styled from JSON, on the device, with no map ID.
    ///
    /// This is the line that keeps the map free: cloud-based styling needs a
    /// map ID, and Google bills a map ID's loads against Dynamic Maps at $7
    /// per thousand after the first ten thousand. `GMSMapStyle` is the older
    /// way and still documented, and it does everything Rex needs.
    ///
    /// What it does here is take Google's own points of interest off the map.
    /// Phoebe, 3 December: "the rexes on the map you can't differentiate them
    /// from the places on the map that haven't been rex'd." Google draws an
    /// orange circle with a fork and knife for every restaurant it knows
    /// about; Rex draws a coloured pin with a fork and knife for the ones your
    /// friends have been to. Side by side on Lisle Street those are the same
    /// picture with two meanings. The basemap gives up its restaurants so the
    /// pins on it mean something.
    private static func applyStyle(to mapView: GMSMapView) {
        let json = """
        [
          {"featureType":"poi.business","stylers":[{"visibility":"off"}]},
          {"featureType":"poi","elementType":"labels.icon","stylers":[{"visibility":"off"}]},
          {"featureType":"transit","elementType":"labels.icon","stylers":[{"visibility":"off"}]}
        ]
        """
        mapView.mapStyle = try? GMSMapStyle(jsonString: json)
    }

    // MARK: - Coordinator

    final class Coordinator: NSObject, GMSMapViewDelegate {
        var parent: GoogleMapView
        var markersById: [String: MapPlace] = [:]
        var renderedIds = ""
        var didCenter = false
        var lastFocusRequest: MapFocusRequest?
        var lastFitNonce = 0
        var lastRecentre: MapRecentre?
        /// Whether the map is close enough in to draw names beside the pins.
        /// The icons are always drawn — see the note on nameSpanMeters.
        var showNames = false
        /// The pin "view on map" asked for. Drawn with a ring, and kept out of
        /// clustering entirely — the one pin somebody explicitly asked to be
        /// shown is the one pin that must never be inside a bubble.
        var focusedItemId: String?

        /// Below this, two pins are the same pin for any practical purpose.
        static let inseparableMetres: CLLocationDistance = 25

        private var clusterableSource: [RexPlaceAnnotation] = []
        private var ghostSource: [RexPlaceAnnotation] = []
        /// The radius the current grouping was computed at, so a pan — which
        /// does not change it — costs nothing.
        private var lastRadius: Double = 0
        /// What is on the map now, by Group.key, so each pass leaves untouched
        /// markers alone instead of removing and re-adding them.
        private var drawn: [String: GMSMarker] = [:]
        private var ghostMarkers: [GMSMarker] = []
        /// The grouping behind each drawn marker, for the tap handler.
        private var groups: [ObjectIdentifier: RexMapClustering.Group] = [:]

        init(_ parent: GoogleMapView) { self.parent = parent }

        func setSource(
            clusterable: [RexPlaceAnnotation],
            ghosts: [RexPlaceAnnotation],
            on mapView: GMSMapView
        ) {
            for marker in drawn.values { marker.map = nil }
            for marker in ghostMarkers { marker.map = nil }
            drawn.removeAll()
            groups.removeAll()
            ghostMarkers.removeAll()
            lastRadius = 0
            clusterableSource = clusterable
            ghostSource = ghosts

            for ghost in ghosts {
                let art = RexMapMarkerArt.ghost(tint: ghost.tint)
                let marker = GMSMarker(position: ghost.coordinate)
                marker.icon = art.image
                marker.groundAnchor = art.anchor
                marker.userData = ghost.id
                // Always loses to a real recommendation.
                marker.zIndex = -1
                marker.map = mapView
                ghostMarkers.append(marker)
            }

            recluster(mapView, force: true)
        }

        /// Regroup if the zoom has moved enough to change the answer.
        ///
        /// The threshold is proportional rather than absolute: 3% of the
        /// current radius, so this fires a steady handful of times through a
        /// pinch at any scale and never at all while panning.
        func recluster(_ mapView: GMSMapView, force: Bool = false) {
            let radius = RexMapClustering.radiusInMapPoints(
                mapPointsPerScreenPoint: RexMapClustering.mapPointsPerScreenPoint(
                    googleZoom: mapView.camera.zoom
                )
            )
            guard radius > 0 else { return }
            if !force, lastRadius > 0, abs(radius - lastRadius) / lastRadius < 0.03 { return }
            lastRadius = radius

            // The focused pin is grouped with nothing. "View on map" promises
            // to show you one particular place, and a bubble saying "4" does
            // not keep that promise however correct the arithmetic behind it.
            var grouped = RexMapClustering.groups(
                for: clusterableSource.filter { $0.id != focusedItemId },
                radiusMapPoints: radius
            )
            if let focusedItemId,
               let pin = clusterableSource.first(where: { $0.id == focusedItemId }) {
                grouped.append(RexMapClustering.Group(
                    members: [pin], coordinate: pin.coordinate, spreadMetres: 0
                ))
            }

            var next: [String: GMSMarker] = [:]
            next.reserveCapacity(grouped.count)
            var nextGroups: [ObjectIdentifier: RexMapClustering.Group] = [:]

            for group in grouped {
                let key = group.key
                if let existing = drawn[key] {
                    // Same pins, same grouping. The art can still change —
                    // glyphs and names come and go with the zoom — so it is
                    // reapplied, but the marker itself stays put rather than
                    // being removed and re-added, which flickers.
                    apply(group, to: existing)
                    next[key] = existing
                    nextGroups[ObjectIdentifier(existing)] = group
                    continue
                }
                let marker = GMSMarker(position: group.coordinate)
                apply(group, to: marker)
                marker.map = mapView
                next[key] = marker
                nextGroups[ObjectIdentifier(marker)] = group
            }

            for (key, marker) in drawn where next[key] == nil { marker.map = nil }
            drawn = next
            groups = nextGroups
        }

        /// Give a marker the art its group currently deserves.
        private func apply(_ group: RexMapClustering.Group, to marker: GMSMarker) {
            if group.members.count > 1 {
                let art = RexMapMarkerArt.cluster(count: group.members.count)
                marker.icon = art.image
                marker.groundAnchor = art.anchor
                marker.zIndex = 1
            } else {
                let pin = group.members[0]
                let focused = pin.id == focusedItemId
                let art = RexMapMarkerArt.pin(
                    tint: pin.tint,
                    symbol: pin.symbol,
                    focused: focused,
                    name: showNames ? pin.title : nil
                )
                marker.icon = art.image
                marker.groundAnchor = art.anchor
                // Above its neighbours, so the ring is never half-covered by
                // the pin standing next to the one you asked for.
                marker.zIndex = focused ? 100 : 0
            }
            marker.title = group.members.count == 1 ? group.members[0].title : nil
        }

        // MARK: Delegate

        func mapView(_ mapView: GMSMapView, didTap marker: GMSMarker) -> Bool {
            guard let group = groups[ObjectIdentifier(marker)] else {
                // A ghost: a branch nobody has been to, which still opens.
                if let id = marker.userData as? String, let place = markersById[id] {
                    parent.onSelect(place)
                }
                return true
            }

            if group.members.count == 1 {
                if let place = markersById[group.members[0].id] { parent.onSelect(place) }
                return true
            }

            // Oct 14 — "these pins are not separating. Still have to zoom in
            // way too much."
            //
            // Two places at the same address — a restaurant and the bar
            // upstairs, or the same venue entered twice — are the same point
            // on a map, and no zoom separates points that are the same point.
            // So a group that cannot come apart stops pretending it can, and
            // opens the list instead.
            let members = group.members.compactMap { markersById[$0.id] }
            if group.spreadMetres < Self.inseparableMetres, members.count > 1 {
                parent.onSelectMany(members)
                return true
            }

            // Oct 16 — "if you press a number of compressed pins on the map,
            // the map zooms out but in fact you want it to zoom in." Whatever
            // the arithmetic says, a tap on a bubble means closer, always.
            var bounds = GMSCoordinateBounds()
            for member in group.members { bounds = bounds.includingCoordinate(member.coordinate) }
            let insets = UIEdgeInsets(top: 250, left: 50, bottom: 130, right: 50)
            let fitted = mapView.camera(for: bounds, insets: insets)
            var zoom = fitted?.zoom ?? (mapView.camera.zoom + 2)
            if zoom <= mapView.camera.zoom { zoom = mapView.camera.zoom + 1.5 }
            mapView.animate(to: GMSCameraPosition(
                target: group.coordinate, zoom: min(zoom, 20)
            ))
            return true
        }

        /// Fires continuously while the camera moves, which is where the
        /// regrouping wants to be: pins come apart under your fingers rather
        /// than after you let go.
        func mapView(_ mapView: GMSMapView, didChange position: GMSCameraPosition) {
            reportRegion(mapView)
            recluster(mapView)

            let span = Double(mapView.projection.visibleRegion().farLeft.latitude
                              - mapView.projection.visibleRegion().nearLeft.latitude)
            let metres = abs(span) * 111_000
            let names = metres <= GoogleMapView.nameSpanMeters
            guard names != showNames else { return }
            showNames = names
            // The grouping has not changed, only how each pin is drawn.
            for (_, marker) in drawn {
                guard let group = groups[ObjectIdentifier(marker)] else { continue }
                apply(group, to: marker)
            }
        }

        func mapView(_ mapView: GMSMapView, didLongPressAt coordinate: CLLocationCoordinate2D) {
            parent.onLongPress?(coordinate)
        }

        /// Coalesced: the camera delegate fires continuously while somebody
        /// pans, and recomputing which trips are on screen at sixty hertz
        /// would be absurd for something that only changes when it stops.
        private var regionWork: DispatchWorkItem?

        private func reportRegion(_ mapView: GMSMapView) {
            guard let report = parent.onRegionChange else { return }
            regionWork?.cancel()
            let visible = mapView.projection.visibleRegion()
            let bounds = GMSCoordinateBounds(region: visible)
            let region = MKCoordinateRegion(
                center: CLLocationCoordinate2D(
                    latitude: (bounds.northEast.latitude + bounds.southWest.latitude) / 2,
                    longitude: (bounds.northEast.longitude + bounds.southWest.longitude) / 2
                ),
                span: MKCoordinateSpan(
                    latitudeDelta: abs(bounds.northEast.latitude - bounds.southWest.latitude),
                    longitudeDelta: abs(bounds.northEast.longitude - bounds.southWest.longitude)
                )
            )
            let work = DispatchWorkItem { report(region) }
            regionWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
        }

        @objc func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began,
                  let mapView = gesture.view as? GMSMapView else { return }
            let point = gesture.location(in: mapView)
            parent.onLongPress?(mapView.projection.coordinate(for: point))
        }
    }
}
