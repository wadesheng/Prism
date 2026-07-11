import Testing

@Suite("Explicit performance assertion gate")
struct PerformanceAssertionGateTests {
    @Test("Only exact opt-in enables environment-sensitive performance thresholds")
    func exactOptInOnly() {
        #expect(!PerformanceAssertionGate.isEnabled(environment: [:]))
        #expect(!PerformanceAssertionGate.isEnabled(environment: [
            PerformanceAssertionGate.environmentKey: "0"
        ]))
        #expect(!PerformanceAssertionGate.isEnabled(environment: [
            PerformanceAssertionGate.environmentKey: "true"
        ]))
        #expect(PerformanceAssertionGate.isEnabled(environment: [
            PerformanceAssertionGate.environmentKey: "1"
        ]))
    }
}
