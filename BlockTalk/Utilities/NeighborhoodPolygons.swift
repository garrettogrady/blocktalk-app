import CoreLocation
import MapKit

/// Lightweight polygon data parsed from neighborhood-polygons.json
struct NeighborhoodPolygon: Identifiable {
    let id = UUID()
    let name: String
    let rings: [[CLLocationCoordinate2D]]

    /// All rings as MKPolygon objects for MapKit rendering
    var mkPolygons: [MKPolygon] {
        rings.map { MKPolygon(coordinates: $0, count: $0.count) }
    }

    /// Label centroid — average of ALL points across ALL rings (matches Expo's
    /// centroidOf). Averaging only the first ring put the label on a tiny
    /// detached piece (LES's label drifted toward the river/Brooklyn).
    var center: CLLocationCoordinate2D {
        var lat = 0.0, lng = 0.0, n = 0
        for ring in rings {
            for p in ring { lat += p.latitude; lng += p.longitude; n += 1 }
        }
        guard n > 0 else { return CLLocationCoordinate2D(latitude: 40.7128, longitude: -74.0060) }
        return CLLocationCoordinate2D(latitude: lat / Double(n), longitude: lng / Double(n))
    }

    /// Ray-casting point-in-polygon over any ring (used for the pin-drop geofence)
    func contains(_ coord: CLLocationCoordinate2D) -> Bool {
        rings.contains { Self.pointInRing(coord, $0) }
    }

    /// How far a neighborhood boundary may be overshot and still count as "here".
    /// About one long block. Street corners sit exactly on these lines and GPS
    /// wanders 10 to 30 m, so a zero-tolerance fence blocked people standing on
    /// their own corner. Mirrored server-side in create_pin (00028).
    static let graceMeters: CLLocationDistance = 150

    /// Inside the polygon, or within `graceMeters` of its edge.
    func containsWithGrace(_ coord: CLLocationCoordinate2D, meters: CLLocationDistance = graceMeters) -> Bool {
        contains(coord) || distanceToEdge(coord) <= meters
    }

    /// A map region covering the whole polygon, padded by `paddingMeters` on
    /// every side. Used to scope a place search to "this neighborhood".
    func boundingRegion(paddingMeters: CLLocationDistance = 0) -> MKCoordinateRegion {
        var minLat = 90.0, maxLat = -90.0, minLng = 180.0, maxLng = -180.0
        for ring in rings {
            for p in ring {
                minLat = min(minLat, p.latitude);  maxLat = max(maxLat, p.latitude)
                minLng = min(minLng, p.longitude); maxLng = max(maxLng, p.longitude)
            }
        }
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLng + maxLng) / 2)
        let padLat = paddingMeters / 111_000
        let padLng = paddingMeters / (111_000 * cos(center.latitude * .pi / 180))
        return MKCoordinateRegion(
            center: center,
            span: MKCoordinateSpan(latitudeDelta: (maxLat - minLat) + 2 * padLat,
                                   longitudeDelta: (maxLng - minLng) + 2 * padLng))
    }

    /// The bundled polygon for a Supabase neighborhood name, translating the
    /// few names that differ ("Flatiron" is "Flatiron District" in the bundle).
    static func named(_ dbName: String, in polygons: [NeighborhoodPolygon]) -> NeighborhoodPolygon? {
        if let exact = polygons.first(where: { $0.name.caseInsensitiveCompare(dbName) == .orderedSame }) {
            return exact
        }
        let aliased = NeighborhoodService.polygonNameAliases.first { $0.value.caseInsensitiveCompare(dbName) == .orderedSame }?.key
        return aliased.flatMap { a in polygons.first { $0.name == a } }
    }

    /// Shortest distance from a point to any edge of any ring, in meters.
    func distanceToEdge(_ p: CLLocationCoordinate2D) -> CLLocationDistance {
        // Flatten to a local plane: scale longitude by cos(lat) so degrees are
        // roughly isotropic, project onto each segment, measure the real distance.
        let k = cos(p.latitude * .pi / 180)
        var best = CLLocationDistance.greatestFiniteMagnitude
        let here = CLLocation(latitude: p.latitude, longitude: p.longitude)
        for ring in rings where ring.count > 1 {
            for i in 0..<ring.count {
                let a = ring[i], b = ring[(i + 1) % ring.count]
                let ax = a.longitude * k, ay = a.latitude
                let bx = b.longitude * k, by = b.latitude
                let px = p.longitude * k, py = p.latitude
                let dx = bx - ax, dy = by - ay
                let len2 = dx * dx + dy * dy
                let t = len2 == 0 ? 0 : max(0, min(1, ((px - ax) * dx + (py - ay) * dy) / len2))
                let q = CLLocation(latitude: ay + t * dy, longitude: (ax + t * dx) / k)
                best = min(best, here.distance(from: q))
            }
        }
        return best
    }

    static func pointInRing(_ p: CLLocationCoordinate2D, _ ring: [CLLocationCoordinate2D]) -> Bool {
        guard ring.count > 2 else { return false }
        var inside = false
        var j = ring.count - 1
        for i in 0..<ring.count {
            let (xi, yi) = (ring[i].longitude, ring[i].latitude)
            let (xj, yj) = (ring[j].longitude, ring[j].latitude)
            if ((yi > p.latitude) != (yj > p.latitude)) &&
                (p.longitude < (xj - xi) * (p.latitude - yi) / (yj - yi) + xi) {
                inside.toggle()
            }
            j = i
        }
        return inside
    }
}

enum NeighborhoodPolygonLoader {
    private static var cache: [NeighborhoodPolygon]?

    /// Load all neighborhood polygons from the bundled JSON — parsed once, then cached
    /// (so it never re-parses, and never runs on the app-launch critical path).
    static func load() -> [NeighborhoodPolygon] {
        if let cache { return cache }
        let result = parse()
        cache = result
        return result
    }

    private static func parse() -> [NeighborhoodPolygon] {
        guard let url = Bundle.main.url(forResource: "neighborhood-polygons", withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            print("Failed to load neighborhood-polygons.json")
            return []
        }

        // Parse the compact JSON: [{"name":"...","rings":[[[lng,lat],...],...]}]
        guard let entries = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            print("Failed to parse neighborhood-polygons.json")
            return []
        }

        return entries.compactMap { entry -> NeighborhoodPolygon? in
            guard let name = entry["name"] as? String,
                  let ringsData = entry["rings"] as? [[[Double]]] else {
                return nil
            }

            let rings: [[CLLocationCoordinate2D]] = ringsData.map { ring in
                ring.map { point in
                    // JSON is [lng, lat] (GeoJSON convention)
                    CLLocationCoordinate2D(latitude: point[1], longitude: point[0])
                }
            }

            // Drop tiny detached slivers (NTA artifacts) — keep the main shape
            // + any genuinely large secondary part. Otherwise LES etc. render a
            // confusing disconnected fragment near the waterfront.
            let maxCount = rings.map(\.count).max() ?? 0
            let threshold = max(4, Int(Double(maxCount) * 0.3))
            let kept = rings.filter { $0.count >= threshold }

            guard !kept.isEmpty else { return nil }
            return NeighborhoodPolygon(name: name, rings: kept)
        }
    }
}

/// "Not sure? Locate me" in onboarding: which neighborhood a coordinate is in,
/// plus any others close enough that the person might count themselves there.
enum HomeLocator {
    /// How close to another neighborhood's edge counts as "on the border".
    /// About half a short block. Covers indoor GPS error and people who live
    /// on a boundary street, without asking everyone to choose.
    static let borderMeters: CLLocationDistance = 40
    /// At most this many next-door neighborhoods are offered.
    static let maxNeighbors = 3

    struct Match: Equatable {
        let name: String
        /// True for the neighborhood the coordinate is actually inside.
        let isHere: Bool
        let meters: CLLocationDistance
    }

    /// The neighborhood containing `coord` first (if any), then others within
    /// `borderMeters` of it, nearest first. Empty means it could not be placed:
    /// outside the five boroughs, or over water and not near any edge.
    static func matches(at coord: CLLocationCoordinate2D,
                        in polygons: [NeighborhoodPolygon],
                        borderMeters: CLLocationDistance = borderMeters) -> [Match] {
        var here: Match?
        var near: [Match] = []
        for polygon in polygons {
            if here == nil, polygon.contains(coord) {
                here = Match(name: polygon.name, isHere: true, meters: 0)
                continue
            }
            // Cheap reject before the exact edge distance.
            let box = polygon.boundingRegion(paddingMeters: borderMeters)
            guard abs(coord.latitude - box.center.latitude) <= box.span.latitudeDelta / 2,
                  abs(coord.longitude - box.center.longitude) <= box.span.longitudeDelta / 2 else { continue }
            let d = polygon.distanceToEdge(coord)
            if d <= borderMeters { near.append(Match(name: polygon.name, isHere: false, meters: d)) }
        }
        near.sort { $0.meters < $1.meters }
        return (here.map { [$0] } ?? []) + Array(near.prefix(maxNeighbors))
    }

    /// The pickable neighborhood for a polygon name, from the same local
    /// directory the neighborhood list uses. Its real database ID is resolved
    /// by name when the profile is created, exactly as for a pick from the list.
    static func neighborhood(for polygonName: String) -> Neighborhood? {
        NeighborhoodDirectory.all
            .first { $0.name.caseInsensitiveCompare(polygonName) == .orderedSame }
            .map { Neighborhood(id: UUID(), name: $0.name, shortCode: $0.shortCode, borough: $0.borough) }
    }
}

/// Picks the neighborhood outlines worth drawing for the part of the map that
/// is on screen. The map used to draw all 267 outlines at all times, including
/// boroughs nowhere near the screen. This keeps the ones whose bounding box
/// touches the visible region plus a margin, so panning does not reveal a gap.
struct PolygonCuller {
    private struct Box {
        let minLat: Double, maxLat: Double, minLng: Double, maxLng: Double
    }

    private let polygons: [NeighborhoodPolygon]
    private let boxes: [Box]

    /// Extra area kept on every side, as a fraction of the visible span.
    static let margin = 0.5

    init(_ polygons: [NeighborhoodPolygon]) {
        self.polygons = polygons
        self.boxes = polygons.map { polygon in
            var minLat = 90.0, maxLat = -90.0, minLng = 180.0, maxLng = -180.0
            for ring in polygon.rings {
                for p in ring {
                    minLat = min(minLat, p.latitude);  maxLat = max(maxLat, p.latitude)
                    minLng = min(minLng, p.longitude); maxLng = max(maxLng, p.longitude)
                }
            }
            return Box(minLat: minLat, maxLat: maxLat, minLng: minLng, maxLng: maxLng)
        }
    }

    /// Outlines that overlap `region` grown by `margin` on every side, in the
    /// original order.
    func visible(in region: MKCoordinateRegion, margin: Double = PolygonCuller.margin) -> [NeighborhoodPolygon] {
        let halfLat = region.span.latitudeDelta * (0.5 + margin)
        let halfLng = region.span.longitudeDelta * (0.5 + margin)
        let south = region.center.latitude - halfLat, north = region.center.latitude + halfLat
        let west = region.center.longitude - halfLng, east = region.center.longitude + halfLng
        var result: [NeighborhoodPolygon] = []
        for (i, box) in boxes.enumerated()
        where box.maxLat >= south && box.minLat <= north && box.maxLng >= west && box.minLng <= east {
            result.append(polygons[i])
        }
        return result
    }
}
