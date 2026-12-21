import AppKit
import SwiftUI
import XCTest
@testable import MonitorAgent

final class QuotaFeatureTests: XCTestCase {
    func testSubscriptionMonthAdvancesFromSavedDayAndClampsWithoutAnAnchor() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        func date(_ year: Int, _ month: Int, _ day: Int) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day)))
        }
        for (source, target) in try [
            (date(2026, 12, 22), date(2027, 1, 22)),
            (date(2027, 1, 31), date(2027, 2, 28)),
            (date(2027, 2, 28), date(2027, 3, 28)),
            (date(2028, 1, 31), date(2028, 2, 29)),
            (date(2028, 3, 31), date(2028, 4, 30))
        ] {
            var draft = QuotaDateDraft(source, calendar: calendar)
            draft.advanceMonth()
            XCTAssertEqual(draft.selected, target)
            XCTAssertEqual(draft.displayedMonth, target)
        }
        var draft = QuotaDateDraft(try date(2026, 12, 31), calendar: calendar)
        draft.advanceMonth()
        draft.advanceMonth()
        draft.advanceMonth()
        XCTAssertEqual(draft.selected, try date(2027, 3, 28))
    }

    @MainActor
    func testSubscriptionEditorFitsTheQuotaTip() throws {
        let date = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 31)))
        var tip = QuotaTipOwnership()
        tip.claim(QuotaTipOwner(provider: .codex))
        tip.editingDate = date
        var draft = QuotaDateDraft(date)
        for state in ["initial", "changed"] {
            let editor = NSHostingView(rootView: QuotaDateEditor(
                provider: .codex, settings: .shared, tip: .constant(tip), draft: draft
            ).fixedSize().environmentObject(ThemeManager.shared))
            XCTAssertEqual(editor.fittingSize.width, QuotaCardLayout.detailsTipWidth, accuracy: 0.5)
            XCTAssertGreaterThan(editor.fittingSize.height, MonthCalendarLayout.dayHeight * 6)
            XCTAssertLessThan(editor.fittingSize.height, 360)
            if let path = ProcessInfo.processInfo.environment["QUOTA_EDITOR_RENDER_PATH"] {
                editor.frame = NSRect(origin: .zero, size: editor.fittingSize)
                editor.layoutSubtreeIfNeeded()
                let image = try XCTUnwrap(editor.bitmapImageRepForCachingDisplay(in: editor.bounds))
                editor.cacheDisplay(in: editor.bounds, to: image)
                let png = try XCTUnwrap(image.representation(using: .png, properties: [:]))
                try png.write(to: URL(fileURLWithPath: "\(path)-\(state).png"))
            }
            draft.advanceMonth()
        }
    }

    func testExpirationDraftFollowsSavedChangesUnlessEdited() {
        let date = Date()
        let next = date.addingTimeInterval(100)
        var draft = ExpirationDraft()
        draft.reset(date)
        draft.synchronize(next)
        XCTAssertEqual(draft.date, next)
        XCTAssertFalse(draft.isEdited)
        draft.date = nil
        draft.synchronize(date)
        XCTAssertNil(draft.date)
        XCTAssertTrue(draft.isEdited)
        draft.synchronize(nil)
        XCTAssertFalse(draft.isEdited)
    }

    func testDraftKeepsAnExplicitDateWhileThePanelAdvancesTheSameSubscription() throws {
        let original = Calendar.current.startOfDay(for: Date())
        let advanced = try XCTUnwrap(Calendar.current.date(byAdding: .month, value: 1, to: original))
        let chosen = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: advanced))
        var draft = ExpirationDraft()
        draft.reset(original)
        draft.date = chosen
        draft.synchronize(advanced)
        XCTAssertEqual(draft.date, chosen)
        XCTAssertTrue(draft.isEdited)
        draft.date = advanced
        XCTAssertFalse(draft.isEdited)
        draft.synchronize(original)
        XCTAssertEqual(draft.date, original)
    }

    func testCalendarSelectionAndNavigationWriteOnlyOnSave() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = QuotaSettings(defaults: defaults)
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let saved = try XCTUnwrap(calendar.date(byAdding: .month, value: -2, to: today))
            .addingTimeInterval(8 * 3600)
        let next = try XCTUnwrap(calendar.date(byAdding: .month, value: 1, to: today))
        settings.codexExpirationDate = saved
        settings.claudeExpirationDate = saved
        for provider in [QuotaProviderID.codex, .claude] {
            var draft = QuotaDateDraft(saved)
            draft.displayedMonth = next
            XCTAssertFalse(draft.isChanged)
            XCTAssertFalse(draft.save(for: provider, in: settings))
            draft.select(Date())
            XCTAssertEqual(draft.selected, today)
            XCTAssertEqual(draft.displayedMonth, today)
            draft.advanceMonth()
            XCTAssertEqual(draft.selected, next)
            XCTAssertTrue(draft.isChanged)
            XCTAssertEqual(QuotaSettings(defaults: defaults).expirationDate(for: provider), saved)
            draft.select(saved)
            XCTAssertFalse(draft.isChanged)
            draft.select(next)
            XCTAssertTrue(draft.save(for: provider, in: settings))
            XCTAssertEqual(QuotaSettings(defaults: defaults).expirationDate(for: provider), next)
            draft.select(today)
            XCTAssertFalse(draft.save(for: provider, in: settings))
            XCTAssertFalse(draft.save(for: .cursor, in: settings))
            XCTAssertEqual(settings.expirationDate(for: provider), next)
        }
    }

    func testCardCanOpenDateEditorWithoutHoverAndReleaseOnDismissal() {
        let idle = QuotaTipHoverState()
        var tip = QuotaTipOwnership()
        let date = Date()
        let codex = QuotaTipOwner(provider: .codex)
        let claude = QuotaTipOwner(provider: .claude)
        tip.beginEditing(QuotaTipOwner(provider: .cursor), date: date)
        tip.beginEditing(codex, date: nil)
        XCTAssertNil(tip.owner)
        tip.claim(claude)
        tip.beginEditing(codex, date: date)
        XCTAssertEqual(tip.editingDate, date)
        XCTAssertTrue(tip.showsTip(for: codex, hover: idle))
        tip.beginEditing(claude, date: date)
        XCTAssertFalse(tip.showsTip(for: claude, hover: idle))
        tip.editingDate = nil
        XCTAssertFalse(tip.showsTip(for: codex, hover: idle))
        tip.release(codex)
        XCTAssertEqual(tip, QuotaTipOwnership())
    }

    func testOnlySuccessfulEditorSavesTriggerDateFeedback() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = QuotaSettings(defaults: defaults)
        let owner = QuotaTipOwner(provider: .claude)
        let original = Calendar.current.startOfDay(for: Date())
        settings.claudeExpirationDate = original
        var tip = QuotaTipOwnership()
        tip.beginEditing(owner, date: original)
        var draft = QuotaDateDraft(original)
        tip.save(draft, for: .claude, in: settings)
        XCTAssertEqual(tip.saveRevision, 0)
        draft.advanceMonth()
        tip.save(draft, for: .claude, in: settings)
        XCTAssertEqual(tip.saveRevision, 1)
        XCTAssertEqual(settings.claudeExpirationDate, draft.selected)
        XCTAssertNil(tip.editingDate)
        settings.claudeExpirationDate = original
        tip.validate(original)
        XCTAssertEqual(tip.saveRevision, 1)
        tip.beginEditing(owner, date: original)
        settings.claudeExpirationDate = nil
        tip.save(draft, for: .claude, in: settings)
        XCTAssertNil(tip.owner)
        XCTAssertNil(settings.claudeExpirationDate)
    }

    func testSubscriptionEditorLocksOwnershipAndInvalidatesStaleActions() throws {
        var tip = QuotaTipOwnership()
        let owner = QuotaTipOwner(provider: .codex)
        let date = Date()
        tip.claim(owner)
        tip.editingDate = date
        tip.claim(QuotaTipOwner(provider: .claude))
        tip.release(owner)
        XCTAssertTrue(tip.owns(owner))
        tip.retainProviders([.claude])
        XCTAssertEqual(tip, QuotaTipOwnership())
        tip.claim(owner)
        tip.editingDate = date
        tip.validate(nil)
        XCTAssertEqual(tip, QuotaTipOwnership())
        tip.claim(owner)
        let updated = try XCTUnwrap(Calendar.current.date(byAdding: .month, value: 1, to: date))
        tip.editingDate = date
        tip.validate(date)
        XCTAssertTrue(tip.owns(owner))
        tip.validate(updated)
        XCTAssertEqual(tip, QuotaTipOwnership())
    }

    func testQuotaProviderIconsUseSuppliedSVGAssets() throws {
        XCTAssertFalse(try XCTUnwrap(ProviderIconAsset.data(for: .claude)).isEmpty)
        XCTAssertFalse(try XCTUnwrap(ProviderIconAsset.data(for: .codex)).isEmpty)
        XCTAssertFalse(try XCTUnwrap(ProviderIconAsset.data(for: .cursor)).isEmpty)
        XCTAssertTrue(ProviderIconAsset.image(for: .claude).isTemplate)
        XCTAssertTrue(ProviderIconAsset.image(for: .codex).isTemplate)
        XCTAssertFalse(ProviderIconAsset.image(for: .cursor).isTemplate)
    }

    func testQuotaCardUsesCompactSingleLineLayout() {
        XCTAssertEqual(QuotaCardLayout.cardHeight, 34)
        XCTAssertEqual(QuotaCardLayout.metricHeight, 20)
        XCTAssertEqual(QuotaCardLayout.horizontalPadding, 12)
        XCTAssertEqual(QuotaCardLayout.contentSpacing, 16)
        XCTAssertEqual(QuotaCardLayout.metricSpacing, 28)
        XCTAssertLessThan(QuotaCardLayout.metricHeight, QuotaCardLayout.cardHeight)
        XCTAssertEqual(QuotaCardLayout.detailsTipWidth, 320)
        XCTAssertEqual(QuotaCardLayout.detailsTipHorizontalPadding, 10)
        XCTAssertEqual(QuotaCardLayout.detailsTipPrimaryColumnWidth, 96)
        XCTAssertEqual(QuotaCardLayout.detailsTipSecondaryColumnWidth, 112)
        XCTAssertEqual(QuotaCardLayout.detailsTipColumnSpacing, 8)
        XCTAssertEqual(QuotaCardLayout.detailsTipSectionSpacing, 10)
        XCTAssertEqual(QuotaCardLayout.detailsTipItemSpacing, 8)
        XCTAssertEqual(QuotaCardLayout.tipHoverBridgeHeight, 6)
    }

    func testQuotaRefreshStatesDoNotChangeCardLayout() {
        let snapshot = QuotaSnapshot(
            provider: .codex,
            plan: "PLUS",
            fiveHour: QuotaWindow(
                remainingPercent: 80,
                resetsAt: Date(timeIntervalSince1970: 1_800_003_600),
                durationSeconds: 18_000
            ),
            weekly: QuotaWindow(
                remainingPercent: 60,
                resetsAt: Date(timeIntervalSince1970: 1_800_086_400),
                durationSeconds: 604_800
            ),
            opusWeekly: nil,
            resetCredits: nil,
            resetCreditExpirations: [],
            status: .available,
            fetchedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        let idle = quotaCardSize(snapshot: snapshot, phase: .idle)
        let refreshing = quotaCardSize(snapshot: snapshot, phase: .refreshing)
        let failed = quotaCardSize(
            snapshot: snapshot,
            phase: .failed(
                status: .unavailable("Quota service unavailable"),
                attemptedAt: Date(timeIntervalSince1970: 1_800_000_100)
            )
        )

        XCTAssertEqual(idle, refreshing)
        XCTAssertEqual(idle, failed)
        XCTAssertEqual(idle.height, QuotaCardLayout.cardHeight)
    }

    func testQuotaRefreshPresentationMapsEveryPhaseToItsStatusContract() {
        let failed = QuotaRefreshPhase.failed(
            status: .unavailable("Quota service unavailable"),
            attemptedAt: Date(timeIntervalSince1970: 1_800_000_100)
        )
        let authenticationExpired = QuotaRefreshPhase.failed(
            status: .authenticationExpired,
            attemptedAt: Date(timeIntervalSince1970: 1_800_000_200)
        )

        XCTAssertNil(QuotaRefreshPresentation.headerStatus(
            snapshotStatus: .available,
            phase: .idle
        ))
        XCTAssertNil(QuotaRefreshPresentation.headerStatus(
            snapshotStatus: .available,
            phase: .refreshing
        ))
        XCTAssertEqual(QuotaRefreshPresentation.headerStatus(
            snapshotStatus: .available,
            phase: failed
        ), .critical)
        XCTAssertNil(QuotaRefreshPresentation.headerStatus(
            snapshotStatus: .unavailable("Quota service unavailable"),
            phase: failed
        ))

        XCTAssertNil(QuotaRefreshPresentation.failure(for: .idle))
        XCTAssertNil(QuotaRefreshPresentation.failure(for: .refreshing))
        XCTAssertEqual(
            QuotaRefreshPresentation.failure(for: failed),
            QuotaRefreshPresentation.Failure(
                label: "Refresh failed",
                attemptedAt: Date(timeIntervalSince1970: 1_800_000_100)
            )
        )
        XCTAssertEqual(
            QuotaRefreshPresentation.failure(for: authenticationExpired),
            QuotaRefreshPresentation.Failure(
                label: "Sign-in expired",
                attemptedAt: Date(timeIntervalSince1970: 1_800_000_200)
            )
        )
    }

    func testQuotaTipHoverStateKeepsTipPresentedDuringTriggerToSurfaceHandoff() {
        var state = QuotaTipHoverState()

        state.triggerHoverChanged(true)
        XCTAssertTrue(state.isPresented)

        state.triggerHoverChanged(false)
        XCTAssertTrue(state.isPresented)

        state.surfaceHoverChanged(true)
        state.reconcilePresentation()
        XCTAssertTrue(state.isPresented)

        state.surfaceHoverChanged(false)
        state.reconcilePresentation()
        XCTAssertFalse(state.isPresented)
    }

    func testCalendarCancelReturnsToDetailsUntilLeavingTheTip() {
        var tip = QuotaTipOwnership()
        var hover = QuotaTipHoverState()
        let owner = QuotaTipOwner(provider: .codex)
        let date = Calendar.current.startOfDay(for: Date())
        tip.claim(owner)
        hover.triggerHoverChanged(true)
        hover.triggerHoverChanged(false)
        hover.surfaceHoverChanged(true)
        tip.editingDate = date
        hover.surfaceHoverChanged(false)
        tip.release(owner)
        XCTAssertTrue(tip.owns(owner))
        tip.editingDate = nil
        tip.validate(date)
        hover.surfaceHoverChanged(true)
        hover.reconcilePresentation()
        XCTAssertTrue(hover.isPresented)
        XCTAssertTrue(tip.owns(owner))
        hover.surfaceHoverChanged(false)
        hover.reconcilePresentation()
        XCTAssertFalse(hover.isPresented)
        tip.release(owner)
        XCTAssertNil(tip.editingDate)
        XCTAssertNil(tip.owner)
    }

    func testQuotaTipHoverStateDismissesAfterLeavingTriggerWithoutEnteringSurface() {
        var state = QuotaTipHoverState()

        state.triggerHoverChanged(true)
        state.triggerHoverChanged(false)
        state.reconcilePresentation()

        XCTAssertFalse(state.isPresented)
    }

    func testQuotaTipHoverStateResetClearsEveryRegion() {
        var state = QuotaTipHoverState()
        state.triggerHoverChanged(true)
        state.surfaceHoverChanged(true)

        state.reset()

        XCTAssertFalse(state.isTriggerHovered)
        XCTAssertFalse(state.isSurfaceHovered)
        XCTAssertFalse(state.isPresented)
    }

    func testQuotaTipOwnershipAllowsOnlyOneProvider() {
        var ownership = QuotaTipOwnership()
        let codex = QuotaTipOwner(provider: .codex)
        let claude = QuotaTipOwner(provider: .claude)

        ownership.claim(codex)
        XCTAssertTrue(ownership.owns(codex))

        ownership.claim(claude)
        XCTAssertFalse(ownership.owns(codex))
        XCTAssertTrue(ownership.owns(claude))
    }

    func testQuotaTipOwnershipIgnoresReleaseFromOutgoingTip() {
        var ownership = QuotaTipOwnership()
        let codex = QuotaTipOwner(provider: .codex)
        let claude = QuotaTipOwner(provider: .claude)

        ownership.claim(codex)
        ownership.claim(claude)
        ownership.release(codex)

        XCTAssertTrue(ownership.owns(claude))

        ownership.release(claude)
        XCTAssertNil(ownership.owner)
    }

    func testQuotaTipOwnershipClearsOwnerWhenVisibleProvidersBecomeEmpty() {
        var ownership = QuotaTipOwnership()
        let codex = QuotaTipOwner(provider: .codex)
        ownership.claim(codex)

        ownership.retainProviders([])

        XCTAssertNil(ownership.owner)
    }

    func testQuotaTipOwnershipKeepsOwnerWhileProviderRemainsVisible() {
        var ownership = QuotaTipOwnership()
        let codex = QuotaTipOwner(provider: .codex)
        ownership.claim(codex)

        ownership.retainProviders([.claude, .codex])

        XCTAssertTrue(ownership.owns(codex))
    }

    func testQuotaRemainingStatusThresholds() {
        XCTAssertEqual(QuotaRemaining.status(for: 40.01), .healthy)
        XCTAssertEqual(QuotaRemaining.status(for: 40), .warning)
        XCTAssertEqual(QuotaRemaining.status(for: 10.01), .warning)
        XCTAssertEqual(QuotaRemaining.status(for: 10), .critical)
        XCTAssertEqual(QuotaRemaining.status(for: 9.99), .critical)
    }

    func testQuotaWindowResetStatusUsesActualTimeRemaining() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        func status(
            remaining: TimeInterval?,
            durationSeconds: Int?,
            fallbackLabel: String
        ) -> QuotaStatus {
            QuotaWindowResetStatus.status(
                for: QuotaWindow(
                    remainingPercent: 99,
                    resetsAt: remaining.map { now.addingTimeInterval($0) },
                    durationSeconds: durationSeconds
                ),
                fallbackLabel: fallbackLabel,
                now: now
            )
        }

        XCTAssertEqual(status(remaining: nil, durationSeconds: nil, fallbackLabel: "5h"), .unknown)
        XCTAssertEqual(status(remaining: 60 * 60, durationSeconds: nil, fallbackLabel: "5h"), .critical)
        XCTAssertEqual(status(remaining: 60 * 60 + 1, durationSeconds: nil, fallbackLabel: "5h"), .warning)
        XCTAssertEqual(status(remaining: 3 * 60 * 60, durationSeconds: nil, fallbackLabel: "5h"), .warning)
        XCTAssertEqual(status(remaining: 3 * 60 * 60 + 1, durationSeconds: nil, fallbackLabel: "5h"), .healthy)
        XCTAssertEqual(status(remaining: 24 * 60 * 60, durationSeconds: 604_800, fallbackLabel: "5h"), .critical)
        XCTAssertEqual(status(remaining: 24 * 60 * 60 + 1, durationSeconds: 604_800, fallbackLabel: "5h"), .warning)
        XCTAssertEqual(status(remaining: 3 * 24 * 60 * 60, durationSeconds: nil, fallbackLabel: "Opus"), .warning)
        XCTAssertEqual(status(remaining: 3 * 24 * 60 * 60 + 1, durationSeconds: nil, fallbackLabel: "1w"), .healthy)
    }

    func testQuotaDetailsTipUsesCompactColumnHeadings() {
        XCTAssertEqual(SubscriptionExpirationCopy.subscriptionTitle, "Subscription")
        XCTAssertEqual(QuotaDetailsCopy.itemTitle, "Item")
        XCTAssertEqual(QuotaDetailsCopy.remainingTitle, "Remaining")
        XCTAssertEqual(QuotaDetailsCopy.dateTitle, "Date")
        XCTAssertEqual(QuotaAmountDetailsCopy.periodTitle, "Period")
        XCTAssertEqual(QuotaAmountDetailsCopy.usedTitle, "Used")
        XCTAssertEqual(QuotaAmountDetailsCopy.limitTitle, "Limit")
        XCTAssertEqual(ResetCreditsCopy.cardTitle, "Resets")
        XCTAssertEqual(ResetCreditsCopy.itemTitle(number: 1), "Reset 1")
        XCTAssertEqual(
            ResetCreditsCopy.accessibilityItemTitle(number: 1),
            "Reset credit 1"
        )
    }

    func testQuotaWindowPresentationFormatsRoundedRemainingPercent() {
        let presentation = QuotaWindowPresentation(
            label: "5h",
            remainingPercent: 79.6,
            countdownText: "3h 1m",
            absoluteResetText: "Aug 31, 10:07",
            status: .healthy
        )

        XCTAssertEqual(presentation.remainingPercentText, "80%")
        XCTAssertEqual(presentation.cardValueText, "80%")
        XCTAssertNil(presentation.cardUsedAmountText)
        XCTAssertEqual(presentation.detailsItemText, "5h • 80%")
        XCTAssertNil(presentation.usageAmountDetails)
        XCTAssertEqual(presentation.accessibilityItemText, "5h limit, 80% remaining")
    }

    func testQuotaUsageAmountDetailsUseSharedColumnRoles() {
        let details = QuotaUsageAmountPresentation(
            periodText: "Monthly",
            usageAmount: QuotaUsageAmount(usedCents: 11_994, limitCents: 60_000)
        )

        XCTAssertEqual(
            details.columns,
            [
                QuotaDetailAmountColumn(text: "Monthly", role: .item),
                QuotaDetailAmountColumn(text: "$119.94", role: .remaining),
                QuotaDetailAmountColumn(text: "$600", role: .date)
            ]
        )
        XCTAssertEqual(details.accessibilityText, "Period, Monthly, Used, $119.94, Limit, $600")
        XCTAssertEqual(QuotaDetailValueRole.item.fontWeight, .medium)
        XCTAssertEqual(QuotaDetailValueRole.remaining.fontWeight, .medium)
        XCTAssertEqual(QuotaDetailValueRole.date.fontWeight, .regular)
        XCTAssertEqual(QuotaDetailValueRole.item.foregroundOpacity, 0.72)
        XCTAssertEqual(QuotaDetailValueRole.remaining.foregroundOpacity, 1)
        XCTAssertEqual(QuotaDetailValueRole.date.foregroundOpacity, 1)
    }

    func testQuotaDetailsPresentationSectionsPreserveVisibleOrder() {
        let usageAmountDetails = QuotaUsageAmountPresentation(
            periodText: "Monthly",
            usageAmount: QuotaUsageAmount(usedCents: 100, limitCents: 1_000)
        )
        let window = QuotaWindowPresentation(
            label: "5h",
            remainingPercent: 80,
            usageAmountDetails: usageAmountDetails,
            countdownText: "3h",
            absoluteResetText: "Aug 31, 10:07",
            status: .healthy
        )
        let resetCredits = QuotaResetCreditsPresentation(
            count: 1,
            items: [
                QuotaResetCreditPresentation(
                    countdownText: "28d",
                    absoluteExpirationText: "Sep 21, 2026",
                    status: .healthy
                )
            ],
            status: .healthy
        )
        let subscription = QuotaSubscriptionPresentation(
            distanceText: "30d",
            expirationText: "Sep 23, 2026",
            status: .healthy
        )
        let failure = QuotaRefreshPresentation.Failure(
            label: "Refresh failed",
            attemptedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )

        let completePresentation = QuotaDetailsPresentation(
            usageWindows: [window],
            resetCredits: resetCredits,
            subscription: subscription,
            refreshFailure: failure
        )
        let partialPresentation = QuotaDetailsPresentation(
            usageWindows: [],
            resetCredits: resetCredits,
            subscription: nil,
            refreshFailure: failure
        )
        let emptyPresentation = QuotaDetailsPresentation(
            usageWindows: [],
            resetCredits: nil,
            subscription: nil,
            refreshFailure: nil
        )

        XCTAssertEqual(
            completePresentation.sections,
            [.usageLimits, .usageAmounts, .resetCredits, .subscription, .refreshFailure]
        )
        XCTAssertEqual(
            partialPresentation.sections,
            [.resetCredits, .refreshFailure]
        )
        XCTAssertTrue(completePresentation.hasContent)
        XCTAssertTrue(partialPresentation.hasContent)
        XCTAssertFalse(emptyPresentation.hasContent)
        XCTAssertTrue(emptyPresentation.sections.isEmpty)
    }

    func testQuotaStatusProvidesAccessibleTextForEveryState() {
        XCTAssertEqual(QuotaStatus.healthy.accessibilityLabel, "Healthy")
        XCTAssertEqual(QuotaStatus.warning.accessibilityLabel, "Warning")
        XCTAssertEqual(QuotaStatus.critical.accessibilityLabel, "Critical")
        XCTAssertEqual(QuotaStatus.unknown.accessibilityLabel, "Unknown")
        XCTAssertEqual(QuotaAccessibility.resetStatus(for: .healthy), "Healthy reset status")
        XCTAssertEqual(QuotaAccessibility.resetStatus(for: .warning), "Warning reset status")
        XCTAssertEqual(QuotaAccessibility.resetStatus(for: .critical), "Critical reset status")
        XCTAssertEqual(QuotaAccessibility.resetStatus(for: .unknown), "Unknown reset status")
    }

    func testQuotaDetailsTipRendersAllSectionsWithinFixedWidth() throws {
        let presentation = QuotaDetailsPresentation(
            usageWindows: [
                QuotaWindowPresentation(
                    label: "5h",
                    remainingPercent: 80,
                    countdownText: "3h 1m",
                    absoluteResetText: "Aug 31, 10:07",
                    status: .healthy
                ),
                QuotaWindowPresentation(
                    label: "1w",
                    remainingPercent: 40,
                    countdownText: "1d 1h",
                    absoluteResetText: "Sep 6, 10:07",
                    status: .warning
                ),
                QuotaWindowPresentation(
                    label: "Opus",
                    remainingPercent: 10,
                    countdownText: "1h",
                    absoluteResetText: "Sep 6, 10:07",
                    status: .critical
                )
            ],
            resetCredits: QuotaResetCreditsPresentation(
                count: 2,
                items: [
                    QuotaResetCreditPresentation(
                        countdownText: "28d",
                        absoluteExpirationText: "Sep 21, 2026",
                        status: .healthy
                    ),
                    QuotaResetCreditPresentation(
                        countdownText: "Today",
                        absoluteExpirationText: "Aug 24, 2026",
                        status: .critical
                    )
                ],
                status: .critical
            ),
            subscription: QuotaSubscriptionPresentation(
                distanceText: "Expired 23d",
                expirationText: "Aug 22, 2026",
                status: .critical
            ),
            refreshFailure: QuotaRefreshPresentation.Failure(
                label: "Sign-in expired",
                attemptedAt: Date(timeIntervalSince1970: 1_800_000_000)
            )
        )
        let hostingView = NSHostingView(
            rootView: QuotaDetailsTip(presentation: presentation, editDate: {})
                .environmentObject(ThemeManager.shared)
        )
        hostingView.layoutSubtreeIfNeeded()
        let fittingSize = hostingView.fittingSize
        let tertiaryColumnWidth = QuotaCardLayout.detailsTipWidth
            - (QuotaCardLayout.detailsTipHorizontalPadding * 2)
            - QuotaCardLayout.detailsTipPrimaryColumnWidth
            - QuotaCardLayout.detailsTipSecondaryColumnWidth
            - (QuotaCardLayout.detailsTipColumnSpacing * 2)

        XCTAssertEqual(fittingSize.width, QuotaCardLayout.detailsTipWidth, accuracy: 0.5)
        XCTAssertGreaterThan(fittingSize.height, 100)
        XCTAssertEqual(tertiaryColumnWidth, 76)

        hostingView.frame = NSRect(origin: .zero, size: fittingSize)
        hostingView.layoutSubtreeIfNeeded()
        let image = try XCTUnwrap(
            hostingView.bitmapImageRepForCachingDisplay(in: hostingView.bounds)
        )
        hostingView.cacheDisplay(in: hostingView.bounds, to: image)
        XCTAssertGreaterThan(image.pixelsWide, 0)
        XCTAssertGreaterThan(image.pixelsHigh, 0)
        if let outputPath = ProcessInfo.processInfo.environment["QUOTA_TIP_RENDER_PATH"] {
            let png = try XCTUnwrap(image.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: outputPath))
        }
    }

    func testQuotaDetailsTipFitsLongValuesOnOneLine() throws {
        func host(_ text: String, editable: Bool = true) -> NSHostingView<some View> {
            let presentation = QuotaDetailsPresentation(
                usageWindows: [],
                resetCredits: nil,
                subscription: QuotaSubscriptionPresentation(
                    distanceText: text,
                    expirationText: "Aug 22, 2026",
                    status: .critical
                ),
                refreshFailure: nil
            )
            return NSHostingView(rootView: QuotaDetailsTip(presentation: presentation, editDate: editable ? {} : nil)
                .environmentObject(ThemeManager.shared))
        }
        let compact = host("Today", editable: false)
        compact.layoutSubtreeIfNeeded()
        XCTAssertEqual(QuotaCardLayout.editableRemainingWidth, 88)
        for text in ["5d", "32d", "Today", "Expired 23d", "Expired 12345d", "Expiration unavailable"] {
            let editable = text != ResetCreditsCopy.expirationUnavailable
            let expanded = host(text, editable: editable)
            expanded.layoutSubtreeIfNeeded()
            XCTAssertEqual(expanded.fittingSize.width, QuotaCardLayout.detailsTipWidth, accuracy: 0.5)
            XCTAssertEqual(expanded.fittingSize.height, compact.fittingSize.height, accuracy: 0.5, text)
            let textWidth = (text as NSString).size(withAttributes: [
                .font: NSFont.systemFont(ofSize: 10, weight: .medium)
            ]).width
            XCTAssertLessThanOrEqual(
                textWidth,
                editable ? QuotaCardLayout.editableRemainingWidth : QuotaCardLayout.detailsTipSecondaryColumnWidth,
                text
            )
        }
    }

    private func subscriptionTip(_ text: String) -> QuotaDetailsPresentation {
        QuotaDetailsPresentation(
            usageWindows: [QuotaWindowPresentation(
                label: "5h", remainingPercent: 49, countdownText: "3h 6m",
                absoluteResetText: "Dec 21, 19:13", status: .healthy
            )],
            resetCredits: QuotaResetCreditsPresentation(
                count: 1,
                items: [QuotaResetCreditPresentation(
                    countdownText: "5d", absoluteExpirationText: "Dec 26, 13:02", status: .healthy
                )],
                status: .healthy
            ),
            subscription: QuotaSubscriptionPresentation(
                distanceText: text, expirationText: "Jan 22, 2027", status: .healthy
            ),
            refreshFailure: nil
        )
    }

    @MainActor
    func testEditOverlayPreservesSubscriptionTypographyAndRowHeight() throws {
        func render(_ editable: Bool) throws -> NSBitmapImageRep {
            let presentation = subscriptionTip("32d")
            let host = NSHostingView(rootView: QuotaDetailsTip(
                presentation: presentation, editDate: editable ? {} : nil
            ).environmentObject(ThemeManager.shared))
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            host.layoutSubtreeIfNeeded()
            let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: image)
            return image
        }

        let plain = try render(false)
        let editable = try render(true)
        XCTAssertEqual(plain.pixelsHigh, editable.pixelsHigh)
        XCTAssertEqual(plain.pixelsWide, editable.pixelsWide)
        XCTAssertEqual(
            try XCTUnwrap(plain.representation(using: .png, properties: [:])),
            try XCTUnwrap(editable.representation(using: .png, properties: [:]))
        )
    }

    @MainActor
    func testSubscriptionHoverCoversTextGapAndPencil() {
        let overlay = QuotaEditOverlay(
            remaining: CGRect(x: 104, y: 32, width: 18, height: 12),
            width: QuotaCardLayout.detailsTipContentWidth,
            layoutDirection: .leftToRight,
            hovered: .constant(false),
            editDate: {}
        )
        XCTAssertEqual(overlay.hoverFrame, CGRect(x: 0, y: 28, width: 300, height: 20))
        XCTAssertEqual(overlay.buttonFrame, CGRect(x: 126, y: 28, width: 20, height: 20))
        XCTAssertTrue(overlay.hoverFrame.contains(overlay.buttonFrame))
    }

    @MainActor
    func testSubscriptionHoverRoutesPointerEventsToPencil() throws {
        var edits = 0
        let tip = QuotaDetailsTip(presentation: subscriptionTip("32d"), editDate: { edits += 1 })
            .environmentObject(ThemeManager.shared)
            .environment(\.layoutDirection, .leftToRight)
        let host = NSHostingView(rootView: tip)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: host.fittingSize),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.contentView = host
        window.acceptsMouseMovedEvents = true
        window.alphaValue = 0
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        host.layoutSubtreeIfNeeded()

        func findTracker(_ view: NSView) -> QuotaEditTrackingArea.TrackingView? {
            if let tracker = view as? QuotaEditTrackingArea.TrackingView { return tracker }
            for child in view.subviews {
                if let tracker = findTracker(child) { return tracker }
            }
            return nil
        }
        let tracker = try XCTUnwrap(findTracker(host))
        let area = try XCTUnwrap(tracker.trackingAreas.first { $0.owner === tracker })
        XCTAssertTrue(area.options.contains([.mouseEnteredAndExited, .activeAlways, .inVisibleRect]))
        let frame = tracker.convert(tracker.visibleRect, to: nil)
        XCTAssertEqual(frame.minX, 10, accuracy: 0.5)
        XCTAssertEqual(frame.width, 300, accuracy: 0.5)
        XCTAssertEqual(frame.height, 20, accuracy: 0.5)
        XCTAssertEqual(frame.midY, 15, accuracy: 1)

        // Local mouse moves do not synthesize window-server tracking events.
        func track(_ type: NSEvent.EventType, x: CGFloat) throws {
            let event = try XCTUnwrap(NSEvent.enterExitEvent(
                with: type, location: CGPoint(x: x, y: frame.midY), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, trackingNumber: 0, userData: nil
            ))
            if type == .mouseEntered { tracker.mouseEntered(with: event) }
            else { tracker.mouseExited(with: event) }
            host.layoutSubtreeIfNeeded()
        }
        func send(_ type: NSEvent.EventType, x: CGFloat) throws {
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: CGPoint(x: x, y: frame.midY), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: type == .mouseMoved ? 0 : 1, pressure: 0
            ))
            window.sendEvent(event)
            host.layoutSubtreeIfNeeded()
        }
        func click(_ x: CGFloat) throws {
            try send(.leftMouseDown, x: x)
            try send(.leftMouseUp, x: x)
        }

        let textWidth = ("32d" as NSString).size(withAttributes: [
            .font: NSFont.systemFont(ofSize: 10, weight: .medium)
        ]).width
        let pencilX = frame.minX + QuotaCardLayout.remainingColumnOffset + textWidth
            + QuotaCardLayout.editIconSpacing + QuotaCardLayout.editIconSize / 2
        try click(pencilX)
        XCTAssertEqual(edits, 0)
        try track(.mouseEntered, x: frame.minX + 1)
        let gapX = pencilX - QuotaCardLayout.editIconSize / 2 - QuotaCardLayout.editIconSpacing / 2
        for x: CGFloat in [30, 110, 120, gapX, pencilX, pencilX + 6, pencilX] {
            try send(.mouseMoved, x: x)
            XCTAssertTrue(tracker.trackingAreas.contains { $0 === area })
            XCTAssertEqual(tracker.convert(tracker.visibleRect, to: nil), frame)
        }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.16))
        try click(120)
        try click(gapX)
        XCTAssertEqual(edits, 0)
        try click(pencilX)
        XCTAssertEqual(edits, 1)
        try click(pencilX + 8)
        XCTAssertEqual(edits, 2)
        try track(.mouseExited, x: frame.maxX + 1)
        try click(pencilX)
        XCTAssertEqual(edits, 2)
    }

    @MainActor
    func testSubscriptionHoverOnlyChangesPixelsBesideRemainingText() throws {
        func render(_ text: String, hovered: Bool, direction: LayoutDirection) throws -> NSBitmapImageRep {
            let presentation = subscriptionTip(text)
            let tip = QuotaDetailsTip(
                presentation: presentation, editDate: {}, subscriptionHovered: hovered
            )
            .environmentObject(ThemeManager.shared)
            .environment(\.layoutDirection, direction)
            let host = NSHostingView(rootView: tip)
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            host.layoutSubtreeIfNeeded()
            let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: image)
            return image
        }

        for direction in [LayoutDirection.leftToRight, .rightToLeft] {
            for text in ["5d", "32d", "Today", "Expired 12345d"] {
                let idle = try render(text, hovered: false, direction: direction)
                let hovered = try render(text, hovered: true, direction: direction)
                guard idle.pixelsWide == hovered.pixelsWide, idle.pixelsHigh == hovered.pixelsHigh else {
                    return XCTFail("Hover resized the row for \(text)")
                }
                let scale = CGFloat(idle.pixelsWide) / QuotaCardLayout.detailsTipWidth
                let textSize = (text as NSString).size(withAttributes: [
                    .font: NSFont.systemFont(ofSize: 10, weight: .medium)
                ])
                let leading = QuotaCardLayout.detailsTipHorizontalPadding + QuotaCardLayout.remainingColumnOffset
                    + textSize.width + QuotaCardLayout.editIconSpacing
                let start = direction == .leftToRight ? leading
                    : QuotaCardLayout.detailsTipWidth - leading - QuotaCardLayout.editIconSize
                let pencil = Int(floor(start * scale))..<Int(ceil((start + QuotaCardLayout.editIconSize) * scale))
                let rowCenter = idle.size.height - 9 - ceil(textSize.height) / 2
                let top = rowCenter - QuotaCardLayout.editIconSize / 2
                let rows = Int(floor(top * scale))..<Int(ceil((top + QuotaCardLayout.editIconSize) * scale))
                var changed = false
                for y in 0..<idle.pixelsHigh {
                    for x in 0..<idle.pixelsWide where idle.colorAt(x: x, y: y) != hovered.colorAt(x: x, y: y) {
                        changed = true
                        guard pencil.contains(x), rows.contains(y) else {
                            return XCTFail("Unexpected change for \(text) at (\(x), \(y)), expected \(pencil) × \(rows)")
                        }
                    }
                }
                XCTAssertTrue(changed, "Missing hover pencil for \(text)")
            }
        }
    }

    func testCursorQuotaDetailsTipAddsAmountSectionWithinFixedWidth() throws {
        let usageAmountDetails = QuotaUsageAmountPresentation(
            periodText: "Monthly",
            usageAmount: QuotaUsageAmount(
                usedCents: 9_686,
                limitCents: 60_000
            )
        )
        let presentation = QuotaDetailsPresentation(
            usageWindows: [
                QuotaWindowPresentation(
                    label: "1m",
                    remainingPercent: 84,
                    usageAmountDetails: usageAmountDetails,
                    countdownText: "26d 21h",
                    absoluteResetText: "Oct 1, 10:07",
                    status: .healthy
                )
            ],
            resetCredits: nil,
            subscription: nil,
            refreshFailure: nil
        )
        let hostingView = NSHostingView(
            rootView: QuotaDetailsTip(presentation: presentation)
                .environmentObject(ThemeManager.shared)
        )
        let usageOnlyPresentation = QuotaDetailsPresentation(
            usageWindows: presentation.usageWindows.map {
                QuotaWindowPresentation(
                    label: $0.label,
                    remainingPercent: $0.remainingPercent,
                    countdownText: $0.countdownText,
                    absoluteResetText: $0.absoluteResetText,
                    status: $0.status
                )
            },
            resetCredits: nil,
            subscription: nil,
            refreshFailure: nil
        )
        let usageOnlyView = NSHostingView(
            rootView: QuotaDetailsTip(presentation: usageOnlyPresentation)
                .environmentObject(ThemeManager.shared)
        )

        hostingView.layoutSubtreeIfNeeded()
        usageOnlyView.layoutSubtreeIfNeeded()
        let fittingSize = hostingView.fittingSize
        hostingView.frame = NSRect(origin: .zero, size: fittingSize)
        hostingView.layoutSubtreeIfNeeded()
        let image = try XCTUnwrap(
            hostingView.bitmapImageRepForCachingDisplay(in: hostingView.bounds)
        )
        hostingView.cacheDisplay(in: hostingView.bounds, to: image)

        XCTAssertEqual(fittingSize.width, QuotaCardLayout.detailsTipWidth, accuracy: 0.5)
        XCTAssertGreaterThan(fittingSize.height, usageOnlyView.fittingSize.height)
        XCTAssertGreaterThan(image.pixelsWide, 0)
        XCTAssertGreaterThan(image.pixelsHigh, 0)
    }

    func testQuotaResetCountdownUsesCompactRoundedUnits() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        XCTAssertEqual(QuotaResetCountdown.text(until: nil, now: now), "--")
        XCTAssertEqual(
            QuotaResetCountdown.text(
                until: Date(timeIntervalSince1970: .infinity),
                now: now
            ),
            "--"
        )
        XCTAssertEqual(
            QuotaResetCountdown.text(
                until: Date(timeIntervalSince1970: Double(Int.max) * 120),
                now: now
            ),
            "--"
        )
        XCTAssertEqual(QuotaResetCountdown.text(until: now, now: now), "Now")
        XCTAssertEqual(
            QuotaResetCountdown.text(until: now.addingTimeInterval(-1), now: now),
            "Now"
        )
        XCTAssertEqual(
            QuotaResetCountdown.text(until: now.addingTimeInterval(1), now: now),
            "1m"
        )
        XCTAssertEqual(
            QuotaResetCountdown.text(until: now.addingTimeInterval(42 * 60), now: now),
            "42m"
        )
        XCTAssertEqual(
            QuotaResetCountdown.text(until: now.addingTimeInterval((2 * 60 + 18) * 60), now: now),
            "2h 18m"
        )
        XCTAssertEqual(
            QuotaResetCountdown.text(
                until: now.addingTimeInterval((3 * 24 + 6) * 60 * 60),
                now: now
            ),
            "3d 6h"
        )
    }

    func testQuotaDetailsPresentationIncludesEveryClaudeWindowInOrder() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let snapshot = QuotaSnapshot(
            provider: .claude,
            plan: "MAX",
            fiveHour: QuotaWindow(
                remainingPercent: 80,
                resetsAt: now.addingTimeInterval(2 * 60 * 60),
                durationSeconds: nil
            ),
            weekly: QuotaWindow(
                remainingPercent: 60,
                resetsAt: now.addingTimeInterval(3 * 24 * 60 * 60),
                durationSeconds: nil
            ),
            opusWeekly: QuotaWindow(
                remainingPercent: 40,
                resetsAt: now.addingTimeInterval(4 * 24 * 60 * 60),
                durationSeconds: nil
            ),
            resetCredits: nil,
            resetCreditExpirations: [],
            status: .available,
            fetchedAt: now.addingTimeInterval(-6 * 60 * 60)
        )

        let presentation = QuotaDetailsPresentation.make(
            provider: .claude,
            snapshot: snapshot,
            refreshPhase: .idle,
            expirationDate: nil,
            now: now
        )

        XCTAssertEqual(presentation.usageWindows.map(\.label), ["5h", "1w", "Opus"])
        XCTAssertEqual(presentation.usageWindows.map(\.countdownText), ["2h", "3d", "4d"])
        XCTAssertEqual(presentation.usageWindows.map(\.status), [.warning, .warning, .healthy])
        XCTAssertEqual(
            presentation.usageWindows.map(\.absoluteResetText),
            [snapshot.fiveHour, snapshot.weekly, snapshot.opusWeekly].map {
                QuotaDateFormat.resetDateTime($0?.resetsAt)
            }
        )
        XCTAssertNil(presentation.resetCredits)
    }

    func testQuotaDetailsPresentationUsesDataDrivenOptionalSections() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let creditExpiration = now.addingTimeInterval(2 * 24 * 60 * 60)
        let subscriptionExpiration = now.addingTimeInterval(10 * 24 * 60 * 60)
        let failure = QuotaRefreshPhase.failed(
            status: .unavailable("Quota service unavailable"),
            attemptedAt: now
        )
        let snapshot = QuotaSnapshot(
            provider: .claude,
            plan: "MAX",
            fiveHour: QuotaWindow(
                remainingPercent: 80,
                resetsAt: now.addingTimeInterval(3 * 60 * 60),
                durationSeconds: 10_800
            ),
            weekly: nil,
            opusWeekly: nil,
            resetCredits: 1,
            resetCreditExpirations: [creditExpiration],
            status: .available,
            fetchedAt: now
        )

        let presentation = QuotaDetailsPresentation.make(
            provider: .claude,
            snapshot: snapshot,
            refreshPhase: failure,
            expirationDate: subscriptionExpiration,
            now: now,
            calendar: calendar
        )

        XCTAssertEqual(presentation.usageWindows.map(\.label), ["5h"])
        XCTAssertEqual(presentation.resetCredits?.count, 1)
        XCTAssertEqual(presentation.resetCredits?.items.first?.countdownText, "2d")
        XCTAssertEqual(presentation.resetCredits?.countdownText, "2d")
        XCTAssertEqual(presentation.resetCredits?.status, .warning)
        XCTAssertEqual(presentation.subscription?.distanceText, "10d")
        XCTAssertEqual(presentation.refreshFailure?.label, "Refresh failed")
        XCTAssertTrue(presentation.hasContent)
    }

    func testQuotaDetailsPresentationOmitsFailureWithoutRetainedSnapshot() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let failed = QuotaRefreshPhase.failed(
            status: .unavailable("Quota service unavailable"),
            attemptedAt: now
        )

        let presentation = QuotaDetailsPresentation.make(
            provider: .codex,
            snapshot: .failure(
                provider: .codex,
                status: .unavailable("Quota service unavailable"),
                at: now
            ),
            refreshPhase: failed,
            expirationDate: now.addingTimeInterval(10 * 24 * 60 * 60),
            now: now
        )

        XCTAssertTrue(presentation.usageWindows.isEmpty)
        XCTAssertNil(presentation.resetCredits)
        XCTAssertNotNil(presentation.subscription)
        XCTAssertNil(presentation.refreshFailure)
    }

    func testResetCreditExpirationUsesNearestFutureDate() throws {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let nearest = now.addingTimeInterval(2 * 24 * 60 * 60)
        let later = now.addingTimeInterval(5 * 24 * 60 * 60)
        let expired = now.addingTimeInterval(-60)

        XCTAssertEqual(
            ResetCreditExpiration.next(in: [later, expired, nearest], after: now),
            nearest
        )
        XCTAssertNil(ResetCreditExpiration.next(in: [expired], after: now))
    }

    func testExpirationStatusesMatchLongWindowActualTimeBoundaries() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let cases: [(TimeInterval, QuotaStatus)] = [
            (-1, .critical), (0, .critical),
            (86_400, .critical), (86_401, .warning),
            (259_200, .warning), (259_201, .healthy)
        ]
        for (remaining, expected) in cases {
            let expiration = now.addingTimeInterval(remaining)
            let window = QuotaWindow(remainingPercent: 80, resetsAt: expiration, durationSeconds: 604_800)
            XCTAssertEqual(QuotaWindowResetStatus.status(for: window, fallbackLabel: "1w", now: now), expected)
            XCTAssertEqual(ResetCreditExpiration.status(for: expiration, now: now), expected)
            XCTAssertEqual(SubscriptionExpiration.status(for: expiration, now: now), expected)
        }
    }

    func testResetCreditCountdownReusesFirstTipRowAndOmitsUnknownExpiration() {
        let first = QuotaResetCreditPresentation(countdownText: "2d", absoluteExpirationText: "date", status: .warning)
        let later = QuotaResetCreditPresentation(countdownText: "5d", absoluteExpirationText: "date", status: .healthy)
        let credits = QuotaResetCreditsPresentation(count: 2, items: [first, later], status: .warning)
        XCTAssertEqual(credits.countdownText, first.countdownText)
        XCTAssertEqual(credits.status, first.status)
        XCTAssertNil(QuotaResetCreditsPresentation(count: 0, items: [], status: .unknown).countdownText)
        let unknown = QuotaResetCreditPresentation(
            countdownText: ResetCreditsCopy.expirationUnavailable,
            absoluteExpirationText: ResetCreditsCopy.expirationUnavailable,
            status: .unknown
        )
        XCTAssertNil(QuotaResetCreditsPresentation(count: 1, items: [unknown], status: .unknown).countdownText)
    }

    func testResetCreditCountStatusUsesNearestFutureExpiration() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let expired = now.addingTimeInterval(-60)
        let warning = now.addingTimeInterval(2 * 24 * 60 * 60)
        let standard = now.addingTimeInterval(8 * 24 * 60 * 60)

        XCTAssertEqual(
            ResetCreditExpiration.status(in: [standard, warning, expired], after: now),
            .warning
        )
        XCTAssertEqual(ResetCreditExpiration.status(in: [expired], after: now), .unknown)
    }

    func testCodexDetectionIncludesBundledMacAppExecutables() {
        let paths = QuotaEnvironmentDetector.fixedExecutablePaths(.codex, home: "/Users/test")

        XCTAssertTrue(paths.contains("/Applications/ChatGPT.app/Contents/Resources/codex"))
        XCTAssertTrue(paths.contains("/Applications/Codex.app/Contents/Resources/codex"))
    }

    func testCodexQuotaUsesSignedInAccountWithoutDetectedExecutable() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CodexQuotaResponseProtocol.self]
        let service = QuotaService(
            session: URLSession(configuration: configuration),
            installationCheck: { _ in false },
            thirdPartyCheck: { _ in false },
            codexAuthData: {
                Data(#"{"tokens":{"access_token":"test-token","account_id":"test-account"}}"#.utf8)
            }
        )
        let identityResolved = expectation(description: "Codex quota identity resolves")
        var resolvedIdentity: String?

        service.resolveIdentityDigest(provider: .codex) { identity in
            resolvedIdentity = identity
            identityResolved.fulfill()
        }
        wait(for: [identityResolved], timeout: 2)
        XCTAssertNotNil(resolvedIdentity)

        let refreshed = expectation(description: "Codex quota refresh completes")
        var result: QuotaRefreshResult?
        service.refresh(provider: .codex, now: Date(timeIntervalSince1970: 1_800_000_000)) { value in
            result = value
            refreshed.fulfill()
        }
        wait(for: [refreshed], timeout: 2)

        XCTAssertEqual(result?.identityDigest, resolvedIdentity)
        XCTAssertEqual(result?.snapshot.status, .available)
        XCTAssertEqual(result?.snapshot.fiveHour?.remainingPercent, 80)
    }

    func testQuotaEnablementUsesConfiguredExpirationOrCursorSwitch() throws {
        let suiteName = "QuotaFeatureTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = QuotaSettings(defaults: defaults)
        // No expiration date means the provider is disabled and hidden.
        XCTAssertFalse(settings.isEnabled(.claude))
        XCTAssertFalse(settings.isEnabled(.codex))
        XCTAssertFalse(settings.isEnabled(.cursor))
        XCTAssertNil(settings.claudeExpirationDate)
        XCTAssertNil(settings.codexExpirationDate)
        XCTAssertNil(settings.expirationDate(for: .cursor))

        settings.cursorQuotaEnabled = true
        XCTAssertTrue(QuotaSettings(defaults: defaults).isEnabled(.cursor))
        settings.cursorQuotaEnabled = false
        XCTAssertFalse(QuotaSettings(defaults: defaults).isEnabled(.cursor))

        let claudeExpiration = Date(timeIntervalSince1970: 1_800_000_000)
        let codexExpiration = Date(timeIntervalSince1970: 1_900_000_000)
        settings.claudeExpirationDate = claudeExpiration
        settings.codexExpirationDate = codexExpiration
        // Setting a date enables the provider.
        XCTAssertTrue(QuotaSettings(defaults: defaults).isEnabled(.claude))
        XCTAssertTrue(QuotaSettings(defaults: defaults).isEnabled(.codex))
        XCTAssertEqual(QuotaSettings(defaults: defaults).claudeExpirationDate, claudeExpiration)
        XCTAssertEqual(QuotaSettings(defaults: defaults).codexExpirationDate, codexExpiration)
        XCTAssertEqual(QuotaSettings(defaults: defaults).expirationDate(for: .claude), claudeExpiration)
        XCTAssertEqual(QuotaSettings(defaults: defaults).expirationDate(for: .codex), codexExpiration)

        // Clearing the date disables the provider again.
        settings.claudeExpirationDate = nil
        XCTAssertNil(QuotaSettings(defaults: defaults).claudeExpirationDate)
        XCTAssertFalse(QuotaSettings(defaults: defaults).isEnabled(.claude))
    }

    func testQuotaExpirationCountdownUsesCompactCalendarDayDistance() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = Date(timeIntervalSince1970: 1_783_756_800)

        XCTAssertEqual(
            QuotaExpirationCountdown.text(
                to: now.addingTimeInterval(3 * 24 * 60 * 60),
                now: now,
                calendar: calendar
            ),
            "3d"
        )
        XCTAssertEqual(
            QuotaExpirationCountdown.text(to: now, now: now, calendar: calendar),
            "Today"
        )
        XCTAssertEqual(
            QuotaExpirationCountdown.text(
                to: now.addingTimeInterval(-24 * 60 * 60),
                now: now,
                calendar: calendar
            ),
            "Expired 1d"
        )
        XCTAssertFalse(SubscriptionExpiration.isExpired(now, now: now, calendar: calendar))
        XCTAssertTrue(SubscriptionExpiration.isExpired(
            now.addingTimeInterval(-24 * 60 * 60),
            now: now,
            calendar: calendar
        ))
        XCTAssertEqual(
            SubscriptionExpiration.status(
                for: now.addingTimeInterval(8 * 24 * 60 * 60),
                now: now,
                calendar: calendar
            ),
            .healthy
        )
        XCTAssertEqual(
            SubscriptionExpiration.status(
                for: now.addingTimeInterval(3 * 24 * 60 * 60),
                now: now,
                calendar: calendar
            ),
            .warning
        )
        XCTAssertEqual(
            SubscriptionExpiration.status(
                for: now.addingTimeInterval(2 * 24 * 60 * 60),
                now: now,
                calendar: calendar
            ),
            .warning
        )
        XCTAssertEqual(
            SubscriptionExpiration.status(
                for: now.addingTimeInterval(2 * 24 * 60 * 60),
                now: now,
                calendar: calendar
            ),
            .warning
        )
        XCTAssertEqual(
            SubscriptionExpiration.status(
                for: now.addingTimeInterval(1 * 24 * 60 * 60),
                now: now,
                calendar: calendar
            ),
            .critical
        )
    }

    func testRefreshIntervalOptionsAndFallback() throws {
        XCTAssertEqual(
            RefreshInterval.allCases.map(\.displayName),
            ["1 min", "2 min", "5 min", "Never"]
        )
        XCTAssertEqual(RefreshInterval.defaultValue, .oneMinute)
        XCTAssertEqual(RefreshInterval.never.effectiveInterval, 60)

        let suiteName = "QuotaFeatureTests.invalidInterval.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(999, forKey: "refreshInterval")

        XCTAssertEqual(RefreshSettings(defaults: defaults).interval, .oneMinute)
    }

    func testNeverRefreshIntervalPersistsAsAValidChoice() throws {
        let suiteName = "QuotaFeatureTests.neverInterval.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = RefreshSettings(defaults: defaults)
        settings.interval = .never

        XCTAssertEqual(RefreshSettings(defaults: defaults).interval, .never)
    }

    func testRefreshIntervalMigratesLegacySettings() throws {
        let quotaSuiteName = "QuotaFeatureTests.quotaMigration.\(UUID().uuidString)"
        let quotaDefaults = try XCTUnwrap(UserDefaults(suiteName: quotaSuiteName))
        defer { quotaDefaults.removePersistentDomain(forName: quotaSuiteName) }
        quotaDefaults.set(RefreshInterval.fiveMinutes.rawValue, forKey: "quotaRefreshInterval")

        XCTAssertEqual(RefreshSettings(defaults: quotaDefaults).interval, .fiveMinutes)

        let syncSuiteName = "QuotaFeatureTests.syncMigration.\(UUID().uuidString)"
        let syncDefaults = try XCTUnwrap(UserDefaults(suiteName: syncSuiteName))
        defer { syncDefaults.removePersistentDomain(forName: syncSuiteName) }
        syncDefaults.set(30, forKey: "syncInterval")

        XCTAssertEqual(RefreshSettings(defaults: syncDefaults).interval, .oneMinute)
    }

    func testVisibleQuotaProvidersFollowAppFilter() {
        let suiteName = "QuotaFeatureTests.visibleProviders.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let quotaSettings = QuotaSettings(defaults: defaults)
        quotaSettings.claudeExpirationDate = Date(timeIntervalSince1970: 1_900_000_000)
        quotaSettings.codexExpirationDate = Date(timeIntervalSince1970: 1_900_000_000)
        quotaSettings.cursorQuotaEnabled = true
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let store = AppStore(
            database: DatabaseManager(inMemory: true),
            quotaSettings: quotaSettings,
            observeRefreshIntervalChanges: false,
            currentDateProvider: { now }
        )
        let initialClaudeState = store.quotaCardState(for: .claude)
        let initialCodexState = store.quotaCardState(for: .codex)

        store.appFilter = .all
        XCTAssertEqual(store.visibleQuotaProviders, [.claude, .codex, .cursor])

        store.appFilter = .claude
        XCTAssertEqual(store.visibleQuotaProviders, [.claude])

        store.appFilter = .codex
        XCTAssertEqual(store.visibleQuotaProviders, [.codex])

        store.appFilter = .cursor
        XCTAssertEqual(store.visibleQuotaProviders, [.cursor])
        XCTAssertEqual(store.quotaCardState(for: .claude), initialClaudeState)
        XCTAssertEqual(store.quotaCardState(for: .codex), initialCodexState)

        quotaSettings.codexExpirationDate = nil
        store.quotaProviderSettingsDidChange()
        store.appFilter = .all
        XCTAssertEqual(store.visibleQuotaProviders, [.claude, .cursor])
        XCTAssertEqual(
            store.quotaExpirationDate(for: .claude),
            quotaSettings.claudeExpirationDate
        )
        store.appFilter = .codex
        XCTAssertEqual(store.visibleQuotaProviders, [])
        XCTAssertNil(store.quotaCardState(for: .codex))

        quotaSettings.cursorQuotaEnabled = false
        store.quotaProviderSettingsDidChange()
        store.appFilter = .all
        XCTAssertEqual(store.visibleQuotaProviders, [.claude])
        store.appFilter = .cursor
        XCTAssertEqual(store.visibleQuotaProviders, [])
        XCTAssertNil(store.quotaCardState(for: .cursor))

        now = now.addingTimeInterval(60)
        quotaSettings.codexExpirationDate = Date(timeIntervalSince1970: 1_900_000_000)
        store.quotaProviderSettingsDidChange()
        XCTAssertEqual(store.quotaCardState(for: .codex)?.presentedAt, now)
    }

    func testQuotaResetFormatsStayCompactAndSingleLine() {
        let date = Date(timeIntervalSince1970: 1_783_757_400)
        let time = QuotaDateFormat.resetTime(date)
        let dateTime = QuotaDateFormat.resetDateTime(date)

        XCTAssertNotNil(time.range(of: #"^\d{2}:\d{2}$"#, options: .regularExpression))
        XCTAssertNotNil(dateTime.range(of: #"^[A-Z][a-z]{2} \d{1,2}, \d{2}:\d{2}$"#, options: .regularExpression))
        XCTAssertFalse(time.contains("\n"))
        XCTAssertFalse(dateTime.contains("\n"))
    }

    func testCodexWindowUsesServerDurationForItsLabel() {
        let weekly = QuotaWindow(
            remainingPercent: 100,
            resetsAt: Date(timeIntervalSince1970: 1_784_510_557),
            durationSeconds: 604_800
        )

        XCTAssertEqual(weekly.remainingPercent, 100)
        XCTAssertEqual(weekly.durationSeconds, 604_800)
        XCTAssertEqual(weekly.displayLabel(fallback: "5h"), "1w")
        XCTAssertTrue(weekly.usesDateTimeReset)
    }

    func testCodexResetCreditsResponseTreats429AsNotUpdated() throws {
        let response = try XCTUnwrap(HTTPURLResponse(
            url: URL(string: "https://chatgpt.com/backend-api/wham/rate-limit-reset-credits")!,
            statusCode: 429,
            httpVersion: nil,
            headerFields: nil
        ))
        let data = try JSONSerialization.data(withJSONObject: ["detail": "rate limited"])

        XCTAssertEqual(
            QuotaService.codexResetCreditsUpdate(
                data: data,
                response: response,
                now: Date(timeIntervalSince1970: 1_800_000_000)
            ),
            .notUpdated
        )
    }

    func testCodexResetCreditsResponseRequiresCompleteExpirations() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let response = try XCTUnwrap(HTTPURLResponse(
            url: URL(string: "https://chatgpt.com/backend-api/wham/rate-limit-reset-credits")!,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        ))
        let incomplete = try JSONSerialization.data(withJSONObject: [
            "available_count": 1,
            "credits": []
        ])
        XCTAssertEqual(
            QuotaService.codexResetCreditsUpdate(data: incomplete, response: response, now: now),
            .notUpdated
        )

        let expiration = now.addingTimeInterval(86_400)
        let complete = try JSONSerialization.data(withJSONObject: [
            "available_count": 1,
            "credits": [["status": "available", "expires_at": expiration.timeIntervalSince1970]]
        ])
        XCTAssertEqual(
            QuotaService.codexResetCreditsUpdate(data: complete, response: response, now: now),
            .authoritative(ResetCreditsState(count: 1, expirations: [expiration]))
        )
    }

    func testCodexResetCreditsResponseAcceptsExplicitZero() throws {
        let response = try XCTUnwrap(HTTPURLResponse(
            url: URL(string: "https://chatgpt.com/backend-api/wham/rate-limit-reset-credits")!,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        ))
        let data = try JSONSerialization.data(withJSONObject: [
            "available_count": 0,
            "credits": []
        ])

        XCTAssertEqual(
            QuotaService.codexResetCreditsUpdate(
                data: data,
                response: response,
                now: Date(timeIntervalSince1970: 1_800_000_000)
            ),
            .authoritative(ResetCreditsState(count: 0, expirations: []))
        )
    }

    func testCodexResetCreditsResponseRejectsOutOfRangeCount() throws {
        let response = try XCTUnwrap(HTTPURLResponse(
            url: URL(string: "https://chatgpt.com/backend-api/wham/rate-limit-reset-credits")!,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        ))
        let data = Data("{\"available_count\":1e100,\"credits\":[]}".utf8)

        XCTAssertEqual(
            QuotaService.codexResetCreditsUpdate(
                data: data,
                response: response,
                now: Date(timeIntervalSince1970: 1_800_000_000)
            ),
            .notUpdated
        )
    }

    func testCodexResetCreditsResponseRejectsBooleanCount() throws {
        let response = try XCTUnwrap(HTTPURLResponse(
            url: URL(string: "https://chatgpt.com/backend-api/wham/rate-limit-reset-credits")!,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        ))
        let data = try JSONSerialization.data(withJSONObject: [
            "available_count": true,
            "credits": []
        ])

        XCTAssertEqual(
            QuotaService.codexResetCreditsUpdate(
                data: data,
                response: response,
                now: Date(timeIntervalSince1970: 1_800_000_000)
            ),
            .notUpdated
        )
    }

    func testCodexResetCreditsResponseRejectsContradictoryZero() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let response = try XCTUnwrap(HTTPURLResponse(
            url: URL(string: "https://chatgpt.com/backend-api/wham/rate-limit-reset-credits")!,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        ))
        let data = try JSONSerialization.data(withJSONObject: [
            "available_count": 0,
            "credits": [["status": "available", "expires_at": now.addingTimeInterval(86_400).timeIntervalSince1970]]
        ])

        XCTAssertEqual(
            QuotaService.codexResetCreditsUpdate(data: data, response: response, now: now),
            .notUpdated
        )
    }

    func testCodexResetCreditsResponseRejectsUnrecognizedExpirationShape() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let response = try XCTUnwrap(HTTPURLResponse(
            url: URL(string: "https://chatgpt.com/backend-api/wham/rate-limit-reset-credits")!,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        ))
        let data = try JSONSerialization.data(withJSONObject: [
            "available_count": 1,
            "credits": "invalid",
            "subscription_expires_at": now.addingTimeInterval(86_400).timeIntervalSince1970
        ])

        XCTAssertEqual(
            QuotaService.codexResetCreditsUpdate(data: data, response: response, now: now),
            .notUpdated
        )
    }

    private func quotaCardSize(
        snapshot: QuotaSnapshot,
        phase: QuotaRefreshPhase
    ) -> NSSize {
        let hostingView = NSHostingView(rootView: QuotaCardRenderHarness(
            snapshot: snapshot,
            phase: phase
        ))
        hostingView.layoutSubtreeIfNeeded()
        return hostingView.fittingSize
    }
}

private final class CodexQuotaResponseProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "chatgpt.com"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url,
              url.path == "/backend-api/wham/usage",
              let response = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
              ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let data = Data(#"{"rate_limit":{"primary_window":{"used_percent":20,"limit_window_seconds":18000}},"rate_limit_reset_credits":{"available_count":0,"credits":[]}}"#.utf8)
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private struct QuotaCardRenderHarness: View {
    @State private var ownership = QuotaTipOwnership()
    let snapshot: QuotaSnapshot
    let phase: QuotaRefreshPhase

    var body: some View {
        SubscriptionQuotaCard(
            provider: .codex,
            snapshot: snapshot,
            refreshPhase: phase,
            expirationDate: Date(timeIntervalSince1970: 1_900_000_000),
            presentationDate: Date(timeIntervalSince1970: 1_800_000_000),
            tipOwnership: $ownership
        )
        .frame(width: 580)
        .environmentObject(ThemeManager.shared)
    }
}
