# Cached schedule and deadline notifications

This optional Android feature displays the current class, next class within 90 minutes or a pending deadline within 24 hours. It chooses HyperOS focus notifications when granted, Android 16 promoted ongoing notifications when available, and ordinary persistent notifications otherwise. Native alarms carry cached frames for three days, restore future events after reboot/update and expire stale content without a running Flutter process.

The switch defaults off and requests notification permission without running a foreground service or background network polling. Cached alarm content is removed when the feature is disabled, and source changes immediately replace the displayed state.

HyperOS SDK calls are guarded at API 27; API 24–26 use only the ordinary notification path. The library's minSdk declaration is narrowly overridden for that guarded path. Android 16 promoted ongoing APIs are supplied by AndroidX Core 1.18.0. App ID, signing, version, release workflow and minimum SDK remain unchanged. Real HyperOS authorization, notification placement and older-device behavior require device acceptance.

## Source boundary

IslandCapabilityProbe and IslandNotificationFactory retain capability selection, notification channels and the ordinary/Live Update fallback. IslandBridge derives each update backend from its native capability probe; the method-channel caller cannot force HyperOS mode. The channel description remains generic. FocusUtils calls, HyperOS template extras, first-float detection and monotonic sequence storage live under android/app/src/main/kotlin/club/geekpie/techpie/integrations/xiaomi; the sequence preference namespace and keys are unchanged. ScreenFormFactorBridge keeps generic display metrics and delegates MIUI form-factor probes to XiaomiMultiDisplayProbe in the same integration package.

Focus sequence allocation is synchronized across store instances in the same Android process, including foreground and background engines. Each allocation compares the shared memory value with the existing `island_focus_seq` / `seq_<notificationId>` preference before advancing it. The existing 30-second persistence threshold is retained. This prevents duplicate sequences between engines without adding a preference migration or claiming cross-process coordination. Plain notifications open no sequence preferences. Each capability snapshot also reads the Android Live Update grant once, so its backend and reported grant agree.
