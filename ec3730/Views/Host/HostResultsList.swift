import Combine
import SwiftUI
import UIKit

/// UIKit owns scrolling, row reuse, and measured heights. No cell contains a lazy stack.
struct HostResultsList: UIViewControllerRepresentable {
    var sections: [HostViewSection]
    var willPresentResult: () -> Void = {}
    var preamble: AnyView?
    var header: (HostViewSection) -> AnyView
    var lookupURL: URL?
    var lookupCost: Int = 0
    var toolOverrides: HostToolPreferences
    var demoSheet: DemoSheet
    var bottomOverlayHeight: CGFloat
    var bottomEdgeInteraction: UIScrollEdgeElementContainerInteraction
    var isCoveredByOnboarding = false
    var guideStep: HostOnboardingStep?
    var guidePin: HostOnboardingPin = .bottom
    var guideHeight: CGFloat = 0
    @Environment(\.selectedScreen) private var selectedScreen

    func makeUIViewController(context _: Context) -> HostResultsController {
        HostResultsController()
    }

    func updateUIViewController(_ controller: HostResultsController, context _: Context) {
        controller.update(self, selectedScreen: selectedScreen)
    }
}

/// Positional identities avoid serializing a complete nested result just to identify a row.
struct HostResultRowID: Hashable {
    var section: String
    var path: [Int]
}

struct HostResultRow {
    var id: HostResultRowID
    var value: CopyCellType
    var depth: Int

    static func flattened(_ contents: [CopyCellType], section: String,
                          collapsed: Set<HostResultRowID>, path: [Int] = []) -> [Self] {
        contents.enumerated().flatMap { index, value -> [Self] in
            let rowPath = path + [index]
            let id = HostResultRowID(section: section, path: rowPath)
            var rows = [Self(id: id, value: value, depth: path.count)]
            if case let .multiple(_, children) = value, !collapsed.contains(id) {
                rows += flattened(children, section: section, collapsed: collapsed, path: rowPath)
            }
            return rows
        }
    }
}

@MainActor
final class HostResultsController: UIViewController, UITableViewDelegate {
    private enum Item: Hashable {
        case preamble, start, end
        case header(String), purchase(String)
        case result(HostResultRowID)
    }

    private struct SectionState: Equatable {
        var resultID: HostViewSection.ResultID
        var expanded: Bool
        var canQuery: Bool
        var creditCost: Int
        var lookupCost: Int
    }

    private let table = UITableView(frame: .zero, style: .insetGrouped)
    private var dataSource: UITableViewDiffableDataSource<String, Item>!
    private var configuration: HostResultsList?
    private var selectedScreen: Binding<ScreenId> = .constant(.host)
    private var sections: [String: HostViewSection] = [:]
    private var rows: [HostResultRowID: HostResultRow] = [:]
    private var cachedRows: [String: [HostResultRow]] = [:]
    private var sectionStates: [String: SectionState] = [:]
    private var changedContent: Set<String> = []
    private var changedItems: Set<Item> = []
    private var measuredHeights: [Item: CGFloat] = [:]
    private var measuredWidth: CGFloat = 0
    private var subscriptions: [String: AnyCancellable] = [:]
    private var preferencesSubscription: AnyCancellable?
    private var storeSubscription: AnyCancellable?
    private var subscribedModels: [String: ObjectIdentifier] = [:]
    private var refreshScheduled = false
    private var guideSection: String?
    private var pendingGuideScroll = false
    private var guideAnchor: Item?
    private var guideSizing: AnyCancellable?

    override func loadView() {
        view = UIView()
        table.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        table.backgroundColor = .clear
        table.accessibilityIdentifier = "host-results-list"
        table.separatorStyle = .none
        table.rowHeight = UITableView.automaticDimension
        table.estimatedRowHeight = 64
        // Section spacers have fixed heights; default grouped estimates add extra gaps.
        table.estimatedSectionHeaderHeight = 0
        table.estimatedSectionFooterHeight = 0
        table.sectionHeaderTopPadding = 0
        table.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)
        table.selfSizingInvalidation = .enabledIncludingConstraints
        table.keyboardDismissMode = .onDrag
        table.topEdgeEffect.style = .soft
        table.bottomEdgeEffect.style = .soft
        table.delegate = self
        table.register(UITableViewCell.self, forCellReuseIdentifier: "result")
        dataSource = UITableViewDiffableDataSource(tableView: table) { [weak self] table, indexPath, item in
            let cell = table.dequeueReusableCell(withIdentifier: "result", for: indexPath)
            self?.configure(cell, item: item)
            return cell
        }
        preferencesSubscription = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.scheduleRefresh() }
        storeSubscription = StoreKitModel.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.scheduleRefresh() }
    }

    func update(_ configuration: HostResultsList, selectedScreen: Binding<ScreenId>) {
        loadViewIfNeeded()
        if self.configuration?.guideStep != configuration.guideStep {
            guideAnchor = nil
            pendingGuideScroll = true
        }
        self.configuration = configuration
        // SwiftUI manages the controller's root view. Keep the table and its scroll
        // position, but detach it so covered cells cannot receive accessibility focus.
        if configuration.isCoveredByOnboarding {
            guideSizing = nil
            if table.superview != nil {
                setContentScrollView(nil, for: .all)
                table.removeFromSuperview()
            }
        } else if table.superview == nil {
            table.frame = view.bounds
            view.addSubview(table)
            setContentScrollView(table, for: .all)
        }
        // SwiftUI's safeAreaBar positions the query controls, while UIKit owns
        // the scroll insets of this full-height representable.
        if additionalSafeAreaInsets.bottom != configuration.bottomOverlayHeight {
            additionalSafeAreaInsets.bottom = configuration.bottomOverlayHeight
        }
        configuration.bottomEdgeInteraction.scrollView = table
        configuration.bottomEdgeInteraction.edge = .bottom
        self.selectedScreen = selectedScreen
        let models = Dictionary(uniqueKeysWithValues: configuration.sections.map { ($0.id, ObjectIdentifier($0.sectionModel)) })
        if models != subscribedModels {
            let visible = Set(models.keys)
            cachedRows = cachedRows.filter { visible.contains($0.key) }
            // Preserve subscriptions for unchanged models so section changes cannot
            // cancel content updates already queued for delivery on the main thread.
            subscriptions = subscriptions.filter { subscribedModels[$0.key] == models[$0.key] }
            for section in configuration.sections where subscribedModels[section.id] != models[section.id] {
                subscriptions[section.id] = section.sectionModel.$content.dropFirst()
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self] _ in self?.contentDidChange(in: section.id) }
            }
            subscribedModels = models
        }
        refresh()
    }

    private func contentDidChange(in section: String) {
        cachedRows[section] = nil
        changedContent.insert(section)
        measuredHeights = measuredHeights.filter { item, _ in
            if case let .result(id) = item { return id.section != section }
            return item != .header(section) && item != .purchase(section)
        }
        scheduleRefresh()
    }

    private func scheduleRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            refreshScheduled = false
            refresh()
        }
    }

    private func refresh() {
        guard let configuration else { return }
        sections = Dictionary(uniqueKeysWithValues: configuration.sections.map { ($0.id, $0) })
        var snapshot = NSDiffableDataSourceSnapshot<String, Item>()
        var nextStates: [String: SectionState] = [:]
        var reconfigure = changedItems
        changedItems.removeAll()
        let target = configuration.guideStep?.resultSection(in: configuration.sections)?.id
        if guideSection != target {
            if let guideSection { reconfigure.insert(.header(guideSection)) }
            if let target { reconfigure.insert(.header(target)) }
            guideSection = target
            guideAnchor = nil
            pendingGuideScroll = true
        }
        updateGuideInsets(height: configuration.guideHeight, pin: configuration.guidePin)
        if pendingGuideScroll { view.setNeedsLayout() }
        let defaults = HostToolPreferences.load(from: .standard)
        rows.removeAll(keepingCapacity: true)
        #if DEBUG
            if HostScrollReproduction.includesAllCards {
                snapshot.appendSections(["scroll-start"])
                snapshot.appendItems([.start])
            }
        #endif
        if configuration.preamble != nil {
            snapshot.appendSections(["preamble"])
            snapshot.appendItems([.preamble])
            reconfigure.insert(.preamble)
        }
        for section in configuration.sections {
            snapshot.appendSections([section.id])
            snapshot.appendItems([.header(section.id)])
            let expanded = section.isReplay ? section.isExpanded :
                UserDefaults.standard.object(forKey: HostViewSection.expansionKey(section.sectionModel)) as? Bool ?? true
            let model = section.sectionModel
            let settings = model.service.hostTool.map {
                configuration.toolOverrides.configuration(for: $0, inheriting: defaults)
            }
            let canQuery = model.usesFreeCache(for: configuration.lookupURL, configuration: settings) || model.canQuery
            let state = SectionState(resultID: section.resultID, expanded: expanded, canQuery: canQuery,
                                     creditCost: model.creditCost(for: configuration.lookupURL, configuration: settings),
                                     lookupCost: configuration.lookupCost)
            nextStates[section.id] = state
            if let previous = sectionStates[section.id], previous != state {
                reconfigure.insert(.header(section.id))
                reconfigure.insert(.purchase(section.id))
                measuredHeights[.header(section.id)] = nil
                measuredHeights[.purchase(section.id)] = nil
                if previous.resultID != state.resultID {
                    cachedRows[section.id] = nil
                    changedContent.insert(section.id)
                }
            }
            guard expanded, model.lookupFailure == nil, !model.hasNoRecords else { continue }
            if !canQuery, state.creditCost > 0, model.content.isEmpty, model.dataFeed is DataFeedPurchaseProtocol {
                snapshot.appendItems([.purchase(section.id)])
            } else {
                let flattened: [HostResultRow]
                if let cached = cachedRows[section.id] {
                    flattened = cached
                } else {
                    flattened = HostResultRow.flattened(model.content, section: section.id, collapsed: model.collapsedGroups)
                    cachedRows[section.id] = flattened
                }
                for row in flattened { rows[row.id] = row }
                let items = flattened.map { Item.result($0.id) }
                snapshot.appendItems(items)
                if changedContent.contains(section.id) { reconfigure.formUnion(items) }
            }
        }
        #if DEBUG
            if HostScrollReproduction.includesAllCards {
                snapshot.appendSections(["scroll-end"])
                snapshot.appendItems([.end])
            }
        #endif
        sectionStates = nextStates
        changedContent.removeAll()
        let previous = dataSource.snapshot()
        let existing = Set(previous.itemIdentifiers)
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { existing.contains($0) && reconfigure.contains($0) })
        let changed = previous.sectionIdentifiers != snapshot.sectionIdentifiers
            || previous.itemIdentifiers != snapshot.itemIdentifiers
            || !snapshot.reconfiguredItemIdentifiers.isEmpty
        HostScrollDiagnostics.recordRefresh(rows: rows.count, reconfigured: snapshot.reconfiguredItemIdentifiers.count, applied: changed)
        // Input edits and unrelated defaults notifications must not rebuild every
        // visible SwiftUI cell or ask UIKit to repeat an unchanged snapshot.
        guard changed else { return }
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func configure(_ cell: UITableViewCell, item: Item) {
        guard let configuration else { return }
        HostScrollDiagnostics.recordCellConfiguration()
        cell.selectionStyle = .none
        cell.accessoryType = .none
        cell.accessibilityIdentifier = nil
        cell.backgroundColor = .secondarySystemGroupedBackground
        var content: AnyView
        switch item {
        case .preamble:
            cell.backgroundColor = .clear
            content = configuration.preamble ?? AnyView(EmptyView())
        case .start, .end:
            cell.backgroundColor = .clear
            content = AnyView(Text(item == .start ? "Start of expanded host results" : "End of expanded host results")
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier(item == .start ? "host-scroll-start" : "host-scroll-end"))
        case let .header(id):
            guard let section = sections[id] else { return }
            let listHeader = section.listHeader(willPresent: configuration.willPresentResult)
            let header = configuration.header(listHeader)
            if id == guideSection {
                cell.accessibilityIdentifier = "host-guide-highlight"
                content = AnyView(header.overlay {
                    RoundedRectangle(cornerRadius: 23)
                        .fill(Color.accentColor.opacity(0.09))
                        .strokeBorder(Color.accentColor.opacity(0.8), lineWidth: 1.5)
                        .padding(3)
                        .allowsHitTesting(false)
                })
            } else {
                content = header
            }
        case let .purchase(id):
            guard let section = sections[id], let feed = section.sectionModel.dataFeed as? DataFeedPurchaseProtocol else { return }
            let model = section.sectionModel
            let settings = model.service.hostTool.map {
                configuration.toolOverrides.configuration(for: $0, inheriting: HostToolPreferences.load(from: .standard))
            }
            content = AnyView(PurchaseCellView(group: feed.purchaseGroup, sectionModel: model, lookupCost: configuration.lookupCost)
                .environment(\.hostToolCreditCost, model.creditCost(for: configuration.lookupURL, configuration: settings))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("host-purchase-\(model.service.name)"))
        case let .result(id):
            guard let row = rows[id] else { return }
            if let native = textConfiguration(for: row) {
                cell.contentConfiguration = native
                return
            }
            if case let .multiple(title, _) = row.value {
                guard let section = sections[id.section] else { return }
                let model = section.sectionModel
                content = AnyView(HostResultGroupHeader(title: title, value: row.value,
                                                        willShare: configuration.willPresentResult,
                                                        expanded: Binding(get: {
                                                            !model.collapsedGroups.contains(id)
                                                        }, set: { [weak self] expanded in
                                                            guard let self, sections[id.section]?.sectionModel === model else { return }
                                                            if expanded { model.collapsedGroups.remove(id) } else { model.collapsedGroups.insert(id) }
                                                            cachedRows[id.section] = nil
                                                            changedItems.insert(.result(id))
                                                            refresh()
                                                        })).id(section.resultID))
            } else {
                content = AnyView(CopyCellTypeView(type: row.value,
                                                   willShare: configuration.willPresentResult))
            }
            content = AnyView(content.padding(.leading, CGFloat(row.depth) * 16))
        }
        cell.contentConfiguration = UIHostingConfiguration {
            content
                .id(item)
                .environmentObject(configuration.demoSheet)
                .environment(\.selectedScreen, selectedScreen)
                .environment(\.informationBackground, Color(uiColor: .secondarySystemGroupedBackground))
        }
        .margins(.all, 0)
        .minSize(height: 1)
    }

    /// Plain labels do not need a SwiftUI view graph or presentation state per row.
    /// Keep hosting for expandable groups, interactive values, and custom content.
    private func textConfiguration(for row: HostResultRow) -> HostTextConfiguration? {
        let title: String?
        let value: String
        let style: CopyCellStyleConfig
        switch row.value {
        case let .row(label, detail, configuration):
            (title, value, style) = (label, detail, configuration)
        case let .content(detail, configuration):
            (title, value, style) = (nil, detail, configuration)
        default:
            return nil
        }
        let color: UIColor = switch style.detailStyle {
        case .gray: .gray
        case .accent: table.tintColor
        case .label: .label
        }
        let top: CGFloat
        let bottom: CGFloat
        switch style.paddingStyle {
        case .standard: (top, bottom) = (16, 16)
        case let .horizontalWithTop(value): (top, bottom) = (value, 0)
        }
        return HostTextConfiguration(title: title, value: value, detailColor: color,
                                     margins: NSDirectionalEdgeInsets(top: top, leading: 16 + CGFloat(row.depth) * 16,
                                                                      bottom: bottom, trailing: 16),
                                     chevron: style.chevron)
    }

    func tableView(_: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath,
                   point _: CGPoint) -> UIContextMenuConfiguration? {
        guard let item = dataSource.itemIdentifier(for: indexPath), case let .result(id) = item, let row = rows[id],
              textConfiguration(for: row) != nil else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            UIMenu(children: [
                UIAction(title: String(localized: "Copy"), image: UIImage(systemName: "doc.on.doc")) { _ in
                    UIPasteboard.general.string = row.value.shareable as? String
                },
                UIAction(title: String(localized: "Share"), image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in
                    guard let self else { return }
                    configuration?.willPresentResult()
                    let share = UIActivityViewController(activityItems: [row.value.shareable], applicationActivities: nil)
                    if let cell = table.cellForRow(at: indexPath) {
                        share.popoverPresentationController?.sourceView = cell
                        share.popoverPresentationController?.sourceRect = cell.bounds
                    } else {
                        share.popoverPresentationController?.sourceView = table
                        share.popoverPresentationController?.sourceRect = CGRect(x: table.bounds.midX, y: table.bounds.midY, width: 1, height: 1)
                    }
                    present(share, animated: true)
                },
            ])
        }
    }

    /// Leave room for the card even when the step has no matching tool. Only a
    /// change of page or target should take the reader back to a distant heading.
    private func updateGuideInsets(height: CGFloat, pin: HostOnboardingPin) {
        var insets = UIEdgeInsets.zero
        if height > 0 {
            insets.top = pin == .top ? height + 16 : 8
            insets.bottom = pin == .bottom ? height + 16 : 0
        }
        guard table.contentInset != insets else { return }
        let viewport = table.bounds.inset(by: table.adjustedContentInset)
        let offset = table.contentOffset.y
        table.contentInset = insets
        guard !table.isTracking, !table.isDecelerating else { return }

        let top = -table.adjustedContentInset.top
        let bottom = max(top, table.contentSize.height + table.adjustedContentInset.bottom - table.bounds.height)
        if viewport.minY <= 1 {
            table.contentOffset.y = top
        } else if viewport.maxY >= table.contentSize.height - 1 {
            table.contentOffset.y = bottom
        } else if let guideSection, let path = dataSource.indexPath(for: .header(guideSection)),
                  let heading = table.cellForRow(at: path)?.frame, viewport.contains(heading) {
            // Move only enough to keep a previously visible heading clear of the new pin.
            let lower = heading.maxY - table.bounds.height + table.adjustedContentInset.bottom
            let upper = heading.minY - table.adjustedContentInset.top
            table.contentOffset.y = min(max(lower, offset), upper)
        } else {
            table.contentOffset.y = min(max(top, offset), bottom)
        }
    }

    /// Retain the first readable row by identity. A pixel offset drifts as the
    /// table remeasures wrapped cells when rotating or resizing the window.
    private func rememberReadingPosition() {
        guard guideSection != nil else { return }
        let viewport = table.bounds.inset(by: table.adjustedContentInset)
        let path = table.indexPathsForVisibleRows?.first {
            let row = table.rectForRow(at: $0)
            return row.minY >= viewport.minY - 1 && row.minY < viewport.maxY
        }
        guideAnchor = path.flatMap { dataSource.itemIdentifier(for: $0) }
    }

    private func stopFollowingGuideHeading() {
        guideAnchor = nil
        pendingGuideScroll = false
        guideSizing = nil
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let widthChanged = measuredWidth != table.bounds.width
        if widthChanged {
            measuredWidth = table.bounds.width
            measuredHeights.removeAll()
            if guideAnchor != nil { pendingGuideScroll = true }
        }
        // Navigate once after the snapshot and safe-area changes, then leave manual scrolling alone.
        if pendingGuideScroll, table.superview != nil, !table.bounds.isEmpty {
            pendingGuideScroll = false
            guideSizing = nil
            if let guideSection {
                let anchor = guideAnchor ?? .header(guideSection)
                guard let path = dataSource.indexPath(for: anchor) else { return }
                guideAnchor = anchor
                let distance = abs(table.rectForRow(at: path).minY - table.contentOffset.y)
                if widthChanged || UIAccessibility.isReduceMotionEnabled {
                    jumpToGuideAnchor(anchor, at: path)
                } else if distance > table.bounds.height * 3 {
                    // A long scroll through estimated row heights can overshoot after rotation.
                    // Lay out the destination directly and fade between the two sections.
                    UIView.transition(with: table, duration: 0.22, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                        self.jumpToGuideAnchor(anchor, at: path)
                    }
                } else {
                    table.scrollToRow(at: path, at: .top, animated: true)
                }
            }
        }
        HostScrollDiagnostics.record(table)
    }

    private func jumpToGuideAnchor(_ anchor: Item, at path: IndexPath) {
        table.scrollToRow(at: path, at: .top, animated: false)
        table.layoutIfNeeded()
        // Deferred row measurements can move the anchor after the jump. Keep it
        // visible until the reader takes control, without relying on a fixed delay.
        guideSizing = table.publisher(for: \.contentSize)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, guideAnchor == anchor, !pendingGuideScroll,
                      table.window != nil, !table.isTracking, !table.isDecelerating,
                      let current = dataSource.indexPath(for: anchor) else { return }
                let viewport = table.bounds.inset(by: table.adjustedContentInset)
                let row = table.rectForRow(at: current)
                if row.minY < viewport.minY - 1 || row.minY >= viewport.maxY {
                    table.scrollToRow(at: current, at: .top, animated: false)
                }
            }
    }

    func tableView(_: UITableView, estimatedHeightForRowAt indexPath: IndexPath) -> CGFloat {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return 64 }
        return measuredHeights[item] ?? 64
    }

    func tableView(_: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        if let item = dataSource.itemIdentifier(for: indexPath) { measuredHeights[item] = cell.bounds.height }
    }

    func tableView(_: UITableView, heightForHeaderInSection _: Int) -> CGFloat { 16 }
    func tableView(_: UITableView, heightForFooterInSection _: Int) -> CGFloat { .leastNormalMagnitude }

    func scrollViewWillBeginDragging(_: UIScrollView) { stopFollowingGuideHeading() }
    func scrollViewShouldScrollToTop(_: UIScrollView) -> Bool {
        stopFollowingGuideHeading()
        return true
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { HostScrollDiagnostics.record(scrollView) }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        rememberReadingPosition()
        HostScrollDiagnostics.record(scrollView, save: true)
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { HostScrollDiagnostics.record(scrollView, save: true) }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            rememberReadingPosition()
            HostScrollDiagnostics.record(scrollView, save: true)
        }
    }
}

/// Make the custom SwiftUI query controls visible to UIKit's native edge effect.
struct HostScrollEdgeBar<Content: View>: UIViewRepresentable {
    var interaction: UIScrollEdgeElementContainerInteraction
    @ViewBuilder var content: Content

    private var configuration: UIHostingConfiguration<Content, EmptyView> {
        UIHostingConfiguration { content }.margins(.all, 0).minSize(width: 0, height: 0)
    }

    func makeUIView(context _: Context) -> UIView {
        let view = configuration.makeContentView()
        view.addInteraction(interaction)
        return view
    }

    func updateUIView(_ view: UIView, context _: Context) {
        (view as? UIContentView)?.configuration = configuration
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIView, context _: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        return uiView.systemLayoutSizeFitting(CGSize(width: width, height: 0),
                                              withHorizontalFittingPriority: .required,
                                              verticalFittingPriority: .fittingSizeLevel)
    }
}

/// Keep the original horizontal label/value layout even when the value wraps.
/// The system value-cell configuration can switch to a taller vertical layout.
private struct HostTextConfiguration: UIContentConfiguration {
    var title: String?
    var value: String
    var detailColor: UIColor
    var margins: NSDirectionalEdgeInsets
    var chevron: Bool

    func makeContentView() -> UIView & UIContentView { HostTextContentView(configuration: self) }
    func updated(for _: UIConfigurationState) -> Self { self }
}

private final class HostTextContentView: UIView, UIContentView {
    private var current: HostTextConfiguration
    private let titleLabel = UILabel()
    private let valueLabel = UILabel()
    private var titleWidth: NSLayoutConstraint!
    private let chevron = UIImageView(image: UIImage(systemName: "chevron.right",
                                                     withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)))

    var configuration: UIContentConfiguration {
        get { current }
        set {
            guard let configuration = newValue as? HostTextConfiguration else { return }
            current = configuration
            apply()
        }
    }

    init(configuration: HostTextConfiguration) {
        current = configuration
        super.init(frame: .zero)
        preservesSuperviewLayoutMargins = false
        insetsLayoutMarginsFromSafeArea = false
        for label in [titleLabel, valueLabel] {
            label.font = .preferredFont(forTextStyle: .body)
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 0
            label.lineBreakMode = .byWordWrapping
        }
        titleWidth = titleLabel.widthAnchor.constraint(equalToConstant: 0)
        titleWidth.priority = .init(999)
        titleWidth.isActive = true
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: HostTextContentView, _: UITraitCollection) in
            view.updateTitleWidth()
        }
        titleLabel.textColor = .label
        titleLabel.setContentCompressionResistancePriority(.init(751), for: .horizontal)
        titleLabel.setContentHuggingPriority(.init(252), for: .horizontal)
        valueLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        // Let values use all space after the title, including when a reused
        // multiline label previously measured a narrower intrinsic width.
        valueLabel.setContentHuggingPriority(.init(1), for: .horizontal)
        valueLabel.textAlignment = .right
        chevron.tintColor = .tertiaryLabel
        chevron.contentMode = .scaleAspectFit
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        chevron.setContentCompressionResistancePriority(.required, for: .horizontal)
        let stack = UIStackView(arrangedSubviews: [titleLabel, valueLabel, chevron])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: layoutMarginsGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: layoutMarginsGuide.bottomAnchor),
            titleLabel.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor, multiplier: 0.45),
        ])
        apply()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func apply() {
        directionalLayoutMargins = current.margins
        titleLabel.text = current.title
        titleLabel.isHidden = current.title == nil
        valueLabel.text = current.value
        valueLabel.textColor = current.detailColor
        chevron.isHidden = !current.chevron
        updateTitleWidth()
    }

    private func updateTitleWidth() {
        let font = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traitCollection)
        titleLabel.font = font
        valueLabel.font = font
        // Multiline UILabel intrinsic widths can retain a previous row's width.
        // Measure the short title without wrapping; the 45% cap handles long titles.
        titleWidth.constant = ceil(titleLabel.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude,
                                                                  height: CGFloat.greatestFiniteMagnitude)).width)
    }
}

private struct HostResultGroupHeader: View {
    var title: String
    var value: CopyCellType
    let willShare: () -> Void
    @Binding var expanded: Bool
    @State private var shouldShare = false

    var body: some View {
        Button {
            expanded.toggle()
        } label: {
            HStack {
                Text(title)
                Spacer()
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .foregroundStyle(.primary)
            }
            .padding()
            .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
        .contextMenu {
            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = value.shareable as? String }
            Button(expanded ? "Collapse" : "Expand", systemImage: expanded ? "rectangle.compress.vertical" : "rectangle.expand.vertical") {
                expanded.toggle()
            }
            Button("Share", systemImage: "square.and.arrow.up") {
                willShare()
                shouldShare = true
            }
        }
        .sheet(isPresented: $shouldShare) { ShareSheetView(activityItems: [value.shareable]) }
    }
}
