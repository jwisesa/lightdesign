import CoreGraphics
import Foundation
import Testing
@testable import SetLightCore

@Test func panelSnapsToNearestCorner() {
    let area = CGSize(width: 1000, height: 600)
    #expect(MonitorDock.Corner.nearest(CGPoint(x: 10, y: 10), in: area) == .topLeft)
    #expect(MonitorDock.Corner.nearest(CGPoint(x: 900, y: 100), in: area) == .topRight)
    #expect(MonitorDock.Corner.nearest(CGPoint(x: 499, y: 301), in: area) == .bottomLeft)
    #expect(MonitorDock.Corner.nearest(CGPoint(x: 501, y: 599), in: area) == .bottomRight)
}

@Test func floatingPanelStaysInsideTheLargeView() {
    for size in [CGSize(width: 600, height: 560), CGSize(width: 1290, height: 1048)] {
        let l = DockLayout(size, slotShown: true)
        #expect(l.slot.width + l.sheet.width + l.scope.width == size.width)
        for s in MonitorDock.Size.allCases {
            for c in [MonitorDock.Corner.topLeft, .topRight, .bottomLeft, .bottomRight] {
                let r = l.floating(s, corner: c, aspect: 1.5)
                #expect(l.main.contains(r))
            }
        }
    }
}

@Test func waveformBinsByColumnAndLevel() {
    // 2x2: left column black and white, right column mid grey twice
    let px: [UInt8] = [0, 0, 0, 255, 128, 128, 128, 255,
                       255, 255, 255, 255, 128, 128, 128, 255]
    let b = Waveform.bins(rgba: px, width: 2, height: 2, levels: 3)
    #expect(b == [1, 0,   // white
                  0, 2,   // middle
                  1, 0])  // black
    #expect(Waveform.bins(rgba: [], width: 2, height: 2, levels: 3).isEmpty)
}
