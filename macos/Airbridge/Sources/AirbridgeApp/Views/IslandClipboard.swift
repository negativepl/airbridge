import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The clipboard side of the open shelf: recent copies from the Mac and
/// arrivals from the phone. A click copies an entry (and, through the
/// ordinary clipboard sync, puts it on the phone); a drag takes it into
/// another app.
struct IslandClipboardColumn: View {
    let history: ClipboardHistory
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let rowHeight: CGFloat = 30

    var body: some View {
        VStack(alignment: .leading, spacing: IslandShelfView.rowSpacing) {
            header
            list
            footer
        }
    }

    // Mirrors the files' title row: the way back to the files at the
    // leading end, the title, the count and the close button at the far end.
    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            ShelfSwitchButton(title: L10n.shelfFilesTitle, systemImage: "tray") {
                TransferPopup.shared.showShelfTab(.files)
            }
            Spacer(minLength: 8)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(L10n.clipboardHistoryTitle)
                    .font(.ab(.callout, weight: .semibold))
                if !history.entries.isEmpty {
                    Text(L10n.clipboardHistoryCount(history.entries.count))
                        .font(.ab(.footnote, weight: .medium))
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
            }
            IslandIconButton(systemName: "xmark", label: L10n.close, size: IslandShelfView.headerHeight) {
                TransferPopup.shared.closeShelf()
            }
        }
        .frame(height: IslandShelfView.headerHeight)
    }

    private var list: some View {
        ZStack {
            if history.entries.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "list.clipboard")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(L10n.clipboardHistoryEmpty)
                        .font(.ab(.subheadline, weight: .medium))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.opacity)
            } else {
                ScrollView(.vertical) {
                    // The time ticks over while the island is open.
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        LazyVStack(spacing: 0) {
                            ForEach(history.entries) { entry in
                                IslandClipboardRow(
                                    entry: entry,
                                    isCurrent: entry.id == history.currentID,
                                    time: ClipboardHistory.timeLabel(entry.date, now: context.date)
                                ) {
                                    history.copy(entry)
                                }
                                .transition(.asymmetric(
                                    insertion: .move(edge: .top).combined(with: .opacity),
                                    removal: .opacity
                                ))
                            }
                        }
                    }
                }
                .scrollIndicators(.never)
                .transition(.opacity)
                // The rows' hover background reaches 6 pt past the text on
                // both sides, so the text itself lines up with the title.
                .padding(.horizontal, -6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.24, bounce: 0), value: history.entries.map(\.id))
    }

    private var footer: some View {
        HStack(alignment: .center, spacing: 10) {
            if !history.entries.isEmpty {
                Button(L10n.shelfClear) {
                    withAnimation(.easeOut(duration: 0.15)) { history.clear() }
                }
                .buttonStyle(.plain)
                .font(.ab(.subheadline, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(height: IslandShelfView.buttonHeight)
                .contentShape(Rectangle())
                Spacer(minLength: 8)
                Text(L10n.clipboardHistoryHint)
                    .font(.ab(.footnote, weight: .medium))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .frame(height: IslandShelfView.buttonHeight)
    }
}

private struct IslandClipboardRow: View {
    let entry: ClipboardHistory.Entry
    let isCurrent: Bool
    let time: String
    let onCopy: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: onCopy) {
            HStack(spacing: 8) {
                Image(systemName: entry.origin == .mac ? "laptopcomputer" : "smartphone")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                    .accessibilityLabel(entry.origin == .mac ? L10n.clipboardHistoryFromMac : L10n.clipboardHistoryFromPhone)
                if let image = entry.image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 22, height: 16)
                        .clipShape(.rect(cornerRadius: 3, style: .continuous))
                }
                Text("\(Text(ClipboardHistory.title(of: entry)).fontWeight(.medium))\(Text(ClipboardHistory.detail(of: entry)).foregroundStyle(.secondary))")
                    .font(.ab(.subheadline))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isCurrent {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color.accentColor)
                        .accessibilityLabel(L10n.clipboardHistoryCurrent)
                        .transition(.opacity.combined(with: .scale(scale: 0.6)))
                }
                // Hovered, the time gives way to what a click does.
                ZStack(alignment: .trailing) {
                    Text(time)
                        .font(.ab(.footnote, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .opacity(hovering ? 0 : 1)
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                        .opacity(hovering ? 1 : 0)
                }
                .frame(minWidth: 40, alignment: .trailing)
            }
            .padding(.horizontal, 6)
            .frame(height: IslandClipboardColumn.rowHeight)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.white.opacity(hovering ? 0.10 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .animation(.snappy(duration: 0.2), value: isCurrent)
        .help(ClipboardHistory.help(of: entry))
        .accessibilityHint(L10n.clipboardHistoryCopy)
        .onDrag { itemProvider }
    }

    private var itemProvider: NSItemProvider {
        switch entry.payload {
        case .text(let text):
            return NSItemProvider(object: text as NSString)
        case .image(let data):
            return NSItemProvider(item: data as NSData, typeIdentifier: UTType.png.identifier)
        }
    }
}
