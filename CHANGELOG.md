# Changelog

Notable changes to the Wake SDK. Versions follow [Semantic Versioning](https://semver.org), except that until `1.0` a minor bump may contain breaking changes.

## 0.10.0-alpha.9 — 2026-12-11

- **`Wake.start(apiKey:dictionaryRevision:)` says which revision of the app's dictionary the build was written with,** as Wake's `save_dictionaries` returned it, and every event carries it. Wake compares the revisions two releases carry to show what a release changed on its dashboard. It's optional, and a debug or TestFlight build started without it logs an error saying so.

## 0.10.0-alpha.8 — 2026-12-08

- **A subscription's `$purchase` says when its period ends,** as `expires_at`, from the transaction's expiration date, a free trial's included. Wake divides each charge by the months it paid for to count monthly recurring revenue, so it no longer has to know each product's period from the app's notes.
- **A wrapping package can log through the SDK by name.** `@_spi(Wrapper) import Wake` gives a package like React Native's `Wake.setWrapper(name:version:)`, which uploads then carry in place of `swift`, `Wake.log(type:name:values:starts:ends:)`, `Wake.setState(_:)`, `Wake.setLogHandler(_:)`, which shows the SDK's messages in the package's own console too, and `Wake.purchase(transactionID:productID:starts:ends:)`, which reads the transaction back from StoreKit. An app's own code logs through its event enums as before.

## 0.10.0-alpha.7 — 2026-11-22

- **A number that isn't finite is dropped and its event kept.** A NaN or infinite value in an event or the app's state is left out with an error log, like any other value Wake can't store. Before, the whole event was lost.

## 0.10.0-alpha.6 — 2026-11-21

- **Each upload names the SDK that sent it,** as `sdk: "swift"`, so Wake can tell events from the Swift SDK apart from those of the Kotlin SDK and the React Native package.
- **The last upload before the app is suspended runs at the app's own priority,** instead of a background one.

## 0.10.0-alpha.5 — 2026-11-15

- **`Wake.purchase(transaction)` logs `$purchase`** from a verified StoreKit transaction: the product, what the buyer paid in their own currency, any offer like a free trial at zero, and the transaction IDs. `Wake.purchase(transaction, ends: WakeExperience.paywall)` also ends an experience, and `starts:` starts one, like other events. The same transaction logs once, and its event ID comes from the transaction, so copies of the same purchase share it. A refunded transaction isn't logged.
- **Event, experience and session IDs begin with the time they were made.** They are UUIDs of version 7, so Wake stores an app's events in time order and a question about a few days reads only those days. The install ID stays fully random.
- **`$appForegrounded` carries the app's state,** so every visit records it, even one with no experience in it. Call `Wake.state` before `Wake.start`: starting logs the launch's `$appForegrounded` straight away, with whatever state is provided by then.
- **Every event says what kind of device it came from** (phone, tablet, desktop, watch, TV or headset) **and how wide its screen is in points.** Wake stores the kind, and sorts phones, tablets and watches into compact, regular and large by the width, with phones that fold apart, so a question can compare phones with tablets or small screens with large ones.
- **Each upload says what the device's clock read as it left.** Wake compares that with its own clock and corrects event times from a device whose clock is wrong, which otherwise fall outside every period.

## 0.10.0-alpha.4 — 2026-11-07

- **`$appForegrounded`** records each time the app comes to the screen. Returning to the same screen fires no `.onAppear`, so a visit with no taps looked like no visit, with a session length of zero.
- **`$appForegrounded` and `$appBackgrounded` are interactions,** so they count as the user being active. `$appBackgrounded` now only fires if the app was on screen.

## 0.10.0-alpha.3 — 2026-11-07

- **A late end still counts.** An end that arrives after the 30-minute timeout now ends its attempt, unless the app was killed or a new attempt has started. Before this, someone who waited out a long timer and tapped Finish read as unfinished.

## 0.10.0-alpha.2 — 2026-11-07

- **Only interactions and views keep an experience open.** System events can happen with nobody looking, so a sync that keeps failing no longer holds a forgotten experience open past 30 minutes.

## 0.10.0-alpha — 2026-11-07

A new model, and a full break from earlier versions. It sends to Wake's new backend, so apps on 0.9.0 and earlier stay on the old one.

- **Events are typed enums that log themselves.** `WakeInteraction.waterPlantTapped.log()` and `WakeView.plantDetail.log(.appeared)` replace `Wake.log(_:)` and the generated `WakeEvents.swift`. There's no generated code.
- **Experiences.** `starts:` and `ends:` mark one attempt at something, and the SDK applies its ID to the events in between, with nesting and closing on its own.
- **App state.** `Wake.state` provides values attached to every event that starts or ends an experience.
- **Screen time is on every event,** as a running total. Screen-time properties, `Wake.productParamIDs` and carried values are gone.
- **Automatic events are `$firstLaunch` and `$appBackgrounded`.** `$session_start` and `$session_end` are gone, and every event still carries a session ID.
- **The event buffer appends to a file with a size cap,** so a large queue no longer slows logging. Failed uploads now wait out their retry delay, and the last upload as the app leaves the screen asks the system for time to finish.
- **Screen time ignores crashes and launches in the background.**

## 0.9.0 — 2026-10-24

- **Screen time counts from events.** A screen-time property's From is now an event — any you designed, or App install (`$first_launch`) and Session start (`$session_start`) — and counts from the latest time it was logged. `Wake.mark(_:)` and `Wake.StartingPoint` are gone: the events you already log are the starting lines. Regenerate `WakeEvents.swift` in Wake and remove your `Wake.mark` calls.
- **A feature's properties can travel with its later events.** A value passed on one event — a paywall's source, say — is attached to the feature's events that follow, so a purchase knows where its paywall was opened from without passing it again. The latest passing event wins, and values survive a relaunch. Comes with the regenerated file; call sites don't change.
- **Generated events are grouped by feature.** `Wake.log(.paywall.opened(source:))` instead of one flat list; type `Wake.log(.` to see your features. Comes with the regenerated file.
- **Event times are sent to the millisecond.** They used to be rounded to the second, which blurred the time between events logged close together. No code changes.

## 0.8.1 — 2026-10-16

- **The README's examples show the new key format.** New API keys start with `wake_`. Keys issued earlier keep working. No code changes.

## 0.8.0 — 2026-10-16

The first release as Wake.

- **Add the package from its new home:** `https://github.com/Wake-Analytics/WakeSDK.Swift.git`. The product and module are `Wake`, so `import Wake`.
- **Events are logged with `Wake.log(_:)`.** Each event is a value the generated file declares on `Wake.Event`: `Wake.log(.openedPaywall(source: "settings"))`, or `Wake.log(.openedLibrary)` for an event without properties. Starting points are marked the same way: `Wake.mark(.onboardingStarted)`. Regenerate `WakeEvents.swift` in Wake to get the new declarations.
- **Everything else moves from `SM` to `Wake`:** `Wake.start(apiKey:)`, `Wake.deleteData()`, `Wake.logLevel`, `Wake.productParamIDs` and the `Wake.debug…` identity tools.
- **Screen time is measured when the event is logged.**
- **Events upload to `ingest.realwake.app`.** The override is now `WAKE_INGEST_URL`, and the identity tools' compilation condition is `WAKE_IDENTITY_TOOLS`.
- **The SDK's stored state moves to `app.realwake.` keys**, and its unified-log subsystem to `app.realwake`. An app that updates starts with a new install id, and events not yet uploaded by the earlier version are discarded.
