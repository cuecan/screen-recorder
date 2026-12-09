// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation
import Testing
@testable import ProjectKit

struct TimelineScrollTests {
    typealias Event = TimelineScrollRouting.Event

    @Test func optionOrControlZoomsAndCommandMovesSideways() {
        var routing = TimelineScrollRouting()
        #expect(routing.route(Event(keys: [.option], deltaY: 12)) == .zoom(12))
        #expect(routing.route(Event(keys: [.control], deltaY: -5)) == .zoom(-5))
        #expect(routing.route(Event(keys: [.command], deltaY: 7)) == .pan(7))
        #expect(routing.route(Event(keys: [.command], deltaX: -30, deltaY: 4)) == .pan(-30))
    }

    @Test func aWheelThatClicksMovesTheTimelineSidewaysWithNoKey() {
        var routing = TimelineScrollRouting()
        #expect(routing.route(Event(keys: [], deltaY: 2, isPrecise: false)) == .pan(2 * TimelineScrollRouting.panPointsPerLine))
        // One that tilts sideways, and Shift with the wheel, already scroll the scroll view.
        #expect(routing.route(Event(keys: [], deltaX: 2, isPrecise: false)) == .pass)
        #expect(routing.route(Event(keys: [.shift], deltaY: 2, isPrecise: false)) == .pass)
    }

    @Test func pinchingZoomsByTheShareReportedAndStaysInRange() {
        #expect(TimelineZoom.magnified(40, by: 0.25) == 50)
        #expect(TimelineZoom.magnified(40, by: -0.5) == 20)
        #expect(TimelineZoom.magnified(40, by: -1) == 40)
        #expect(TimelineZoom.magnified(40, by: .nan) == 40)
        #expect(TimelineZoom.magnified(TimelineZoom.range.upperBound, by: 1) == TimelineZoom.range.upperBound)
    }

    @Test func aPlainScrollAndEveryOtherCombinationIsLeftToTheScrollView() {
        var routing = TimelineScrollRouting()
        #expect(routing.route(Event(keys: [], deltaY: 12)) == .pass)
        #expect(routing.route(Event(keys: [.shift], deltaY: 12)) == .pass)
        #expect(routing.route(Event(keys: [.option, .command], deltaY: 12)) == .pass)
        #expect(routing.route(Event(keys: [.shift, .option], deltaY: 12)) == .pass)
        #expect(routing.route(Event(keys: [.control, .option], deltaY: 12)) == .pass)
    }

    @Test func aWheelThatClicksIsScaledApartForZoomingAndMoving() {
        var routing = TimelineScrollRouting()
        #expect(routing.route(Event(keys: [.option], deltaY: 1, isPrecise: false)) == .zoom(TimelineScrollRouting.zoomPointsPerLine))
        #expect(routing.route(Event(keys: [.command], deltaY: 1, isPrecise: false)) == .pan(TimelineScrollRouting.panPointsPerLine))
    }

    @Test func coastingAfterAPlainScrollStaysAScrollWhateverKeyIsPressed() {
        var routing = TimelineScrollRouting()
        #expect(routing.route(Event(keys: [], deltaX: 20)) == .pass)
        #expect(routing.route(Event(keys: [.option], deltaX: 9, isMomentum: true)) == .pass)
        #expect(routing.route(Event(keys: [.command], deltaX: 6, isMomentum: true)) == .pass)
    }

    @Test func coastingAfterAZoomIsDroppedEvenOnceTheKeyIsLetGo() {
        var routing = TimelineScrollRouting()
        #expect(routing.route(Event(keys: [.option], deltaY: 20)) == .zoom(20))
        #expect(routing.route(Event(keys: [.option], deltaY: 9, isMomentum: true)) == .swallow)
        #expect(routing.route(Event(keys: [], deltaY: 6, isMomentum: true)) == .swallow)
        #expect(routing.route(Event(keys: [], deltaY: 0, isMomentum: true, endsMomentum: true)) == .swallow)
        // The next coasting belongs to whatever scroll came before it.
        #expect(routing.route(Event(keys: [], deltaX: 20)) == .pass)
        #expect(routing.route(Event(keys: [], deltaX: 9, isMomentum: true)) == .pass)
    }

    @Test func aTurnWithNoMovementIsTakenAndDoesNothing() {
        var routing = TimelineScrollRouting()
        #expect(routing.route(Event(keys: [.option], deltaX: 4)) == .swallow)
        #expect(routing.route(Event(keys: [.command])) == .swallow)
    }

    @Test func turnsBeforeTheScrollViewCatchesUpAddTogether() {
        var tracking = TimelineScrollTracking()
        // The scroll view still reports 400 while three turns arrive.
        var offset = tracking.base(reported: 400, at: 10.00) - 30
        tracking.request(offset, at: 10.00)
        offset = tracking.base(reported: 400, at: 10.004) - 30
        tracking.request(offset, at: 10.004)
        offset = tracking.base(reported: 400, at: 10.008) - 30
        #expect(offset == 310)
    }

    @Test func anOldRequestGivesWayToWhatTheScrollViewReports() {
        var tracking = TimelineScrollTracking()
        tracking.request(310, at: 10)
        #expect(tracking.base(reported: 500, at: 10 + TimelineScrollTracking.window) == 500)
        tracking.request(310, at: 20)
        tracking.forget()
        #expect(tracking.base(reported: 500, at: 20.01) == 500)
    }
}
