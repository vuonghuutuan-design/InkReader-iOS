import InkReaderCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Shelves Manager Sheet

struct ShelvesManagerSheet: View {
    @ObservedObject var repository: IosBookRepository
    let selectedShelfId: String?
    let onSelectShelf: (String?) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var newShelfName = ""

    var body: some View {
        NavigationStack {
            List {
                Section("Tạo giá sách mới") {
                    HStack {
                        TextField("Ví dụ: Tiểu thuyết, Kỹ năng…", text: $newShelfName)
                        Button("Thêm") {
                            repository.createShelf(name: newShelfName)
                            newShelfName = ""
                        }
                        .disabled(newShelfName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                Section("Danh sách giá sách") {
                    Button {
                        onSelectShelf(nil)
                        dismiss()
                    } label: {
                        HStack {
                            Text("Tất cả kệ")
                                .foregroundStyle(.primary)
                            Spacer()
                            if selectedShelfId == nil {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                    }

                    ForEach(repository.shelves) { shelf in
                        let count = repository.activeBooks.filter { $0.shelfIds.contains(shelf.id) }.count
                        Button {
                            onSelectShelf(shelf.id)
                            dismiss()
                        } label: {
                            HStack {
                                Label("\(shelf.name) (\(count))", systemImage: "books.vertical")
                                    .foregroundStyle(.primary)
                                Spacer()
                                if selectedShelfId == shelf.id {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                if selectedShelfId == shelf.id { onSelectShelf(nil) }
                                repository.deleteShelf(id: shelf.id)
                            } label: {
                                Label("Xóa", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .navigationTitle("Giá sách")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Đóng") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Text Replacements Sheet

struct TextReplacementsSheet: View {
    @ObservedObject var repository: IosBookRepository
    @Environment(\.dismiss) private var dismiss

    @State private var pattern = ""
    @State private var replacement = ""
    @State private var caseSensitive = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Thêm quy tắc thay thế chữ khi đọc") {
                    TextField("Từ gốc cần tìm…", text: $pattern)
                    TextField("Thay thành…", text: $replacement)
                    Toggle("Phân biệt hoa thường", isOn: $caseSensitive)
                    Button("Thêm quy tắc") {
                        repository.addTextReplacement(
                            sourcePattern: pattern,
                            replacementText: replacement,
                            caseSensitive: caseSensitive
                        )
                        pattern = ""
                        replacement = ""
                    }
                    .disabled(pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                Section("Quy tắc hiện có (\(repository.replacements.count))") {
                    ForEach(repository.replacements) { rule in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\"\(rule.sourcePattern)\" → \"\(rule.replacementText)\"")
                                    .font(.subheadline)
                                Text(rule.caseSensitive ? "Phân biệt hoa thường" : "Không phân biệt hoa thường")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { rule.enabled },
                                set: { _ in repository.toggleTextReplacement(id: rule.id) }
                            ))
                            .labelsHidden()
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                repository.deleteTextReplacement(id: rule.id)
                            } label: {
                                Label("Xóa", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .navigationTitle("Thay thế từ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Xong") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Trash Sheet

struct TrashManagerSheet: View {
    @ObservedObject var repository: IosBookRepository
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(repository.trashedBooks) { book in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(book.title)
                                .font(.subheadline.weight(.medium))
                            Text("\(book.format.displayLabel) · \(formatByteSize(repository.diskSizeBytes(for: book)))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Khôi phục") {
                            repository.restoreFromTrash(bookId: book.id)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            repository.deletePermanently(bookId: book.id)
                        } label: {
                            Label("Xóa vĩnh viễn", systemImage: "trash.slash")
                        }
                    }
                }
            }
            .overlay {
                if repository.trashedBooks.isEmpty {
                    ContentUnavailableView("Thùng rác trống", systemImage: "trash")
                }
            }
            .navigationTitle("Thùng rác (\(repository.trashedBooks.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !repository.trashedBooks.isEmpty {
                        Button("Dọn sạch", role: .destructive) {
                            repository.emptyTrash()
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Đóng") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Stats Sheet

struct ReadingStatsSheet: View {
    @ObservedObject var repository: IosBookRepository
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let active = repository.activeBooks
        let completed = active.filter { $0.readingStatus == .completed }.count
        let reading = active.filter { $0.readingStatus == .reading }.count
        let totalTimeMs = active.reduce(Int64(0)) { $0 + $1.readingTimeMs }

        NavigationStack {
            List {
                Section("Tổng quan đọc sách") {
                    LabeledContent("Tổng số sách", value: "\(active.count)")
                    LabeledContent("Đang đọc", value: "\(reading)")
                    LabeledContent("Đã hoàn thành", value: "\(completed)")
                    LabeledContent("Tổng thời gian đọc", value: formatReadingDuration(totalTimeMs))
                    LabeledContent("Dấu trang đã lưu", value: "\(repository.bookmarks.count)")
                    LabeledContent("Đánh dấu & ghi chú", value: "\(repository.highlights.count)")
                    LabeledContent("Dung lượng trên iPhone", value: formatByteSize(repository.totalStorageBytes))
                }
            }
            .navigationTitle("Thống kê")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Đóng") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Backup & Storage Sheet

struct BackupAndStorageSheet: View {
    @ObservedObject var repository: IosBookRepository
    @Environment(\.dismiss) private var dismiss

    @State private var options = BackupOptions()
    @State private var showExporter = false
    @State private var showImporter = false
    @State private var exportDocument: BackupJsonDocument?
    @State private var message: String?
    @State private var isError = false
    @State private var isSyncingDrive = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Tùy chọn sao lưu JSON (tương thích FoldReader & InkReader)") {
                    Toggle("Bao gồm cài đặt hiển thị OLED", isOn: $options.includePreferences)
                    Toggle("Bao gồm quy tắc thay thế từ", isOn: $options.includeReplacements)
                    Toggle("Bao gồm sách trong thùng rác", isOn: $options.includeTrash)

                    Button {
                        do {
                            let (data, _) = try repository.exportBackupJsonData(options: options)
                            exportDocument = BackupJsonDocument(data: data)
                            showExporter = true
                        } catch {
                            message = error.localizedDescription
                            isError = true
                        }
                    } label: {
                        Label("Xuất tệp sao lưu .json (Files)", systemImage: "square.and.arrow.up")
                    }

                    Button {
                        showImporter = true
                    } label: {
                        Label("Khôi phục từ tệp .json", systemImage: "square.and.arrow.down")
                    }
                }

                Section("Đồng bộ Google Drive") {
                    Button {
                        syncDriveBackup(isUpload: true)
                    } label: {
                        Label("Đẩy sao lưu lên 'InkReader Backup'", systemImage: "icloud.and.arrow.up")
                    }
                    .disabled(!repository.driveConfig.isOAuthConnected || isSyncingDrive)

                    Button {
                        syncDriveBackup(isUpload: false)
                    } label: {
                        Label("Khôi phục từ Drive cá nhân", systemImage: "icloud.and.arrow.down")
                    }
                    .disabled(!repository.driveConfig.isOAuthConnected || isSyncingDrive)
                }

                Section("Quản lý dung lượng (\(formatByteSize(repository.totalStorageBytes)))") {
                    Button {
                        let freed = repository.clearTempCaches()
                        message = "Đã dọn bộ nhớ tạm (\(formatByteSize(freed)))."
                        isError = false
                    } label: {
                        Label("Xóa tệp tải tạm", systemImage: "sparkles")
                    }

                    ForEach(repository.activeBooks) { book in
                        let bytes = repository.diskSizeBytes(for: book)
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(book.title)
                                    .font(.subheadline)
                                    .lineLimit(1)
                                Text(book.isDownloadedLocal ? formatByteSize(bytes) : "Đã giải phóng (chỉ giữ tiến độ)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if book.isDownloadedLocal, book.driveFileId != nil {
                                Button("Giải phóng") {
                                    repository.freeLocalStorageForDriveBook(book.id)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                }

                if let message {
                    Section {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(isError ? .red : .green)
                    }
                }
            }
            .navigationTitle("Sao lưu & Bộ nhớ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Xong") { dismiss() }
                }
            }
            .fileExporter(
                isPresented: $showExporter,
                document: exportDocument,
                contentType: .json,
                defaultFilename: "inkreader_ios_backup.json"
            ) { result in
                switch result {
                case .success:
                    message = "Đã lưu tệp sao lưu thành công."
                    isError = false
                case .failure(let err):
                    message = err.localizedDescription
                    isError = true
                }
            }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.json],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    do {
                        let raw = try String(contentsOf: url, encoding: .utf8)
                        message = try repository.applyImportedBackupJson(raw)
                        isError = false
                    } catch {
                        message = error.localizedDescription
                        isError = true
                    }
                case .failure(let err):
                    message = err.localizedDescription
                    isError = true
                }
            }
        }
    }

    private func syncDriveBackup(isUpload: Bool) {
        isSyncingDrive = true
        message = nil
        Task {
            do {
                let res = isUpload
                    ? try await repository.pushBackupToDrive(options: options)
                    : try await repository.pullBackupFromDrive()
                isSyncingDrive = false
                isError = false
                message = res
            } catch {
                isSyncingDrive = false
                isError = true
                message = error.localizedDescription
            }
        }
    }
}

struct BackupJsonDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

// MARK: - Edit Book Metadata & Shelves Sheet

struct EditBookSheet: View {
    let book: Book
    @ObservedObject var repository: IosBookRepository
    @Environment(\.dismiss) private var dismiss

    @State private var title: String
    @State private var author: String

    init(book: Book, repository: IosBookRepository) {
        self.book = book
        self.repository = repository
        _title = State(initialValue: book.title)
        _author = State(initialValue: book.author)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Thông tin sách") {
                    TextField("Tên sách", text: $title)
                    TextField("Tác giả", text: $author)
                }

                if !repository.shelves.isEmpty {
                    Section("Gắn vào giá sách") {
                        let currentBook = repository.books.first(where: { $0.id == book.id }) ?? book
                        ForEach(repository.shelves) { shelf in
                            let onShelf = currentBook.shelfIds.contains(shelf.id)
                            Button {
                                repository.toggleBookShelf(bookId: book.id, shelfId: shelf.id)
                            } label: {
                                HStack {
                                    Text(shelf.name)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    if onShelf {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Sửa thông tin")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Hủy") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Lưu") {
                        repository.renameBook(bookId: book.id, title: title, author: author)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}
