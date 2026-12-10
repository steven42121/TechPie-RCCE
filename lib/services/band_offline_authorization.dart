import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../features/campus_card/domain/models/card_models.dart';
import '../features/campus_card/domain/models/offline_models.dart';
import 'auth_service.dart';
import 'campus_card_service.dart';
import 'storage_service.dart';
import 'third_party_auth_service.dart';
import 'wear/techpie_wear_data_source.dart';
import 'wear/wear_protocol.dart';

class BandOfflineContext {
  const BandOfflineContext(this.scope, this.cardId, this.binding);
  final String scope;
  final String cardId;
  final String binding;
  String keyFor(String node) => sha256.convert(utf8.encode(jsonEncode([binding, node]))).toString();
}

/// Gates the existing phone-image and credential providers for this SDK device.
/// The Xiaomi transport receives maps, never host business services.
class BandOfflineAuthorization {
  BandOfflineAuthorization({
    required this.auth,
    required this.accounts,
    required this.card,
    required this.storage,
    required this.source,
  });
  final AuthService auth;
  final ThirdPartyAuthService accounts;
  final CampusCardService card;
  final StorageService storage;
  final TechPieWearDataSource source;

  String? get scope {
    final session = auth.session;
    if (!auth.isLoggedIn || session == null || session.userId.isEmpty) return null;
    final bindings = accounts.accounts
        .map((a) => [a.platform.id, a.account, a.boundAt.toIso8601String()].join(':'))
        .toList()
      ..sort();
    return sha256.convert(utf8.encode(jsonEncode([session.userId, bindings]))).toString();
  }

  Future<BandOfflineContext> context() async {
    final before = scope;
    if (before == null) throw const WearFailure('ACCOUNT_NOT_READY');
    final owner = await source.account();
    final current = await card.runtime.cards.currentCard();
    if (current == null ||
        !current.status.permitsPayment ||
        owner.name.trim().isEmpty ||
        current.ownerName.trim() != owner.name.trim()) {
      throw const WearFailure('ACCOUNT_NOT_READY');
    }
    if (scope != before || (await source.account()).scope != owner.scope) {
      throw const WearFailure('SESSION_MISMATCH');
    }
    final binding = sha256.convert(utf8.encode(jsonEncode([before, owner.scope, current.id])));
    return BandOfflineContext(before, current.id, binding.toString());
  }

  Future<void> _check(BandOfflineContext expected) async {
    final current = await context();
    if (current.scope != expected.scope || current.binding != expected.binding) {
      throw const WearFailure('SESSION_MISMATCH');
    }
  }

  Future<OfflineAuthorizationView> status(BandOfflineContext context) =>
      card.runtime.offlinePayments.status(context.cardId);

  Future<void> renew(BandOfflineContext context) async {
    await _check(context);
    await card.runtime.offlinePayments.renew(context.cardId, force: true);
    await _check(context);
  }

  /// Restore the original ecard.req provider: a phone-rendered offline code.
  Future<Map<String, Object?>> phoneImageFor(String? node) async {
    if (node == null) throw const WearFailure('SERVICE_NOT_READY');
    final current = await context();
    final key = current.keyFor(node);
    if (!storage.xiaomiOfflineAllowed(key)) {
      throw const WearFailure('OFFLINE_CONSENT_REQUIRED');
    }
    final image = await card.generateOfflinePaymentImage(cardId: current.cardId);
    await _check(current);
    if (!storage.xiaomiOfflineAllowed(key)) {
      throw const WearFailure('OFFLINE_CONSENT_REQUIRED');
    }
    final generatedAt = image['generatedAt'];
    return {
      ...image,
      // Newer wrist clients require an explicit bound; legacy PNG delivery is unchanged.
      if (image['png'] is String && generatedAt is int) 'expiresAt': generatedAt + 30000,
    };
  }

  Future<Map<String, Object?>> export(BandOfflineContext context) async {
    await _check(context);
    final result = await card.exportOfflineCredentialForBand(cardId: context.cardId);
    await _check(context);
    if (result['error'] != null) throw const WearFailure('OFFLINE_GRANT_REQUIRED');
    final author = result['authorInfo'];
    if (result['cardID'] != context.cardId ||
        author is! String ||
        author.isEmpty ||
        author.length.isOdd ||
        !RegExp(r'^[0-9a-fA-F]+$').hasMatch(author)) {
      throw const WearFailure('INVALID_CREDENTIAL');
    }
    if (author.length > 288) throw const WearFailure('PAYLOAD_TOO_LARGE');
    return result;
  }
}
