import Observation

/// Calls `onChange` every time anything read inside `read` changes, until the returned
/// handle is cancelled (or deallocated). `onChange` runs on the main actor after the change.
@MainActor
final class ObservationLoop {
    private var isCancelled = false

    init(read: @escaping @MainActor () -> Void, onChange: @escaping @MainActor () -> Void) {
        track(read: read, onChange: onChange)
    }

    func cancel() { isCancelled = true }

    deinit { isCancelled = true }

    private func track(read: @escaping @MainActor () -> Void, onChange: @escaping @MainActor () -> Void) {
        guard !isCancelled else { return }
        withObservationTracking(read) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, !self.isCancelled else { return }
                onChange()
                self.track(read: read, onChange: onChange)
            }
        }
    }
}
