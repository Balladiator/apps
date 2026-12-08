import SwiftUI
import Charts

extension Phase {
    func name(_ L: Lang) -> String {
        switch self {
        case .catchBall: return L.t("캐치", "接球", "Catch")
        case .dip: return L.t("딥", "下蹲", "Dip")
        case .load: return L.t("최대 굽힘", "最大屈膝", "Load")
        case .set: return L.t("셋포인트", "举球点", "Set point")
        case .release: return L.t("릴리스", "出手", "Release")
        case .apex: return L.t("점프 정점", "最高点", "Apex")
        case .land: return L.t("착지", "落地", "Land")
        }
    }
}

/// Analysis sheet with language switch (KO / 中文 / EN) and manual phase correction.
struct AnalysisSheetL: View {
    @ObservedObject var a: PlayerModel
    @ObservedObject var b: PlayerModel
    var onSeek: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("analysisLang") private var langRaw = Lang.ko.rawValue
    @State private var report: UIImage?

    private var L: Lang { Lang(rawValue: langRaw) ?? .ko }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Picker("", selection: $langRaw) {
                        ForEach(Lang.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: langRaw) { _, _ in report = nil }

                    if a.analyzing {
                        VStack(spacing: 10) {
                            ProgressView(value: a.analysisProgress).tint(brandOrange)
                            Text(L.t("자세 인식 중…", "姿态识别中…", "Detecting pose…") + " \(Int(a.analysisProgress * 100))%").font(.subheadline)
                            Text(L.t("A–B 구간을 지정하면 그 구간만 분석해서 더 빠릅니다.", "设置A–B区间只分析该段，速度更快。", "Set an A–B range to analyze just that part. It's faster."))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 30)
                    } else if let err = a.analysisError {
                        Text(err).foregroundStyle(.red)
                        Button(L.t("다시 분석", "重新分析", "Retry")) { a.analyze() }
                    } else if let r = a.analysis {
                        let asm = ShotAssessor.assess(nums(a, r), lang: L)
                        AssessmentViewL(a: asm, other: b.analysis.map { ShotAssessor.assess(nums(b, $0), lang: L) }, L: L)
                        phases(r)
                        chart(r)
                        reportSection(r, asm)
                    } else {
                        Button(L.t("분석 시작", "开始分析", "Start analysis")) { a.analyze() }
                    }
                }
                .padding()
            }
            .navigationTitle(L.t("슈팅 분석", "投篮分析", "Shot Analysis"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button(L.t("닫기", "关闭", "Close")) { dismiss() } }
                ToolbarItem(placement: .topBarLeading) {
                    if a.analysis != nil && !a.analyzing { Button(L.t("재분석", "重新分析", "Re-run")) { a.analyze(); report = nil } }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    // phases with manual nudge (±1 frame)
    private func phases(_ r: ShotAnalysis) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L.t("구간 (프레임 수정 가능)", "阶段（可调整帧）", "Phases (adjustable)")).font(.headline)
                Spacer()
                if !a.phaseOverrides.isEmpty {
                    Button(L.t("자동값으로", "恢复自动", "Reset")) { a.resetPhases(); report = nil }.font(.caption)
                }
            }
            ForEach([Phase.catchBall, .dip, .set, .release, .land], id: \.self) { ph in
                if let f = r.phases[ph] {
                    HStack(spacing: 8) {
                        Text(ph.name(L) + (a.phaseOverrides[ph] != nil ? " •" : ""))
                            .font(.subheadline.bold()).frame(width: 96, alignment: .leading)
                        Button { a.nudgePhase(ph, by: -1); report = nil } label: {
                            Image(systemName: "chevron.left").frame(width: 36, height: 34)
                                .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                        }
                        Text("f\(f)").font(.subheadline.monospacedDigit()).frame(width: 56)
                        Button { a.nudgePhase(ph, by: 1); report = nil } label: {
                            Image(systemName: "chevron.right").frame(width: 36, height: 34)
                                .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                        }
                        Spacer()
                        Button(L.t("보기", "查看", "View")) { onSeek(f); dismiss() }.font(.caption)
                    }
                    .foregroundStyle(.white)
                }
            }
            Text(L.t("• 표시는 직접 수정한 구간입니다. 영상 화면의 '구간 수정' 메뉴로 현재 프레임을 바로 지정할 수도 있습니다. \(r.shootingRight ? "오른손" : "왼손") 슈터로 인식.",
                     "• 表示手动调整过的阶段。也可在视频画面的“구간 수정”菜单中直接指定当前帧。识别为\(r.shootingRight ? "右手" : "左手")投篮。",
                     "• marks a manually adjusted phase. You can also set the current frame from the '구간 수정' menu on the video screen. Detected as a \(r.shootingRight ? "right" : "left")-handed shooter."))
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func chart(_ r: ShotAnalysis) -> some View {
        let t0 = Double(r.frames.first ?? 0) / r.fps
        func x(_ f: Int) -> Double { Double(f) / r.fps - t0 }
        let names: [String: String] = [
            "무릎": L.t("무릎", "膝", "Knee"),
            "팔꿈치": L.t("팔꿈치", "肘", "Elbow"),
            "손 높이": L.t("손 높이", "手高", "Hand height")
        ]
        let kKnee = names["무릎"]!, kElbow = names["팔꿈치"]!, kHand = names["손 높이"]!
        return VStack(alignment: .leading, spacing: 6) {
            Text(L.t("하체 → 상체 연결", "下肢 → 上肢衔接", "Legs → arm connection")).font(.headline)
            Chart {
                if let st = r.stall {
                    RectangleMark(xStart: .value("s", x(st.0)), xEnd: .value("e", x(st.1)),
                                  yStart: .value("y0", 0.0), yEnd: .value("y1", 190.0))
                        .foregroundStyle(Color.red.opacity(0.22))
                }
                ForEach(r.series) { s in
                    let nm = names[s.name] ?? s.name
                    ForEach(Array(s.points.enumerated()), id: \.offset) { _, p in
                        LineMark(x: .value("t", p.0), y: .value("v", p.1), series: .value("k", nm))
                            .foregroundStyle(by: .value("k", nm))
                    }
                }
                ForEach([Phase.dip, .set, .release], id: \.self) { ph in
                    if let f = r.phases[ph] {
                        RuleMark(x: .value("p", x(f)))
                            .foregroundStyle(Color.white.opacity(0.4))
                            .annotation(position: .top, alignment: .leading) {
                                Text(ph.name(L)).font(.caption2).foregroundStyle(.secondary)
                            }
                    }
                }
            }
            .chartForegroundStyleScale([kKnee: Color.cyan, kElbow: brandOrange, kHand: brandGreen])
            .frame(height: 220)
            Text(L.t("무릎·팔꿈치는 각도(°), 손 높이는 키 대비 %. 빨간 영역은 손이 거의 멈춘 구간입니다.",
                     "膝、肘为角度(°)，手高为相对身高%。红色区域为手几乎停住的区间。",
                     "Knee and elbow in degrees, hand height in % of body height. Red = the hand nearly stopped."))
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func reportSection(_ r: ShotAnalysis, _ asm: Assessment) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L.t("리포트", "报告", "Report")).font(.headline)
            if let img = report {
                Image(uiImage: img).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 10))
                ShareLink(item: Image(uiImage: img), preview: SharePreview("Balladiator", image: Image(uiImage: img))) {
                    Label(L.t("공유 / 저장 (위챗 등)", "分享 / 保存（微信等）", "Share / Save"), systemImage: "square.and.arrow.up")
                        .bold().frame(maxWidth: .infinity, minHeight: 46)
                        .background(brandOrange, in: RoundedRectangle(cornerRadius: 12))
                        .foregroundStyle(.black)
                }
            }
            Button {
                let card = ReportCardL(r: r, asm: asm, title: a.title, spin: a.spin,
                                       compare: b.analysis.map { ShotAssessor.assess(nums(b, $0), lang: L) }, L: L)
                let renderer = ImageRenderer(content: card)
                renderer.scale = 1
                report = renderer.uiImage
            } label: {
                Text(report == nil ? L.t("리포트 이미지 만들기", "生成报告图片", "Create report image") : L.t("리포트 다시 만들기", "重新生成", "Recreate"))
                    .bold().frame(maxWidth: .infinity, minHeight: 46)
                    .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    .foregroundStyle(.white)
            }
        }
    }
}

/// Shot numbers plus the manually measured spin of that player.
func nums(_ m: PlayerModel, _ r: ShotAnalysis) -> ShotNumbers {
    var n = r.num
    n.spinRps = m.spin?.rps
    return n
}

func flowColor(_ level: Int) -> Color {
    switch level {
    case 0: return .green
    case 1: return brandOrange
    case 2: return .red
    default: return .gray
    }
}

struct AssessmentViewL: View {
    let a: Assessment
    let other: Assessment?
    let L: Lang

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(a.type.name(L)).font(.system(size: 36, weight: .black)).foregroundStyle(brandOrange)
                Text(L.t("신뢰도 ", "可信度：", "Confidence: ") + a.confidence).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let o = other {
                    Text("B: \(o.type.name(L))").font(.subheadline.bold()).foregroundStyle(.secondary)
                }
            }
            Text(a.summary).font(.subheadline)

            Text(L.t("모션 기준 비교", "动作模式对照", "Motion-type comparison")).font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 8) {
                GridRow {
                    Text(L.t("항목", "项目", "Metric"))
                    Text(L.t("선수", "球员", "Player"))
                    ForEach(MotionType.allCases, id: \.self) { Text($0.name(L)) }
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
            Text(L.t("단위 ms. 선수 값이 해당하는 칸을 주황색으로 표시합니다.", "单位ms，球员数值所在区间以橙色标示。", "Units: ms. Orange = the band the player falls in."))
                .font(.caption2).foregroundStyle(.secondary)

            Text(L.t("자세 지표 (공통 기준)", "姿势指标（通用标准）", "Posture (general range)")).font(.headline)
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

            if !a.flow.isEmpty {
                Text(L.t("리듬 & 팔로스루", "节奏与随球", "Rhythm & follow-through")).font(.headline)
                ForEach(a.flow) { f in
                    HStack(alignment: .firstTextBaseline) {
                        Text(f.name).font(.subheadline)
                        Spacer()
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(f.verdict).font(.subheadline.bold()).foregroundStyle(flowColor(f.level))
                            Text(f.value).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
                HStack {
                    Text(L.t("힘 사용", "用力程度", "Effort")).font(.subheadline.bold())
                    Spacer()
                    Text(a.effort).font(.subheadline.bold()).foregroundStyle(flowColor(a.effortLevel)).multilineTextAlignment(.trailing)
                }
            }

            if !a.fixes.isEmpty {
                Text(L.t("교정 포인트", "纠正要点", "Fixes")).font(.headline)
                ForEach(Array(a.fixes.enumerated()), id: \.offset) { i, f in
                    Text("\(i + 1). " + f).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !a.good.isEmpty {
                Text(L.t("잘 되고 있는 점", "做得好的地方", "What's working")).font(.headline)
                ForEach(Array(a.good.enumerated()), id: \.offset) { _, g in
                    Text("• " + g).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(Assessment.disclaimerText(L)).font(.caption2).foregroundStyle(.secondary)
        }
    }
}

struct ReportCardL: View {
    let r: ShotAnalysis
    let asm: Assessment
    let title: String
    let spin: SpinResult?
    let compare: Assessment?
    let L: Lang

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            header
            HStack(spacing: 14) {
                ForEach([Phase.dip, .set, .release], id: \.self) { ph in keyFrame(ph) }
            }
            verdictRow
            Text(asm.summary).font(.system(size: 24)).fixedSize(horizontal: false, vertical: true)
            motionGrid
            generalGrid
            flowSection
            textSection
            spinRow
            footer
        }
        .padding(48)
        .frame(width: 1080)
        .background(Color(white: 0.06))
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    private var header: some View {
        HStack(alignment: .center) {
            if let ui = UIImage(named: "logo") {
                Image(uiImage: ui).resizable().scaledToFit().frame(height: 64)
            } else {
                Text("BALLADIATOR").font(.system(size: 40, weight: .black))
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("SHOT ANALYSIS").font(.system(size: 34, weight: .black)).foregroundStyle(brandOrange)
                Text(dateText).font(.system(size: 22)).foregroundStyle(.gray)
            }
        }
    }

    private var dateText: String {
        Date.now.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(L.locale))
    }

    private var verdictRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(asm.type.name(L)).font(.system(size: 64, weight: .black)).foregroundStyle(brandOrange)
            Text(L.t("신뢰도 ", "可信度：", "Confidence: ") + asm.confidence).font(.system(size: 24)).foregroundStyle(.gray)
            if let c = compare {
                Spacer()
                Text(L.t("비교: ", "对比：", "Compare: ") + c.type.name(L)).font(.system(size: 26, weight: .bold)).foregroundStyle(.gray)
            }
        }
    }

    private var motionGrid: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
            GridRow {
                Text(L.t("모션 기준 (ms)", "动作对照 (ms)", "Motion bands (ms)"))
                Text(L.t("선수", "球员", "Player"))
                ForEach(MotionType.allCases, id: \.self) { Text($0.name(L)) }
            }
            .font(.system(size: 20, weight: .bold)).foregroundStyle(.gray)
            ForEach(asm.rows) { row in motionRow(row) }
        }
    }

    private func motionRow(_ row: MotionRow) -> some View {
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

    private var generalGrid: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
            ForEach(asm.general) { g in
                GridRow {
                    Text(g.name).font(.system(size: 22))
                    Text(g.valueText).font(.system(size: 24, weight: .bold).monospacedDigit())
                        .foregroundStyle(g.ok == false ? Color.red : brandOrange)
                    Text(L.t("기준 ", "标准 ", "Ref ") + g.rangeText).font(.system(size: 20)).foregroundStyle(.gray)
                }
            }
        }
    }

    @ViewBuilder private var flowSection: some View {
        if !asm.flow.isEmpty {
            Text(L.t("리듬 & 팔로스루", "节奏与随球", "Rhythm & follow-through")).font(.system(size: 28, weight: .bold))
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                ForEach(asm.flow) { f in
                    GridRow {
                        Text(f.name).font(.system(size: 22))
                        Text(f.verdict).font(.system(size: 24, weight: .bold)).foregroundStyle(flowColor(f.level))
                        Text(f.value).font(.system(size: 20).monospacedDigit()).foregroundStyle(.gray)
                    }
                }
                GridRow {
                    Text(L.t("힘 사용", "用力程度", "Effort")).font(.system(size: 22, weight: .bold))
                    Text(asm.effort).font(.system(size: 24, weight: .bold)).foregroundStyle(flowColor(asm.effortLevel))
                        .fixedSize(horizontal: false, vertical: true).gridCellColumns(2)
                }
            }
        }
    }

    @ViewBuilder private var textSection: some View {
        if !asm.fixes.isEmpty {
            Text(L.t("교정 포인트", "纠正要点", "Fixes")).font(.system(size: 28, weight: .bold))
            ForEach(Array(asm.fixes.prefix(3).enumerated()), id: \.offset) { i, f in
                Text("\(i + 1). " + f).font(.system(size: 22)).fixedSize(horizontal: false, vertical: true)
            }
        }
        if !asm.good.isEmpty {
            Text(L.t("잘 되는 점", "做得好的地方", "What's working")).font(.system(size: 28, weight: .bold))
            ForEach(Array(asm.good.prefix(3).enumerated()), id: \.offset) { _, g in
                Text("• " + g).font(.system(size: 22)).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var spinText: String? {
        guard let s = spin else { return nil }
        var t = String(format: "%.1f ", s.rps) + L.t("회전/초", "转/秒", "rev/s") + String(format: " · %.0f RPM", s.rps * 60)
        if let tilt = s.axisTilt { t += " · " + L.t("축 ", "轴 ", "axis ") + String(format: "%.0f°", tilt) }
        return t
    }

    @ViewBuilder private var spinRow: some View {
        if let t = spinText {
            HStack {
                Text(L.t("슛 회전", "投篮旋转", "Shot spin")).font(.system(size: 26, weight: .bold))
                Spacer()
                Text(t).font(.system(size: 26, weight: .bold)).foregroundStyle(brandOrange)
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text(Assessment.disclaimerText(L)).font(.system(size: 16)).foregroundStyle(.gray)
            HStack {
                Text(title).font(.system(size: 18)).foregroundStyle(.gray).lineLimit(1)
                Spacer()
                Text("BALLADIATOR ACADEMY").font(.system(size: 20, weight: .bold)).foregroundStyle(.gray)
            }
        }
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
            Text(ph.name(L)).font(.system(size: 26, weight: .bold))
        }
    }
}
