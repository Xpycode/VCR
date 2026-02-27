import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - FileTableView

/// NSTableView wrapper that displays file entries with Status, Name, Size, and Issues columns.
struct FileTableView: NSViewRepresentable {
    let entries: [FileEntry]
    @Binding var selectedFileID: UUID?

    var onScan: (UUID) -> Void
    var onRemove: (UUID) -> Void
    var onQueueRepair: (UUID) -> Void
    var onDropFiles: ([URL]) -> Void

    // MARK: - Column Identifiers

    private enum Column: String {
        case status = "StatusColumn"
        case name = "NameColumn"
        case size = "SizeColumn"
        case issues = "IssuesColumn"

        var identifier: NSUserInterfaceItemIdentifier {
            NSUserInterfaceItemIdentifier(rawValue)
        }
    }

    // MARK: - NSViewRepresentable

    func makeNSView(context: Context) -> NSScrollView {
        let tableView = NSTableView()
        tableView.style = .plain
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = false
        tableView.rowHeight = 28
        tableView.intercellSpacing = NSSize(width: 8, height: 0)
        tableView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        tableView.headerView = NSTableHeaderView()

        // Status column — fixed 28pt
        let statusCol = NSTableColumn(identifier: Column.status.identifier)
        statusCol.title = ""
        statusCol.width = 28
        statusCol.minWidth = 28
        statusCol.maxWidth = 28
        statusCol.isEditable = false
        tableView.addTableColumn(statusCol)

        // Name column — flexible
        let nameCol = NSTableColumn(identifier: Column.name.identifier)
        nameCol.title = "Name"
        nameCol.minWidth = 120
        nameCol.isEditable = false
        nameCol.resizingMask = .autoresizingMask
        tableView.addTableColumn(nameCol)

        // Size column — fixed 80pt
        let sizeCol = NSTableColumn(identifier: Column.size.identifier)
        sizeCol.title = "Size"
        sizeCol.width = 80
        sizeCol.minWidth = 60
        sizeCol.maxWidth = 120
        sizeCol.isEditable = false
        tableView.addTableColumn(sizeCol)

        // Issues column — fixed 60pt
        let issuesCol = NSTableColumn(identifier: Column.issues.identifier)
        issuesCol.title = "Issues"
        issuesCol.width = 60
        issuesCol.minWidth = 50
        issuesCol.maxWidth = 80
        issuesCol.isEditable = false
        tableView.addTableColumn(issuesCol)

        tableView.dataSource = context.coordinator
        tableView.delegate = context.coordinator

        // Drag-and-drop: accept file URLs
        tableView.registerForDraggedTypes([.fileURL])

        // Context menu
        let menu = NSMenu()
        menu.delegate = context.coordinator
        tableView.menu = menu

        let scrollView = NSScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true

        context.coordinator.tableView = tableView

        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let tableView = scrollView.documentView as? NSTableView else { return }
        let coordinator = context.coordinator

        let oldEntries = coordinator.entries
        let newEntries = entries

        // Update the coordinator's data
        coordinator.entries = newEntries
        coordinator.selectedFileID = selectedFileID
        coordinator.onScan = onScan
        coordinator.onRemove = onRemove
        coordinator.onQueueRepair = onQueueRepair
        coordinator.onDropFiles = onDropFiles

        // Diff: compare by ID lists
        let oldIDs = oldEntries.map(\.id)
        let newIDs = newEntries.map(\.id)

        if oldIDs != newIDs {
            // Structural change (add/remove) — full reload
            tableView.reloadData()
        } else {
            // Same structure — selective reload for changed rows
            var changedRows = IndexSet()
            for (index, newEntry) in newEntries.enumerated() {
                if oldEntries[index] != newEntry {
                    changedRows.insert(index)
                }
            }
            if !changedRows.isEmpty {
                let allColumns = IndexSet(integersIn: 0..<tableView.numberOfColumns)
                tableView.reloadData(forRowIndexes: changedRows, columnIndexes: allColumns)
            }
        }

        // Sync selection from SwiftUI → AppKit (guard against loops)
        if !coordinator.isUpdatingSelection {
            let desiredRow: Int
            if let selectedID = selectedFileID,
               let index = newEntries.firstIndex(where: { $0.id == selectedID }) {
                desiredRow = index
            } else {
                desiredRow = -1
            }

            if tableView.selectedRow != desiredRow {
                coordinator.isUpdatingSelection = true
                if desiredRow >= 0 {
                    tableView.selectRowIndexes(IndexSet(integer: desiredRow), byExtendingSelection: false)
                } else {
                    tableView.deselectAll(nil)
                }
                // Defer reset to next run loop — AppKit may fire
                // tableViewSelectionDidChange asynchronously after selectRowIndexes.
                DispatchQueue.main.async {
                    coordinator.isUpdatingSelection = false
                }
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate,
        NSDraggingDestination
    {
        var entries: [FileEntry] = []
        var selectedFileID: UUID?
        var onScan: (UUID) -> Void = { _ in }
        var onRemove: (UUID) -> Void = { _ in }
        var onQueueRepair: (UUID) -> Void = { _ in }
        var onDropFiles: ([URL]) -> Void = { _ in }
        var isUpdatingSelection = false
        weak var tableView: NSTableView?

        private let parent: FileTableView
        private let byteFormatter: ByteCountFormatter = {
            let f = ByteCountFormatter()
            f.countStyle = .file
            return f
        }()

        init(parent: FileTableView) {
            self.parent = parent
        }

        // MARK: - DataSource

        func numberOfRows(in tableView: NSTableView) -> Int {
            entries.count
        }

        func tableView(
            _ tableView: NSTableView,
            viewFor tableColumn: NSTableColumn?,
            row: Int
        ) -> NSView? {
            guard row < entries.count,
                  let columnID = tableColumn?.identifier
            else { return nil }

            let entry = entries[row]

            switch columnID {
            case Column.status.identifier:
                return statusCell(for: entry, in: tableView)
            case Column.name.identifier:
                return nameCell(for: entry, in: tableView)
            case Column.size.identifier:
                return sizeCell(for: entry, in: tableView)
            case Column.issues.identifier:
                return issuesCell(for: entry, in: tableView)
            default:
                return nil
            }
        }

        // MARK: - Cell Factories

        private func statusCell(for entry: FileEntry, in tableView: NSTableView) -> NSView {
            let identifier = Column.status.identifier
            let cell =
                tableView.makeView(withIdentifier: identifier, owner: nil) as? NSTableCellView
                ?? makeImageCell(identifier: identifier)

            let spinnerID = NSUserInterfaceItemIdentifier("StatusSpinner")

            if entry.isScanning {
                // Replace image with spinner
                cell.imageView?.isHidden = true
                let spinner: NSProgressIndicator
                if let existing = cell.subviews.first(where: { $0.identifier == spinnerID })
                    as? NSProgressIndicator
                {
                    spinner = existing
                } else {
                    spinner = NSProgressIndicator()
                    spinner.identifier = spinnerID
                    spinner.style = .spinning
                    spinner.controlSize = .small
                    spinner.isIndeterminate = true
                    spinner.translatesAutoresizingMaskIntoConstraints = false
                    cell.addSubview(spinner)
                    NSLayoutConstraint.activate([
                        spinner.centerXAnchor.constraint(equalTo: cell.centerXAnchor),
                        spinner.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                        spinner.widthAnchor.constraint(equalToConstant: 16),
                        spinner.heightAnchor.constraint(equalToConstant: 16),
                    ])
                }
                spinner.isHidden = false
                spinner.startAnimation(nil)
            } else {
                // Show SF Symbol
                cell.subviews.first(where: { $0.identifier == spinnerID })?.isHidden = true
                cell.imageView?.isHidden = false

                if let result = entry.scanResult {
                    switch result.status {
                    case .healthy:
                        cell.imageView?.image = NSImage(
                            systemSymbolName: "checkmark.circle.fill",
                            accessibilityDescription: "Clean")
                        cell.imageView?.contentTintColor = .systemGreen
                    case .warnings:
                        cell.imageView?.image = NSImage(
                            systemSymbolName: "exclamationmark.triangle.fill",
                            accessibilityDescription: "Warnings")
                        cell.imageView?.contentTintColor = .systemYellow
                    case .errors:
                        cell.imageView?.image = NSImage(
                            systemSymbolName: "xmark.circle.fill",
                            accessibilityDescription: "Errors")
                        cell.imageView?.contentTintColor = .systemRed
                    }
                } else {
                    cell.imageView?.image = NSImage(
                        systemSymbolName: "circle.dashed",
                        accessibilityDescription: "Pending")
                    cell.imageView?.contentTintColor = .secondaryLabelColor
                }
            }

            return cell
        }

        private func nameCell(for entry: FileEntry, in tableView: NSTableView) -> NSView {
            let identifier = Column.name.identifier
            let cell =
                tableView.makeView(withIdentifier: identifier, owner: nil) as? NSTableCellView
                ?? makeTextCell(identifier: identifier)

            var displayName = entry.file.fileName
            if entry.isScanning, let progress = entry.scanProgress {
                let pct = Int(progress.percentage * 100)
                displayName += " (scanning \(pct)%)"
            }
            cell.textField?.stringValue = displayName
            cell.textField?.lineBreakMode = .byTruncatingMiddle
            cell.textField?.toolTip = entry.file.url.path

            return cell
        }

        private func sizeCell(for entry: FileEntry, in tableView: NSTableView) -> NSView {
            let identifier = Column.size.identifier
            let cell =
                tableView.makeView(withIdentifier: identifier, owner: nil) as? NSTableCellView
                ?? makeTextCell(identifier: identifier)

            cell.textField?.stringValue = byteFormatter.string(fromByteCount: entry.file.fileSize)
            cell.textField?.alignment = .right
            cell.textField?.font = .monospacedDigitSystemFont(
                ofSize: NSFont.smallSystemFontSize, weight: .regular)
            cell.textField?.textColor = .secondaryLabelColor

            return cell
        }

        private func issuesCell(for entry: FileEntry, in tableView: NSTableView) -> NSView {
            let identifier = Column.issues.identifier
            let cell =
                tableView.makeView(withIdentifier: identifier, owner: nil) as? NSTableCellView
                ?? makeTextCell(identifier: identifier)

            let count = entry.issueCount
            if count > 0 {
                cell.textField?.stringValue = "\(count)"
                cell.textField?.alignment = .center
                cell.textField?.font = .monospacedDigitSystemFont(
                    ofSize: NSFont.smallSystemFontSize, weight: .medium)

                if let status = entry.scanResult?.status {
                    switch status {
                    case .healthy: cell.textField?.textColor = .secondaryLabelColor
                    case .warnings: cell.textField?.textColor = .systemYellow
                    case .errors: cell.textField?.textColor = .systemRed
                    }
                }
            } else {
                cell.textField?.stringValue = entry.scanResult != nil ? "—" : ""
                cell.textField?.alignment = .center
                cell.textField?.textColor = .tertiaryLabelColor
            }

            return cell
        }

        // MARK: - Cell Reuse Helpers

        private func makeTextCell(identifier: NSUserInterfaceItemIdentifier) -> NSTableCellView {
            let cell = NSTableCellView()
            cell.identifier = identifier

            let textField = NSTextField(labelWithString: "")
            textField.translatesAutoresizingMaskIntoConstraints = false
            textField.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            textField.lineBreakMode = .byTruncatingTail
            textField.cell?.truncatesLastVisibleLine = true
            cell.addSubview(textField)
            cell.textField = textField

            NSLayoutConstraint.activate([
                textField.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                textField.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                textField.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])

            return cell
        }

        private func makeImageCell(identifier: NSUserInterfaceItemIdentifier) -> NSTableCellView {
            let cell = NSTableCellView()
            cell.identifier = identifier

            let imageView = NSImageView()
            imageView.translatesAutoresizingMaskIntoConstraints = false
            imageView.imageScaling = .scaleProportionallyDown
            cell.addSubview(imageView)
            cell.imageView = imageView

            NSLayoutConstraint.activate([
                imageView.centerXAnchor.constraint(equalTo: cell.centerXAnchor),
                imageView.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                imageView.widthAnchor.constraint(equalToConstant: 16),
                imageView.heightAnchor.constraint(equalToConstant: 16),
            ])

            return cell
        }

        // MARK: - Delegate (Selection)

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isUpdatingSelection else { return }
            isUpdatingSelection = true
            defer { isUpdatingSelection = false }

            guard let tableView else { return }
            let row = tableView.selectedRow
            let newID = row >= 0 && row < entries.count ? entries[row].id : nil

            if parent.selectedFileID != newID {
                parent.selectedFileID = newID
            }
        }

        // MARK: - Context Menu

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()

            guard let tableView,
                  tableView.clickedRow >= 0,
                  tableView.clickedRow < entries.count
            else { return }

            let entry = entries[tableView.clickedRow]

            let scanItem = NSMenuItem(title: "Scan", action: #selector(contextScan(_:)), keyEquivalent: "")
            scanItem.target = self
            scanItem.representedObject = entry.id
            scanItem.isEnabled = !entry.isScanning && entry.scanResult == nil
            menu.addItem(scanItem)

            let removeItem = NSMenuItem(
                title: "Remove", action: #selector(contextRemove(_:)), keyEquivalent: "")
            removeItem.target = self
            removeItem.representedObject = entry.id
            menu.addItem(removeItem)

            if entry.hasRepairableIssues {
                menu.addItem(.separator())
                let repairItem = NSMenuItem(
                    title: "Queue Repair", action: #selector(contextQueueRepair(_:)),
                    keyEquivalent: "")
                repairItem.target = self
                repairItem.representedObject = entry.id
                menu.addItem(repairItem)
            }
        }

        @objc private func contextScan(_ sender: NSMenuItem) {
            guard let id = sender.representedObject as? UUID else { return }
            onScan(id)
        }

        @objc private func contextRemove(_ sender: NSMenuItem) {
            guard let id = sender.representedObject as? UUID else { return }
            onRemove(id)
        }

        @objc private func contextQueueRepair(_ sender: NSMenuItem) {
            guard let id = sender.representedObject as? UUID else { return }
            onQueueRepair(id)
        }

        // MARK: - Drag and Drop

        func tableView(
            _ tableView: NSTableView,
            validateDrop info: any NSDraggingInfo,
            proposedRow row: Int,
            proposedDropOperation dropOperation: NSTableView.DropOperation
        ) -> NSDragOperation {
            guard info.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: nil)
            else {
                return []
            }
            // Retarget to "on entire table" rather than between rows
            tableView.setDropRow(-1, dropOperation: .on)
            return .copy
        }

        func tableView(
            _ tableView: NSTableView,
            acceptDrop info: any NSDraggingInfo,
            row: Int,
            dropOperation: NSTableView.DropOperation
        ) -> Bool {
            guard
                let urls = info.draggingPasteboard.readObjects(
                    forClasses: [NSURL.self],
                    options: [.urlReadingFileURLsOnly: true]
                ) as? [URL],
                !urls.isEmpty
            else { return false }

            onDropFiles(urls)
            return true
        }
    }
}
