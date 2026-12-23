import CoreGraphics
import Foundation

/// Where the small view (normally the monitor) sits. An app preference, never part of the scene file.
public struct MonitorDock: Codable, Equatable, Sendable {
    public enum Corner: String, Codable, Sendable {
        case topLeft, topRight, bottomLeft, bottomRight
        /// The corner of an area nearest to a panel centre.
        public static func nearest(_ centre: CGPoint, in area: CGSize) -> Corner {
            let left = centre.x < area.width / 2
            return centre.y < area.height / 2 ? (left ? .topLeft : .topRight) : (left ? .bottomLeft : .bottomRight)
        }
    }
    public enum Size: String, Codable, CaseIterable, Sendable {
        case s = "S", m = "M", l = "L"
        public var width: Double { self == .s ? 288 : self == .m ? 400 : 560 }
    }
    public var floating = false
    public var hidden = false
    public var corner = Corner.topRight
    public var size = Size.m
    public init() {}
}

/// Frames inside the centre column: large view on top, bottom dock under it, timeline under that.
public struct DockLayout: Equatable, Sendable {
    public static let dockHeight = 252.0, timelineHeight = 60.0, header = 30.0

    public let main, slot, sheet, scope: CGRect

    public init(_ size: CGSize, slotShown: Bool, dock: Double = Self.dockHeight, timeline: Double = Self.timelineHeight) {
        let w = size.width, h = max(0, size.height - dock - timeline)
        let slotW = slotShown ? min(max(w * 0.3, 240), 390) : 0
        let scopeW = w < 720 ? 200.0 : 224
        main = CGRect(x: 0, y: 0, width: w, height: h)
        slot = CGRect(x: 0, y: h, width: slotW, height: dock)
        sheet = CGRect(x: slotW, y: h, width: max(0, w - slotW - scopeW), height: dock)
        scope = CGRect(x: w - scopeW, y: h, width: scopeW, height: dock)
    }

    /// The floating panel parked in a corner of the large view, shrunk to fit. Insets clear the view controls and hint line.
    public func floating(_ size: MonitorDock.Size, corner: MonitorDock.Corner, aspect: Double) -> CGRect {
        let gap = 12.0, top = 48.0, bottom = 34.0, a = max(aspect, 0.1)
        let room = max(0, main.height - top - bottom - Self.header)
        let w = max(0, min(size.width, main.width - 2 * gap, room * a))
        let h = w / a + Self.header
        let left = corner == .topLeft || corner == .bottomLeft, up = corner == .topLeft || corner == .topRight
        return CGRect(x: left ? gap : main.width - w - gap, y: up ? top : main.height - h - bottom, width: w, height: h)
    }
}

/// Luminance waveform: one column per image column, row 0 = white.
public enum Waveform {
    /// `rgba` is display-encoded 8-bit, row-major. Returns `width * levels` counts, row-major.
    public static func bins(rgba: [UInt8], width: Int, height: Int, levels: Int) -> [Int] {
        guard width > 0, height > 0, levels > 1, rgba.count >= width * height * 4 else { return [] }
        var out = [Int](repeating: 0, count: width * levels)
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                // Rec. 709 weights in integers, 0...2_550_000
                let luma = 2126 * Int(rgba[i]) + 7152 * Int(rgba[i + 1]) + 722 * Int(rgba[i + 2])
                let level = (luma * (levels - 1) + 1_275_000) / 2_550_000
                out[(levels - 1 - level) * width + x] += 1
            }
        }
        return out
    }
}
