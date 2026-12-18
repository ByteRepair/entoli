import Foundation

/// A moment as the Pigeon contracts carry it: milliseconds since 1970.
extension Date {
  init(ms: Int64) { self.init(timeIntervalSince1970: Double(ms) / 1000) }

  var ms: Int64 { Int64((timeIntervalSince1970 * 1000).rounded()) }
}
