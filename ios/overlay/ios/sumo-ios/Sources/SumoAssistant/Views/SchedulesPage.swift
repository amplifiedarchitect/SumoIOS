// Copyright 2026 Amplified Architect

import DesignSystem
import SwiftUI

/// The scheduled tasks: those of each PC, with what they found, and this phone's own.
struct SchedulesPage: View {
  let assistant: Assistant

  private var pcs: [PC] { assistant.links.all }

  var body: some View {
    List {
      ForEach(pcs) { onPC($0) }
      if !assistant.agents.all.isEmpty { onPhone }
    }
    .navigationTitle(Words.schedules)
    .navigationBarTitleDisplayMode(.inline)
    .refreshable { await assistant.schedules.refresh() }
    .task(id: pcs.map(\.id)) {
      await withDiscardingTaskGroup { group in
        for pc in pcs {
          group.addTask {
            while !Task.isCancelled {
              await pc.tasks.refresh()
              try? await Task.sleep(for: .seconds(10))
            }
          }
        }
      }
    }
  }

  private func onPC(_ pc: PC) -> some View {
    let schedules = pc.tasks
    let open = schedules.proposals.filter { $0.state != .confirmed }
    return Section {
      if !schedules.note.isEmpty { Text(schedules.note).foregroundStyle(.secondary) }
      ForEach(schedules.tasks) { task in
        VStack(alignment: .leading, spacing: 8) {
          NavigationLink { page(pc, changing: task) } label: { PCTaskRow(task: task) }
          if task.isWaiting, let run = task.lastRun {
            HStack {
              Button(Words.approve) { Task { await schedules.answer(run.id, .approved) } }.tint(.sumo)
              Button(Words.seen) { Task { await schedules.answer(run.id, .seen) } }.tint(.secondary)
            }
            .buttonStyle(.bordered)
          }
        }
      }
      ForEach(open) { TaskRow($0.name, $0.timing.words, $0.state == .waiting ? Words.waitingForPC : Words.taskDeclined) }
      NavigationLink { page(pc, changing: nil) } label: { Label(Words.newTask, systemImage: "plus") }
    } header: {
      Text(pcs.count > 1 ? pc.name : Words.onPC)
    } footer: {
      Text(Words.schedulesHelp)
    }
  }

  private func page(_ pc: PC, changing task: ScheduledTask?) -> some View {
    TaskPage(name: task?.name ?? "", query: task?.query ?? "", timing: task?.timing ?? Timing(), help: Words.confirmOnPC) {
      await pc.tasks.propose($0, $1, $2, changing: task) ? nil : pc.tasks.note
    }
  }

  @ViewBuilder private var onPhone: some View {
    let tasks = assistant.phoneTasks
    Section {
      ForEach(tasks.all) { task in
        NavigationLink { PhoneTaskPage(assistant: assistant, id: task.id) } label: {
          let isRunning = tasks.running == task.id
          let last = task.lastRun.map { Words.lastRun($0.date.formatted(.relative(presentation: .named))) }
          TaskRow(
            task.name,
            task.isOn ? task.timing.words : Words.taskOff,
            isRunning ? Words.running : last,
            isRunning ? nil : task.lastRun?.failure
          )
        }
      }
      NavigationLink {
        TaskPage(name: "", query: "", timing: Timing(), help: Words.onThisPhoneHelp) {
          tasks.save(PhoneTask(name: $0, query: $1, timing: $2))
          return nil
        }
      } label: {
        Label(Words.newTask, systemImage: "plus")
      }
    } header: {
      Text(Words.onThisPhone)
    } footer: {
      Text(Words.onThisPhoneHelp)
    }
  }
}

private struct TaskRow: View {
  let name: String
  let details: [String]

  init(_ name: String, _ details: String?...) {
    self.name = name
    self.details = details.compactMap(\.self)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(name)
      ForEach(details, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
    }
  }
}

private struct PCTaskRow: View {
  let task: ScheduledTask

  private var state: String? {
    guard let run = task.lastRun, run.isReady else { return nil }
    return switch run.choice {
    case .approved: Words.taskApproved
    case .seen: Words.taskSeen
    case nil: Words.taskReady
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      TaskRow(task.name, task.isOn ? task.timing.words : Words.taskOff, state)
      if let summary = task.lastRun?.summary, !summary.isEmpty { Text(summary).font(.footnote).lineLimit(4) }
    }
  }
}

/// One of this phone's own tasks: its last answer, running it now, changing it.
private struct PhoneTaskPage: View {
  let assistant: Assistant
  let id: UUID

  @Environment(\.dismiss) private var dismiss

  private var tasks: PhoneTasks { assistant.phoneTasks }

  var body: some View {
    if let task = tasks.all.first(where: { $0.id == id }) {
      List {
        Section {
          Text(task.query)
          Toggle(Words.taskOn, isOn: .init { task.isOn } set: { isOn in
            var changed = task
            changed.isOn = isOn
            tasks.save(changed)
          })
          NavigationLink(Words.edit) {
            TaskPage(name: task.name, query: task.query, timing: task.timing, help: Words.onThisPhoneHelp) {
              var changed = task
              (changed.name, changed.query, changed.timing) = ($0, $1, $2)
              tasks.save(changed)
              return nil
            }
          }
        } footer: {
          Text(task.timing.words)
        }
        Section {
          if tasks.running == id {
            HStack {
              Text(Words.running).foregroundStyle(.secondary)
              Spacer()
              Button(Words.stop, role: .destructive) { tasks.stop() }
            }
          } else {
            Button(Words.runNow) { Task { await tasks.run(task) } }
              .disabled(tasks.running != nil || assistant.chat.turn != nil)
          }
          if let run = task.lastRun, tasks.running != id {
            NavigationLink(Words.answer) { AnswerPage(chat: run.chat, failure: run.failure) }
          }
          Button(Words.remove, role: .destructive) {
            tasks.remove(task)
            dismiss()
          }
        }
      }
      .navigationTitle(task.name)
    }
  }
}

/// What a task of this phone found.
private struct AnswerPage: View {
  let chat: String
  let failure: String?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        ForEach(ChatStore().chat(chat)?.shown ?? []) { MessageView(message: $0) }
        if let failure { Text(failure).foregroundStyle(.secondary) }
      }
      .padding(16)
    }
  }
}

/// The fields of a new task, or of a change. `save` gives back what went wrong.
private struct TaskPage: View {
  @State var name: String
  @State var query: String
  @State var timing: Timing
  let help: String
  let save: (String, String, Timing) async -> String?

  @State private var note = ""
  @State private var isSaving = false
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    Form {
      Section {
        TextField(Words.agentName, text: $name)
        TextField(Words.taskHint, text: $query, axis: .vertical).lineLimit(3...10)
      }
      Section {
        Picker(Words.taskRuns, selection: $timing.kind) {
          Text(Words.everyDay).tag(Timing.Kind.daily)
          Text(Words.everyFewHours).tag(Timing.Kind.hourly)
          Text(Words.everyFewMinutes).tag(Timing.Kind.minutes)
        }
        .onChange(of: timing.kind) { timing.interval = timing.kind == .minutes ? 30 : 1 }
        if timing.kind == .daily {
          DatePicker(Words.taskTime, selection: $timing.time, displayedComponents: .hourAndMinute)
        } else {
          Stepper(timing.words, value: $timing.interval, in: 1...(timing.kind == .hourly ? 24 : 1440))
        }
      } footer: {
        Text(help)
      }
      if !note.isEmpty { Text(note) }
    }
    .scrollDismissesKeyboard(.immediately)
    .navigationTitle(name.isEmpty ? Words.newTask : name)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      Button(Words.save) {
        isSaving = true
        Task {
          let problem = await save(name, query, timing)
          isSaving = false
          note = problem ?? ""
          if problem == nil { dismiss() }
        }
      }
      .disabled(name.isEmpty || query.isEmpty || isSaving)
    }
  }
}
