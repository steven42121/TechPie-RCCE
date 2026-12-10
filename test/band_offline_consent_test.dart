import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/services/storage_service.dart';

class _Preferences extends Fake implements SharedPreferences {
  final values = <String, bool>{};
  bool returnsFalse = false;
  bool throwsOnWrite = false;
  Completer<void>? gate;
  @override
  bool? getBool(String key) => values[key];
  @override
  Future<bool> setBool(String key, bool value) async {
    values[key] = value; // SharedPreferences updates its memory cache before IO.
    await gate?.future;
    if (throwsOnWrite) throw StateError('synthetic-write-error');
    return !returnsFalse;
  }
}

void main() {
  for (final throwsOnWrite in [false, true]) {
    test('failed consent writes remain disabled (throws=$throwsOnWrite)', () async {
      final prefs = _Preferences()
        ..throwsOnWrite = throwsOnWrite
        ..returnsFalse = !throwsOnWrite;
      final storage = StorageService(prefs);
      await expectLater(storage.setXiaomiOfflineAllowed('binding', true), throwsStateError);
      expect(storage.xiaomiOfflineAllowed('binding'), false);
      prefs.throwsOnWrite = false;
      prefs.returnsFalse = false;
      await storage.setXiaomiOfflineAllowed('binding', true);
      expect(storage.xiaomiOfflineAllowed('binding'), true);
      prefs.returnsFalse = true;
      await expectLater(storage.setXiaomiOfflineAllowed('binding', false), throwsStateError);
      expect(storage.xiaomiOfflineAllowed('binding'), false);
    });
  }
  test('revocation wins over an in-flight consent save', () async {
    final prefs = _Preferences()..gate = Completer<void>();
    final storage = StorageService(prefs);
    final enabled = storage.setXiaomiOfflineAllowed('binding', true);
    await Future<void>.delayed(Duration.zero);
    final disabled = storage.setXiaomiOfflineAllowed('binding', false);
    expect(storage.xiaomiOfflineAllowed('binding'), false);
    prefs.gate!.complete();
    await Future.wait([enabled, disabled]);
    expect(storage.xiaomiOfflineAllowed('binding'), false);
    expect(prefs.values['xiaomi_offline_consent_v1_binding'], false);
  });
}
