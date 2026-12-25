import AppKit
import Observation
import QuartzCore
import SwiftUI

/// The main window's sidebar: full, with the tab titles, or a narrow strip of
/// icons. macOS only knows a sidebar shown or hidden, so the strip is the
/// system's own sidebar held at a narrow width: its list, selection, keyboard
/// and VoiceOver stay the system's, and so does the TabView, which keeps every
/// tab's state (a message being written, a scroll position).
@Observable
@MainActor
final class SidebarColumn {
    /// The app has one main window.
    static let shared = SidebarColumn()

    /// Only the icons are shown.
    private(set) var isCompact: Bool
    /// The column's width right now, for what is drawn over it.
    private(set) var currentWidth: CGFloat
    /// How far the column is on its way: 0 for the strip of icons, 1 for the
    /// full sidebar. The rows follow this one value.
    private(set) var openness: Double

    /// As much room to the right of the window's buttons as to their left.
    static let compactWidth: CGFloat = 98
    private static let key = "sidebar.compact"
    private static let fullWidthKey = "sidebar.fullWidth"
    /// Without a bounce, as the system's own sidebar.
    private static let spring = Spring(duration: 0.28, bounce: 0)

    @ObservationIgnored private weak var window: NSWindow?
    @ObservationIgnored private weak var item: NSSplitViewItem?
    @ObservationIgnored private weak var split: NSSplitView?
    /// What the system allows for the full sidebar, given back on expanding.
    @ObservationIgnored private var fullMaximum = NSSplitViewItem.unspecifiedDimension
    /// The width to come back to: the user may have dragged the divider.
    @ObservationIgnored private var fullWidth: CGFloat {
        didSet { UserDefaults.standard.set(Double(fullWidth), forKey: Self.fullWidthKey) }
    }
    @ObservationIgnored private var link: CADisplayLink?
    /// The move under way; its speed carries over when clicked again.
    @ObservationIgnored private var motion: (width: Double, velocity: Double, time: CFTimeInterval?) = (0, 0, nil)

    private init() {
        let compact = UserDefaults.standard.bool(forKey: Self.key)
        isCompact = compact
        let saved = UserDefaults.standard.double(forKey: Self.fullWidthKey)
        let full = saved > 0 ? saved : ScreenMetrics.sidebarWidth
        fullWidth = full
        currentWidth = compact ? Self.compactWidth : full
        openness = compact ? 0 : 1
    }

    /// The width at rest once expanded, whatever the column is now.
    var expandedWidth: CGFloat {
        link == nil && !isCompact ? currentWidth : max(fullWidth, minimumFullWidth)
    }

    /// On the way between the strip and the full sidebar.
    var isMoving: Bool { link != nil }

    /// Takes over the sidebar once the window has it. Repeated on every update
    /// of the main window, as SwiftUI may set its own limits again.
    func adopt(_ window: NSWindow) {
        guard let content = window.contentView, let split = Self.first(NSSplitView.self, in: content),
              let sidebar = (split.delegate as? NSSplitViewController)?.splitViewItems.first,
              sidebar.behavior == .sidebar else { return }
        self.window = window
        if self.split !== split {
            self.split = split
            watchWidth(of: split)
        }
        if item !== sidebar {
            item = sidebar
            fullMaximum = sidebar.maximumThickness
        }
        guard link == nil else { return }
        // It narrows instead of hiding, also when the divider is dragged. One
        // hidden in an earlier version of the app comes back.
        if sidebar.canCollapse { sidebar.canCollapse = false }
        if sidebar.isCollapsed { sidebar.isCollapsed = false }
        settle()
    }

    /// SwiftUI brings back its own width and limits when it rebuilds the
    /// column, for one when the system switches between light and dark, and the
    /// main window is not updated then. The width is put right as it changes.
    private func watchWidth(of split: NSSplitView) {
        if let resizes { NotificationCenter.default.removeObserver(resizes) }
        resizes = NotificationCenter.default.addObserver(
            forName: NSSplitView.didResizeSubviewsNotification, object: split, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.widthChanged() }
        }
    }

    private func widthChanged() {
        guard link == nil, !isSettling else { return }
        settle()
        // Also while the user drags the divider.
        if let width, currentWidth != width { currentWidth = width }
    }

    func toggle() {
        if link == nil, !isCompact, let width { fullWidth = width }
        isCompact.toggle()
        UserDefaults.standard.set(isCompact, forKey: Self.key)
        guard let window, let width else {
            currentWidth = isCompact ? Self.compactWidth : fullWidth
            openness = isCompact ? 0 : 1
            return
        }
        guard let screen = window.screen, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return finish() }
        // Clicked again on the way: it turns back from where it is, without a stop.
        guard link == nil else { return }
        motion = (width, 0, nil)
        let link = screen.displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func step(_ link: CADisplayLink) {
        guard item != nil else { return finish() }
        // Timed from the first frame, not the click: a slow first layout
        // would otherwise swallow the start of the move.
        var (width, velocity, time) = motion
        let elapsed = link.targetTimestamp - (time ?? link.timestamp)
        time = link.targetTimestamp
        let target = Double(isCompact ? Self.compactWidth : expandedWidth)
        Self.spring.update(value: &width, velocity: &velocity, target: target, deltaTime: elapsed)
        motion = (width, velocity, time)
        guard abs(target - width) > 0.25 || abs(velocity) > 5 else { return finish() }
        // Whole pixels, not points: the slow end of the move would tick.
        let scale = window?.backingScaleFactor ?? 2
        hold(at: (width * scale).rounded() / scale)
    }

    private func finish() {
        link?.invalidate()
        link = nil
        if !isCompact { hold(at: max(fullWidth, minimumFullWidth)) }
        openness = isCompact ? 0 : 1
        settle()
    }

    @ObservationIgnored private var resizes: (any NSObjectProtocol)?
    /// Setting the width reports a resize of its own.
    @ObservationIgnored private var isSettling = false

    private var width: CGFloat? { split?.arrangedSubviews.first?.frame.width }

    /// The limits at rest: the strip has one width, the full sidebar can be
    /// dragged but never cuts a tab title.
    private func settle() {
        guard let item, let width else { return }
        isSettling = true
        defer { isSettling = false }
        if isCompact {
            if width != Self.compactWidth || item.minimumThickness != width || item.maximumThickness != width {
                hold(at: Self.compactWidth)
            }
        } else {
            if width < minimumFullWidth { hold(at: minimumFullWidth) }
            if item.maximumThickness != fullMaximum { item.maximumThickness = fullMaximum }
            if item.minimumThickness != minimumFullWidth { item.minimumThickness = minimumFullWidth }
            if currentWidth != width, width >= minimumFullWidth { currentWidth = width }
        }
        nameIcons()
    }

    private func hold(at width: CGFloat) {
        guard let item, let split else { return }
        // Never a minimum above the maximum, not even between two lines.
        if item.maximumThickness != NSSplitViewItem.unspecifiedDimension, width > item.maximumThickness {
            item.maximumThickness = width
            item.minimumThickness = width
        } else {
            item.minimumThickness = width
            item.maximumThickness = width
        }
        split.setPosition(width, ofDividerAt: 0)
        currentWidth = width
        if isMoving { openness = min(max((width - Self.compactWidth) / (expandedWidth - Self.compactWidth), 0), 1) }
    }

    /// The titles as tooltips while only the icons are shown.
    private func nameIcons() {
        guard let view = item?.viewController.view, let table = Self.first(NSTableView.self, in: view),
              table.numberOfRows >= NavigationItem.topItems.count else { return }
        for (row, tab) in NavigationItem.topItems.enumerated() {
            table.rowView(atRow: row, makeIfNecessary: false)?.toolTip = isCompact ? tab.title : nil
        }
    }

    /// The widest tab title with its icon, gaps and insets, measured on macOS 27,
    /// so a label such as "Udostępnianie ekranu" is never cut to "Udostępn…".
    @ObservationIgnored private lazy var minimumFullWidth: CGFloat = {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let widest = NavigationItem.topItems
            .map { ($0.title as NSString).size(withAttributes: [.font: font]).width }
            .max() ?? 0
        // Short titles, as in English: still wide enough to show them in full.
        return max((widest + 76).rounded(.up), Self.compactWidth + 90)
    }()

    private static func first<V: NSView>(_ type: V.Type, in view: NSView) -> V? {
        if let match = view as? V { return match }
        for sub in view.subviews {
            if let found = first(type, in: sub) { return found }
        }
        return nil
    }
}

/// A tab's row in the sidebar. The icon goes straight between its two places,
/// and the title melts into the row's end as it closes in, a long one first:
/// no word is cut by the edge, and none is gone while it still has room.
struct SidebarLabelStyle: LabelStyle {
    /// The table's margins around a row, both sides together.
    private static let margins: CGFloat = 32
    /// Half of the column the system gives a row's icon.
    private static let iconCenter: CGFloat = 13
    /// From the system's place for the icon to the middle of the strip.
    private static let iconShift = (SidebarColumn.compactWidth - margins) / 2 - iconCenter

    /// Where the system starts the title, after the icon and the gap.
    private static let titleStart: CGFloat = 30
    /// The widest the soft end gets, half way; none at rest.
    private static let softEnd: CGFloat = 32

    /// What is left of the titles goes before they are down to a letter or two.
    static func titleOpacity(at openness: Double) -> Double {
        let t = min(max((openness - 0.2) / 0.4, 0), 1)
        return t * t * (3 - 2 * t)
    }

    func makeBody(configuration: Configuration) -> some View {
        let openness = SidebarColumn.shared.openness
        // Takes the row as it is: a title wider than the strip stays in place.
        GeometryReader { row in
            let shift = (1 - openness) * Self.iconShift
            Label {
                configuration.title.lineLimit(1).fixedSize()
                    // The title alone: a mask takes the tint off the icons.
                    .mask(alignment: .leading) {
                        HStack(spacing: 0) {
                            Color.black
                            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                                .frame(width: Self.softEnd * 4 * openness * (1 - openness))
                        }
                        .frame(width: max(row.size.width - Self.titleStart - shift, 0))
                    }
                    .opacity(Self.titleOpacity(at: openness))
            } icon: {
                configuration.icon
            }
            .labelStyle(.automatic)
            .offset(x: shift)
            .frame(width: row.size.width, height: row.size.height, alignment: .leading)
        }
        // VoiceOver skips a title that is not visible, and the icons alone
        // would lose their names.
        .accessibilityRepresentation {
            Label { configuration.title } icon: { configuration.icon }.labelStyle(.titleOnly)
        }
    }
}

/// Narrows the sidebar to its icons and back. At the bottom in both, in the
/// middle: the strip has no room beside the window's buttons.
struct SidebarToggle: View {
    let column: SidebarColumn

    var body: some View {
        Button { column.toggle() } label: {
            Label(Self.title(column), systemImage: "sidebar.leading")
                .labelStyle(.iconOnly)
                .font(.title3)
                .frame(width: 24, height: 24)
                .contentShape(.rect)
        }
        .buttonStyle(.accessoryBar)
        .help(Self.title(column))
        .fixedSize()
        .frame(width: column.currentWidth)
        .padding(.bottom, 10)
    }

    static func title(_ column: SidebarColumn) -> String {
        column.isCompact ? (L10n.isPL ? "Rozwiń pasek boczny" : "Expand Sidebar")
                         : (L10n.isPL ? "Zwiń pasek boczny" : "Collapse Sidebar")
    }
}
