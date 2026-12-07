import SwiftUI
import MapKit
import CoreLocation

/// #133 "view on map" — a request to jump to one specific pin, distinct from
/// the general `center` (which only ever fires once, on first load — see
/// Coordinator.didCenter). Carries a nonce so tapping "view on map" again on
/// the same place still re-centres, rather than a same-value SwiftUI update
/// being silently ignored.
struct MapFocusRequest: Equatable {
    let itemId: String
    let nonce: Int
    /// Sept 10 — "when you click on the map in a trip card in the feed, it
    /// should take you to a filtered view of the map with just the pins for
    /// that trip on it, zoomed to show all of them". Set instead of an item
    /// to follow a whole trip.
    var tripId: String? = nil
    var tripTitle: String? = nil
}

/// Sept 29 — the maps cost review. This was GMSMapView (see the deleted
/// GoogleMapView), which bills as a Dynamic Map load every time the tab opens.
/// MapKit costs nothing and, for a map of pins you tap, is the same product.
///
/// Google keeps the one job it's genuinely better at — searching for places —
/// so the pins themselves still come from Google's data. Only the basemap
/// under them changed.
struct AppleMapView: UIViewRepresentable {
    let places: [MapPlace]
    /// Centre point and radius (metres) to show on first load.
    var center: CLLocationCoordinate2D?
    var radiusMeters: Double
    /// Jump straight to one place, overriding wherever the map currently sits.
    var focusRequest: MapFocusRequest?
    var onSelect: (MapPlace) -> Void
    /// Oct 14 — "these pins are not separating", "still have to zoom in way
    /// too much." Called instead of zooming when a cluster's members sit on
    /// top of each other, where zooming can never help.
    var onSelectMany: ([MapPlace]) -> Void = { _ in }
    /// #167 — "add a Rex by finding a place on the map first". A tap alone
    /// is already claimed (panning/pin selection); long-press is the same
    /// gesture Apple/Google Maps themselves use for "drop a pin here".
    var onLongPress: ((CLLocationCoordinate2D) -> Void)? = nil
    /// Phoebe, 16 Sept: "I have filtered by restaurant, but still other types
    /// of pins are coming up". They were all restaurants — but a place tagged
    /// "Bar, Restaurant" is drawn in its FIRST sub-category's colour, and
    /// the chips double as the colour key, so a filtered map looked unfiltered.
    /// While a filter is on, every pin is drawn in that filter's colour: they
    /// all match it, and the colour then says why the pin is there.
    var highlightGenre: String? = nil
    /// Oct 4 — "on the map, if you're looking at a particular country, a
    /// bubble comes up with any trips inputted for that country." The view
    /// needs to know what is on screen to answer that, and nothing reported it
    /// before. Called as the camera settles rather than continuously — see the
    /// delegate, which fires on every frame of a pinch.
    var onRegionChange: ((MKCoordinateRegion) -> Void)? = nil
    /// Oct 5 — branches of a chain somebody rates that nobody has been to.
    /// Kept separate from `places` rather than folded in, because they are a
    /// different kind of claim and the moment they share a list something
    /// downstream will treat one as the other.
    var unvisitedBranches: [MapPlace] = []
    /// Bumped whenever the camera should frame every pin currently shown —
    /// following a trip, so all its stops are on screen at once rather than
    /// wherever the map happened to be sitting.
    var fitToPlacesNonce: Int = 0
    /// Oct 16 — "I want to be able to press the location in the top left and
    /// select a place to find Rex."
    ///
    /// Deliberately not `center`, which fires once on first load and must
    /// keep doing so: this one moves the camera every time somebody picks
    /// somewhere, including back to the same place after panning away, which
    /// is what the token in it is for.
    var recentreOn: MapRecentre? = nil

    /// Oct 2 — "the new map seems to have deleted lots of stuff, missing many
    /// pins". Nothing was deleted: this was 2,200m, which is a couple of
    /// streets, so the map opened on a letterbox and every pin more than a
    /// few minutes' walk away was simply off-screen. Yikou Cafe, the reported
    /// example, sits 1.5km south of where the camera landed.
    ///
    /// The previous value framed twenty miles and was genuinely too far out.
    /// Seven kilometres is the honest middle: your own area, a borough's worth
    /// of pins in frame, and nothing hidden behind the edge of the screen.
    static let openingSpanMeters: CLLocationDistance = 7_000
    /// Below this span the pins are far enough apart to carry an icon; above
    /// it they would be a wall of overlapping glyphs, so colour alone does the
    /// work. "Colourful pins on a big view, icons when you zoom in." Set
    /// inside the opening span so one pinch in brings the icons up.
    static let glyphSpanMeters: CLLocationDistance = 5_000
    /// "Once you were reasonably zoomed in" — a quarter of the span the icons
    /// come in at, which on a phone is a few streets. Names need far more room
    /// than a glyph does, so they arrive much later.
    static let nameSpanMeters: CLLocationDistance = 1_200

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let mapView = MKMapView()
        mapView.delegate = context.coordinator
        mapView.showsUserLocation = true
        mapView.showsCompass = true
        mapView.pointOfInterestFilter = .includingAll
        mapView.register(
            RexPlaceAnnotationView.self,
            forAnnotationViewWithReuseIdentifier: Coordinator.pinReuseId
        )
        // Oct 2 — "I still can't see Yikou (and lots of others) even when I'm
        // right on the place."
        //
        // The pin was never missing from the data: Yikou has two published
        // recommendations and the map had all 973 places in hand. MapKit was
        // declining to draw it. Unlike Google Maps, which drew every marker
        // it was given and let them overlap, MapKit declutters — where
        // annotations collide it picks one and silently drops the rest, which
        // on a city with a thousand pins means whole streets of them vanish.
        //
        // Clustering is the fix, and the better behaviour anyway: colliding
        // pins become one bubble with a count, so nothing is ever hidden —
        // it's either a pin or a number you can tap into.
        //
        // Nov 29 — the bubbles are ours now, not MapKit's. See
        // RexMapClustering for why, and Coordinator.recluster for how they
        // get onto the map. Registered under our own identifier because
        // MKMapViewDefaultClusterAnnotationViewReuseIdentifier only ever
        // serves annotations MapKit clustered itself.
        mapView.register(
            RexClusterAnnotationView.self,
            forAnnotationViewWithReuseIdentifier: Coordinator.clusterReuseId
        )

        // Oct 1 — "when we click on the map make it more zoomed in to our
        // location". radiusMeters is how far out we FETCH (ten miles); it was
        // also being used to frame the map, so the first thing you saw was a
        // twenty-mile square with your street invisible in the middle.
        mapView.setRegion(
            MKCoordinateRegion(
                center: center ?? CLLocationCoordinate2D(latitude: 51.5074, longitude: -0.1278),
                latitudinalMeters: Self.openingSpanMeters,
                longitudinalMeters: Self.openingSpanMeters
            ),
            animated: false
        )

        // MKMapView has no built-in "my location" button the way GMSMapView
        // does, so it gets Apple's own tracking control, placed clear of the
        // floating header above it.
        let tracking = MKUserTrackingButton(mapView: mapView)
        tracking.translatesAutoresizingMaskIntoConstraints = false
        tracking.backgroundColor = UIColor(RexColor.card)
        tracking.layer.cornerRadius = 8
        tracking.layer.borderWidth = 1
        tracking.layer.borderColor = UIColor(RexColor.border).cgColor
        tracking.clipsToBounds = true
        mapView.addSubview(tracking)
        NSLayoutConstraint.activate([
            tracking.trailingAnchor.constraint(equalTo: mapView.trailingAnchor, constant: -12),
            tracking.topAnchor.constraint(equalTo: mapView.safeAreaLayoutGuide.topAnchor, constant: 244),
            tracking.widthAnchor.constraint(equalToConstant: 40),
            tracking.heightAnchor.constraint(equalToConstant: 40),
        ])
        // The compass would otherwise sit under the floating header too.
        mapView.layoutMargins = UIEdgeInsets(top: 244, left: 0, bottom: 0, right: 0)

        let longPress = UILongPressGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleLongPress(_:))
        )
        longPress.minimumPressDuration = 0.45
        mapView.addGestureRecognizer(longPress)

        return mapView
    }

    func updateUIView(_ mapView: MKMapView, context: Context) {
        context.coordinator.parent = self

        // Only rebuild annotations when the set of places actually changes —
        // clearing on every SwiftUI update makes the map flicker.
        let ids = places.map(\.id).joined(separator: ",") + "|"
            + unvisitedBranches.map(\.id).joined(separator: ",") + "|" + (highlightGenre ?? "")
        if context.coordinator.renderedIds != ids {
            context.coordinator.markersById.removeAll()
            // Nov 29 — the places are held rather than added. These are the
            // input to clustering now; what actually goes on the map is one
            // annotation per group, rebuilt whenever the zoom changes. See
            // Coordinator.recluster.
            var clusterable: [RexPlaceAnnotation] = []
            for place in places {
                guard let lat = place.lat, let lng = place.lng else { continue }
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

            // Branches nobody has been to never cluster, and never did: the
            // old code returned them from viewFor without setting a
            // clusteringIdentifier. They are a note on the map rather than a
            // recommendation, so three of them should not add up to a bubble
            // saying "3" as though somebody had been to all three.
            var ghosts: [RexPlaceAnnotation] = []
            for branch in unvisitedBranches {
                guard let lat = branch.lat, let lng = branch.lng else { continue }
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
            mapView.setRegion(
                MKCoordinateRegion(
                    center: center,
                    latitudinalMeters: Self.openingSpanMeters,
                    longitudinalMeters: Self.openingSpanMeters
                ),
                animated: true
            )
            context.coordinator.didCenter = true
        }

        // Only once the pins are there to frame — a nonce that arrives
        // before its places would otherwise be spent on an empty map.
        if fitToPlacesNonce != context.coordinator.lastFitNonce {
            let coords = places.compactMap { p -> CLLocationCoordinate2D? in
                guard let lat = p.lat, let lng = p.lng else { return nil }
                return CLLocationCoordinate2D(latitude: lat, longitude: lng)
            }
            if coords.count == 1 {
                // Fitting one point zooms to street level; a single stop
                // reads better with some neighbourhood around it.
                mapView.setRegion(
                    MKCoordinateRegion(center: coords[0], latitudinalMeters: 3_000, longitudinalMeters: 3_000),
                    animated: true
                )
                context.coordinator.lastFitNonce = fitToPlacesNonce
            } else if coords.count > 1 {
                var rect = MKMapRect.null
                for coord in coords {
                    let point = MKMapPoint(coord)
                    rect = rect.union(MKMapRect(x: point.x, y: point.y, width: 0, height: 0))
                }
                // Generous at the top: the map's header (area name, the
                // "Following" bar and two rows of filter chips) floats over
                // the top ~230pt, and a pin framed under it is as good as
                // missing. Bottom clears the tab bar and the + button.
                mapView.setVisibleMapRect(
                    rect,
                    edgePadding: UIEdgeInsets(top: 250, left: 50, bottom: 130, right: 50),
                    animated: true
                )
                context.coordinator.lastFitNonce = fitToPlacesNonce
            }
        }

        if let focusRequest, focusRequest != context.coordinator.lastFocusRequest,
           let place = places.first(where: { $0.id == focusRequest.itemId }),
           let lat = place.lat, let lng = place.lng {
            // Tighter than the general area radius — this is "show me this
            // one place", not "show me the neighbourhood".
            mapView.setRegion(
                MKCoordinateRegion(
                    center: CLLocationCoordinate2D(latitude: lat, longitude: lng),
                    latitudinalMeters: 1_600,
                    longitudinalMeters: 1_600
                ),
                animated: true
            )
            context.coordinator.lastFocusRequest = focusRequest
            // Nov 29 — "the pin is not highlighted, so it is not obvious which
            // pin it is." Set before the recluster at the end of this pass, so
            // the pin is pulled out of whatever bubble it was in and drawn
            // with its ring in the same frame the camera arrives.
            context.coordinator.focusedItemId = focusRequest.itemId
        }

        // Last, so choosing somewhere wins over the opening centre and over a
        // trip fit that may have landed in the same pass.
        if let recentreOn, recentreOn != context.coordinator.lastRecentre {
            mapView.setRegion(
                MKCoordinateRegion(
                    center: CLLocationCoordinate2D(
                        latitude: recentreOn.latitude, longitude: recentreOn.longitude
                    ),
                    latitudinalMeters: Self.openingSpanMeters,
                    longitudinalMeters: Self.openingSpanMeters
                ),
                animated: true
            )
            context.coordinator.lastRecentre = recentreOn
            // Otherwise the opening centre, which may not have arrived yet
            // when somebody picks a place fast, would snap them back.
            context.coordinator.didCenter = true
        }

        // Last of all, and cheap: returns immediately unless the zoom has
        // moved. Here because setSource runs during the first updateUIView,
        // when the map may not have been laid out yet and its width is still
        // zero — there is no radius to group at, so nothing is drawn. Every
        // later pass picks it up, with or without a region change to ride on.
        context.coordinator.recluster(mapView)
    }

    /// Events get the gold accent; everything else forest green, matching the
    /// "colour sparingly" rule.
    /// Sept 5 — was forest green for everything bar events, which on a map
    /// of mostly places distinguished almost nothing. Now keyed to the
    /// place's own sub-category, so dinner, drinks and somewhere to stay
    /// read apart at a glance. See rexSubcategoryColor.
    private func markerColor(for place: MapPlace) -> UIColor {
        if let highlightGenre {
            return UIColor(rexSubcategoryColor(
                genre: highlightGenre == "Event" ? nil : highlightGenre,
                type: highlightGenre == "Event" ? "event" : "place"
            ))
        }
        return UIColor(rexSubcategoryColor(genre: place.genre, type: place.type))
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        static let pinReuseId = "rex.place"
        static let clusterReuseId = "rex.cluster"

        var parent: AppleMapView
        var markersById: [String: MapPlace] = [:]
        var renderedIds = ""
        var didCenter = false
        var lastFocusRequest: MapFocusRequest?
        var lastFitNonce = 0
        var lastRecentre: MapRecentre?
        /// Whether the map is currently close enough in to draw icons.
        var showGlyphs = true
        /// And closer still, to draw names beside them.
        var showNames = false
        /// The pin "view on map" asked for. Drawn with a ring, and kept out of
        /// clustering entirely — the one pin somebody has explicitly asked to
        /// be shown is the one pin that must never be inside a bubble.
        var focusedItemId: String?

        // MARK: - Clustering
        //
        // Nov 29 — see RexMapClustering. The short version: MapKit's own
        // clustering is a collision test re-run at MapKit's own zoom steps,
        // which is why four rounds of shrinking the collision box never
        // produced "pins that split when you zoom". These three hold the
        // input, the last radius we grouped at, and what is currently drawn.

        /// Every pin that can be grouped, whether or not it is on screen.
        /// Clustering runs over all of them so that panning never changes the
        /// answer.
        private var clusterableSource: [RexPlaceAnnotation] = []
        /// Branches nobody has been to, which never group and so go straight
        /// onto the map once.
        private var ghostSource: [RexPlaceAnnotation] = []
        /// The radius the current grouping was computed at, in projected
        /// units, so a pan — which does not change it — costs nothing.
        private var lastRadius: Double = 0
        /// What is on the map now, by Group.key, so each pass can leave
        /// untouched pins alone instead of removing and re-adding them.
        private var drawn: [String: MKAnnotation] = [:]

        func setSource(
            clusterable: [RexPlaceAnnotation],
            ghosts: [RexPlaceAnnotation],
            on mapView: MKMapView
        ) {
            mapView.removeAnnotations(mapView.annotations.filter {
                $0 is RexPlaceAnnotation || $0 is RexClusterAnnotation
            })
            drawn.removeAll()
            lastRadius = 0
            clusterableSource = clusterable
            ghostSource = ghosts
            mapView.addAnnotations(ghosts)
            recluster(mapView, force: true)
        }

        /// Regroup if the zoom has moved enough to change the answer.
        ///
        /// The threshold is proportional rather than absolute: 3% of the
        /// current radius, so this fires a steady handful of times through a
        /// pinch at any scale and never at all while panning. Grouping a
        /// thousand pins is a few thousand dictionary operations, so running
        /// it that often is cheaper than the diff it produces.
        func recluster(_ mapView: MKMapView, force: Bool = false) {
            let radius = RexMapClustering.radiusInMapPoints(for: mapView)
            guard radius > 0 else { return }
            if !force, lastRadius > 0, abs(radius - lastRadius) / lastRadius < 0.03 { return }
            lastRadius = radius

            // The focused pin is grouped with nothing. "View on map" promises
            // to show you one particular place, and a bubble saying "4" does
            // not keep that promise however correct the arithmetic behind it.
            var groups = RexMapClustering.groups(
                for: clusterableSource.filter { $0.id != focusedItemId },
                radiusMapPoints: radius
            )
            if let focusedItemId,
               let pin = clusterableSource.first(where: { $0.id == focusedItemId }) {
                groups.append(RexMapClustering.Group(
                    members: [pin], coordinate: pin.coordinate, spreadMetres: 0
                ))
            }

            var next: [String: MKAnnotation] = [:]
            next.reserveCapacity(groups.count)
            var toAdd: [MKAnnotation] = []
            for group in groups {
                let key = group.key
                if let existing = drawn[key] {
                    // Same pins, same grouping — leave it exactly where it is.
                    // Re-adding would flicker, and would drop the selection if
                    // the sheet for one of these is open.
                    next[key] = existing
                    continue
                }
                let annotation: MKAnnotation = group.members.count == 1
                    ? group.members[0]
                    : RexClusterAnnotation(group: group)
                next[key] = annotation
                toAdd.append(annotation)
            }

            let stale = drawn.filter { next[$0.key] == nil }.map(\.value)
            if !stale.isEmpty { mapView.removeAnnotations(stale) }
            if !toAdd.isEmpty { mapView.addAnnotations(toAdd) }
            drawn = next
        }

        static let ghostReuseId = "rex.ghost"
        private static var ghostCache: [UIColor: UIImage] = [:]

        /// Nov 29 — `pinCollisionSize` lived here, and is gone.
        ///
        /// It was how much room a pin claimed when MapKit worked out what
        /// overlapped, and therefore the only dial on how soon pins came
        /// apart: 40 by default, 26 on 8 October, 18 on the 12th, 12 on 7
        /// November, and still "doesn't split pins soon enough" on the 18th.
        /// Nothing about the pin's size decides grouping any more —
        /// RexMapClustering.radiusPoints does, it is a plain distance between
        /// two pins on screen, and turning it does exactly one thing.
        ///
        /// The tap target survives it, in RexPlaceAnnotationView: a finger
        /// still gets 44 points whatever the balloon measures.

        /// A dashed ring in the chain's colour, on nothing. Small on purpose:
        /// it should read as a note on the map rather than compete with the
        /// pins for places somebody has actually been to.
        static func ghostImage(tint: UIColor) -> UIImage {
            if let cached = ghostCache[tint] { return cached }
            let size = CGSize(width: 18, height: 18)
            let image = UIGraphicsImageRenderer(size: size).image { context in
                let rect = CGRect(origin: .zero, size: size).insetBy(dx: 2.5, dy: 2.5)
                let path = UIBezierPath(ovalIn: rect)
                UIColor.white.withAlphaComponent(0.85).setFill()
                path.fill()
                path.lineWidth = 2
                path.setLineDash([3, 2.5], count: 2, phase: 0)
                tint.setStroke()
                path.stroke()
                _ = context
            }
            ghostCache[tint] = image
            return image
        }

        init(_ parent: AppleMapView) { self.parent = parent }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if annotation is RexClusterAnnotation {
                return mapView.dequeueReusableAnnotationView(
                    withIdentifier: Self.clusterReuseId, for: annotation
                )
            }
            guard let place = annotation as? RexPlaceAnnotation else { return nil }

            // Oct 5 — "a branch nobody's been to should read as 'here, but
            // nobody vouches for it' at a glance" — and the first attempt
            // didn't. It was the same teardrop marker in a paler colour, which
            // on a light basemap reads as a pin that hasn't finished loading
            // rather than a different kind of thing.
            //
            // A different shape says it instead: a small dashed ring, which
            // nothing else on the map uses. Shape carries at a glance in a way
            // tint never does, and it keeps working for anyone who can't
            // separate the two colours.
            if place.isUnvisitedBranch {
                let ring = mapView.dequeueReusableAnnotationView(
                    withIdentifier: Self.ghostReuseId
                ) ?? MKAnnotationView(annotation: annotation, reuseIdentifier: Self.ghostReuseId)
                ring.annotation = annotation
                ring.image = Self.ghostImage(tint: place.tint)
                ring.canShowCallout = false
                // Always loses a collision with a real recommendation.
                ring.displayPriority = .defaultLow
                ring.collisionMode = .circle
                return ring
            }

            let view = mapView.dequeueReusableAnnotationView(
                withIdentifier: Self.pinReuseId,
                for: annotation
            ) as? RexPlaceAnnotationView
            view?.markerTintColor = place.tint
            view?.glyphTintColor = .white
            view?.glyphText = nil
            view?.glyphImage = showGlyphs
                ? UIImage(systemName: place.symbol)
                : nil
            view?.showsFocusRing = place.id == focusedItemId
            view?.showsName = showNames
            // The callout is Rex's own sheet, not MapKit's bubble — selecting
            // is what opens it, so the built-in callout would be a second,
            // worse version of the same thing.
            view?.canShowCallout = false
            // MapKit prints the title under the marker by default, which
            // Google didn't. On a city with thirty pins in it that's thirty
            // overlapping labels — and tapping already opens a sheet with the
            // name at the top. The title stays set for VoiceOver.
            view?.titleVisibility = .hidden
            view?.subtitleVisibility = .hidden
            // Nov 29 — no clusteringIdentifier any more. Grouping happens in
            // RexMapClustering before anything reaches the map, so by the time
            // MapKit sees this annotation the decision has been made and there
            // is nothing left for it to merge.
            //
            // .required matters more than it used to. MapKit declutters even
            // when it is not clustering — where annotation views collide it
            // picks one and silently drops the rest, which is the original
            // "I can't see Yikou" bug. Required means it draws every pin we
            // hand it and lets two neighbours overlap, which is now correct:
            // if two pins are close enough to overlap and we did not group
            // them, that is because the radius says they should read as two.
            view?.displayPriority = .required
            view?.collisionMode = .circle
            return view
        }

        /// Below this, two pins are the same pin for any practical purpose.
        /// MapKit's maximum useful zoom shows roughly 50 metres across a
        /// phone, so anything inside 25 would still be touching at the bottom
        /// of the zoom and the bubble would never open.
        static let inseparableMetres: CLLocationDistance = 25

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            // Tapping a cluster zooms into it rather than picking one of its
            // pins arbitrarily — the whole point is that nothing is hidden.
            if let cluster = view.annotation as? RexClusterAnnotation {
                mapView.deselectAnnotation(cluster, animated: false)

                // Oct 14 — "these pins are not separating. Still have to zoom
                // in way too much."
                //
                // Two different places at the same address — a restaurant and
                // the bar upstairs, or the same venue entered twice — are at
                // the same point on a map, and no zoom level separates points
                // that are the same point. Every previous attempt at this
                // tuned the collision distance, which is the wrong dial: at
                // nought metres apart they collide at any setting.
                //
                // So a cluster that cannot come apart stops pretending it can.
                // Zooming into a zero-width rect takes the map to its limit and
                // leaves the bubble exactly where it was, which is what she has
                // been doing over and over. This opens the list instead.
                let members = cluster.members.compactMap { markersById[$0.id] }
                if cluster.spreadMetres < Self.inseparableMetres, members.count > 1 {
                    parent.onSelectMany(members)
                    return
                }

                // Oct 16 — "if you press a number of compressed pins on the
                // map, the map zooms out but in fact you want it to zoom in."
                //
                // The union of a tight cluster is a rect a few tens of metres
                // across, and setVisibleMapRect was being handed that along
                // with 440 points of vertical padding. Fitting a tiny rect
                // inside a viewport shrunk by that much makes MapKit solve for
                // a *wider* region than the one you were already looking at —
                // so tapping a knot of pins pulled the camera back, which is
                // the opposite of what the tap means.
                //
                // Work in regions rather than rects so the span is something we
                // can reason about, floor it so a near-degenerate cluster still
                // gets a sensible frame, and never return a span wider than the
                // current one: a tap on a cluster means "closer", always.
                var rect = MKMapRect.null
                for member in cluster.members {
                    let point = MKMapPoint(member.coordinate)
                    rect = rect.union(MKMapRect(x: point.x, y: point.y, width: 0, height: 0))
                }

                var target = MKCoordinateRegion(rect)
                // Roughly 150m across at the tightest, so the pins separate
                // without the map slamming into its maximum zoom.
                let minimumSpan = 0.0015
                target.span.latitudeDelta = max(target.span.latitudeDelta * 2.2, minimumSpan)
                target.span.longitudeDelta = max(target.span.longitudeDelta * 2.2, minimumSpan)

                let current = mapView.region.span
                if target.span.latitudeDelta >= current.latitudeDelta {
                    // Whatever the arithmetic says, going out is wrong here.
                    target.span.latitudeDelta = current.latitudeDelta / 2
                    target.span.longitudeDelta = current.longitudeDelta / 2
                }

                mapView.setRegion(mapView.regionThatFits(target), animated: true)
                return
            }
            guard let annotation = view.annotation as? RexPlaceAnnotation,
                  let place = markersById[annotation.id] else { return }
            // Deselect so tapping the same pin twice works — MapKit otherwise
            // treats the second tap as a no-op on an already-selected pin.
            mapView.deselectAnnotation(view.annotation, animated: false)
            parent.onSelect(place)
        }

        /// Flip the glyphs on or off as the map is zoomed, and only redraw
        /// when the answer actually changes — this fires continuously while
        /// someone pinches.
        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            reportRegion(mapView)
            // Nov 29 — regrouping rides the pinch rather than waiting for it
            // to end, which is most of what "split sooner" turns out to mean:
            // pins come apart under your fingers instead of after you let go.
            // recluster returns immediately unless the zoom has actually
            // moved, so panning pays nothing for being on this path.
            recluster(mapView)
            let span = mapView.region.span.latitudeDelta * 111_000
            let glyphs = span <= AppleMapView.glyphSpanMeters
            let names = span <= AppleMapView.nameSpanMeters
            guard glyphs != showGlyphs || names != showNames else { return }
            showGlyphs = glyphs
            showNames = names
            for annotation in mapView.annotations {
                guard let place = annotation as? RexPlaceAnnotation,
                      let view = mapView.view(for: annotation) as? RexPlaceAnnotationView
                else { continue }
                view.glyphImage = glyphs ? UIImage(systemName: place.symbol) : nil
                view.showsName = names
            }
        }

        /// Coalesced: this delegate method fires continuously while someone
        /// pans or pinches, and recomputing which trips are on screen at sixty
        /// hertz would be absurd for something that only changes when the
        /// camera stops.
        private var regionWork: DispatchWorkItem?

        private func reportRegion(_ mapView: MKMapView) {
            guard let report = parent.onRegionChange else { return }
            regionWork?.cancel()
            let region = mapView.region
            let work = DispatchWorkItem { report(region) }
            regionWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
        }

        @objc func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began,
                  let mapView = gesture.view as? MKMapView else { return }
            let point = gesture.location(in: mapView)
            parent.onLongPress?(mapView.convert(point, toCoordinateFrom: mapView))
        }
    }
}

/// One pin. Carries the item id so a tap can find its way back to the
/// MapPlace it came from, and its own colour so the sub-category key works.
final class RexPlaceAnnotation: NSObject, MKAnnotation {
    let id: String
    let title: String?
    let subtitle: String?
    let coordinate: CLLocationCoordinate2D
    let tint: UIColor
    /// Oct 1 — shown only when the map is zoomed in far enough to read it;
    /// see Coordinator.showGlyphs.
    let symbol: String
    /// Oct 5 — another branch of a chain your friends rate, which nobody has
    /// actually been to. Drawn hollow, because it is information rather than
    /// a recommendation and the map should never blur the two.
    let isUnvisitedBranch: Bool

    init(
        id: String, title: String?, subtitle: String?,
        coordinate: CLLocationCoordinate2D, tint: UIColor, symbol: String,
        isUnvisitedBranch: Bool = false
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.coordinate = coordinate
        self.tint = tint
        self.symbol = symbol
        self.isUnvisitedBranch = isUnvisitedBranch
    }
}

/// A place pin whose collision box is small but whose tap target is not.
///
/// Oct 12 — "you don't have to zoom in so far to split out the grouped pins."
/// MapKit measures collision from the view's frame, and UIKit measures taps
/// from the same frame, so every step that separates pins sooner also makes
/// them harder to hit. Below about 30pt that stops being a fair trade: a pin
/// you can see and can't reliably tap is worse than one that clustered.
///
/// Overriding `point(inside:)` breaks the two apart. MapKit keeps measuring
/// the small frame; a finger still gets 44pt, which is Apple's own minimum and
/// roughly what the balloon looks like anyway.
final class RexPlaceAnnotationView: MKMarkerAnnotationView {
    /// Nov 29 — "when you click view on map from a place card, the pin is not
    /// highlighted, so it is not obvious which pin it is."
    ///
    /// The camera moved and nothing else did, so you arrived at a map of
    /// identical pins having been told one of them was the answer. A ring
    /// behind the balloon, in the pin's own colour, says which.
    private let halo = UIView()

    /// Nov 29 — "can we also mock up what it would look like if the name of
    /// the resto was on a label next to the pin, once you were reasonably
    /// zoomed in."
    ///
    /// MapKit can print the title itself, which is what `titleVisibility`
    /// does and why it is switched off: it centres the name UNDER the pin, so
    /// a street with six places on it is six labels stacked over each other
    /// and over the pins below them. Beside the pin, they interleave instead
    /// of colliding, and at the zoom this turns on at there is room for them.
    private let plate = UIView()
    private let name = UILabel()

    /// Not `isFocused`: UIFocusEnvironment already owns that name, and this
    /// has nothing to do with focus engines or remotes.
    var showsFocusRing = false { didSet { if showsFocusRing != oldValue { restyle() } } }
    var showsName = false { didSet { if showsName != oldValue { restyle() } } }

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)

        halo.isUserInteractionEnabled = false
        halo.bounds = CGRect(x: 0, y: 0, width: 54, height: 54)
        halo.layer.cornerRadius = 27
        halo.layer.borderWidth = 3
        halo.isHidden = true
        addSubview(halo)
        sendSubviewToBack(halo)

        plate.isUserInteractionEnabled = false
        plate.backgroundColor = UIColor(RexColor.card).withAlphaComponent(0.93)
        plate.layer.cornerRadius = 7
        plate.layer.shadowColor = UIColor.black.cgColor
        plate.layer.shadowOpacity = 0.16
        plate.layer.shadowRadius = 3
        plate.layer.shadowOffset = CGSize(width: 0, height: 1)
        plate.isHidden = true
        name.font = .systemFont(ofSize: 11, weight: .semibold)
        name.textColor = UIColor(RexColor.foreground)
        name.numberOfLines = 1
        plate.addSubview(name)
        addSubview(plate)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        showsFocusRing = false
        showsName = false
    }

    private func restyle() {
        halo.isHidden = !showsFocusRing
        halo.layer.borderColor = (markerTintColor ?? .systemGreen)
            .withAlphaComponent(0.55).cgColor
        halo.backgroundColor = (markerTintColor ?? .systemGreen).withAlphaComponent(0.16)
        // Above its neighbours, so the ring is never half-covered by the pin
        // standing next to the one you asked for.
        zPriority = showsFocusRing ? .max : .defaultUnselected

        plate.isHidden = !showsName
        if showsName {
            name.text = (annotation as? RexPlaceAnnotation)?.title
            name.sizeToFit()
            // Long names are cut rather than allowed to run across the map;
            // the pin is the thing, the label is a hint.
            let width = min(name.bounds.width, 112)
            name.frame = CGRect(x: 6, y: 3, width: width, height: name.bounds.height)
            plate.bounds = CGRect(
                x: 0, y: 0, width: width + 12, height: name.bounds.height + 6
            )
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // The balloon hangs above the anchor point, so both decorations sit on
        // the balloon's middle rather than the view's.
        let balloon = CGPoint(x: bounds.midX, y: bounds.midY - 6)
        halo.center = balloon
        plate.center = CGPoint(x: balloon.x + 21 + plate.bounds.width / 2, y: balloon.y)
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let target: CGFloat = 44
        return bounds.insetBy(
            dx: (bounds.width - target) / 2,
            dy: (bounds.height - target) / 2
        ).contains(point)
    }
}

/// What a group of colliding pins looks like: Rex green, the count, and the
/// same shape language as a single pin so the map reads as one system.
///
/// Oct 2 — introduced because MapKit hides annotations that collide, which is
/// how pins "disappeared" from a map that had them all loaded. A cluster is
/// the honest alternative to hiding: tap it and it opens out.
final class RexClusterAnnotationView: MKAnnotationView {
    /// How much room the bubble claims when MapKit works out what overlaps.
    ///
    /// Nov 29 — this no longer has anything to do with grouping, which
    /// RexMapClustering settles before an annotation ever reaches the map. It
    /// is now only what it says: a small box, so that two bubbles close
    /// together both draw instead of MapKit decluttering one of them away.
    /// It used to be kept in step with the pins' `pinCollisionSize`, which is
    /// gone.
    static let collisionSize: CGFloat = 13
    /// What the bubble actually looks like. Deliberately bigger than the
    /// collision box — see `bubble`.
    private static let artworkSize: CGFloat = 36

    /// Oct 12 — "we would still like to change the map so you don't have to
    /// zoom in so far to split out the grouped pins."
    ///
    /// On 8 October I set this view's frame to 28 in `init` and said the
    /// cluster now matched the pins. It did not. Assigning `image` on an
    /// MKAnnotationView resets `bounds` to the image's size, and the image is
    /// assigned in `prepareForDisplay`, which runs after `init` — so every
    /// bubble went back to colliding at 36 while the pins collided at 26. The
    /// fix I described was overwritten by the next line of my own code, which
    /// is why a "2" still held together after its two pins had separated.
    ///
    /// The artwork therefore lives in a subview instead of in `image`. The
    /// view's own bounds stay at the collision size and nothing resets them;
    /// the bubble draws at full size outside those bounds, because annotation
    /// views do not clip. Collision and appearance are now two separate
    /// numbers, which is what they always needed to be.
    private let bubble = UIImageView()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        displayPriority = .required
        collisionMode = .circle
        frame = CGRect(x: 0, y: 0, width: Self.collisionSize, height: Self.collisionSize)
        centerOffset = CGPoint(x: 0, y: -Self.collisionSize / 2)
        bubble.frame = CGRect(x: 0, y: 0, width: Self.artworkSize, height: Self.artworkSize)
        bubble.center = CGPoint(x: Self.collisionSize / 2, y: Self.collisionSize / 2)
        bubble.autoresizingMask = [
            .flexibleLeftMargin, .flexibleRightMargin, .flexibleTopMargin, .flexibleBottomMargin,
        ]
        addSubview(bubble)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The collision box is far smaller than a finger. Hit-testing normally
    /// stops at `bounds`, so shrinking it to separate pins sooner would also
    /// shrink the target you have to hit — the bubble would look tappable and
    /// mostly not be. This restores a full-sized target over the artwork.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let target = max(Self.artworkSize, 44)
        return bounds.insetBy(
            dx: (bounds.width - target) / 2,
            dy: (bounds.height - target) / 2
        ).contains(point)
    }

    override func prepareForDisplay() {
        super.prepareForDisplay()
        guard let cluster = annotation as? RexClusterAnnotation else { return }
        let count = cluster.members.count

        bubble.image = UIGraphicsImageRenderer(size: CGSize(width: 36, height: 36)).image { _ in
            UIColor(RexColor.primary).setFill()
            UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: 36, height: 36)).fill()
            UIColor.white.setStroke()
            let ring = UIBezierPath(ovalIn: CGRect(x: 1, y: 1, width: 34, height: 34))
            ring.lineWidth = 2
            ring.stroke()

            let text = count > 99 ? "99+" : "\(count)"
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: count > 99 ? 12 : 14, weight: .semibold),
                .foregroundColor: UIColor.white,
            ]
            let size = text.size(withAttributes: attributes)
            text.draw(
                at: CGPoint(x: (36 - size.width) / 2, y: (36 - size.height) / 2),
                withAttributes: attributes
            )
        }
    }
}
