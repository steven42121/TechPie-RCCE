# Xiaomi integration boundaries

TechPie keeps its existing application entry point, providers, business services,
platform channels, notification scheduler and page routes. Xiaomi-specific native
code lives in `android/app/src/main/{kotlin,java}/club/geekpie/techpie/integrations/xiaomi`.
It compiles with the application; it is not a new Flutter plugin or a multi-package
framework. The native integration receives callbacks and maps, not host business
services.

```mermaid
flowchart TD
    Services[Existing business services] --> Notifications[Existing Android notification framework]
    Services --> Band[BandService / BandBridge]
    Pages[Existing pages and settings] --> Screen[ScreenFormFactorBridge]
    Pages --> Band
    Notifications --> Cap[XiaomiFocusCapabilities]
    Notifications --> Hyper[XiaomiHyperOsNotification / XiaomiFocusSequenceStore]
    Notifications --> Fallback[Android Live Update / ordinary notification]
    Screen --> Miui[XiaomiMultiDisplayProbe]
    Band --> Xms[XiaomiWearableClient]
    Xms --> Transport[XiaomiMessageListeners / XiaomiWearablePackets / XiaomiWearableTasks]
```

## Retained entry points

| Entry point | Xiaomi-only delegation | Host responsibility |
| --- | --- | --- |
| `IslandCapabilityProbe` | `XiaomiFocusCapabilities`: FocusUtils support and authorization reads | API guards, Android capability reporting and backend selection |
| `IslandNotificationFactory`, `FocusSequenceStore` | HyperOS extras, first-float detection and sequence persistence | Notification identity/channel, lock-screen privacy, expiry and Android fallbacks |
| `ScreenFormFactorBridge`, `MainActivity` | `XiaomiMultiDisplayProbe`: cached MIUI reflection | Generic display metrics, configuration and orientation policy |
| `BandBridge` | `XiaomiWearableClient`: XMS calls, cancellation and request dispatch | Existing MethodChannel/EventChannel and host snapshot callback |
| `BandService`, device settings | Native client receives only maps and callbacks | Business-data assembly, account/card consent, state and existing routes |

`ClassReminderService`, Apple Watch, Huawei Wear Engine, HarmonyOS, desktop,
campus-card business logic, ICS/text generation, sharing and small-screen layouts
stay in their existing components. The glance payment view keeps a separate
provider container so its lifecycle and brightness preference do not affect the
main payment page.

## Notifications and screens

See [Android notification boundaries](android-island.md). The ordinary Android and
Android Live Update fallback paths retain their notification IDs, channel IDs,
PRIVATE/publicVersion policy, expiry, timeline generations and race protection.
The existing Worker/Receiver/Service and channel entry points are retained.

HyperOS sequence storage keeps `island_focus_seq` / `seq_<notificationId>`, the
30-second persistence threshold and monotonic allocation shared by engines in the
same process. Plain Android notifications do not open that store. MIUI reflection
uses the same cached methods for Activity orientation and Flutter display metrics.
Missing or incompatible flags fall back independently. Flutter shares the initial
probe between startup and the glance gate. A window change during a probe triggers
a fresh read before the result reaches the UI. If the Focus protocol setting
is unavailable, the vendor feature flag can still establish capability.

## Connection and transport

Xiaomi communication is experimental and starts only when its device settings
page explicitly requests a connection. App startup, Settings, the wearable hub
and service construction remain inert. The client checks the enabled XMS service
in `com.mi.health` / `com.xiaomi.wearable` before using the SDK. Phone brand and
model-name hints do not block compatible devices.

The existing channels are `techpie/band` and `techpie/band_events`. Connection,
permission, installed wrist app and received pong remain distinct states. Ordinary
native requests use eight seconds with a twelve-second Dart fallback. Interactive
permission requests allow 120 seconds natively and 125 seconds in Dart.

Leaving the device page cancels work and detaches the forwarding listener. Shared
XMS listener replacement/removal is serialized; stale callbacks and page results
cannot revive a closed connection. Successful discovery restores service state.
Non-connection failures keep the selected node; safe error codes distinguish
permission, registration, timeout, busy and transport failures. Diagnostics retain
message kinds and sizes rather than message bodies or credentials. Recent
communication is collapsed by default. When discovery selects a different node,
its message history and last pong start empty. A refresh that finds the wrist
app uninstalled cancels campus-code work. The wrist app can request codes again
after reinstalling and refreshing the phone connection.

The existing v1 timetable/assignment snapshots and ping/pong remain compatible.
JSON envelopes are split within the 2400-byte UTF-8 transport budget. This work
does not add schema-v2 migration or assignment completion commands.

## Existing campus-code compatibility

The restored `ecard.req` path uses `CampusCardService.generateOfflinePaymentImage`:
it renders the existing offline payment payload on the phone and sends the PNG.
It is not an independent online-payment API. `offline.cred.req` uses the existing
`exportOfflineCredentialForBand` provider. Both select the verified current card;
other callers retain their original defaults.

Consent defaults off and requires explicit phone confirmation for the actual
account, card and SDK node. Opening a page does not export credentials. Renewal
is explicit. Consent revocation stops future exports before a node-bound clear
attempt. Successful transport is not proof of durable wrist storage or deletion.
Bounded-use grants retain phone-image delivery and its existing use reservation,
but cannot export a private credential to the wrist.

Legacy requests without correlation fields keep their anonymous response shape.
Legacy images use `ecard.chunk` with raw PNG base64. Modern image requests retain
`ecard.snap` / `ecard.snap.chunk` and request-ID matching. Offline requests that
supply correlation fields must supply a valid matching request ID and phone
account scope. Credential expiry remains Unix seconds; image-envelope expiry is
Unix milliseconds. The phone validates its own account/device context rather
than accepting a wrist-provided identity.

The original QR payload and L-level error correction are retained. The phone
renderer uses `QrValidator` / `QrPainter.withQr`, integer module dimensions and a
canvas no larger than 512 pixels; the matching wrist renderer supplies the outer
quiet zone. Generation count and payment-use reservation are unchanged.

## Settings, help and compatibility

Android retains one wearable hub with the existing Huawei route and user-added
Xiaomi devices. iOS Settings opens Apple Watch directly. The independent
course/exam reminder control appears once and retains its preferences and lead
times; the device page does not introduce another scheduler.

The static connection/use tutorial is available from the Android wearable hub
and the first card on the Xiaomi device page, including without a connected
device. It explains pairing, communication, consent, renewal, code delivery and
safe troubleshooting. Reading it starts no SDK communication.

Application ID, version, signing/release setup, SDK versions and minimum Android
requirements are unchanged. Existing sequence, reminder and channel identifiers
are preserved; no destructive data migration or cache clearing is required.

## SDK and acceptance

The XMS binary is unchanged. Its official source, SHA-256 and the remaining
license/distribution confirmation are documented beside the
[SDK](../android/app/libs/README.md). R8 keeps the reflected vendor names and
members while retaining normal shrinking for application code.

Host tests cover notification fallback/sequence behavior, missing MIUI APIs,
listener cancellation/replacement, page lifecycle, provider/consent isolation,
legacy/modern code transport and settings/help layout. Native tests include
Robolectric resources; coroutines-android is an explicit dependency.

Release/R8 compilation or a test-key signature does not establish Xiaomi
production registration. The production APK and matching wrist app need their
approved identity. Real XMS round-trips, account renewal, durable wrist storage,
disconnected generation, payment scanning, keep-awake, HyperOS placement/privacy,
cover/rear-screen transitions and non-Xiaomi phones still need device acceptance.
Apple native builds require an Apple SDK host. No RPK or APK is included in this
source change.
