import MapKit
import CoreLocation

/// Nov 29 — Rex's own clustering, replacing MapKit's.
///
/// ## Why this exists
///
/// MapKit clusters by *collision*: you give an annotation view a
/// `clusteringIdentifier` and it merges any two whose frames overlap on
/// screen. The only dial that exposes is how big you claim the frame is, and
/// that dial has now been turned four times —
///
///   * 8 Oct, 40 → 26: "can we change distances for expansion? You have to
///     zoom in too much to separate a 2."
///   * 12 Oct, 26 → 18: "the map is too zoomed in."
///   * 7 Nov, 18 → 12: "they bunch too early."
///   * 18 Nov: "the map still doesn't split pins soon enough!"
///
/// Four rounds on one dial is the diagnosis. It was never a tuning problem.
/// Collision clustering cannot express the rule anybody actually wants —
/// *split these two once they are far enough apart to read as two* — because
/// it can only ask whether two rectangles touch. Worse, MapKit re-runs its
/// decluttering at its own internal zoom steps rather than continuously, so
/// the map would sit there unchanged through most of a pinch and then jump.
/// That is what "doesn't split soon enough" actually felt like: not a radius
/// that was too wide, but an answer that arrived late.
///
/// ## What this does instead
///
/// Two pins belong to the same group while their centres are within
/// `radiusPoints` **on screen**. That is a real, honest distance with a
/// meaning you can hold in your head, and because it is measured in screen
/// points it scales with the zoom for free: 30 points is 19 metres when the
/// map spans a kilometre and 4 metres when it spans a street.
///
/// Two useful properties fall out of measuring it that way:
///
///   * **Clustering depends only on the zoom, never on where you have
///     panned.** Every annotation is clustered, not just the ones on screen,
///     so dragging the map never reshuffles the groups underneath your
///     finger. That alone fixes a lot of what felt unmanageable.
///   * **It updates continuously.** Recomputing is a few thousand dictionary
///     operations, so it can run on every frame of a pinch, and pins visibly
///     come apart as you zoom rather than snapping at thresholds.
enum RexMapClustering {

    /// How close two pins have to be, in screen points, to be drawn as one.
    ///
    /// The balloon is about 36 points wide, so at 30 two pins split while
    /// their artwork still overlaps by a few points. That is deliberate: the
    /// complaint has consistently been that things stay merged too long, and
    /// a map where crowded pins lean on each other reads as a crowded map,
    /// while a map that hides them behind a number reads as a broken one.
    ///
    /// This is now a dial worth turning, because what it means is obvious:
    /// raise it and pins merge sooner, lower it and they come apart sooner,
    /// and nothing else changes.
    /// Dec 8 — 30 to 34, because grouping now means "these would overlap"
    /// rather than "these are near". A group fans out into separate pins
    /// (see GoogleMapView.fan) instead of collapsing into a number, so the
    /// only reason left to group two pins at all is that their discs would
    /// otherwise sit on top of each other — and a disc is 32 points wide.
    static let radiusPoints: CGFloat = 34

    /// One group of pins drawn as a single bubble, or (at `members.count == 1`)
    /// one pin drawn as itself.
    struct Group {
        var members: [RexPlaceAnnotation]
        /// Where the bubble sits: the average of its members. A bubble on the
        /// first member's pin would jump as the membership changed.
        var coordinate: CLLocationCoordinate2D
        /// How far the furthest member is from the first, in metres. What
        /// `didSelect` uses to tell "zoom in and these will separate" from
        /// "these are the same address and no zoom will ever help".
        var spreadMetres: CLLocationDistance

        /// Identity for diffing one pass against the next, so pins that have
        /// not changed are left alone on the map instead of being removed and
        /// re-added, which flickers.
        var key: String {
            members.count == 1
                ? "p:" + members[0].id
                : "c:" + members.map(\.id).sorted().joined(separator: ",")
        }
    }

    /// A cell in the lookup grid. Cells are exactly one radius across, so
    /// every pin within the radius of a seed is in the seed's own cell or one
    /// of the eight around it — which turns the neighbour search from "check
    /// all thousand" into "check the handful nearby".
    private struct Cell: Hashable { let x: Int, y: Int }

    /// Group `annotations` so that no two groups' seeds are within
    /// `radiusMapPoints` of each other.
    ///
    /// `radiusMapPoints` is `radiusPoints` converted into MapKit's projected
    /// coordinate space — see `radiusInMapPoints(for:)`. Working in that space
    /// rather than in metres is what keeps this cheap: it is a flat plane, so
    /// "within r" is one subtraction and one hypot rather than a great-circle
    /// distance per pair.
    ///
    /// The result depends only on the input order and the radius. The input
    /// order is the order places arrive from the feed, which is stable, so the
    /// same zoom always produces the same groups — pins do not rearrange
    /// themselves when nothing has changed.
    static func groups(
        for annotations: [RexPlaceAnnotation],
        radiusMapPoints radius: Double
    ) -> [Group] {
        guard radius > 0, !annotations.isEmpty else {
            return annotations.map {
                Group(members: [$0], coordinate: $0.coordinate, spreadMetres: 0)
            }
        }

        let points = annotations.map { MKMapPoint($0.coordinate) }

        var cells: [Cell: [Int]] = [:]
        cells.reserveCapacity(annotations.count)
        for (index, point) in points.enumerated() {
            let cell = Cell(x: Int(floor(point.x / radius)), y: Int(floor(point.y / radius)))
            cells[cell, default: []].append(index)
        }

        var taken = [Bool](repeating: false, count: annotations.count)
        var result: [Group] = []
        result.reserveCapacity(annotations.count)

        for seed in annotations.indices where !taken[seed] {
            taken[seed] = true
            var members = [seed]

            let origin = points[seed]
            let cx = Int(floor(origin.x / radius))
            let cy = Int(floor(origin.y / radius))
            for dx in -1...1 {
                for dy in -1...1 {
                    guard let bucket = cells[Cell(x: cx + dx, y: cy + dy)] else { continue }
                    for candidate in bucket where !taken[candidate] {
                        let point = points[candidate]
                        if hypot(point.x - origin.x, point.y - origin.y) <= radius {
                            taken[candidate] = true
                            members.append(candidate)
                        }
                    }
                }
            }

            result.append(group(of: members.map { annotations[$0] }))
        }

        return settle(result, radius: radius)
    }

    /// Pull together any two groups whose bubbles ended up on top of each
    /// other.
    ///
    /// The greedy pass above guarantees the *seeds* are at least a radius
    /// apart — every point within a radius of a seed is taken by it, so no
    /// later point can become a seed inside that circle. It guarantees
    /// nothing about the *centroids*, and the centroid is what gets drawn.
    /// Two groups whose seeds sit 32 points apart, each pulling its members
    /// in from the other's side, land their bubbles 20 apart and print over
    /// each other — which is exactly the overlapping "2" on "4" the first
    /// build of this produced.
    ///
    /// Merging is cheap because it works on groups rather than pins, of which
    /// there are far fewer, and it converges fast because each pass can only
    /// reduce the count. Three is a cap rather than a target: in practice the
    /// second pass already finds nothing and breaks out.
    private static func settle(_ groups: [Group], radius: Double) -> [Group] {
        var current = groups
        for _ in 0..<3 {
            guard current.count > 1 else { break }
            let points = current.map { MKMapPoint($0.coordinate) }

            var cells: [Cell: [Int]] = [:]
            for (index, point) in points.enumerated() {
                cells[Cell(x: Int(floor(point.x / radius)), y: Int(floor(point.y / radius))),
                      default: []].append(index)
            }

            var taken = [Bool](repeating: false, count: current.count)
            var merged: [Group] = []
            var didMerge = false

            for seed in current.indices where !taken[seed] {
                taken[seed] = true
                var members = current[seed].members

                let origin = points[seed]
                let cx = Int(floor(origin.x / radius))
                let cy = Int(floor(origin.y / radius))
                for dx in -1...1 {
                    for dy in -1...1 {
                        guard let bucket = cells[Cell(x: cx + dx, y: cy + dy)] else { continue }
                        for candidate in bucket where !taken[candidate] {
                            let point = points[candidate]
                            if hypot(point.x - origin.x, point.y - origin.y) <= radius {
                                taken[candidate] = true
                                members.append(contentsOf: current[candidate].members)
                                didMerge = true
                            }
                        }
                    }
                }

                merged.append(members.count == current[seed].members.count
                              ? current[seed]
                              : group(of: members))
            }

            current = merged
            if !didMerge { break }
        }
        return current
    }

    private static func group(of members: [RexPlaceAnnotation]) -> Group {
        guard members.count > 1 else {
            return Group(members: members, coordinate: members[0].coordinate, spreadMetres: 0)
        }

        // Averaged in projected space rather than in degrees: longitude
        // degrees are not the same width at every latitude, and a trip that
        // crosses a lot of them would otherwise pull the bubble sideways.
        var sumX = 0.0, sumY = 0.0
        for member in members {
            let point = MKMapPoint(member.coordinate)
            sumX += point.x
            sumY += point.y
        }
        let centre = MKMapPoint(x: sumX / Double(members.count), y: sumY / Double(members.count))

        // Measured from the first member, matching what the old
        // Coordinator.spread(of:) reported, so inseparableMetres keeps the
        // meaning it was tuned against.
        let first = CLLocation(
            latitude: members[0].coordinate.latitude,
            longitude: members[0].coordinate.longitude
        )
        var spread: CLLocationDistance = 0
        for member in members.dropFirst() {
            let location = CLLocation(
                latitude: member.coordinate.latitude,
                longitude: member.coordinate.longitude
            )
            spread = max(spread, first.distance(from: location))
        }

        return Group(members: members, coordinate: centre.coordinate, spreadMetres: spread)
    }

    /// `radiusPoints` expressed in projected units, given how many of them one
    /// screen point is worth.
    ///
    /// That ratio is the only thing about the camera any of this depends on.
    /// Notably not the centre: pan all you like and the answer is the same,
    /// which is why panning never re-clusters.
    static func radiusInMapPoints(mapPointsPerScreenPoint: Double) -> Double {
        guard mapPointsPerScreenPoint > 0 else { return 0 }
        return Double(radiusPoints) * mapPointsPerScreenPoint
    }

    /// Dec 6 — the projection is MapKit's, the map underneath it need not be.
    ///
    /// `MKMapPoint` is a plain Web Mercator projection of the globe onto a
    /// square of `MKMapSize.world`, and Google's zoom levels are Mercator too,
    /// so the two agree exactly and the clustering does not care which SDK is
    /// drawing. Keeping one projection for both is what let the whole of this
    /// file survive the move back to Google untouched.
    ///
    /// Google states its zoom against 256-point tiles: at zoom z the world is
    /// 256 · 2^z points across. So one screen point is worth
    /// `world / (256 · 2^z)` projected units, with no dependence on latitude
    /// or on where the camera is pointed.
    static func mapPointsPerScreenPoint(googleZoom zoom: Float) -> Double {
        MKMapSize.world.width / (256 * pow(2, Double(zoom)))
    }

    static func radiusInMapPoints(for mapView: MKMapView) -> Double {
        let width = mapView.bounds.width
        guard width > 0 else { return 0 }
        return radiusInMapPoints(
            mapPointsPerScreenPoint: mapView.visibleMapRect.width / Double(width)
        )
    }
}

/// A group of pins drawn as one numbered bubble.
///
/// Rex's own rather than `MKClusterAnnotation`, which only MapKit can create
/// and only for annotations it clustered itself. Carrying the members and the
/// spread on the annotation means the tap handler has everything it needs
/// without going back to the map to ask.
final class RexClusterAnnotation: NSObject, MKAnnotation {
    let coordinate: CLLocationCoordinate2D
    let members: [RexPlaceAnnotation]
    let spreadMetres: CLLocationDistance
    /// Diffing key, held rather than recomputed — it is read once per pass per
    /// annotation already on the map.
    let key: String

    /// For VoiceOver, which is the only thing that reads it: the bubble draws
    /// its own count and `titleVisibility` hides MapKit's label.
    var title: String? { "\(members.count) places" }

    init(group: RexMapClustering.Group) {
        self.coordinate = group.coordinate
        self.members = group.members
        self.spreadMetres = group.spreadMetres
        self.key = group.key
    }
}
