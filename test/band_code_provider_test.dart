import 'dart:convert';
import 'dart:math';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/features/campus_card/app/app_runtime.dart';
import 'package:techpie/features/campus_card/app/demo_runtime_factory.dart';
import 'package:techpie/features/campus_card/application/offline_payment_service.dart';
import 'package:techpie/features/campus_card/data/crypto/sm2_offline_crypto.dart';
import 'package:techpie/features/campus_card/data/mock/in_memory_ports.dart';
import 'package:techpie/features/campus_card/data/storage/secure_offline_credential_repository.dart';
import 'package:techpie/features/campus_card/domain/models/offline_models.dart';
import 'package:techpie/features/campus_card/domain/ports/offline_ports.dart';
import 'package:techpie/models/third_party_account.dart';
import 'package:techpie/models/user_session.dart';
import 'package:techpie/services/auth_service.dart';
import 'package:techpie/services/band_offline_authorization.dart';
import 'package:techpie/services/campus_card_service.dart';
import 'package:techpie/services/storage_service.dart';
import 'package:techpie/services/third_party_auth_service.dart';
import 'package:techpie/services/wear/techpie_wear_data_source.dart';
import 'package:techpie/services/wear/wear_protocol.dart';

class _Auth extends Fake implements AuthService {
  @override
  bool get isLoggedIn => true;
  @override
  UserSession get session => UserSession(
        userId: 'synthetic-user',
        userName: 'Test',
        schoolName: 'Test',
        createdAt: DateTime.utc(2026),
      );
}

class _Accounts extends Fake implements ThirdPartyAuthService {
  @override
  List<ThirdPartyAccount> get accounts => const [];
}

class _Source extends Fake implements TechPieWearDataSource {
  String scope = 'synthetic-account';
  late String name;
  @override
  Future<WearAccount> account() async => WearAccount(scope: scope, name: name, studentId: 'test');
}

class _Remote extends Fake implements OfflineAuthorizationRemotePort {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime.utc(2026, 12, 7);
  const cardId = 'DEMO-CARD-0001';
  late CampusCardService card;
  late BandOfflineAuthorization bridge;
  late SecureOfflineCredentialRepository repository;
  late Sm2KeyPair pair;
  late _Source source;
  late StorageService storage;

  Future<void> install({
    String id = cardId,
    int bytes = 144,
    int? uses,
    DateTime? expiry,
    DateTime? updatedAt,
    String? publicKey,
  }) =>
      repository.install(
        authorization: OfflineAuthorization(
          cardId: id,
          deviceCode: 'DEMO-DEVICE-0001',
          publicKeyCompressed: publicKey ?? pair.publicKeyCompressed,
          authorInfo: List.filled(bytes, 'ab').join(),
          totalUses: uses,
          used: 0,
          updatedAt: updatedAt ?? now,
          expiresOn: expiry ?? DateTime.utc(2027, 1, 1),
        ),
        privateKeyHex: pair.privateKeyHex,
      );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = StorageService(await SharedPreferences.getInstance());
    final base = await buildDemoRuntime();
    repository = SecureOfflineCredentialRepository(InMemorySecureCredentialStore());
    final crypto = Sm2OfflineCrypto(random: Random(912));
    pair = crypto.generateKeyPair();
    await install();
    // A newer unrelated grant must never replace the explicitly selected card.
    await install(id: 'OTHER-CARD', updatedAt: now.add(const Duration(minutes: 1)));
    final offline = OfflinePaymentService(
      credentials: repository,
      remote: _Remote(),
      connectivity: base.connectivity,
      crypto: crypto,
      deviceCodeReader: () async => 'DEMO-DEVICE-0001',
      clock: Clock.fixed(now),
    );
    final runtime = AppRuntime(
      environment: base.environment,
      capabilities: base.capabilities,
      auth: base.auth,
      cards: base.cards,
      paymentCodes: base.paymentCodes,
      scanPayments: base.scanPayments,
      transactions: base.transactions,
      securitySettings: base.securitySettings,
      offlinePayments: offline,
      brightness: base.brightness,
      connectivity: base.connectivity,
      lifecycle: base.lifecycle,
      feedback: base.feedback,
    );
    card =
        CampusCardService.withStore(InMemorySecureCredentialStore(), runtimeFactory: () => runtime);
    source = _Source()..name = (await base.cards.currentCard())!.ownerName;
    bridge = BandOfflineAuthorization(
      auth: _Auth(),
      accounts: _Accounts(),
      card: card,
      storage: storage,
      source: source,
    );
    addTearDown(card.dispose);
    addTearDown(offline.dispose);
    addTearDown(base.offlinePayments.dispose);
    addTearDown(base.dispose);
  });

  test('original credential provider uses the selected card and original wire fields', () async {
    final context = await bridge.context();
    final result = await bridge.export(context);
    expect(result['t'], 'offline.cred');
    expect(result['cardID'], cardId);
    expect(result['privateKey'], pair.privateKeyHex);
    expect(result['pubX'], pair.publicKeyXHex);
    expect(result['pubY'], pair.publicKeyYHex);
    expect(result['authorInfo'], List.filled(144, 'ab').join());
    expect(result['checksum'], Sm2OfflineCrypto.deviceChecksum('DEMO-DEVICE-0001'));
    expect(result['expiresAt'], DateTime.utc(2027, 1, 1).millisecondsSinceEpoch / 1000);
    expect(result.containsKey('accountScope'), false);
    expect((await repository.read(cardId, deviceCode: 'DEMO-DEVICE-0001'))!.used, 0);
  });

  test('145-byte and bounded grants cannot be exported to the wrist', () async {
    final context = await bridge.context();
    await install(bytes: 145);
    await expectLater(
      bridge.export(context),
      throwsA(isA<WearFailure>().having((e) => e.code, 'code', 'PAYLOAD_TOO_LARGE')),
    );
    await install(uses: 20);
    await expectLater(
      bridge.export(context),
      throwsA(isA<WearFailure>().having((e) => e.code, 'code', 'OFFLINE_GRANT_REQUIRED')),
    );
  });

  test('missing or expired current-card grant never exports a newer unrelated grant', () async {
    final context = await bridge.context();
    await repository.remove(cardId);
    await expectLater(bridge.export(context), throwsA(isA<WearFailure>()));
    await install(expiry: DateTime.utc(2026, 12, 5));
    await expectLater(bridge.export(context), throwsA(isA<WearFailure>()));
  });

  test('old account context cannot be reused for export', () async {
    final context = await bridge.context();
    source.scope = 'different-account';
    await expectLater(
      bridge.export(context),
      throwsA(isA<WearFailure>().having((e) => e.code, 'code', 'SESSION_MISMATCH')),
    );
  });

  test('opening the image route without consent never generates a payment code', () async {
    await expectLater(
      bridge.phoneImageFor('synthetic-node'),
      throwsA(isA<WearFailure>().having((e) => e.code, 'code', 'OFFLINE_CONSENT_REQUIRED')),
    );
    expect((await repository.read(cardId, deviceCode: 'DEMO-DEVICE-0001'))!.used, 0);
  });

  testWidgets('bounded grant still renders on phone and reserves one original use', (tester) async {
    final result = await tester.runAsync(() async {
      await install(uses: 20);
      final context = await bridge.context();
      await storage.setXiaomiOfflineAllowed(context.keyFor('synthetic-node'), true);
      await expectLater(bridge.export(context), throwsA(isA<WearFailure>()));
      return bridge.phoneImageFor('synthetic-node').timeout(const Duration(seconds: 5));
    });
    expect(result!['png'], isA<String>());
    expect((await repository.read(cardId, deviceCode: 'DEMO-DEVICE-0001'))!.used, 1);
  });
  testWidgets('consented phone-image route reuses the original PNG provider', (tester) async {
    final result = await tester.runAsync(() async {
      final context = await bridge.context();
      await storage.setXiaomiOfflineAllowed(context.keyFor('synthetic-node'), true);
      return bridge.phoneImageFor('synthetic-node').timeout(const Duration(seconds: 5));
    });
    final png = base64Decode(result!['png'] as String);
    expect(png.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
    expect(result['generatedAt'], now.millisecondsSinceEpoch);
    expect(result['expiresAt'], now.millisecondsSinceEpoch + 30000);
    expect(result.containsKey('privateKey'), false);
    expect((await repository.read('OTHER-CARD', deviceCode: 'DEMO-DEVICE-0001'))!.used, 0);
  });
}
