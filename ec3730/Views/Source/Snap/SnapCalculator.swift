import Foundation

struct SnapPointCalculator<State: SnapState> {
    struct SnapResult {
        let state: State
        let offset: CGFloat
        let contentHeight: CGFloat
    }

    let results: [SnapResult]

    func callAsFunction(state: State) -> SnapResult {
        if let result = results.first(where: { $0.state == state }) { return result }
        let height = results.first.map { $0.offset + $0.contentHeight } ?? 0
        return SnapResult(state: .invisibleState, offset: height, contentHeight: 0)
    }

    /// Use the projected movement for momentum; small drags settle at the nearest stop.
    func callAsFunction(
        current: SnapResult, translation: CGFloat, predictedTranslation: CGFloat
    ) -> SnapResult {
        let projectedOffset = current.offset + translation + (predictedTranslation - translation) * 0.35
        return results.min { abs($0.offset - projectedOffset) < abs($1.offset - projectedOffset) } ?? current
    }
}

extension SnapPointCalculator {
    struct Input {
        let state: State
        let point: SnapPoint
    }

    init(snaps: [Input], height: CGFloat) {
        let height = max(0, height)
        results = snaps.map { input in
            let offset = min(height, max(0, input.point.offset(deviceHeight: height)))
            return SnapResult(state: input.state, offset: offset, contentHeight: height - offset)
        }.sorted { $0.offset < $1.offset }
    }
}

private extension SnapPoint {
    func offset(deviceHeight: CGFloat) -> CGFloat {
        switch self {
        case let .fraction(fraction):
            return deviceHeight * (1 - fraction)
        case let .height(height):
            return deviceHeight - height
        case let .paddingToTop(offset):
            return offset
        }
    }
}
