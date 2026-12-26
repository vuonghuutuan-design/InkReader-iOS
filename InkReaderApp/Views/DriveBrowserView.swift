import InkReaderCore
import SwiftUI

struct DriveBrowserView: View {
    @ObservedObject var repository: IosBookRepository
    let onOpenBook: (Book) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var folderStack: [(id: String?, title: String)] = []
    @State private var items: [DriveRemoteItem] = []
    @State private var searchQuery = ""
    @State private var linkInput = ""

    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var statusBanner: String?

    @State private var selectedIds: Set<String> = []
    @State private var activeDownloadItem: DriveRemoteItem?
    @State private var activeDownloadBytes: Int64 = 0
    @State private var activeDownloadTotal: Int64 = -1
    @State private var isBatchDownloading = false

    @State private var showConnectionSettings = false
    @State private var pinDialogFolder: (id: String, url: String)?
    @State private var pinFolderName = ""

    private var currentFolderId: String? { folderStack.last?.id }
    private var currentTitle: String { folderStack.last?.title ?? "Google Drive" }

    var body: some View {
        NavigationStack {
            List {
                linkInputSection

                if !repository.driveConfig.pinnedFolders.isEmpty {
                    pinnedFoldersSection
                }

                if repository.driveConfig.isOAuthConnected {
                    Section {
                        Button {
                            openFolder(id: "root", title: "Google Drive của tôi", resetStack: true)
                        } label: {
                            Label(
                                repository.driveConfig.connectedEmail.isEmpty
                                    ? "Mở Google Drive của tôi"
                                    : "Google Drive (\(repository.driveConfig.connectedEmail))",
                                systemImage: "externaldrive.badge.icloud"
                            )
                            .font(.subheadline.weight(.medium))
                        }
                    }
                }

                if isLoading || activeDownloadItem != nil || statusBanner != nil || errorMessage != nil {
                    Section {
                        if let downloading = activeDownloadItem {
                            HStack(spacing: 12) {
                                ProgressView()
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Đang tải: \(downloading.name)")
                                        .font(.subheadline.weight(.medium))
                                        .lineLimit(1)
                                    Text(downloadProgressSubtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        } else if isLoading {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("Đang tải danh sách Google Drive…")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        if let statusBanner {
                            Label(statusBanner, systemImage: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.green)
                        }
                        if let errorMessage {
                            Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }
                }

                if !folderStack.isEmpty || !items.isEmpty {
                    Section {
                        if !folderStack.isEmpty {
                            HStack {
                                if folderStack.count > 1 {
                                    Button("← Thư mục cha") {
                                        folderStack.removeLast()
                                        refreshCurrentFolder()
                                    }
                                    .font(.caption.weight(.medium))
                                }
                                Spacer()
                                Text(folderStack.map(\.title).joined(separator: " / "))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }

                        ForEach(filteredItems) { item in
                            driveItemRow(item)
                        }
                    } header: {
                        HStack {
                            Text(currentTitle)
                            Spacer()
                            if selectableFilesCount > 0 {
                                Button(selectedIds.isEmpty ? "Chọn nhiều" : "Bỏ chọn (\(selectedIds.count))") {
                                    if selectedIds.isEmpty {
                                        selectedIds = Set(filteredItems.filter { !$0.isFolder }.map(\.id))
                                    } else {
                                        selectedIds.removeAll()
                                    }
                                }
                                .font(.caption)
                            }
                        }
                    }
                }
            }
            .searchable(text: $searchQuery, prompt: "Lọc hoặc tìm sách trên Drive…")
            .onSubmit(of: .search) {
                if repository.driveConfig.isOAuthConnected || currentFolderId != nil {
                    refreshCurrentFolder()
                }
            }
            .navigationTitle("Google Drive")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Đóng") { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !selectedIds.isEmpty {
                        Button("Tải (\(selectedIds.count))") {
                            downloadSelectedBatch()
                        }
                        .fontWeight(.semibold)
                        .disabled(isBatchDownloading || activeDownloadItem != nil)
                    }
                    Button {
                        showConnectionSettings = true
                    } label: {
                        Image(systemName: repository.driveConfig.isOAuthConnected ? "person.crop.circle.badge.checkmark" : "gearshape")
                    }
                }
            }
            .onAppear {
                if items.isEmpty && folderStack.isEmpty {
                    if repository.driveConfig.isOAuthConnected {
                        openFolder(id: "root", title: "Google Drive của tôi", resetStack: true)
                    } else if let firstPin = repository.driveConfig.pinnedFolders.first {
                        openFolder(id: firstPin.folderId, title: firstPin.name, resetStack: true)
                    }
                }
            }
            .sheet(isPresented: $showConnectionSettings) {
                DriveConnectionSettingsSheet(repository: repository) {
                    if repository.driveConfig.isOAuthConnected {
                        openFolder(id: "root", title: "Google Drive của tôi", resetStack: true)
                    }
                }
            }
            .alert("Ghim thư mục Drive", isPresented: Binding(
                get: { pinDialogFolder != nil },
                set: { if !$0 { pinDialogFolder = nil } }
            )) {
                TextField("Tên thư mục gợi nhớ…", text: $pinFolderName)
                Button("Hủy", role: .cancel) { pinDialogFolder = nil }
                Button("Ghim") {
                    if let target = pinDialogFolder {
                        let name = pinFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
                        repository.pinDriveFolder(
                            id: target.id,
                            name: name.isEmpty ? "Thư mục sách" : name,
                            url: target.url
                        )
                    }
                    pinDialogFolder = nil
                }
            } message: {
                Text("Đặt tên thư mục để mở nhanh trong những lần sau.")
            }
        }
    }

    private var linkInputSection: some View {
        Section {
            TextField("Dán link thư mục hoặc link tệp Google Drive…", text: $linkInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)

            HStack(spacing: 10) {
                Button {
                    handleOpenOrDownloadPastedLink(pinAfterOpen: false)
                } label: {
                    Label("Mở / Tải ngay", systemImage: "arrow.down.doc.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(linkInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isLoading)

                Button {
                    handleOpenOrDownloadPastedLink(pinAfterOpen: true)
                } label: {
                    Label("Ghim", systemImage: "pin")
                }
                .buttonStyle(.bordered)
                .disabled(linkInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        } header: {
            Text("Nạp nhanh không cần đăng nhập (Public Link)")
        } footer: {
            Text("Hỗ trợ trực tiếp thư mục hoặc file EPUB / PDF / AZW3 bật quyền 'Bất kỳ ai có đường liên kết đều xem được'.")
        }
    }

    private var pinnedFoldersSection: some View {
        Section("Thư mục đã ghim") {
            ForEach(repository.driveConfig.pinnedFolders) { folder in
                Button {
                    openFolder(id: folder.folderId, title: folder.name, resetStack: true)
                } label: {
                    HStack {
                        Image(systemName: "folder.fill")
                            .foregroundStyle(.blue)
                        Text(folder.name)
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        repository.unpinDriveFolder(id: folder.folderId)
                    } label: {
                        Label("Bỏ ghim", systemImage: "pin.slash")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func driveItemRow(_ item: DriveRemoteItem) -> some View {
        let localBook = repository.activeBooks.first { $0.driveFileId == item.id && $0.isDownloadedLocal }

        if item.isFolder {
            Button {
                openFolder(id: item.id, title: item.name, resetStack: false)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "folder.fill")
                        .font(.title3)
                        .foregroundStyle(.blue)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                        Text("Thư mục")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } else {
            HStack(spacing: 12) {
                Button {
                    if selectedIds.contains(item.id) {
                        selectedIds.remove(item.id)
                    } else {
                        selectedIds.insert(item.id)
                    }
                } label: {
                    Image(systemName: selectedIds.contains(item.id) ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selectedIds.contains(item.id) ? Color.accentColor : .secondary)
                        .font(.title3)
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(2)
                    HStack(spacing: 8) {
                        Text(item.fileExtension.uppercased())
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.15), in: Capsule())

                        if item.sizeBytes > 0 {
                            Text(formatByteSize(item.sizeBytes))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if localBook != nil {
                            Text("Đã tải")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.green)
                        }
                    }
                }

                Spacer()

                if let localBook {
                    Button("Đọc") {
                        onOpenBook(localBook)
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                } else {
                    Button {
                        downloadSingle(item)
                    } label: {
                        Image(systemName: "arrow.down.circle")
                            .font(.title3)
                    }
                    .buttonStyle(.plain)
                    .disabled(activeDownloadItem != nil || isBatchDownloading)
                }
            }
        }
    }

    private var filteredItems: [DriveRemoteItem] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return items }
        return items.filter { $0.name.range(of: q, options: .caseInsensitive) != nil }
    }

    private var selectableFilesCount: Int {
        filteredItems.filter { !$0.isFolder }.count
    }

    private var downloadProgressSubtitle: String {
        if activeDownloadTotal > 0 {
            let pct = Int((Double(activeDownloadBytes) / Double(activeDownloadTotal) * 100).rounded())
            return "\(formatByteSize(activeDownloadBytes)) / \(formatByteSize(activeDownloadTotal)) (\(pct)%)"
        }
        return formatByteSize(activeDownloadBytes)
    }

    private func handleOpenOrDownloadPastedLink(pinAfterOpen: Bool) {
        let trimmed = linkInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let ref = DriveLinkParser.parseDriveUrl(trimmed) else {
            errorMessage = "Link Google Drive không hợp lệ."
            return
        }
        errorMessage = nil

        if pinAfterOpen && ref.kind != .file {
            pinDialogFolder = (ref.id, trimmed)
            pinFolderName = "Sách Drive"
            return
        }

        if ref.kind == .folder {
            openFolder(id: ref.id, title: "Thư mục Drive", resetStack: true)
            return
        }

        let repo = repository
        Task {
            isLoading = true
            let meta = await repo.driveService.resolveSingleFileInfo(
                fileId: ref.id,
                config: repo.driveConfig,
                onConfigUpdated: { next in await MainActor.run { repo.driveConfig = next } }
            )
            isLoading = false
            if meta.isFolder || (ref.kind == .unknown && meta.name == "drive_\(ref.id)") {
                // Attempt listing as folder first if unknown
                if ref.kind == .unknown {
                    do {
                        let listing = try await repo.driveService.listItems(
                            folderId: ref.id,
                            config: repo.driveConfig,
                            onConfigUpdated: { next in await MainActor.run { repo.driveConfig = next } }
                        )
                        folderStack = [(ref.id, listing.folderTitle)]
                        items = listing.items
                        return
                    } catch {
                        // Fall through to single-file download attempt
                    }
                } else {
                    openFolder(id: ref.id, title: meta.name, resetStack: true)
                    return
                }
            }
            downloadSingle(meta)
        }
    }

    private func openFolder(id: String?, title: String, resetStack: Bool) {
        if resetStack {
            folderStack = [(id, title)]
        } else {
            folderStack.append((id, title))
        }
        selectedIds.removeAll()
        refreshCurrentFolder()
    }

    private func refreshCurrentFolder() {
        let targetId = currentFolderId
        let q = searchQuery
        let repo = repository
        isLoading = true
        errorMessage = nil
        statusBanner = nil

        Task {
            do {
                let listing = try await repo.driveService.listItems(
                    folderId: targetId,
                    searchQuery: q,
                    config: repo.driveConfig,
                    onConfigUpdated: { next in await MainActor.run { repo.driveConfig = next } }
                )
                items = listing.items
                if !listing.folderTitle.isEmpty, let lastIdx = folderStack.indices.last {
                    folderStack[lastIdx].title = listing.folderTitle
                }
                isLoading = false
            } catch {
                errorMessage = error.localizedDescription
                isLoading = false
            }
        }
    }

    private func downloadSingle(_ item: DriveRemoteItem) {
        errorMessage = nil
        statusBanner = nil
        activeDownloadItem = item
        activeDownloadBytes = 0
        activeDownloadTotal = item.sizeBytes

        Task {
            do {
                let imported = try await repository.downloadDriveItem(item) { got, total in
                    Task { @MainActor in
                        activeDownloadBytes = got
                        if total > 0 { activeDownloadTotal = total }
                    }
                }
                activeDownloadItem = nil
                statusBanner = "Đã thêm \"\(imported.title)\" vào thư viện."
                HapticTrigger.success(enabled: repository.preferences.hapticsEnabled)
            } catch {
                activeDownloadItem = nil
                errorMessage = error.localizedDescription
            }
        }
    }

    private func downloadSelectedBatch() {
        let targets = filteredItems.filter { !$0.isFolder && selectedIds.contains($0.id) }
        guard !targets.isEmpty else { return }

        isBatchDownloading = true
        errorMessage = nil
        statusBanner = nil

        Task {
            var okCount = 0
            for item in targets {
                activeDownloadItem = item
                activeDownloadBytes = 0
                activeDownloadTotal = item.sizeBytes
                do {
                    _ = try await repository.downloadDriveItem(item) { got, total in
                        Task { @MainActor in
                            activeDownloadBytes = got
                            if total > 0 { activeDownloadTotal = total }
                        }
                    }
                    okCount += 1
                    selectedIds.remove(item.id)
                } catch {
                    errorMessage = "Lỗi tải \(item.name): \(error.localizedDescription)"
                }
            }
            activeDownloadItem = nil
            isBatchDownloading = false
            if okCount > 0 {
                statusBanner = "Đã tải xong \(okCount)/\(targets.count) sách vào iPhone."
                HapticTrigger.success(enabled: repository.preferences.hapticsEnabled)
            }
        }
    }
}

// MARK: - Drive Connection & Backup Sheet

struct DriveConnectionSettingsSheet: View {
    @ObservedObject var repository: IosBookRepository
    let onConnected: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var clientIdInput = ""
    @State private var clientSecretInput = ""
    @State private var manualAccessTokenInput = ""
    @State private var apiKeyInput = ""

    @State private var isBusy = false
    @State private var feedbackMessage: String?
    @State private var isErrorFeedback = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Trạng thái tài khoản") {
                    if repository.driveConfig.isOAuthConnected {
                        Label(
                            repository.driveConfig.connectedEmail.isEmpty
                                ? "Đã kết nối Google Drive (Token hoạt động)"
                                : "Đã kết nối: \(repository.driveConfig.connectedEmail)",
                            systemImage: "checkmark.seal.fill"
                        )
                        .foregroundStyle(.green)

                        Button("Ngắt kết nối Drive", role: .destructive) {
                            repository.signOutDrive()
                            feedbackMessage = "Đã đăng xuất tài khoản Google Drive."
                            isErrorFeedback = false
                        }
                    } else {
                        Label("Chưa đăng nhập (vẫn tải được link/thư mục công khai)", systemImage: "icloud.slash")
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    TextField("iOS OAuth Client ID (…apps.googleusercontent.com)", text: $clientIdInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Client Secret (để trống nếu là iOS Client ID)", text: $clientSecretInput)
                        .textInputAutocapitalization(.never)

                    Button {
                        startPKCEOAuth()
                    } label: {
                        Label("Đăng nhập Google Drive (OAuth PKCE)", systemImage: "person.badge.key.fill")
                    }
                    .disabled(clientIdInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isBusy)
                } header: {
                    Text("Cách 1: OAuth 2.0 trên iOS (ASWebAuthenticationSession)")
                } footer: {
                    Text("Khi tạo iOS OAuth Client ID trong Google Cloud Console, iOS tự nhận scheme callback ngược com.googleusercontent.apps.<CLIENT_PREFIX>.")
                }

                Section {
                    SecureField("Dán OAuth Access Token tạm thời…", text: $manualAccessTokenInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Google Drive API Key (cho thư mục public lớn)", text: $apiKeyInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button("Lưu Token / API Key") {
                        repository.updateDriveConfig { cfg in
                            cfg.oauthClientId = clientIdInput.trimmingCharacters(in: .whitespacesAndNewlines)
                            cfg.oauthClientSecret = clientSecretInput.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !manualAccessTokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                cfg.accessToken = manualAccessTokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
                                cfg.tokenExpiresAtMs = 0
                            }
                            cfg.driveApiKey = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                        feedbackMessage = "Đã lưu cấu hình Google Drive."
                        isErrorFeedback = false
                        onConnected()
                    }
                } header: {
                    Text("Cách 2: Dán Access Token hoặc API Key")
                }

                Section("Đồng bộ tiến độ & ghi chú lên Drive") {
                    Button {
                        pushCloudBackup()
                    } label: {
                        Label("Đẩy sao lưu lên 'InkReader Backup'", systemImage: "icloud.and.arrow.up")
                    }
                    .disabled(!repository.driveConfig.isOAuthConnected || isBusy)

                    Button {
                        pullCloudBackup()
                    } label: {
                        Label("Khôi phục tiến độ từ Drive", systemImage: "icloud.and.arrow.down")
                    }
                    .disabled(!repository.driveConfig.isOAuthConnected || isBusy)
                }

                if let feedbackMessage {
                    Section {
                        Text(feedbackMessage)
                            .font(.caption)
                            .foregroundStyle(isErrorFeedback ? .red : .green)
                    }
                }
            }
            .navigationTitle("Cài đặt Google Drive")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Xong") { dismiss() }
                }
            }
            .onAppear {
                clientIdInput = repository.driveConfig.oauthClientId
                clientSecretInput = repository.driveConfig.oauthClientSecret
                apiKeyInput = repository.driveConfig.driveApiKey
            }
        }
    }

    private func startPKCEOAuth() {
        isBusy = true
        feedbackMessage = nil
        Task {
            do {
                try await repository.signInDrivePKCE(clientId: clientIdInput, clientSecret: clientSecretInput)
                isBusy = false
                isErrorFeedback = false
                feedbackMessage = "Kết nối Google Drive thành công!"
                onConnected()
            } catch {
                isBusy = false
                isErrorFeedback = true
                feedbackMessage = error.localizedDescription
            }
        }
    }

    private func pushCloudBackup() {
        isBusy = true
        feedbackMessage = nil
        Task {
            do {
                let msg = try await repository.pushBackupToDrive()
                isBusy = false
                isErrorFeedback = false
                feedbackMessage = msg
            } catch {
                isBusy = false
                isErrorFeedback = true
                feedbackMessage = error.localizedDescription
            }
        }
    }

    private func pullCloudBackup() {
        isBusy = true
        feedbackMessage = nil
        Task {
            do {
                let msg = try await repository.pullBackupFromDrive()
                isBusy = false
                isErrorFeedback = false
                feedbackMessage = msg
            } catch {
                isBusy = false
                isErrorFeedback = true
                feedbackMessage = error.localizedDescription
            }
        }
    }
}
