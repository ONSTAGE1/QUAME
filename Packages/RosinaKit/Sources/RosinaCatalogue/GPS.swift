import Foundation

/// Converts EXIF GPS values (unsigned degrees plus N/S, E/W references) to
/// signed latitude and longitude.
public enum GPS {
    public static func coordinate(latitude: Double?, latitudeRef: String?, longitude: Double?, longitudeRef: String?)
        -> (latitude: Double, longitude: Double)? {
        guard let latitude, let longitude, latitude.isFinite, longitude.isFinite else { return nil }
        let lat = abs(latitude) * ((latitudeRef?.uppercased().hasPrefix("S") ?? false) ? -1 : 1)
        let lon = abs(longitude) * ((longitudeRef?.uppercased().hasPrefix("W") ?? false) ? -1 : 1)
        guard (-90...90).contains(lat), (-180...180).contains(lon) else { return nil }
        // 0,0 is almost always a camera that had no fix.
        if lat == 0 && lon == 0 { return nil }
        return (lat, lon)
    }
}
