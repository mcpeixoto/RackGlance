import SwiftUI
import RackCore

struct AlertRuleRow: View {
    @Binding var rule: AlertRule
    let hosts: [HostConfig]

    /// Whole minutes, which is all the UI offers; a seconds value from a hand-edited config is kept until changed.
    private var minutes: Binding<Int> {
        Binding(get: { Int((rule.forSeconds / 60).rounded()) }, set: { rule.forSeconds = TimeInterval($0 * 60) })
    }

    var body: some View {
        HStack(spacing: 6) {
            Toggle("Enabled", isOn: $rule.enabled).labelsHidden()
            Picker("Metric", selection: $rule.metric) {
                ForEach(MetricKey.alertable, id: \.self) { Text(Notifier.label($0)).tag($0) }
            }
            .labelsHidden()
            .frame(width: 130)
            Picker("Comparison", selection: $rule.comparison) {
                Text("above").tag(Comparison.above)
                Text("below").tag(Comparison.below)
            }
            .labelsHidden()
            .frame(width: 76)
            TextField("Threshold", value: $rule.threshold, format: .number)
                .labelsHidden()
                .frame(width: 56)
                .monospacedDigit()
            Stepper(value: minutes, in: 0...240) {
                Text("for \(minutes.wrappedValue) min").monospacedDigit()
            }
            Picker("Host", selection: $rule.hostID) {
                Text("All hosts").tag(UUID?.none)
                ForEach(hosts) { Text($0.name).tag(UUID?.some($0.id)) }
            }
            .labelsHidden()
            .frame(width: 100)
        }
        .opacity(rule.enabled ? 1 : 0.6)
    }
}
