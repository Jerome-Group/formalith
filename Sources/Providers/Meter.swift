import Foundation

extension TokenUsage {
    init(codex value: ProviderJSON, model: String) {
        self.init(model: model, input: value["inputTokens"].integer, cached: value["cachedInputTokens"].integer,
                  writes: value["cacheWriteInputTokens"].integer, output: value["outputTokens"].integer,
                  reasoning: value["reasoningOutputTokens"].integer, total: value["totalTokens"].integer)
    }

    init(api value: ProviderJSON, model: String) {
        let details = value["prompt_tokens_details"]
        self.init(model: model, input: value["prompt_tokens"].integer, cached: details["cached_tokens"].integer,
                  writes: details["cache_write_tokens"].integer, output: value["completion_tokens"].integer,
                  reasoning: value["completion_tokens_details"]["reasoning_tokens"].integer, total: value["total_tokens"].integer)
    }
}

struct CodexMeter {
    private(set) var slices: [TokenUsage] = []
    private var previous: TokenUsage?

    mutating func receive(_ message: ProviderJSON, model: String) {
        var total = TokenUsage(codex: message["total"], model: model)
        guard let count = total.count, count > 0, total != previous else { return }
        let last = TokenUsage(codex: message["last"], model: model)
        let fields: [KeyPath<TokenUsage, Int64?>] = [\.input, \.cached, \.writes, \.output, \.reasoning, \.count]
        if last.count != nil && fields.allSatisfy({ key in
            guard let cumulative = total[keyPath: key] else { return last[keyPath: key] == nil }
            guard let change = last[keyPath: key] else { return false }
            return (previous?[keyPath: key] ?? 0) + change == cumulative
        }) {
            slices.append(last)
        } else {
            total.combined = previous != nil || last != total
            slices = [total]
        }
        previous = TokenUsage(codex: message["total"], model: model)
    }
}

struct APIMeter {
    private(set) var slices: [TokenUsage] = []

    mutating func start(_ model: String) {
        slices.append(TokenUsage(model: model))
    }

    mutating func receive(_ message: ProviderJSON, model: String) {
        guard !slices.isEmpty else { return }
        let value = TokenUsage(api: message, model: model)
        if value.valid { slices[slices.count - 1] = value }
    }
}
