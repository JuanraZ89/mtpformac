import AppKit
import SwiftUI

public enum Tone: Sendable, Equatable {
    case text, secondary, tertiary, accent, success, warning, danger
    public var color: NSColor {
        switch self {
        case .text: Theme.NS.text
        case .secondary: Theme.NS.secondary
        case .tertiary: Theme.NS.tertiary
        case .accent: Theme.NS.accent
        case .success: Theme.NS.success
        case .warning: Theme.NS.warning
        case .danger: Theme.NS.danger
        }
    }
}

public enum CellContent: Equatable {
    case text(String, Tone = .secondary)
    /// An icon on a tile of its own colour. With a detail, two lines.
    case symbol(String, NSColor, title: String, detail: String? = nil, detailTone: Tone = .secondary)
    case icon(NSImage, title: String)
    case progress(Double, String, Tone)
    /// A bar with a word at each end over it.
    case meter(Double, String, String, Tone)
    case status(String, String, Tone)     // symbol, text
    /// Two short values, one over the other, each with its arrow.
    case flow(down: String, up: String)
    case toggle(Bool, title: String)
}

public struct DataColumn<Row> {
    public let id: String, title: String
    let width: CGFloat, minWidth: CGFloat
    let isTrailing: Bool, isSortable: Bool, isFlexible: Bool
    /// When the table is too narrow, columns with a yield step aside, the highest first. 0 always stays.
    let yield: Int
    let content: (Row) -> CellContent

    public init(_ id: String, _ title: String, width: CGFloat, min: CGFloat = 50, trailing: Bool = false, sortable: Bool = true, flexible: Bool = false, yield: Int = 0,
                content: @escaping (Row) -> CellContent) {
        self.id = id
        self.title = title
        self.width = width
        minWidth = min
        isTrailing = trailing
        isSortable = sortable
        isFlexible = flexible
        self.yield = yield
        self.content = content
    }
}

public struct TableMenuItem {
    let title: String, symbol: String?, isDestructive: Bool, isEnabled: Bool, isOn: Bool, children: [TableMenuItem], action: (() -> Void)?
    public init(_ title: String, _ symbol: String? = nil, destructive: Bool = false, enabled: Bool = true, on: Bool = false, children: [TableMenuItem] = [],
                action: (() -> Void)? = nil) {
        self.title = title
        self.symbol = symbol
        isDestructive = destructive
        isEnabled = enabled
        isOn = on
        self.children = children
        self.action = action
    }
    public static let separator = TableMenuItem("-")
}

public struct TableSort: Equatable, Codable, Sendable {
    public var column: String, ascending: Bool
    public init(_ column: String, ascending: Bool = true) {
        self.column = column
        self.ascending = ascending
    }
}

/// What both the table and the grid can do with their rows. Everything is optional.
public struct RowActions<Row: Identifiable> {
    public var open: (Row) -> Void = { _ in }
    public var preview: (([Row]) -> Void)?
    public var delete: (([Row]) -> Void)?
    public var toggle: ((Row) -> Void)?
    public var menu: ([Row]) -> [TableMenuItem] = { _ in [] }
    public var drag: ((Row) -> NSPasteboardWriting?)?
    public var dropTypes: [NSPasteboard.PasteboardType] = []
    /// nil row means the empty area. Return whether the row itself takes the drop; false sends it to the whole table.
    public var acceptsDrop: (Row) -> Bool = { _ in false }
    public var drop: ((NSPasteboard, Row?) -> Bool)?
    public init() {}
}

/// A fast table for tens of thousands of rows: AppKit underneath, one look, live updates that keep the selection and the scroll.
public struct DataTable<Row: Identifiable & Equatable>: NSViewRepresentable where Row.ID: Hashable {
    let name: String, rows: [Row], columns: [DataColumn<Row>], rowHeight: CGFloat
    @Binding var selection: Set<Row.ID>
    @Binding var sort: TableSort
    let actions: RowActions<Row>

    public init(_ name: String, rows: [Row], columns: [DataColumn<Row>], selection: Binding<Set<Row.ID>>, sort: Binding<TableSort>, rowHeight: CGFloat = 32,
                actions: RowActions<Row> = .init()) {
        self.name = name
        self.rows = rows
        self.columns = columns
        self.rowHeight = rowHeight
        self.actions = actions
        _selection = selection
        _sort = sort
    }

    public func makeCoordinator() -> TableCoordinator<Row> { TableCoordinator(self) }

    public func makeNSView(context: Context) -> NSScrollView {
        let table = SkinnedTableView()
        let coordinator = context.coordinator
        table.style = .fullWidth
        table.backgroundColor = .clear
        table.usesAlternatingRowBackgroundColors = false
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.gridStyleMask = []
        table.rowHeight = rowHeight
        table.allowsMultipleSelection = true
        table.allowsColumnReordering = true
        table.allowsTypeSelect = true
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.flexibleColumn = columns.first(where: \.isFlexible)?.id
        table.yielding = columns.filter { $0.yield > 0 }.sorted { $0.yield > $1.yield }.map(\.id)
        table.focusRingType = .none
        table.clipsToBounds = true
        table.headerView = SkinnedHeaderView(frame: NSRect(x: 0, y: 0, width: 100, height: 30))
        table.cornerView = nil
        for column in columns {
            let item = NSTableColumn(identifier: .init(column.id))
            item.headerCell = SkinnedHeaderCell(textCell: column.title)
            item.headerCell.alignment = column.isTrailing ? .right : .left
            item.width = column.width
            item.minWidth = column.minWidth
            item.resizingMask = column.isFlexible ? [.autoresizingMask, .userResizingMask] : .userResizingMask
            if column.isSortable { item.sortDescriptorPrototype = NSSortDescriptor(key: column.id, ascending: true) }
            table.addTableColumn(item)
        }
        // Pictures always show the widths in the code, not the ones somebody left.
        if Snapshot.output == nil {
            table.autosaveName = "table.\(name)"
            table.autosaveTableColumns = true
        }
        table.sortDescriptors = [NSSortDescriptor(key: sort.column, ascending: sort.ascending)]
        table.dataSource = coordinator
        table.delegate = coordinator
        table.target = coordinator
        table.doubleAction = #selector(TableCoordinator<Row>.doubleClicked)
        table.keyHandler = { [weak coordinator] in coordinator?.handleKey($0) ?? false }
        table.menuProvider = { [weak coordinator] in coordinator?.menu(forRow: $0) }
        if !actions.dropTypes.isEmpty { table.registerForDraggedTypes(actions.dropTypes) }
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        coordinator.table = table

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 8, right: 0)
        return scroll
    }

    public func updateNSView(_ scroll: NSScrollView, context: Context) { context.coordinator.update(self) }
}

@MainActor public final class TableCoordinator<Row: Identifiable & Equatable>: NSObject, NSTableViewDataSource, NSTableViewDelegate where Row.ID: Hashable {
    private var parent: DataTable<Row>
    private var rows: [Row]
    private var contents: [String: (Row) -> CellContent]
    private var trailing: Set<String>
    weak var table: NSTableView?
    private var isUpdating = false

    init(_ parent: DataTable<Row>) {
        self.parent = parent
        rows = parent.rows
        contents = Dictionary(uniqueKeysWithValues: parent.columns.map { ($0.id, $0.content) })
        trailing = Set(parent.columns.filter(\.isTrailing).map(\.id))
    }

    func update(_ new: DataTable<Row>) {
        parent = new
        contents = Dictionary(uniqueKeysWithValues: new.columns.map { ($0.id, $0.content) })
        guard let table else { return }
        isUpdating = true
        defer { isUpdating = false }
        // Another language: the headers and every cell are written again.
        let renamed = new.columns.compactMap { column in table.tableColumns.first { $0.identifier.rawValue == column.id && $0.headerCell.stringValue != column.title }.map { ($0, column.title) } }
        if !renamed.isEmpty {
            renamed.forEach { $0.headerCell.stringValue = $1 }
            table.headerView?.needsDisplay = true
            rows = []
        }
        let old = rows
        rows = new.rows
        if old.count != rows.count || !zip(old, rows).allSatisfy({ $0.id == $1.id }) {
            table.reloadData()
        } else {
            // Same rows in the same order: refresh only what changed among the visible ones.
            let visible = table.rows(in: table.visibleRect)
            for index in visible.location..<min(visible.location + visible.length, rows.count) where old[index] != rows[index] { configureCells(inRow: index) }
        }
        let wanted = IndexSet(rows.indices.filter { new.selection.contains(rows[$0].id) })
        if table.selectedRowIndexes != wanted { table.selectRowIndexes(wanted, byExtendingSelection: false) }
        let descriptor = NSSortDescriptor(key: new.sort.column, ascending: new.sort.ascending)
        if table.sortDescriptors.first?.key != descriptor.key || table.sortDescriptors.first?.ascending != descriptor.ascending { table.sortDescriptors = [descriptor] }
    }

    private func configureCells(inRow index: Int) {
        guard let table else { return }
        for (column, item) in table.tableColumns.enumerated() {
            guard let cell = table.view(atColumn: column, row: index, makeIfNecessary: false) as? SkinnedCellView else { continue }
            configure(cell, item.identifier.rawValue, rows[index])
        }
    }

    private func configure(_ cell: SkinnedCellView, _ column: String, _ row: Row) {
        guard let content = contents[column]?(row) else { return }
        cell.configure(content, trailing: trailing.contains(column)) { [weak self] in self?.parent.actions.toggle?(row) }
    }

    // MARK: Data

    public func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    public func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard let column, rows.indices.contains(row) else { return nil }
        let id = NSUserInterfaceItemIdentifier("cell")
        let cell = tableView.makeView(withIdentifier: id, owner: nil) as? SkinnedCellView ?? SkinnedCellView()
        cell.identifier = id
        configure(cell, column.identifier.rawValue, rows[row])
        return cell
    }

    public func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { SkinnedRowView() }

    public func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard !isUpdating, let first = tableView.sortDescriptors.first, let key = first.key else { return }
        parent.sort = TableSort(key, ascending: first.ascending)
    }

    public func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isUpdating, let table else { return }
        let ids = Set(table.selectedRowIndexes.compactMap { rows.indices.contains($0) ? rows[$0].id : nil })
        if ids != parent.selection { parent.selection = ids }
    }

    public func tableView(_ tableView: NSTableView, typeSelectStringFor column: NSTableColumn?, row: Int) -> String? {
        guard let column, rows.indices.contains(row), let content = contents[column.identifier.rawValue]?(rows[row]) else { return nil }
        return switch content {
        case .symbol(_, _, let title, _, _), .icon(_, let title), .toggle(_, let title): title
        default: nil
        }
    }

    // MARK: Actions

    private var selectedRows: [Row] { table?.selectedRowIndexes.compactMap { rows.indices.contains($0) ? rows[$0] : nil } ?? [] }

    @objc func doubleClicked() {
        guard let row = table?.clickedRow, rows.indices.contains(row) else { return }
        parent.actions.open(rows[row])
    }

    func handleKey(_ event: NSEvent) -> Bool {
        let selected = selectedRows
        guard !selected.isEmpty else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control])
        switch event.keyCode {
        case 36, 76:   // return, enter
            guard modifiers.isEmpty, selected.count == 1 else { return false }
            parent.actions.open(selected[0])
        case 49:       // space
            guard modifiers.isEmpty, let preview = parent.actions.preview else { return false }
            preview(selected)
        case 51:       // delete
            guard modifiers == .command || modifiers.isEmpty, let delete = parent.actions.delete else { return false }
            delete(selected)
        default: return false
        }
        return true
    }

    func menu(forRow row: Int) -> NSMenu? {
        guard let table else { return nil }
        if row >= 0, !table.selectedRowIndexes.contains(row) { table.selectRowIndexes([row], byExtendingSelection: false) }
        let items = parent.actions.menu(row >= 0 ? selectedRows : [])
        return items.isEmpty ? nil : ActionMenu(items)
    }

    // MARK: Drag and drop

    public func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
        rows.indices.contains(row) ? parent.actions.drag?(rows[row]) : nil
    }

    public func tableView(_ tableView: NSTableView, validateDrop info: any NSDraggingInfo, proposedRow row: Int, proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        guard parent.actions.drop != nil else { return [] }
        if operation == .on, rows.indices.contains(row), parent.actions.acceptsDrop(rows[row]) { return .copy }
        // Dropping a row where it already is does nothing.
        if info.draggingSource as? NSTableView === tableView { return [] }
        tableView.setDropRow(-1, dropOperation: .on)
        return .copy
    }

    public func tableView(_ tableView: NSTableView, acceptDrop info: any NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        parent.actions.drop?(info.draggingPasteboard, rows.indices.contains(row) && dropOperation == .on ? rows[row] : nil) ?? false
    }
}

/// An NSMenu made of closures.
final class ActionMenu: NSMenu {
    private var handlers: [() -> Void] = []

    init(_ items: [TableMenuItem]) {
        super.init(title: "")
        autoenablesItems = false
        for item in items {
            if item.title == "-" { addItem(.separator()); continue }
            let entry = NSMenuItem(title: item.title, action: nil, keyEquivalent: "")
            if let symbol = item.symbol { entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
            if item.isDestructive { entry.attributedTitle = NSAttributedString(string: item.title, attributes: [.foregroundColor: Theme.NS.danger, .font: NSFont.menuFont(ofSize: 0)]) }
            entry.isEnabled = item.isEnabled
            entry.state = item.isOn ? .on : .off
            if !item.children.isEmpty {
                entry.submenu = ActionMenu(item.children)
            } else if let action = item.action {
                entry.target = self
                entry.action = #selector(run(_:))
                entry.tag = handlers.count
                handlers.append(action)
            }
            addItem(entry)
        }
    }

    required init(coder: NSCoder) { fatalError() }

    @objc private func run(_ sender: NSMenuItem) { handlers[sender.tag]() }
}

final class SkinnedTableView: NSTableView {
    var keyHandler: ((NSEvent) -> Bool)?
    var menuProvider: ((Int) -> NSMenu?)?
    var flexibleColumn: String?

    var yielding: [String] = []
    private var isFitting = false

    /// The flexible column takes the width the others leave, whatever is added, resized or restored.
    private func fitColumns() {
        guard !isFitting, let flexibleColumn, let column = tableColumn(withIdentifier: .init(flexibleColumn)), let available = enclosingScrollView?.contentSize.width, available > 100 else { return }
        isFitting = true
        defer { isFitting = false }
        let margins: CGFloat = 12
        var hidden = Set<String>()
        func left() -> CGFloat {
            available - margins - tableColumns.filter { $0 !== column && !hidden.contains($0.identifier.rawValue) }.reduce(0) { $0 + $1.width }
        }
        for name in yielding where left() < column.minWidth { hidden.insert(name) }
        for other in tableColumns where other !== column && other.isHidden != hidden.contains(other.identifier.rawValue) { other.isHidden.toggle() }
        let width = max(column.minWidth, left())
        if abs(column.width - width) > 0.5 { column.width = width }
    }

    override func tile() {
        fitColumns()
        super.tile()
    }

    override func resize(withOldSuperviewSize size: NSSize) {
        super.resize(withOldSuperviewSize: size)
        fitColumns()
    }

    override func keyDown(with event: NSEvent) { if keyHandler?(event) != true { super.keyDown(with: event) } }

    override func menu(for event: NSEvent) -> NSMenu? {
        let row = row(at: convert(event.locationInWindow, from: nil))
        if row < 0 { deselectAll(nil) }
        return menuProvider?(row)
    }

    override func mouseDown(with event: NSEvent) {
        if row(at: convert(event.locationInWindow, from: nil)) < 0 { deselectAll(nil) }
        super.mouseDown(with: event)
    }
}

final class SkinnedHeaderView: NSTableHeaderView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        guard let tableView else { return }
        Theme.NS.background.setFill()
        bounds.fill()
        for (index, column) in tableView.tableColumns.enumerated() { column.headerCell.draw(withFrame: headerRect(ofColumn: index), in: self) }
        Theme.NS.line.setFill()
        NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill(using: .sourceOver)
    }
}

final class SkinnedHeaderCell: NSTableHeaderCell {
    override func draw(withFrame frame: NSRect, in view: NSView) { drawInterior(withFrame: frame, in: view) }

    override func drawInterior(withFrame frame: NSRect, in view: NSView) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        style.alignment = alignment
        let table = (view as? NSTableHeaderView)?.tableView, column = table?.tableColumns.first { $0.headerCell === self }
        let sort = table?.sortDescriptors.first, isSorted = sort != nil && column?.identifier.rawValue == sort?.key
        // Rows are inset, and that room is taken out of the first column.
        let inset: CGFloat = column != nil && column === table?.tableColumns.first ? 22 : 14
        let font = NSFont.systemFont(ofSize: 11.5, weight: isSorted ? .semibold : .medium)
        let text = NSMutableAttributedString(string: stringValue, attributes: [.font: font, .foregroundColor: isSorted ? Theme.NS.text : Theme.NS.secondary])
        if let sort, isSorted { text.append(NSAttributedString(string: sort.ascending ? "  ↑" : "  ↓", attributes: [.font: font, .foregroundColor: Theme.NS.accent])) }
        text.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: text.length))
        text.draw(in: NSRect(x: frame.minX + inset, y: frame.midY - 7.5, width: frame.width - inset - 14, height: 15))
    }

    override func highlight(_ flag: Bool, withFrame frame: NSRect, in view: NSView) { drawInterior(withFrame: frame, in: view) }
    override func drawSortIndicator(withFrame frame: NSRect, in view: NSView, ascending: Bool, priority: Int) {}
}

final class SkinnedRowView: NSTableRowView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError() }

    private var isHovered = false { didSet { if isHovered != oldValue { needsDisplay = true } } }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        if let window { isHovered = visibleRect.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) }
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func prepareForReuse() { super.prepareForReuse(); isHovered = false }

    override func drawBackground(in dirtyRect: NSRect) {
        Theme.NS.hover.setFill()
        NSRect(x: 14, y: bounds.maxY - 1, width: bounds.width - 28, height: 1).fill(using: .sourceOver)
        if isHovered, !isSelected { Theme.NS.hover.setFill(); shape.fill() }
    }

    override func drawSelection(in dirtyRect: NSRect) { light() }
    override func drawDraggingDestinationFeedback(in dirtyRect: NSRect) { light() }
    override var isEmphasized: Bool { get { false } set {} }

    private var shape: NSBezierPath { NSBezierPath(roundedRect: bounds.insetBy(dx: 6, dy: 1), xRadius: 8, yRadius: 8) }

    /// Light that comes in from the left.
    private func light() {
        let glow = Theme.NS.glow
        NSGradient(colors: [glow.withAlphaComponent(0.22), glow.withAlphaComponent(0.09)])?.draw(in: shape, angle: 0)
        let edge = NSBezierPath(roundedRect: bounds.insetBy(dx: 6.5, dy: 1.5), xRadius: 7.5, yRadius: 7.5)
        glow.withAlphaComponent(0.28).setStroke()
        edge.stroke()
    }
}

/// One cell that can show any `CellContent`. It is reused across columns and rows.
final class SkinnedCellView: NSTableCellView {
    private let tile = TileView()
    private let image = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let bar = BarView()
    private var check: NSButton?
    private var content: CellContent?
    private var isTrailing = false
    private var onToggle: () -> Void = {}

    init() {
        super.init(frame: .zero)
        addSubview(tile)
        for label in [title, detail] {
            label.lineBreakMode = .byTruncatingMiddle
            label.cell?.truncatesLastVisibleLine = true
            label.allowsDefaultTighteningForTruncation = false
            addSubview(label)
        }
        image.imageScaling = .scaleProportionallyDown
        addSubview(image)
        addSubview(bar)
        textField = title
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func toggled() { onToggle() }

    private static func arrow(_ symbol: String, _ text: String, _ tint: NSColor) -> NSAttributedString {
        let isIdle = text.isEmpty, line = NSMutableAttributedString(), style = NSMutableParagraphStyle()
        style.alignment = .right
        line.append(NSAttributedString(string: isIdle ? "–" : text, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: isIdle ? .regular : .medium), .foregroundColor: isIdle ? Theme.NS.tertiary : Theme.NS.text]))
        line.append(NSAttributedString(string: "  " + symbol, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .bold), .foregroundColor: isIdle ? Theme.NS.tertiary : tint]))
        line.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: line.length))
        return line
    }

    func configure(_ new: CellContent, trailing: Bool, onToggle: @escaping () -> Void) {
        self.onToggle = onToggle
        guard new != content || trailing != isTrailing else { return }
        content = new
        isTrailing = trailing
        title.isHidden = false
        image.isHidden = true
        tile.isHidden = true
        detail.isHidden = true
        bar.isHidden = true
        check?.isHidden = true
        title.alignment = trailing ? .right : .left
        title.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
        detail.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        detail.alignment = .left
        detail.textColor = Theme.NS.secondary
        switch new {
        case .text(let text, let tone):
            title.stringValue = text
            title.textColor = tone.color
        case .symbol(let symbol, let tint, let text, let extra, let tone):
            showName(text, isStrong: extra != nil)
            image.isHidden = false
            image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: extra == nil ? 12 : 14, weight: .semibold))
            image.contentTintColor = tint
            tile.isHidden = false
            tile.tint = tint
            if let extra { detail.isHidden = false; detail.stringValue = extra; detail.textColor = tone.color }
        case .icon(let icon, let text):
            showName(text)
            image.isHidden = false
            image.image = icon
            image.contentTintColor = nil
        case .progress(let value, let text, let tone):
            bar.isHidden = false
            (bar.value, bar.tint) = (value, tone.light)
            title.stringValue = text
            title.textColor = Theme.NS.secondary
            title.alignment = .right
        case .meter(let value, let left, let right, let tone):
            bar.isHidden = false
            (bar.value, bar.tint) = (value, tone.light)
            title.stringValue = left
            title.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
            title.textColor = Theme.NS.text
            title.alignment = .left
            detail.isHidden = false
            detail.stringValue = right
            detail.alignment = .right
        case .flow(let down, let up):
            title.attributedStringValue = Self.arrow("↓", down, Theme.NS.glow)
            title.isHidden = down.isEmpty
            detail.isHidden = up.isEmpty
            detail.attributedStringValue = Self.arrow("↑", up, Theme.NS.counter)
        case .status(let symbol, let text, let tone):
            image.isHidden = false
            image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
            image.contentTintColor = tone.color
            title.stringValue = text
            title.textColor = Theme.NS.secondary
        case .toggle(let isOn, let text):
            showName(text)
            let button = check ?? NSButton(checkboxWithTitle: "", target: self, action: #selector(toggled))
            if check == nil { check = button; addSubview(button) }
            button.isHidden = false
            button.state = isOn ? .on : .off
            button.setAccessibilityLabel(text)
        }
        title.toolTip = title.stringValue
        needsLayout = true
    }

    private func showName(_ text: String, isStrong: Bool = false) {
        title.stringValue = text
        title.textColor = Theme.NS.text
        title.font = .systemFont(ofSize: 13, weight: isStrong ? .semibold : .regular)
    }

    override func layout() {
        super.layout()
        let area = bounds.insetBy(dx: 12, dy: 0)
        func line(_ height: CGFloat) -> CGFloat { ((bounds.height - height) / 2).rounded() }
        /// Counted from the top, whichever way the view goes.
        func fromTop(_ y: CGFloat, _ height: CGFloat) -> CGFloat { isFlipped ? y : bounds.height - y - height }
        switch content {
        case .symbol(_, _, _, let extra, _):
            let side: CGFloat = extra == nil ? 24 : 34, x = area.minX + 2 + side + (extra == nil ? 9 : 12)
            tile.frame = NSRect(x: area.minX + 2, y: line(side), width: side, height: side)
            image.frame = tile.frame
            if extra == nil { title.frame = NSRect(x: x, y: line(17), width: max(0, area.maxX - x), height: 17) } else {
                let top = line(35)
                title.frame = NSRect(x: x, y: fromTop(top, 17), width: max(0, area.maxX - x), height: 17)
                detail.frame = NSRect(x: x, y: fromTop(top + 20, 15), width: max(0, area.maxX - x), height: 15)
            }
        case .icon, .status, .toggle:
            var side: CGFloat = 20
            if case .status = content { side = 14 }
            image.frame = NSRect(x: area.minX, y: line(side), width: side, height: side)
            if case .toggle = content { check?.frame = NSRect(x: area.minX, y: line(18), width: 18, height: 18) }
            let x = area.minX + side + (side == 14 ? 6 : 9), height: CGFloat = side == 14 ? 16 : 17
            title.frame = NSRect(x: x, y: line(height), width: max(0, area.maxX - x), height: height)
        case .progress:
            let label: CGFloat = 48
            bar.frame = NSRect(x: area.minX - BarView.halo, y: line(5) - BarView.halo, width: max(0, area.width - label) + BarView.halo * 2, height: 5 + BarView.halo * 2)
            title.frame = NSRect(x: area.maxX - label, y: line(16), width: label, height: 16)
        case .meter:
            let top = line(29), half = (area.width / 2).rounded()
            title.frame = NSRect(x: area.minX, y: fromTop(top, 16), width: half, height: 16)
            detail.frame = NSRect(x: area.minX + half - 30, y: fromTop(top + 1, 15), width: area.width - half + 30, height: 15)
            bar.frame = NSRect(x: area.minX - BarView.halo, y: fromTop(top + 23, 5) - BarView.halo, width: area.width + BarView.halo * 2, height: 5 + BarView.halo * 2)
        case .flow:
            let top = line(34)
            title.frame = NSRect(x: area.minX, y: fromTop(top, 16), width: area.width, height: 16)
            detail.frame = NSRect(x: area.minX, y: fromTop(top + 18, 16), width: area.width, height: 16)
        default:
            title.frame = NSRect(x: area.minX, y: line(16), width: area.width, height: 16)
        }
    }
}

extension Tone {
    /// For what shines instead of what is read.
    var light: NSColor { self == .accent ? Theme.NS.glow : color }
}

/// The square an icon sits on.
private final class TileView: NSView {
    var tint = NSColor.gray { didSet { if tint != oldValue { needsDisplay = true } } }
    override func draw(_ dirtyRect: NSRect) {
        let radius = bounds.height * 0.28, shape = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        NSGradient(colors: [tint.withAlphaComponent(0.24), tint.withAlphaComponent(0.09)])?.draw(in: shape, angle: isFlipped ? 90 : -90)
        let edge = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        tint.withAlphaComponent(0.22).setStroke()
        edge.stroke()
    }
}

private final class BarView: NSView {
    /// Room around the bar for its light.
    static let halo: CGFloat = 6
    var value = 0.0 { didSet { if value != oldValue { needsDisplay = true } } }
    var tint = NSColor.systemBlue { didSet { if tint != oldValue { needsDisplay = true } } }

    override func draw(_ dirtyRect: NSRect) {
        let track = bounds.insetBy(dx: Self.halo, dy: Self.halo), radius = track.height / 2
        guard track.width > 0 else { return }
        Theme.NS.pressed.setFill()
        NSBezierPath(roundedRect: track, xRadius: radius, yRadius: radius).fill()
        guard value > 0 else { return }
        var part = track
        part.size.width = max(track.height, track.width * min(value, 1))
        let shape = NSBezierPath(roundedRect: part, xRadius: radius, yRadius: radius)
        if effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua {
            NSGraphicsContext.saveGraphicsState()
            let light = NSShadow()
            light.shadowColor = tint.withAlphaComponent(0.7)
            light.shadowBlurRadius = Self.halo
            light.set()
            tint.withAlphaComponent(0.6).setFill()
            shape.fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        NSGradient(colors: [tint.blended(withFraction: 0.45, of: Theme.NS.background) ?? tint, tint])?.draw(in: shape, angle: 0)
    }
}
