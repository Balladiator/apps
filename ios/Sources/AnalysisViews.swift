import SwiftUI
import Charts

// MARK: skeleton overlay on the video

struct SkeletonOverlay: View {
    @ObservedObject var m: PlayerModel

    var body: some View {
        Canvas { ctx, size in
            guard m.showSkeleton, let a = m.analysis, let pose = a.pose(at: m.frame) else { return }
            drawPose(pose, a: a, ctx: ctx, size: size, labels: true)
        }
        .allowsHitTesting(false)
    }
}

func drawPose(_ pose: Pose, a: ShotAnalysis, ctx: GraphicsContext, size: CGSize, labels: Bool, scale: CGFloat = 1) {
    func P(_ j: J) -> CGPoint? { pose[j].map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) } }
    let s = a.side
    let hot: Set<J> = [s.sh, s.el, s.wr, s.hip, s.kn, s.an]
    for (x, y) in J.bones {
        guard let p = P(x), let q = P(y) else { continue }
        var path = Path()
        path.move(to: p)
        path.addLine(to: q)
        let c: Color = hot.contains(x) && hot.contains(y) ? brandOrange : Color.white.opacity(0.85)
        ctx.stroke(path, with: .color(c), style: StrokeStyle(lineWidth: 3.5 * scale, lineCap: .round))
    }
    for j in J.allCases where j != .nose {
        guard let p = P(j) else { continue }
        let r = 4.5 * scale
        ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)), with: .color(hot.contains(j) ? brandOrange : .white))
    }
    guard labels else { return }
    func tag(_ v: Double?, at j: J, dx: CGFloat) {
        guard let v = v, let p = P(j) else { return }
        let c = CGPoint(x: p.x + dx * scale, y: p.y - 4 * scale)
        let w = 54 * scale, h = 24 * scale
        ctx.fill(Path(roundedRect: CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h), cornerRadius: 6 * scale), with: .color(.black.opacity(0.72)))
        ctx.draw(Text(String(format: "%.0f°", v)).font(.system(size: 15 * scale, weight: .bold)).foregroundColor(.white), at: c, anchor: .center)
    }
    tag(a.angle(pose, s.sh, s.el, s.wr), at: s.el, dx: 40)
    tag(a.angle(pose, s.hip, s.kn, s.an), at: s.kn, dx: 40)
    tag(a.angle(pose, s.sh, s.hip, s.kn), at: s.hip, dx: -40)
}

// MARK: spin (ball rotation) panel

struct SpinPanel: View {
    @ObservedObject var m: PlayerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("슛 회전 측정").font(.subheadline.bold())
            Text(step).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                ForEach(Array(m.spinMarks.enumerated()), id: \.offset) { i, mk in
                    Button { m.seek(to: mk.frame) } label: {
                        Text("\(i == 0 ? "시작" : "끝") f\(mk.frame)").font(.caption.bold())
                            .padding(.horizontal, 8).frame(height: 30)
                            .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                Stepper("회전 \(m.spinRotations)바퀴", value: $m.spinRotations, in: 1...6).font(.caption).fixedSize()
                Button("초기화") { m.spinMarks.removeAll() }.font(.caption)
            }
            if let r = m.spin {
                HStack(spacing: 14) {
                    stat(String(format: "%.1f", r.rps), "회전/초")
                    stat(String(format: "%.0f", r.rps * 60), "RPM")
                    stat(r.axisTilt.map { String(format: "%.0f°", $0) } ?? "—", "축 기울기")
                }
                Text("축 기울기: 직선 도구로 공의 회전축(솔기 방향)을 그으면 수평 대비 기울기를 계산합니다. 0°에 가까울수록 순수 백스핀입니다.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(Color.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 12))
    }

    private var step: String {
        switch m.spinMarks.count {
        case 0: return "① 릴리스 직후 프레임에서 공의 솔기/로고 한 점을 탭하세요."
        case 1: return "② 프레임을 넘기며 같은 점이 같은 위치로 돌아온 프레임에서 다시 탭하세요."
        default: return "측정 완료. 여러 바퀴를 세었다면 회전 수를 올리세요."
        }
    }

    private func stat(_ v: String, _ l: String) -> some View {
        VStack(spacing: 0) {
            Text(v).font(.title3.bold().monospacedDigit()).foregroundStyle(brandOrange)
            Text(l).font(.caption2).foregroundStyle(.secondary)
        }
    }
}

// MARK: analysis sheet

struct AnalysisSheet: View {
    @ObservedObject var a: PlayerModel
    @ObservedObject var b: PlayerModel
    var onSeek: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var report: UIImage?
    @State private var making = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if a.analyzing {
                        VStack(spacing: 10) {
                            ProgressView(value: a.analysisProgress).tint(brandOrange)
                            Text("자세 인식 중… \(Int(a.analysisProgress * 100))%").font(.subheadline)
                            Text("A–B 구간을 지정하면 그 구간만 분석해서 더 빠릅니다.").font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 30)
                    } else if let err = a.analysisError {
                        Text(err).foregroundStyle(.red)
                        Button("다시 분석") { a.analyze() }
                    } else if let r = a.analysis {
                        if let asm = r.assessment {
                            AssessmentView(a: asm, other: b.analysis?.assessment)
                        } else {
                            metrics(r)
                        }
                        phases(r)
                        chart(r)
                        if a.spin != nil || b.analysis != nil { extras(r) }
                        reportSection
                    } else {
                        Button("분석 시작") { a.analyze() }
                    }
                }
                .padding()
            }
            .navigationTitle("슈팅 분석")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("닫기") { dismiss() } }
                ToolbarItem(placement: .topBarLeading) {
                    if a.analysis != nil && !a.analyzing { Button("재분석") { a.analyze() } }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func phases(_ r: ShotAnalysis) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("구간 (탭하면 이동)").font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Phase.allCases, id: \.self) { ph in
                        if let f = r.phases[ph] {
                            Button { onSeek(f); dismiss() } label: {
                                VStack(spacing: 0) {
                                    Text(ph.ko).font(.caption.bold())
                                    Text("f\(f)").font(.caption2).foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 10).frame(minHeight: 40)
                                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                            }
                            .foregroundStyle(.white)
                        }
                    }
                }
            }
            Text("\(r.shootingRight ? "오른손" : "왼손") 슈터로 인식").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func chart(_ r: ShotAnalysis) -> some View {
        let t0 = Double(r.frames.first ?? 0) / r.fps
        func x(_ f: Int) -> Double { Double(f) / r.fps - t0 }
        return VStack(alignment: .leading, spacing: 6) {
            Text("하체 → 상체 연결").font(.headline)
            Chart {
                if let st = r.stall {
                    RectangleMark(xStart: .value("s", x(st.0)), xEnd: .value("e", x(st.1)),
                                  yStart: .value("y0", 0.0), yEnd: .value("y1", 190.0))
                        .foregroundStyle(Color.red.opacity(0.22))
                }
                ForEach(r.series) { s in
                    ForEach(Array(s.points.enumerated()), id: \.offset) { _, p in
                        LineMark(x: .value("초", p.0), y: .value("값", p.1), series: .value("항목", s.name))
                            .foregroundStyle(by: .value("항목", s.name))
                    }
                }
                ForEach([Phase.dip, .set, .release], id: \.self) { ph in
                    if let f = r.phases[ph] {
                        RuleMark(x: .value("구간", x(f)))
                            .foregroundStyle(Color.white.opacity(0.4))
                            .annotation(position: .top, alignment: .leading) {
                                Text(ph.ko).font(.caption2).foregroundStyle(.secondary)
                            }
                    }
                }
            }
            .chartForegroundStyleScale(["무릎": Color.cyan, "팔꿈치": brandOrange, "손 높이": brandGreen])
            .frame(height: 220)
            Text("무릎·팔꿈치는 각도(°), 손 높이는 키 대비 %. 빨간 영역은 손이 거의 멈춘 구간입니다.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func metrics(_ r: ShotAnalysis) -> some View {
        let groups = ["하체", "상체", "타이밍", "연결"]
        let other = b.analysis
        return VStack(alignment: .leading, spacing: 12) {
            ForEach(groups, id: \.self) { g in
                VStack(alignment: .leading, spacing: 6) {
                    Text(g).font(.headline)
                    ForEach(r.metrics.filter { $0.group == g }) { mt in
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(mt.name).font(.subheadline)
                                if !mt.note.isEmpty { Text(mt.note).font(.caption2).foregroundStyle(.secondary) }
                            }
                            Spacer()
                            Text(mt.value).font(.subheadline.bold().monospacedDigit()).foregroundStyle(brandOrange)
                            if let o = other, let ov = o.metrics.first(where: { $0.name == mt.name }) {
                                Text(ov.value).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                                    .frame(minWidth: 64, alignment: .trailing)
                            }
                        }
                        Divider().opacity(0.3)
                    }
                }
            }
            if other != nil {
                Text("주황 = 영상 A, 회색 = 영상 B").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func extras(_ r: ShotAnalysis) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let s = a.spin {
                Text("슛 회전").font(.headline)
                Text(String(format: "%.1f 회전/초 · %.0f RPM", s.rps, s.rps * 60) + (s.axisTilt.map { String(format: " · 축 기울기 %.0f°", $0) } ?? ""))
                    .font(.subheadline.bold()).foregroundStyle(brandOrange)
            }
        }
    }

    private var reportSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("리포트").font(.headline)
            if let img = report {
                Image(uiImage: img).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 10))
                ShareLink(item: Image(uiImage: img), preview: SharePreview("Balladiator 슈팅 리포트", image: Image(uiImage: img))) {
                    Label("공유 / 저장 (위챗 등)", systemImage: "square.and.arrow.up")
                        .bold().frame(maxWidth: .infinity, minHeight: 46)
                        .background(brandOrange, in: RoundedRectangle(cornerRadius: 12))
                        .foregroundStyle(.black)
                }
            }
            Button {
                makeReport()
            } label: {
                Text(report == nil ? "리포트 이미지 만들기" : "리포트 다시 만들기")
                    .bold().frame(maxWidth: .infinity, minHeight: 46)
                    .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    .foregroundStyle(.white)
            }
            .disabled(making)
        }
    }

    @MainActor
    private func makeReport() {
        guard let r = a.analysis else { return }
        making = true
        let card = ReportCard(r: r, title: a.title, spin: a.spin, compare: b.analysis)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 1
        report = renderer.uiImage
        making = false
    }
}

// MARK: report card (rendered to an image)

struct ReportCard: View {
    let r: ShotAnalysis
    let title: String
    let spin: SpinResult?
    let compare: ShotAnalysis?

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            HStack(alignment: .center) {
                if let ui = UIImage(named: "logo") {
                    Image(uiImage: ui).resizable().scaledToFit().frame(height: 64)
                } else {
                    Text("BALLADIATOR").font(.system(size: 40, weight: .black))
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("SHOT ANALYSIS").font(.system(size: 34, weight: .black)).foregroundStyle(brandOrange)
                    Text(Date.now.formatted(date: .abbreviated, time: .omitted)).font(.system(size: 22)).foregroundStyle(.gray)
                }
            }
            HStack(spacing: 14) {
                ForEach([Phase.dip, .set, .release], id: \.self) { ph in
                    keyFrame(ph)
                }
            }
            if let asm = r.assessment { reportAssessment(asm) } else { grid }
            if let s = spin {
                HStack {
                    Text("슛 회전").font(.system(size: 28, weight: .bold))
                    Spacer()
                    Text(String(format: "%.1f 회전/초 · %.0f RPM", s.rps, s.rps * 60) + (s.axisTilt.map { String(format: " · 축 %.0f°", $0) } ?? ""))
                        .font(.system(size: 28, weight: .bold)).foregroundStyle(brandOrange)
                }
            }
            HStack {
                Text(title).font(.system(size: 20)).foregroundStyle(.gray).lineLimit(1)
                Spacer()
                Text("BALLADIATOR ACADEMY").font(.system(size: 20, weight: .bold)).foregroundStyle(.gray)
            }
        }
        .padding(48)
        .frame(width: 1080)
        .background(Color(white: 0.06))
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    private func keyFrame(_ ph: Phase) -> some View {
        VStack(spacing: 8) {
            ZStack {
                Color.black
                if let img = r.keyImages[ph], let f = r.phases[ph], let pose = r.pose(at: f) {
                    let w = CGFloat(img.width), h = CGFloat(img.height)
                    GeometryReader { geo in
                        let fit = fitSize(CGSize(width: w, height: h), in: geo.size)
                        ZStack {
                            Image(decorative: img, scale: 1).resizable().scaledToFit()
                            Canvas { ctx, size in drawPose(pose, a: r, ctx: ctx, size: size, labels: true, scale: 1.2) }
                        }
                        .frame(width: fit.width, height: fit.height)
                        .position(x: geo.size.width / 2, y: geo.size.height / 2)
                    }
                }
            }
            .frame(width: 314, height: 470)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            Text(ph.ko).font(.system(size: 26, weight: .bold))
        }
    }

    private func reportAssessment(_ a: Assessment) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(a.type.ko).font(.system(size: 64, weight: .black)).foregroundStyle(brandOrange)
                Text("신뢰도 \(a.confidence)").font(.system(size: 24)).foregroundStyle(.gray)
                if let c = compare?.assessment {
                    Spacer()
                    Text("비교: \(c.type.ko)").font(.system(size: 26, weight: .bold)).foregroundStyle(.gray)
                }
            }
            Text(a.summary).font(.system(size: 24)).fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                GridRow {
                    Text("모션 기준 (ms)")
                    Text("선수")
                    ForEach(MotionType.allCases, id: \.self) { Text($0.ko) }
                }
                .font(.system(size: 20, weight: .bold)).foregroundStyle(.gray)
                ForEach(a.rows) { row in
                    GridRow {
                        Text(row.name).font(.system(size: 22))
                        Text(row.valueText).font(.system(size: 24, weight: .bold).monospacedDigit()).foregroundStyle(brandOrange)
                        ForEach(MotionType.allCases, id: \.self) { t in
                            Text(row.bandText(t)).font(.system(size: 20).monospacedDigit())
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(row.match == t ? brandOrange.opacity(0.35) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                ForEach(a.general) { g in
                    GridRow {
                        Text(g.name).font(.system(size: 22))
                        Text(g.valueText).font(.system(size: 24, weight: .bold).monospacedDigit())
                            .foregroundStyle(g.ok == false ? Color.red : brandOrange)
                        Text("기준 " + g.rangeText).font(.system(size: 20)).foregroundStyle(.gray)
                    }
                }
            }
            if !a.fixes.isEmpty {
                Text("교정 포인트").font(.system(size: 28, weight: .bold))
                ForEach(Array(a.fixes.prefix(3).enumerated()), id: \.offset) { i, f in
                    Text("\(i + 1). " + f).font(.system(size: 22)).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !a.good.isEmpty {
                Text("잘 되는 점").font(.system(size: 28, weight: .bold))
                ForEach(Array(a.good.prefix(3).enumerated()), id: \.offset) { _, g in
                    Text("• " + g).font(.system(size: 22)).fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(Assessment.disclaimer).font(.system(size: 16)).foregroundStyle(.gray)
        }
    }

    private var grid: some View {
        let rows = r.metrics
        return VStack(spacing: 0) {
            ForEach(rows) { mt in
                HStack {
                    Text(mt.group).font(.system(size: 20, weight: .bold)).foregroundStyle(.gray).frame(width: 90, alignment: .leading)
                    Text(mt.name).font(.system(size: 26))
                    Spacer()
                    Text(mt.value).font(.system(size: 28, weight: .bold).monospacedDigit()).foregroundStyle(brandOrange)
                    if let c = compare, let ov = c.metrics.first(where: { $0.name == mt.name }) {
                        Text(ov.value).font(.system(size: 24).monospacedDigit()).foregroundStyle(.gray).frame(width: 150, alignment: .trailing)
                    }
                }
                .padding(.vertical, 10)
                Divider().background(Color.white.opacity(0.15))
            }
        }
    }
}

// MARK: motion-type assessment (sheet)

struct AssessmentView: View {
    let a: Assessment
    let other: Assessment?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(a.type.ko).font(.system(size: 36, weight: .black)).foregroundStyle(brandOrange)
                Text("신뢰도 \(a.confidence)").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let o = other {
                    Text("B: \(o.type.ko)").font(.subheadline.bold()).foregroundStyle(.secondary)
                }
            }
            Text(a.summary).font(.subheadline)

            Text("모션 기준 비교").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 8) {
                GridRow {
                    Text("항목")
                    Text("선수")
                    ForEach(MotionType.allCases, id: \.self) { Text($0.ko) }
                }
                .font(.caption.bold()).foregroundStyle(.secondary)
                ForEach(a.rows) { r in
                    GridRow {
                        Text(r.name).font(.caption)
                        Text(r.valueText).font(.caption.bold().monospacedDigit()).foregroundStyle(brandOrange)
                        ForEach(MotionType.allCases, id: \.self) { t in
                            Text(r.bandText(t)).font(.caption2.monospacedDigit())
                                .padding(.horizontal, 4).padding(.vertical, 2)
                                .background(r.match == t ? brandOrange.opacity(0.35) : Color.clear, in: RoundedRectangle(cornerRadius: 4))
                        }
                    }
                }
            }
            Text("단위 ms. 선수 값이 해당하는 칸을 주황색으로 표시합니다.").font(.caption2).foregroundStyle(.secondary)

            Text("자세 지표 (공통 기준)").font(.headline)
            ForEach(a.general) { g in
                HStack {
                    Text(g.name).font(.subheadline)
                    Spacer()
                    Text(g.valueText).font(.subheadline.bold().monospacedDigit())
                        .foregroundStyle(g.ok == false ? Color.red : brandOrange)
                    Text(g.rangeText).font(.caption).foregroundStyle(.secondary).frame(width: 84, alignment: .trailing)
                    Image(systemName: g.ok == nil ? "minus" : (g.ok == true ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"))
                        .foregroundStyle(g.ok == false ? Color.yellow : Color.green)
                }
            }

            if !a.fixes.isEmpty {
                Text("교정 포인트").font(.headline)
                ForEach(Array(a.fixes.enumerated()), id: \.offset) { i, f in
                    Text("\(i + 1). " + f).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !a.good.isEmpty {
                Text("잘 되고 있는 점").font(.headline)
                ForEach(Array(a.good.enumerated()), id: \.offset) { _, g in
                    Text("• " + g).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(Assessment.disclaimer).font(.caption2).foregroundStyle(.secondary)
        }
    }
}
