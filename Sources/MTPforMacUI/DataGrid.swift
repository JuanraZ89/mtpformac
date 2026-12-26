import AppKit
import SwiftUI

/// A grid of pictures with names. Pictures are asked for only when their cell comes into view.
public struct DataGrid<Row: Identifiable & Equatable>: NSViewRepresentable where Row.ID: Hashable {
    let rows: [Row], title: (Row) -> String, placeholder: (Row) -> (symbol: String, tint: NSColor)
    let picture: @MainActor (Row) async -> NSImage?
    @Binding var selection: Set<Row.ID>
    let actions: RowActions<Row>

    public init(rows: [Row], selection: Binding<Set<Row.ID>>, title: @escaping (Row) -> String, placeholder: @escaping (Row) -> (symbol: String, tint: NSColor),
                picture: @escaping @MainActor (Row) async -> NSImage?, actions: RowActions<Row>) {
        self.rows = rows
        self.title = title
        self.placeholder = placeholder
        self.picture = picture
        self.actions = actions
        _selection = selection
    }

    public func makeCoordinator() -> GridCoordinator<Row> { GridCoordinator(self) }

    public func makeNSView(context: Context) -> NSScrollView {
        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = NSSize(width: 158, height: 164)
        layout.minimumInteritemSpacing = 8
        layout.minimumLineSpacing = 8
        layout.sectionInset = NSEdgeInsets(top: 14, left: 16, bottom: 18, right: 16)
        let grid = SkinnedCollectionView()
        grid.collectionViewLayout = layout
        grid.backgroundColors = [.clear]
        grid.isSelectable = true
        grid.allowsMultipleSelection = true
        grid.register(GridItem.self, forItemWithIdentifier: GridItem.id)
        grid.dataSource = context.coordinator
        grid.delegate = context.coordinator
        grid.keyHandler = { [weak coordinator = context.coordinator] in coordinator?.handleKey($0) ?? false }
        grid.menuProvider = { [weak coordinator = context.coordinator] in coordinator?.menu(at: $0) }
        grid.doubleClick = { [weak coordinator = context.coordinator] in coordinator?.open($0) }
        if !actions.dropTypes.isEmpty { grid.registerForDraggedTypes(actions.dropTypes) }
        grid.setDraggingSourceOperationMask(.copy, forLocal: false)
        context.coordinator.grid = grid
        let scroll = NSScrollView()
        scroll.documentView = grid
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        return scroll
    }

    public func updateNSView(_ scroll: NSScrollView, context: Context) { context.coordinator.update(self) }
}

@MainActor public final class GridCoordinator<Row: Identifiable & Equatable>: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegate where Row.ID: Hashable {
    private var parent: DataGrid<Row>
    private var rows: [Row]
    weak var grid: NSCollectionView?

    init(_ parent: DataGrid<Row>) {
        self.parent = parent
        rows = parent.rows
    }

    func update(_ new: DataGrid<Row>) {
        parent = new
        guard let grid else { return }
        if rows != new.rows {
            rows = new.rows
            grid.reloadData()
        }
        let wanted = Set(rows.indices.filter { new.selection.contains(rows[$0].id) }.map { IndexPath(item: $0, section: 0) })
        if grid.selectionIndexPaths != wanted { grid.selectionIndexPaths = wanted }
    }

    public func collectionView(_ view: NSCollectionView, numberOfItemsInSection section: Int) -> Int { rows.count }

    public func collectionView(_ view: NSCollectionView, itemForRepresentedObjectAt path: IndexPath) -> NSCollectionViewItem {
        let item = view.makeItem(withIdentifier: GridItem.id, for: path) as! GridItem
        let row = rows[path.item], picture = parent.picture
        item.show(title: parent.title(row), placeholder: parent.placeholder(row)) { await picture(row) }
        return item
    }

    private var selectedRows: [Row] { grid?.selectionIndexPaths.sorted().compactMap { rows.indices.contains($0.item) ? rows[$0.item] : nil } ?? [] }

    private func selectionChanged() {
        let ids = Set(selectedRows.map(\.id))
        if ids != parent.selection { parent.selection = ids }
    }

    public func collectionView(_ view: NSCollectionView, didSelectItemsAt paths: Set<IndexPath>) { selectionChanged() }
    public func collectionView(_ view: NSCollectionView, didDeselectItemsAt paths: Set<IndexPath>) { selectionChanged() }

    func open(_ path: IndexPath) { if rows.indices.contains(path.item) { parent.actions.open(rows[path.item]) } }

    func handleKey(_ event: NSEvent) -> Bool {
        let selected = selectedRows
        guard !selected.isEmpty else { return false }
        switch event.keyCode {
        case 36, 76 where selected.count == 1: parent.actions.open(selected[0])
        case 49: parent.actions.preview?(selected)
        case 51: parent.actions.delete?(selected)
        default: return false
        }
        return true
    }

    func menu(at path: IndexPath?) -> NSMenu? {
        guard let grid else { return nil }
        if let path, !grid.selectionIndexPaths.contains(path) { grid.selectionIndexPaths = [path]; selectionChanged() }
        let items = parent.actions.menu(path == nil ? [] : selectedRows)
        return items.isEmpty ? nil : ActionMenu(items)
    }

    public func collectionView(_ view: NSCollectionView, pasteboardWriterForItemAt path: IndexPath) -> (any NSPasteboardWriting)? {
        rows.indices.contains(path.item) ? parent.actions.drag?(rows[path.item]) : nil
    }

    public func collectionView(_ view: NSCollectionView, validateDrop info: any NSDraggingInfo, proposedIndexPath path: AutoreleasingUnsafeMutablePointer<NSIndexPath>,
                               dropOperation: UnsafeMutablePointer<NSCollectionView.DropOperation>) -> NSDragOperation {
        guard parent.actions.drop != nil else { return [] }
        let index = path.pointee.item
        if dropOperation.pointee == .on, rows.indices.contains(index), parent.actions.acceptsDrop(rows[index]) { return .copy }
        return info.draggingSource as? NSCollectionView === view ? [] : .copy
    }

    public func collectionView(_ view: NSCollectionView, acceptDrop info: any NSDraggingInfo, indexPath path: IndexPath, dropOperation: NSCollectionView.DropOperation) -> Bool {
        let row = dropOperation == .on && rows.indices.contains(path.item) && parent.actions.acceptsDrop(rows[path.item]) ? rows[path.item] : nil
        return parent.actions.drop?(info.draggingPasteboard, row) ?? false
    }
}

final class SkinnedCollectionView: NSCollectionView {
    var keyHandler: ((NSEvent) -> Bool)?
    var menuProvider: ((IndexPath?) -> NSMenu?)?
    var doubleClick: ((IndexPath) -> Void)?

    override func keyDown(with event: NSEvent) { if keyHandler?(event) != true { super.keyDown(with: event) } }
    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?(indexPathForItem(at: convert(event.locationInWindow, from: nil))) }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        if event.clickCount == 2, let path = indexPathForItem(at: convert(event.locationInWindow, from: nil)) { doubleClick?(path) }
    }
}

final class GridItem: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("grid")
    private let picture = NSImageView()
    private let name = NSTextField(labelWithString: "")
    private var loading: Task<Void, Never>?

    override func loadView() {
        let view = GridItemView()
        picture.wantsLayer = true
        picture.layer?.cornerRadius = 9
        picture.layer?.cornerCurve = .continuous
        picture.layer?.masksToBounds = true
        name.font = .systemFont(ofSize: 12, weight: .medium)
        name.textColor = Theme.NS.text
        name.alignment = .center
        name.lineBreakMode = .byTruncatingMiddle
        view.addSubview(picture)
        view.addSubview(name)
        picture.frame = GridItemView.stage
        name.frame = NSRect(x: 8, y: 9, width: 142, height: 16)
        self.view = view
        imageView = picture
        textField = name
    }

    override var isSelected: Bool { didSet { (view as? GridItemView)?.isSelected = isSelected } }
    override var highlightState: NSCollectionViewItem.HighlightState { didSet { (view as? GridItemView)?.isSelected = isSelected || highlightState == .asDropTarget || highlightState == .forSelection } }

    override func prepareForReuse() {
        super.prepareForReuse()
        loading?.cancel()
    }

    func show(title: String, placeholder: (symbol: String, tint: NSColor), load: @escaping @MainActor () async -> NSImage?) {
        name.stringValue = title
        name.toolTip = title
        picture.imageScaling = .scaleNone
        picture.image = NSImage(systemSymbolName: placeholder.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 36, weight: .regular))
        picture.contentTintColor = placeholder.tint
        (view as? GridItemView)?.tint = placeholder.tint
        loading?.cancel()
        loading = Task { [weak self] in
            guard let image = await load(), !Task.isCancelled, let self else { return }
            picture.imageScaling = .scaleProportionallyUpOrDown
            picture.image = image
            (view as? GridItemView)?.tint = nil
        }
    }
}

private final class GridItemView: NSView {
    static let stage = NSRect(x: 8, y: 34, width: 142, height: 122)
    var isSelected = false { didSet { if isSelected != oldValue { needsDisplay = true } } }
    /// The colour behind an icon. Pictures bring their own.
    var tint: NSColor? { didSet { if tint != oldValue { needsDisplay = true } } }
    private var isHovered = false { didSet { if isHovered != oldValue { needsDisplay = true } } }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func draw(_ dirtyRect: NSRect) {
        let whole = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 14, yRadius: 14)
        if isSelected {
            Theme.NS.selection.setFill()
            whole.fill()
            Theme.NS.glow.withAlphaComponent(0.5).setStroke()
            whole.stroke()
        } else if isHovered {
            Theme.NS.hover.setFill()
            whole.fill()
        }
        let stage = NSBezierPath(roundedRect: Self.stage, xRadius: 9, yRadius: 9)
        if let tint { NSGradient(colors: [tint.withAlphaComponent(0.17), tint.withAlphaComponent(0.05)])?.draw(in: stage, angle: -90) } else { Theme.NS.hover.setFill(); stage.fill() }
    }
}
