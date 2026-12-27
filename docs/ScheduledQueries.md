# Scheduled queries

On Host, tap the calendar beside Send to schedule the current query. Choose Once,
Hourly, Daily, or Weekly and the earliest next run time. The schedule saves the
complete URL, enabled tool order, and every effective tool option, including
saved defaults and next-query overrides. Creating a schedule does not run the
query or clear its draft. Hidden tools are included; disabled and excluded tools
are excluded. Later changes to defaults do not change existing schedules.

Automatically Add New Tools is off by default. When enabled, a schedule includes
tools introduced after its captured catalog, using factory settings. It does not
re-enable tools that existed but were excluded when the schedule was created.
New paid tools can increase the cost, and every run checks the current estimate.

Open History on Host and choose Schedules in the navigation title control to
change timing, pause, resume, or delete a schedule. Tap a schedule to edit it, or use Edit or swipe to
delete. Settings → Host → Scheduled Queries also opens this tab. Saved query
timing and run status stay current if a query runs while its editor is open;
explicit timing and enable/disable edits are preserved. Saved query
settings can be inspected. To change the captured query settings, create a new
schedule from the desired Host configuration.

Schedules are stored in an atomic local JSON file, excluded from iCloud backups,
and executed by this app using
BGTaskScheduler background processing, or a timer while the app is active.
There is no remote scheduler or push notification trigger. Query requests still
use the existing network providers, gateway, and credit wallet. Results use the
existing Host History store and its existing iCloud behavior; schedules do not
sync to another device.

iOS chooses when to grant background processing time. The selected time is an
earliest start, not a precise alarm. Runs may be delayed substantially. Background
App Refresh must be enabled, and force-quitting the app prevents background runs
until it is reopened. Opening the app runs due queries. Missed repetitions are
coalesced into one run, and the next future occurrence retains the schedule's
calendar cadence. Background scheduling failures are shown in the schedules list.
Daily and weekly repeats retain their intended local clock time across daylight
saving changes. A time in the spring gap shifts forward for that occurrence,
then returns to the intended time on later dates. The recurrence anchor is saved
locally and resets when you edit the next run or repeat frequency.

Creating a schedule does not require credits. Runs whose selected tools cost no
NetUtils credits, including eligible cached queries and tools using personal API
keys, do not refresh or require a wallet balance. When you remove a personal key,
NetUtils warns you if enabled schedules will use credits for that provider.
Those schedules remain enabled. Runs with paid tools refresh the
credit balance and compare it with the total current cost of their saved options.
Unavailable or insufficient balances skip the entire paid occurrence, including
any free tools selected alongside paid tools. No purchase prompt appears.
A recurring schedule tries again at its next occurrence; a one-time
schedule becomes inactive after its attempt. Existing per-request wallet
reservations still prevent overspending if another lookup spends credits during
a run. Runs use fresh section models and do not replace interactive Host results.

Each attempt advances and atomically persists the schedule before issuing queries, so app
termination does not replay that occurrence and risk duplicate charges. Expired
or cancelled runs are marked Interrupted and do not save partial results or send
completion notifications. Successfully finished runs save a history snapshot;
individual tool failures appear as Completed with tool errors. Credit skips,
interruptions, and history-save failures are recorded in the schedule details.
If local schedule storage cannot be written, the app does not start the query.

Settings → Notifications → Scheduled Query Completed controls completion
notifications, off by default. Turning it on requests iOS notification permission.
Completion notifications are sent only after results are saved; tool errors are
called out. Queries skipped for credits use the separate Needs Credits setting.
If permission is denied, the settings screen links to iOS notification settings.

Settings → Notifications → Scheduled Query Needs Credits controls local alerts
when the balance is empty or too low for a scheduled query's paid tools. It is off
by default and requests iOS notification permission when enabled. An alert names the host,
explains that the query was skipped, and asks the user to add credits and review
the schedule. If credits become insufficient during execution, available results
are saved and the alert explains that some tools could not run. Each occurrence
sends at most one result alert; a credit alert takes priority over completion
when both settings are enabled. An unavailable balance is not reported as an
empty balance. Cancelled attempts do not notify, and adding credits does not
automatically retry a skipped occurrence.

Settings → Notifications → Scheduled Query Overdue is a separate opt-in reminder
to open NetUtils if iOS has not started a scheduled attempt. The default delay is
5 minutes after the scheduled time; 15, 30, and 60 minutes are also available.
The app queues a one-time local notification in advance, so delivery does not
require the query's background task to run. iOS notification permissions, Focus,
and delivery settings still apply. No server or push service is used. See
[Apple's local notification documentation](https://developer.apple.com/documentation/usernotifications/scheduling-a-notification-locally-from-your-app).

Starting a scheduled attempt clears its pending or delivered reminder, including
attempts skipped for insufficient or unavailable credits. Changing timing updates
the reminder; pausing, deleting, or disabling reminders removes it. Each schedule
has only its next occurrence queued, so a missed week does not produce seven
reminders. Opening the app coalesces missed queries into one attempt and queues
the next future reminder. Reminders already delivered are not reissued for the
same occurrence. The app prioritizes the earliest reminders within iOS's pending
notification capacity.
Reminder dates use an explicit Gregorian calendar and UTC time zone so the same
deadline applies when the device uses another calendar, including Buddhist or Hebrew.

Queries that start while the app is open acquire a finite iOS background execution
allowance before consuming the occurrence. Leaving the app lets that query finish,
save history, and notify within the allowance; further due queries wait for a
background processing opportunity. Expiration still interrupts the attempt. If
iOS cannot grant an allowance, the occurrence remains due.

`ScheduledQueryTests` covers configuration snapshots, future tool selection,
local persistence, repeat coalescing, daylight saving transitions, credit gating
before tool calls, history failure, concurrent wakeups, cancellation, credit-alert
preferences, and notification permission. Reminder tests cover timing, settings, cancellation
before an attempt, missed repeats, and stale asynchronous notification updates.
Real background launch timing requires a physical
device and normal usage; simulator tests cannot validate iOS scheduling policy.

[Watch the simulator walkthrough](ui-previews/scheduled-queries/walkthrough.mp4)
to see schedule creation, automatic new tools, the History / Schedules title control,
editing, deletion, and notification settings.

Simulator screenshots: [query bar](ui-previews/scheduled-queries/query-bar.png),
[schedule editor](ui-previews/scheduled-queries/schedule.png),
[history header](ui-previews/scheduled-queries/history.png),
[paused schedule](ui-previews/scheduled-queries/paused.png), and
[notification settings](ui-previews/scheduled-queries/notifications.png).
