import 'dart:convert';
import 'dart:typed_data';

import 'package:pqcrypto/pqcrypto.dart';
import 'package:yourglobal_app/yourglobal_app.dart';

/// A key the way the server makes one: ML-DSA-65 from a 32-byte seed. Signs the text of an answer
/// and nothing else.
class TestSigner {
  TestSigner(int seedByte, this.id) {
    final (pub, sec) = MlDsa.generateKeyPairSeeded(
      DilithiumParams.mlDsa65,
      Uint8List.fromList(List.filled(32, seedByte)),
    );
    _pub = pub;
    _sec = sec;
  }

  final String id;
  late final Uint8List _pub;
  late final Uint8List _sec;

  /// What `yg app client` writes into the build.
  EntitlementKey get key => EntitlementKey(id, base64Url.encode(_pub).replaceAll('=', ''));

  /// The body the server answers: [plans] by name, signed over the text of its own fields.
  Map<String, Object?> answer({
    required String handle,
    required String app,
    required String user,
    required String nonce,
    required DateTime signedAt,
    required DateTime refreshBy,
    Map<String, Map<String, Object?>> plans = const {},
    String? keyId,
    int? format,
  }) {
    String t(DateTime d) => '${d.toUtc().toIso8601String().split('.').first}Z';
    final body = <String, Object?>{
      'entitlements': plans,
      'user': user,
      'nonce': nonce,
      'signed_at': t(signedAt),
      'refresh_by': t(refreshBy),
      'key_id': keyId ?? id,
      'format': ?format,
    };
    final text = entitlementText(body, handle: handle, app: app)!;
    final sig = MlDsa.sign(_sec, Uint8List.fromList(utf8.encode(text)), DilithiumParams.mlDsa65);
    body['signature'] = base64Url.encode(sig).replaceAll('=', '');
    return body;
  }
}

Map<String, Object?> plan({
  bool active = true,
  String until = '',
  String state = 'active',
  bool renews = true,
  String store = 'google',
  String fixUrl = '',
  Map<String, Object?>? priceChange,
  String? trial,
}) => {
  'active': active,
  'until': until,
  'state': state,
  'renews': renews,
  'store': store,
  'fix_url': fixUrl,
  'price_change': ?priceChange,
  'trial': ?trial,
};
