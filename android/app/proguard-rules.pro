# Flutter's Android embedding and plugins provide their own consumer rules.
# Keep this file intentionally narrow: broad `-keep` rules would silently turn
# off the R8 shrinking and obfuscation enabled for release builds.

# XMS 1.4 reflects on its b interface and Binder callbacks. Preserve the small
# vendor package while leaving app-wide R8 shrinking enabled.
-keep class com.xiaomi.xms.wearable.** { *; }
