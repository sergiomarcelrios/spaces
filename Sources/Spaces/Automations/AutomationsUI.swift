import AppKit
import SwiftUI
import UniformTypeIdentifiers
import SpacesCore

/// Which editor sheet is open (also driven from the CLI so tests/screenshots can open them).
final class AutomationUI: ObservableObject {
    static let shared = AutomationUI()
    struct GroupDraft: Identifiable { let id = UUID(); var group: AutomationGroup; var isNew: Bool }
    struct ActionDraft: Identifiable { let id = UUID(); var groupID: String; var action: AutomationAction; var isNew: Bool }
    @Published var groupDraft: GroupDraft?
    @Published var actionDraft: ActionDraft?

    func newGroup(space: String) {
        groupDraft = GroupDraft(group: AutomationGroup(spaceUUID: space, name: "", trigger: .enter), isNew: true)
    }
    func editGroup(_ g: AutomationGroup) { groupDraft = GroupDraft(group: g, isNew: false) }
    func newAction(group: String) {
        actionDraft = ActionDraft(groupID: group, action: AutomationAction(kind: .launchApp, value: ""), isNew: true)
    }
    func editAction(group: String, _ a: AutomationAction) { actionDraft = ActionDraft(groupID: group, action: a, isNew: false) }
    func dismiss() { groupDraft = nil; actionDraft = nil }

    static func registerCommands() {
        let ipc = IPCServer.shared, ui = shared, am = AutomationManager.shared
        ipc.register("ui automation", help: "ui automation <new-group <space>|edit-group <id>|new-action <group>|edit-action <group> <action>|close|state>") { a in
            switch try arg(a, 0, "what") {
            case "new-group":
                guard let s = SpaceManager.shared.resolve(try arg(a, 1, "space")) else { throw IPCServer.CommandError("no such space") }
                ui.newGroup(space: s.uuid)
            case "edit-group":
                guard let g = am.group(try arg(a, 1, "group")) else { throw IPCServer.CommandError("no such group") }
                ui.editGroup(g)
            case "new-action":
                guard let g = am.group(try arg(a, 1, "group")) else { throw IPCServer.CommandError("no such group") }
                ui.newAction(group: g.id)
            case "edit-action":
                guard let g = am.group(try arg(a, 1, "group")), let act = g.actions.first(where: { $0.id == a[safe: 2] }) else {
                    throw IPCServer.CommandError("no such group/action")
                }
                ui.editAction(group: g.id, act)
            case "close": ui.dismiss()
            case "state": break
            default: throw IPCServer.CommandError("unknown")
            }
            let g: Any = ui.groupDraft.map { ["name": $0.group.name, "new": $0.isNew] as [String: Any] } ?? NSNull()
            let act: Any = ui.actionDraft.map { ["kind": $0.action.kind.rawValue, "value": $0.action.value, "new": $0.isNew] as [String: Any] } ?? NSNull()
            return ["group": g, "action": act] as [String: Any]
        }
    }
}

// MARK: Space page section

struct SpaceAutomationsSection: View {
    let uuid: String
    @EnvironmentObject var model: AppModel
    @ObservedObject var ui = AutomationUI.shared
    var body: some View {
        let _ = model.tick
        let am = AutomationManager.shared
        let gs = am.groups(space: uuid)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Automations")
                Spacer()
                Button { ui.newGroup(space: uuid) } label: { Label("Add Group", systemImage: "plus") }.fixedSize()
            }
            if gs.isEmpty {
                Text("Run apps, folders, Shortcuts or scripts when you enter or leave this Space, or from ▶ in the menu bar.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(gs) { g in GroupCard(group: g) }
        }
        .sheet(item: $ui.groupDraft) { d in GroupEditor(draft: d) }
        .sheet(item: $ui.actionDraft) { d in ActionEditor(draft: d) }
    }
}

private struct TriggerBadge: View {
    let trigger: AutomationGroup.Trigger
    var body: some View {
        let (sym, color): (String, Color) = switch trigger {
        case .enter: ("arrow.down.right.circle.fill", .green)
        case .exit: ("arrow.up.left.circle.fill", .orange)
        case .click: ("play.circle.fill", .blue)
        }
        Label(trigger.label, systemImage: sym)
            .font(.caption.weight(.semibold)).foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.14)))
            .fixedSize()
    }
}

private struct GroupCard: View {
    let group: AutomationGroup
    var body: some View {
        let am = AutomationManager.shared, ui = AutomationUI.shared
        let lastRun = am.runs.last { ($0["group"] as? String) == group.id }
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TriggerBadge(trigger: group.trigger)
                VStack(alignment: .leading, spacing: 1) {
                    Text(group.name).fontWeight(.medium).lineLimit(1)
                    if !group.details.isEmpty { Text(group.details).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 4)
                Toggle("", isOn: Binding(get: { group.enabled }, set: { v in am.updateGroup(group.id) { $0.enabled = v } }))
                    .toggleStyle(.switch).controlSize(.mini).labelsHidden().help("Enabled")
                Button { am.run(group, reason: "click") } label: { Image(systemName: "play.fill") }.help("Run now").buttonStyle(.borderless)
                Button { ui.editGroup(group) } label: { Image(systemName: "pencil") }.help("Edit group").buttonStyle(.borderless)
                Button { am.deleteGroup(group.id) } label: { Image(systemName: "trash") }.help("Delete group").buttonStyle(.borderless)
            }
            ForEach(Array(group.actions.enumerated()), id: \.element.id) { i, a in
                HStack(spacing: 6) {
                    Text("\(i + 1).").font(.caption.monospacedDigit()).foregroundStyle(.tertiary).frame(width: 18, alignment: .trailing)
                    Toggle("", isOn: Binding(get: { a.enabled }, set: { v in am.updateAction(group: group.id, a.id) { $0.enabled = v } }))
                        .toggleStyle(.checkbox).labelsHidden()
                    Image(systemName: a.kind.symbol).foregroundStyle(.secondary).frame(width: 16)
                    Text(a.kind == .launchApp ? "\(a.kind.label) · \(AutomationManager.appName(a.value))" : a.summary).lineLimit(1).truncationMode(.middle).foregroundStyle(a.enabled ? .primary : .tertiary)
                    Spacer(minLength: 4)
                    Button { am.updateGroup(group.id) { $0.move(a.id, by: -1) } } label: { Image(systemName: "chevron.up") }
                        .buttonStyle(.borderless).disabled(i == 0)
                    Button { am.updateGroup(group.id) { $0.move(a.id, by: 1) } } label: { Image(systemName: "chevron.down") }
                        .buttonStyle(.borderless).disabled(i == group.actions.count - 1)
                    Button { ui.editAction(group: group.id, a) } label: { Image(systemName: "pencil") }.buttonStyle(.borderless)
                    Button { am.deleteAction(group: group.id, a.id) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                }
                .font(.callout)
            }
            HStack {
                Button { ui.newAction(group: group.id) } label: { Label("Add Action", systemImage: "plus.circle") }
                    .buttonStyle(.borderless).font(.callout)
                Spacer()
                if let r = lastRun {
                    let ok = r["ok"] as? Bool ?? false
                    let when = Date(timeIntervalSince1970: r["started"] as? Double ?? 0)
                    Label("Last run \(when.formatted(date: .omitted, time: .shortened))\(ok ? "" : " — failed")",
                          systemImage: ok ? "checkmark.circle" : "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(ok ? Color.secondary : Color.orange)
                        .help((r["actions"] as? [[String: Any]] ?? []).compactMap { a in
                            let s = a["status"] as? String ?? ""; return s == "ok" ? nil : "\(s): \(a["output"] as? String ?? "")"
                        }.joined(separator: "\n"))
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.08)))
        .opacity(group.enabled ? 1 : 0.6)
    }
}

// MARK: editors

private struct GroupEditor: View {
    let draft: AutomationUI.GroupDraft
    @StateObject private var g: Box<AutomationGroup>
    init(draft: AutomationUI.GroupDraft) { self.draft = draft; _g = StateObject(wrappedValue: Box(draft.group)) }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(draft.isNew ? "New Automation Group" : "Edit Group").font(.headline)
            Form {
                TextField("Name", text: $g.v.name, prompt: Text("Morning setup"))
                TextField("Description", text: $g.v.details, prompt: Text("Optional"))
                Picker("Trigger", selection: $g.v.trigger) {
                    ForEach(AutomationGroup.Trigger.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(Self.explain(g.v.trigger)).font(.caption).foregroundStyle(.secondary)
                Toggle("Enabled", isOn: $g.v.enabled)
            }
            HStack {
                Spacer()
                Button("Cancel") { AutomationUI.shared.dismiss() }.keyboardShortcut(.cancelAction)
                Button(draft.isNew ? "Add Group" : "Save") {
                    var out = g.v
                    if out.name.trimmingCharacters(in: .whitespaces).isEmpty { out.name = "New Group" }
                    AutomationManager.shared.save(out); AutomationUI.shared.dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 420)
    }
    static func explain(_ t: AutomationGroup.Trigger) -> String {
        switch t {
        case .enter: "Runs when you arrive on this Space (after you've stayed 0.3 s, so swiping past doesn't count)."
        case .exit: "Runs when you leave this Space."
        case .click: "Runs from ▶ next to this Space in the menu bar."
        }
    }
}

private struct ActionEditor: View {
    let draft: AutomationUI.ActionDraft
    @StateObject private var a: Box<AutomationAction>
    @StateObject private var shortcuts = Box<[String]>([])
    @StateObject private var result = Box<String>("")
    init(draft: AutomationUI.ActionDraft) { self.draft = draft; _a = StateObject(wrappedValue: Box(draft.action)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(draft.isNew ? "New Action" : "Edit Action").font(.headline)
            Picker("", selection: $a.v.kind) {
                ForEach(AutomationAction.Kind.allCases, id: \.self) { k in Label(k.label, systemImage: k.symbol).tag(k) }
            }
            .pickerStyle(.segmented).labelsHidden()
            Group {
                switch a.v.kind {
                case .launchApp:
                    HStack {
                        TextField("App", text: $a.v.value, prompt: Text("com.apple.Safari, Safari or /Applications/…"))
                        Button("Choose…") { choose(app: true) }
                    }
                    if !a.v.value.isEmpty {
                        Text(AutomationManager.appURL(a.v.value).map { "→ \($0.path)" } ?? "App not found")
                            .font(.caption).foregroundStyle(AutomationManager.appURL(a.v.value) == nil ? Color.orange : Color.secondary)
                    }
                case .openFolder:
                    HStack {
                        TextField("Folder", text: $a.v.value, prompt: Text("~/Projects"))
                        Button("Choose…") { choose(app: false) }
                    }
                case .runShortcut:
                    HStack {
                        TextField("Shortcut", text: $a.v.value, prompt: Text("Shortcut name"))
                        Menu("Shortcuts") {
                            if shortcuts.v.isEmpty { Text("No shortcuts found") }
                            ForEach(shortcuts.v, id: \.self) { n in Button(n) { a.v.value = n } }
                        }
                        .fixedSize()
                    }
                case .runScript:
                    TextEditor(text: $a.v.value)
                        .font(.system(.body, design: .monospaced))
                        .frame(height: 110)
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(0.15)))
                    Text("Runs with /bin/zsh -lc. $SPACES_SPACE_NAME, $SPACES_TRIGGER and $SPACES_GROUP are set.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack {
                Toggle("Enabled", isOn: $a.v.enabled)
                Spacer()
                Text("Timeout")
                TextField("", value: $a.v.timeout, format: .number).frame(width: 50).multilineTextAlignment(.trailing)
                Text("s")
            }
            if !result.v.isEmpty {
                Text(result.v).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(4).textSelection(.enabled)
            }
            HStack {
                Button("Test") {
                    let act = a.v
                    result.v = "Running…"
                    DispatchQueue.global().async {
                        let (s, out) = AutomationManager.execute(act, env: ["SPACES_TRIGGER": "test"])
                        DispatchQueue.main.async { result.v = out.isEmpty ? s : "\(s): \(out)" }
                    }
                }
                Spacer()
                Button("Cancel") { AutomationUI.shared.dismiss() }.keyboardShortcut(.cancelAction)
                Button(draft.isNew ? "Add Action" : "Save") {
                    AutomationManager.shared.saveAction(group: draft.groupID, a.v); AutomationUI.shared.dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(a.v.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20).frame(width: 500)
        .onAppear {
            DispatchQueue.global().async {
                let names = AutomationManager.shortcutNames()
                DispatchQueue.main.async { shortcuts.v = names }
            }
        }
    }

    private func choose(app: Bool) {
        let p = NSOpenPanel()
        p.canChooseFiles = app; p.canChooseDirectories = !app; p.allowsMultipleSelection = false
        if app { p.allowedContentTypes = [.application]; p.directoryURL = URL(fileURLWithPath: "/Applications") }
        guard p.runModal() == .OK, let u = p.url else { return }
        if app { a.v.value = Bundle(url: u)?.bundleIdentifier ?? u.path }
        else { a.v.value = (u.path as NSString).abbreviatingWithTildeInPath }
    }
}

// MARK: Settings → Workspaces

struct WorkspacesSettingsView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let _ = model.tick
        let rows = WorkspaceRow.all()
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Each Space is a workspace: its layout and the apps assigned to it, its automations and its notes. “On enter” arranges the Space when you arrive.")
                    .font(.callout).foregroundStyle(.secondary)
                VStack(spacing: 0) {
                    WorkspaceLine(header: true, space: AnyView(Text("Space")), layout: AnyView(Text("Layout")), apps: AnyView(Text("Apps")),
                                  automations: AnyView(Text("Automations")), notes: AnyView(Text("Notes")), onEnter: AnyView(Text("On enter")),
                                  edit: AnyView(Color.clear))
                    Divider()
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                        row(r).background(i % 2 == 1 ? Color.primary.opacity(0.035) : Color.clear)
                    }
                }
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.02)))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.1)))
            }
            .padding(20)
        }
    }

    private func dim(_ s: String, _ empty: Bool) -> AnyView {
        AnyView(Text(s).lineLimit(1).truncationMode(.tail).foregroundStyle(empty ? .tertiary : .primary).help(s))
    }

    private func row(_ r: WorkspaceRow) -> some View {
        WorkspaceLine(
            header: false,
            space: AnyView(HStack(spacing: 6) {
                SpaceIconView(icon: r.icon == .none ? .symbol("circle.fill") : r.icon, colorHex: r.colorHex, size: 12)
                VStack(alignment: .leading, spacing: 0) {
                    Text(r.name).fontWeight(r.current ? .semibold : .regular).lineLimit(1)
                    Text(r.display).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }),
            layout: dim(r.layoutName, r.layoutName == "—"),
            apps: dim(r.apps.isEmpty ? "—" : r.apps.joined(separator: ", "), r.apps.isEmpty),
            automations: dim(r.automations, r.automations == "—"),
            notes: dim(r.notes == 0 ? "—" : "\(r.notes)", r.notes == 0),
            onEnter: AnyView(Toggle("", isOn: Binding(get: { r.arrangeOnEnter },
                                                      set: { v in SpaceManager.shared.update(r.uuid) { $0.arrangeOnEnter = v } }))
                .labelsHidden().toggleStyle(.checkbox)),
            edit: AnyView(Button { SettingsWindow.show(tab: .spaces, space: r.uuid) } label: { Image(systemName: "chevron.right") }
                .buttonStyle(.borderless).help("Edit this Space")))
    }
}

/// One line of the Workspaces grid (shared by header and rows so the columns line up).
private struct WorkspaceLine: View {
    let header: Bool
    let space: AnyView, layout: AnyView, apps: AnyView, automations: AnyView, notes: AnyView, onEnter: AnyView, edit: AnyView
    var body: some View {
        HStack(spacing: 10) {
            space.frame(minWidth: 110, maxWidth: .infinity, alignment: .leading)
            layout.frame(width: 84, alignment: .leading)
            apps.frame(minWidth: 70, maxWidth: .infinity, alignment: .leading)
            automations.frame(width: 104, alignment: .leading)
            notes.frame(width: 38, alignment: .leading)
            onEnter.frame(width: 56, alignment: .center)
            edit.frame(width: 16)
        }
        .font(header ? .caption.weight(.semibold) : .callout)
        .foregroundStyle(header ? .secondary : .primary)
        .padding(.horizontal, 10).padding(.vertical, header ? 6 : 7)
    }
}
