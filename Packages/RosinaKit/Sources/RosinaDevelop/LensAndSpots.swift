import Foundation

/// Manual lens corrections. Rosina has no lens-profile database, so these are
/// set by eye rather than looked up for the lens.
public enum LensMath {
    /// Radial distortion coefficient `k` for a slider value (-100...100).
    /// Output at normalised radius r (1 = half the diagonal) samples the
    /// photograph at r × (1 + k r²). Positive slider values remove barrel
    /// distortion (k < 0); negative values remove pincushion distortion.
    public static func distortionCoefficient(_ slider: Double) -> Double {
        -min(max(slider, -100), 100) / 100 * 0.2
    }

    /// Where an output point samples the photograph, in normalised coordinates
    /// centred on the frame (0, 0) with radius measured to the corner.
    public static func sourcePoint(x: Double, y: Double, k: Double) -> (x: Double, y: Double) {
        let factor = 1 + k * (x * x + y * y)
        return (x * factor, y * factor)
    }

    /// Enlargement that keeps the corners inside the photograph when the
    /// correction would otherwise pull empty space into them (k > 0).
    public static func fillScale(k: Double) -> Double {
        k > 0 ? 1 / (1 + k) : 1
    }

    /// Scale applied to the red or blue channel about the centre to remove
    /// colour fringes, for a slider value (-100...100).
    public static func fringeScale(_ slider: Double) -> Double {
        1 + min(max(slider, -100), 100) / 100 * 0.004
    }

    public static func isIdentity(_ settings: EditSettings) -> Bool {
        settings[.lensDistortion] == 0 && settings[.lensVignetting] == 0
            && settings[.fringeRedCyan] == 0 && settings[.fringeBlueYellow] == 0
    }
}

/// A spot removed by copying from elsewhere in the photograph. Coordinates
/// are normalised to the photograph before rotation and cropping (origin top-left).
public struct Spot: Codable, Equatable, Identifiable, Sendable {
    public enum Mode: String, Codable, CaseIterable, Sendable {
        /// Takes texture from the source but matches the colour and tone around the spot.
        case heal
        /// Copies the source exactly.
        case clone
        public var displayName: String { self == .heal ? "Heal" : "Clone" }
    }

    public var id: UUID
    public var mode: Mode
    public var x: Double
    public var y: Double
    /// Radius as a fraction of the photograph's longest edge.
    public var radius: Double
    public var sourceX: Double
    public var sourceY: Double
    /// Softness of the edge, 0...1.
    public var feather: Double
    public var opacity: Double

    public init(mode: Mode = .heal, x: Double, y: Double, radius: Double, sourceX: Double, sourceY: Double,
                feather: Double = 0.5, opacity: Double = 1, id: UUID = UUID()) {
        self.id = id
        self.mode = mode
        self.x = x
        self.y = y
        self.radius = radius
        self.sourceX = sourceX
        self.sourceY = sourceY
        self.feather = feather
        self.opacity = opacity
    }

    /// A spot at a point, with a nearby source that lies wholly inside the
    /// photograph and does not overlap the spot. `aspect` is width ÷ height.
    public static func at(x: Double, y: Double, radius: Double, aspect: Double, mode: Mode = .heal) -> Spot {
        let r = min(max(radius, 0.001), 0.25)
        // Radius in normalised units of each axis.
        let rx = aspect >= 1 ? r : r * aspect
        let ry = aspect >= 1 ? r * aspect : r
        let distance = 2.5
        let directions: [(Double, Double)] = [(1, 0), (-1, 0), (0, 1), (0, -1), (0.7, 0.7), (-0.7, 0.7), (0.7, -0.7), (-0.7, -0.7)]
        for (dx, dy) in directions {
            let sx = x + dx * rx * distance, sy = y + dy * ry * distance
            if sx - rx >= 0, sx + rx <= 1, sy - ry >= 0, sy + ry <= 1 {
                return Spot(mode: mode, x: x, y: y, radius: r, sourceX: sx, sourceY: sy)
            }
        }
        // A spot too big for any direction: use the farthest-away point in the frame.
        return Spot(mode: mode, x: x, y: y, radius: r, sourceX: x < 0.5 ? 1 - rx : rx, sourceY: y < 0.5 ? 1 - ry : ry)
    }
}
