import Combine
import XCTest
@testable import ClipTimer

@MainActor
final class AutomationTests: XCTestCase {
    func testStartingByIDIsIdempotentAndPausesPreviousTask() throws {
        let taskStore = try makeStore()
        let first = taskStore.createTask(named: "Synthetic build")
        let second = taskStore.createTask(named: "Synthetic review")

        XCTAssertTrue(taskStore.startTask(id: first.id))
        let startedAt = Date().addingTimeInterval(-30)
        taskStore.activeTaskStartTime = startedAt
        XCTAssertTrue(taskStore.startTask(id: first.id))
        XCTAssertEqual(taskStore.activeTaskStartTime, startedAt)
        XCTAssertFalse(taskStore.startTask(id: UUID()))
        XCTAssertEqual(taskStore.activeTaskID, first.id)

        XCTAssertTrue(taskStore.startTask(id: second.id))
        XCTAssertEqual(taskStore.activeTaskID, second.id)
        XCTAssertGreaterThanOrEqual(taskStore.tasks[0].elapsed, 30)
        XCTAssertEqual(taskStore.getPersistedTasks()?.first?.elapsed, taskStore.tasks[0].elapsed)
    }

    func testPauseAndResumeOnlyWhenTimerCanChangeState() throws {
        let taskStore = try makeStore()
        let task = taskStore.createTask(named: "Synthetic timer")
        taskStore.startTask(id: task.id)
        taskStore.activeTaskStartTime = Date().addingTimeInterval(-15)

        taskStore.pauseActiveTask()
        let pausedElapsed = taskStore.tasks[0].elapsed
        taskStore.pauseActiveTask()
        XCTAssertEqual(taskStore.tasks[0].elapsed, pausedElapsed)

        taskStore.resumePausedTask()
        let resumedAt = taskStore.activeTaskStartTime
        taskStore.resumePausedTask()
        XCTAssertNotNil(resumedAt)
        XCTAssertEqual(taskStore.activeTaskID, task.id)
        XCTAssertEqual(taskStore.activeTaskStartTime, resumedAt)
        XCTAssertEqual(taskStore.tasks[0].elapsed, pausedElapsed)
    }

    func testCreationKeepsDistinctIDsForIdenticalNames() throws {
        let taskStore = try makeStore()
        let existing = taskStore.createTask(named: "Synthetic duplicate")
        taskStore.tasks[0].elapsed = 60
        let added = taskStore.createTask(named: existing.name)

        XCTAssertEqual(taskStore.tasks.map(\.id), [existing.id, added.id])
        XCTAssertEqual(taskStore.tasks.map(\.elapsed), [60, 0])
        XCTAssertEqual(taskStore.getPersistedTasks()?.map(\.id), [existing.id, added.id])
    }

    func testHTTPChangesArePublishedAndIncludeElapsedTime() async throws {
        let store = try makeStore()
        let (server, port) = try await startAPI(store)
        defer { server.stop() }

        var visibleTasks: [UUID] = []
        var visibleActiveID: UUID?
        let taskObserver = store.$tasks.sink { visibleTasks = $0.map(\.id) }
        let timerObserver = store.$activeTaskID.sink { visibleActiveID = $0 }
        defer {
            taskObserver.cancel()
            timerObserver.cancel()
        }

        let initial = try await request(port, "/status")
        XCTAssertEqual(initial.status, 200)
        XCTAssertEqual(try initial.decode(TimerState.self).isRunning, false)

        let created = try await request(port, "/tasks", method: "POST",
                                        json: ["name": "Synthetic integration", "start": true])
        XCTAssertEqual(created.status, 201)
        let active = try created.decode(TaskState.self)
        XCTAssertTrue(active.isActive)
        XCTAssertEqual(visibleTasks, [active.id])
        XCTAssertEqual(visibleActiveID, active.id)

        let start = Date().addingTimeInterval(-30)
        store.activeTaskStartTime = start
        let startedAgain = try await request(port, "/tasks/\(active.id)/start", method: "POST")
        XCTAssertEqual(startedAgain.status, 200)
        XCTAssertGreaterThanOrEqual(try startedAgain.decode(TaskState.self).elapsedSeconds, 30)
        XCTAssertEqual(store.activeTaskStartTime, start)

        let listed = try await request(port, "/tasks")
        let tasks = try listed.decode([TaskState].self)
        XCTAssertEqual(tasks.map(\.id), [active.id])
        XCTAssertEqual(tasks.first?.name, "Synthetic integration")
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(tasks.first?.elapsedSeconds), 30)

        let paused = try await request(port, "/timer/pause", method: "POST")
        let pausedState = try paused.decode(TimerState.self)
        XCTAssertFalse(pausedState.isRunning)
        XCTAssertNil(pausedState.activeTask)
        XCTAssertNil(visibleActiveID)
        XCTAssertGreaterThanOrEqual(pausedState.totalElapsedSeconds, 30)

        let pausedAgain = try await request(port, "/timer/pause", method: "POST")
        XCTAssertEqual(try pausedAgain.decode(TimerState.self).totalElapsedSeconds, pausedState.totalElapsedSeconds)
        let resumed = try await request(port, "/timer/resume", method: "POST")
        XCTAssertEqual(try resumed.decode(TimerState.self).activeTask?.id, active.id)
        XCTAssertEqual(visibleActiveID, active.id)
        let resumedAt = store.activeTaskStartTime
        let resumedAgain = try await request(port, "/timer/resume", method: "POST")
        XCTAssertEqual(resumedAgain.status, 200)
        XCTAssertEqual(store.activeTaskStartTime, resumedAt)
    }

    func testHTTPDeleteByUUIDPreservesOtherTasksAndStopsTheTimerForTheActiveTask() async throws {
        let store = try makeStore()
        let active = store.createTask(named: "Synthetic duplicate")
        let inactive = store.createTask(named: active.name)
        store.startTask(id: active.id)
        let startedAt = store.activeTaskStartTime
        let (server, port) = try await startAPI(store)
        defer { server.stop() }

        let denied = try await request(port, "/tasks/\(active.id)", method: "DELETE", token: nil)
        XCTAssertEqual(denied.status, 401)
        XCTAssertEqual(store.tasks.map(\.id), [active.id, inactive.id])

        let deletedInactive = try await request(port, "/tasks/\(inactive.id)", method: "DELETE")
        XCTAssertEqual(deletedInactive.status, 200)
        XCTAssertEqual(try deletedInactive.decode(DeletedTask.self).id, inactive.id)
        XCTAssertEqual(store.tasks.map(\.id), [active.id])
        XCTAssertEqual(store.activeTaskStartTime, startedAt)

        let deletedActive = try await request(port, "/tasks/\(active.id)", method: "DELETE")
        XCTAssertEqual(deletedActive.status, 200)
        let deleted = try deletedActive.decode(DeletedTask.self)
        XCTAssertEqual(deleted.id, active.id)
        XCTAssertEqual(deleted.name, active.name)
        XCTAssertNil(store.activeTaskID)
        XCTAssertNil(store.activeTaskStartTime)
        XCTAssertEqual(store.getPersistedTasks()?.count, 0)

        let list = try await request(port, "/tasks")
        XCTAssertTrue(try list.decode([TaskState].self).isEmpty)
        let repeated = try await request(port, "/tasks/\(active.id)", method: "DELETE")
        XCTAssertEqual(repeated.status, 404)
        XCTAssertEqual(try repeated.decode(APIError.self).error.code, "task_not_found")
    }

    func testHTTPClearEmptiesTheListAndTimerInOneRequest() async throws {
        let store = try makeStore()
        store.replaceTasks(from: "- Synthetic paused\n- Synthetic active")
        store.startTask(id: store.tasks[0].id)
        store.pauseActiveTask()
        store.startTask(id: store.tasks[1].id)
        let (server, port) = try await startAPI(store)
        defer { server.stop() }

        let denied = try await request(port, "/tasks", method: "DELETE", token: "wrong")
        XCTAssertEqual(denied.status, 401)
        XCTAssertEqual(store.tasks.count, 2)

        let removed = try await request(port, "/tasks", method: "DELETE")
        XCTAssertEqual(removed.status, 200)
        XCTAssertEqual(try removed.decode([String: Int].self), ["deletedCount": 2])
        XCTAssertEqual(store.getPersistedTasks()?.count, 0)
        XCTAssertEqual(store.itemSymbol, "")
        XCTAssertNil(store.getLastPausedTaskID())

        let list = try await request(port, "/tasks")
        XCTAssertTrue(try list.decode([TaskState].self).isEmpty)
        let resumed = try await request(port, "/timer/resume", method: "POST")
        XCTAssertFalse(try resumed.decode(TimerState.self).isRunning)
        XCTAssertNil(store.activeTaskStartTime)

        let empty = try await request(port, "/tasks", method: "DELETE")
        XCTAssertEqual(empty.status, 200)
        XCTAssertEqual(try empty.decode([String: Int].self), ["deletedCount": 0])
    }

    func testConcurrentCreateOrStartUsesOneTaskAndPreservesOrdinaryDuplicates() async throws {
        let store = try makeStore()
        let (server, port) = try await startAPI(store)
        defer { server.stop() }

        let results = try await withThrowingTaskGroup(of: (Int, UUID).self) { group in
            for _ in 0..<12 {
                group.addTask {
                    let result = try await Self.request(port, "/tasks", method: "POST", json: [
                        "name": "Synthetic concurrent task", "start": true, "reuseExisting": true
                    ])
                    return (result.status, try result.decode(TaskState.self).id)
                }
            }

            var results: [(Int, UUID)] = []
            for try await result in group { results.append(result) }
            return results
        }

        let createdID = try XCTUnwrap(results.first?.1)
        XCTAssertEqual(results.map(\.0).sorted(), Array(repeating: 200, count: 11) + [201])
        XCTAssertEqual(Set(results.map(\.1)), [createdID])
        XCTAssertEqual(store.tasks.map(\.id), [createdID])
        XCTAssertEqual(store.activeTaskID, createdID)

        let duplicate = try await request(port, "/tasks", method: "POST",
                                          json: ["name": "Synthetic concurrent task"])
        XCTAssertEqual(duplicate.status, 201)
        XCTAssertNotEqual(try duplicate.decode(TaskState.self).id, createdID)
        XCTAssertEqual(store.tasks.count, 2)

        let conflict = try await request(port, "/tasks", method: "POST", json: [
            "name": "Synthetic concurrent task", "start": true, "reuseExisting": true
        ])
        XCTAssertEqual(conflict.status, 409)
        XCTAssertEqual(try conflict.decode(APIError.self).error.code, "ambiguous_name")
        XCTAssertEqual(store.tasks.count, 2)
        XCTAssertEqual(store.activeTaskID, createdID)
    }

    func testHTTPErrorsDoNotMutateTasks() async throws {
        let store = try makeStore()
        let (server, port) = try await startAPI(store)
        defer { server.stop() }

        let unauthorized = try await request(port, "/tasks", method: "POST",
                                             json: ["name": "Synthetic unauthorized"], token: "wrong")
        XCTAssertEqual(unauthorized.status, 401)
        XCTAssertEqual(try unauthorized.decode(APIError.self).error.code, "unauthorized")

        let missingToken = try await request(port, "/status", token: nil)
        XCTAssertEqual(missingToken.status, 401)

        let badName = try await request(port, "/tasks", method: "POST", json: ["name": "   "])
        XCTAssertEqual(badName.status, 400)
        XCTAssertEqual(try badName.decode(APIError.self).error.code, "invalid_name")

        let badJSON = try await request(port, "/tasks", method: "POST", json: ["start": "yes"])
        XCTAssertEqual(badJSON.status, 400)
        XCTAssertEqual(try badJSON.decode(APIError.self).error.code, "invalid_json")

        let largeBody = try await request(port, "/tasks", method: "POST",
                                          json: ["name": String(repeating: "a", count: 17_000)])
        XCTAssertEqual(largeBody.status, 413)

        let noContentType = try await request(port, "/tasks", method: "POST")
        XCTAssertEqual(noContentType.status, 415)

        let noRoute = try await request(port, "/unknown")
        XCTAssertEqual(noRoute.status, 404)
        XCTAssertEqual(try noRoute.decode(APIError.self).error.code, "route_not_found")

        let noTask = try await request(port, "/tasks/\(UUID())/start", method: "POST")
        XCTAssertEqual(noTask.status, 404)
        XCTAssertEqual(try noTask.decode(APIError.self).error.code, "task_not_found")

        let wrongMethod = try await request(port, "/timer/pause")
        XCTAssertEqual(wrongMethod.status, 405)
        XCTAssertEqual(wrongMethod.headers.value(forHTTPHeaderField: "Allow"), "POST")
        XCTAssertTrue(store.tasks.isEmpty)
        XCTAssertNil(store.activeTaskID)
    }

    func testListenerReportsAnOccupiedPort() async throws {
        let store = try makeStore()
        let (first, port) = try await startAPI(store)
        defer { first.stop() }

        let second = try LoopbackHTTPServer(port: port)
        defer { second.stop() }
        let event = try await listen(second, handle: { _ in .json("unused") })
        guard case .failed(let reason) = event else {
            return XCTFail("The second listener should fail while the port is occupied")
        }
        XCTAssertFalse(reason.isEmpty)
        let result = try await request(port, "/status")
        XCTAssertEqual(result.status, 200)
    }

    private func makeStore() throws -> TaskStore {
        let suite = "ClipTimer.AutomationTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        return TaskStore(userDefaults: defaults)
    }

    private func startAPI(_ store: TaskStore) async throws -> (LoopbackHTTPServer, UInt16) {
        let server = try LoopbackHTTPServer(port: 0)
        let api = AutomationAPI(store: store)
        let event = try await listen(server) { api.handle($0, token: Self.fixtureToken) }
        guard case .listening(let port) = event else {
            server.stop()
            XCTFail("Could not start the test listener: \(event)")
            throw URLError(.cannotConnectToHost)
        }
        return (server, port)
    }

    private func listen(_ server: LoopbackHTTPServer,
                        handle: @escaping @MainActor @Sendable (HTTPRequest) -> HTTPResponse) async throws -> LoopbackHTTPServer.Event {
        let ready = expectation(description: "HTTP listener reports its state")
        var event: LoopbackHTTPServer.Event?
        server.start(onEvent: { update in
            _Concurrency.Task { @MainActor in
                guard event == nil else { return }
                event = update
                ready.fulfill()
            }
        }, handle: handle)
        await fulfillment(of: [ready], timeout: 5)
        return try XCTUnwrap(event)
    }

    private struct Result {
        let headers: HTTPURLResponse
        let data: Data

        var status: Int { headers.statusCode }
        func decode<T: Decodable>(_ type: T.Type) throws -> T {
            try JSONDecoder().decode(type, from: data)
        }
    }

    private struct TimerState: Decodable {
        let isRunning: Bool
        let activeTask: TaskState?
        let totalElapsedSeconds: Double
    }

    private struct TaskState: Decodable {
        let id: UUID
        let name: String
        let elapsedSeconds: Double
        let isActive: Bool
    }

    private struct DeletedTask: Decodable {
        let id: UUID
        let name: String
    }

    private struct APIError: Decodable {
        let error: Detail

        struct Detail: Decodable {
            let code: String
        }
    }

    nonisolated private static let fixtureToken = "synthetic-token"

    private func request(_ port: UInt16, _ path: String, method: String = "GET",
                         json: [String: any Sendable]? = nil, token: String? = fixtureToken) async throws -> Result {
        try await Self.request(port, path, method: method, json: json, token: token)
    }

    nonisolated private static func request(_ port: UInt16, _ path: String, method: String = "GET",
                                           json: [String: any Sendable]? = nil,
                                           token: String? = fixtureToken) async throws -> Result {
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/api/v1\(path)"))
        var request = URLRequest(url: url, timeoutInterval: 5)
        request.httpMethod = method
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let json {
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        return Result(headers: try XCTUnwrap(response as? HTTPURLResponse), data: data)
    }
}
