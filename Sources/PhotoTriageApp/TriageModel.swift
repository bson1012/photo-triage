import Foundation
import AppKit
import PhotoCore

/// 화면 상태와 동작을 모은 모델. 사진 파일은 "휴지통으로 보내기"로만 옮긴다.
@MainActor
final class TriageModel: ObservableObject {
    @Published var folder: URL?
    @Published var groups: [PhotoGroup] = []
    @Published var singles: [PhotoItem] = []
    @Published var hasResult = false
    @Published var totalCount = 0
    @Published var suggestCount = 0
    @Published var reviewCount = 0
    @Published var selected: Set<URL> = []
    @Published var isRunning = false
    @Published var progress: Double = 0
    @Published var message: String?
    @Published var errorMessage: String?

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "선택"
        panel.message = "분석할 사진 폴더를 고르세요"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        folder = url
        startAnalysis()
    }

    func startAnalysis() {
        guard let folder, !isRunning else { return }
        isRunning = true
        progress = 0
        message = nil
        errorMessage = nil
        selected = []

        let config = Config()
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let result = try analyze(folder: folder, config: config) { p in
                    Task { @MainActor in self?.progress = p }
                }
                await MainActor.run {
                    guard let self else { return }
                    self.groups = result.groups
                    self.singles = result.singles
                    self.totalCount = result.totalCount
                    self.suggestCount = result.suggestCount
                    self.reviewCount = result.reviewCount
                    self.hasResult = true
                    self.isRunning = false
                }
            } catch {
                await MainActor.run {
                    self?.errorMessage = error.localizedDescription
                    self?.isRunning = false
                }
            }
        }
    }

    func toggle(_ url: URL) {
        if selected.contains(url) {
            selected.remove(url)
        } else {
            selected.insert(url)
        }
    }

    func selectAllSuggested() {
        for g in groups {
            for item in g.items where item.role == .suggest {
                selected.insert(item.url)
            }
        }
    }

    func clearSelection() {
        selected = []
    }

    /// 선택한 사진을 휴지통으로 보낸다. 완전 삭제가 아니므로 휴지통에서 복구 가능하다.
    func trashSelected() {
        let urls = Array(selected)
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.recycle(urls) { [weak self] trashed, error in
            Task { @MainActor in
                guard let self else { return }
                let removed = Set(trashed.keys)
                self.applyRemoval(removed)
                if let error {
                    self.errorMessage = error.localizedDescription
                }
                self.message = "\(removed.count)장을 휴지통으로 보냈습니다."
            }
        }
    }

    private func applyRemoval(_ removed: Set<URL>) {
        groups = groups.compactMap { g in
            let items = g.items.filter { !removed.contains($0.url) }
            return items.isEmpty ? nil : PhotoGroup(id: g.id, items: items)
        }
        singles = singles.filter { !removed.contains($0.url) }
        selected.subtract(removed)
    }
}