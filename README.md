# Wake

Learn how people experience your iOS or macOS app, by asking questions in plain language. The SDK records what happens in your app, so Wake can answer.

Alpha. iOS 16+, macOS 13+, Swift 5.9+.

The easiest setup is to ask your coding agent: it reads your app, proposes what to record, and wires it through Wake's MCP server. The rest of this page is what it writes.

## Install

Add the package in Xcode:
**File → Add Package Dependencies → Search**: https://github.com/Wake-Analytics/WakeSDK.Swift.git

Or add to `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/Wake-Analytics/WakeSDK.Swift.git", .upToNextMinor(from: "0.10.0-alpha.9")),
]
```

Until `1.0`, a minor version may contain breaking changes, so the range stops at the next minor.

## Start

```swift
import Wake

@main
struct MyApp: App {
    init() {
        Wake.state { WakeState(savedPlants: store.plants.count, plan: store.plan.name) }
        Wake.start(apiKey: "wake_…", dictionaryRevision: 12)
    }
}
```

`dictionaryRevision` is the revision of the app's dictionary this code was written with, as Wake's `save_dictionaries` returned it. Your coding agent sets it each time it updates Wake's events, and every event carries it, so Wake can tell what each release changed.

Before `start`, the SDK writes nothing to disk and every log call is a no-op. If you gate analytics behind a consent prompt, call it once the user agrees.

## Declare your events

Each event is an enum case, by type. Labeled values become its properties. Each name should make sense alone, so two Cancel buttons are two events.

```swift
enum WakeInteraction: InteractionEvent {
    typealias Experience = WakeExperience
    case waterPlantTapped, finishRepottingTapped, cancelRepottingTapped
    case lightLevelPicked(level: String)
}

enum WakeView: ViewEvent {
    typealias Experience = WakeExperience
    case plantDetail
}

enum WakeSystem: SystemEvent {
    typealias Experience = WakeExperience
    case photoSaved, syncFailed
}
```

- **Interaction:** the user did something.
- **View:** a view appeared or disappeared.
- **System:** the app did something itself or reported a result. These don't count as the user being active.

Every value needs a label, and must be a string, number, bool, or an array of those. Anything else is dropped and reported.

## Log

An event logs itself:

```swift
WakeInteraction.waterPlantTapped.log()
WakeInteraction.lightLevelPicked(level: "bright").log()
WakeView.plantDetail.log(.appeared)
WakeSystem.photoSaved.log()
```

Events are buffered on disk and uploaded in batches, so they survive being killed offline. A retried upload can't count twice.

## Experiences

An experience is one time a user goes through something with a start and several possible ends, like one attempt at repotting a plant. Mark where each starts and ends, and the SDK does the rest.

```swift
enum WakeExperience: String, ExperienceKey {
    case repotting, soilGuide
}

WakeInteraction.startRepottingTapped.log(starts: .repotting)
WakeInteraction.finishRepottingTapped.log(ends: .repotting)
```

- **Every event in between shares the attempt's ID.** A start while another experience is open nests inside it.
- **An end closes its experience,** and any still open inside it, which count as unfinished.
- **The app being killed, or 30 minutes with no interactions or views,** closes experiences as unfinished. System events can happen with nobody looking, so they don't keep one open.
- **A late end still counts.** After those 30 minutes an experience stops collecting events, but its end still closes it, unless the app was killed or a new attempt has started. Someone who waits out a long timer and then taps Finish did finish.
- **A call takes `starts:` or `ends:`,** never both. A start for an experience that's already open, or an end for one that isn't, logs a plain event.
- **The string value is the permanent key.** If you rename a case, keep the old key: `case replanting = "repotting"`.

## Purchases

Log a purchase made in the app from its verified StoreKit transaction, once `product.purchase()` succeeds:

```swift
Wake.purchase(transaction)
Wake.purchase(transaction, ends: WakeExperience.paywall)
Wake.purchase(transaction, starts: WakeExperience.proSetup)
```

End an experience with a purchase only when it's the last thing in it. If a screen follows, like a thank-you screen, log the purchase plainly and end the experience on that screen's own event.

It logs `$purchase` with the product, the price paid in the buyer's currency, any offer, like a free trial at zero, and the transaction IDs. The same transaction logs once, and a refunded one isn't logged. Don't call it for restores, entitlement checks or `Transaction.updates`.

## App state

`Wake.state` provides counts and categories that describe how this user uses the app. The SDK attaches them to every event that starts or ends an experience, and to `$appForegrounded`, so each visit records them even with no experience in it. Provide the state before `Wake.start`, which logs the launch's `$appForegrounded` straight away. The closure runs on the main thread each time. An event logged from another thread gets the latest snapshot.

Names are stored in snake_case, so `savedPlants` becomes `saved_plants`.

## What you get without writing anything

- **`$firstLaunch`:** once per install. On a real App Store install it carries the original download date, so a user who had your app before you added the SDK doesn't read as new.
- **`$appForegrounded`:** each time the app comes to the screen, whether launched or returned to. Returning to the same screen fires no `.onAppear`, so this is what records the visit. A launch in the background doesn't count.
- **`$appBackgrounded`:** each time the app leaves the screen. Both are interactions, so they count as the user being active.
- **A session ID on every event.** A session ends once the app has been away for 10 minutes.
- **Screen time on every event:** the running total of foreground seconds, so the time between any two events is one subtraction. A crash loses only the time since the last event.
- **Context on every event:** platform, device model, kind of device and screen width, OS and app version, locale, region. No IDFA and no device identifier. The only ID is a random per-install UUID the SDK makes itself.

## Deleting a user's data

```swift
Wake.deleteData()
```

Stops collection, erases the local subject, and asks the server to erase what it holds. Calling `start` again afterwards begins a brand-new subject.

## Privacy

The SDK ships a privacy manifest that Xcode folds into your app's Privacy Report automatically. What you fill in by hand is the App Store Connect label: [`PRIVACY.md`](PRIVACY.md) has the answers and the reasoning behind each.

Don't record text the user typed unless you've decided to, because it counts as user content. Long personal writing, like journal entries, should never be recorded.

## Testing your integration

The SDK reports problems out of the box, like a rejected API key or a value it can't record, under the `app.realwake` subsystem in Xcode's console and Console.app. To see activation and every upload, turn the level up before `start`:

```swift
Wake.logLevel = .debug   // .error is the default; .off silences everything
Wake.start(apiKey: "wake_…")
```

Debug and TestFlight builds are flagged **sandbox**, so your own test runs can be told apart from real users.

In `DEBUG` builds you also get identity tools, so one build can produce many distinct subjects without reinstalling:

```swift
Wake.debugCurrentInstallID       // the id to search for
Wake.debugResetIdentity()        // next start() = a brand-new subject
Wake.debugSetInstallID(id)       // keep feeding an existing subject
```

Call `Wake.start(…)` again after either change.
