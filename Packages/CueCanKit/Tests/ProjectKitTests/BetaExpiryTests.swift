// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation
import Testing
@testable import ProjectKit

@Suite struct BetaExpiryTests {
    private func utc(_ text: String) throws -> Date {
        try Date(text, strategy: .iso8601)
    }

    @Test func endsThirtyDaysAfterTheBuild() throws {
        let expiry = try #require(BetaExpiry(builtOn: "2026-11-15"))
        #expect(BetaExpiry.days == 30)
        #expect(expiry.ends == (try utc("2026-12-15T00:00:00Z")))
        #expect(!expiry.hasEnded(at: try utc("2026-11-15T12:00:00Z")))
        #expect(!expiry.hasEnded(at: try utc("2026-12-14T23:59:59Z")))
        #expect(expiry.hasEnded(at: try utc("2026-12-15T00:00:00Z")))
        #expect(expiry.hasEnded(at: try utc("2028-01-01T00:00:00Z")))
    }

    @Test(arguments: [nil, "", "  ", "$(CUECAN_BUILT_ON)", "yesterday", "2026-13-40"] as [String?])
    func aBuildWithNoDayNeverEnds(builtOn: String?) {
        #expect(BetaExpiry(builtOn: builtOn) == nil)
    }

    @Test func ignoresSpacesAroundTheDay() {
        #expect(BetaExpiry(builtOn: " 2026-11-15 ") == BetaExpiry(builtOn: "2026-11-15"))
    }

    @Test func aProcessOutsideCueCanHasNoEnd() {
        // Whatever holds the test runner carries no build day, the same as `swift run cuecan`.
        #expect(BetaExpiry.ofEnclosingApp == nil)
    }
}
