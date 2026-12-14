import Foundation

@MainActor
struct AutomationAPI {
    let store: TaskStore

    private struct TaskState: Encodable {
        let id: String
        let name: String
        let elapsedSeconds: TimeInterval
        let isActive: Bool

        @MainActor
        init(_ task: Task, store: TaskStore, at now: Date) {
            id = task.id.uuidString.lowercased()
            name = task.name
            elapsedSeconds = store.currentElapsed(for: task, at: now)
            isActive = store.activeTaskID == task.id
        }
    }

    private struct TimerState: Encodable {
        let isRunning: Bool
        let activeTask: TaskState?
        let totalElapsedSeconds: TimeInterval

        func encode(to encoder: Encoder) throws {
            var fields = encoder.container(keyedBy: CodingKeys.self)
            try fields.encode(isRunning, forKey: .isRunning)
            try fields.encode(activeTask, forKey: .activeTask)
            try fields.encode(totalElapsedSeconds, forKey: .totalElapsedSeconds)
        }

        private enum CodingKeys: String, CodingKey {
            case isRunning, activeTask, totalElapsedSeconds
        }
    }

    private struct CreateTask: Decodable {
        let name: String
        let start: Bool?
        let reuseExisting: Bool?
    }

    private struct DeletedTask: Encodable {
        let id: String
        let name: String
    }

    func handle(_ request: HTTPRequest, token: String) -> HTTPResponse {
        guard isAuthorized(request.headers["authorization"], token: token) else {
            return .error(.unauthorized, code: "unauthorized", message: "A valid Bearer token is required.",
                          headers: ["WWW-Authenticate": "Bearer"])
        }

        switch (request.method, request.path) {
        case ("GET", "/api/v1/status"):
            return timerState()
        case ("GET", "/api/v1/tasks"):
            let now = Date()
            return .json(store.tasks.map { TaskState($0, store: store, at: now) })
        case ("POST", "/api/v1/tasks"):
            return createTask(request)
        case ("DELETE", "/api/v1/tasks"):
            return .json(["deletedCount": store.clearAllTasks()])
        case ("POST", "/api/v1/timer/pause"):
            store.pauseActiveTask(trigger: "HTTP API")
            return timerState()
        case ("POST", "/api/v1/timer/resume"):
            store.resumePausedTask()
            return timerState()
        case (_, "/api/v1/status"):
            return methodNotAllowed("GET")
        case (_, "/api/v1/tasks"):
            return methodNotAllowed("GET, POST, DELETE")
        case (_, "/api/v1/timer/pause"), (_, "/api/v1/timer/resume"):
            return methodNotAllowed("POST")
        default:
            let path = request.path.split(separator: "/", omittingEmptySubsequences: false)
            guard path.count == 5 || (path.count == 6 && path[5] == "start"),
                  path[1...3].elementsEqual(["api", "v1", "tasks"]) else {
                return .error(.notFound, code: "route_not_found", message: "Unknown endpoint.")
            }
            let method = path.count == 5 ? "DELETE" : "POST"
            guard request.method == method else { return methodNotAllowed(method) }
            guard let id = UUID(uuidString: String(path[4])) else {
                return .error(.badRequest, code: "invalid_id", message: "Provide a task UUID.")
            }
            guard let task = store.tasks.first(where: { $0.id == id }) else {
                return .error(.notFound, code: "task_not_found", message: "Task not found.")
            }
            if method == "DELETE" {
                store.delete(task)
                return .json(DeletedTask(id: id.uuidString.lowercased(), name: task.name))
            }
            return taskResponse(task, start: true, status: .ok)
        }
    }

    private func createTask(_ request: HTTPRequest) -> HTTPResponse {
        let mediaType = request.headers["content-type"]?.split(separator: ";").first?
            .trimmingCharacters(in: .whitespaces).lowercased()
        guard mediaType == "application/json" else {
            return .error(.unsupportedMediaType, code: "unsupported_media_type",
                          message: "Send the request as application/json.")
        }
        guard let input = try? JSONDecoder().decode(CreateTask.self, from: request.body) else {
            return .error(.badRequest, code: "invalid_json", message: "Provide a JSON object with a task name.")
        }
        let name = input.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.rangeOfCharacter(from: .newlines) == nil else {
            return .error(.badRequest, code: "invalid_name", message: "Provide a nonempty, single-line task name.")
        }

        if input.reuseExisting == true {
            let matches = store.tasks.filter { $0.name == name }
            if matches.count > 1 {
                return .error(.conflict, code: "ambiguous_name", message: "Several tasks have that name. Use a UUID.")
            }
            if let existing = matches.first {
                return taskResponse(existing, start: input.start == true, status: .ok)
            }
        }

        let task = store.createTask(named: name)
        return taskResponse(task, start: input.start == true, status: .created)
    }

    private func taskResponse(_ task: Task, start: Bool, status: HTTPResponse.Status) -> HTTPResponse {
        if start { store.startTask(id: task.id) }
        return .json(TaskState(task, store: store, at: Date()), status: status)
    }

    private func timerState() -> HTTPResponse {
        let now = Date()
        let active = store.activeTask.map { TaskState($0, store: store, at: now) }
        return .json(TimerState(isRunning: active != nil, activeTask: active, totalElapsedSeconds: store.totalElapsed(at: now)))
    }

    private func methodNotAllowed(_ methods: String) -> HTTPResponse {
        .error(.methodNotAllowed, code: "method_not_allowed", message: "Method not allowed.", headers: ["Allow": methods])
    }

    private func isAuthorized(_ header: String?, token: String) -> Bool {
        guard let parts = header?.split(separator: " "), parts.count == 2,
              parts[0].lowercased() == "bearer", parts[1].utf8.count == token.utf8.count else {
            return false
        }
        return zip(parts[1].utf8, token.utf8).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
}
