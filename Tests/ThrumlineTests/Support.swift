import Testing

// Small helpers over swift-testing's #expect that keep the assertions short.

func expectEqual<T: Equatable>(_ a: T, _ b: T, _ message: String = "",
                               sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(a == b, "\(message)", sourceLocation: sourceLocation)
}

func expectTrue(_ v: Bool, _ message: String = "", sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(v, "\(message)", sourceLocation: sourceLocation)
}

func expectGreater(_ a: Int, _ b: Int, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(a > b, sourceLocation: sourceLocation)
}

func expectThrows<T>(_ body: @autoclosure () throws -> T, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(throws: (any Error).self, sourceLocation: sourceLocation) { _ = try body() }
}
