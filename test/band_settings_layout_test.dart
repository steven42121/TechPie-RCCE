import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/models/wearable_device.dart';
import 'package:techpie/pages/band_settings_page.dart';
import 'package:techpie/services/assignment_service.dart';
import 'package:techpie/services/auth_service.dart';
import 'package:techpie/services/band_service.dart';
import 'package:techpie/services/campus_card_service.dart';
import 'package:techpie/services/debug_logger.dart';
import 'package:techpie/services/ecard_bind_service.dart';
import 'package:techpie/services/egate_app_service.dart';
import 'package:techpie/services/http_client.dart';
import 'package:techpie/services/oa_gym_service.dart';
import 'package:techpie/services/schedule_service.dart';
import 'package:techpie/services/service_provider.dart';
import 'package:techpie/services/storage_service.dart';
import 'package:techpie/services/student_allowance_service.dart';
import 'package:techpie/services/sync_service.dart';
import 'package:techpie/services/theme_service.dart';
import 'package:techpie/services/third_party_auth_service.dart';
import 'package:techpie/services/uni_auth_service.dart';
import 'package:techpie/services/update_service.dart';
import 'package:techpie/theme/tp_icons.dart';
import 'package:techpie/theme/tp_tokens.dart';
import 'package:techpie/widgets/blurred_app_bar.dart';
import 'package:techpie/widgets/design_system/tp_card.dart';
import 'package:techpie/widgets/design_system/tp_state_card.dart';

const _bandPage = BandSettingsPage(
  device: WearableDevice(id: 'band9', name: '小米手环9'),
);

Future<Widget> _host({required Widget home, double textScale = 1}) async {
  SharedPreferences.setMockInitialValues({});
  final storage = StorageService(await SharedPreferences.getInstance());
  final logger = DebugLogger();
  final http = LoggingHttpClient(logger);
  final uniAuth = UniAuthService();
  final auth = AuthService(storage, http, uniAuth);
  final accounts = ThirdPartyAuthService(storage, http);
  final schedule = ScheduleService(storage, http, auth, accounts);
  final assignments = AssignmentService(storage, http, auth, accounts, schedule);
  final theme = ThemeService(storage);
  final card = CampusCardService();
  final allowance = StudentAllowanceService(auth, accounts);
  addTearDown(http.close);
  addTearDown(card.dispose);
  addTearDown(allowance.dispose);

  return ServiceProvider(
    authService: auth,
    debugLogger: logger,
    storageService: storage,
    themeService: theme,
    scheduleService: schedule,
    assignmentService: assignments,
    thirdPartyAuthService: accounts,
    oaGymService: OaGymService(auth, storage, accounts),
    egateAppService: EgateAppService(auth, storage, accounts),
    studentAllowanceService: allowance,
    uniAuthService: uniAuth,
    syncService: SyncService(auth, accounts, storage),
    updateService: UpdateService(),
    campusCardService: card,
    ecardBindService: EcardBindService(),
    child: MaterialApp(
      theme: theme.darkTheme,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: home,
    ),
  );
}

Finder get _list =>
    find.descendant(of: find.byType(BandSettingsPage), matching: find.byType(ListView));

ScrollPosition _position(WidgetTester tester) => tester
    .state<ScrollableState>(find.descendant(of: _list, matching: find.byType(Scrollable)))
    .position;

void _expectTopCardBelowBar(WidgetTester tester, {required double statusBar}) {
  final bar = tester.getRect(find.byType(BlurredAppBar));
  final stateCard = find.widgetWithText(TpStateCard, '小米穿戴通信（实验）');
  final card = find.descendant(of: stateCard, matching: find.byType(TpCard));
  final icon = find.descendant(of: stateCard, matching: find.byIcon(TpIcons.info));
  final cardRect = tester.getRect(card);
  final iconRect = tester.getRect(icon);
  expect(bar.bottom, closeTo(statusBar + kToolbarHeight, 0.01));
  expect(
    cardRect.top,
    closeTo(bar.bottom + TpTokens.space3, 0.01),
    reason: 'The complete rounded card must start below the real status bar + AppBar.',
  );
  expect(iconRect.top, greaterThan(cardRect.top));
  expect(iconRect.bottom, lessThan(cardRect.bottom));
  expect(iconRect.top, greaterThan(bar.bottom));
  expect(iconRect.bottom, lessThan(tester.view.physicalSize.height / tester.view.devicePixelRatio));
  expect(cardRect.left, greaterThanOrEqualTo(TpTokens.pageHorizontalPadding));
  expect(_position(tester).pixels, 0);
  expect(tester.takeException(), isNull);
}

void _phone(WidgetTester tester, {Size size = const Size(384, 854), double statusBar = 44}) {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = size * 2;
  tester.view.viewPadding = FakeViewPadding(top: statusBar * 2, bottom: 48);
  tester.view.padding = FakeViewPadding(top: statusBar * 2, bottom: 48);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetViewPadding);
  addTearDown(tester.view.resetPadding);
}

Future<void> _finishDisconnect(WidgetTester tester) async {
  // Like wearables_page_test, drain the mocked EventChannel's disconnect timeout.
  final stopped = BandService.instance.stop();
  await tester.pump(const Duration(seconds: 13));
  await stopped;
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const method = MethodChannel('techpie/band');
  const events = MethodChannel('techpie/band_events');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<String> calls;

  setUp(() {
    calls = [];
    messenger.setMockMethodCallHandler(events, (_) async => null);
    messenger.setMockMethodCallHandler(method, (call) async {
      calls.add(call.method);
      return {
        'serviceConnected': true,
        'nodeId': 'test-node',
        'nodeName': '小米手环9 NFC版',
        'permissionGranted': true,
        'wearAppInstalled': true,
      };
    });
  });
  tearDown(() async {
    await BandService.instance.stop();
    messenger.setMockMethodCallHandler(method, null);
    messenger.setMockMethodCallHandler(events, null);
  });

  testWidgets(
    'real Xiaomi AppBar keeps the first card below a nonzero Android status bar',
    (tester) async {
      _phone(tester);
      await tester.pumpWidget(await _host(home: _bandPage));
      await tester.pumpAndSettle();
      _expectTopCardBelowBar(tester, statusBar: 44);
      expect(calls, ['refresh']);
      await tester.pumpWidget(const SizedBox());
      await _finishDisconnect(tester);
      expect(calls, ['refresh', 'disconnect']);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  for (final scenario in [
    (label: 'small phone, 200% text', size: const Size(320, 568), scale: 2.0, top: 24.0),
    (label: 'large phone, 130% text', size: const Size(430, 932), scale: 1.3, top: 52.0),
    (label: 'zero status bar', size: const Size(384, 854), scale: 1.0, top: 0.0),
  ]) {
    testWidgets(
      'Xiaomi card and scrolling fit ${scenario.label}',
      (tester) async {
        _phone(tester, size: scenario.size, statusBar: scenario.top);
        await tester.pumpWidget(await _host(home: _bandPage, textScale: scenario.scale));
        await tester.pumpAndSettle();
        _expectTopCardBelowBar(tester, statusBar: scenario.top);
        final bar = tester.getRect(find.byType(BlurredAppBar));
        await tester.drag(_list, const Offset(0, -200));
        await tester.pumpAndSettle();
        expect(_position(tester).pixels, greaterThan(0));
        expect(tester.getRect(find.byType(BlurredAppBar)), bar);
        _position(tester).jumpTo(_position(tester).maxScrollExtent);
        await tester.pumpAndSettle();
        expect(find.text('尚未收到 pong'), findsNothing);
        await tester.tap(find.byKey(const ValueKey('band.recent-communication')));
        await tester.pumpAndSettle();
        _position(tester).jumpTo(_position(tester).maxScrollExtent);
        await tester.pumpAndSettle();
        final lastRow = tester.getRect(find.text('尚未收到 pong'));
        expect(lastRow.top, greaterThan(bar.bottom));
        expect(lastRow.bottom, lessThan(scenario.size.height - 24));
        expect(tester.takeException(), isNull);
        _position(tester).jumpTo(0);
        await tester.pumpAndSettle();
        _expectTopCardBelowBar(tester, statusBar: scenario.top);
        await tester.pumpWidget(const SizedBox());
        await _finishDisconnect(tester);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }

  testWidgets(
    'Xiaomi card follows changed Android top insets without a fixed gap',
    (tester) async {
      _phone(tester);
      await tester.pumpWidget(await _host(home: _bandPage));
      await tester.pumpAndSettle();
      for (final top in [44.0, 0.0, 60.0, 24.0]) {
        tester.view.viewPadding = FakeViewPadding(top: top * 2, bottom: 48);
        tester.view.padding = FakeViewPadding(top: top * 2, bottom: 48);
        await tester.pumpAndSettle();
        _expectTopCardBelowBar(tester, statusBar: top);
      }
      expect(calls, ['refresh']);
      await tester.pumpWidget(const SizedBox());
      await _finishDisconnect(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'Xiaomi return retains scrolling and reopening starts below the AppBar',
    (tester) async {
      _phone(tester);
      await tester.pumpWidget(
        await _host(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => unawaited(
                    Navigator.of(context).push<void>(
                      MaterialPageRoute(builder: (_) => _bandPage),
                    ),
                  ),
                  child: const Text('打开设备'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('打开设备'));
      await tester.pumpAndSettle();
      _expectTopCardBelowBar(tester, statusBar: 44);
      await tester.drag(_list, const Offset(0, -200));
      await tester.pumpAndSettle();
      final offset = _position(tester).pixels;
      expect(offset, greaterThan(0));
      final navigator = Navigator.of(tester.element(_list));
      unawaited(
        navigator.push<void>(
          MaterialPageRoute(
            builder: (_) => const Scaffold(
              appBar: BlurredAppBar(title: Text('临时页面')),
              body: SizedBox(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(_position(tester).pixels, closeTo(offset, 0.01));
      expect(calls, ['refresh']);
      _position(tester).jumpTo(0);
      await tester.pumpAndSettle();
      _expectTopCardBelowBar(tester, statusBar: 44);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await _finishDisconnect(tester);
      expect(calls, ['refresh', 'disconnect']);
      await tester.tap(find.text('打开设备'));
      await tester.pumpAndSettle();
      _expectTopCardBelowBar(tester, statusBar: 44);
      expect(calls, ['refresh', 'disconnect', 'refresh']);
      await tester.pumpWidget(const SizedBox());
      await _finishDisconnect(tester);
      expect(calls, ['refresh', 'disconnect', 'refresh', 'disconnect']);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
