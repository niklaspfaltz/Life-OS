import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations
import SwiftUI
import UIKit

/// Settings → Claude → Claude apps → Automatic routine. Life OS cannot start Claude, but the
/// user's Claude can run on its own as scheduled tasks in their Claude account. Here the user
/// picks the times and steps and copies the message that sets the tasks up in Claude.
struct ClaudeRoutineView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @State private var copied: String?

    var body: some View {
        let routine = app.preferences.claudeRoutine
        let message = routine.setupMessage(timeZone: .current)
        Form {
            Section {
                Text("Life OS cannot start Claude by itself, but your Claude can check in on its own, as scheduled tasks in your Claude account. They run in the cloud, also while your phone is off. Each run leaves its work here for you to check.")
                    .font(StandardFont.footnote)
                    .foregroundStyle(StandardColor.textSecondary)
            }

            ForEach(ClaudeRoutine.Run.allCases) { run in
                Section {
                    MinutesTimePicker(title: "Time", minutes: minutesBinding(run))
                        .accessibilityIdentifier("claude.routine.\(run.rawValue).time")
                    ForEach(ClaudeRoutine.Step.allCases.filter { $0.runs.contains(run) }) { step in
                        stepToggle(step, in: run, routine: routine)
                    }
                } header: {
                    Text(run.title).sectionText()
                }
            }

            Section {
                Button {
                    if let message { copy(message, as: "setup", remember: true) }
                } label: {
                    Label(copied == "setup" ? "Copied" : "Copy message for Claude", systemImage: "doc.on.doc")
                }
                .disabled(message == nil)
                .accessibilityIdentifier("claude.routine.copy")
                if let url = URL(string: "https://claude.ai/new") {
                    Button {
                        openURL(url)
                    } label: {
                        Label("Open Claude", systemImage: "arrow.up.forward.app")
                    }
                }
                if let message {
                    NavigationLink("Show the message") { ClaudeRoutineMessageView(text: message) }
                }
            } header: {
                Text("Set it up in Claude").sectionText()
            } footer: {
                Text(setupFooter(routine, hasMessage: message != nil)).sectionText()
            }

            if message != nil {
                Section {
                    ForEach(routine.runs) { run in
                        Button(copied == run.rawValue ? "Copied" : "Copy the \(run.title.lowercased()) instructions") {
                            copy(routine.instructions(for: run), as: run.rawValue, remember: false)
                        }
                    }
                } header: {
                    Text("Or by hand").sectionText()
                } footer: {
                    Text("In Claude, open Scheduled, then New task and Set up manually. Paste the instructions, choose Daily and the time.")
                        .sectionText()
                }
            }
        }
        .scrollContentBackground(.hidden)
        .standardScreen()
        .navigationTitle("Automatic routine")
    }

    private func stepToggle(_ step: ClaudeRoutine.Step, in run: ClaudeRoutine.Run, routine: ClaudeRoutine) -> some View {
        Toggle(isOn: stepBinding(step, run)) {
            VStack(alignment: .leading, spacing: 2) {
                Text(step.title)
                Text(step.detail)
                    .font(StandardFont.caption)
                    .foregroundStyle(StandardColor.textSecondary)
                let missing = routine.missingAccess(for: step, permissions: app.preferences.claudePermissions)
                if routine.contains(step, in: run), !missing.isEmpty {
                    Text("Needs \(missing.map(\.title).joined(separator: " and ")) set to Read & write in Settings → Claude.")
                        .font(StandardFont.caption)
                        .foregroundStyle(StandardColor.warning)
                }
            }
        }
        .accessibilityIdentifier("claude.routine.\(run.rawValue).\(step.rawValue)")
    }

    private func setupFooter(_ routine: ClaudeRoutine, hasMessage: Bool) -> String {
        guard hasMessage else { return "Turn on at least one step." }
        var text = ""
        if let copiedAt = routine.copiedAt, routine.copiedMessage != nil {
            text = routine.copiedMessageIsCurrent(timeZone: .current)
                ? "Copied on \(copiedAt.formatted(date: .abbreviated, time: .shortened)). "
                : "Changed since you copied it: copy the message again and ask Claude to change the tasks. "
        }
        return text + "Copy the message, start a new chat in Claude, paste it and send it. Check the tasks Claude suggests, then tap Schedule. "
            + "Scheduled tasks need a paid Claude plan and Life OS added to Claude. Let Claude use the Life OS tools without asking: "
            + "a tool set to “Always ask” makes a run wait or leave that step out."
    }

    private func copy(_ text: String, as id: String, remember: Bool) {
        UIPasteboard.general.string = text
        copied = id
        if remember {
            app.preferences.claudeRoutine.copiedMessage = text
            app.preferences.claudeRoutine.copiedAt = Date()
        }
    }

    private func minutesBinding(_ run: ClaudeRoutine.Run) -> Binding<Int> {
        Binding(get: { app.preferences.claudeRoutine.minutes(for: run) },
                set: { app.preferences.claudeRoutine.setMinutes($0, for: run) })
    }

    private func stepBinding(_ step: ClaudeRoutine.Step, _ run: ClaudeRoutine.Run) -> Binding<Bool> {
        Binding(get: { app.preferences.claudeRoutine.contains(step, in: run) },
                set: { app.preferences.claudeRoutine.set(step, in: run, on: $0) })
    }
}

/// The message for Claude, to read before copying it.
private struct ClaudeRoutineMessageView: View {
    let text: String

    var body: some View {
        ScrollView {
            Text(text)
                .font(StandardFont.footnote)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .standardScreen()
        .navigationTitle("Message for Claude")
    }
}
