import Foundation
import AVFoundation
import Vision
import CoreGraphics
import UIKit

/// Joints we track (subset of Vision's body pose joints).
enum J: String, CaseIterable, Hashable {
    case nose, neck, lSh, rSh, lEl, rEl, lWr, rWr, root, lHip, rHip, lKn, rKn, lAn, rAn

    var vision: VNHumanBodyPoseObservation.JointName {
        switch self {
        case .nose: return .nose
        case .neck: return .neck
        case .lSh: return .leftShoulder
        case .rSh: return .rightShoulder
        case .lEl: return .leftElbow
        case .rEl: return .rightElbow
        case .lWr: return .leftWrist
        case .rWr: return .rightWrist
        case .root: return .root
        case .lHip: return .leftHip
        case .rHip: return .rightHip
        case .lKn: return .leftKnee
        case .rKn: return .rightKnee
        case .lAn: return .leftAnkle
        case .rAn: return .rightAnkle
        }
    }

    static let bones: [(J, J)] = [
        (.lSh, .rSh), (.lSh, .lEl), (.lEl, .lWr), (.rSh, .rEl), (.rEl, .rWr),
        (.lSh, .lHip), (.rSh, .rHip), (.lHip, .rHip), (.lHip, .lKn), (.lKn, .lAn),
        (.rHip, .rKn), (.rKn, .rAn), (.neck, .nose)
    ]
}

/// Joint positions for one analysed frame, normalized 0...1, origin top-left of the upright video.
typealias Pose = [J: CGPoint]

enum Phase: String, CaseIterable {
    case catchBall = "Catch"
    case dip = "Dip"
    case load = "Load"
    case set = "Set point"
    case release = "Release"
    case apex = "Apex"
    case land = "Land"

    var ko: String {
        switch self {
        case .catchBall: return "캐치"
        case .dip: return "딥"
        case .load: return "최대 굽힘"
        case .set: return "셋포인트"
        case .release: return "릴리스"
        case .apex: return "점프 정점"
        case .land: return "착지"
        }
    }
}

struct Metric: Identifiable {
    let id = UUID()
    let group: String
    let name: String
    let value: String
    let note: String
}

struct SpinResult {
    var rps: Double
    var frames: Int
    var rotations: Int
    var axisTilt: Double?
}

/// Result of analysing one shot.
struct ShotAnalysis {
    var fps: Double
    var aspect: CGFloat                  // width / height of the upright video
    var frames: [Int]                    // video frame index per sample
    var poses: [Pose]                    // smoothed pose per sample
    var shootingRight: Bool
    var phases: [Phase: Int] = [:]       // phase -> video frame
    var metrics: [Metric] = []
    var stall: (Int, Int)?               // hitch interval (video frames)
    var series: [Series] = []
    var keyImages: [Phase: CGImage] = [:]
    var num = ShotNumbers()
    var assessment: Assessment?
    var handFlex: [Int: Double] = [:]    // video frame -> wrist flexion (deg) around release

    struct Series: Identifiable {
        let id = UUID()
        let name: String
        let points: [(Double, Double)]   // (seconds, value)
    }

    /// Pose for an arbitrary video frame (nearest sample, linear blend between samples).
    func pose(at frame: Int) -> Pose? {
        guard let first = frames.first, let last = frames.last, frame >= first - 2, frame <= last + 2 else { return nil }
        var lo = 0, hi = frames.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if frames[mid] <= frame { lo = mid } else { hi = mid }
        }
        let f0 = frames[lo], f1 = frames[hi]
        if f1 == f0 || frame <= f0 { return poses[lo] }
        if frame >= f1 { return poses[hi] }
        let t = CGFloat(frame - f0) / CGFloat(f1 - f0)
        var out: Pose = [:]
        for (k, a) in poses[lo] {
            if let b = poses[hi][k] {
                out[k] = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            } else {
                out[k] = a
            }
        }
        return out
    }

    func angle(_ p: Pose, _ a: J, _ b: J, _ c: J) -> Double? {
        guard let pa = p[a], let pb = p[b], let pc = p[c] else { return nil }
        let s = CGPoint(x: aspect, y: 1)
        return jointAngle(CGPoint(x: pa.x * s.x, y: pa.y), CGPoint(x: pb.x * s.x, y: pb.y), CGPoint(x: pc.x * s.x, y: pc.y))
    }

    var side: (sh: J, el: J, wr: J, hip: J, kn: J, an: J) {
        shootingRight ? (.rSh, .rEl, .rWr, .rHip, .rKn, .rAn) : (.lSh, .lEl, .lWr, .lHip, .lKn, .lAn)
    }
}

enum AnalysisError: LocalizedError {
    case noPerson
    var errorDescription: String? { "선수를 인식하지 못했습니다. 전신이 보이는 영상인지 확인해 주세요." }
}

/// Runs Vision body-pose detection over a frame range and derives phases + metrics.
enum ShotAnalyzer {
    static func run(url: URL, fps: Double, range: ClosedRange<Int>, videoSize: CGSize,
                    progress: @escaping @Sendable (Double) -> Void) async throws -> ShotAnalysis {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        gen.maximumSize = CGSize(width: 720, height: 720)

        let stride = max(1, Int((fps / 60).rounded()))
        let maxSpan = Int(fps * 15)
        let lo = range.lowerBound
        let hi = min(range.upperBound, lo + maxSpan)
        let sampleFrames = Array(Swift.stride(from: lo, through: hi, by: stride))

        var raw: [Pose?] = []
        var lastRoot: CGPoint?
        for (i, f) in sampleFrames.enumerated() {
            try Task.checkCancellation()
            let t = CMTime(seconds: (Double(f) + 0.5) / fps, preferredTimescale: 600_000)
            var pose: Pose?
            if let img = try? await gen.image(at: t).image {
                pose = detect(img, near: lastRoot)
                if let r = pose?[.root] ?? pose?[.neck] { lastRoot = r }
            }
            raw.append(pose)
            if i % 4 == 0 { progress(Double(i + 1) / Double(sampleFrames.count) * 0.92) }
        }
        guard raw.compactMap({ $0 }).count >= max(5, raw.count / 4) else { throw AnalysisError.noPerson }

        let aspect = videoSize.height > 0 ? videoSize.width / videoSize.height : 9.0 / 16.0
        var a = ShotAnalysis(fps: fps, aspect: aspect, frames: sampleFrames, poses: smooth(fill(raw)), shootingRight: true)
        derive(&a)

        // hand pose around the release: wrist flexion (snap) for the follow-through style
        if let rel = a.phases[.release] {
            let hgen = AVAssetImageGenerator(asset: asset)
            hgen.appliesPreferredTrackTransform = true
            hgen.requestedTimeToleranceBefore = .zero
            hgen.requestedTimeToleranceAfter = .zero
            hgen.maximumSize = CGSize(width: 1280, height: 1280)
            let s = a.side
            let f0 = max(lo, rel - Int(fps * 0.1)), f1 = min(hi, rel + Int(fps * 0.35))
            if f1 > f0 {
                for f in Swift.stride(from: f0, through: f1, by: stride) {
                    try Task.checkCancellation()
                    guard let p = a.pose(at: f), let wr = p[s.wr], let el = p[s.el] else { continue }
                    let t = CMTime(seconds: (Double(f) + 0.5) / fps, preferredTimescale: 600_000)
                    if let img = try? await hgen.image(at: t).image, let fx = handFlex(img, wrist: wr, elbow: el, aspect: aspect) {
                        a.handFlex[f] = fx
                    }
                }
            }
            derive(&a)
        }

        // key frames for the report
        for ph in [Phase.dip, .set, .release] {
            if let f = a.phases[ph] {
                let t = CMTime(seconds: (Double(f) + 0.5) / fps, preferredTimescale: 600_000)
                if let img = try? await gen.image(at: t).image { a.keyImages[ph] = img }
            }
        }
        progress(1)
        return a
    }

    /// Detect the body closest to the previous one (or the largest one).
    static func detect(_ img: CGImage, near: CGPoint?) -> Pose? {
        let req = VNDetectHumanBodyPoseRequest()
        let handler = VNImageRequestHandler(cgImage: img, orientation: .up, options: [:])
        do { try handler.perform([req]) } catch { return nil }
        guard let obs = req.results, !obs.isEmpty else { return nil }
        var best: (Pose, CGFloat)?
        for o in obs {
            guard let pts = try? o.recognizedPoints(.all) else { continue }
            var pose: Pose = [:]
            for j in J.allCases {
                if let p = pts[j.vision], p.confidence > 0.25 {
                    pose[j] = CGPoint(x: p.location.x, y: 1 - p.location.y)
                }
            }
            guard pose.count >= 8 else { continue }
            let xs = pose.values.map(\.x), ys = pose.values.map(\.y)
            let area = (xs.max()! - xs.min()!) * (ys.max()! - ys.min()!)
            var score = area
            if let n = near, let c = pose[.root] ?? pose[.neck] {
                score = area - hypot(c.x - n.x, c.y - n.y) * 2
            }
            if best == nil || score > best!.1 { best = (pose, score) }
        }
        return best?.0
    }

    /// Fill missing joints by linear interpolation across samples.
    static func fill(_ raw: [Pose?]) -> [Pose] {
        var out = raw.map { $0 ?? [:] }
        for j in J.allCases {
            let idx = out.indices.filter { out[$0][j] != nil }
            guard let f = idx.first, let l = idx.last else { continue }
            for i in 0..<f { out[i][j] = out[f][j] }
            for i in (l + 1)..<max(l + 1, out.count) { out[i][j] = out[l][j] }
            for k in 0..<(idx.count - 1) {
                let a = idx[k], b = idx[k + 1]
                guard b - a > 1, let pa = out[a][j], let pb = out[b][j] else { continue }
                for i in (a + 1)..<b {
                    let t = CGFloat(i - a) / CGFloat(b - a)
                    out[i][j] = CGPoint(x: pa.x + (pb.x - pa.x) * t, y: pa.y + (pb.y - pa.y) * t)
                }
            }
        }
        return out
    }

    static func smooth(_ poses: [Pose], r: Int = 1) -> [Pose] {
        guard poses.count > 2 else { return poses }
        return poses.indices.map { i in
            var p: Pose = [:]
            for j in J.allCases {
                var sx: CGFloat = 0, sy: CGFloat = 0, n: CGFloat = 0
                for k in max(0, i - r)...min(poses.count - 1, i + r) {
                    if let q = poses[k][j] { sx += q.x; sy += q.y; n += 1 }
                }
                if n > 0 { p[j] = CGPoint(x: sx / n, y: sy / n) }
            }
            return p
        }
    }

    // MARK: phases + metrics

    /// Angle between forearm and hand (wrist -> middle MCP) for the hand closest to the body-pose wrist.
    static func handFlex(_ img: CGImage, wrist: CGPoint, elbow: CGPoint, aspect: CGFloat) -> Double? {
        let req = VNDetectHumanHandPoseRequest()
        req.maximumHandCount = 2
        let handler = VNImageRequestHandler(cgImage: img, orientation: .up, options: [:])
        do { try handler.perform([req]) } catch { return nil }
        guard let obs = req.results else { return nil }
        var best: (Double, CGFloat)?
        for o in obs {
            guard let w = try? o.recognizedPoint(.wrist), let m = try? o.recognizedPoint(.middleMCP),
                  w.confidence > 0.3, m.confidence > 0.3 else { continue }
            let hw = CGPoint(x: w.location.x, y: 1 - w.location.y)
            let hm = CGPoint(x: m.location.x, y: 1 - m.location.y)
            let d = hypot((hw.x - wrist.x) * aspect, hw.y - wrist.y)
            guard d < 0.08 else { continue }
            let fx = Double((wrist.x - elbow.x) * aspect), fy = Double(wrist.y - elbow.y)
            let hx = Double((hm.x - hw.x) * aspect), hy = Double(hm.y - hw.y)
            let l = hypot(fx, fy) * hypot(hx, hy)
            guard l > 0 else { continue }
            let ang = acos(max(-1, min(1, (fx * hx + fy * hy) / l))) * 180 / Double.pi
            if best == nil || d < best!.1 { best = (ang, d) }
        }
        return best?.0
    }

    /// Key frames (dip / set / release) for the report.
    static func keyImages(url: URL, fps: Double, phases: [Phase: Int]) async -> [Phase: CGImage] {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        gen.maximumSize = CGSize(width: 720, height: 720)
        var out: [Phase: CGImage] = [:]
        for ph in [Phase.dip, .set, .release] {
            guard let f = phases[ph] else { continue }
            let t = CMTime(seconds: (Double(f) + 0.5) / fps, preferredTimescale: 600_000)
            if let img = try? await gen.image(at: t).image { out[ph] = img }
        }
        return out
    }

    static func derive(_ a: inout ShotAnalysis, overrides: [Phase: Int] = [:]) {
        let n = a.poses.count
        guard n >= 5 else { return }
        a.phases = [:]
        a.stall = nil
        let framesV = a.frames
        func idx(_ f: Int) -> Int {
            var best = 0
            for i in framesV.indices where abs(framesV[i] - f) < abs(framesV[best] - f) { best = i }
            return best
        }
        let dt = Double(a.frames.count > 1 ? a.frames[1] - a.frames[0] : 1) / a.fps
        func y(_ i: Int, _ j: J) -> CGFloat { a.poses[i][j]?.y ?? .nan }
        func mean(_ v: [CGFloat]) -> CGFloat { v.isEmpty ? .nan : v.reduce(0, +) / CGFloat(v.count) }

        // shooting hand = wrist that gets highest
        let minL = (0..<n).map { y($0, .lWr) }.filter { !$0.isNaN }.min() ?? 1
        let minR = (0..<n).map { y($0, .rWr) }.filter { !$0.isNaN }.min() ?? 1
        a.shootingRight = minR <= minL
        let s = a.side

        let wristY = (0..<n).map { y($0, s.wr) }
        let ankleY = (0..<n).map { mean([y($0, .lAn), y($0, .rAn)].filter { !$0.isNaN }) }
        let elbow = (0..<n).map { a.angle(a.poses[$0], s.sh, s.el, s.wr) ?? .nan }
        let knee = (0..<n).map { i -> Double in
            let l = a.angle(a.poses[i], .lHip, .lKn, .lAn) ?? .nan
            let r = a.angle(a.poses[i], .rHip, .rKn, .rAn) ?? .nan
            return [l, r].filter { !$0.isNaN }.min() ?? .nan
        }
        let hip = (0..<n).map { a.angle(a.poses[$0], s.sh, s.hip, s.kn) ?? .nan }

        // body height from the first frames (standing)
        let first = Array(0..<min(n, 6))
        let bodyH = max(0.05, mean(first.map { ankleY[$0] - (a.poses[$0][.nose]?.y ?? ankleY[$0]) }.filter { !$0.isNaN }))
        let baseAnkle = mean(first.map { ankleY[$0] }.filter { !$0.isNaN })

        // release: highest wrist, then step back to where the elbow reached ~full extension
        guard let top = (0..<n).filter({ !wristY[$0].isNaN }).min(by: { wristY[$0] < wristY[$1] }) else { return }
        let w0 = max(0, top - Int(0.3 / dt))
        let maxE = (w0...top).map { elbow[$0] }.filter { !$0.isNaN }.max() ?? 170
        var release = (w0...top).first { !elbow[$0].isNaN && elbow[$0] >= maxE - 6 } ?? top
        if let f = overrides[.release] { release = idx(f) }

        // set point: most bent elbow with wrist above shoulder, shortly before release
        let s0 = max(0, release - Int(0.7 / dt))
        let setCands = (s0...release).filter { i in
            guard let w = a.poses[i][s.wr], let sh = a.poses[i][s.sh] else { return false }
            return w.y < sh.y && !elbow[i].isNaN
        }
        var setI = setCands.min { elbow[$0] < elbow[$1] } ?? s0
        if let f = overrides[.set] { setI = idx(f) }
        setI = min(setI, release)

        // dip: lowest wrist in the 1.2 s before the set point
        let d0 = max(0, setI - Int(1.2 / dt))
        var dipI = (d0...setI).filter { !wristY[$0].isNaN }.max { wristY[$0] < wristY[$1] } ?? d0
        if let f = overrides[.dip] { dipI = idx(f) }
        dipI = min(dipI, setI)
        // load: deepest knee bend between dip-0.4s and release
        let l0 = max(0, dipI - Int(0.4 / dt))
        var loadI = (l0...release).filter { !knee[$0].isNaN }.min { knee[$0] < knee[$1] } ?? dipI
        if let f = overrides[.load] { loadI = min(idx(f), release) }

        // catch: start of the stretch (ending at the dip) where both hands are on the ball
        let posesV = a.poses, aspV = a.aspect
        func handGap(_ i: Int) -> CGFloat? {
            guard let l = posesV[i][.lWr], let r = posesV[i][.rWr] else { return nil }
            return hypot((l.x - r.x) * aspV, l.y - r.y)
        }
        var catchI: Int?
        if let f = overrides[.catchBall] {
            catchI = min(idx(f), dipI)
        } else {
            let c0 = max(0, dipI - Int(1.5 / dt))
            var i = dipI, misses = 0, found = false
            while i > c0 {
                if let g = handGap(i - 1), g < bodyH * 0.16 { misses = 0 }
                else { misses += 1; if misses > 1 { found = true; break } }
                i -= 1
            }
            if found, let g = handGap(dipI), g < bodyH * 0.16 { catchI = min(dipI, i + 1) }
        }

        // jump: feet leave the floor
        let thr = bodyH * 0.03
        var apexI: Int?
        var landI: Int?
        if let takeoff = (loadI..<n).first(where: { baseAnkle - ankleY[$0] > thr }) {
            let ap = (takeoff..<n).min { ankleY[$0] < ankleY[$1] } ?? takeoff
            apexI = ap
            landI = (ap..<n).first { baseAnkle - ankleY[$0] < thr * 0.5 }
        }
        if let f = overrides[.apex] { apexI = idx(f) }
        if let f = overrides[.land] { landI = max(idx(f), release) }

        func vf(_ i: Int) -> Int { a.frames[i] }
        if let c = catchI { a.phases[.catchBall] = vf(c) }
        a.phases[.dip] = vf(dipI)
        a.phases[.load] = vf(loadI)
        a.phases[.set] = vf(setI)
        a.phases[.release] = vf(release)
        if let ap = apexI { a.phases[.apex] = vf(ap) }
        if let ld = landI { a.phases[.land] = vf(ld) }

        // hitch: longest stretch between dip and release where the wrist barely rises
        var vel: [Double] = Array(repeating: 0, count: n)
        for i in 1..<n where !wristY[i].isNaN && !wristY[i - 1].isNaN {
            vel[i] = Double(wristY[i - 1] - wristY[i]) / Double(bodyH) / dt   // body heights / s, + = up
        }
        let peak = (dipI...release).map { vel[$0] }.max() ?? 0
        var bestRun: (Int, Int)?
        var runStart: Int?
        if dipI + 1 < release {
            for i in (dipI + 1)...release {
                let slow = vel[i] < peak * 0.15
                if slow, runStart == nil { runStart = i }
                if (!slow || i == release), let st = runStart {
                    let en = slow ? i : i - 1
                    if bestRun == nil || en - st > bestRun!.1 - bestRun!.0 { bestRun = (st, en) }
                    runStart = nil
                }
            }
        }
        let fpsV = a.fps
        func ms(_ f: Int) -> Int { Int((Double(f) / fpsV * 1000).rounded()) }
        var stallMs = 0
        if let r = bestRun, r.1 > r.0 {
            stallMs = ms(vf(r.1) - vf(r.0))
            if stallMs >= 60 { a.stall = (vf(r.0), vf(r.1)) }
        }

        // kinetic chain: peak knee extension speed vs peak elbow extension speed
        func peakRate(_ v: [Double], _ r: ClosedRange<Int>) -> Int? {
            var best: (Int, Double)?
            for i in r where i > 0 && !v[i].isNaN && !v[i - 1].isNaN {
                let d = (v[i] - v[i - 1]) / dt
                if best == nil || d > best!.1 { best = (i, d) }
            }
            return best?.0
        }
        let kLo = max(1, loadI), eLo = max(1, setI), eHi = min(n - 1, release + 2)
        let kneePk = release >= kLo ? peakRate(knee, kLo...release) : nil
        let elbowPk = eHi >= eLo ? peakRate(elbow, eLo...eHi) : nil

        // metrics
        func deg(_ v: Double) -> String { v.isNaN ? "—" : String(format: "%.0f°", v) }
        var m: [Metric] = []
        m.append(Metric(group: "하체", name: "무릎 각도 (최대 굽힘)", value: deg(knee[loadI]), note: "작을수록 깊게 앉음"))
        m.append(Metric(group: "하체", name: "고관절 각도 (최대 굽힘)", value: deg(hip[loadI]), note: "상체 숙임 정도"))
        m.append(Metric(group: "상체", name: "팔꿈치 각도 (셋포인트)", value: deg(elbow[setI]), note: ""))
        m.append(Metric(group: "상체", name: "팔꿈치 각도 (릴리스)", value: deg(elbow[release]), note: "180°에 가까울수록 완전히 펴짐"))
        if let sh = a.poses[release][s.sh], let w = a.poses[release][s.wr] {
            let dx = Double((w.x - sh.x) * a.aspect), dy = Double(sh.y - w.y)
            m.append(Metric(group: "상체", name: "팔 각도 (릴리스)", value: String(format: "%.0f°", atan2(dy, abs(dx)) * 180 / .pi), note: "어깨→손목, 수평 기준"))
        }
        if !wristY[release].isNaN, !baseAnkle.isNaN {
            let h = Double((baseAnkle - wristY[release]) / bodyH) * 100
            m.append(Metric(group: "상체", name: "릴리스 높이", value: String(format: "%.0f%%", h), note: "발목→코 높이 대비"))
        }
        m.append(Metric(group: "타이밍", name: "딥 → 셋포인트", value: "\(ms(vf(setI) - vf(dipI))) ms", note: ""))
        m.append(Metric(group: "타이밍", name: "셋포인트 → 릴리스", value: "\(ms(vf(release) - vf(setI))) ms", note: ""))
        m.append(Metric(group: "타이밍", name: "딥 → 릴리스 (전체)", value: "\(ms(vf(release) - vf(dipI))) ms", note: ""))
        if let ap = apexI {
            let d = ms(vf(release) - vf(ap))
            let txt = d < -15 ? "정점 전 \(abs(d)) ms" : (d > 15 ? "정점 후 \(d) ms" : "정점 부근")
            m.append(Metric(group: "타이밍", name: "릴리스 시점", value: txt, note: "점프 정점 기준"))
        } else {
            m.append(Metric(group: "타이밍", name: "릴리스 시점", value: "점프 없음", note: "세트슛/자유투"))
        }
        m.append(Metric(group: "연결", name: "멈춤 구간", value: stallMs >= 60 ? "\(stallMs) ms" : "없음",
                        note: "딥~릴리스 사이 손이 거의 안 올라가는 시간 (60ms 이상 표시)"))
        if let k = kneePk, let e = elbowPk {
            m.append(Metric(group: "연결", name: "무릎 → 팔꿈치 신전 간격", value: "\(ms(vf(e) - vf(k))) ms",
                            note: "하체 힘이 팔로 넘어가는 시간차"))
        }
        a.metrics = m

        // raw numbers + motion-type assessment
        func ok(_ v: Double) -> Double? { v.isNaN ? nil : v }
        var nm = ShotNumbers()
        nm.kneeMin = ok(knee[loadI])
        nm.hipMin = ok(hip[loadI])
        nm.elbowSet = ok(elbow[setI])
        nm.elbowRelease = ok(elbow[release])
        if let sh = a.poses[release][s.sh], let w = a.poses[release][s.wr] {
            let dx = Double((w.x - sh.x) * a.aspect), dy = Double(sh.y - w.y)
            nm.armAngle = atan2(dy, abs(dx)) * 180 / .pi
        }
        if !wristY[release].isNaN, !baseAnkle.isNaN {
            nm.releaseHeight = Double((baseAnkle - wristY[release]) / bodyH) * 100
        }
        nm.dipToSet = ms(vf(setI) - vf(dipI))
        nm.setToRelease = ms(vf(release) - vf(setI))
        nm.dipToRelease = ms(vf(release) - vf(dipI))
        if let ap = apexI {
            nm.releaseVsApex = ms(vf(release) - vf(ap))
            nm.jumped = true
        }
        nm.stall = stallMs
        if let k = kneePk, let e = elbowPk { nm.kneeToElbow = ms(vf(e) - vf(k)) }
        // --- rhythm & follow-through
        var spd: [Double] = Array(repeating: 0, count: n)
        for i in 1..<n {
            if let p = a.poses[i][s.wr], let q = a.poses[i - 1][s.wr] {
                spd[i] = Double(hypot((p.x - q.x) * a.aspect, p.y - q.y) / bodyH) / dt
            }
        }
        if dipI + 2 < release {
            let seg = Array(spd[dipI...release])
            let mx = seg.max() ?? 0
            var peaks: [Int] = []
            for i in 1..<(seg.count - 1) where seg[i] >= seg[i - 1] && seg[i] > seg[i + 1] && seg[i] > mx * 0.3 {
                if let last = peaks.last {
                    let valley = seg[last...i].min() ?? 0
                    if valley > 0.7 * min(seg[last], seg[i]) {
                        if seg[i] > seg[last] { peaks[peaks.count - 1] = i }
                        continue
                    }
                }
                peaks.append(i)
            }
            nm.velPeaks = max(1, peaks.count)
        }
        // release direction: wrist path just after release (deg above horizontal)
        let rb = min(n - 1, release + 2)
        if rb > release, let p0 = a.poses[max(0, release - 1)][s.wr], let p1 = a.poses[rb][s.wr] {
            let dx = Double(abs(p1.x - p0.x) * a.aspect), dy = Double(p0.y - p1.y)
            if dx + abs(dy) > 0.002 { nm.releaseDir = atan2(dy, dx) * 180 / .pi }
        }
        // follow-through hold: arm stays extended with the hand above the head
        var hold = release
        while hold + 1 < n {
            let e = elbow[hold + 1]
            guard let w = a.poses[hold + 1][s.wr], let no = a.poses[hold + 1][.nose], !e.isNaN, e >= 150, w.y < no.y else { break }
            hold += 1
        }
        nm.ftHold = min(800, ms(vf(hold) - vf(release)))
        // abrupt drop after the hold
        let dropEnd = min(n - 1, hold + max(1, Int(0.15 / dt)))
        if dropEnd > hold {
            var down = 0.0
            for i in (hold + 1)...dropEnd {
                if let p = a.poses[i][s.wr], let q = a.poses[i - 1][s.wr] { down = max(down, Double(p.y - q.y) / Double(bodyH) / dt) }
            }
            nm.ftDropFast = down > 4.0
        }
        // wrist snap from hand pose
        if !a.handFlex.isEmpty {
            let relF = vf(release)
            let pre = a.handFlex.filter { $0.key <= relF && $0.key >= relF - Int(a.fps * 0.08) }.map(\.value)
            let post = a.handFlex.filter { $0.key > relF && $0.key <= relF + Int(a.fps * 0.3) }.map(\.value)
            if let mxPost = post.max() {
                let base = pre.isEmpty ? (post.min() ?? mxPost) : pre.reduce(0, +) / Double(pre.count)
                nm.wristSnap = max(0, mxPost - base)
            }
        }
        nm.fps = a.fps
        if let c = catchI {
            nm.catchToRelease = ms(vf(release) - vf(c))
            nm.catchManual = overrides[.catchBall] != nil
        }

        a.num = nm
        a.assessment = ShotAssessor.assess(nm)

        // chart series
        let t0 = Double(a.frames[0]) / a.fps
        func ser(_ name: String, _ v: [Double]) -> ShotAnalysis.Series {
            ShotAnalysis.Series(name: name, points: v.indices.compactMap { i in
                v[i].isNaN ? nil : (Double(a.frames[i]) / a.fps - t0, v[i])
            })
        }
        a.series = [
            ser("무릎", knee),
            ser("팔꿈치", elbow),
            ser("손 높이", wristY.map { $0.isNaN ? .nan : Double((baseAnkle - $0) / bodyH) * 100 })
        ]
    }
}
