import SwiftUI
import UIKit
import CoreText

@main
struct BalladiatorTimerApp: App {
    var body: some Scene {
        WindowGroup {
            TimerView().preferredColorScheme(.dark)
        }
    }
}

/// Wall-clock based stopwatch: survives backgrounding and app restarts.
final class TimerStore: ObservableObject {
    @Published var running = false
    @Published var hourAlert = true
    private(set) var startDate: Date?
    private(set) var accumulated: TimeInterval = 0
    var lastHour = 0
    private let d = UserDefaults.standard

    init() {
        running = d.bool(forKey: "run")
        hourAlert = d.object(forKey: "hourAlert") == nil ? true : d.bool(forKey: "hourAlert")
        accumulated = d.double(forKey: "acc")
        lastHour = d.integer(forKey: "lastHour")
        let s = d.double(forKey: "start")
        startDate = s > 0 ? Date(timeIntervalSince1970: s) : nil
        if running && startDate == nil { running = false }
    }

    func save() {
        d.set(running, forKey: "run")
        d.set(hourAlert, forKey: "hourAlert")
        d.set(accumulated, forKey: "acc")
        d.set(lastHour, forKey: "lastHour")
        d.set(startDate?.timeIntervalSince1970 ?? 0, forKey: "start")
    }

    func elapsed(at now: Date) -> TimeInterval {
        accumulated + (running ? max(0, now.timeIntervalSince(startDate ?? now)) : 0)
    }

    func toggle() {
        if running {
            accumulated = elapsed(at: Date())
            running = false
            startDate = nil
        } else {
            startDate = Date()
            running = true
            lastHour = Int(accumulated / 3600)
        }
        save()
    }

    func reset() {
        running = false
        accumulated = 0
        startDate = nil
        lastHour = 0
        save()
    }

    func toggleHourAlert() {
        hourAlert.toggle()
        save()
    }
}

/// Condensed semibold system font with fixed-width digits, so numbers never shift sideways.
func clockFont(_ size: CGFloat) -> UIFont {
    let base = UIFont.systemFont(ofSize: size, weight: .semibold, width: .condensed)
    let desc = base.fontDescriptor.addingAttributes([
        .featureSettings: [[
            UIFontDescriptor.FeatureKey.type: kNumberSpacingType,
            UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector,
        ]]
    ])
    return UIFont(descriptor: desc, size: size)
}

func timeString(_ t: TimeInterval) -> String {
    let s = Int(t)
    return String(format: "%02d:%02d", s / 60, s % 60)
}

struct TimerView: View {
    @StateObject private var store = TimerStore()
    @State private var now = Date()
    @State private var showControls = true
    @State private var hideWork: DispatchWorkItem?
    @State private var flashUntil: Date?
    @State private var hourLabel = ""
    @State private var confirmReset = false
    @Environment(\.scenePhase) private var phase

    private let tick = Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()
    private let logo = UIImage(named: "logo")

    private var flashing: Bool { (flashUntil ?? .distantPast) > now }

    var body: some View {
        GeometryReader { geo in
            let el = store.elapsed(at: now)
            ZStack {
                (flashing && Int(now.timeIntervalSinceReferenceDate) % 2 == 0 ? Color(red: 1, green: 0.23, blue: 0.19) : Color.black)
                    .ignoresSafeArea()
                clock(el: el, size: geo.size)
                topLabel(el: el)
                controls(el: el)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .onTapGesture {
                if flashing { flashUntil = nil }
                poke()
            }
        }
        .ignoresSafeArea()
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onReceive(tick) { t in
            now = t
            checkHour()
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            poke()
        }
        .onChange(of: phase) { _, p in
            if p == .active {
                UIApplication.shared.isIdleTimerDisabled = true
                now = Date()
            }
        }
        .alert("타이머를 00:00으로 리셋할까요?", isPresented: $confirmReset) {
            Button("취소", role: .cancel) {}
            Button("리셋", role: .destructive) {
                store.reset()
                flashUntil = nil
                poke()
            }
        }
    }

    // MARK: clock + logo

    @ViewBuilder
    private func clock(el: TimeInterval, size: CGSize) -> some View {
        let text = timeString(el)
        let f100 = clockFont(100)
        let w100 = (text as NSString).size(withAttributes: [.font: f100]).width
        let fs = max(20, min(size.width * 0.97 / w100 * 100, size.height * 0.92 / f100.lineHeight * 100))
        let f = clockFont(fs)
        let cap = f.capHeight
        let k = max(1, min(1.3, size.height * 0.70 / cap))
        // centre of the digit ink relative to the centre of the text line box
        let boxH = f.ascender - f.descender
        let delta = (f.ascender - cap / 2) - boxH / 2
        let logoH = min(44, max(22, size.height * 0.046))
        let gap = max(14, size.height * 0.025)

        ZStack {
            Text(text)
                .font(Font(f as CTFont))
                .foregroundColor(.white)
                .lineLimit(1)
                .fixedSize()
                .scaleEffect(x: 1, y: k)
                .offset(y: -delta * k)
            if let logo {
                Image(uiImage: logo)
                    .resizable()
                    .scaledToFit()
                    .frame(height: logoH)
                    .offset(y: -(cap * k / 2) - gap - logoH / 2)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: size.width, height: size.height)
    }

    // MARK: status text

    private func topLabel(el: TimeInterval) -> some View {
        let text: String
        if flashing { text = hourLabel }
        else if store.running { text = "" }
        else { text = el > 0 ? "일시정지됨" : "시작을 누르세요" }
        return VStack {
            Text(text)
                .font(.system(size: flashing ? 22 : 15, weight: flashing ? .semibold : .regular))
                .foregroundColor(flashing ? .white : Color(white: 0.55))
                .padding(.top, 14)
            Spacer()
        }
        .opacity(showControls || flashing ? 1 : 0)
        .allowsHitTesting(false)
    }

    // MARK: buttons

    private func controls(el: TimeInterval) -> some View {
        VStack {
            Spacer()
            HStack(spacing: 14) {
                Button(store.running ? "일시정지" : (el > 0 ? "계속" : "시작")) {
                    store.toggle()
                    now = Date()
                    poke()
                }
                .buttonStyle(Pill(primary: !store.running))
                .frame(minWidth: 150)

                Button("리셋") { confirmReset = true }
                    .buttonStyle(Pill(primary: false))

                Button {
                    store.toggleHourAlert()
                    poke()
                } label: {
                    HStack(spacing: 6) {
                        if store.hourAlert { Circle().fill(Color(red: 1, green: 0.23, blue: 0.19)).frame(width: 8, height: 8) }
                        Text("매시간 알림")
                    }
                }
                .buttonStyle(Pill(primary: false, outlined: store.hourAlert))
            }
            .padding(.bottom, 22)
        }
        .opacity(showControls ? 1 : 0)
        .allowsHitTesting(showControls)
        .animation(.easeOut(duration: 0.5), value: showControls)
    }

    // MARK: behaviour

    private func poke() {
        showControls = true
        hideWork?.cancel()
        guard store.running else { return }
        let w = DispatchWorkItem { showControls = false }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: w)
    }

    private func checkHour() {
        guard store.running else { return }
        let h = Int(store.elapsed(at: now) / 3600)
        if h > store.lastHour {
            store.lastHour = h
            store.save()
            if store.hourAlert {
                hourLabel = "\(h)시간 경과"
                flashUntil = now.addingTimeInterval(10)
            }
        }
    }
}

struct Pill: ButtonStyle {
    var primary: Bool
    var outlined = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 18, weight: .semibold))
            .foregroundColor(primary ? .black : .white)
            .padding(.horizontal, 26)
            .frame(minHeight: 56)
            .frame(maxWidth: primary ? 180 : nil)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(primary ? Color.white : Color(white: configuration.isPressed ? 0.15 : 0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(outlined ? Color.white : Color(white: 0.15), lineWidth: 1)
            )
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}
