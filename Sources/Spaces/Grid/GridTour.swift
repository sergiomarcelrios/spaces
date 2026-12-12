import AppKit
import SwiftUI
import SpacesCore

/// First-run spotlight tour over the grid: dims everything except one target per step and explains it.
/// Shown the first time the grid opens (`gridTourDone`), from onboarding, or from Settings → Windows.
/// Keys: Return / → / Space next, ← back, Esc ends the tour (the grid stays open). Clicks hit-test the card buttons.
struct GridTourStep {
    let id: String, title: String, text: String
    let target: (GridModel) -> CGRect
}

extension GridModel {
    static let tourSteps: [GridTourStep] = [
        .init(id: "cells", title: "Drop windows into cells",
              text: "Drag any window onto a cell to place it. While dragging, press 1–9 to send it to that cell. Hold Shift when dropping on a taken cell to swap.",
              target: { $0.cells.first?.rect ?? $0.area }),
        .init(id: "numbers", title: "Pick a window by name",
              text: "Turn on “Pick windows” in the toolbar, then click a cell's number to choose a window from a list — type to filter, Return to place.",
              target: { m in m.cells.first.map { GridGeometry.circle($0.rect) } ?? m.area }),
        .init(id: "mode", title: "Place and Edit",
              text: "Press ⌘ to switch modes. In Edit, click a cell to split it (Shift = the other way), drag the dividers to resize, × removes a cell.",
              target: { $0.buttonRect("mode-place").union($0.buttonRect("mode-edit")) }),
        .init(id: "arrange", title: "Smart arrange  ⌘↩",
              text: "Puts every window on this screen into its best cell. It learns from where you place windows, and pressing again cycles alternatives.",
              target: { $0.buttonRect("arrange") }),
        .init(id: "layouts", title: "Layouts",
              text: "Save this grid as a layout or pick a saved one. Each Space remembers its own layout.",
              target: { $0.buttonRect("save").union($0.buttonRect("layouts")) }),
    ]

    func buttonRect(_ id: String) -> CGRect { buttons.first { $0.id == id }?.rect ?? toolbar }

    static let tourCardSize = CGSize(width: 400, height: 178)
    var tourStep: GridTourStep? { tour.flatMap { Self.tourSteps.indices.contains($0) ? Self.tourSteps[$0] : nil } }
    var tourHole: CGRect { tourStep.map { $0.target(self).insetBy(dx: -10, dy: -10) } ?? .null }
    var tourCard: CGRect {
        let h = tourHole, s = Self.tourCardSize
        guard !h.isNull else { return .null }
        let x = min(max(h.midX - s.width / 2, frame.minX + 8), frame.maxX - s.width - 8)
        if h.maxY + 16 + s.height <= frame.maxY - 8 { return CGRect(x: x, y: h.maxY + 16, width: s.width, height: s.height) }   // below
        if h.minY - 16 - s.height >= frame.minY + 8 { return CGRect(x: x, y: h.minY - 16 - s.height, width: s.width, height: s.height) }   // above
        // a big target (a whole cell): card in its middle
        let y = min(h.midY + 40, h.maxY - s.height - 12)   // just under the cell's number badge
        return CGRect(x: x, y: y, width: s.width, height: s.height)
    }
    var tourNext: CGRect { let c = tourCard; return CGRect(x: c.maxX - 16 - 96, y: c.maxY - 14 - 30, width: 96, height: 30) }
    var tourBack: CGRect { let n = tourNext; return CGRect(x: n.minX - 8 - 76, y: n.minY, width: 76, height: 30) }
    var tourSkip: CGRect { let c = tourCard; return CGRect(x: c.minX + 12, y: c.maxY - 14 - 30, width: 96, height: 30) }
}

extension GridController {
    func startTour() {
        if !isOpen { open() }
        model.mode = .place; model.menuOpen = false; model.pickerCell = nil
        model.tour = 0
        Log.info("grid: tour start")
    }

    func tourAdvance(_ by: Int) {
        guard let t = model.tour else { return }
        let n = t + by
        if n < 0 { return }
        if n >= GridModel.tourSteps.count { endTour(completed: true) } else { model.tour = n }
    }

    func endTour(completed: Bool) {
        guard model.tour != nil else { return }
        model.tour = nil
        var s = Settings.current; s.gridTourDone = true; Settings.current = s
        Log.info("grid: tour \(completed ? "finished" : "skipped")")
    }

    /// Event-tap handling while the tour shows. nil = not handled by the tour.
    func tourHandle(_ type: CGEventType, _ e: CGEvent) -> Bool? {
        guard model.tour != nil else { return nil }
        let p = e.location, m = model
        switch type {
        case .keyDown:
            switch Int(e.getIntegerValueField(.keyboardEventKeycode)) {
            case 36, 76, 124, 49: tourAdvance(1)
            case 123: tourAdvance(-1)
            case 53: endTour(completed: false)
            default: break
            }
            return true
        case .keyUp: return true
        case .leftMouseDown:
            if m.tourNext.contains(p) { tourAdvance(1) }
            else if m.tourBack.contains(p), (m.tour ?? 0) > 0 { tourAdvance(-1) }
            else if m.tourSkip.contains(p) { endTour(completed: false) }
            return m.frame.contains(p)
        case .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp:
            return m.frame.contains(p)
        default: return nil
        }
    }

    func tourState() -> [String: Any] {
        let r = { (x: CGRect) -> Any in x.isNull ? NSNull() : ["x": x.minX, "y": x.minY, "w": x.width, "h": x.height] }
        return ["active": model.tour != nil, "step": model.tour ?? -1, "id": model.tourStep?.id ?? "",
                "count": GridModel.tourSteps.count, "done": Settings.current.gridTourDone,
                "hole": r(model.tourHole), "card": r(model.tourCard), "next": r(model.tourNext),
                "back": r(model.tourBack), "skip": r(model.tourSkip)]
    }

    func registerTourCommands() {
        IPCServer.shared.register("grid tour", help: "grid tour [start|next|back|skip|state|reset] — grid spotlight tour") { a in
            switch a.first ?? "state" {
            case "start": self.startTour()
            case "next": self.tourAdvance(1)
            case "back": self.tourAdvance(-1)
            case "skip": self.endTour(completed: false)
            case "reset": var s = Settings.current; s.gridTourDone = false; Settings.current = s
            default: break
            }
            return self.tourState()
        }
    }
}

struct GridTourOverlay: View {
    @ObservedObject var m: GridModel
    func local(_ r: CGRect) -> CGRect { r.offsetBy(dx: -m.frame.minX, dy: -m.frame.minY) }

    var body: some View {
        if let t = m.tour, let step = m.tourStep {
            let hole = local(m.tourHole), card = local(m.tourCard), full = CGRect(origin: .zero, size: m.frame.size)
            let next = local(m.tourNext), back = local(m.tourBack), skip = local(m.tourSkip)
            let last = t == GridModel.tourSteps.count - 1
            ZStack(alignment: .topLeading) {
                Path { p in p.addRect(full); p.addRoundedRect(in: hole, cornerSize: CGSize(width: 14, height: 14)) }
                    .fill(Color.black.opacity(0.62), style: FillStyle(eoFill: true))
                RoundedRectangle(cornerRadius: 14).strokeBorder(Color.white.opacity(0.9), lineWidth: 2)
                    .frame(width: hole.width, height: hole.height).offset(x: hole.minX, y: hole.minY)
                    .shadow(color: .white.opacity(0.5), radius: 8)
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(t + 1) of \(GridModel.tourSteps.count)").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    Text(step.title).font(.system(size: 17, weight: .bold))
                    Text(step.text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(16)
                .frame(width: card.width, height: card.height, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 14).fill(.regularMaterial))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.15)))
                .offset(x: card.minX, y: card.minY)
                tourButton("Skip tour", prominent: false).frame(width: skip.width, height: skip.height).offset(x: skip.minX, y: skip.minY)
                if t > 0 { tourButton("Back", prominent: false).frame(width: back.width, height: back.height).offset(x: back.minX, y: back.minY) }
                tourButton(last ? "Done" : "Next", prominent: true).frame(width: next.width, height: next.height).offset(x: next.minX, y: next.minY)
            }
            .frame(width: m.frame.width, height: m.frame.height, alignment: .topLeading)
        }
    }

    func tourButton(_ title: String, prominent: Bool) -> some View {
        Text(title).font(.system(size: 13, weight: prominent ? .semibold : .regular))
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 7).fill(prominent ? Color.accentColor : Color.primary.opacity(0.08)))
    }
}
