import SwiftUI
import AVFoundation

final class PlayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

struct VideoLayerView: UIViewRepresentable {
    let player: AVPlayer
    func makeUIView(context: Context) -> PlayerUIView {
        let v = PlayerUIView()
        v.playerLayer.player = player
        v.playerLayer.videoGravity = .resizeAspect
        v.backgroundColor = .black
        return v
    }
    func updateUIView(_ uiView: PlayerUIView, context: Context) {
        if uiView.playerLayer.player !== player { uiView.playerLayer.player = player }
    }
}

func fitSize(_ s: CGSize, in box: CGSize) -> CGSize {
    guard s.width > 0, s.height > 0, box.width > 0, box.height > 0 else { return box }
    let k = min(box.width / s.width, box.height / s.height)
    return CGSize(width: s.width * k, height: s.height * k)
}

func jointAngle(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> Double {
    let v1x = Double(a.x - b.x), v1y = Double(a.y - b.y)
    let v2x = Double(c.x - b.x), v2y = Double(c.y - b.y)
    let l = hypot(v1x, v1y) * hypot(v2x, v2y)
    guard l > 0 else { return 0 }
    return acos(max(-1, min(1, (v1x * v2x + v1y * v2y) / l))) * 180 / Double.pi
}

/// Drawings live in normalized video coordinates, so they stay put when zooming.
struct DrawingLayer: View {
    @ObservedObject var m: PlayerModel
    let tool: Tool
    @State private var draft: DrawShape?

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            Canvas { ctx, sz in
                let all = m.shapes + (draft.map { [$0] } ?? [])
                for s in all { draw(s, ctx: ctx, size: sz) }
                for (i, mk) in m.spinMarks.enumerated() {
                    let c = CGPoint(x: mk.p.x * sz.width, y: mk.p.y * sz.height)
                    let on = mk.frame == m.frame
                    let r: CGFloat = on ? 12 : 7
                    ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)),
                               with: .color(on ? brandGreen : brandGreen.opacity(0.4)), lineWidth: 3)
                    ctx.draw(Text(i == 0 ? "1" : "2").font(.system(size: 13, weight: .bold)).foregroundColor(brandGreen),
                             at: CGPoint(x: c.x + r + 8, y: c.y - r), anchor: .center)
                }
            }
            .contentShape(Rectangle())
            .gesture(drawGesture(size), including: tool == .pan ? .none : .all)
            .allowsHitTesting(tool != .pan)
        }
    }

    private func norm(_ p: CGPoint, _ size: CGSize) -> CGPoint {
        CGPoint(x: min(max(p.x / max(size.width, 1), 0), 1), y: min(max(p.y / max(size.height, 1), 0), 1))
    }

    private func drawGesture(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                let p = norm(v.location, size)
                switch tool {
                case .line:
                    draft = DrawShape(kind: .line, pts: [norm(v.startLocation, size), p])
                case .pen:
                    if draft?.kind == .pen { draft?.pts.append(p) } else { draft = DrawShape(kind: .pen, pts: [p]) }
                default:
                    break
                }
            }
            .onEnded { v in
                let p = norm(v.location, size)
                switch tool {
                case .line, .pen:
                    if let d = draft, d.pts.count > 1 { m.shapes.append(d) }
                    draft = nil
                case .angle:
                    if draft?.kind == .angle { draft?.pts.append(p) } else { draft = DrawShape(kind: .angle, pts: [p]) }
                    if let d = draft, d.pts.count == 3 {
                        m.shapes.append(d)
                        draft = nil
                    }
                case .spin:
                    m.addSpinMark(p)
                case .pan:
                    break
                }
            }
    }

    private func draw(_ s: DrawShape, ctx: GraphicsContext, size: CGSize) {
        let pts = s.pts.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
        guard let first = pts.first else { return }
        var path = Path()
        path.move(to: first)
        for p in pts.dropFirst() { path.addLine(to: p) }
        let color = s.kind == .pen ? brandGreen : brandOrange
        ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        if s.kind != .pen {
            for p in pts {
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)), with: .color(.white))
            }
        }
        if s.kind == .angle, pts.count == 3 {
            let deg = jointAngle(pts[0], pts[1], pts[2])
            let c = CGPoint(x: pts[1].x + 44, y: pts[1].y - 20)
            ctx.fill(Path(roundedRect: CGRect(x: c.x - 34, y: c.y - 13, width: 68, height: 26), cornerRadius: 6), with: .color(.black.opacity(0.75)))
            ctx.draw(Text(String(format: "%.1f°", deg)).font(.system(size: 16, weight: .bold)).foregroundColor(.white), at: c, anchor: .center)
        }
    }
}

struct PaneView: View {
    @ObservedObject var m: PlayerModel
    let tool: Tool
    let active: Bool
    let label: String
    var onActivate: () -> Void
    @State private var startZoom: CGFloat?
    @State private var startPan: CGSize?

    var body: some View {
        GeometryReader { geo in
            let fit = fitSize(m.videoSize, in: geo.size)
            ZStack {
                Color.black
                if m.loaded {
                    ZStack {
                        ZStack {
                            VideoLayerView(player: m.player)
                            SkeletonOverlay(m: m)
                        }
                        .scaleEffect(x: m.flip ? -1 : 1, y: 1)
                        DrawingLayer(m: m, tool: tool)
                    }
                    .frame(width: fit.width * m.zoom, height: fit.height * m.zoom)
                    .offset(m.pan)
                } else if !m.loading {
                    VStack(spacing: 6) {
                        Text("한 프레임씩, 정확하게").font(.title3.bold())
                        Text("위의 버튼으로 영상을 불러오세요").font(.subheadline).foregroundStyle(.secondary)
                        if let e = m.error { Text(e).font(.caption).foregroundStyle(.red) }
                    }
                    .multilineTextAlignment(.center)
                    .padding()
                }
                if m.loading {
                    ProgressView("불러오는 중…").tint(.white).foregroundStyle(.white)
                }
                VStack {
                    HStack {
                        Text(label)
                            .font(.caption)
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
                        Spacer()
                    }
                    Spacer()
                }
                .padding(8)
                .allowsHitTesting(false)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(active ? brandOrange : Color.clear, lineWidth: 2))
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                guard tool == .pan else { return }
                withAnimation(.easeOut(duration: 0.2)) {
                    m.zoom = 1
                    m.pan = .zero
                }
            }
            .simultaneousGesture(TapGesture().onEnded { onActivate() })
            .gesture(zoomPan, including: tool == .pan ? .all : .none)
        }
    }

    private var zoomPan: some Gesture {
        SimultaneousGesture(
            MagnifyGesture()
                .onChanged { v in
                    if startZoom == nil { startZoom = m.zoom }
                    m.zoom = min(10, max(1, (startZoom ?? 1) * v.magnification))
                }
                .onEnded { _ in
                    startZoom = nil
                    if m.zoom <= 1.01 {
                        m.zoom = 1
                        m.pan = .zero
                    }
                },
            DragGesture(minimumDistance: 4)
                .onChanged { v in
                    guard m.zoom > 1 else { return }
                    if startPan == nil { startPan = m.pan }
                    let s = startPan ?? .zero
                    m.pan = CGSize(width: s.width + v.translation.width, height: s.height + v.translation.height)
                }
                .onEnded { _ in startPan = nil }
        )
    }
}

struct JogView: View {
    var onStep: (Int) -> Void
    @State private var acc: CGFloat = 0
    @State private var last: CGFloat = 0

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.06))
            HStack(spacing: 10) {
                ForEach(0..<60, id: \.self) { _ in
                    Rectangle().fill(Color.white.opacity(0.14)).frame(width: 2)
                }
            }
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .clipped()
            Rectangle().fill(brandOrange).frame(width: 3).padding(.vertical, 6)
            Text("◀  드래그해서 프레임 이동  ▶")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .background(Color.black.opacity(0.5), in: Capsule())
        }
        .frame(height: 52)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { v in
                    let dx = v.translation.width - last
                    last = v.translation.width
                    acc += dx
                    let n = Int(acc / 10)
                    if n != 0 {
                        acc -= CGFloat(n) * 10
                        onStep(n)
                    }
                }
                .onEnded { _ in
                    last = 0
                    acc = 0
                }
        )
    }
}

/// Press = one step; hold = repeat.
struct RepeatButton: View {
    let title: String
    let action: () -> Void
    @State private var timer: Timer?

    var body: some View {
        Text(title)
            .font(.system(size: 17, weight: .bold, design: .rounded))
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
            .onLongPressGesture(minimumDuration: 0.35, perform: {}, onPressingChanged: { pressing in
                if pressing {
                    action()
                    timer?.invalidate()
                    timer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { _ in
                        timer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { _ in action() }
                    }
                } else {
                    timer?.invalidate()
                    timer = nil
                }
            })
    }
}
