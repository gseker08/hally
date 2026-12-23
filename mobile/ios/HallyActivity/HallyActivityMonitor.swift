import DeviceActivity
import Foundation
import ManagedSettings

/// Runs while Hally is closed. The daily schedule (ChildControls.startMonitoring) fires an event every few minutes of
/// use in the apps that count; each one updates today's count, closes the apps when the parents' limit is reached and
/// tells the server, so the parents see the minutes and extra time or bedtime arrives without opening Hally.
class HallyActivityMonitor: DeviceActivityMonitor {
    override func intervalDidStart(for activity: DeviceActivityName) {
        super.intervalDidStart(for: activity)
        // Named apps have their own schedules; the daily one starts the day for all of them.
        guard #available(iOS 16.0, *), activity == ChildControls.activity else { return }
        // A new day: the count starts again and yesterday's "time is up" opens. iOS also calls this when the schedule is
        // restarted during the day (a new limit or app selection); today's count and lock must survive that.
        ChildControls.startDayIfNew()
        ChildControls.apply()
        syncNow()
    }

    override func eventDidReachThreshold(_ event: DeviceActivityEvent.Name, activity: DeviceActivityName) {
        super.eventDidReachThreshold(event, activity: activity)
        guard #available(iOS 16.0, *) else { return }
        if ChildControls.recordNamed(event, activity: activity) {
            syncNow()
            return
        }
        // A restarted schedule sends its past events again; only a higher count matters.
        guard ChildControls.recordUsed(at: event) else { return }
        // Close at once, before asking the server (which can be slow or offline).
        ChildControls.apply()
        syncNow()
    }

    /// The extension may be stopped soon after a callback returns, so it waits (at most ~20 s) for the server.
    private func syncNow() {
        guard #available(iOS 16.0, *) else { return }
        let done = DispatchSemaphore(value: 0)
        Task {
            await ChildControls.sync()
            done.signal()
        }
        _ = done.wait(timeout: .now() + 20)
    }
}
