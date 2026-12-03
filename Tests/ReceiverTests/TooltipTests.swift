import AppKit
import Testing
@testable import Receiver

struct TooltipPlacementTests {
    let screen = NSRect(x: 0, y: 0, width: 1512, height: 944)  // visible frame below the menu bar
    let bubble = NSSize(width: 120, height: 44)                  // includes 10pt margin each side

    @Test func sitsCentredAboveTheControl() {
        let target = NSRect(x: 700, y: 400, width: 30, height: 30)
        let o = TooltipPanel.origin(for: target, size: bubble, visible: screen, margin: 10)
        #expect(o.x == CGFloat(655))
        #expect(o.y == CGFloat(424))
    }

    @Test func flipsBelowWhenItWouldLeaveTheTopOfTheScreen() {
        let target = NSRect(x: 700, y: 920, width: 24, height: 20)  // header button just under the menu bar
        let o = TooltipPanel.origin(for: target, size: bubble, visible: screen, margin: 10)
        #expect(o.y + bubble.height <= target.minY + 10)
    }

    @Test func extendsPastThePopoverButStaysOnScreen() {
        // Control at the far right edge of the screen: bubble shifts left to stay visible.
        let right = TooltipPanel.origin(for: NSRect(x: 1500, y: 400, width: 10, height: 10),
                                        size: bubble, visible: screen, margin: 10)
        #expect(right.x == screen.maxX - bubble.width)
        let left = TooltipPanel.origin(for: NSRect(x: 2, y: 400, width: 10, height: 10),
                                       size: bubble, visible: screen, margin: 10)
        #expect(left.x == screen.minX)
    }

    @Test func styleSettingNamesAreStable() {
        // Persisted in UserDefaults; renaming a case would reset users' choice.
        #expect(TooltipStyle.allCases.map(\.rawValue) == ["system", "styled", "off"])
    }
}
