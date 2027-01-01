import Foundation

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

private func apiSession(seconds: Int = 600) -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.httpShouldSetCookies = false
    config.urlCredentialStorage = nil
    config.timeoutIntervalForRequest = 120
    config.timeoutIntervalForResource = TimeInterval(seconds)
    return URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
}

private func requireSuccess(_ response: URLResponse) throws {
    guard let http = response as? HTTPURLResponse else {
        throw ProviderError.transport("The API did not return an HTTP response.")
    }
    guard (200..<300).contains(http.statusCode) else { throw ProviderError.remoteStatus(http.statusCode) }
}

extension ProviderClient {
    func apiModels(_ endpoint: OpenAIEndpoint) async throws -> [ProviderModel] {
        let session = apiSession()
        defer { session.invalidateAndCancel() }
        let request = try makeAPIRequest(endpoint, path: ["models"]).request
        do {
            let (data, response) = try await session.data(for: request)
            try requireSuccess(response)
            guard let models = try decodeProviderJSON(data)["data"].array else {
                throw ProviderError.protocolFailure("The API did not return a model catalog.")
            }
            return models.compactMap { model in
                guard let id = model["id"].string else { return nil }
                return ProviderModel(id: id, displayName: id, efforts: [],
                                     defaultEffort: nil, supportsImages: nil, isDefault: false)
            }
        } catch let error as ProviderError {
            throw error
        } catch {
            try Task.checkCancellation()
            throw ProviderError.transport("Could not read the API model catalog.")
        }
    }

    private func makeAPIRequest(_ endpoint: OpenAIEndpoint, path: [String]) throws -> (request: URLRequest, label: String?) {
        let (key, label) = try apiKeys.credential(for: endpoint)
        let url = path.reduce(endpoint.baseURL) { $0.appendingPathComponent($1) }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        return (request, label)
    }

    func runAPI(
        _ request: ProviderRequest, _ endpoint: OpenAIEndpoint, _ emitter: ProviderEmitter,
        handleTool: ProviderToolHandler?
    ) async throws {
        guard let model = request.model else {
            throw ProviderError.invalidRequest("Select an API model.")
        }
        let (transportRequest, label) = try makeAPIRequest(endpoint, path: ["chat", "completions"])
        let session = apiSession(seconds: request.answerSeconds)
        defer { session.invalidateAndCancel() }
        try await withTaskCancellationHandler {
            try await runAPIExchange(request, model: model, accountLabel: label, transportRequest: transportRequest, session: session,
                                     emitter: emitter, handleTool: handleTool)
        } onCancel: {
            session.invalidateAndCancel()
        }
    }

    private func runAPIExchange(
        _ request: ProviderRequest, model: String, accountLabel: String?, transportRequest: URLRequest, session: URLSession,
        emitter: ProviderEmitter, handleTool: ProviderToolHandler?
    ) async throws {
        var messages: [ProviderJSON] = []
        if !request.instructions.isEmpty {
            messages.append(.object(["role": .string("system"), "content": .string(request.instructions)]))
        }
        messages.append(.object(["role": .string("user"), "content": .array(request.input.map { item in
            switch item {
            case .text(let value): return .object(["type": .string("text"), "text": .string(value)])
            case .image(let image):
                return .object(["type": .string("image_url"), "image_url": .object(["url": .string(image.dataURL)])])
            }
        })]))
        var execution: ProviderExecution?
        var meter = APIMeter()
        var output: [String] = []
        var handledCalls: [String: ProviderToolResult] = [:]
        for _ in 0..<16 {
            try Task.checkCancellation()
            var fields: [String: ProviderJSON] = [
                "model": .string(model), "messages": .array(messages), "stream": .bool(true)
            ]
            if request.route == .openAICompatible(.openAI) {
                fields["stream_options"] = .object(["include_usage": .bool(true)])
            }
            if let effort = request.effort { fields["reasoning_effort"] = .string(effort) }
            if !request.tools.isEmpty {
                fields["tools"] = .array(request.tools.map { tool in
                    .object(["type": .string("function"), "function": .object([
                        "name": .string(tool.name), "description": .string(tool.description),
                        "parameters": tool.inputSchema
                    ])])
                })
            }
            var urlRequest = transportRequest
            urlRequest.httpMethod = "POST"
            urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
            urlRequest.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            let payload = try encodeProviderJSON(.object(fields))
            urlRequest.httpBody = payload
            emitter.yield(.request(.init(requestID: request.id, route: request.route, boundary: .apiChatCompletion,
                                        payload: payload)))
            meter.start(model)
            emitter.yield(.usage(meter.slices))
            var reply = APIReply()
            do {
                let (responseBytes, response) = try await session.bytes(for: urlRequest)
                try requireSuccess(response)
                for try await line in responseBytes.lines {
                    try Task.checkCancellation()
                    guard line.hasPrefix("data:") else { continue }
                    let data = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                    if data == "[DONE]" { break }
                    let chunk = try decodeProviderJSON(Data(data.utf8))
                    let delta = try reply.consume(chunk)
                    if chunk["usage"] != .null {
                        meter.receive(chunk["usage"], model: reply.model ?? model)
                        emitter.yield(.usage(meter.slices))
                    }
                    if let actualModel = reply.model, execution?.model != actualModel {
                        let value = ProviderExecution(
                            requestID: request.id, route: request.route, model: actualModel, effort: request.effort,
                            sessionID: nil, turnID: reply.id, accountLabel: accountLabel
                        )
                        execution = value
                        emitter.yield(.started(value))
                    }
                    if let delta, !delta.isEmpty { emitter.yield(.textDelta(delta)) }
                }
            } catch let error as ProviderError {
                throw error
            } catch {
                try Task.checkCancellation()
                throw ProviderError.transport("The API stream closed unexpectedly.")
            }

            guard let execution, let reason = reply.finishReason else {
                throw ProviderError.protocolFailure("The API stream ended before completing a reply.")
            }
            if !reply.text.isEmpty { output.append(reply.text) }
            if reason != "tool_calls" {
                guard reply.calls.isEmpty else {
                    throw ProviderError.protocolFailure("The API ended with an incomplete tool call.")
                }
                emitter.yield(.completed(.init(execution: execution, text: output.joined(separator: "\n\n"),
                                              finishReason: reason, reportedTokens: meter.slices.reportedTotal)))
                return
            }
            let calls = reply.calls.sorted { $0.key < $1.key }.map(\.value)
            guard !calls.isEmpty else { throw ProviderError.protocolFailure("The API omitted its tool calls.") }
            var toolMessages: [ProviderJSON] = []
            for entry in calls {
                guard !entry.id.isEmpty, !entry.name.isEmpty else {
                    throw ProviderError.protocolFailure("The API returned an invalid tool identity.")
                }
                let args = (try? decodeProviderJSON(Data(entry.arguments.utf8))) ?? .null
                let call = ProviderToolCall(requestID: request.id, id: entry.id, name: entry.name, arguments: args)
                let result: ProviderToolResult
                if let previous = handledCalls[call.id] {
                    result = previous
                } else {
                    result = try await respondToProviderTool(call, request: request, emitter: emitter, handler: handleTool)
                    handledCalls[call.id] = result
                }
                toolMessages.append(.object([
                    "role": .string("tool"), "tool_call_id": .string(call.id),
                    "content": .string(result.success ? result.text : "Operation failed. \(result.text)")
                ]))
            }
            messages.append(.object([
                "role": .string("assistant"), "content": reply.text.isEmpty ? .null : .string(reply.text),
                "tool_calls": .array(calls.map(\.wireValue))
            ]))
            messages += toolMessages
        }
        throw ProviderError.protocolFailure("The API reached the maximum number of tool rounds.")
    }
}

struct APIReply {
    struct Tool {
        var id = ""
        var name = ""
        var arguments = ""

        var wireValue: ProviderJSON {
            .object(["id": .string(id), "type": .string("function"),
                     "function": .object(["name": .string(name), "arguments": .string(arguments)])])
        }
    }

    var id: String?
    var model: String?
    var text = ""
    var finishReason: String?
    var calls: [Int64: Tool] = [:]

    mutating func consume(_ chunk: ProviderJSON) throws -> String? {
        guard chunk["error"] == .null, let choices = chunk["choices"].array else {
            throw ProviderError.protocolFailure("The API returned an invalid streamed completion.")
        }
        id = id ?? chunk["id"].string
        model = model ?? chunk["model"].string
        guard let choice = choices.first(where: { $0["index"].integer == 0 }) else { return nil }
        let delta = choice["delta"]
        for call in delta["tool_calls"].array ?? [] {
            guard let index = call["index"].integer, index >= 0 else {
                throw ProviderError.protocolFailure("The API returned an unindexed tool call.")
            }
            if let id = call["id"].string { calls[index, default: Tool()].id = id }
            if let part = call["function"]["name"].string { calls[index, default: Tool()].name += part }
            if let part = call["function"]["arguments"].string { calls[index, default: Tool()].arguments += part }
        }
        if let reason = choice["finish_reason"].string { finishReason = reason }
        if let increment = delta["content"].string {
            text += increment
            return increment
        }
        return nil
    }
}
