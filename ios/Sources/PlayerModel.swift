import SwiftUI
import AVFoundation

let brandOrange = Color(red: 232 / 255, green: 116 / 255, blue: 42 / 255)
let brandGreen = Color(red: 43 / 255, green: 212 / 255, blue: 92 / 255)

enum Tool: String, CaseIterable, Identifiable {
    case pan, line, angle, pen, spin
    var id: String { rawValue }
    var label: String {
        switch self {
        case .pan: return "이동·확대"
        case .line: return "직선"
        case .angle: return "각도"
        case .pen: return "펜"
        case .spin: return "회전 측정"
        }
    }
}

struct DrawShape: Identifiable {
    let id = UUID()
    var kind: Tool
    var pts: [CGPoint] // normalized 0...1 in video space
}

struct SpinMark {
    var frame: Int
    var p: CGPoint
}

struct Marker: Identifiable {
    let id = UUID()
    var name: String
    var frame: Int
}

/// One video pane. Frame stepping uses AVPlayerItem.step(byCount:) (exact, decoder-native);
/// larger jumps use zero-tolerance seeks, one in flight at a time, newest target wins.
final class PlayerModel: ObservableObject {
    let player = AVPlayer()

    @Published var loaded = false
    @Published var loading = false
    @Published var title = ""
    @Published var error: String?
    @Published var fps: Double = 30
    @Published var frameCount = 1
    @Published var frame = 0
    @Published var isPlaying = false
    @Published var videoSize = CGSize(width: 16, height: 9)
    @Published var markers: [Marker] = []
    @Published var shapes: [DrawShape] = []
    @Published var flip = false
    @Published var zoom: CGFloat = 1
    @Published var pan: CGSize = .zero
    @Published var loopA: Int?
    @Published var loopB: Int?
    @Published var loopOn = false
    @Published var rate: Float = 1

    // shooting analysis
    var url: URL?
    @Published var analysis: ShotAnalysis?
    @Published var analyzing = false
    @Published var analysisProgress: Double = 0
    @Published var analysisError: String?
    @Published var showSkeleton = true
    @Published var spinMarks: [SpinMark] = []
    @Published var spinRotations = 1
    @Published var phaseOverrides: [Phase: Int] = [:]
    private var analysisTask: Task<Void, Never>?

    private var timeObserver: Any?
    private var statusObserver: NSKeyValueObservation?
    private var seeking = false
    private var pending: Int?
    private var wasPlaying = false

    var lastFrame: Int { max(0, frameCount - 1) }
    var frameMs: Double { 1000 / fps }
    var seconds: Double { Double(frame) / fps }

    init() {
        statusObserver = player.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
            let playing = p.timeControlStatus != .paused
            DispatchQueue.main.async {
                guard let self = self else { return }
                if self.isPlaying != playing { self.isPlaying = playing }
                if self.wasPlaying && !playing && !self.seeking {
                    self.frame = self.clampF(Int(self.player.currentTime().seconds * self.fps + 0.001))
                }
                self.wasPlaying = playing
            }
        }
    }

    func clampF(_ f: Int) -> Int { min(max(0, f), lastFrame) }

    private func time(of f: Int) -> CMTime {
        CMTime(seconds: (Double(f) + 0.5) / fps, preferredTimescale: 600_000)
    }

    @MainActor
    func load(url: URL, name: String) async {
        loading = true
        error = nil
        defer { loading = false }
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        do {
            guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                error = "영상 트랙을 찾지 못했습니다"
                return
            }
            let (nominal, natural, transform) = try await track.load(.nominalFrameRate, .naturalSize, .preferredTransform)
            let duration = try await asset.load(.duration)
            let r = natural.applying(transform)
            videoSize = CGSize(width: abs(r.width), height: abs(r.height))
            fps = nominal > 1 ? Double(nominal) : 30
            frameCount = max(1, Int(duration.seconds * fps))
            if let obs = timeObserver {
                player.removeTimeObserver(obs)
                timeObserver = nil
            }
            player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
            player.actionAtItemEnd = .pause
            timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 60), queue: .main) { [weak self] t in
                self?.tick(t)
            }
            title = name
            self.url = url
            analysisTask?.cancel()
            analysis = nil
            analyzing = false
            analysisError = nil
            spinMarks = []
            spinRotations = 1
            frame = 0
            markers = []
            shapes = []
            zoom = 1
            pan = .zero
            loopA = nil
            loopB = nil
            loopOn = false
            isPlaying = false
            seeking = false
            pending = nil
            loaded = true
            _ = await player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        } catch {
            self.error = "불러오기 실패: \(error.localizedDescription)"
        }
    }

    private func tick(_ t: CMTime) {
        guard player.rate != 0, !seeking else { return }
        let f = clampF(Int(t.seconds * fps + 0.001))
        if f != frame { frame = f }
        if loopOn, let a = loopA, let b = loopB, a != b {
            let lo = min(a, b), hi = max(a, b)
            if f >= hi || f < lo {
                player.seek(to: time(of: lo), toleranceBefore: .zero, toleranceAfter: .zero)
            }
        }
    }

    func step(_ n: Int) {
        guard loaded, n != 0 else { return }
        if isPlaying { player.pause() }
        let target = clampF(frame + n)
        guard target != frame else { return }
        if !seeking, pending == nil, abs(n) <= 5, let item = player.currentItem,
           n > 0 ? item.canStepForward : item.canStepBackward {
            frame = target
            item.step(byCount: n)
        } else {
            seek(to: target)
        }
    }

    func seek(to f: Int) {
        guard loaded else { return }
        if isPlaying { player.pause() }
        frame = clampF(f)
        pending = frame
        if !seeking { runSeek() }
    }

    private func runSeek() {
        guard let f = pending else {
            seeking = false
            return
        }
        pending = nil
        seeking = true
        player.seek(to: time(of: f), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async { self?.runSeek() }
        }
    }

    func play() {
        guard loaded else { return }
        if frame >= lastFrame { seek(to: 0) }
        player.playImmediately(atRate: rate)
    }

    func pause() { player.pause() }

    func setRate(_ r: Float) {
        rate = r
        if isPlaying { player.rate = r }
    }

    // MARK: shooting analysis

    func analyze() {
        guard loaded, let url = url else { return }
        analysisTask?.cancel()
        analyzing = true
        analysisError = nil
        analysisProgress = 0
        phaseOverrides = [:]
        var range = 0...lastFrame
        if let a = loopA, let b = loopB, a != b { range = min(a, b)...max(a, b) }
        let fps = self.fps, size = videoSize
        analysisTask = Task { [weak self] in
            do {
                let r = try await ShotAnalyzer.run(url: url, fps: fps, range: range, videoSize: size) { p in
                    Task { @MainActor in self?.analysisProgress = p }
                }
                await MainActor.run {
                    guard let self = self else { return }
                    self.analysis = r
                    self.analyzing = false
                    self.applyPhaseMarkers()
                }
            } catch is CancellationError {
            } catch {
                await MainActor.run {
                    self?.analysisError = error.localizedDescription
                    self?.analyzing = false
                }
            }
        }
    }

    /// Manually move one phase to a frame and recompute everything from the stored poses.
    func setPhase(_ ph: Phase, to f: Int) {
        phaseOverrides[ph] = clampF(f)
        recompute()
    }

    func nudgePhase(_ ph: Phase, by d: Int) {
        guard let cur = analysis?.phases[ph] else { return }
        setPhase(ph, to: cur + d)
    }

    func resetPhases() {
        phaseOverrides = [:]
        recompute()
    }

    private func recompute() {
        guard var r = analysis else { return }
        ShotAnalyzer.derive(&r, overrides: phaseOverrides)
        analysis = r
        applyPhaseMarkers()
        guard let url = url else { return }
        let fps = self.fps, ph = r.phases
        Task { [weak self] in
            let imgs = await ShotAnalyzer.keyImages(url: url, fps: fps, phases: ph)
            await MainActor.run { self?.analysis?.keyImages = imgs }
        }
    }

    private func applyPhaseMarkers() {
        guard let r = analysis else { return }
        let names: [Phase: String] = [.catchBall: "Catch", .dip: "Dip", .set: "Set point", .release: "Release", .land: "Land"]
        markers.removeAll { names.values.contains($0.name) }
        for (ph, n) in names {
            if let f = r.phases[ph] { markers.append(Marker(name: n, frame: f)) }
        }
        markers.sort { $0.frame < $1.frame }
    }

    func addSpinMark(_ p: CGPoint) {
        if spinMarks.count >= 2 { spinMarks.removeAll() }
        spinMarks.append(SpinMark(frame: frame, p: p))
    }

    var spin: SpinResult? {
        guard spinMarks.count == 2 else { return nil }
        let d = abs(spinMarks[1].frame - spinMarks[0].frame)
        guard d > 0 else { return nil }
        var tilt: Double?
        if let l = shapes.last(where: { $0.kind == .line }), l.pts.count == 2 {
            let dx = Double((l.pts[1].x - l.pts[0].x) * videoSize.width)
            let dy = Double((l.pts[1].y - l.pts[0].y) * videoSize.height)
            tilt = atan2(abs(dy), abs(dx)) * 180 / Double.pi
        }
        return SpinResult(rps: Double(spinRotations) * fps / Double(d), frames: d, rotations: spinRotations, axisTilt: tilt)
    }

    func addMarker(_ name: String) {
        guard loaded else { return }
        markers.append(Marker(name: name, frame: frame))
        markers.sort { $0.frame < $1.frame }
    }
}
