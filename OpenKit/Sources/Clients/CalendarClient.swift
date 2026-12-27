@preconcurrency import CoreLocation
import Dependencies
import DependenciesMacros
@preconcurrency import EventKit
import MapKit

@DependencyClient
public struct CalendarClient: Sendable {
    public var requestAccess: @Sendable () async -> Void
    /// Events with a set time from now until the end of tomorrow, by start.
    public var upcoming: @Sendable () async -> [CalendarEvent] = { [] }
    /// The event with the time it takes to get there, when it has a place on the map.
    public var addTravel: @Sendable (_ event: CalendarEvent) async -> CalendarEvent = { $0 }
}

extension CalendarClient: DependencyKey {
    public static var liveValue: Self {
        Self(
            requestAccess: { await CalendarReader.shared.requestAccess() },
            upcoming: { await CalendarReader.shared.upcoming(at: Date()) },
            addTravel: { await CalendarReader.shared.addTravel(to: $0) }
        )
    }
}

extension CalendarClient: TestDependencyKey {
    public static var testValue: Self { Self() }

    public static var noop: Self { Self(requestAccess: {}, upcoming: { [] }, addTravel: { $0 }) }
}

public extension DependencyValues {
    var calendarClient: CalendarClient {
        get { self[CalendarClient.self] }
        set { self[CalendarClient.self] = newValue }
    }
}

private actor CalendarReader {
    static let shared = CalendarReader()

    /// Farther than this on foot, the drive is shown.
    private static let longestWalk: TimeInterval = 30 * 60
    private static let routeLifetime: TimeInterval = 10 * 60

    private let store = EKEventStore()
    private var routes: [String: (date: Date, travel: CalendarEvent.Travel?)] = [:]

    func requestAccess() async {
        guard EKEventStore.authorizationStatus(for: .event) == .notDetermined else { return }
        _ = try? await store.requestFullAccessToEvents()
    }

    func upcoming(at now: Date) -> [CalendarEvent] {
        events(at: now).map { event in
            CalendarEvent(
                id: event.eventIdentifier, title: event.title ?? "Event", start: event.startDate, end: event.endDate,
                place: event.location.flatMap { $0.isEmpty || $0.contains("://") ? nil : $0 },
                meetingURL: MeetingLink.find(in: [event.url?.absoluteString, event.location, event.notes])
            )
        }
    }

    private func events(at now: Date) -> [EKEvent] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess,
              let end = Calendar.current.date(byAdding: .day, value: 2, to: Calendar.current.startOfDay(for: now)) else { return [] }
        return store.events(matching: store.predicateForEvents(withStart: now, end: end, calendars: nil))
            .filter { event in
                !event.isAllDay && event.status != .canceled && event.eventIdentifier != nil
                    && event.attendees?.first(where: \.isCurrentUser)?.participantStatus != .declined
            }
            .sorted { $0.startDate < $1.startDate }
    }

    func addTravel(to event: CalendarEvent) async -> CalendarEvent {
        guard event.meetingURL == nil,
              let place = store.event(withIdentifier: event.id)?.structuredLocation?.geoLocation else { return event }
        var result = event
        if let route = routes[event.id], Date().timeIntervalSince(route.date) < Self.routeLifetime {
            result.travel = route.travel
            return result
        }
        guard let here = await Self.currentLocation() else { return event }
        var travel: CalendarEvent.Travel?
        if let walk = await Self.duration(from: here, to: place, by: .walking), walk <= Self.longestWalk {
            travel = .init(duration: walk, isWalk: true)
        } else if let drive = await Self.duration(from: here, to: place, by: .automobile) {
            travel = .init(duration: drive, isWalk: false)
        }
        routes[event.id] = (Date(), travel)
        result.travel = travel
        return result
    }

    /// Kept, because the system withdraws its prompt when the manager goes away.
    @MainActor private static let locationManager = CLLocationManager()

    @MainActor
    private static func requestLocationAccess() {
        if locationManager.authorizationStatus == .notDetermined { locationManager.requestWhenInUseAuthorization() }
    }

    private static func currentLocation() async -> CLLocation? {
        await requestLocationAccess()
        return await withTaskGroup(of: CLLocation?.self) { group in
            group.addTask {
                do {
                    for try await update in CLLocationUpdate.liveUpdates() {
                        if let location = update.location { return location }
                        if update.authorizationDenied || update.authorizationDeniedGlobally { return nil }
                    }
                } catch {}
                return nil
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(20))
                return nil
            }
            defer { group.cancelAll() }
            return await group.next() ?? nil
        }
    }

    private static func duration(from: CLLocation, to: CLLocation, by type: MKDirectionsTransportType) async -> TimeInterval? {
        let request = MKDirections.Request()
        request.source = MKMapItem(location: from, address: nil)
        request.destination = MKMapItem(location: to, address: nil)
        request.transportType = type
        return try? await MKDirections(request: request).calculateETA().expectedTravelTime
    }
}
