/// What the UI and alert engine should see when the session reports `reported`.
/// A host that failed stays `.unreachable` while ssh retries, so its card keeps showing the
/// error instead of flickering to "Connecting" on every backoff attempt.
public func visibleState(current: HostState, reported: HostState) -> HostState {
    if current == .unreachable && reported == .connecting { return .unreachable }
    return reported
}
