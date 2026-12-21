import AppKit
import Carbon.HIToolbox
import XCTest
@testable import MonitorAgent

final class PanelPresentationStateTests: XCTestCase {
    func testAppFilterCyclesForwardAndBackward() {
        XCTAssertEqual(AppFilter.all.cycled(), .claude)
        XCTAssertEqual(AppFilter.claude.cycled(), .codex)
        XCTAssertEqual(AppFilter.codex.cycled(), .cursor)
        XCTAssertEqual(AppFilter.cursor.cycled(), .all)
        XCTAssertEqual(AppFilter.all.cycled(reverse: true), .cursor)
    }

    func testPinnedPanelRejectsAutomaticDismissalButAllowsExplicitDismissal() {
        let state = PanelPresentationState()

        XCTAssertTrue(state.allowsDismissal(for: .automatic))

        state.togglePin()

        XCTAssertTrue(state.isPinned)
        XCTAssertFalse(state.allowsDismissal(for: .automatic))
        XCTAssertTrue(state.allowsDismissal(for: .explicit))
    }

    func testExplicitDismissalDoesNotResetPin() {
        let state = PanelPresentationState()
        state.togglePin()

        XCTAssertTrue(state.allowsDismissal(for: .explicit))

        XCTAssertTrue(state.isPinned)
        XCTAssertFalse(state.allowsDismissal(for: .automatic))
    }

    func testPinnedPanelIsHighlightedOnlyWhileFocused() {
        let state = PanelPresentationState()
        state.togglePin()

        XCTAssertFalse(state.isPinHighlighted)

        state.setPanelFocused(true)

        XCTAssertTrue(state.isPinHighlighted)

        state.setPanelFocused(false)

        XCTAssertFalse(state.isPinHighlighted)
        XCTAssertTrue(state.isPinned)
    }

    func testCustomPositionPersistsUntilReset() {
        let state = PanelPresentationState()

        state.recordCustomPosition()

        XCTAssertTrue(state.hasCustomPosition)

        state.resetCustomPosition()

        XCTAssertFalse(state.hasCustomPosition)
    }

    func testAnchoredPositionIsCenteredBelowStatusItemAndConstrainedToScreen() {
        let origin = PanelPositioning.anchoredOrigin(
            statusItemFrame: NSRect(x: 880, y: 900, width: 24, height: 24),
            panelSize: NSSize(width: 620, height: 400),
            visibleFrame: NSRect(x: 0, y: 0, width: 1000, height: 900)
        )

        XCTAssertEqual(origin.x, 380)
        XCTAssertEqual(origin.y, 496)
    }

    func testPanelPositionIsConstrainedInsideVisibleFrame() {
        let origin = PanelPositioning.constrainedOrigin(
            NSPoint(x: -100, y: 700),
            panelSize: NSSize(width: 620, height: 400),
            visibleFrame: NSRect(x: 0, y: 0, width: 1000, height: 900)
        )

        XCTAssertEqual(origin.x, 0)
        XCTAssertEqual(origin.y, 500)
    }

    func testPinnedPanelEndsDateEditingWhenItLosesFocus() {
        let state = PanelPresentationState()
        state.togglePin()
        state.setPanelFocused(true)
        state.quotaTip.claim(QuotaTipOwner(provider: .codex))
        state.quotaTip.editingDate = Date()
        state.setPanelFocused(false)
        XCTAssertTrue(state.isPinned)
        XCTAssertEqual(state.quotaTip, QuotaTipOwnership())
    }

    func testHidePanelShortcutHidesRegardlessOfAutomaticDismissalPolicy() {
        let panel = FloatingPanel()
        var didHide = false
        panel.allowsAutomaticDismissal = { false }
        panel.onHide = { didHide = true }

        let escape = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "\u{1b}",
            charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false,
            keyCode: UInt16(kVK_Escape)
        )!
        let state = PanelPresentationState()
        panel.presentationState = state
        state.quotaTip.claim(QuotaTipOwner(provider: .codex))
        state.quotaTip.editingDate = Date()
        panel.sendEvent(escape)
        XCTAssertFalse(didHide)
        XCTAssertNil(state.quotaTip.editingDate)
        XCTAssertEqual(state.quotaTip.owner?.provider, .codex)

        panel.sendEvent(escape)
        XCTAssertTrue(didHide)
    }

    func testEditorKeysCannotTriggerPanelActionsUntilReleased() throws {
        let panel = FloatingPanel()
        let state = PanelPresentationState()
        panel.presentationState = state
        var calls = 0
        panel.onResetPosition = { calls += 1 }
        panel.onCycleAppFilter = { _ in calls += 1 }
        panel.onHide = { calls += 1 }

        for (key, characters) in [(kVK_Tab, "\t"), (kVK_Return, "\r"), (kVK_Escape, "\u{1b}")] {
            func event(_ type: NSEvent.EventType, repeatKey: Bool = false) throws -> NSEvent {
                try XCTUnwrap(NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: panel.windowNumber, context: nil,
                    characters: characters, charactersIgnoringModifiers: characters,
                    isARepeat: repeatKey, keyCode: UInt16(key)
                ))
            }

            calls = 0
            state.quotaTip.claim(QuotaTipOwner(provider: .codex))
            state.quotaTip.editingDate = Date()
            panel.sendEvent(try event(.keyDown))
            state.quotaTip.editingDate = nil
            panel.sendEvent(try event(.keyDown, repeatKey: true))
            XCTAssertEqual(calls, 0)
            panel.sendEvent(try event(.keyUp))
            panel.sendEvent(try event(.keyDown))
            XCTAssertEqual(calls, 1)
        }
    }

    func testRefreshPanelShortcutInvokesRefreshOnceAndConsumesRepeats() {
        let panel = FloatingPanel()
        var refreshCount = 0
        panel.onRefreshData = { refreshCount += 1 }

        let refresh = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "r",
            charactersIgnoringModifiers: "r",
            isARepeat: false,
            keyCode: UInt16(kVK_ANSI_R)
        )!
        let repeatedRefresh = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "r",
            charactersIgnoringModifiers: "r",
            isARepeat: true,
            keyCode: UInt16(kVK_ANSI_R)
        )!

        panel.sendEvent(refresh)
        panel.sendEvent(repeatedRefresh)

        XCTAssertEqual(refreshCount, 1)
    }

    func testRequestsWindowReusesRefreshShortcutAndConsumesRepeats() {
        let window = RequestsWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        var refreshCount = 0
        window.onRefreshData = { refreshCount += 1 }

        let refresh = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "r",
            charactersIgnoringModifiers: "r",
            isARepeat: false,
            keyCode: UInt16(kVK_ANSI_R)
        )!
        let repeatedRefresh = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "r",
            charactersIgnoringModifiers: "r",
            isARepeat: true,
            keyCode: UInt16(kVK_ANSI_R)
        )!

        window.sendEvent(refresh)
        window.sendEvent(repeatedRefresh)

        XCTAssertEqual(refreshCount, 1)
    }

    func testActivityChartShortcutInvokesToggleOnceAndConsumesRepeats() {
        let panel = FloatingPanel()
        var toggleCount = 0
        panel.onToggleActivityChart = { toggleCount += 1 }

        let toggle = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "c",
            charactersIgnoringModifiers: "c",
            isARepeat: false,
            keyCode: UInt16(kVK_ANSI_C)
        )!
        let repeatedToggle = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "c",
            charactersIgnoringModifiers: "c",
            isARepeat: true,
            keyCode: UInt16(kVK_ANSI_C)
        )!

        panel.sendEvent(toggle)
        panel.sendEvent(repeatedToggle)

        XCTAssertEqual(toggleCount, 1)
    }
}
