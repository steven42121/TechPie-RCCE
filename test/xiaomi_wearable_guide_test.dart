import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/pages/wearables_page.dart';
import 'package:techpie/pages/xiaomi_wearable_guide_page.dart';
import 'package:techpie/services/storage_service.dart';
import 'package:techpie/theme/tp_colors.dart';

ThemeData _theme(Brightness brightness) => ThemeData(
      brightness: brightness,
      fontFamily:
          Platform.environment.containsKey('TECHPIE_GUIDE_CJK_FONT') ? 'Noto Sans CJK SC' : null,
      extensions: [brightness == Brightness.dark ? TpColors.dark() : TpColors.light()],
    );

Future<void> _phone(WidgetTester tester, {double width = 390, double scale = 1}) async {
  await tester.binding.setSurfaceSize(Size(width, 844));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: _theme(Brightness.dark),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: const RepaintBoundary(
        key: ValueKey('guide-preview'),
        child: XiaomiWearableGuidePage(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _preview(WidgetTester tester, String filename) async {
  final directory = Platform.environment['TECHPIE_GUIDE_PREVIEW_DIR'];
  if (directory == null) return;
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('guide-preview')),
    );
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('$directory/$filename');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('techpie/band');
  const events = MethodChannel('techpie/band_events');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<String> calls;

  setUpAll(() async {
    final path = Platform.environment['TECHPIE_GUIDE_CJK_FONT'];
    if (path != null) {
      final font = FontLoader('Noto Sans CJK SC')
        ..addFont(File(path).readAsBytes().then((bytes) => ByteData.sublistView(bytes)));
      await font.load();
      final icons = FontLoader('packages/flutter_lucide/lucide')
        ..addFont(rootBundle.load('packages/flutter_lucide/lib/fonts/lucide.ttf'));
      await icons.load();
      final material = FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await material.load();
    }
  });

  setUp(() {
    calls = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return null;
    });
    messenger.setMockMethodCallHandler(events, (call) async {
      calls.add('events:${call.method}');
      return null;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(events, null);
  });

  testWidgets(
    'guide opens before adding a device and starts no wearable IPC',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService(await SharedPreferences.getInstance());
      await tester.pumpWidget(
        MaterialApp(
          theme: _theme(Brightness.dark),
          home: WearablesPage(storage: storage),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('wearables.xiaomi-guide')));
      await tester.pumpAndSettle();
      expect(find.byType(XiaomiWearableGuidePage), findsOneWidget);
      expect(calls, isEmpty);
      await tester.tap(find.text('日常使用'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('问题排查'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('手机没有“穿戴设备”或小米入口'));
      await tester.pumpAndSettle();
      expect(find.textContaining('只更新腕端不会为旧手机 App 增加入口'), findsOneWidget);
      expect(calls, isEmpty);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(XiaomiWearableGuidePage), findsNothing);
      expect(storage.storedWearableDevices, isNull);
      expect(calls, isEmpty);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'iOS hub keeps Xiaomi-specific help hidden',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService(await SharedPreferences.getInstance());
      await tester.pumpWidget(MaterialApp(home: WearablesPage(storage: storage)));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('wearables.xiaomi-guide')), findsNothing);
      expect(find.byKey(const ValueKey('wearables.apple')), findsOneWidget);
      expect(calls, isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'tabs stay readable on a narrow phone with large accessibility text',
    (tester) async {
      await _phone(tester, width: 320, scale: 2);
      for (final tab in ['连接步骤', '日常使用', '问题排查']) {
        await tester.tap(find.text(tab));
        await tester.pumpAndSettle();
        final list = find
            .descendant(
              of: find.byType(TabBarView),
              matching: find.byType(ListView),
            )
            .hitTestable();
        await tester.drag(list.first, const Offset(0, -420));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: tab);
      }
      expect(calls, isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'guide renders light and dark without service or account dependencies',
    (tester) async {
      await _phone(tester);
      await _preview(tester, 'phone-guide-connect.png');
      await tester.tap(find.text('日常使用'));
      await tester.pumpAndSettle();
      await _preview(tester, 'phone-guide-use.png');
      await tester.tap(find.text('问题排查'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('手机没有“穿戴设备”或小米入口'));
      await tester.pumpAndSettle();
      await _preview(tester, 'phone-guide-faq.png');
      await tester.pumpWidget(
        MaterialApp(
          theme: _theme(Brightness.light),
          home: const XiaomiWearableGuidePage(),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(calls, isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
