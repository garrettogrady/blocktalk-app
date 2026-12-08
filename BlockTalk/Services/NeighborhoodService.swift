import Foundation
import CoreLocation

struct NeighborhoodService {
    func fetchAll() async throws -> [Neighborhood] {
        try await supabase.from("neighborhoods")
            .select("id, name, short_code, borough")
            .order("borough")
            .order("name")
            .execute()
            .value
    }

    /// Bundled polygon names that differ from the Supabase neighborhood name by
    /// actual words (casing is already handled by the case-insensitive lookup).
    /// Without this, a user standing there resolves to nothing and gets stuck on
    /// "finding your neighborhood…". Verified list: only "Flatiron District" today.
    static let polygonNameAliases: [String: String] = [
        "Flatiron District": "Flatiron",
    ]

    func findNeighborhood(at coordinate: CLLocationCoordinate2D) async throws -> Neighborhood? {
        // Bundled point-in-polygon: which neighborhood polygon actually contains
        // the GPS coordinate. [PROD-DIFF: PostGIS ST_Contains.]
        let polygons = NeighborhoodPolygonLoader.load()
        guard let match = polygons.first(where: { $0.contains(coordinate) }) else { return nil }
        // Look up the real neighborhood from Supabase so the ID matches posts,
        // translating any polygon→DB name difference first.
        let name = Self.polygonNameAliases[match.name] ?? match.name
        return try await fetchByName(name)
    }

    /// The Supabase name for a neighborhood as the app's own lists spell it.
    /// The picker and the bundled outlines say "Flatiron District"; the table
    /// says "Flatiron". Every lookup by name goes through this, so no caller
    /// can forget the translation (sign-up did, and Flatiron could not be chosen).
    static func databaseName(for name: String) -> String {
        polygonNameAliases.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value ?? name
    }

    /// One comparison key for a neighborhood name, however it is spelled: the
    /// database name, lowercased. "Flatiron District" and "Flatiron" share a key,
    /// and so do "Nolita" and "NoLita". Compare keys, never raw names, whenever
    /// a name from the app's own lists meets a name from the database.
    static func key(_ name: String) -> String {
        databaseName(for: name).lowercased()
    }

    static func sameNeighborhood(_ a: String, _ b: String) -> Bool {
        key(a) == key(b)
    }

    func fetchByName(_ name: String) async throws -> Neighborhood? {
        let name = Self.databaseName(for: name)
        // Case-INSENSITIVE match: the bundled polygon names and the Supabase table
        // names differ in casing for some neighborhoods (e.g. polygon "Nolita" vs
        // table "NoLita"). A case-sensitive .eq returned zero rows, so the neighborhood
        // never resolved and the app got stuck on "finding your neighborhood…".
        // ilike with no % / _ wildcards is a full-string, case-insensitive equality.
        let results: [Neighborhood] = try await supabase.from("neighborhoods")
            .select("id, name, short_code, borough")
            .ilike("name", value: name)
            .limit(1)
            .execute()
            .value
        return results.first
    }

    func fetchPolygon(neighborhoodId: UUID) async throws -> [[CLLocationCoordinate2D]] {
        // Fetch GeoJSON representation of the polygon
        struct GeoResult: Decodable {
            let geojson: String
        }

        let result: [GeoResult] = try await supabase.rpc(
            "neighborhood_geojson",
            params: ["nid": neighborhoodId.uuidString]
        ).execute().value

        guard let first = result.first else { return [] }
        return GeoJSONParser.parseCoordinates(from: first.geojson)
    }
}
