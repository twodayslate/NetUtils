import SwiftUI

/// A single, persistent surface. Only its height changes between resting positions.
struct SnapDrawer<StateType: SnapState, Footer: View, Content: View>: View {
    let snaps: [SnapPointCalculator<StateType>.Input]
    let height: CGFloat
    let collapsedHeight: CGFloat
    @Binding var state: StateType
    @ViewBuilder var footer: Footer
    @ViewBuilder var content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var dragTranslation: CGFloat = 0

    var body: some View {
        let calculator = SnapPointCalculator(snaps: snaps, height: height)
        let current = calculator(state: state)
        let offset = resistedOffset(current.offset + dragTranslation, calculator: calculator)
        let panelHeight = max(collapsedHeight, height - offset)
        let isContentVisible = panelHeight > collapsedHeight + 1
        let cornerRadius = max(28, 44 - (panelHeight - collapsedHeight) * 0.1)

        let panel = VStack(spacing: 0) {
            Button(action: toggleExpanded) {
                Capsule()
                    .fill(.secondary.opacity(0.5))
                    .frame(width: 36, height: 5)
                    .frame(maxWidth: .infinity)
                    .frame(height: 24)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Source panel")
            .accessibilityValue(state == calculator.results.last?.state ? "Collapsed" : "Expanded")
            .accessibilityHint("Tap to expand or collapse, or drag to resize")
            .accessibilityIdentifier("source-panel-handle")
            .accessibilityAdjustableAction { direction in
                adjust(direction, calculator: calculator)
            }
            .highPriorityGesture(
                DragGesture(minimumDistance: 3, coordinateSpace: .global)
                    .updating($dragTranslation) { value, translation, transaction in
                        transaction.animation = nil
                        translation = value.translation.height
                    }
                    .onEnded { value in
                        let result = calculator(current: current,
                                                translation: value.translation.height,
                                                predictedTranslation: value.predictedEndTranslation.height)
                        withAnimation(snapAnimation) { state = result.state }
                    }
            )

            content
                .frame(height: max(0, panelHeight - collapsedHeight), alignment: .top)
                .clipped()
                .allowsHitTesting(isContentVisible)
                .accessibilityHidden(!isContentVisible)

            footer
                .frame(height: collapsedHeight - 24)
        }
        .frame(height: panelHeight, alignment: .top)
        .clipShape(.rect(cornerRadius: cornerRadius))

        // Isolate the material from the controls so it cannot blur or intercept them.
        GlassEffectContainer(spacing: 8) {
            Color.clear
                .frame(height: panelHeight)
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: cornerRadius))
        }
        .overlay(alignment: .top) { panel }
        .animation(dragTranslation == 0 ? snapAnimation : nil, value: panelHeight)
        .frame(maxHeight: .infinity, alignment: .bottom)
    }

    private var snapAnimation: Animation {
        reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.38, dampingFraction: 0.86)
    }

    private func resistedOffset(_ offset: CGFloat, calculator: SnapPointCalculator<StateType>) -> CGFloat {
        let minimum = calculator.results.first?.offset ?? 0
        let maximum = calculator.results.last?.offset ?? 0
        if offset < minimum {
            return minimum - min(20, (minimum - offset) * 0.15)
        }
        if offset > maximum {
            return maximum + min(20, (offset - maximum) * 0.15)
        }
        return offset
    }

    private func toggleExpanded() {
        let calculator = SnapPointCalculator(snaps: snaps, height: height)
        guard let collapsed = calculator.results.last else { return }
        withAnimation(snapAnimation) {
            state = state == collapsed.state ? .largeState : collapsed.state
        }
    }

    private func adjust(
        _ direction: AccessibilityAdjustmentDirection, calculator: SnapPointCalculator<StateType>
    ) {
        guard let index = calculator.results.firstIndex(where: { $0.state == state }) else { return }
        let next = direction == .increment ? max(0, index - 1) : min(calculator.results.count - 1, index + 1)
        withAnimation(snapAnimation) { state = calculator.results[next].state }
    }
}
