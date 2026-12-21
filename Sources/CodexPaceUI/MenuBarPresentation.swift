import Combine
import Foundation

/// Own the live model without invalidating every scene on each clock tick.
@MainActor
public final class MenuBarPresentation: ObservableObject {
    public let model: PaceViewModel
    @Published public private(set) var label: (text: String, accessibilityLabel: String)
    private var subscription: AnyCancellable?
    private var scheduled = false

    public init(model: PaceViewModel) {
        self.model = model
        label = model.menuBarLabel
        subscription = model.objectWillChange.sink { [weak self] in
            self?.scheduleUpdate()
        }
    }

    private func scheduleUpdate() {
        // objectWillChange precedes the write. Read once after the entire batch.
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            scheduled = false
            let current = model.menuBarLabel
            if current != label { label = current }
        }
    }
}
