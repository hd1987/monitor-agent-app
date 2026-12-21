import SwiftUI

struct PopoverView: View {
    @EnvironmentObject private var panel: PanelPresentationState
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var theme: ThemeManager
    let onOpenGeneralSettings: () -> Void
    let onResetPanelPosition: () -> Void
    let onOpenRequests: () -> Void
    @State private var activeStatCardTip: StatCardTip?
    @State private var isTimeRangePopoverPresented = false

    var body: some View {
        VStack(spacing: 0) {
            FilterBar(
                onOpenGeneralSettings: onOpenGeneralSettings,
                onResetPanelPosition: onResetPanelPosition,
                isTimeRangePopoverPresented: $isTimeRangePopoverPresented
            )
            if store.hasEnabledAgents {
                StatCardsView(
                    activeTip: $activeStatCardTip,
                    onOpenRequests: onOpenRequests
                )
                    .zIndex(StatCardTipLayer.zIndex(for: activeStatCardTip))
                HeatmapView()
                    .allowsHitTesting(activeStatCardTip == nil)
                ModelDistributionView()
                SubscriptionQuotaView(settings: store.quotaSettings, tipOwnership: $panel.quotaTip)
            } else {
                ContentUnavailableView {
                    Label("No Agents Monitored", systemImage: "waveform.slash")
                } description: {
                    Text("Enable at least one Agent in General Settings.")
                } actions: {
                    Button("Open General Settings") {
                        onOpenGeneralSettings()
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 360)
            }
        }
        .frame(width: MainPanelDesign.width)
        .mainPanelRefreshProgress(
            isRefreshing: store.isRefreshInProgress,
            tint: theme.selectedControlAccent
        )
        .clipShape(
            RoundedRectangle(
                cornerRadius: MainPanelDesign.cornerRadius,
                style: .continuous
            )
        )
        .onChange(of: store.appFilter) { panel.quotaTip = QuotaTipOwnership() }
        .onChange(of: store.hasEnabledAgents) {
            if !store.hasEnabledAgents { panel.quotaTip = QuotaTipOwnership() }
        }
        .disabled(panel.quotaTip.editingDate != nil)
        .allowsHitTesting(panel.quotaTip.editingDate == nil)
        .accessibilityHidden(panel.quotaTip.editingDate != nil)
        .overlayPreferenceValue(QuotaEditorAnchor.self) { anchor in
            if let anchor, let date = panel.quotaTip.editingDate,
               let provider = panel.quotaTip.owner?.provider {
                GeometryReader { proxy in
                    let bottom = proxy[anchor]
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { panel.quotaTip = QuotaTipOwnership() }
                        .accessibilityHidden(true)
                    QuotaDateEditor(
                        provider: provider, date: date, settings: store.quotaSettings,
                        tip: $panel.quotaTip, displayedMonth: date
                    )
                    .fixedSize()
                    .onGeometryChange(for: CGRect.self) { geometry in
                        geometry.frame(in: .named("quotaPanel"))
                    } action: { frame in
                        if panel.quotaTip.editingDate != nil { panel.quotaTip.editorFrame = frame }
                    }
                    .frame(width: proxy.size.width, height: bottom.y, alignment: .bottomLeading)
                    .offset(x: bottom.x - QuotaCardLayout.detailsTipWidth / 2,
                            y: -QuotaCardLayout.tipHoverBridgeHeight)
                }
            }
        }
        .coordinateSpace(name: "quotaPanel")
        .onContinuousHover { phase in
            guard panel.quotaTip.editingDate == nil, let frame = panel.quotaTip.editorFrame else { return }
            if case .active(let point) = phase, frame.contains(point) { return }
            panel.quotaTip = QuotaTipOwnership()
        }
        .preferredColorScheme(theme.colorScheme)
        .overlay {
            if isTimeRangePopoverPresented {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        isTimeRangePopoverPresented = false
                    }
                    .accessibilityHidden(true)
            }
        }
    }
}
