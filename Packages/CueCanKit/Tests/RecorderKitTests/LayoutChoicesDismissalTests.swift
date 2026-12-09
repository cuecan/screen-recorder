// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import CoreGraphics
import Testing
@testable import RecorderKit

@Suite struct LayoutChoicesDismissalTests {
    private let well = CGRect(x: 8, y: 40, width: 600, height: 300)
    private let button = CGRect(x: 300, y: 350, width: 160, height: 54)

    @Test func aClickInTheChoicesLeavesThemOpen() {
        #expect(!LayoutChoicesDismissal.closes(clickAt: CGPoint(x: 200, y: 200), well: well, layoutButton: button))
    }

    @Test func aClickElsewhereInTheElementClosesThem() {
        #expect(LayoutChoicesDismissal.closes(clickAt: CGPoint(x: 100, y: 20), well: well, layoutButton: button))
        #expect(LayoutChoicesDismissal.closes(clickAt: CGPoint(x: 100, y: 370), well: well, layoutButton: button))
    }

    @Test func theLayoutButtonClosesThemItself() {
        #expect(!LayoutChoicesDismissal.closes(clickAt: CGPoint(x: 320, y: 370), well: well, layoutButton: button))
    }

    @Test func nothingClosesBeforeTheWellIsMeasured() {
        #expect(!LayoutChoicesDismissal.closes(clickAt: CGPoint(x: 100, y: 20), well: nil, layoutButton: button))
    }
}
