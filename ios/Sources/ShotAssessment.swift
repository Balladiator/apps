import Foundation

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
}

enum MotionType: Int, CaseIterable, Hashable {
    case one, oneHalf, two

    var ko: String {
        switch self {
        case .one: return "1모션"
        case .oneHalf: return "1.5모션"
        case .two: return "2모션"
        }
    }

    var desc: String {
        switch self {
        case .one: return "하체 힘이 끊기지 않고 볼이 한 번에 올라가 점프 상승 중에 릴리스합니다. 빠르고 장거리에 유리하지만, 매번 같은 릴리스 포인트를 만드는 일관성이 관건입니다."
        case .oneHalf: return "셋포인트에서 짧게 감속한 뒤 점프 정점 직전에 릴리스합니다. 속도와 컨트롤의 균형형입니다."
        case .two: return "볼을 셋포인트까지 올려 잠깐 멈춘 뒤 정점 부근에서 팔로 던집니다. 컨트롤과 블록 회피는 좋지만 하체 힘 전달이 끊겨 장거리·빠른 캐치앤슛에서 불리할 수 있습니다."
        }
    }
}

/// One timing metric compared against the three motion types.
struct MotionRow: Identifiable {
    let id = UUID()
    let name: String
    let unit: String
    let value: Double?
    let bands: [MotionType: ClosedRange<Double>]
    let weight: Double
    let note: String

    var match: MotionType? {
        guard let v = value else { return nil }
        if let hit = MotionType.allCases.first(where: { bands[$0]?.contains(v) == true }) { return hit }
        // outside every band: nearest one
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

    static let disclaimer = "기준 범위는 현장 코칭에서 쓰는 참고치(추정)이며 연구로 확정된 표준값이 아닙니다. 측면 전신 영상 기준이며 촬영 각도에 따라 오차가 있습니다."
}

enum ShotAssessor {
    static func assess(_ n: ShotNumbers) -> Assessment {
        var rows: [MotionRow] = [
            MotionRow(name: "셋포인트 멈춤", unit: "ms", value: Double(n.stall),
                      bands: [.one: 0...40, .oneHalf: 41...100, .two: 101...400], weight: 2,
                      note: "딥~릴리스 사이 손이 거의 안 올라가는 시간"),
            MotionRow(name: "무릎→팔꿈치 신전 간격", unit: "ms", value: n.kneeToElbow.map(Double.init),
                      bands: [.one: -60...80, .oneHalf: 81...150, .two: 151...500], weight: 1.5,
                      note: "하체 힘이 팔로 넘어가는 시간차"),
            MotionRow(name: "셋포인트 → 릴리스", unit: "ms", value: n.setToRelease.map(Double.init),
                      bands: [.one: 0...120, .oneHalf: 121...200, .two: 201...600], weight: 1, note: ""),
            MotionRow(name: "딥 → 릴리스 (전체)", unit: "ms", value: n.dipToRelease.map(Double.init),
                      bands: [.one: 250...480, .oneHalf: 481...600, .two: 601...1000], weight: 0.5, note: "")
        ]
        if n.jumped {
            rows.insert(MotionRow(name: "릴리스 시점 (점프 정점 기준)", unit: "ms", value: n.releaseVsApex.map(Double.init),
                                  bands: [.one: -250...(-81), .oneHalf: -80...(-31), .two: -30...200], weight: 2,
                                  note: "−는 정점 전(상승 중), +는 정점 후(하강 중)"), at: 1)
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
        let confidence = share >= 0.6 ? "높음" : (share >= 0.4 ? "보통" : "낮음 (경계형)")

        let general: [GeneralRow] = [
            GeneralRow(name: "무릎 각도 (최대 굽힘)", unit: "°", value: n.kneeMin, range: 100...130),
            GeneralRow(name: "고관절 각도 (최대 굽힘)", unit: "°", value: n.hipMin, range: 120...155),
            GeneralRow(name: "팔꿈치 (셋포인트)", unit: "°", value: n.elbowSet, range: 60...95),
            GeneralRow(name: "팔꿈치 (릴리스)", unit: "°", value: n.elbowRelease, range: 160...180),
            GeneralRow(name: "팔 각도 (릴리스)", unit: "°", value: n.armAngle, range: 60...80),
            GeneralRow(name: "릴리스 높이 (코 높이=100)", unit: "%", value: n.releaseHeight, range: 125...150)
        ]

        var good: [String] = []
        var fixes: [String] = []

        // timing / connection
        let byName = Dictionary(uniqueKeysWithValues: rows.map { ($0.name, $0) })
        let stallType = byName["셋포인트 멈춤"]?.match
        let apexType = byName["릴리스 시점 (점프 정점 기준)"]?.match
        if n.stall >= 60 && type != .two {
            fixes.append("셋포인트에서 \(n.stall)ms 멈춥니다. \(type.ko) 판정인데 손이 멈췄다가 다시 가속하는 패턴이라, 하체-상체 연결이 끊기는 지점입니다. 딥에서 셋포인트를 '지나가며' 던지는 연결 드릴이 필요합니다.")
        }
        if stallType == .two, apexType == .one {
            fixes.append("멈춤은 길지만 릴리스는 정점 전(상승 중)입니다. 의도된 2모션이 아니라 의도치 않은 히치(끊김)일 가능성이 큽니다. 특히 3점 거리에서 생기는지 확인하세요.")
        }
        if let d = n.releaseVsApex, d > 30 {
            fixes.append("점프 정점 이후(하강 중) \(d)ms에 릴리스합니다. 점프로 만든 힘을 잃은 뒤 던지는 것이라 거리 부족과 짧은 슛의 원인이 됩니다.")
        } else if let d = n.releaseVsApex, d < -30, type != .two {
            good.append("점프 상승 중(정점 \(abs(d))ms 전)에 릴리스해서 하체 힘을 볼에 그대로 싣고 있습니다.")
        }
        if let g = n.kneeToElbow, g <= 80 {
            good.append("무릎 신전과 팔꿈치 신전 간격이 \(g)ms로 짧아, 하체에서 팔로 힘이 매끄럽게 이어집니다.")
        } else if let g = n.kneeToElbow, g > 150, type != .two {
            fixes.append("무릎→팔꿈치 신전 간격이 \(g)ms로 길어, 다리가 다 펴진 뒤 팔이 따로 던집니다. 거리가 늘면 팔로 보상하게 됩니다.")
        }

        // shape
        if let k = n.kneeMin {
            if k > 130 { fixes.append("무릎을 \(Int(k))°까지만 굽혀 하체 사용이 적습니다. 거리가 늘면 팔로 보상하니 딥에서 10~15° 더 앉아 보세요.") }
            else if k < 100 { fixes.append("무릎이 \(Int(k))°까지 깊게 굽혀져 딥이 깁니다. 릴리스까지 시간이 늘어나 빠른 캐치앤슛에 불리합니다.") }
            else { good.append("무릎 굽힘(\(Int(k))°)이 적정 범위입니다.") }
        }
        if let e = n.elbowRelease {
            if e < 160 { fixes.append("릴리스 때 팔꿈치가 \(Int(e))°로 덜 펴집니다. 팔로스루를 끝까지 가져가세요.") }
            else { good.append("릴리스 때 팔이 끝까지 펴집니다 (\(Int(e))°).") }
        }
        if let e = n.elbowSet {
            if e > 95 { fixes.append("셋포인트 팔꿈치가 \(Int(e))°로 많이 열려 있습니다. 볼이 머리 앞쪽으로 나와 있는지 확인하세요.") }
            else if e < 60 { fixes.append("셋포인트 팔꿈치가 \(Int(e))°로 많이 접혀 있습니다. 볼이 머리 뒤로 넘어가 루프가 생기는지 확인하세요.") }
        }
        if let h = n.releaseHeight, h < 125 {
            fixes.append("릴리스 높이가 코 높이 대비 \(Int(h))%로 낮은 편이라 블록에 취약합니다.")
        }
        if let a = n.armAngle {
            if a < 60 { fixes.append("릴리스 팔 각도가 \(Int(a))°로 낮아 앞으로 미는 슛입니다. 아크가 낮아질 수 있습니다.") }
            else if a > 80 { fixes.append("팔 각도가 \(Int(a))°로 거의 수직이라 아크가 높습니다. 장거리에서 거리 컨트롤에 주의하세요.") }
        }

        var summary = "\(type.ko) 슈터로 판정했습니다 (신뢰도 \(confidence)). \(type.desc)"
        if fixes.isEmpty { summary += " 큰 교정 포인트는 보이지 않습니다. 같은 폼으로 반복했을 때 수치가 얼마나 일정한지(일관성)를 보는 게 다음 단계입니다." }
        else { summary += " 우선 교정할 점은 \(min(fixes.count, 3))가지입니다." }

        return Assessment(type: type, confidence: confidence, rows: rows, general: general,
                          summary: summary, good: good, fixes: fixes)
    }
}
