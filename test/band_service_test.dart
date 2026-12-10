import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/services/assignment_service.dart';
import 'package:techpie/services/band_service.dart';
import 'package:techpie/services/schedule_service.dart';

class _Schedule extends Fake implements ScheduleService {}

class _Assignments extends Fake implements AssignmentService {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/band');
  const events = MethodChannel('test/band_events');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late BandService service;
  late List<String> calls;
  late Future<Object?> Function(MethodCall) respond;

  Future<Object?> request(String method, [Map<String, Object?>? arguments]) async {
    final response = Completer<Object?>();
    unawaited(messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(MethodCall(method, arguments)),
      (bytes) => response.complete(const StandardMethodCodec().decodeEnvelope(bytes!)),
    ),);
    return response.future;
  }

  Map<String, Object?> connected(String name) => {
        'serviceConnected': true,
        'nodeId': name,
        'nodeName': name,
        'permissionGranted': true,
        'wearAppInstalled': true,
      };

  Future<void> event(Map<String, Object?> value) async {
    final delivered = Completer<void>();
    await messenger.handlePlatformMessage(
      'test/band_events',
      const StandardMethodCodec().encodeSuccessEnvelope(value),
      (_) => delivered.complete(),
    );
    await delivered.future;
    await Future<void>.delayed(Duration.zero);
  }

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    calls = [];
    respond = (call) async => connected('小米手环9');
    messenger.setMockMethodCallHandler(channel, (call) {
      calls.add(call.method);
      return respond(call);
    });
    messenger.setMockMethodCallHandler(events, (_) async => null);
    service = BandService(
      method: channel,
      events: const EventChannel('test/band_events'),
      timeout: const Duration(milliseconds: 30),
      permissionTimeout: const Duration(seconds: 1),
    );
  });
  tearDown(() async {
    await service.stop();
    service.dispose();
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(events, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('constructing or reading the service never starts vendor discovery', () async {
    expect(service.hasDevice, false);
    await service.refresh();
    expect(calls, isEmpty);
  });

  test('opening twice shares initialization; closing releases the native connection', () async {
    await Future.wait([service.start(), service.start()]);
    expect(calls, ['refresh']);
    expect(service.nodeName, '小米手环9');
    await service.stop();
    expect(calls, ['refresh', 'disconnect']);
    expect(service.hasDevice, false);
    expect(service.serviceConnected, false);
  });

  test('missing companion reports a failure and allows a subsequent retry', () async {
    respond = (_) async => throw PlatformException(
          code: 'SERVICE_UNAVAILABLE',
          message: '请先安装或启用小米运动健康，再重新连接',
        );
    await service.start();
    expect(service.lastError, contains('安装'));
    expect(service.hasDevice, false);
    respond = (_) async => connected('小米手环9');
    await service.refresh();
    expect(service.lastError, isNull);
    expect(service.hasDevice, true);
  });

  test('no vendor callback times out; retry wins over a late old response', () async {
    final old = Completer<Object?>();
    respond = (_) => old.future;
    final start = service.start();
    await Future<void>.delayed(Duration.zero);
    await start;
    expect(service.lastError, contains('未响应'));
    expect(service.hasDevice, false);
    respond = (_) async => connected('小米手环9 Pro');
    final retry = service.refresh();
    await Future<void>.delayed(Duration.zero);
    await retry;
    old.complete(connected('小米手环9'));
    await Future<void>.delayed(Duration.zero);
    expect(service.nodeName, '小米手环9 Pro');
    expect(service.lastError, isNull);
  });

  test('closing while discovery waits cannot restore the old device', () async {
    final old = Completer<Object?>();
    respond = (call) async => call.method == 'refresh' ? old.future : null;
    final start = service.start();
    await Future<void>.delayed(Duration.zero);
    final stopped = service.stop();
    await Future<void>.delayed(Duration.zero);
    await stopped;
    old.complete(connected('小米手环9'));
    await Future<void>.delayed(Duration.zero);
    await start;
    expect(service.hasDevice, false);
    expect(service.serviceConnected, false);
  });

  test('iOS never starts Xiaomi SDK channels', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await service.start();
    expect(calls, isEmpty);
  });

  test('stop-start-stop cancels a start queued behind disconnect', () async {
    await service.start();
    final disconnected = Completer<Object?>();
    respond = (call) => call.method == 'disconnect'
        ? disconnected.future
        : Future<Object?>.value(connected('new device'));
    final stopped = service.stop();
    final restart = service.start();
    final finalStop = service.stop();
    disconnected.complete(null);
    await Future.wait([stopped, restart, finalStop]);
    expect(calls, ['refresh', 'disconnect']);
    expect(service.hasDevice, false);
  });

  test('a later start survives a cancelled queued start', () async {
    await service.start();
    final disconnected = Completer<Object?>();
    respond = (call) => call.method == 'disconnect'
        ? disconnected.future
        : Future<Object?>.value(connected('new device'));
    final stopped = service.stop();
    final obsolete = service.start();
    final finalStop = service.stop();
    final latest = service.start();
    disconnected.complete(null);
    await Future.wait([stopped, obsolete, finalStop, latest]);
    expect(calls, ['refresh', 'disconnect', 'refresh']);
    expect(service.nodeId, 'new device');
  });

  test('notification rejection and busy errors preserve the connected device', () async {
    await service.start();
    for (final code in ['XMS_FAILED', 'BUSY', 'PERMISSION_DENIED']) {
      respond = (_) async => throw PlatformException(code: code, message: 'status -7');
      await service.sendTestNotification();
      expect(service.hasDevice, true);
      expect(service.lastError, 'status -7');
    }
    expect(service.permissionGranted, false);
    expect(service.wearAppInstalled, isNull);
  });

  test('interactive permission has time to finish beyond an ordinary IPC timeout', () async {
    await service.start();
    respond = (_) async {
      await Future<void>.delayed(const Duration(milliseconds: 60));
      return connected('authorized device');
    };
    await service.requestPermission();
    expect(service.nodeId, 'authorized device');
    expect(service.lastError, isNull);
  });

  test('events update diagnostics and stop removes the event subscription', () async {
    await service.start();
    await event({
      ...connected('event device'),
      'lastPongAt': 123,
      'messages': ['ping', 'pong'],
    });
    expect(service.nodeId, 'event device');
    expect(service.lastPongAt, 123);
    expect(service.messages, ['pong', 'ping']);
    await service.stop();
    await event(connected('obsolete event'));
    expect(service.hasDevice, false);
  });

  test('snapshot requests without host services report not ready', () async {
    await service.start();
    Future<Object?> request(String method, [Map<String, Object?>? arguments]) async {
      final response = Completer<Object?>();
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(MethodCall(method, arguments)),
        (bytes) => response.complete(const StandardMethodCodec().decodeEnvelope(bytes!)),
      );
      return response.future;
    }

    expect(
      await request('scheduleRequest', {'week': true}),
      {'t': 'schedule.week', 'error': 'not_ready'},
    );
    expect(await request('scheduleRequest'), {'t': 'schedule.snap', 'error': 'not_ready'});
    expect(await request('assignmentsRequest'), {'t': 'assignments.snap', 'items': <Object?>[]});
  });

  test('online requests echo correlation and allow only online-image fields', () async {
    service.attach(_Schedule(), _Assignments(),
        onlineCode: () async => {
              'png': 'image',
              'generatedAt': 10,
              'expiresAt': 20,
              'privateKey': 'never-export',
            },);
    await service.start();
    expect(await request('ecardRequest', {'requestId': 'qr-1'}), {
      't': 'ecard.snap',
      'png': 'image',
      'generatedAt': 10,
      'expiresAt': 20,
      'requestId': 'qr-1',
    });
  });

  test('invalid and unauthorized online requests do not generate an image', () async {
    var generated = 0;
    service.attach(_Schedule(), _Assignments(), onlineCode: () async {
      generated++;
      return {};
    },);
    respond = (_) async => {...connected('device'), 'permissionGranted': false};
    await service.start();
    expect(
        (await request('ecardRequest', {'requestId': 'qr-1'}) as Map)['code'], 'SERVICE_NOT_READY',);
    expect((await request('ecardRequest', {'requestId': 'invalid id'}) as Map)['code'],
        'INVALID_REQUEST',);
    expect(generated, 0);
  });

  test('page exit discards an in-flight online image', () async {
    final image = Completer<Map<String, Object?>>();
    service.attach(_Schedule(), _Assignments(), onlineCode: () => image.future);
    await service.start();
    final pending = request('ecardRequest', {'requestId': 'old'});
    await Future<void>.delayed(Duration.zero);
    await service.stop();
    image.complete({'png': 'must-not-arrive'});
    final response = await pending as Map;
    expect(response['code'], 'SESSION_MISMATCH');
    expect(response.containsKey('png'), false);
  });

  test('an unconfirmed wrist app blocks image generation and invalidates pending images', () async {
    final image = Completer<Map<String, Object?>>();
    final generated = Completer<void>();
    service.attach(
      _Schedule(),
      _Assignments(),
      onlineCode: () {
        generated.complete();
        return image.future;
      },
    );
    respond = (_) async => {...connected('device'), 'wearAppInstalled': null};
    await service.start();
    expect((await request('ecardRequest') as Map)['code'], 'SERVICE_NOT_READY');
    expect(generated.isCompleted, false);

    await event(connected('device'));
    final pending = request('ecardRequest', {'requestId': 'old'});
    await generated.future;
    await event({...connected('device'), 'wearAppInstalled': false});
    await event(connected('device'));
    image.complete({'png': 'must-not-arrive'});
    final data = await pending as Map;
    expect(data['code'], 'SESSION_MISMATCH');
    expect(data.containsKey('png'), false);
  });

  test('a newer online request supersedes an older response', () async {
    final old = Completer<Map<String, Object?>>();
    var count = 0;
    service.attach(_Schedule(), _Assignments(),
        onlineCode: () async => ++count == 1 ? await old.future : {'png': 'new'},);
    await service.start();
    final first = request('ecardRequest', {'requestId': 'old'});
    await Future<void>.delayed(Duration.zero);
    expect((await request('ecardRequest', {'requestId': 'new'}) as Map)['png'], 'new');
    old.complete({'png': 'old'});
    expect((await first as Map)['code'], 'SESSION_MISMATCH');
  });
}
