// Copyright 2026 Amplified Architect

import Foundation

/// Sumo's assistant on this phone: the pages it works on, the PCs and the cloud agents that can answer, and the open chat.
@MainActor public final class Assistant {
  public let pages: Pages
  public let links: Links
  public let chat: Chat
  public let schedules: Schedules
  let phoneTasks: PhoneTasks
  let agents = CloudAgents()
  private var looking: Task<Void, Never>?

  public init(browser: any AssistantBrowser) {
    let pages = Pages(browser: browser)
    let place = Workplace(pages: pages)
    let links = Links(pages: pages, place: place)
    let onPhone: any ChatAgent = PhoneAgent(pages: pages, place: place, agents: agents) { [agents] in agents.current }
    self.pages = pages
    self.links = links
    schedules = Schedules(links: links)
    let chat = Chat(place: place) { [agents] in agents.current == nil ? links.current?.agent ?? onPhone : onPhone }
    self.chat = chat
    let tasksPlace = Workplace(pages: pages)
    let onTasks = PhoneAgent(pages: pages, place: tasksPlace, agents: agents) { [agents] in agents.forTasks }
    phoneTasks = PhoneTasks(agent: onTasks, place: tasksPlace) { [agents] in chat.turn == nil && agents.forTasks != nil }
    agents.hasPC = { !links.all.isEmpty }
  }

  /// Starts what works while Sumo is in front: the links, the look at the PCs' tasks and this phone's own tasks.
  public func wake() async {
    try? agents.load()
    await links.wake()
    schedules.planLooks()
    phoneTasks.start()
    look()
  }

  /// Asks each PC from time to time, one that does not answer without keeping the others waiting.
  private func look() {
    looking?.cancel()
    looking = Task { [pcs = links.all] in
      await withDiscardingTaskGroup { group in
        for pc in pcs {
          group.addTask {
            while !Task.isCancelled {
              await pc.link.check(quietly: true)
              await pc.tasks.refresh()
              try? await Task.sleep(for: .seconds(60))
            }
          }
        }
      }
    }
  }

  /// Whether the assistant that the chats use can work now.
  public var isReady: Bool { agents.current != nil || links.current?.link.answers == true }

  /// Whether there is somebody to answer.
  var isConnected: Bool { !links.all.isEmpty || agents.current != nil }

  /// Another agent starts with an empty chat: it knows nothing of the last one.
  func pick(_ agent: CloudAgent) {
    guard agents.current?.id != agent.id else { return }
    agents.pick(agent.id)
    chat.startNew()
  }

  func pick(_ pc: PC) {
    guard agents.current != nil || links.current !== pc else { return }
    agents.pick(nil)
    links.pick(pc)
    chat.startNew()
  }

  func isPicked(_ pc: PC) -> Bool { agents.current == nil && links.current === pc }

  // MARK: - PCs

  /// Links another PC, with the text of its QR code or the code that it shows for typing.
  func add(scanned payload: String) async { if await links.add(payload) != nil { look() } }

  func add(typed code: String) async { if await links.add(typed: code) != nil { look() } }

  func disconnect(_ pc: PC) async {
    let answered = isPicked(pc)
    await links.disconnect(pc)
    guard !links.all.contains(where: { $0 === pc }) else { return }
    if answered { chat.startNew() }
    look()
  }
}
