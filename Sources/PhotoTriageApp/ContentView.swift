import SwiftUI
import PhotoCore

struct ContentView: View {
    @StateObject private var model = TriageModel()
    @State private var confirmTrash = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
            Divider()
            footer
        }
        .frame(minWidth: 960, minHeight: 640)
        .alert("휴지통으로 보낼까요?", isPresented: $confirmTrash) {
            Button("취소", role: .cancel) {}
            Button("휴지통으로 보내기", role: .destructive) {
                model.trashSelected()
            }
        } message: {
            Text("\(model.selected.count)장을 휴지통으로 보냅니다. 휴지통에서 다시 꺼낼 수 있습니다.")
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button("폴더 선택") { model.chooseFolder() }
                .disabled(model.isRunning)

            if let folder = model.folder {
                Text(folder.lastPathComponent)
                    .font(.headline)
                    .lineLimit(1)
            }

            Spacer()

            if model.hasResult {
                Text("전체 \(model.totalCount)장 · 묶음 \(model.groups.count)개 · 삭제 제안 \(model.suggestCount)장 · 검토 \(model.reviewCount)장")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button("삭제 제안 모두 선택") { model.selectAllSuggested() }
            }
        }
        .padding(12)
    }

    @ViewBuilder
    private var content: some View {
        if model.isRunning {
            VStack(spacing: 12) {
                ProgressView(value: model.progress)
                    .frame(width: 320)
                Text("분석 중... \(Int(model.progress * 100))%")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if !model.hasResult {
            Text("‘폴더 선택’을 눌러 사진 폴더를 고르세요.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if model.groups.isEmpty {
                        Text("비슷한 사진 묶음이 없습니다.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(model.groups) { group in
                        GroupCard(model: model, group: group)
                    }
                    if !model.singles.isEmpty {
                        SinglesCard(model: model, items: model.singles)
                    }
                }
                .padding(16)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if let error = model.errorMessage {
                Text(error)
                    .foregroundStyle(.red)
                    .font(.callout)
            } else if let message = model.message {
                Text(message)
                    .foregroundStyle(.secondary)
                    .font(.callout)
            }

            Spacer()

            Text("선택 \(model.selected.count)장")
                .font(.callout)
            Button("선택 해제") { model.clearSelection() }
                .disabled(model.selected.isEmpty)
            Button("휴지통으로 보내기") { confirmTrash = true }
                .disabled(model.selected.isEmpty)
                .keyboardShortcut(.delete, modifiers: .command)
        }
        .padding(12)
    }
}