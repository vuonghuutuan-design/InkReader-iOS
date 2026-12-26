import InkReaderCore
import SwiftUI

@main
struct InkReaderApp: App {
    @StateObject private var repository = IosBookRepository()
    @State private var openedBookId: String?
    @State private var importErrorAlert: String?

    var body: some Scene {
        WindowGroup {
            LibraryView(repository: repository, openedBookId: $openedBookId)
                .preferredColorScheme(repository.preferences.theme.preferredColorScheme)
                .onOpenURL { incomingURL in
                    handleIncomingFileURL(incomingURL)
                }
                .alert("Không mở được tệp", isPresented: Binding(
                    get: { importErrorAlert != nil },
                    set: { if !$0 { importErrorAlert = nil } }
                )) {
                    Button("Đóng", role: .cancel) { importErrorAlert = nil }
                } message: {
                    Text(importErrorAlert ?? "")
                }
                .task {
                    if repository.preferences.autoOpenLastBook,
                       openedBookId == nil,
                       let last = repository.activeBooks
                        .sorted(by: { ($0.lastReadAtMs ?? $0.addedAtMs) > ($1.lastReadAtMs ?? $1.addedAtMs) })
                        .first {
                        openedBookId = last.id
                    }
                }
        }
    }

    private func handleIncomingFileURL(_ url: URL) {
        guard url.isFileURL else { return }
        Task {
            do {
                let imported = try await repository.importLocalFile(url: url, isSecurityScoped: true)
                openedBookId = imported.id
            } catch {
                importErrorAlert = error.localizedDescription
            }
        }
    }
}
