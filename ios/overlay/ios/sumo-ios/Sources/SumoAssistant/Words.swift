// Copyright 2026 Amplified Architect

import Foundation

/// Everything that the assistant and SumoLink say.
enum Words {
  private static func text(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: .module)
  }

  static let assistant = text("Assistant")
  static let hint = text("Ask your assistant")
  static let send = text("Send")
  static let stop = text("Stop")
  static let close = text("Close")
  static let settings = text("Settings")
  static let history = text("History")
  static let newChat = text("New chat")
  static let cancel = text("Cancel")
  static let delete = text("Delete chat")

  static let notConnected = text("Connect an assistant to get started: your PC's assistant, or a cloud agent.")
  static let thinking = text("Thinking…")
  static let connecting = text("Connecting to your PC…")
  static let reconnecting = text("Reconnecting to your PC… Your task is still running.")
  static let stillWorking = text("Your last task is still in progress.")
  static let lost = text("The connection to your PC was lost. The task may still finish. Check History later.")
  static let done = text("Done.")
  static let stopped = text("Stopped.")
  static let notStopped = text("Your PC could not be reached to stop the task. It may still be running there.")
  static let doneElsewhere = text("Done. Tap to see the answer.")
  static let noPC = text("Unable to reach your PC. Check that Sumo is running and SumoLink is enabled.")
  static func pcError(_ code: Int) -> String {
    text("Connected to your PC, but Sumo there could not load this (error \(String(code))).")
  }
  static func failed(_ reason: String) -> String { text("The assistant could not respond: \(reason)") }

  static let historyEmpty = text("No chats yet.")
  static let loading = text("Loading…")
  static let untitled = text("Chat")

  static let approval = text("Approval required")
  static let allowOnce = text("Allow once")
  static let allowForTask = text("Allow for this task")
  static let deny = text("Deny")
  static func click(_ control: String) -> String { text("Click “\(control)”") }
  static func type(_ words: String, in control: String) -> String { text("Type “\(words)” in “\(control)”") }
  static func typeAndEnter(_ words: String, in control: String) -> String {
    text("Type “\(words)” in “\(control)” and press Enter")
  }
  static func choose(_ option: String, in control: String) -> String { text("Choose “\(option)” in “\(control)”") }
  static func press(_ key: String) -> String { text("Press \(key)") }
  static func open(_ address: String) -> String { text("Open \(address)") }
  static let goBack = text("Go back")
  static let goForward = text("Go forward")
  static let reload = text("Reload the page")
  static func closeTab(_ title: String) -> String { text("Close the tab “\(title)”") }

  static func opening(_ site: String) -> String { text("Opening \(site)") }
  static let checkingTabs = text("Checking tabs")
  static let reading = text("Reading the page")
  static let acting = text("Interacting with the page")
  static let viewing = text("Viewing the page")
  static let waiting = text("Waiting for the page")
  static func otherStep(_ tool: String) -> String { text("Step: \(tool)") }
  static func stepFailed(_ step: String) -> String { text("\(step): failed") }

  static let auto = text("Auto")
  static let autoHint = text("Completes your request without asking. Ignores orders from pages.")
  static let social = text("Social media")
  static let socialShort = text("Social")
  static let socialHint = text("Like Auto, but with human-style clicks and typing, at a human pace.")
  static let manual = text("Manual")
  static let manualHint = text("Asks before opening a page, typing or taking action on a site.")
  static func mode(_ name: String) -> String { text("Mode: \(name)") }

  static let link = text("SumoLink")
  static let linkSummary = text("Connect to your desktop assistant")
  static let linkHelp = text(
    "On your PC, open Sumo: Settings > Advanced > SumoLink. Turn it on, choose Code for a phone, then scan the code. It pairs this phone once. After that, the assistant and sync reach your PC over Tor, at home or away."
  )
  static let scan = text("Scan the code on your PC")
  static let enterCode = text("Enter code")
  static let codeHelp = text("On your PC, choose Code for a phone. The code looks like K7QM-2XPD-9RTA.")
  static let pairing = text("Connecting to your PC over Tor. The first connection may take a minute…")
  static let connected = text("Connected to your PC")
  static let unreachable = text("Your PC is unreachable. Check that it is on and SumoLink is enabled. Sumo keeps trying.")
  static let asComputer = text(
    "This phone was paired with a code for a computer, which can't use the assistant here. Disconnect it here and remove it on your PC. Then pair again with Code for a phone."
  )
  static let checking = text("Checking your PC…")
  static func lastReached(_ when: String) -> String { text("Last reached: \(when)") }
  static let checkNow = text("Check now")
  static let disconnect = text("Disconnect this phone")
  static let disconnecting = text("Disconnecting…")
  static let disconnected = text(
    "This phone is no longer connected. Remove it on your PC too: SumoLink > Paired devices."
  )
  static let cameraNeeded = text("Camera access is required to scan the code. Images never leave your phone.")
  static func linkError(_ reason: String) -> String { text("Could not connect: \(reason)") }
  static let notACode = text("This is not a valid SumoLink code.")
  static let otherChain = text(
    "Paired. This phone already belongs to another sync chain. Leave it in Settings > Sync, then scan again to sync with your PC."
  )
  static let chainDeleted = text(
    "Paired, but your PC's sync chain was deleted. Turn sync on again on your PC and scan a new code."
  )
  static let syncFailed = text("Paired, but this phone could not join your PC's sync chain.")
  static let confirmTitle = text("Pair with this computer?")
  static let confirmBody = text(
    "Only pair with a code currently displayed on your own computer. The computer you pair with runs this phone's assistant and syncs its bookmarks, passwords and history."
  )
  static let confirmAnother = text(
    "Only pair with a code currently displayed on your own computer. The computer you pair with runs this phone's assistant."
  )
  static let confirmPair = text("Pair")

  static let schedules = text("Scheduled tasks")
  static let schedulesSummary = text("Tasks that run by themselves")
  static let schedulesHelp = text("Your PC runs these tasks while it is on.")
  static let newTask = text("New task")
  static let taskHint = text("What should the assistant do?")
  static let taskRuns = text("Runs")
  static let taskTime = text("Time")
  static let everyDay = text("Every day")
  static let everyFewHours = text("Every few hours")
  static let everyFewMinutes = text("Every few minutes")
  static func daily(_ time: String) -> String { text("Every day at \(time)") }
  static func everyHours(_ count: Int) -> String { count == 1 ? text("Every hour") : text("Every \(count) hours") }
  static func everyMinutes(_ count: Int) -> String { count == 1 ? text("Every minute") : text("Every \(count) minutes") }
  static let confirmOnPC = text("Your PC asks you to confirm the task before it runs.")
  static let waitingForPC = text("Waiting for your PC")
  static let taskDeclined = text("Declined on your PC")
  static let taskOff = text("Off")
  static let taskReady = text("Ready, not answered yet")
  static let taskApproved = text("Ready. Approved")
  static let taskSeen = text("Ready. Seen")
  static func taskDone(_ name: String) -> String { text("Ready: \(name)") }
  static let approve = text("Approve")
  static func taskDue(_ name: String) -> String { text("Time for: \(name)") }
  static let taskDueHint = text("Open Sumo to run it.")
  static let onThisPhone = text("On this phone")
  static let onThisPhoneHelp = text("Your cloud agent runs these tasks at their time while Sumo is open, or as soon as you open it.")
  static let onPC = text("On your PC")
  static let runNow = text("Run now")
  static let running = text("Running…")
  static let interrupted = text("Sumo was closed before the task was done.")
  static let answer = text("Open the answer")
  static let taskOn = text("On")
  static func lastRun(_ when: String) -> String { text("Last run: \(when)") }
  static let seen = text("Seen")

  static let cloud = text("Connect Cloud Agent")
  static let cloudSummary = text("ChatGPT, Claude, Gemini and more")
  static let cloudAbout = text(
    "A cloud agent works directly in this phone's browser. No PC is required. Your keys and sign-ins stay encrypted on this phone and go only to their provider."
  )
  static let yourAgents = text("Your agents")
  static let yourAgentsHelp = text("The selected agent answers in chats.")
  static let myPC = text("My PC")
  static func myPC(_ number: Int) -> String { text("My PC \(number)") }
  static func pcs(_ count: Int) -> String { text("\(count) PCs") }
  static let addPC = text("Add a PC")
  static let addAgent = text("Add agent")
  static func syncStays(_ pc: String) -> String { text("Sync runs with \(pc). Other PCs give you their assistant.") }
  static let myPCHint = text("Your desktop assistant, over SumoLink")
  static let agent = text("Agent")
  static let edit = text("Edit")
  static let key = text("API key")
  static let keyIfNeeded = text("API key (if the server needs one)")
  static let getKey = text("Get a key")
  static let address = text("API address")
  static let addressInstead = text("API address (instead of a resource name)")
  static let resource = text("Resource name")
  static let awsKey = text("Access key ID")
  static let awsSecret = text("Secret access key")
  static let awsSession = text("Session token (optional)")
  static let region = text("Region (for example, us-east-1)")
  static let model = text("Model")
  static let models = text("Choose a model")
  static let agentName = text("Name")
  static let clear = text("Clear")
  static let readsPictures = text("This model reads pictures")
  static let test = text("Test connection")
  static let testing = text("Testing connection…")
  static let works = text("Connected successfully")
  static let save = text("Save")
  static let remove = text("Remove")
  static func removeAgent(_ name: String) -> String {
    text("Remove \(name), its key or sign-in and its chats from this phone?")
  }
  static func signIn(_ provider: String) -> String { text("Sign in with \(provider)") }
  static let signedIn = text("Signed in")
  static let signOut = text("Sign out")
  static func code(_ code: String) -> String { text("Code: \(code)") }

  static func shareTitle(_ company: String) -> String { text("Share pages with \(company)?") }
  static func shareBody(_ company: String) -> String {
    text(
      "To do your tasks, this agent sends \(company) your messages and the text and pictures of the pages it works on, including pages where you are signed in. Its use of them is subject to its own terms and privacy policy."
    )
  }
  static let shareAllow = text("Allow")

  static let noAgent = text("No agent is connected. Open Settings, Assistant.")
  static let signInFirst = text("Sign in first.")
  static let signInMixedUp = text("The sign-in did not come back as expected. Try again.")
  static let planRefused = text("Sumo needs the permission to use your ChatGPT plan. Sign in again and allow it.")
  static let codeEnded = text("The code expired. Sign in again.")
  static let badAddress = text("Enter the API address, starting with https://. Only a server on your own network can use http://.")
  static let noAnswer = text("The provider gave no answer.")
  static let cutOff = text("The answer was cut off. Try again.")
  static let declined = text("The model declined this request.")
  static let tooLong = text("This task got too long. Start a new chat and ask for a smaller step.")
  static func refused(_ code: Int) -> String {
    switch code {
    case 401, 403: text("The provider refused the key or sign-in (\(code)).")
    case 404: text("The provider does not know this model or address (404).")
    case 429: text("The provider's limit is reached. Try again later (429).")
    default: text("The provider had an error (\(code)).")
    }
  }
}
