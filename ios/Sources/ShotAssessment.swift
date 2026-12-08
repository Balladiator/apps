import Foundation

enum Lang: String, CaseIterable, Identifiable {
    case ko, zh, en
    var id: String { rawValue }
    var label: String {
        switch self {
        case .ko: return "한국어"
        case .zh: return "中文"
        case .en: return "EN"
        }
    }
    func t(_ ko: String, _ zh: String, _ en: String) -> String {
        switch self {
        case .ko: return ko
        case .zh: return zh
        case .en: return en
        }
    }
    var locale: Locale {
        switch self {
        case .ko: return Locale(identifier: "ko_KR")
        case .zh: return Locale(identifier: "zh_CN")
        case .en: return Locale(identifier: "en_US")
        }
    }
}

/// Raw numbers pulled out of one analysed shot (nil = not measurable).
struct ShotNumbers {
    var kneeMin: Double?
    var hipMin: Double?
    var elbowSet: Double?
    var elbowRelease: Double?
    var armAngle: Double?
    var releaseHeight: Double?
    var dipToSet: Int?
    var setToRelease: Int?
    var dipToRelease: Int?
    var releaseVsApex: Int?        // ms, negative = before apex
    var stall: Int = 0             // ms the hand barely rises between dip and release
    var kneeToElbow: Int?          // ms between peak knee and peak elbow extension
    var jumped = false
    var velPeaks: Int?             // hand-speed peaks between dip and release (1 = one smooth push)
    var releaseDir: Double?        // deg above horizontal of the hand path right after release
    var ftHold: Int?               // ms the arm stays extended above the head after release
    var ftDropFast = false         // arm dropped abruptly after the follow-through
    var wristSnap: Double?         // deg of wrist flexion after release (hand pose)
    var fps: Double = 30
    var catchToRelease: Int?       // ms from catch (both hands on the ball) to release
    var catchManual = false
    var spinRps: Double?           // from the manual spin marks, if measured
}

/// Rhythm / follow-through line: name, value, verdict (good / ok / bad).
struct FlowRow: Identifiable {
    let id = UUID()
    let name: String
    let value: String
    let verdict: String
    let level: Int                 // 0 good, 1 ok, 2 bad, -1 unknown
}

enum MotionType: Int, CaseIterable, Hashable {
    case one, oneHalf, two

    var ko: String { name(.ko) }

    func name(_ L: Lang) -> String {
        switch self {
        case .one: return L.t("1모션", "一段式", "One-motion")
        case .oneHalf: return L.t("1.5모션", "1.5段式", "1.5-motion")
        case .two: return L.t("2모션", "两段式", "Two-motion")
        }
    }

    func desc(_ L: Lang) -> String {
        switch self {
        case .one: return L.t(
            "하체 힘이 끊기지 않고 볼이 한 번에 올라가 점프 상승 중에 릴리스합니다. 빠르고 장거리에 유리하지만, 매번 같은 릴리스 포인트를 만드는 일관성이 관건입니다.",
            "下肢力量不中断，球一次性上升，在起跳上升中出手。速度快、利于远投，但关键是每次出手点的一致性。",
            "Leg drive flows straight into the ball, which rises in one move and leaves on the way up. Fast and good for range; the key is repeating the same release point.")
        case .oneHalf: return L.t(
            "셋포인트에서 짧게 감속한 뒤 점프 정점 직전에 릴리스합니다. 속도와 컨트롤의 균형형입니다.",
            "在举球点短暂减速后，在起跳最高点前出手。速度与控制的平衡型。",
            "Brief slowdown at the set point, then release just before the apex. A balance of speed and control.")
        case .two: return L.t(
            "볼을 셋포인트까지 올려 잠깐 멈춘 뒤 정점 부근에서 팔로 던집니다. 컨트롤과 블록 회피는 좋지만 하체 힘 전달이 끊겨 장거리·빠른 캐치앤슛에서 불리할 수 있습니다.",
            "把球举到举球点稍作停顿，再在最高点附近用手臂投出。控制好、不易被封盖，但下肢力量传递中断，远投和快速接球投篮时不利。",
            "The ball goes up to the set point, pauses, then the arm shoots near the apex. Good control and hard to block, but the leg drive is cut off, which hurts range and quick catch-and-shoot.")
        }
    }
}

/// One timing metric compared against the three motion types.
struct MotionRow: Identifiable {
    let id = UUID()
    let key: String
    let name: String
    let unit: String
    let value: Double?
    let bands: [MotionType: ClosedRange<Double>]
    let weight: Double
    let note: String

    var match: MotionType? {
        guard let v = value else { return nil }
        if let hit = MotionType.allCases.first(where: { bands[$0]?.contains(v) == true }) { return hit }
        return MotionType.allCases.min { dist(v, bands[$0]) < dist(v, bands[$1]) }
    }

    private func dist(_ v: Double, _ r: ClosedRange<Double>?) -> Double {
        guard let r = r else { return .infinity }
        return v < r.lowerBound ? r.lowerBound - v : (v > r.upperBound ? v - r.upperBound : 0)
    }

    func bandText(_ t: MotionType) -> String {
        guard let r = bands[t] else { return "—" }
        func f(_ x: Double) -> String { String(Int(x.rounded())) }
        return "\(f(r.lowerBound))~\(f(r.upperBound))"
    }

    var valueText: String { value.map { "\(Int($0.rounded()))\(unit)" } ?? "—" }
}

/// A metric that has one recommended range regardless of motion type.
struct GeneralRow: Identifiable {
    let id = UUID()
    let name: String
    let unit: String
    let value: Double?
    let range: ClosedRange<Double>

    var ok: Bool? { value.map { range.contains($0) } }
    var valueText: String { value.map { "\(Int($0.rounded()))\(unit)" } ?? "—" }
    var rangeText: String { "\(Int(range.lowerBound))~\(Int(range.upperBound))\(unit)" }
}

struct Assessment {
    var type: MotionType
    var confidence: String
    var rows: [MotionRow]
    var general: [GeneralRow]
    var summary: String
    var good: [String]
    var fixes: [String]
    var flow: [FlowRow] = []
    var effort: String = ""
    var effortLevel = 1

    static let disclaimer = disclaimerText(.ko)

    static func disclaimerText(_ L: Lang) -> String {
        L.t("기준 범위는 현장 코칭에서 쓰는 참고치(추정)이며 연구로 확정된 표준값이 아닙니다. 측면 전신 영상 기준이며 촬영 각도에 따라 오차가 있습니다.",
            "参考范围为现场教学中使用的经验值（估计），并非研究确定的标准值。以侧面全身视频为准，拍摄角度会带来误差。",
            "Reference ranges are field-coaching estimates, not research-validated standards. Based on side-view full-body video; camera angle affects accuracy.")
    }
}

enum ShotAssessor {
    static func assess(_ n: ShotNumbers, lang L: Lang = .ko) -> Assessment {
        var rows: [MotionRow] = [
            MotionRow(key: "stall", name: L.t("셋포인트 멈춤", "举球点停顿", "Set-point pause"), unit: "ms", value: Double(n.stall),
                      bands: [.one: 0...40, .oneHalf: 41...100, .two: 101...400], weight: 2,
                      note: L.t("딥~릴리스 사이 손이 거의 안 올라가는 시간", "下蹲到出手之间手几乎不上升的时间", "Time the hand barely rises between dip and release")),
            MotionRow(key: "chain", name: L.t("무릎→팔꿈치 신전 간격", "膝→肘伸展间隔", "Knee→elbow extension gap"), unit: "ms", value: n.kneeToElbow.map(Double.init),
                      bands: [.one: -60...80, .oneHalf: 81...150, .two: 151...500], weight: 1.5,
                      note: L.t("하체 힘이 팔로 넘어가는 시간차", "下肢力量传到手臂的时间差", "Time for leg power to reach the arm")),
            MotionRow(key: "setrel", name: L.t("셋포인트 → 릴리스", "举球点 → 出手", "Set point → release"), unit: "ms", value: n.setToRelease.map(Double.init),
                      bands: [.one: 0...120, .oneHalf: 121...200, .two: 201...600], weight: 1, note: ""),
            MotionRow(key: "diprel", name: L.t("딥 → 릴리스 (전체)", "下蹲 → 出手（全程）", "Dip → release (total)"), unit: "ms", value: n.dipToRelease.map(Double.init),
                      bands: [.one: 250...480, .oneHalf: 481...600, .two: 601...1000], weight: 0.5, note: "")
        ]
        if n.jumped {
            rows.insert(MotionRow(key: "apex", name: L.t("릴리스 시점 (점프 정점 기준)", "出手时机（相对起跳最高点）", "Release timing (vs. jump apex)"), unit: "ms",
                                  value: n.releaseVsApex.map(Double.init),
                                  bands: [.one: -250...(-81), .oneHalf: -80...(-31), .two: -30...200], weight: 2,
                                  note: L.t("−는 정점 전(상승 중), +는 정점 후(하강 중)", "−为最高点前（上升中），+为最高点后（下落中）", "− = before apex (rising), + = after apex (falling)")), at: 1)
        }

        // weighted vote
        var score: [MotionType: Double] = [:]
        var total = 0.0
        for r in rows {
            guard let m = r.match else { continue }
            score[m, default: 0] += r.weight
            total += r.weight
        }
        let type = MotionType.allCases.max { (score[$0] ?? 0) < (score[$1] ?? 0) } ?? .oneHalf
        let share = total > 0 ? (score[type] ?? 0) / total : 0
        let confidence = share >= 0.6 ? L.t("높음", "高", "high") : (share >= 0.4 ? L.t("보통", "中", "medium") : L.t("낮음 (경계형)", "低（边界型）", "low (borderline)"))
        let tn = type.name(L)

        let general: [GeneralRow] = [
            GeneralRow(name: L.t("무릎 각도 (최대 굽힘)", "膝关节角度（最大屈曲）", "Knee angle (max bend)"), unit: "°", value: n.kneeMin, range: 100...130),
            GeneralRow(name: L.t("고관절 각도 (최대 굽힘)", "髋关节角度（最大屈曲）", "Hip angle (max bend)"), unit: "°", value: n.hipMin, range: 120...155),
            GeneralRow(name: L.t("팔꿈치 (셋포인트)", "肘关节（举球点）", "Elbow (set point)"), unit: "°", value: n.elbowSet, range: 60...95),
            GeneralRow(name: L.t("팔꿈치 (릴리스)", "肘关节（出手）", "Elbow (release)"), unit: "°", value: n.elbowRelease, range: 160...180),
            GeneralRow(name: L.t("팔 각도 (릴리스)", "手臂角度（出手）", "Arm angle (release)"), unit: "°", value: n.armAngle, range: 60...80),
            GeneralRow(name: L.t("릴리스 높이 (코 높이=100)", "出手高度（鼻高=100）", "Release height (nose = 100)"), unit: "%", value: n.releaseHeight, range: 125...150)
        ]

        var good: [String] = []
        var fixes: [String] = []
        let byKey = Dictionary(uniqueKeysWithValues: rows.map { ($0.key, $0) })
        let stallType = byKey["stall"]?.match
        let apexType = byKey["apex"]?.match

        if n.stall >= 60 && type != .two {
            fixes.append(L.t(
                "셋포인트에서 \(n.stall)ms 멈춥니다. \(tn) 판정인데 손이 멈췄다가 다시 가속하는 패턴이라, 하체-상체 연결이 끊기는 지점입니다. 딥에서 셋포인트를 '지나가며' 던지는 연결 드릴이 필요합니다.",
                "举球点停顿\(n.stall)ms。判定为\(tn)，但手停住后再加速，这是下肢与上肢衔接断开的地方。需要做从下蹲“经过”举球点直接出手的连贯训练。",
                "The ball stalls for \(n.stall) ms at the set point. For a \(tn) shooter the hand stops and re-accelerates, which is where the legs-to-arm connection breaks. Work on drills that flow through the set point from the dip."))
        }
        if stallType == .two, apexType == .one {
            fixes.append(L.t(
                "멈춤은 길지만 릴리스는 정점 전(상승 중)입니다. 의도된 2모션이 아니라 의도치 않은 히치(끊김)일 가능성이 큽니다. 특히 3점 거리에서 생기는지 확인하세요.",
                "停顿较长，但出手在起跳最高点之前（上升中）。这很可能不是有意的两段式，而是无意识的卡顿。请确认是否主要在三分距离出现。",
                "Long pause, but the release is before the apex (on the way up). This is likely an unintentional hitch rather than a deliberate two-motion shot. Check whether it shows up mainly from three."))
        }
        if let d = n.releaseVsApex, d > 30 {
            fixes.append(L.t(
                "점프 정점 이후(하강 중) \(d)ms에 릴리스합니다. 점프로 만든 힘을 잃은 뒤 던지는 것이라 거리 부족과 짧은 슛의 원인이 됩니다.",
                "在起跳最高点之后（下落中）\(d)ms出手。跳跃产生的力量已经流失，是距离不足、投篮偏短的原因。",
                "Release comes \(d) ms after the apex (on the way down). The jump's energy is already gone, which causes short misses and limits range."))
        } else if let d = n.releaseVsApex, d < -30, type != .two {
            good.append(L.t(
                "점프 상승 중(정점 \(abs(d))ms 전)에 릴리스해서 하체 힘을 볼에 그대로 싣고 있습니다.",
                "在起跳上升中（最高点前\(abs(d))ms）出手，下肢力量完整传到球上。",
                "Releases on the way up (\(abs(d)) ms before the apex), carrying leg power straight into the ball."))
        }
        if let g = n.kneeToElbow, g <= 80 {
            good.append(L.t(
                "무릎 신전과 팔꿈치 신전 간격이 \(g)ms로 짧아, 하체에서 팔로 힘이 매끄럽게 이어집니다.",
                "膝关节与肘关节伸展间隔仅\(g)ms，下肢力量顺畅传到手臂。",
                "Only \(g) ms between knee and elbow extension, so power flows smoothly from legs to arm."))
        } else if let g = n.kneeToElbow, g > 150, type != .two {
            fixes.append(L.t(
                "무릎→팔꿈치 신전 간격이 \(g)ms로 길어, 다리가 다 펴진 뒤 팔이 따로 던집니다. 거리가 늘면 팔로 보상하게 됩니다.",
                "膝→肘伸展间隔\(g)ms偏长，腿伸直后手臂才单独发力。距离变远时会用手臂代偿。",
                "\(g) ms between knee and elbow extension: the arm throws on its own after the legs finish. At longer range the arm will compensate."))
        }

        if let kd = n.kneeMin {
            let k = Int(kd)
            if kd > 130 {
                fixes.append(L.t("무릎을 \(k)°까지만 굽혀 하체 사용이 적습니다. 거리가 늘면 팔로 보상하니 딥에서 10~15° 더 앉아 보세요.",
                                 "屈膝只到\(k)°，下肢利用不足。距离变远会用手臂代偿，下蹲时再多屈10~15°。",
                                 "Knee bends only to \(k)°, so the legs are underused. At range the arm compensates; sit 10–15° deeper in the dip."))
            } else if kd < 100 {
                fixes.append(L.t("무릎이 \(k)°까지 깊게 굽혀져 딥이 깁니다. 릴리스까지 시간이 늘어나 빠른 캐치앤슛에 불리합니다.",
                                 "屈膝深达\(k)°，下蹲时间过长，出手变慢，不利于快速接球投篮。",
                                 "Knee bends deep to \(k)°, making the dip long and slowing a quick catch-and-shoot."))
            } else {
                good.append(L.t("무릎 굽힘(\(k)°)이 적정 범위입니다.", "屈膝（\(k)°）在合适范围。", "Knee bend (\(k)°) is in a good range."))
            }
        }
        if let ed = n.elbowRelease {
            let e = Int(ed)
            if ed < 160 {
                fixes.append(L.t("릴리스 때 팔꿈치가 \(e)°로 덜 펴집니다. 팔로스루를 끝까지 가져가세요.",
                                 "出手时肘关节只伸到\(e)°，没有完全伸直。随球动作要做完整。",
                                 "The elbow reaches only \(e)° at release. Finish the follow-through to full extension."))
            } else {
                good.append(L.t("릴리스 때 팔이 끝까지 펴집니다 (\(e)°).", "出手时手臂完全伸直（\(e)°）。", "The arm fully extends at release (\(e)°)."))
            }
        }
        if let ed = n.elbowSet {
            let e = Int(ed)
            if ed > 95 {
                fixes.append(L.t("셋포인트 팔꿈치가 \(e)°로 많이 열려 있습니다. 볼이 머리 앞쪽으로 나와 있는지 확인하세요.",
                                 "举球点肘关节张开到\(e)°，确认球是否太靠前。",
                                 "The elbow is open to \(e)° at the set point. Check whether the ball sits too far in front."))
            } else if ed < 60 {
                fixes.append(L.t("셋포인트 팔꿈치가 \(e)°로 많이 접혀 있습니다. 볼이 머리 뒤로 넘어가 루프가 생기는지 확인하세요.",
                                 "举球点肘关节收得太紧（\(e)°），确认球是否过头形成绕圈。",
                                 "The elbow is tightly folded (\(e)°) at the set point. Check whether the ball goes behind the head and loops."))
            }
        }
        if let hd = n.releaseHeight, hd < 125 {
            let h = Int(hd)
            fixes.append(L.t("릴리스 높이가 코 높이 대비 \(h)%로 낮은 편이라 블록에 취약합니다.",
                             "出手高度只有鼻高的\(h)%，偏低，容易被封盖。",
                             "Release height is only \(h)% of nose height, which is low and easier to block."))
        }
        if let ad = n.armAngle {
            let a = Int(ad)
            if ad < 60 {
                fixes.append(L.t("릴리스 팔 각도가 \(a)°로 낮아 앞으로 미는 슛입니다. 아크가 낮아질 수 있습니다.",
                                 "出手手臂角度\(a)°偏低，像往前推的投篮，弧度可能偏平。",
                                 "The arm angle at release is low (\(a)°), a push shot that may flatten the arc."))
            } else if ad > 80 {
                fixes.append(L.t("팔 각도가 \(a)°로 거의 수직이라 아크가 높습니다. 장거리에서 거리 컨트롤에 주의하세요.",
                                 "手臂角度\(a)°接近垂直，弧度很高，远距离注意距离控制。",
                                 "The arm is near vertical (\(a)°), giving a very high arc. Watch distance control from deep."))
            }
        }

        // ---- catch → release, rhythm, follow-through style, touch, effort
        var flow: [FlowRow] = []
        if let c = n.catchToRelease {
            let lv = c < 600 ? 0 : (c <= 800 ? 1 : 2)
            flow.append(FlowRow(name: L.t("캐치 → 릴리스", "接球 → 出手", "Catch → release"),
                                value: "\(c)ms" + (n.catchManual ? "" : L.t(" (자동)", "（自动）", " (auto)")),
                                verdict: [L.t("릴리스 빠름", "出手快", "Quick release"), L.t("보통", "一般", "Average"), L.t("릴리스 느림", "出手慢", "Slow release")][lv],
                                level: lv))
            if lv == 0 {
                good.append(L.t("캐치 후 \(c)ms 만에 릴리스합니다. 빠른 캐치앤슛 타이밍입니다.", "接球后\(c)ms出手，属于快速接球投篮节奏。", "Releases \(c) ms after the catch: a quick catch-and-shoot."))
            } else if lv == 2 {
                fixes.append(L.t("캐치 후 릴리스까지 \(c)ms 걸립니다 (빠름 기준 600ms 미만). 캐치 전에 발을 준비하고, 캐치와 동시에 딥이 시작되도록 연결하세요.",
                                 "接球到出手用时\(c)ms（快速标准为600ms以内）。接球前先准备好脚步，接球的同时开始下蹲。",
                                 "\(c) ms from catch to release (quick is under 600 ms). Have the feet ready before the catch and start the dip as the ball arrives."))
            }
        } else {
            flow.append(FlowRow(name: L.t("캐치 → 릴리스", "接球 → 出手", "Catch → release"), value: "—",
                                verdict: L.t("캐치 지점 수동 지정 필요", "需手动指定接球帧", "Mark the catch frame"), level: -1))
        }

        var effortScore = 0
        var effortWhy: [String] = []
        let lowFps = n.fps < 50

        // rhythm
        let peaks = n.velPeaks ?? 1
        let rhythmLevel = (peaks <= 1 && n.stall < 40) ? 0 : ((peaks <= 2 && n.stall < 100) ? 1 : 2)
        flow.append(FlowRow(name: L.t("리듬 (딥→릴리스 손 속도)", "节奏（下蹲→出手手速）", "Rhythm (hand speed, dip→release)"),
                            value: L.t("가속 \(peaks)회 · 멈춤 \(n.stall)ms", "加速\(peaks)次 · 停顿\(n.stall)ms", "\(peaks) push(es) · pause \(n.stall) ms"),
                            verdict: [L.t("부드러움", "流畅", "Smooth"), L.t("약간 끊김", "略有卡顿", "Slight hitch"), L.t("끊김 큼", "明显卡顿", "Choppy")][rhythmLevel],
                            level: rhythmLevel))
        if rhythmLevel == 0 {
            good.append(L.t("딥에서 릴리스까지 손 속도가 한 번의 가속으로 매끄럽게 이어집니다.", "从下蹲到出手，手速一次加速、衔接流畅。", "From dip to release the hand speeds up in one smooth push."))
        } else if peaks >= 2 {
            fixes.append(L.t("딥에서 릴리스까지 손 속도가 \(peaks)번에 나눠 가속합니다. 힘을 한 번에 모으지 못하고 끊어서 쓰는 리듬입니다.",
                             "从下蹲到出手，手速分\(peaks)次加速。力量没有一次性集中，而是分段发力。",
                             "The hand speeds up in \(peaks) separate pushes from dip to release, so power is delivered in pieces instead of one flow."))
        }
        if rhythmLevel == 2 { effortScore += 2; effortWhy.append(L.t("리듬 끊김", "节奏卡顿", "choppy rhythm")) }
        else if rhythmLevel == 1 { effortScore += 1 }
        if let g = n.kneeToElbow, g > 150 { effortScore += 1; effortWhy.append(L.t("하체 후 팔 단독 발력", "腿伸直后手臂单独发力", "arm fires after the legs")) }
        if let k = n.kneeMin, k > 130 { effortScore += 1; effortWhy.append(L.t("하체 사용 부족", "下肢利用不足", "little leg use")) }

        // follow-through style: push vs snap
        var styleLevel = -1
        var styleText = L.t("판단 불가", "无法判断", "Unknown")
        var estimated = false
        if let snap = n.wristSnap {
            if snap >= 35 { styleLevel = 0; styleText = L.t("털어내기 (스냅)", "甩腕（压腕）", "Flick (wrist snap)") }
            else if snap <= 15 { styleLevel = 2; styleText = L.t("밀어쏘기", "推投", "Push") }
            else { styleLevel = 1; styleText = L.t("중간", "中间型", "In between") }
        } else if let dir = n.releaseDir {
            estimated = true
            if dir >= 65 { styleLevel = 0; styleText = L.t("털어내기 경향", "偏甩腕", "Leans flick") }
            else if dir < 52 { styleLevel = 2; styleText = L.t("밀어쏘기 경향", "偏推投", "Leans push") }
            else { styleLevel = 1; styleText = L.t("중간", "中间型", "In between") }
        }
        let snapTxt = n.wristSnap.map { L.t("손목 스냅 \(Int($0))°", "压腕\(Int($0))°", "snap \(Int($0))°") } ?? L.t("손목 인식 실패", "未识别手腕", "wrist not detected")
        let dirTxt = n.releaseDir.map { L.t(" · 방향 \(Int($0))°", " · 方向\(Int($0))°", " · dir \(Int($0))°") } ?? ""
        flow.append(FlowRow(name: L.t("팔로스루 스타일", "随球动作类型", "Follow-through style"),
                            value: snapTxt + dirTxt,
                            verdict: styleText + (estimated ? L.t(" (추정)", "（估计）", " (est.)") : ""),
                            level: styleLevel))
        if styleLevel == 2 {
            effortScore += 1
            effortWhy.append(L.t("밀어쏘기", "推投", "push release"))
            fixes.append(L.t("볼을 앞으로 밀어 던지는 패턴입니다. 손목 스냅이 약하면 백스핀과 부드러운 터치가 줄어듭니다. 원핸드 폼슈팅으로 손목을 '털어내는' 감각부터 잡으세요.",
                             "属于把球往前推出去的投法。压腕不足会减少后旋和柔和手感。先用单手近投找到“甩腕”的感觉。",
                             "The ball is pushed forward. Without a wrist snap you lose backspin and soft touch. Start with one-hand form shooting to feel the flick."))
        } else if styleLevel == 0 && !estimated {
            good.append(L.t("손목을 털어내듯 스냅을 줘서 부드러운 터치를 만듭니다.", "手腕甩出压腕，出手柔和。", "A clean wrist flick gives a soft touch."))
        }

        // follow-through hold
        if let h = n.ftHold {
            let lv = h >= 250 ? 0 : (h >= 120 ? 1 : 2)
            var verdict = [L.t("끝까지 유지", "保持到位", "Held"), L.t("짧게 유지", "保持较短", "Short hold"), L.t("바로 내림", "立即放下", "Dropped right away")][lv]
            if n.ftDropFast { verdict += L.t(" · 툭 떨어뜨림", " · 突然放下", " · drops abruptly") }
            flow.append(FlowRow(name: L.t("팔로스루 유지", "随球保持", "Follow-through hold"), value: "\(h)ms", verdict: verdict, level: n.ftDropFast ? max(lv, 1) : lv))
            if lv == 0 && !n.ftDropFast {
                good.append(L.t("팔로스루를 \(h)ms 동안 부드럽게 유지합니다.", "随球动作平稳保持\(h)ms。", "The follow-through is held smoothly for \(h) ms."))
            } else if lv == 2 || n.ftDropFast {
                effortScore += 1
                effortWhy.append(L.t("팔로스루 끊김", "随球中断", "cut-off follow-through"))
                fixes.append(L.t("릴리스 후 팔로스루를 \(h)ms만 유지하고 내립니다. 착지할 때까지 손목을 꺾은 채 팔을 유지하세요.",
                                 "出手后随球只保持\(h)ms就放下。保持压腕姿势直到落地。",
                                 "The follow-through is held for only \(h) ms. Keep the arm up with the wrist flexed until you land."))
            }
        }

        // shooting touch
        var soft: [String] = [], hard: [String] = []
        if let snap = n.wristSnap {
            if snap >= 35 { soft.append(L.t("손목 스냅", "压腕充分", "wrist snap")) }
            else if snap <= 15 { hard.append(L.t("스냅 약함", "压腕不足", "weak snap")) }
        } else if styleLevel == 2 { hard.append(L.t("밀어쏘기", "推投", "push release")) }
        if let h = n.ftHold {
            if n.ftDropFast || h < 120 { hard.append(L.t("팔로스루 끊김", "随球中断", "cut-off follow-through")) }
            else if h >= 250 { soft.append(L.t("팔로스루 유지", "随球保持", "held follow-through")) }
        }
        if rhythmLevel == 0 { soft.append(L.t("매끄러운 리듬", "节奏流畅", "smooth rhythm")) }
        else if rhythmLevel == 2 { hard.append(L.t("리듬 끊김", "节奏卡顿", "choppy rhythm")) }
        if let rps = n.spinRps {
            if (1.8...3.2).contains(rps) { soft.append(L.t("적정 백스핀", "后旋适中", "good backspin")) }
            else if rps < 1.2 { hard.append(L.t("회전 부족", "旋转不足", "little spin")) }
        }
        if let arm = n.armAngle, arm < 55 { hard.append(L.t("낮은 팔 각도", "手臂角度低", "flat arm angle")) }
        let tScore = soft.count - hard.count
        let tLevel = tScore >= 2 ? 0 : (tScore <= -1 ? 2 : 1)
        let tBasis = (soft.map { "+" + $0 } + hard.map { "−" + $0 }).joined(separator: ", ")
        flow.append(FlowRow(name: L.t("슈팅 터치", "投篮手感", "Shooting touch"),
                            value: tBasis.isEmpty ? "—" : tBasis,
                            verdict: [L.t("부드러움", "柔和", "Soft"), L.t("보통", "一般", "Average"), L.t("딱딱함", "偏硬", "Stiff")][tLevel],
                            level: tLevel))
        if tLevel == 2 {
            fixes.append(L.t("슈팅 터치가 딱딱한 편입니다 (\(hard.joined(separator: ", "))). 손가락 끝으로 볼을 굴려 보내고, 손목 스냅 후 팔로스루를 착지까지 유지하세요.",
                             "投篮手感偏硬（\(hard.joined(separator: "、"))）。用指尖把球拨出去，压腕后保持随球直到落地。",
                             "The touch is stiff (\(hard.joined(separator: ", "))). Roll the ball off the fingertips, snap the wrist and hold the follow-through until you land."))
        } else if tLevel == 0 {
            good.append(L.t("슈팅 터치가 부드럽습니다.", "投篮手感柔和。", "The shooting touch is soft."))
        }

        // effort
        let effortLevel = effortScore <= 1 ? 0 : (effortScore <= 3 ? 1 : 2)
        let effortName = [L.t("가볍고 부드러운 슛", "轻松流畅的投篮", "Light, relaxed shot"),
                          L.t("보통", "一般", "Moderate"),
                          L.t("힘이 많이 들어간 슛 (팔 의존)", "用力偏大的投篮（依赖手臂）", "Forced shot (arm-dependent)")][effortLevel]
        let effort = effortName + (effortWhy.isEmpty ? "" : " — " + effortWhy.joined(separator: ", "))
        if effortLevel == 2 {
            fixes.insert(L.t("전체적으로 힘이 많이 들어간 슛입니다 (\(effortWhy.joined(separator: ", "))). 하체 리듬으로 볼을 띄우고, 팔은 방향과 스냅만 담당하는 감각이 필요합니다.",
                             "整体属于用力偏大的投篮（\(effortWhy.joined(separator: "、"))）。要用下肢节奏把球送起来，手臂只负责方向和压腕。",
                             "Overall this is a forced shot (\(effortWhy.joined(separator: ", "))). Let the leg rhythm lift the ball; the arm should only aim and flick."), at: 0)
        } else if effortLevel == 0 {
            good.append(L.t("힘이 과하게 들어가지 않은 가벼운 슛입니다.", "投篮轻松，没有多余用力。", "The shot looks light, with no excess effort."))
        }
        if lowFps {
            flow.append(FlowRow(name: L.t("주의", "注意", "Note"), value: "\(Int(n.fps))fps",
                                verdict: L.t("60fps 이상에서 정확도가 높아집니다", "60fps以上更准确", "60 fps or more is more accurate"), level: -1))
        }

        var summary = L.t("\(tn) 슈터로 판정했습니다 (신뢰도 \(confidence)). ", "判定为\(tn)投篮（可信度：\(confidence)）。", "Classified as a \(tn) shooter (confidence: \(confidence)). ") + type.desc(L)
        if fixes.isEmpty {
            summary += L.t(" 큰 교정 포인트는 보이지 않습니다. 같은 폼으로 반복했을 때 수치가 얼마나 일정한지(일관성)를 보는 게 다음 단계입니다.",
                           "没有明显需要纠正的地方。下一步是看重复投篮时数据是否稳定（一致性）。",
                           " No major fixes. Next step: check how consistent these numbers are across repeated shots.")
        } else {
            let c = min(fixes.count, 3)
            summary += L.t(" 우선 교정할 점은 \(c)가지입니다.", "优先纠正\(c)点。", " \(c) priority fix\(c > 1 ? "es" : "") below.")
        }

        summary += L.t(" 리듬·힘: ", " 节奏与用力：", " Rhythm & effort: ") + effort + "."
        return Assessment(type: type, confidence: confidence, rows: rows, general: general,
                          summary: summary, good: good, fixes: fixes, flow: flow, effort: effort, effortLevel: effortLevel)
    }
}
