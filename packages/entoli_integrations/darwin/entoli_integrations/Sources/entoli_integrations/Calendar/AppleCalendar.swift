import EventKit

#if os(iOS)
  import EventKitUI
  import UIKit
#else
  import AppKit
#endif

/// One EventKit store for the calendar and its reminders: two permissions,
/// one database.
final class EventStore {
  let store = EKEventStore()

  static func access(_ status: EKAuthorizationStatus) -> AppleCalendarAccess {
    switch status {
    case .fullAccess: .granted
    // Write-only can be raised to full by asking again.
    case .notDetermined, .writeOnly: .notAsked
    case .restricted: .restricted
    case .denied: .denied
    @unknown default: .denied
    }
  }

  /// Answers on the main thread, where every Pigeon call arrives; the store
  /// is reset so it reads what the new permission lets it.
  func request(
    _ entity: EKEntityType,
    completion: @escaping (Result<AppleCalendarAccess, Error>) -> Void
  ) {
    let answer: (Bool, Error?) -> Void = { _, error in
      DispatchQueue.main.async {
        if let error { NSLog("[calendar] the request failed: %@", "\(error)") }
        self.store.reset()
        completion(.success(Self.access(EKEventStore.authorizationStatus(for: entity))))
      }
    }
    switch entity {
    case .event: store.requestFullAccessToEvents(completion: answer)
    default: store.requestFullAccessToReminders(completion: answer)
    }
  }

  static func openSettings(_ pane: String) {
    #if os(iOS)
      if let url = URL(string: UIApplication.openSettingsURLString) {
        UIApplication.shared.open(url)
      }
    #else
      if let url = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")
      {
        NSWorkspace.shared.open(url)
      }
    #endif
  }

  static func info(_ calendar: EKCalendar) -> AppleCalendarInfo {
    AppleCalendarInfo(
      id: calendar.calendarIdentifier,
      title: calendar.title,
      account: calendar.source?.title,
      writable: calendar.allowsContentModifications)
  }

  static func failure(_ message: String) -> AppleCalendarError {
    AppleCalendarError(code: "calendar", message: message, details: nil)
  }
}

/// The calendar's events. An occurrence of a repeating event is named by its
/// series' identifier and its own start, since EventKit gives every
/// occurrence the same identifier.
final class AppleCalendar: AppleCalendarApi {
  private let events: EventStore
  private var store: EKEventStore { events.store }

  init(_ events: EventStore) { self.events = events }

  func access() throws -> AppleCalendarAccess {
    EventStore.access(EKEventStore.authorizationStatus(for: .event))
  }

  func requestAccess(completion: @escaping (Result<AppleCalendarAccess, Error>) -> Void) {
    events.request(.event, completion: completion)
  }

  func openSystemSettings() throws { EventStore.openSettings("Privacy_Calendars") }

  func calendars() throws -> [AppleCalendarInfo] {
    store.calendars(for: .event).map(EventStore.info)
  }

  func events(fromMs: Int64, toMs: Int64) throws -> [AppleEvent] {
    let predicate = store.predicateForEvents(
      withStart: Self.date(fromMs), end: Self.date(toMs), calendars: nil)
    return store.events(matching: predicate).map(Self.wire)
  }

  /// Read from a store opened for it: `store` can answer from memory with
  /// what it was last told, where the calendar holds something else.
  func event(id: String) throws -> AppleEvent {
    // Held to the end of the call: an event outliving its store is invalid.
    let fresh = EKEventStore()
    return try withExtendedLifetime(fresh) { Self.wire(try find(id, in: fresh)) }
  }

  func create(fields: AppleEventFields) throws -> AppleEvent {
    let event = EKEvent(eventStore: store)
    if let id = fields.calendarId {
      guard let calendar = store.calendar(withIdentifier: id) else {
        throw EventStore.failure("There is no calendar with the id \(id).")
      }
      event.calendar = calendar
    } else {
      event.calendar = store.defaultCalendarForNewEvents
    }
    try apply(fields, to: event)
    try store.save(event, span: .thisEvent, commit: true)
    return Self.wire(event)
  }

  func update(id: String, fields: AppleEventFields, series: Bool) throws -> AppleEvent {
    var event = try find(id, in: store)
    // The series is changed through its first occurrence: from there,
    // "future events" is every one.
    if series, event.hasRecurrenceRules,
      let first = store.event(withIdentifier: event.eventIdentifier)
    {
      event = first
    }
    if let id = fields.calendarId {
      guard let calendar = store.calendar(withIdentifier: id) else {
        throw EventStore.failure("There is no calendar with the id \(id).")
      }
      event.calendar = calendar
    }
    try apply(fields, to: event)
    try store.save(event, span: series ? .futureEvents : .thisEvent, commit: true)
    return Self.wire(event)
  }

  func showInvitation(
    id: String, completion: @escaping (Result<AppleEvent?, Error>) -> Void
  ) {
    #if os(iOS)
      let event: EKEvent
      do { event = try find(id, in: store) } catch { return completion(.failure(error)) }
      // Not `invitation`: an account need not say which attendee the user is.
      guard event.hasAttendees else {
        return completion(.failure(EventStore.failure("That event has no invitation to answer.")))
      }
      let view = EKEventViewController()
      view.event = event
      view.allowsEditing = false
      // An account may take a declined event off the calendar, so refresh
      // rather than the sheet's action says whether it is still there.
      let delegate = EventSheetDelegate {
        completion(.success(event.refresh() ? Self.wire(event) : nil))
      }
      view.delegate = delegate
      // EventKitUI promises a Done of its own only in a popover.
      view.navigationItem.leftBarButtonItem = UIBarButtonItem(
        systemItem: .close,
        primaryAction: UIAction { [weak delegate, weak view] _ in
          if let view { delegate?.close(view) }
        })
      let sheet = UINavigationController(rootViewController: view)
      sheet.presentationController?.delegate = delegate
      if !ComposeSheet.present(sheet, delegate: delegate) {
        completion(
          .failure(EventStore.failure("Entoli is not on screen to show the invitation.")))
      }
    #else
      completion(.failure(EventStore.failure("macOS has no sheet that answers an invitation.")))
    #endif
  }

  func delete(id: String, series: Bool) throws {
    var event = try find(id, in: store)
    if series, event.hasRecurrenceRules,
      let first = store.event(withIdentifier: event.eventIdentifier)
    {
      event = first
    }
    try store.remove(event, span: series ? .futureEvents : .thisEvent, commit: true)
  }

  /// The occurrence [id] names: its series, then the occurrence starting
  /// when the id says.
  private func find(_ id: String, in store: EKEventStore) throws -> EKEvent {
    let parts = id.split(separator: "|", maxSplits: 1).map(String.init)
    guard let series = store.event(withIdentifier: parts[0]) else {
      throw EventStore.failure("There is no event with the id \(id).")
    }
    guard parts.count == 2, let ms = Int64(parts[1]), series.hasRecurrenceRules else {
      return series
    }
    let start = Self.date(ms)
    let predicate = store.predicateForEvents(
      withStart: start.addingTimeInterval(-1), end: start.addingTimeInterval(86_400),
      calendars: [series.calendar])
    return store.events(matching: predicate).first {
      $0.eventIdentifier == series.eventIdentifier
        && Self.ms($0.occurrenceDate ?? $0.startDate) == ms
    } ?? series
  }

  private func apply(_ fields: AppleEventFields, to event: EKEvent) throws {
    if let title = fields.title { event.title = title }
    if let allDay = fields.allDay { event.isAllDay = allDay }
    if let start = fields.startMs { event.startDate = Self.date(start) }
    if let end = fields.endMs {
      // EventKit ends an all-day event on its last day, not the midnight
      // after it.
      event.endDate = Self.date(end).addingTimeInterval(event.isAllDay ? -1 : 0)
    } else if fields.startMs != nil, event.endDate < event.startDate {
      event.endDate = event.startDate.addingTimeInterval(3600)
    }
    if let location = fields.location { event.location = location }
    if let notes = fields.notes { event.notes = notes }
    if let minutes = fields.alertMinutes {
      event.alarms = minutes.map { EKAlarm(relativeOffset: TimeInterval(-$0 * 60)) }
    }
    if event.title == nil || event.title.isEmpty {
      throw EventStore.failure("An event needs a title.")
    }
  }

  private static func wire(_ event: EKEvent) -> AppleEvent {
    let start = event.startDate ?? Date()
    var end = event.endDate ?? start
    if event.isAllDay {
      let calendar = Calendar.current
      end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: end)) ?? end
    }
    let id =
      event.hasRecurrenceRules
      ? "\(event.eventIdentifier ?? "")|\(ms(event.occurrenceDate ?? start))"
      : event.eventIdentifier ?? ""
    return AppleEvent(
      id: id,
      calendarId: event.calendar?.calendarIdentifier ?? "",
      title: event.title ?? "",
      startMs: ms(start),
      endMs: ms(end),
      allDay: event.isAllDay,
      location: event.location,
      notes: event.notes,
      repeats: event.hasRecurrenceRules,
      invitation: invitation(event))
  }

  private static func invitation(_ event: EKEvent) -> AppleInvitation? {
    guard event.hasAttendees, event.organizer?.isCurrentUser != true,
      let user = event.attendees?.first(where: \.isCurrentUser)
    else { return nil }
    return switch user.participantStatus {
    case .accepted: .accepted
    case .tentative: .tentative
    case .declined: .declined
    default: .unanswered
    }
  }

  static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }

  static func ms(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }
}

/// EventKit's reminders, the tasks under the calendar.
final class AppleTasks: AppleTasksApi {
  private let events: EventStore
  private var store: EKEventStore { events.store }

  init(_ events: EventStore) { self.events = events }

  func access() throws -> AppleCalendarAccess {
    EventStore.access(EKEventStore.authorizationStatus(for: .reminder))
  }

  func requestAccess(completion: @escaping (Result<AppleCalendarAccess, Error>) -> Void) {
    events.request(.reminder, completion: completion)
  }

  func openSystemSettings() throws { EventStore.openSettings("Privacy_Reminders") }

  func lists() throws -> [AppleCalendarInfo] {
    store.calendars(for: .reminder).map(EventStore.info)
  }

  func tasks(includeCompleted: Bool, completion: @escaping (Result<[AppleTask], Error>) -> Void) {
    let predicate =
      includeCompleted
      ? store.predicateForReminders(in: nil)
      : store.predicateForIncompleteReminders(
        withDueDateStarting: nil, ending: nil, calendars: nil)
    store.fetchReminders(matching: predicate) { reminders in
      let tasks = (reminders ?? []).map(Self.wire)
      DispatchQueue.main.async { completion(.success(tasks)) }
    }
  }

  func task(id: String) throws -> AppleTask { Self.wire(try find(id)) }

  func create(fields: AppleTaskFields) throws -> AppleTask {
    let reminder = EKReminder(eventStore: store)
    if let id = fields.listId {
      guard let list = store.calendar(withIdentifier: id) else {
        throw EventStore.failure("There is no list with the id \(id).")
      }
      reminder.calendar = list
    } else {
      reminder.calendar = store.defaultCalendarForNewReminders()
    }
    try apply(fields, to: reminder)
    try store.save(reminder, commit: true)
    return Self.wire(reminder)
  }

  func update(id: String, fields: AppleTaskFields) throws -> AppleTask {
    let reminder = try find(id)
    if let id = fields.listId {
      guard let list = store.calendar(withIdentifier: id) else {
        throw EventStore.failure("There is no list with the id \(id).")
      }
      reminder.calendar = list
    }
    try apply(fields, to: reminder)
    try store.save(reminder, commit: true)
    return Self.wire(reminder)
  }

  func delete(id: String) throws {
    try store.remove(try find(id), commit: true)
  }

  private func find(_ id: String) throws -> EKReminder {
    guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else {
      throw EventStore.failure("There is no task with the id \(id).")
    }
    return reminder
  }

  private func apply(_ fields: AppleTaskFields, to reminder: EKReminder) throws {
    if let title = fields.title { reminder.title = title }
    if let notes = fields.notes { reminder.notes = notes }
    if let due = fields.dueMs {
      let units: Set<Calendar.Component> =
        fields.dueHasTime == true
        ? [.year, .month, .day, .hour, .minute]
        : [.year, .month, .day]
      reminder.dueDateComponents = Calendar.current.dateComponents(
        units, from: AppleCalendar.date(due))
    } else if fields.clearDue {
      reminder.dueDateComponents = nil
    }
    if let completed = fields.completed { reminder.isCompleted = completed }
    if let priority = fields.priority { reminder.priority = Int(priority) }
    if reminder.title == nil || reminder.title.isEmpty {
      throw EventStore.failure("A task needs a title.")
    }
  }

  private static func wire(_ reminder: EKReminder) -> AppleTask {
    let due = reminder.dueDateComponents
    let dueDate = due.flatMap { Calendar.current.date(from: $0) }
    return AppleTask(
      id: reminder.calendarItemIdentifier,
      listId: reminder.calendar?.calendarIdentifier ?? "",
      title: reminder.title ?? "",
      notes: reminder.notes,
      dueMs: dueDate.map(AppleCalendar.ms),
      dueHasTime: due?.hour != nil,
      completed: reminder.isCompleted,
      priority: Int64(reminder.priority))
  }
}

#if os(iOS)
  /// Answers once, when the event's sheet closes, by a button or a swipe.
  private final class EventSheetDelegate: NSObject, EKEventViewDelegate,
    UIAdaptivePresentationControllerDelegate
  {
    private var completion: (() -> Void)?

    init(_ completion: @escaping () -> Void) { self.completion = completion }

    func close(_ sheet: UIViewController) {
      guard let completion else { return }
      self.completion = nil
      ComposeSheet.finished(self, sheet)
      completion()
    }

    func eventViewController(
      _ controller: EKEventViewController, didCompleteWith action: EKEventViewAction
    ) {
      close(controller)
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
      close(presentationController.presentedViewController)
    }
  }
#endif
