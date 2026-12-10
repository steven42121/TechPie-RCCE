import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/features/campus_card/domain/models/offline_models.dart';
import 'package:techpie/models/assignment.dart';
import 'package:techpie/models/wearable_device.dart';
import 'package:techpie/pages/band_settings_page.dart';
import 'package:techpie/pages/xiaomi_wearable_guide_page.dart';
import 'package:techpie/services/assignment_service.dart';
import 'package:techpie/services/band_offline_authorization.dart';
import 'package:techpie/services/band_service.dart';
import 'package:techpie/services/schedule_service.dart';
import 'package:techpie/services/storage_service.dart';
import 'package:techpie/services/theme_service.dart';
import 'package:techpie/widgets/design_system/tp_list_row.dart';

class _Schedule extends Fake implements ScheduleService {}

class _Assignments extends Fake implements AssignmentService {
  @override
  List<Assignment> get visibleAssignments => const [];
}

class _Offline extends Fake implements BandOfflineAuthorization {
  _Offline(this.storage);
  @override
  final StorageService storage;
  @override
  String scope = 'synthetic-account-a';
  String binding = 'synthetic-card-a';
  OfflineAuthorizationView view =
      const OfflineAuthorizationView(state: OfflineAuthorizationState.active);
  int exports = 0;
  int renewals = 0;
  Completer<void>? gate;
  Completer<void>? statusGate;
  Future<void> Function()? beforeContextReturns;
  @override
  Future<BandOfflineContext> context() async {
    final current = BandOfflineContext(scope, 'synthetic-card', binding);
    await beforeContextReturns?.call();
    return current;
  }

  @override
  Future<OfflineAuthorizationView> status(BandOfflineContext context) async {
    final pending = statusGate;
    statusGate = null;
    await pending?.future;
    return view;
  }

  @override
  Future<void> renew(BandOfflineContext context) async {
    renewals++;
  }

  @override
  Future<Map<String, Object?>> export(BandOfflineContext context) async {
    exports++;
    await gate?.future;
    // Synthetic sentinel only, never an actual credential.
    return {
      'cardID': 'synthetic-card',
      'privateKey': 'synthetic-key',
      'authorInfo': 'synthetic-author',
      'checksum': 7,
      'expiresAt': 2000000000,
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final font = Platform.environment['TECHPIE_BAND_CJK_FONT'];
    if (font == null) return;
    await (FontLoader('BandPreviewCJK')
          ..addFont(File(font).readAsBytes().then(ByteData.sublistView)))
        .load();
    await (FontLoader('packages/flutter_lucide/lucide')
          ..addFont(rootBundle.load('packages/flutter_lucide/lib/fonts/lucide.ttf')))
        .load();
    await (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
        .load();
  });
  const channel = MethodChannel('test/offline-restoration');
  const events = MethodChannel('test/offline-restoration-events');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late BandService service;
  late _Offline source;
  late List<String> calls;
  String node = 'synthetic-node-a';
  Future<void> event(Map<String, Object?> value) async {
    await messenger.handlePlatformMessage(
      events.name,
      const StandardMethodCodec().encodeSuccessEnvelope(value),
      (_) {},
    );
    await Future<void>.delayed(Duration.zero);
  }

  Map<String, Object?> state() => {
        'serviceConnected': true,
        'nodeId': node,
        'nodeName': 'Synthetic band',
        'permissionGranted': true,
        'wearAppInstalled': true,
      };
  Future<Map<Object?, Object?>> request([
    Map<String, Object?>? overrides,
    bool legacy = false,
  ]) async {
    final result = Completer<Map<Object?, Object?>>();
    final args = <String, Object?>{
      if (!legacy) 'requestId': 'auth-test-1',
      if (!legacy) 'accountScope': source.scope,
      'nodeId': node,
      ...?overrides,
    };
    unawaited(
      messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(MethodCall('offlineCredentialRequest', args)),
        (bytes) => result.complete(
          const StandardMethodCodec().decodeEnvelope(bytes!) as Map<Object?, Object?>,
        ),
      ),
    );
    return result.future;
  }

  Future<Map<Object?, Object?>> snapshot() async {
    final result = Completer<Map<Object?, Object?>>();
    unawaited(
      messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(const MethodCall('assignmentsRequest')),
        (bytes) => result.complete(
          const StandardMethodCodec().decodeEnvelope(bytes!) as Map<Object?, Object?>,
        ),
      ),
    );
    return result.future;
  }

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({});
    source = _Offline(StorageService(await SharedPreferences.getInstance()));
    node = 'synthetic-node-a';
    calls = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return state();
    });
    messenger.setMockMethodCallHandler(events, (_) async => null);
    service =
        BandService(method: channel, events: const EventChannel('test/offline-restoration-events'));
    service.attach(_Schedule(), _Assignments(), offlineAuthorization: source);
    await service.start();
  });
  tearDown(() async {
    await service.stop();
    service.dispose();
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(events, null);
    debugDefaultTargetPlatformOverride = null;
  });
  test('opening the page never enables, exports or changes legacy snapshot identity', () async {
    expect(service.offlineAllowed, false);
    expect(source.exports, 0);
    expect((await request())['code'], 'OFFLINE_CONSENT_REQUIRED');
    final data = await snapshot();
    expect(data.containsKey('accountScope'), false);
    expect(calls, ['refresh']);
    expect(source.exports, 0);
  });
  test('manual consent restores sending without changing legacy snapshot identity', () async {
    await service.setOfflineEnabled(true);
    expect(service.offlineAllowed, true);
    expect(service.offlineError, isNull);
    expect(source.exports, 0);
    expect(calls, ['refresh', 'sendOfflineCred']);
    final first = await snapshot();
    expect(first.containsKey('accountScope'), false);
    expect(first.containsKey('syncRevision'), false);
    expect(first.containsKey('v'), false);
    final data = await request();
    expect(data['requestId'], 'auth-test-1');
    expect(data['accountScope'], source.scope);
    expect(data['t'], 'offline.cred');
    expect(source.exports, 1);
  });
  test('different account, card binding and SDK node cannot reuse consent', () async {
    await service.setOfflineEnabled(true);
    final oldScope = source.scope;
    source.scope = 'synthetic-account-b';
    expect((await request({'accountScope': oldScope}))['code'], 'SESSION_MISMATCH');
    source.scope = oldScope;
    source.binding = 'synthetic-card-b';
    expect((await request())['code'], 'OFFLINE_CONSENT_REQUIRED');
    source.binding = 'synthetic-card-a';
    expect((await request({'nodeId': 'untrusted-node'}))['code'], 'SERVICE_NOT_READY');
    node = 'synthetic-node-b';
    await service.refresh();
    expect((await request())['code'], 'OFFLINE_CONSENT_REQUIRED');
    expect(source.exports, 0);
  });
  test('revocation invalidates a slow export and uses the captured node for clear', () async {
    await service.setOfflineEnabled(true);
    source.gate = Completer<void>();
    final pending = request();
    while (source.exports == 0) {
      await Future<void>.delayed(Duration.zero);
    }
    await service.setOfflineEnabled(false);
    source.gate!.complete();
    final result = await pending;
    expect(result['code'], 'SESSION_MISMATCH');
    expect(result.containsKey('privateKey'), false);
    expect(service.offlineAllowed, false);
    expect(calls, contains('clearOfflineCredential'));
    expect((await request())['code'], 'OFFLINE_CONSENT_REQUIRED');
  });
  test('page exit prevents a slow export from returning a credential', () async {
    await service.setOfflineEnabled(true);
    source.gate = Completer<void>();
    final pending = request();
    while (source.exports == 0) {
      await Future<void>.delayed(Duration.zero);
    }
    await service.stop();
    source.gate!.complete();
    final data = await pending;
    expect(data['code'], 'SESSION_MISMATCH');
    expect(data.containsKey('privateKey'), false);
  });
  test('page exit during the final binding check prevents returning a credential', () async {
    await service.setOfflineEnabled(true);
    final export = source.gate = Completer<void>();
    final pending = request();
    while (source.exports == 0) {
      await Future<void>.delayed(Duration.zero);
    }
    final bindingCheckStarted = Completer<void>();
    final bindingCheck = Completer<void>();
    source.beforeContextReturns = () {
      bindingCheckStarted.complete();
      return bindingCheck.future;
    };
    export.complete();
    await bindingCheckStarted.future;
    await service.stop();
    bindingCheck.complete();
    final data = await pending;
    expect(data['code'], 'SESSION_MISMATCH');
    expect(data.containsKey('privateKey'), false);
  });

  for (final enabled in [true, false]) {
    test('page exit during consent validation drops the old native operation (enabled=$enabled)',
        () async {
      if (!enabled) await service.setOfflineEnabled(true);
      final key = service.offlineConsentBinding!;
      calls.clear();

      final validationStarted = Completer<void>();
      final validation = Completer<void>();
      var contextReads = 0;
      source.beforeContextReturns = () async {
        if (++contextReads != 2) return;
        validationStarted.complete();
        await validation.future;
      };

      final operation = service.setOfflineEnabled(enabled);
      await validationStarted.future;
      await service.stop();
      await service.start();
      validation.complete();
      await operation;

      expect(calls, ['disconnect', 'refresh']);
      expect(source.storage.xiaomiOfflineAllowed(key), isFalse);
      expect(service.offlineAllowed, isFalse);
      expect(service.offlineSyncStatus, isNull);
    });
  }

  test('invalid identity is rejected before any export', () async {
    await service.setOfflineEnabled(true);
    expect((await request({'requestId': 'bad id'}))['code'], 'INVALID_REQUEST');
    expect((await request({'accountScope': ''}))['code'], 'INVALID_REQUEST');
    expect(source.exports, 0);
  });
  test('bounded grants keep the old phone-image consent path available', () async {
    source.view = OfflineAuthorizationView(
      state: OfflineAuthorizationState.active,
      authorization: OfflineAuthorization(
        cardId: 'synthetic-card',
        deviceCode: 'test',
        publicKeyCompressed: 'test',
        authorInfo: 'ab',
        totalUses: 20,
        used: 0,
        updatedAt: DateTime.utc(2026),
        expiresOn: DateTime.utc(2027),
      ),
    );
    await service.refreshOfflineState();
    expect(service.offlineStatus, contains('仅支持手机传图'));
    await service.setOfflineEnabled(true);
    expect(service.offlineAllowed, true);
    expect(service.offlineError, isNull);
    expect(calls, ['refresh']);
  });
  test('renewal is explicit and never exports a credential by itself', () async {
    await service.renewOfflineAuthorization();
    expect(source.renewals, 1);
    expect(source.exports, 0);
    expect(service.offlineAllowed, false);
  });
  test('reconnection events reload saved consent without a manual refresh', () async {
    await service.setOfflineEnabled(true);
    await event({...state(), 'permissionGranted': false});
    expect(service.offlineAllowed, false);
    await event(state());
    expect(service.offlineAllowed, true);
    expect(service.offlineConsentBinding, isNotNull);
  });
  test('uninstalling the wrist app clears sync state until it is installed again', () async {
    await service.setOfflineEnabled(true);
    final binding = service.offlineConsentBinding!;
    final export = source.gate = Completer<void>();
    final pending = request();
    while (source.exports == 0) {
      await Future<void>.delayed(Duration.zero);
    }
    await event({...state(), 'wearAppInstalled': false});
    expect(service.offlineAllowed, false);
    expect(service.offlineConsentBinding, isNull);
    expect(source.storage.xiaomiOfflineAllowed(binding), true);
    expect((await request())['code'], 'SERVICE_NOT_READY');
    await event(state());
    expect(service.offlineAllowed, true);
    export.complete();
    final data = await pending;
    expect(data['code'], 'SESSION_MISMATCH');
    expect(data.containsKey('privateKey'), false);
  });

  test('an older status read cannot overwrite a newer card binding', () async {
    final gate = source.statusGate = Completer<void>();
    final old = service.refreshOfflineState();
    await Future<void>.delayed(Duration.zero);
    source.binding = 'synthetic-card-b';
    await service.refreshOfflineState();
    final binding = service.offlineConsentBinding;
    gate.complete();
    await old;
    expect(service.offlineConsentBinding, binding);
    expect(binding, (await source.context()).keyFor(node));
  });
  test('a failed native send reports its reason and preserves saved consent', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'sendOfflineCred') throw PlatformException(code: 'BUSY');
      return state();
    });
    await service.setOfflineEnabled(true);
    expect(service.offlineAllowed, true);
    expect(service.offlineError, contains('其他通信操作'));
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return state();
    });
    await service.pushOfflineCredential();
    expect(service.offlineError, isNull);
  });
  test('page exit releases busy state and ignores late send success', () async {
    final sent = Completer<Object?>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return call.method == 'sendOfflineCred' ? sent.future : state();
    });
    final operation = service.setOfflineEnabled(true);
    while (!calls.contains('sendOfflineCred')) {
      await Future<void>.delayed(Duration.zero);
    }
    await service.stop();
    await service.start();
    expect(service.offlineBusy, false);
    sent.complete(state());
    await operation;
    expect(service.offlineSyncStatus, isNull);
  });
  test('manual retry does not invalidate a valid in-flight wrist export', () async {
    await service.setOfflineEnabled(true);
    source.gate = Completer<void>();
    final pending = request(null, true);
    while (source.exports == 0) {
      await Future<void>.delayed(Duration.zero);
    }
    await service.pushOfflineCredential();
    source.gate!.complete();
    final result = await pending;
    expect(result['code'], isNull);
    expect(result['privateKey'], 'synthetic-key');
  });
  testWidgets('details show the guide and keep recent communication collapsed', (tester) async {
    service.messages = ['synthetic-diagnostic'];
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeService(source.storage).darkTheme,
        home: Scaffold(
          body: BandSettingsContent(
            device: const WearableDevice(id: 'band9', name: '小米手环9'),
            service: service,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('连接与使用教程'));
    await tester.pumpAndSettle();
    expect(find.byType(XiaomiWearableGuidePage), findsOneWidget);
    expect(calls, ['refresh']);
    await tester.pageBack();
    await tester.pumpAndSettle();
    final recent = find.byKey(const ValueKey('band.recent-communication'));
    await tester.ensureVisible(recent);
    await tester.pumpAndSettle();
    expect(find.text('synthetic-diagnostic'), findsNothing);
    await tester.tap(find.text('最近通信'));
    await tester.pumpAndSettle();
    expect(find.text('synthetic-diagnostic'), findsOneWidget);
    await tester.ensureVisible(find.text('最近通信'));
    await tester.tap(find.text('最近通信'));
    await tester.pumpAndSettle();
    expect(find.text('synthetic-diagnostic'), findsNothing);
    expect(calls, ['refresh']);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(service.stop);
    debugDefaultTargetPlatformOverride = null;
  });
  testWidgets('cancelled confirmation never saves consent or sends credentials', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeService(source.storage).darkTheme,
        home: Scaffold(
          body: BandSettingsContent(
            device: const WearableDevice(id: 'band9', name: '小米手环9'),
            service: service,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final row = find.byKey(const ValueKey('band.offline-consent'));
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: row, matching: find.byType(Switch)));
    await tester.pumpAndSettle();
    expect(find.text('允许当前手环同步离线授权？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(service.offlineAllowed, false);
    expect(source.exports, 0);
    expect(calls, ['refresh']);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(service.stop);
    debugDefaultTargetPlatformOverride = null;
  });
  for (final scale in [1.0, 2.0]) {
    testWidgets('authorization status and errors wrap on a narrow phone at scale $scale',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final theme = ThemeService(source.storage).darkTheme;
      await tester.pumpWidget(
        MaterialApp(
          theme: Platform.environment.containsKey('TECHPIE_BAND_CJK_FONT')
              ? theme.copyWith(
                  textTheme: theme.textTheme.apply(fontFamily: 'BandPreviewCJK'),
                  primaryTextTheme: theme.primaryTextTheme.apply(fontFamily: 'BandPreviewCJK'),
                )
              : theme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: RepaintBoundary(
            key: const ValueKey('band-ui-preview'),
            child: Scaffold(
              body: BandSettingsContent(
                device: const WearableDevice(id: 'band9', name: '小米手环9'),
                service: service,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      service.offlineError = '正在处理其他通信操作，请稍候再同步';
      await tester.runAsync(service.refreshOfflineState);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('band.offline-consent')));
      await tester.pumpAndSettle();
      for (final key in ['band.offline-consent', 'band.offline-sync', 'band.offline-renew']) {
        final row = tester.widget<TpListRow>(find.byKey(ValueKey(key)));
        expect(row.titleMaxLines, isNull);
        expect(row.subtitleMaxLines, isNull);
      }
      final directory = Platform.environment['TECHPIE_BAND_PREVIEW_DIR'];
      if (directory != null) {
        await tester.runAsync(() async {
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(const ValueKey('band-ui-preview')),
          );
          final image = await boundary.toImage(pixelRatio: 2);
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          final file = File('$directory/band-authorization-$scale.png');
          await file.parent.create(recursive: true);
          await file.writeAsBytes(png!.buffer.asUint8List());
          image.dispose();
        });
      }
      expect(tester.takeException(), isNull);
      expect(calls, ['refresh']);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(service.stop);
      debugDefaultTargetPlatformOverride = null;
    });
  }
  test('legacy requests work after phone consent without fabricated identity', () async {
    expect((await request(null, true))['code'], 'OFFLINE_CONSENT_REQUIRED');
    expect(source.exports, 0);
    await service.setOfflineEnabled(true);
    final data = await request(null, true);
    expect(data['t'], 'offline.cred');
    expect(data.containsKey('requestId'), false);
    expect(data.containsKey('accountScope'), false);
    expect(data['privateKey'], 'synthetic-key');
  });
  test('partial, null or malformed modern identity never becomes legacy', () async {
    await service.setOfflineEnabled(true);
    for (final fields in [
      {'requestId': 'id-only'},
      {'accountScope': source.scope},
      {'requestId': null, 'accountScope': null},
      {'requestId': 1, 'accountScope': source.scope},
      {'requestId': 'valid', 'accountScope': List.filled(129, 'x').join()},
    ]) {
      final data = await request(fields, true);
      expect(data['code'], 'INVALID_REQUEST');
      expect(data.containsKey('privateKey'), false);
    }
    expect(source.exports, 0);
  });
  test('a dialog for the old card cannot authorize the new card', () async {
    final shownBinding = service.offlineConsentBinding;
    expect(shownBinding, isNotNull);
    source.binding = 'synthetic-card-b';
    await service.setOfflineEnabled(true, expectedBinding: shownBinding);
    expect(service.offlineAllowed, false);
    expect(calls, ['refresh']);
    expect(source.exports, 0);
    expect((await request(null, true))['code'], 'OFFLINE_CONSENT_REQUIRED');
  });
  test('legacy consent for another device and Huawei global consent are not reused', () async {
    SharedPreferences.setMockInitialValues({
      'band_offline_cred_enabled': true,
      'huawei_offline_cred_enabled': true,
    });
    final storage = StorageService(await SharedPreferences.getInstance());
    expect(storage.xiaomiOfflineAllowed('new-account-card-device'), false);
  });
}
