import Foundation

// MARK: - Task-list checkboxes

extension MarkdownWebController {

    /// A tick asked of `toggleCheckbox` that has not answered yet.
    struct PendingToggle {
        let offset: Int
        let checked: Bool
        /// The render that drew its checkbox: a later one drew the file afresh.
        let render: Int
        /// Whether the page says it is still saving.
        var slow = false
    }

    /// Handles a toggleCheckbox action posted from JS. Exposed for testing.
    /// A fast save shows nothing. One that has not answered by
    /// `slowSaveDelay` says it is still saving, and turns green if it then
    /// saves. A failure, or no answer by `saveTimeout`, reverts the checkbox
    /// and says why. When the file has changed since the page was rendered,
    /// renders it again.
    func handleToggleCheckbox(offset: Int, checked: Bool) {
        lastToggleID += 1
        let id = lastToggleID
        pendingToggles[id] = PendingToggle(offset: offset, checked: checked, render: renderCount)
        schedule(slowSaveDelay) { [weak self] in self?.toggleIsSlow(id) }
        schedule(saveTimeout) { [weak self] in self?.finishToggle(id, with: .failed(.helperDidntAnswer)) }
        toggleCheckbox(offset, checked) { [weak self] result in
            self?.finishToggle(id, with: result)
        }
    }

    private func toggleIsSlow(_ id: Int) {
        guard pendingToggles[id] != nil else { return }
        pendingToggles[id]?.slow = true
        show(PageNotice(id: "tick \(id)", kind: .waiting, text: "Still saving the tick…", lasting: true))
    }

    /// The one answer a tick gets: the first of its reply and its timeout.
    private func finishToggle(_ id: Int, with result: CheckboxToggleResult) {
        guard let toggle = pendingToggles.removeValue(forKey: id) else { return }
        let noticeID = "tick \(id)"
        switch result {
        case .toggled:
            if toggle.slow {
                show(PageNotice(id: noticeID, kind: .cleared, text: "Saved", detail: "it just took a while"))
            }
        case .stale:
            if toggle.slow { dismissNotice(id: noticeID) }
            reloadContent()
        case .failed(let error):
            // A render since the click drew the file as it is: nothing to revert.
            if toggle.render == renderCount {
                runInPage("window.__mdqlRevertCheckbox && window.__mdqlRevertCheckbox(offset, checked)",
                          ["offset": toggle.offset, "checked": toggle.checked])
            }
            show(PageNotice(id: noticeID, kind: .failed, text: "Tick not saved", detail: error.reason))
        }
    }
}
