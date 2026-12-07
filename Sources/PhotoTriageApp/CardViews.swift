import SwiftUI
import AppKit
import PhotoCore

struct GroupCard: View {
    @ObservedObject var model: TriageModel
    let group: PhotoGroup

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("묶음 \(group.id + 1) · \(group.items.count)장")
                .font(.headline)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(group.items) { item in
                        PhotoCard(model: model, item: item)
                    }
                }
                .padding(.bottom, 4)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.gray.opacity(0.08)))
    }
}

struct SinglesCard: View {
    @ObservedObject var model: TriageModel
    let items: [PhotoItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("단독 사진 · \(items.count)장")
                .font(.headline)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(items) { item in
                        PhotoCard(model: model, item: item)
                    }
                }
                .padding(.bottom, 4)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.gray.opacity(0.08)))
    }
}

struct PhotoCard: View {
    @ObservedObject var model: TriageModel
    let item: PhotoItem
    @State private var image: NSImage?

    private var isSelected: Bool {
        model.selected.contains(item.url)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                Group {
                    if let image {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Rectangle().fill(Color.gray.opacity(0.2))
                    }
                }
                .frame(width: 200, height: 200)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(isSelected ? Color.red : Color.clear, lineWidth: 3)
                )

                RoleBadge(role: item.role)
                    .padding(6)
            }

            Toggle(isOn: Binding(
                get: { isSelected },
                set: { _ in model.toggle(item.url) }
            )) {
                Text(item.url.lastPathComponent)
                    .font(.caption)
                    .lineLimit(1)
            }
            .toggleStyle(.checkbox)

            Text(item.reason)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .frame(width: 200, alignment: .leading)

            Text("점수 \(item.score, specifier: "%.2f") · 주인공 \(item.mainFaces)명")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(width: 200, alignment: .leading)
        .task(id: item.url) {
            let url = item.url
            image = await Task.detached(priority: .utility) {
                makeThumbnail(url: url, maxPixel: 400).map { NSImage(cgImage: $0, size: .zero) }
            }.value
        }
    }
}

struct RoleBadge: View {
    let role: PhotoRole

    var body: some View {
        Text(role.rawValue)
            .font(.caption2.bold())
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color(for: role))
            .foregroundStyle(.white)
            .clipShape(Capsule())
    }

    private func color(for role: PhotoRole) -> Color {
        switch role {
        case .best: return .green
        case .suggest: return .red
        case .review: return .orange
        case .keep: return .gray
        }
    }
}