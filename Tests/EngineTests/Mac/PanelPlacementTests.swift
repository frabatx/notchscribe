import EngineMac
import Foundation
import Testing

@Suite struct PanelPlacementTests {
    private let size = CGSize(width: 500, height: 559)
    private let laptop = CGRect(x: 0, y: 0, width: 1512, height: 982)
    private let external = CGRect(x: -214, y: 982, width: 2560, height: 1440)
    private let visible = CGRect(x: 0, y: 56, width: 1512, height: 893)

    @Test func clickWinsOverAnIconReportedOnTheOtherDisplay() {
        let frame = PanelPlacement.frame(
            size: size, screen: laptop, visible: visible, menuHeight: 33,
            icon: CGRect(x: 1840, y: 2398, width: 24, height: 24), click: CGPoint(x: 1040, y: 965))
        #expect(visible.contains(frame))
        #expect(frame.midX == 1040)
        #expect(frame.maxY == visible.maxY - 4)
    }

    @Test func fullScreenReservesTheTemporaryMenuBarAndClampsTheRightEdge() {
        let frame = PanelPlacement.frame(
            size: size, screen: external, visible: external, menuHeight: 24,
            icon: CGRect(x: 1060, y: 949, width: 30, height: 33), click: CGPoint(x: 2330, y: 2410))
        #expect(external.contains(frame))
        #expect(frame.maxX == external.maxX - 8)
        #expect(frame.maxY == external.maxY - 28)
    }

    @Test func automaticOpeningUsesTheIconOrTheRightCorner() {
        let icon = CGRect(x: 1000, y: 949, width: 30, height: 33)
        let normal = PanelPlacement.frame(
            size: size, screen: laptop, visible: visible, menuHeight: 33, icon: icon, click: nil)
        #expect(normal.midX == icon.midX)
        let hidden = PanelPlacement.frame(
            size: size, screen: laptop, visible: visible, menuHeight: 33, icon: nil, click: nil)
        #expect(hidden.maxX == visible.maxX - 8)
        #expect(visible.contains(hidden))
    }
}
