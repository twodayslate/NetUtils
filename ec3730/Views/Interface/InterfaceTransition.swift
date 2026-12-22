import SwiftUI

struct InterfaceElementKey: Hashable {
    enum Location { case summary, detail }
    let name: String
    let address: String?
    let location: Location
}

struct InterfaceBoundsPreference: PreferenceKey {
    static let defaultValue: [InterfaceElementKey: Anchor<CGRect>] = [:]

    static func reduce(value: inout [InterfaceElementKey: Anchor<CGRect>], nextValue: () -> [InterfaceElementKey: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, next in next })
    }
}

struct InterfaceAddressAnimation {
    let name: String
    let isOpening: Bool
    let isInteractive: Bool
    let sourceCard: CGRect
    let sourceAddresses: [String: CGRect]
    var detailCard: CGRect?
    var detailAddresses: [String: CGRect] = [:]

    init(name: String, isOpening: Bool, frames: [InterfaceElementKey: CGRect], isInteractive: Bool = false) {
        self.name = name
        self.isOpening = isOpening
        self.isInteractive = isInteractive
        sourceCard = frames[InterfaceElementKey(name: name, address: nil, location: .summary)] ?? .zero
        sourceAddresses = Dictionary(uniqueKeysWithValues: frames.compactMap { key, frame in
            guard key.name == name, key.location == .summary, let address = key.address else { return nil }
            return (address, frame)
        })
        if !isOpening { setDetailFrames(frames) }
    }

    mutating func setDetailFrames(_ frames: [InterfaceElementKey: CGRect]) {
        detailCard = frames[InterfaceElementKey(name: name, address: nil, location: .detail)]
        detailAddresses = Dictionary(uniqueKeysWithValues: frames.compactMap { key, frame in
            guard key.name == name, key.location == .detail, let address = key.address else { return nil }
            return (address, frame)
        })
    }
}

@Animatable
struct InterfaceCardShape: Shape {
    @AnimatableIgnored var source: CGRect
    @AnimatableIgnored var destination: CGRect
    @AnimatableIgnored var usesFullBounds = false
    var progress: CGFloat

    func path(in rect: CGRect) -> Path {
        guard !usesFullBounds else { return Path(rect) }
        let amount = min(max(progress, 0), 1)
        let frame = InterfaceTransitionGeometry.frame(from: source, to: destination, progress: amount)
        return RoundedRectangle(cornerRadius: 18 * (1 - amount), style: .continuous).path(in: frame)
    }
}

struct InterfaceAnimatedBackground: View {
    let transition: InterfaceAddressAnimation
    let progress: CGFloat

    var body: some View {
        InterfaceCardShape(source: transition.sourceCard,
                           destination: transition.detailCard ?? transition.sourceCard, progress: progress)
            .fill(Color(uiColor: .systemBackground))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

@Animatable
struct InterfaceDetailReveal: ViewModifier, Animatable {
    var progress: CGFloat

    func body(content: Content) -> some View {
        // Clear the labels before the addresses travel through their positions.
        content.opacity(Double(min(max((progress - 0.8) / 0.2, 0), 1)))
    }
}

struct InterfaceAnimatedAddresses: View {
    let transition: InterfaceAddressAnimation
    let progress: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(transition.sourceAddresses.keys.sorted(), id: \.self) { address in
                if let source = transition.sourceAddresses[address] {
                    let destination = transition.detailAddresses[address] ?? source
                    let frame = InterfaceTransitionGeometry.frame(from: source, to: destination, progress: progress)
                    InterfaceAddressLabel(address: address)
                        .frame(width: frame.width, height: frame.height, alignment: .leading)
                        .position(x: frame.midX, y: frame.midY)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private enum InterfaceTransitionGeometry {
    static func frame(from source: CGRect, to destination: CGRect, progress: CGFloat) -> CGRect {
        let amount = min(max(progress, 0), 1)
        return CGRect(x: source.minX + (destination.minX - source.minX) * amount,
                      y: source.minY + (destination.minY - source.minY) * amount,
                      width: source.width + (destination.width - source.width) * amount,
                      height: source.height + (destination.height - source.height) * amount)
    }
}
