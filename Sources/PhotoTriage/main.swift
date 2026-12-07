import Foundation
import ImageIO
import PhotoCore

// MARK: - HTML 화면용 데이터 만들기

/// 썸네일을 JPEG로 만들어 data URL 문자열로 돌려준다 (HTML에 바로 넣을 수 있게)
func thumbnailDataURL(_ url: URL) -> String? {
    guard let cg = makeThumbnail(url: url, maxPixel: 400) else { return nil }
    let out = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { return nil }
    return "data:image/jpeg;base64," + (out as Data).base64EncodedString()
}

func itemPayload(_ item: PhotoItem) -> [String: Any] {
    var d: [String: Any] = [
        "path": item.url.path,
        "name": item.url.lastPathComponent,
        "date": item.date,
        "role": item.role.rawValue,
        "score": item.score,
        "reason": item.reason,
        "mainFaces": item.mainFaces,
    ]
    if let thumb = thumbnailDataURL(item.url) {
        d["thumb"] = thumb
    }
    return d
}

func webPayload(_ result: AnalysisResult) throws -> Data {
    let payload: [String: Any] = [
        "totalCount": result.totalCount,
        "suggestCount": result.suggestCount,
        "reviewCount": result.reviewCount,
        "groups": result.groups.map { g in g.items.map { itemPayload($0) } },
        "singles": result.singles.map { itemPayload($0) },
    ]
    return try JSONSerialization.data(withJSONObject: payload)
}

// MARK: - 실행

// 사용법: swift run PhotoTriage <사진 폴더> [옵션]
let argv = Array(CommandLine.arguments.dropFirst())
guard let folderPath = argv.first else {
    print("사용법: swift run PhotoTriage <사진 폴더> [--web] [--debug] [--distance 0.6] [--hash-bits 12] [--main-width 0.05] [--blur 60]")
    exit(1)
}

var cfg = Config()
cfg.debug = argv.contains("--debug")
if let i = argv.firstIndex(of: "--distance"), i + 1 < argv.count, let v = Float(argv[i + 1]) {
    cfg.featureDistance = v
}
if let i = argv.firstIndex(of: "--hash-bits"), i + 1 < argv.count, let v = Int(argv[i + 1]) {
    cfg.dHashMaxBits = v
}
if let i = argv.firstIndex(of: "--main-width"), i + 1 < argv.count, let v = Double(argv[i + 1]) {
    cfg.mainFaceMinWidth = v
}
if let i = argv.firstIndex(of: "--blur"), i + 1 < argv.count, let v = Double(argv[i + 1]) {
    cfg.subjectBlurVariance = v
}

print("사진 분석 중...")
let result = try analyze(folder: URL(fileURLWithPath: folderPath, isDirectory: true), config: cfg)

for g in result.groups {
    print("\n그룹 \(g.id + 1) (\(g.items.count)장)")
    for r in g.items {
        let tail = r.reason.isEmpty ? "" : " · \(r.reason)"
        print("  [\(r.role.rawValue)] \(r.url.lastPathComponent) · \(r.date) · 주인공 \(r.mainFaces)명 · 점수 \(r.score)\(tail)")
    }
}

print("\n요약: 전체 \(result.totalCount)장 / 묶음 \(result.groups.count)개 (단독 \(result.singles.count)장)")
print("삭제 제안 \(result.suggestCount)장 / 검토 \(result.reviewCount)장")
print("삭제는 하지 않았습니다. 최종 결정은 직접 하세요.")

let outDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)

// 터미널 리포트 (JSON)
let reportURL = outDir.appendingPathComponent("triage_report.json")
let report: [[PhotoItem]] = result.groups.map { $0.items } + result.singles.map { [$0] }
let enc = JSONEncoder()
enc.outputFormatting = [.prettyPrinted, .sortedKeys]
try enc.encode(report).write(to: reportURL)
print("리포트 저장: \(reportURL.path)")

// HTML 화면용 데이터 (--web 옵션일 때만)
if argv.contains("--web") {
    let webURL = outDir.appendingPathComponent("triage_data.json")
    try webPayload(result).write(to: webURL)
    print("HTML 화면용 데이터 저장: \(webURL.path)")
    print("PhotoTriageHTML 폴더의 index.html을 브라우저로 열고 이 파일을 끌어다 놓으세요.")
}
