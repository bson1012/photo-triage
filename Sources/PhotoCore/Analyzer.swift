import Foundation
import Vision
import ImageIO
import CoreGraphics

// MARK: - 공개 설정

public struct Config {
    public var featureDistance: Float = 0.6        // Vision 특징값 거리. 이하이면 "비슷함"
    public var dHashMaxBits: Int = 12              // 구도 해시 차이 허용 비트 수 (0~64)
    public var maxGapSeconds: TimeInterval = 600   // 이 시간 안에 찍힌 사진끼리만 비교
    public var neighborWindow: Int = 10            // 시간순으로 뒤쪽 몇 장까지 비교할지
    public var mainFaceMinWidth: Double = 0.05     // 얼굴 너비/사진 너비 이상이면 주인공
    public var eyeOpenRatio: Double = 0.18         // 눈 높이/너비. 이보다 작으면 감은 것
    public var subjectBlurVariance: Double = 60    // 주인공 영역(없으면 전체) 선명도 하한
    public var darkLuma: Double = 40               // 평균 밝기(0~255)가 이보다 낮으면 어두움
    public var brightLuma: Double = 215            // 이보다 높으면 밝음
    public var qualityMargin: Double = 0.15        // 베스트 얼굴 품질보다 이만큼 낮으면 품질 문제
    public var scoreGap: Double = 0.25             // 베스트와 종합 점수 차이가 이보다 크면 삭제 제안
    public var debug = false                       // true면 지표와 사진쌍 거리를 출력

    public init() {}
}

// MARK: - 공개 결과 모델

public enum PhotoRole: String, Codable, Sendable {
    case best = "베스트"
    case suggest = "삭제 제안"
    case review = "검토"
    case keep = "유지"
}

public struct PhotoItem: Identifiable, Codable, Hashable, Sendable {
    public let url: URL
    public let date: String
    public let mainFaces: Int
    public let role: PhotoRole
    public let score: Double
    public let reason: String

    public var id: String { url.path }

    public init(url: URL, date: String, mainFaces: Int, role: PhotoRole, score: Double, reason: String) {
        self.url = url
        self.date = date
        self.mainFaces = mainFaces
        self.role = role
        self.score = score
        self.reason = reason
    }
}

public struct PhotoGroup: Identifiable, Sendable {
    public let id: Int
    public let items: [PhotoItem]

    public init(id: Int, items: [PhotoItem]) {
        self.id = id
        self.items = items
    }
}

public struct AnalysisResult: Sendable {
    public let groups: [PhotoGroup]    // 2장 이상 묶음
    public let singles: [PhotoItem]    // 단독 사진 (검토 또는 유지)
    public let totalCount: Int
    public let suggestCount: Int
    public let reviewCount: Int
}

// MARK: - 내부 모델

struct Face {
    var eyeOpen: Double?       // 눈 랜드마크를 못 찾으면 nil (판정 불가)
    var widthRatio: Double     // 얼굴 너비 / 사진 너비
    var rect: CGRect           // 정규화 좌표 (원점 왼쪽 아래)
    var touchesEdge: Bool      // 프레임 가장자리에 걸림
    var isMain: Bool           // 주인공 여부 (절대 크기 기준)
}

struct Photo {
    let url: URL
    let date: Date
    var loaded = false
    var featurePrint: VNFeaturePrintObservation? = nil
    var dhash: UInt64? = nil
    var faces: [Face] = []
    var globalSharp: Double = 0          // 사진 전체 선명도
    var subjectSharp: Double? = nil      // 주인공 얼굴 영역 선명도 (가장 흐린 주인공 기준)
    var meanLuma: Double = 128           // 평균 밝기
    var captureQuality: Double? = nil    // Vision 얼굴 품질 (0~1, 주인공 평균)
    var mainCount = 0
    var closedCount = 0                  // 눈 감은 주인공 수
    var unknownCount = 0                 // 눈 판정 불가 주인공 수
    var cutOffCount = 0                  // 가장자리에 잘린 주인공 수
    var eyeFraction: Double = 1
    var subjectBlurry = false
    var exposureIssue: String? = nil     // "어두움" / "밝음"
    var score: Double = 0
}

struct ImageStats {
    let variance: Double   // 라플라시안 분산 (선명도)
    let mean: Double       // 평균 밝기
}

struct Detection {
    let faces: [Face]
    let quality: Double?
}

// MARK: - 이미지 로드 / 촬영일

func loadImage(_ url: URL) -> CGImage? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    let opts: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceThumbnailMaxPixelSize: 2048,   // 얼굴 영역 선명도를 위해 해상도를 넉넉히
        kCGImageSourceCreateThumbnailWithTransform: true
    ]
    return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
}

/// 앱의 목록 표시용 작은 썸네일
public func makeThumbnail(url: URL, maxPixel: Int = 400) -> CGImage? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    let opts: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        kCGImageSourceCreateThumbnailWithTransform: true
    ]
    return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
}

func captureDate(_ url: URL) -> Date {
    if let src = CGImageSourceCreateWithURL(url as CFURL, nil),
       let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
       let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any],
       let s = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
        let f = DateFormatter()
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        f.locale = Locale(identifier: "en_US_POSIX")
        if let d = f.date(from: s) { return d }
    }
    let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
    return (attrs?[.creationDate] as? Date) ?? Date.distantPast
}

// MARK: - 그레이스케일 / 선명도 / 밝기

func grayscale(_ img: CGImage, width w: Int, height h: Int) -> [UInt8]? {
    var px = [UInt8](repeating: 0, count: w * h)
    let ok: Bool = px.withUnsafeMutableBytes { raw in
        guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h,
                                  bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return true
    }
    return ok ? px : nil
}

func imageStats(_ img: CGImage) -> ImageStats {
    let s = min(1.0, 512.0 / Double(max(img.width, img.height)))
    let w = max(3, Int(Double(img.width) * s))
    let h = max(3, Int(Double(img.height) * s))
    guard let p = grayscale(img, width: w, height: h) else {
        return ImageStats(variance: 0, mean: 128)
    }

    var brightSum = 0.0
    for v in p { brightSum += Double(v) }
    let meanLuma = brightSum / Double(p.count)

    var sum = 0.0, sumSq = 0.0, n = 0.0
    for y in 1..<(h - 1) {
        for x in 1..<(w - 1) {
            let i = y * w + x
            let l = 4 * Double(p[i]) - Double(p[i - 1]) - Double(p[i + 1])
                  - Double(p[i - w]) - Double(p[i + w])
            sum += l
            sumSq += l * l
            n += 1
        }
    }
    let variance: Double = n > 0 ? sumSq / n - (sum / n) * (sum / n) : 0
    return ImageStats(variance: variance, mean: meanLuma)
}

// 주인공 얼굴 영역만 잘라서 선명도 측정. 배경 보케는 여기 포함되지 않는다.
func subjectSharpness(_ img: CGImage, faces: [Face]) -> Double? {
    let W = Double(img.width), H = Double(img.height)
    let pad = 0.05
    var values: [Double] = []
    for f in faces where f.isMain {
        let minX = Double(f.rect.minX), maxY = Double(f.rect.maxY)
        let fw = Double(f.rect.width), fh = Double(f.rect.height)
        let x = max(0, minX - pad) * W
        let y = max(0, 1 - maxY - pad) * H          // 이미지 좌표는 위가 0
        let w = min(W - x, (fw + 2 * pad) * W)
        let h = min(H - y, (fh + 2 * pad) * H)
        guard w > 8, h > 8 else { continue }
        let rect = CGRect(x: CGFloat(x), y: CGFloat(y), width: CGFloat(w), height: CGFloat(h))
        guard let crop = img.cropping(to: rect) else { continue }
        values.append(imageStats(crop).variance)
    }
    return values.min()
}

// MARK: - 구도 해시 (dHash)

func dHash(_ img: CGImage) -> UInt64? {
    guard let px = grayscale(img, width: 9, height: 8) else { return nil }
    var h: UInt64 = 0
    for y in 0..<8 {
        for x in 0..<8 {
            h <<= 1
            if px[y * 9 + x] > px[y * 9 + x + 1] { h |= 1 }
        }
    }
    return h
}

func hamming(_ a: UInt64?, _ b: UInt64?) -> Int? {
    guard let a, let b else { return nil }
    return (a ^ b).nonzeroBitCount
}

// MARK: - 유사도 (Vision feature print)

func featurePrint(_ img: CGImage) -> VNFeaturePrintObservation? {
    let req = VNGenerateImageFeaturePrintRequest()
    do {
        try VNImageRequestHandler(cgImage: img, options: [:]).perform([req])
    } catch {
        return nil
    }
    return req.results?.first as? VNFeaturePrintObservation
}

func featureDistance(_ a: VNFeaturePrintObservation?, _ b: VNFeaturePrintObservation?) -> Float? {
    guard let a, let b else { return nil }
    var d: Float = 0
    do {
        try a.computeDistance(&d, to: b)
        return d
    } catch {
        return nil
    }
}

// MARK: - 얼굴: 위치, 눈 뜸 정도, 주인공 여부, 얼굴 품질

func detectFaces(_ img: CGImage, cfg: Config) -> Detection {
    let landmarks = VNDetectFaceLandmarksRequest()
    let quality = VNDetectFaceCaptureQualityRequest()
    do {
        try VNImageRequestHandler(cgImage: img, options: [:]).perform([landmarks, quality])
    } catch {
        return Detection(faces: [], quality: nil)
    }

    let W = Double(img.width), H = Double(img.height)
    let faces: [Face] = (landmarks.results ?? []).map { obs in
        let bb = obs.boundingBox
        var ratios: [Double] = []
        for region in [obs.landmarks?.leftEye, obs.landmarks?.rightEye] {
            guard let pts = region?.normalizedPoints, pts.count >= 2 else { continue }
            let xs = pts.map { Double($0.x) }
            let ys = pts.map { Double($0.y) }
            // 랜드마크는 얼굴 박스 기준 정규화 좌표이므로 실제 픽셀 비율로 환산
            let pw = (xs.max()! - xs.min()!) * Double(bb.width) * W
            let ph = (ys.max()! - ys.min()!) * Double(bb.height) * H
            if pw > 0 { ratios.append(ph / pw) }
        }
        let eye: Double? = ratios.isEmpty ? nil : ratios.reduce(0, +) / Double(ratios.count)
        let edge = bb.minX < 0.01 || bb.maxX > 0.99 || bb.minY < 0.01 || bb.maxY > 0.99
        let w = Double(bb.width)
        return Face(eyeOpen: eye,
                    widthRatio: w,
                    rect: bb,
                    touchesEdge: edge,
                    isMain: w >= cfg.mainFaceMinWidth)
    }

    // 주인공 얼굴들의 Vision 얼굴 품질 평균 (표정, 조명, 자세, 흐림 등을 종합한 값)
    let qs = (quality.results ?? [])
        .filter { Double($0.boundingBox.width) >= cfg.mainFaceMinWidth }
        .compactMap { $0.faceCaptureQuality }
        .map { Double($0) }
    let q: Double? = qs.isEmpty ? nil : qs.reduce(0, +) / Double(qs.count)

    return Detection(faces: faces, quality: q)
}

// MARK: - 점수와 문제점 계산

func computeFlags(_ p: inout Photo, cfg: Config) {
    let mainFaces = p.faces.filter { $0.isMain }
    p.mainCount = mainFaces.count
    let known = mainFaces.compactMap { $0.eyeOpen }
    p.unknownCount = mainFaces.count - known.count
    p.closedCount = known.filter { $0 < cfg.eyeOpenRatio }.count
    p.cutOffCount = mainFaces.filter { $0.touchesEdge }.count
    // 눈 판정 불가 얼굴은 비율에서 빼서 중립으로 둔다
    p.eyeFraction = known.isEmpty ? 1.0 : Double(known.count - p.closedCount) / Double(known.count)

    // 주인공이 있으면 주인공 영역 선명도, 없으면 전체 선명도로 판단
    let sharp = p.subjectSharp ?? p.globalSharp
    p.subjectBlurry = sharp < cfg.subjectBlurVariance

    if p.meanLuma < cfg.darkLuma {
        p.exposureIssue = "어두움"
    } else if p.meanLuma > cfg.brightLuma {
        p.exposureIssue = "밝음"
    } else {
        p.exposureIssue = nil
    }

    let sharpScore = min(sharp / (cfg.subjectBlurVariance * 3), 1.0)
    let qualityScore = p.captureQuality ?? 0.5
    let exposureScore = p.exposureIssue == nil ? 1.0 : 0.0
    p.score = 0.4 * p.eyeFraction + 0.3 * sharpScore + 0.2 * qualityScore + 0.1 * exposureScore
}

// MARK: - Union-Find

final class DisjointSet {
    private var parent: [Int]
    init(_ n: Int) { parent = Array(0..<n) }
    func find(_ x: Int) -> Int {
        var x = x
        while parent[x] != x {
            parent[x] = parent[parent[x]]
            x = parent[x]
        }
        return x
    }
    func union(_ a: Int, _ b: Int) {
        parent[find(a)] = find(b)
    }
}

// MARK: - 공개 진입점

/// 폴더의 사진을 분석해서 묶음과 삭제 제안을 돌려준다. 파일은 건드리지 않는다.
public func analyze(folder: URL, config cfg: Config, progress: ((Double) -> Void)? = nil) throws -> AnalysisResult {
    let exts: Set<String> = ["jpg", "jpeg", "heic", "png"]
    let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        .filter { exts.contains($0.pathExtension.lowercased()) }

    var photos: [Photo] = files
        .map { Photo(url: $0, date: captureDate($0)) }
        .sorted { $0.date < $1.date }

    let total = photos.count
    for i in photos.indices {
        progress?(Double(i) / Double(max(total, 1)))
        guard let img = loadImage(photos[i].url) else { continue }
        photos[i].loaded = true
        photos[i].featurePrint = featurePrint(img)
        photos[i].dhash = dHash(img)

        let stats = imageStats(img)
        photos[i].globalSharp = stats.variance
        photos[i].meanLuma = stats.mean

        let det = detectFaces(img, cfg: cfg)
        photos[i].faces = det.faces
        photos[i].captureQuality = det.quality
        photos[i].subjectSharp = subjectSharpness(img, faces: det.faces)

        computeFlags(&photos[i], cfg: cfg)

        if cfg.debug {
            let p = photos[i]
            let subj = p.subjectSharp.map { String(format: "%.0f", $0) } ?? "-"
            let q = p.captureQuality.map { String(format: "%.2f", $0) } ?? "-"
            print("[지표] \(p.url.lastPathComponent) 주인공 \(p.mainCount)명 · 눈감음 \(p.closedCount) · 잘림 \(p.cutOffCount) · 주인공선명 \(subj) · 전체선명 \(String(format: "%.0f", p.globalSharp)) · 밝기 \(String(format: "%.0f", p.meanLuma)) · 얼굴품질 \(q)")
        }
    }
    photos = photos.filter { $0.loaded }
    progress?(1)

    // 시간순으로 앞뒤 일정 범위 안의 사진쌍을 비교하고, 비슷하면 같은 묶음으로 연결
    let ds = DisjointSet(photos.count)
    for i in photos.indices {
        let upper = min(photos.count, i + 1 + cfg.neighborWindow)
        guard i + 1 < upper else { continue }
        for j in (i + 1)..<upper {
            let gap = photos[j].date.timeIntervalSince(photos[i].date)
            if gap > cfg.maxGapSeconds { break }   // 시간순이므로 뒤는 더 멀어짐

            let fd = featureDistance(photos[i].featurePrint, photos[j].featurePrint)
            let hd = hamming(photos[i].dhash, photos[j].dhash)
            let fdOK = (fd ?? Float.infinity) <= cfg.featureDistance
            let hdOK = (hd ?? Int.max) <= cfg.dHashMaxBits

            if cfg.debug {
                let fdText = fd.map { String(format: "%.2f", Double($0)) } ?? "-"
                let hdText = hd.map { String($0) } ?? "-"
                let mark = (fdOK || hdOK) ? "→ 묶음" : ""
                print("[쌍] \(photos[i].url.lastPathComponent) ↔ \(photos[j].url.lastPathComponent)  간격 \(Int(gap))초  특징거리 \(fdText)  구도차이 \(hdText)비트 \(mark)")
            }

            if fdOK || hdOK {
                ds.union(i, j)
            }
        }
    }

    var buckets: [Int: [Int]] = [:]
    for i in photos.indices {
        buckets[ds.find(i), default: []].append(i)
    }
    let groupIndices = buckets.values.map { $0.sorted() }.sorted { $0[0] < $1[0] }

    // 판정
    let dateFmt = DateFormatter()
    dateFmt.dateFormat = "yyyy-MM-dd HH:mm:ss"

    var groups: [PhotoGroup] = []
    var singles: [PhotoItem] = []
    var suggestCount = 0
    var reviewCount = 0

    for g in groupIndices {
        guard let bestIdx = g.max(by: { photos[$0].score < photos[$1].score }) else { continue }
        let best = photos[bestIdx]
        let isMulti = g.count > 1
        var rows: [PhotoItem] = []

        for i in g {
            let p = photos[i]
            let isBest = isMulti && i == bestIdx

            // 문제점: 사진 자체의 결함
            var defects: [String] = []
            if p.closedCount > 0 { defects.append("주인공 \(p.closedCount)명 눈 감음") }
            if p.subjectBlurry { defects.append(p.mainCount > 0 ? "주인공 흔들림·흐림" : "전체 흐림") }
            if p.cutOffCount > 0 { defects.append("얼굴 잘림") }
            if let e = p.exposureIssue { defects.append("노출 이상(\(e))") }

            // 같은 묶음 베스트와 비교한 상대적 얼굴 품질 문제
            var lowQuality = false
            if !isBest, isMulti,
               let q = p.captureQuality, let bq = best.captureQuality,
               q < bq - cfg.qualityMargin {
                lowQuality = true
                defects.append("얼굴 품질 낮음(베스트 대비)")
            }

            // 참고 정보: 판단에는 쓰지 않음
            var notes: [String] = []
            if p.unknownCount > 0 { notes.append("눈 판정 불가 \(p.unknownCount)명") }

            let role: PhotoRole
            var reasons: [String]

            if isBest {
                role = .best
                reasons = ["같은 장면 중 최고 점수"]
            } else if isMulti {
                let worse = p.closedCount > best.closedCount
                    || (p.subjectBlurry && !best.subjectBlurry)
                    || (p.cutOffCount > 0 && best.cutOffCount == 0)
                    || (p.exposureIssue != nil && best.exposureIssue == nil)
                    || lowQuality
                    || p.score < best.score - cfg.scoreGap
                if worse {
                    role = .suggest
                    suggestCount += 1
                    reasons = defects.isEmpty ? ["베스트와 종합 점수 차이 큼"] : defects
                } else if !defects.isEmpty {
                    role = .review
                    reviewCount += 1
                    reasons = defects
                } else {
                    role = .review
                    reviewCount += 1
                    reasons = ["같은 장면, 점수 낮음"]
                }
            } else if !defects.isEmpty {
                role = .review
                reviewCount += 1
                reasons = defects
            } else {
                role = .keep
                reasons = []
            }

            reasons += notes
            rows.append(PhotoItem(url: p.url,
                                  date: dateFmt.string(from: p.date),
                                  mainFaces: p.mainCount,
                                  role: role,
                                  score: (p.score * 100).rounded() / 100,
                                  reason: reasons.joined(separator: ", ")))
        }

        if isMulti {
            groups.append(PhotoGroup(id: groups.count, items: rows))
        } else {
            singles.append(contentsOf: rows)
        }
    }

    return AnalysisResult(groups: groups,
                          singles: singles,
                          totalCount: photos.count,
                          suggestCount: suggestCount,
                          reviewCount: reviewCount)
}
