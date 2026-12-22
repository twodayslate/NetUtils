import NetUtils
import SwiftUI

struct InterfaceListView: View {
    @Bindable var state: InterfacePageState
    @ObservedObject var model: ReachabilityModel
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var geometryCache = InterfaceGeometryCache()
    @State private var addressAnimation: InterfaceAddressAnimation?
    @State private var transitionProgress: CGFloat = 0
    @State private var isTrackingDismissal = false
    @State private var permissionSheet: WiFiPermissionExplanation?
    @State private var pendingPermissionAction: WiFiPermissionExplanation?
    @State private var isVisible = false
    @State private var hasExplainedPermissionForVisit = false

    init(state: InterfacePageState) {
        self.state = state
        model = state.model
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            InterfaceCardsView(state: state, model: model,
                               hidesSelectedCard: !reduceMotion, open: openInterface)
                .opacity(reduceMotion && state.selectedInterface != nil ? 0 : 1)
                .allowsHitTesting(state.selectedInterface == nil)
                .accessibilityHidden(state.selectedInterface != nil)

            if let addressAnimation {
                InterfaceAnimatedBackground(transition: addressAnimation, progress: transitionProgress)
                    .clipped()
                    .zIndex(1)
            }

            if let name = state.selectedInterface {
                InterfaceView(model: model, name: name, isAnimatingAddresses: addressAnimation != nil)
                    .modifier(InterfaceDetailReveal(progress: addressAnimation == nil ? 1 : transitionProgress))
                    .mask {
                        if let addressAnimation {
                            InterfaceCardShape(source: addressAnimation.sourceCard,
                                               destination: addressAnimation.detailCard ?? addressAnimation.sourceCard,
                                               progress: transitionProgress)
                        } else {
                            Rectangle().ignoresSafeArea()
                        }
                    }
                    .scrollDisabled(addressAnimation != nil)
                    .transition(reduceMotion ? .opacity : .identity)
                    .accessibilityAction(.escape, closeInterface)
                    .modifier(InterfaceBackGesture(changed: updateInteractiveDismissal,
                                                   ended: finishInteractiveDismissal,
                                                   cancelled: cancelInteractiveDismissal))
                    // Apply the layer order outside the custom modifiers so the surface cannot cover the details.
                    .zIndex(2)
            }

            if let addressAnimation {
                InterfaceAnimatedAddresses(transition: addressAnimation, progress: transitionProgress)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .clipped()
                    .zIndex(3)
                    .task(id: addressAnimation.detailCard != nil) {
                        guard addressAnimation.detailCard != nil, !addressAnimation.isInteractive else { return }
                        await Task.yield()
                        animateAddresses(expanded: addressAnimation.isOpening)
                    }
            }
        }
        .overlayPreferenceValue(InterfaceBoundsPreference.self) { anchors in
            GeometryReader { geometry in
                let frames = anchors.mapValues { geometry[$0] }
                Color.clear
                    .onChange(of: frames, initial: true) { _, frames in updateTransitionFrames(frames) }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        // Preserve the scroll view's rendering beneath the native navigation and tab bars.
        .background(Color(UIColor.systemGroupedBackground))
        .onAppear {
            isVisible = true
            updatePermissionPresentation()
        }
        .onDisappear {
            isVisible = false
            hasExplainedPermissionForVisit = false
            permissionSheet = nil
        }
        .onChange(of: model.connection) { _, _ in
            updatePermissionPresentation()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            model.reload()
            if model.permissionExplanation == nil { permissionSheet = nil }
        }
        .sheet(item: $permissionSheet, onDismiss: performPendingPermissionAction) { explanation in
            WiFiPermissionSheet(explanation: explanation) {
                pendingPermissionAction = explanation
                permissionSheet = nil
            }
        }
        .listStyle(.plain)
        .navigationBarBackButtonHidden(state.selectedInterface != nil)
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle(state.selectedInterface ?? String(localized: "Interfaces"))
        .toolbar {
            if state.selectedInterface != nil {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Interfaces", systemImage: "chevron.backward", action: closeInterface)
                        .labelStyle(.iconOnly)
                        .accessibilityIdentifier("interface-back")
                }
            }
            if state.selectedInterface == nil {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: InterfaceDisplayFormat.report(
                        model.networkInterfaces.filter { state.filter.includes($0) },
                        wifiInterfaces: model.wifiInterfaceNames, systemBootDate: model.systemBootDate
                    )) {
                        Label("Share Interfaces", systemImage: "square.and.arrow.up")
                    }
                }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(action: {
                    model.reload()
                }, label: {
                    Label("Reload", systemImage: "arrow.clockwise")
                })
            }
        }
    }

    private func openInterface(_ name: String) {
        guard addressAnimation == nil else { return }
        permissionSheet = nil
        if reduceMotion {
            withAnimation(.easeInOut(duration: 0.18)) { state.selectedInterface = name }
        } else {
            transitionProgress = 0
            addressAnimation = InterfaceAddressAnimation(name: name, isOpening: true, frames: geometryCache.frames)
            state.selectedInterface = name
        }
    }

    private func closeInterface() {
        guard addressAnimation == nil, let name = state.selectedInterface else { return }
        if reduceMotion {
            withAnimation(.easeInOut(duration: 0.18)) { state.selectedInterface = nil }
        } else {
            transitionProgress = 1
            addressAnimation = InterfaceAddressAnimation(name: name, isOpening: false, frames: geometryCache.frames)
        }
    }

    private func updateInteractiveDismissal(translation: CGFloat, width: CGFloat) {
        guard !reduceMotion, width > 0, let name = state.selectedInterface else { return }
        if addressAnimation == nil {
            addressAnimation = InterfaceAddressAnimation(name: name, isOpening: false, frames: geometryCache.frames,
                                                         isInteractive: true)
            isTrackingDismissal = true
        }
        guard isTrackingDismissal else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            transitionProgress = 1 - min(max(translation / (width * 0.85), 0), 1)
        }
    }

    private func finishInteractiveDismissal(_ shouldClose: Bool) {
        if reduceMotion {
            if shouldClose { closeInterface() }
            return
        }
        guard isTrackingDismissal else { return }
        isTrackingDismissal = false
        animateAddresses(expanded: !shouldClose)
    }

    private func cancelInteractiveDismissal() {
        guard isTrackingDismissal else { return }
        finishInteractiveDismissal(false)
    }

    private func updateTransitionFrames(_ frames: [InterfaceElementKey: CGRect]) {
        geometryCache.frames = frames
        guard var transition = addressAnimation, transition.isOpening, transition.detailCard == nil,
              frames[InterfaceElementKey(name: transition.name, address: nil, location: .detail)] != nil else { return }
        transition.setDetailFrames(frames)
        addressAnimation = transition
    }

    private func animateAddresses(expanded: Bool) {
        let duration = addressAnimation?.isInteractive == true ? 0.28 : 0.4
        withAnimation(.spring(duration: duration, bounce: 0)) {
            transitionProgress = expanded ? 1 : 0
        } completion: {
            if !expanded { state.selectedInterface = nil }
            addressAnimation = nil
        }
    }

    private func updatePermissionPresentation() {
        guard isVisible, state.selectedInterface == nil else { return }
        model.reload()
        guard !hasExplainedPermissionForVisit,
              model.connection == .wifi,
              let explanation = model.permissionExplanation
        else { return }

        hasExplainedPermissionForVisit = true
        permissionSheet = explanation
    }

    private func performPendingPermissionAction() {
        let action = pendingPermissionAction
        pendingPermissionAction = nil
        guard isVisible, let action else { return }

        if action == .request {
            model.requestWiFiInformationAccess()
        } else if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
            openURL(settingsURL)
        }
    }
}

private struct InterfaceCardsView: View {
    @Bindable var state: InterfacePageState
    @ObservedObject var model: ReachabilityModel
    let hidesSelectedCard: Bool
    let open: (String) -> Void

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Display Mode")
                        .font(.subheadline)
                    Spacer()
                    Picker("Display Mode", selection: $state.filter) {
                        ForEach(InterfaceDisplayMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("interface-display-mode")
                }

                let interfaces = model.networkInterfaces.filter { state.filter.includes($0) }
                if interfaces.isEmpty {
                    ContentUnavailableView("No Interfaces", systemImage: "network",
                                           description: Text("No network interfaces match this display mode."))
                }
                ForEach(interfaces) { interface in
                    InterfaceSummaryView(interface: interface,
                                         isSelected: hidesSelectedCard && state.selectedInterface == interface.name) {
                        open(interface.name)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
        .refreshable { model.reload() }
        .safeAreaBar(edge: .bottom, spacing: 0) {
            InterfaceConnectionBarView(model: model)
        }
    }
}

private struct InterfaceBackGesture: ViewModifier {
    let changed: (CGFloat, CGFloat) -> Void
    let ended: (Bool) -> Void
    let cancelled: () -> Void
    @Environment(\.layoutDirection) private var layoutDirection
    @GestureState private var isDragging = false
    @State private var isEdgeDrag = false
    @State private var width: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .simultaneousGesture(
                DragGesture(minimumDistance: 12)
                    .updating($isDragging) { _, isDragging, _ in isDragging = true }
                    .onChanged { value in
                        let isRightToLeft = layoutDirection == .rightToLeft
                        let leadingDistance = isRightToLeft ? width - value.startLocation.x : value.startLocation.x
                        let translation = isRightToLeft ? -value.translation.width : value.translation.width
                        if !isEdgeDrag {
                            guard leadingDistance < 24, translation > abs(value.translation.height) else { return }
                            isEdgeDrag = true
                        }
                        changed(translation, width)
                    }
                    .onEnded { value in
                        guard isEdgeDrag else { return }
                        isEdgeDrag = false
                        let direction: CGFloat = layoutDirection == .rightToLeft ? -1 : 1
                        let translation = value.translation.width * direction
                        let predicted = value.predictedEndTranslation.width * direction
                        ended(translation > width * 0.3 || predicted > width * 0.55)
                    }
            )
            .onChange(of: isDragging) { _, isDragging in
                if !isDragging {
                    isEdgeDrag = false
                    cancelled()
                }
            }
    }
}

@Observable
@MainActor
final class InterfacePageState {
    let model = ReachabilityModel()
    var filter = InterfaceDisplayMode.all
    var selectedInterface: String?
}

enum InterfaceDisplayMode: String, CaseIterable, Identifiable {
    case all, up, down

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .all: "All Interfaces"
        case .up: "Enabled (Up)"
        case .down: "Disabled (Down)"
        }
    }

    func includes(_ interface: NetworkInterfaceSnapshot) -> Bool {
        switch self {
        case .all: true
        case .up: interface.isUp
        case .down: !interface.isUp
        }
    }
}

/// Geometry changes while scrolling. Cache it without invalidating the entire interface page on every frame.
@MainActor
private final class InterfaceGeometryCache {
    var frames: [InterfaceElementKey: CGRect] = [:]
}
