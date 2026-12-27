import Foundation

/// Rectangles whose areas are in proportion to sizes, as square as they can be: the storage map.
public enum Treemap {
    public struct Tile: Equatable, Sendable {
        /// The position of its size in the list that was given.
        public let index: Int
        public let x, y, width, height: Double
        public init(index: Int, x: Double, y: Double, width: Double, height: Double) {
            self.index = index; self.x = x; self.y = y; self.width = width; self.height = height
        }
    }

    /// The largest first, from the top left corner. Sizes of zero or less get no tile.
    public static func layout(_ sizes: [Int64], width: Double, height: Double) -> [Tile] {
        let order = sizes.indices.filter { sizes[$0] > 0 }.sorted { (sizes[$0], $1) > (sizes[$1], $0) }
        let total = order.reduce(0.0) { $0 + Double(sizes[$1]) }
        guard total > 0, width > 0, height > 0 else { return [] }
        let scale = width * height / total
        let areas = order.map { Double(sizes[$0]) * scale }
        var out: [Tile] = [], x = 0.0, y = 0.0, w = width, h = height, i = 0
        while i < areas.count {
            let side = min(w, h)
            var row: [Double] = [], sum = 0.0, best = Double.infinity
            // Adds to the row for as long as its worst rectangle gets closer to a square.
            for area in areas[i...] {
                let next = sum + area, largest = max(row.max() ?? 0, area), smallest = min(row.min() ?? area, area)
                let across: Double = side * side, along: Double = next * next
                let worst = max(across * largest / along, along / (across * smallest))
                if worst > best { break }
                best = worst; sum = next; row.append(area)
            }
            let thickness = sum / side
            var along = 0.0
            for (k, area) in row.enumerated() {
                let length = area / thickness
                out.append(w >= h ? Tile(index: order[i + k], x: x, y: y + along, width: thickness, height: length)
                                  : Tile(index: order[i + k], x: x + along, y: y, width: length, height: thickness))
                along += length
            }
            if w >= h { x += thickness; w -= thickness } else { y += thickness; h -= thickness }
            i += row.count
        }
        return out
    }
}
