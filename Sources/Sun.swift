import CoreLocation
import Foundation

struct Place: Codable, Equatable {
    var name: String
    var latitude: Double
    var longitude: Double
}

/// Today's sunrise and sunset, in minutes after local midnight.
struct SunTimes: Equatable {
    var sunrise: Int
    var sunset: Int
    /// Used when no location is set (or at polar latitudes where the sun doesn't rise or set).
    static let fallback = SunTimes(sunrise: 7 * 60, sunset: 18 * 60)
}

enum Sun {
    /// NOAA-style sunrise equation (accurate to about a minute at normal latitudes).
    static func times(on date: Date, latitude: Double, longitude: Double) -> SunTimes? {
        let rad = Double.pi / 180
        let cal = Calendar.current
        guard let noon = cal.date(bySettingHour: 12, minute: 0, second: 0, of: date) else { return nil }
        let julianDay = noon.timeIntervalSince1970 / 86400 + 2440587.5
        let n = (julianDay - 2451545.0 + 0.0008).rounded()
        let jStar = n - longitude / 360
        let m = (357.5291 + 0.98560028 * jStar).truncatingRemainder(dividingBy: 360)
        let c = 1.9148 * sin(m * rad) + 0.02 * sin(2 * m * rad) + 0.0003 * sin(3 * m * rad)
        let lambda = (m + c + 180 + 102.9372).truncatingRemainder(dividingBy: 360)
        let transit = 2451545.0 + jStar + 0.0053 * sin(m * rad) - 0.0069 * sin(2 * lambda * rad)
        let decl = asin(sin(lambda * rad) * sin(23.4397 * rad))
        let cosW = (sin(-0.833 * rad) - sin(latitude * rad) * sin(decl)) / (cos(latitude * rad) * cos(decl))
        guard cosW > -1, cosW < 1 else { return nil }   // midnight sun or polar night
        let w = acos(cosW) / rad
        func minuteOfDay(_ j: Double) -> Int {
            let d = Date(timeIntervalSince1970: (j - 2440587.5) * 86400)
            let comp = cal.dateComponents([.hour, .minute, .second], from: d)
            return comp.hour! * 60 + comp.minute! + (comp.second! >= 30 ? 1 : 0)
        }
        return SunTimes(sunrise: minuteOfDay(transit - w / 360), sunset: minuteOfDay(transit + w / 360))
    }

    /// Look up a city / ZIP / address with Apple's geocoder (only when the user asks).
    @MainActor
    static func lookUp(_ query: String) async -> Place? {
        let geocoder = CLGeocoder()
        guard let marks = try? await geocoder.geocodeAddressString(query), let mark = marks.first,
              let loc = mark.location else { return nil }
        let name = [mark.locality, mark.administrativeArea].compactMap { $0 }.joined(separator: ", ")
        return Place(name: name.isEmpty ? query : name,
                     latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude)
    }
}
