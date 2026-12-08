import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

@main
struct BalladiatorPlayerApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView().preferredColorScheme(.dark)
        }
    }
}

/// Video from the Photos picker, copied to a temp file (requested as the original, not re-encoded).
struct Movie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let dst = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString + "-" + received.file.lastPathComponent)
            try FileManager.default.copyItem(at: received.file, to: dst)
            return Movie(url: dst)
        }
    }
}

struct ContentView: View {
    @StateObject private var a = PlayerModel()
    @StateObject private var b = PlayerModel()
    @State private var activeB = false
    @State private var compare = false
    @State private var linked = false
    @State private var tool: Tool = .pan
    @State private var big = false
    @State private var pickItem: PhotosPickerItem?
    @State private var pickTarget = 0
    @State private var showSource = false
    @State private var showPhotos = false
    @State private var showFiles = false
    @State private var showAnalysis = false

    private let markerNames = ["Load", "Dip", "Set point", "Release", "Plant", "Contact", "Land", "Mark"]
    private let speeds: [(Float, String)] = [(0.1, "0.1×"), (0.25, "¼×"), (0.5, "½×"), (1, "1×")]

    private var m: PlayerModel { compare && activeB ? b : a }
    private var targets: [PlayerModel] { linked && compare && a.loaded && b.loaded ? [a, b] : [m] }

    var body: some View {
        VStack(spacing: 8) {
            if !big { header }
            panes
            controls
        }
        .padding(.horizontal, 10)
        .background(Color(white: 0.05).ignoresSafeArea())
        .statusBarHidden(big)
        .confirmationDialog("영상 불러오기", isPresented: $showSource, titleVisibility: .visible) {
            Button("사진 보관함") { showPhotos = true }
            Button("파일 앱 (원본 그대로)") { showFiles = true }
            Button("취소", role: .cancel) {}
        }
        .photosPicker(isPresented: $showPhotos, selection: $pickItem, matching: .videos, preferredItemEncoding: .current)
        .onChange(of: pickItem) { _, item in
            guard let item = item else { return }
            Task { await loadPhoto(item) }
        }
        .sheet(isPresented: $showAnalysis) {
            AnalysisSheetL(a: m, b: m === a ? b : a) { f in seekAll(f) }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.movie, .quickTimeMovie, .mpeg4Movie]) { result in
            if case .success(let url) = result { loadFile(url) }
        }
    }

    // MARK: header

    private var header: some View {
        HStack(spacing: 8) {
            Group {
                if let ui = UIImage(named: "logo") {
                    Image(uiImage: ui).resizable().scaledToFit()
                } else {
                    Text("BALLADIATOR").font(.headline.bold())
                }
            }
            .frame(height: 34)
            Spacer()
            Button {
                pickTarget = 0
                showSource = true
            } label: {
                Text("영상 A").bold()
                    .padding(.horizontal, 14)
                    .frame(height: 40)
                    .background(brandOrange, in: RoundedRectangle(cornerRadius: 10))
                    .foregroundStyle(Color.black)
            }
            Button {
                pickTarget = 1
                showSource = true
            } label: {
                Text("비교 B")
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                    .foregroundStyle(Color.white)
            }
        }
        .padding(.top, 4)
    }

    // MARK: panes

    private var panes: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height * 1.2
            let layout = landscape ? AnyLayout(HStackLayout(spacing: 6)) : AnyLayout(VStackLayout(spacing: 6))
            layout {
                PaneView(m: a, tool: tool, active: compare && !activeB, label: "A " + a.title) { activeB = false }
                if compare {
                    PaneView(m: b, tool: tool, active: activeB, label: "B " + b.title) { activeB = true }
                }
            }
            .overlay(alignment: .bottomTrailing) { zoomBar }
            .overlay(alignment: .topLeading) {
                if tool == .spin { SpinPanel(m: m).padding(8).padding(.top, 24) }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var zoomBar: some View {
        HStack(spacing: 0) {
            Button {
                m.zoom = max(1, m.zoom / 1.5)
                if m.zoom <= 1.01 { m.zoom = 1; m.pan = .zero }
            } label: { Image(systemName: "minus").frame(width: 40, height: 40) }
            Text(String(format: "%.1f×", m.zoom)).font(.caption.monospacedDigit()).frame(width: 44)
            Button { m.zoom = min(10, m.zoom * 1.5) } label: { Image(systemName: "plus").frame(width: 40, height: 40) }
            Button {
                withAnimation(.easeOut(duration: 0.2)) { big.toggle() }
            } label: {
                Image(systemName: big ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    .frame(width: 40, height: 40)
            }
        }
        .foregroundStyle(Color.white)
        .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
        .padding(8)
    }

    // MARK: controls

    private var controls: some View {
        VStack(spacing: 8) {
            readout
            Slider(value: Binding(get: { Double(m.frame) }, set: { seekAll(Int($0.rounded())) }),
                   in: 0...Double(max(1, m.lastFrame)), step: 1)
                .tint(brandOrange)
            JogView { n in stepAll(n) }
            HStack(spacing: 6) {
                RepeatButton(title: "−10") { stepAll(-10) }
                RepeatButton(title: "−1") { stepAll(-1) }
                Button { playAll() } label: {
                    Image(systemName: m.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
                        .foregroundStyle(Color.black)
                }
                RepeatButton(title: "+1") { stepAll(1) }
                RepeatButton(title: "+10") { stepAll(10) }
            }
            if !big {
                analysisRow
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(speeds.indices, id: \.self) { i in
                            chip(speeds[i].1, on: m.rate == speeds[i].0) {
                                for t in targets { t.setRate(speeds[i].0) }
                            }
                        }
                        divider
                        ForEach(Tool.allCases) { t in
                            chip(t.label, on: tool == t) { tool = t }
                        }
                        chip("되돌리기") { _ = m.shapes.popLast() }
                        chip("지우기") { m.shapes.removeAll() }
                        chip("좌우반전", on: m.flip) { m.flip.toggle() }
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        chip("A지점 " + (m.loopA.map { String($0) } ?? "—")) { m.loopA = m.frame }
                        chip("B지점 " + (m.loopB.map { String($0) } ?? "—")) { m.loopB = m.frame }
                        chip("구간반복", on: m.loopOn) { m.loopOn.toggle() }
                        if compare {
                            divider
                            chip("A·B 동시 조작", on: linked) { linked.toggle() }
                            chip("비교 닫기") {
                                compare = false
                                activeB = false
                                linked = false
                            }
                        }
                    }
                }
                markersRow
            }
        }
        .padding(.bottom, 6)
    }

    private var analysisRow: some View {
        HStack(spacing: 6) {
            Button {
                if m.analysis == nil && !m.analyzing { m.analyze() }
                showAnalysis = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "figure.basketball")
                    if m.analyzing {
                        Text("분석 중 \(Int(m.analysisProgress * 100))%")
                    } else {
                        Text(m.analysis == nil ? "슈팅 분석" : "분석 결과")
                    }
                }
                .bold()
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(brandOrange, in: RoundedRectangle(cornerRadius: 10))
                .foregroundStyle(Color.black)
            }
            .disabled(!m.loaded)
            if m.analysis != nil {
                Menu {
                    ForEach([Phase.catchBall, .dip, .set, .release, .land], id: \.self) { ph in
                        Button("현재 프레임 f\(m.frame) → \(ph.name(.ko))") { m.setPhase(ph, to: m.frame) }
                    }
                    if !m.phaseOverrides.isEmpty {
                        Button("자동값으로 되돌리기", role: .destructive) { m.resetPhases() }
                    }
                } label: {
                    Text(m.phaseOverrides.isEmpty ? "구간 수정" : "구간 수정 •")
                        .padding(.horizontal, 12)
                        .frame(minHeight: 40)
                        .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(Color.white)
                }
                chip("스켈레톤", on: m.showSkeleton) { m.showSkeleton.toggle() }
            }
        }
    }

    private var readout: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(m.frame)")
                .font(.system(size: 36, weight: .heavy, design: .rounded))
                .monospacedDigit()
            Text("/ \(m.lastFrame) f").foregroundStyle(.secondary)
            Spacer()
            VStack(alignment: .trailing, spacing: 0) {
                Text(String(format: "%.3f s", m.seconds)).monospacedDigit()
                Text("\(fpsText(m.fps)) fps · 1f = \(String(format: "%.1f", m.frameMs)) ms")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var markersRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Menu {
                    ForEach(markerNames, id: \.self) { n in
                        Button(n) { m.addMarker(n) }
                    }
                } label: {
                    Text("＋ 마커").bold()
                        .padding(.horizontal, 12)
                        .frame(minHeight: 40)
                        .background(Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(Color.white)
                }
                ForEach(Array(m.markers.enumerated()), id: \.element.id) { i, mk in
                    Button { seekAll(mk.frame) } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("\(mk.name) · f\(mk.frame)").font(.caption.bold())
                            Text(markerDelta(i))
                                .font(.caption2)
                                .foregroundStyle(brandOrange)
                        }
                        .padding(.horizontal, 10)
                        .frame(minHeight: 40)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(Color.white)
                    }
                    .contextMenu {
                        Button("삭제", role: .destructive) { m.markers.removeAll { $0.id == mk.id } }
                    }
                }
                if m.markers.count > 1, let f0 = m.markers.first?.frame, let f1 = m.markers.last?.frame {
                    Text("전체 \(f1 - f0)f · \(Int(Double(f1 - f0) * m.frameMs))ms")
                        .font(.caption.bold())
                        .foregroundStyle(brandOrange)
                        .padding(.horizontal, 6)
                }
            }
        }
    }

    private var divider: some View {
        Rectangle().fill(Color.white.opacity(0.2)).frame(width: 1, height: 24)
    }

    private func chip(_ title: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(on ? .bold : .regular))
                .padding(.horizontal, 12)
                .frame(minHeight: 40)
                .background(on ? brandOrange : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                .foregroundStyle(on ? Color.black : Color.white)
        }
    }

    private func markerDelta(_ i: Int) -> String {
        let mk = m.markers[i]
        if i == 0 { return String(format: "%.3fs", Double(mk.frame) / m.fps) }
        let d = mk.frame - m.markers[i - 1].frame
        return "+\(d)f · \(Int(Double(d) * m.frameMs))ms"
    }

    private func fpsText(_ v: Double) -> String {
        abs(v - v.rounded()) < 0.01 ? String(Int(v.rounded())) : String(format: "%.2f", v)
    }

    // MARK: actions

    private func stepAll(_ n: Int) {
        for t in targets { t.step(n) }
    }

    private func seekAll(_ f: Int) {
        let base = m.frame
        for t in targets { t.seek(to: t === m ? f : t.frame + (f - base)) }
    }

    private func playAll() {
        let go = !m.isPlaying
        for t in targets {
            if go { t.play() } else { t.pause() }
        }
    }

    private func target() -> PlayerModel {
        if pickTarget == 1 {
            compare = true
            activeB = true
            return b
        }
        activeB = false
        return a
    }

    private func loadPhoto(_ item: PhotosPickerItem) async {
        let t = target()
        t.loading = true
        do {
            if let movie = try await item.loadTransferable(type: Movie.self) {
                await t.load(url: movie.url, name: movie.url.lastPathComponent)
            } else {
                t.loading = false
                t.error = "영상을 가져오지 못했습니다"
            }
        } catch {
            t.loading = false
            t.error = error.localizedDescription
        }
        pickItem = nil
    }

    private func loadFile(_ url: URL) {
        let t = target()
        t.loading = true
        Task {
            let dst = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
            let ok: Bool = await Task.detached {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                return (try? FileManager.default.copyItem(at: url, to: dst)) != nil
            }.value
            if ok {
                await t.load(url: dst, name: url.lastPathComponent)
            } else {
                t.loading = false
                t.error = "파일을 열 수 없습니다"
            }
        }
    }
}
