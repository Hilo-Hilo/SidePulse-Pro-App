import SwiftUI

/// The first window and the setup sheet in Settings use the same, reversible comparison.
struct CalibrationSetup: View {
    private enum Step: Int {
        case welcome = 1
        case compare, review

        var title: String {
            switch self {
            case .welcome: "Calibrate your lights"
            case .compare: "Choose the closest lights"
            case .review: "Check your colors"
            }
        }
    }

    @ObservedObject var model: PanelModel
    let finish: () -> Void
    @State private var step = Step.welcome
    @State private var draft: GuidedCalibration?
    @State private var full = true
    @State private var busy = false
    @State private var pending: (session: GuidedCalibration, task: Task<Void, Never>)?
    @State private var problem: String?

    private var data: Dashboard { model.dashboard }
    private var statusTargets: [Int] {
        CalibrationPalette.targets(recipes: data.recipes, full: false)
    }
    private var targets: [Int] {
        draft?.targets ?? CalibrationPalette.targets(recipes: data.recipes, full: full)
    }
    private var illustration: [Int] {
        guard let draft else { return targets }
        if step == .review { return draft.targets }
        return Array(repeating: draft.left, count: 4) + Array(repeating: draft.right, count: 4)
    }
    private var blocker: String? {
        if !data.reported { return "Checking for your SidePulse Pro…" }
        if let message = data.problem { return message }
        if data.card == nil { return "Insert one SidePulse Pro to start." }
        if data.quietNow { return "Dark hours are active. Try again when they end." }
        if data.mode == .off || data.mode == .external {
            return "Select Agents or Battery in the main window, then reopen setup in Settings."
        }
        if let manual = data.manual, manual.guideID != draft?.id || manual.guideID == nil {
            return "A manual light is active. Finish it before you start calibration."
        }
        if data.level == 0 { return "Increase the brightness before you start." }
        return nil
    }

    private var instruction: String {
        switch step {
        case .welcome:
            "Colors can look different on your card and your screen. Match two colors at a time in your usual lighting. Check the result before you save."
        case .compare:
            (draft?.pair == 0 ? "Count from the white end of your card." : "Keep counting from the same end.")
                + " For each swatch, choose the closest light on the card. Lights 1 and 5 keep your current colors."
        case .review:
            "Each swatch now corresponds to one light, starting at the white end. If a color looks off, go back to adjust it. You can fine-tune any color later with the wheel."
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            SetupIllustration(
                step: step.rawValue, colors: illustration, left: draft?.leftIndex, right: draft?.rightIndex
            )
            .frame(height: 176)
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(step.title).font(.system(size: 25, weight: .semibold)).accessibilityAddTraits(
                        .isHeader)
                    Spacer()
                    if step == .compare, let draft {
                        Text("Pair \(draft.pair + 1) of \(draft.pairCount)")
                            .font(.headline.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                Text(instruction).font(.system(size: 14)).lineSpacing(2)
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                Spacer(minLength: 8)
                if step == .welcome {
                    connection
                } else if step == .review {
                    review
                } else if let draft {
                    HStack(spacing: 18) {
                        choices(target: draft.left, indices: 0..<4, selected: draft.leftIndex)
                        choices(target: draft.right, indices: 4..<8, selected: draft.rightIndex)
                    }
                }
                Spacer(minLength: 8)
                HStack(spacing: 10) {
                    if step != .welcome {
                        if let issue = blocker {
                            Text(issue).foregroundStyle(.secondary).lineLimit(2)
                        } else if let light = data.manual, light.guideID == draft?.id {
                            Text("Test ends at \(light.deadline.formatted(date: .omitted, time: .standard))")
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Test finished").foregroundStyle(.secondary)
                        }
                        Spacer()
                        if blocker == nil {
                            Button("Show again") { run(step == .compare ? .compare : .preview) }
                                .buttonStyle(.link)
                        } else {
                            Button("Check again") { model.refresh() }.buttonStyle(.link)
                        }
                    } else {
                        if data.connected && statusTargets.count < 8 {
                            Picker("Colors", selection: $full) {
                                Text("Agent colors (\(statusTargets.count))").tag(false)
                                Text("All 8 colors").tag(true)
                            }.pickerStyle(.segmented).fixedSize()
                        }
                        Spacer()
                        Link("SidePulse setup guide", destination: URL(string: "https://sidepulse.io/setup")!)
                    }
                }.font(.callout)
            }
            .padding(.horizontal, 36).padding(.top, 23).padding(.bottom, 18)
            Divider()
            footer
        }
        .frame(width: 744)
        .frame(minHeight: 506, idealHeight: 506, maxHeight: 538)
        .background(Color(nsColor: .windowBackgroundColor))
        .disabled(busy)
        .interactiveDismissDisabled()
        .onDisappear {
            // The first write can still be in flight before we have a draft to display.
            // Wait for it, then cancel only the light owned by this guide.
            if let session = pending?.session ?? draft {
                let write = pending?.task
                Task {
                    await write?.value
                    try? await model.runGuide(session, .cancel)
                }
            }
        }
        .alert(
            "Calibration paused",
            isPresented: Binding(
                get: { problem != nil }, set: { if !$0 { problem = nil } }
            )
        ) {
            Button("OK", role: .cancel) {
                if step != .welcome && draft == nil { finish() }
            }
        } message: {
            Text(problem ?? "")
        }
    }

    private var connection: some View {
        HStack(spacing: 13) {
            Image(systemName: blocker == nil ? "checkmark.circle.fill" : "sdcard")
                .font(.system(size: 22))
                .foregroundStyle(blocker == nil ? Color.green : Color.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(data.connected ? "SidePulse Pro connected" : "Connect SidePulse Pro").fontWeight(.semibold)
                Text(
                    blocker
                        ?? "\(targets.count / 2) pairs at \(data.level)% brightness. Each test lasts up to 90 seconds."
                )
                .font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            if blocker != nil {
                Button("Check again") { model.refresh() }.disabled(!data.reported)
            }
        }
        .padding(.horizontal, 16).frame(height: 74).panelBackground()
    }

    private var review: some View {
        HStack(spacing: 0) {
            ForEach(Array(targets.enumerated()), id: \.offset) { index, target in
                VStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 6).fill(Color(rgb: target)).frame(width: 38, height: 26)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.black.opacity(0.18)))
                    Text(CalibrationPalette.name(target)).font(.caption).lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Light \(index + 1), \(CalibrationPalette.name(target))")
            }
        }.padding(.vertical, 12).panelBackground()
    }

    private func choices(target: Int, indices: Range<Int>, selected: Int?) -> some View {
        let name = CalibrationPalette.name(target)
        return HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 7).fill(Color(rgb: target)).frame(width: 31, height: 34)
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(.black.opacity(0.15)))
            Text(name).fontWeight(.medium).lineLimit(1).minimumScaleFactor(0.85)
            Spacer()
            ForEach(indices, id: \.self) { index in
                Button {
                    draft?.select(index)
                } label: {
                    Text("\(index + 1)").font(.system(size: 14, weight: .semibold, design: .rounded))
                        .frame(width: 36, height: 36)
                        .background(
                            selected == index ? Color.accentColor : Color.primary.opacity(0.07),
                            in: RoundedRectangle(cornerRadius: 9)
                        )
                        .foregroundStyle(selected == index ? Color.white : Color.primary)
                        .overlay(
                            RoundedRectangle(cornerRadius: 9)
                                .stroke(selected == index ? Color.primary.opacity(0.28) : .clear, lineWidth: 2)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(name) light \(index + 1)")
                .accessibilityAddTraits(selected == index ? .isSelected : [])
            }
        }.padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 68).panelBackground()
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button(step == .welcome ? "Set Up Later" : "Cancel") { leave() }
                .keyboardShortcut(.cancelAction).buttonStyle(.plain).foregroundStyle(.secondary)
            Spacer()
            if busy { ProgressView().controlSize(.small) }
            if step == .compare {
                Button("Keep Current Pair") { advance(keep: true) }
                    .disabled(blocker != nil)
            }
            if step == .review || (draft?.pair ?? 0) > 0 {
                Button("Back") {
                    var previous = draft
                    if step == .compare { previous?.back() }
                    run(.compare, using: previous)
                }.disabled(blocker != nil)
            }
            Button(primaryTitle) {
                switch step {
                case .welcome: run(.compare)
                case .compare: advance()
                case .review: run(.save)
                }
            }
            .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            .disabled(blocker != nil || (step == .compare && draft?.pairComplete != true))
        }
        .controlSize(.large).padding(.horizontal, 36).frame(height: 70)
    }

    private var primaryTitle: String {
        switch step {
        case .welcome: "Show Test Lights"
        case .compare: draft?.lastPair == true ? "Preview Colors" : "Next Pair"
        case .review: "Save & Finish"
        }
    }

    private func advance(keep: Bool = false) {
        guard var next = draft else { return }
        if keep { next.keepPair() }
        guard next.pairComplete else { return }
        if next.lastPair {
            run(.preview, using: next)
        } else {
            next.forward()
            run(.compare, using: next)
        }
    }

    private func run(_ operation: GuidedCalibration.Operation, using candidate: GuidedCalibration? = nil) {
        guard !busy, let card = data.card else { return }
        let session =
            candidate ?? draft
            ?? GuidedCalibration(
                card: card, matches: data.matches,
                recipes: data.recipes, full: full)
        busy = true
        let task = Task {
            defer {
                pending = nil
                busy = false
            }
            do {
                try await model.runGuide(session, operation)
                if operation == .save {
                    pending = nil
                    draft = nil
                    finish()
                } else {
                    draft = session
                    step = operation == .compare ? .compare : .review
                }
            } catch {
                problem = error.localizedDescription
                model.refresh()
            }
        }
        pending = (session, task)
    }

    private func leave() {
        guard !busy else { return }
        guard let session = draft else {
            finish()
            return
        }
        draft = nil
        busy = true
        Task {
            do {
                try await model.runGuide(session, .cancel)
            } catch {
                problem = "The test will stop automatically. \(error.localizedDescription)"
                busy = false
                return
            }
            busy = false
            finish()
        }
    }
}

/// A static diagram. The card handles the test duration. No redraw loop is needed.
private struct SetupIllustration: View {
    let step: Int
    let colors: [Int]
    let left: Int?
    let right: Int?

    private func color(_ index: Int) -> Color {
        if step == 1 {
            let spectrum = [0xA29AFF, 0x82A8FF, 0x49C1FF, 0x32DEFA, 0x45F4DE, 0x6CF3C3, 0x99F3AC, 0xCDF593]
            return Color(rgb: spectrum[index])
        }
        return colors.indices.contains(index) ? Color(rgb: colors[index]) : Color(rgb: 0x182433)
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(rgb: 0x10192A), Color(rgb: 0x142A3B), Color(rgb: 0x101D2C)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(
                colors: [Color.cyan.opacity(0.12), .clear], center: .center, startRadius: 3, endRadius: 270)
            VStack(spacing: 0) {
                HStack(spacing: 7) {
                    Image(systemName: "sdcard").font(.system(size: 14, weight: .medium))
                    Text("SidePulse Pro").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text("Step \(step) of 3").font(.callout.monospacedDigit())
                    HStack(spacing: 5) {
                        ForEach(1...3, id: \.self) { n in
                            Capsule().fill(n <= step ? Color(rgb: 0x7AEBE0) : .white.opacity(0.22))
                                .frame(width: 20, height: 4)
                        }
                    }.accessibilityHidden(true)
                }.foregroundStyle(.white.opacity(0.85))
                Spacer()
                HStack(spacing: 18) {
                    ForEach(0..<8, id: \.self) { i in
                        let ink = color(i)
                        RoundedRectangle(cornerRadius: 5)
                            .fill(
                                LinearGradient(
                                    colors: [ink, ink.opacity(0.78)],
                                    startPoint: .top, endPoint: .bottom)
                            )
                            .frame(width: 24, height: 35)
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(.white.opacity(0.4)))
                            .shadow(color: ink.opacity(0.66), radius: 7)
                            .shadow(color: ink.opacity(0.38), radius: 18)
                    }
                }
                .padding(.horizontal, 22).padding(.vertical, 15)
                .background(RoundedRectangle(cornerRadius: 18).fill(Color(rgb: 0x070F18)))
                .overlay(
                    RoundedRectangle(cornerRadius: 18).stroke(
                        LinearGradient(
                            colors: [.white.opacity(0.35), .white.opacity(0.06), .white.opacity(0.18)],
                            startPoint: .top, endPoint: .bottom))
                )
                .shadow(color: .black.opacity(0.33), radius: 13, y: 7)
                .accessibilityHidden(true)
                if step > 1 {
                    HStack(spacing: 18) {
                        ForEach(0..<8, id: \.self) { index in
                            let chosen = step == 2 && (left == index || right == index)
                            Text(colors.indices.contains(index) ? "\(index + 1)" : "").font(
                                .system(size: 12, weight: .semibold, design: .rounded)
                            )
                            .foregroundStyle(chosen ? Color.black : .white.opacity(0.78))
                            .frame(width: 24, height: 21)
                            .background(Capsule().fill(chosen ? Color.white : .clear))
                        }
                    }.padding(.top, 8).accessibilityHidden(true)
                }
                Spacer()
            }
            .padding(.horizontal, 36).padding(.top, 31).padding(.bottom, 8)
        }
    }
}
