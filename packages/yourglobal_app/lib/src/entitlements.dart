// What the user may use, as the server signed it (GET …/me/entitlements).
//
// The answer carries an ML-DSA-65 signature over a text built from its own fields. The app's public
// keys are written into the build by `yg app client` and never fetched, because a proxy on the
// phone could swap a fetched key. Two are carried: the one in use and a spare, so a key can change
// without stranding builds. Signing stops a proxy, not a patched app: what the server delivers is
// gated on the server, and only what lives on the phone relies on this answer.
//
// The clock rule: the phone keeps the latest server time it has seen (`signed_at` of an answer that
// verified). A device clock set back before it makes "now" unknown, and an answer kept for offline
// use is not used while it is: the plan then reads as not active and `clockUnknown` says why, until
// the server is reached again.

import 'dart:convert';
import 'dart:typed_data';

import 'package:pqcrypto/pqcrypto.dart';

/// One of the app's public keys for entitlements, as `yg app client` writes it into the generated
/// client.
class EntitlementKey {
  const EntitlementKey(this.id, this.publicKey);

  /// The key's name, which the signed answer carries as `key_id`.
  final String id;

  /// The ML-DSA-65 public key, base64url without padding.
  final String publicKey;

  Uint8List get bytes {
    try {
      return Uint8List.fromList(base64Url.decode(base64Url.normalize(publicKey)));
    } on FormatException {
      return Uint8List(0);
    }
  }
}

/// The sizes of an ML-DSA-65 public key and signature (FIPS 204, Table 2).
const int mlDsa65PublicKeyBytes = 1952;
const int mlDsa65SignatureBytes = 3309;

/// True when [signature] is [publicKey]'s ML-DSA-65 signature over [message], pure, with an empty
/// context: what the server's `Key.Sign` makes. False for anything malformed.
bool mlDsa65Verify({
  required List<int> publicKey,
  required List<int> message,
  required List<int> signature,
}) {
  if (publicKey.length != mlDsa65PublicKeyBytes || signature.length != mlDsa65SignatureBytes) {
    return false;
  }
  try {
    return MlDsa.verify(
      Uint8List.fromList(publicKey),
      Uint8List.fromList(message),
      Uint8List.fromList(signature),
      DilithiumParams.mlDsa65,
    );
  } on Object {
    return false;
  }
}

/// The new recurring price of a subscription and when it starts, as the signed answer says it.
class PriceChange {
  const PriceChange({
    this.at = '',
    required this.priceMilli,
    required this.currency,
    this.needsConsent = false,
  });

  /// RFC 3339 UTC of the renewal the new price starts at; empty when the store has not said.
  final String at;

  /// The new price for one period in thousandths of the currency's unit (5990 is 5.99).
  final int priceMilli;

  /// The three letters of the currency.
  final String currency;

  /// True while the store holds the subscription to the user's answer: without agreeing, the plan
  /// ends at [at].
  final bool needsConsent;

  DateTime? get atTime => at.isEmpty ? null : DateTime.tryParse(at);

  /// The new price in the currency's units, for a figure; the words use the store's own money
  /// format when it has one.
  double get price => priceMilli / 1000;

  static PriceChange? of(Object? v) {
    if (v is! Map) return null;
    final at = v['at'],
        milli = v['price_milli'],
        currency = v['currency'],
        consent = v['needs_consent'];
    if ((at != null && at is! String) ||
        milli is! int ||
        milli <= 0 ||
        currency is! String ||
        currency.length != 3 ||
        consent is! bool) {
      return null;
    }
    return PriceChange(
      at: at as String? ?? '',
      priceMilli: milli,
      currency: currency,
      needsConsent: consent,
    );
  }

  Map<String, Object?> toJson() => {
    if (at.isNotEmpty) 'at': at,
    'price_milli': priceMilli,
    'currency': currency,
    'needs_consent': needsConsent,
  };

  /// The token the signed text carries: `at|milli|currency|consent`, `-` for an empty at.
  String get text => '${at.isEmpty ? '-' : at}|$priceMilli|$currency|$needsConsent';

  @override
  bool operator ==(Object other) =>
      other is PriceChange &&
      other.at == at &&
      other.priceMilli == priceMilli &&
      other.currency == currency &&
      other.needsConsent == needsConsent;

  @override
  int get hashCode => Object.hash(at, priceMilli, currency, needsConsent);
}

/// One plan the user has or lacks, as signed. The strings are kept as the server wrote them: the
/// signed text is made from them.
class Entitlement {
  const Entitlement({
    required this.name,
    required this.active,
    this.until = '',
    this.state = 'none',
    this.renews = false,
    this.store = '',
    this.fixUrl = '',
    this.priceChange,
    this.trial = '',
  });

  /// The plan's name in the app's manifest.
  final String name;
  final bool active;

  /// RFC 3339 UTC, or empty when the plan has no end.
  final String until;

  /// `active`, `grace`, `canceled`, `on_hold`, `paused`, `expired`, `pending` or `none`.
  final String state;
  final bool renews;

  /// `google`, `apple`, `test`, `web`, `grant` or empty.
  final String store;

  /// The store's page for putting the payment right; empty when there is none.
  final String fixUrl;

  /// A rise the store will make at the next renewal, while it is pending or agreed; null otherwise.
  /// It is in the signed text, so a proxy can neither hide a rise nor invent one.
  final PriceChange? priceChange;

  /// `platform` while the plan runs on the days the platform gives with no card, `store` while a
  /// subscription with a card on file is in the store's free or paid introductory period, empty
  /// otherwise. Only a format 2 answer carries it, and then it is signed.
  final String trial;

  DateTime? get untilTime => until.isEmpty ? null : DateTime.tryParse(until);

  bool get isGrace => state == 'grace';
  bool get isOnHold => state == 'on_hold';
  bool get isPaused => state == 'paused';

  /// The plan runs on a trial now, of either kind.
  bool get isTrial => isPlatformTrial || isStoreTrial;
  bool get isPlatformTrial => trial == 'platform';
  bool get isStoreTrial => trial == 'store';

  /// [format] is the answer's: 1 reads no `trial` (a format 1 answer does not sign it, so a word of
  /// it is not believed), 2 requires it.
  static Entitlement? of(String name, Object? v, {int format = 1}) {
    if (v is! Map) return null;
    final active = v['active'], renews = v['renews'];
    if (active is! bool || renews is! bool) return null;
    String s(String k) => v[k] is String ? v[k] as String : '';
    PriceChange? change;
    if (v['price_change'] != null) {
      // Named, so it must be whole: a rise half written is a malformed answer, not no rise.
      change = PriceChange.of(v['price_change']);
      if (change == null) return null;
    }
    var trial = '';
    if (format == 2) {
      // Always present in format 2: a missing or odd one is a malformed answer, not no trial.
      final t = v['trial'];
      if (t is! String) return null;
      trial = t;
    }
    return Entitlement(
      name: name,
      active: active,
      until: s('until'),
      state: s('state'),
      renews: renews,
      store: s('store'),
      fixUrl: s('fix_url'),
      priceChange: change,
      trial: trial,
    );
  }

  Map<String, Object?> toJson() => {
    'active': active,
    'until': until,
    'state': state,
    'renews': renews,
    'store': store,
    'fix_url': fixUrl,
    if (priceChange != null) 'price_change': priceChange!.toJson(),
    if (trial.isNotEmpty) 'trial': trial,
  };

  String _line(int format) =>
      'entitlement: $name active=$active until=${_dash(until)} state=${_dash(state)} renews=$renews store=${_dash(store)} fix_url=${_dash(fixUrl)} price_change=${priceChange?.text ?? '-'}'
      '${format == 2 ? ' trial=${_dash(trial)}' : ''}';
}

String _dash(String s) => s.isEmpty ? '-' : s;

/// An answer whose signature verified, for this app, this user and (when it was asked for) this
/// nonce.
class Entitlements {
  const Entitlements._(
    this.raw,
    this.byName,
    this.user,
    this.nonce,
    this.signedAt,
    this.refreshBy,
    this.keyId,
  );

  /// The body as the server sent it.
  final Map<String, Object?> raw;
  final Map<String, Entitlement> byName;
  final String user;
  final String nonce;

  /// The server's time when it signed.
  final DateTime signedAt;

  /// The moment this answer must be asked again by.
  final DateTime refreshBy;
  final String keyId;

  Entitlement? operator [](String plan) => byName[plan];
}

/// Why an answer was refused.
enum EntitlementRefusal {
  /// The build carries no public key (it was made before `yg app client` wrote them).
  noKeys,

  /// The answer does not read.
  malformed,

  /// `key_id` names none of the carried keys.
  unknownKey,

  /// The signature is not the key's over the answer's text: the answer was changed, or another key
  /// signed it.
  badSignature,

  /// The answer is for another user than the one signed in.
  wrongUser,

  /// The answer does not carry the nonce that was sent: an old answer played again.
  wrongNonce,
}

class EntitlementRefused implements Exception {
  const EntitlementRefused(this.reason);

  final EntitlementRefusal reason;

  @override
  String toString() => 'EntitlementRefused(${reason.name})';
}

/// The format the answer is in: the body's `format` (absent is 1, and 2 adds `trial`), or null for
/// any other value, which is a bad answer.
int? entitlementFormat(Map<String, Object?> body) {
  if (!body.containsKey('format')) return 1;
  return body['format'] == 2 ? 2 : null;
}

/// The text the server signs for [body]: the app, the user, the nonce, both times, the key, then
/// each plan by name. Built from the body's own strings, so no time or flag is rewritten on the
/// way, and with the header of the body's own `format` (absent is v1; 2 is v2, which ends each
/// plan's line with `trial=`). Null when the body does not read.
String? entitlementText(Map<String, Object?> body, {required String handle, required String app}) {
  final format = entitlementFormat(body);
  if (format == null) return null;
  final user = body['user'],
      nonce = body['nonce'],
      signedAt = body['signed_at'],
      refreshBy = body['refresh_by'],
      keyId = body['key_id'];
  final plans = body['entitlements'];
  if (user is! String ||
      nonce is! String ||
      signedAt is! String ||
      refreshBy is! String ||
      keyId is! String ||
      plans is! Map) {
    return null;
  }
  final names = plans.keys.whereType<String>().toList()..sort();
  final lines = <String>[
    format == 2 ? 'yourglobal.store entitlements v2' : 'yourglobal.store entitlements v1',
    'app: $handle/$app',
    'user: $user',
    'nonce: $nonce',
    'signed_at: $signedAt',
    'refresh_by: $refreshBy',
    'key: $keyId',
  ];
  for (final n in names) {
    final e = Entitlement.of(n, plans[n], format: format);
    if (e == null) return null;
    lines.add(e._line(format));
  }
  return lines.join('\n');
}

/// Checks the signed answers of one app against the keys the build carries.
class EntitlementVerifier {
  EntitlementVerifier({required this.handle, required this.app, required this.keys});

  final String handle;
  final String app;
  final List<EntitlementKey> keys;

  /// The answer, when its signature verifies. [user] is the user signed in; [nonce] is what was
  /// sent with the request (null when checking an answer kept from before, where only the
  /// signature, the app and the user count).
  Entitlements verify(Map<String, Object?> body, {String? user, String? nonce}) {
    if (keys.isEmpty) throw const EntitlementRefused(EntitlementRefusal.noKeys);
    final text = entitlementText(body, handle: handle, app: app);
    final sig = body['signature'], keyId = body['key_id'];
    if (text == null || sig is! String) {
      throw const EntitlementRefused(EntitlementRefusal.malformed);
    }
    final signedAt = DateTime.tryParse('${body['signed_at']}'),
        refreshBy = DateTime.tryParse('${body['refresh_by']}');
    if (signedAt == null || refreshBy == null) {
      throw const EntitlementRefused(EntitlementRefusal.malformed);
    }
    final i = keys.indexWhere((k) => k.id == keyId);
    if (i < 0) throw const EntitlementRefused(EntitlementRefusal.unknownKey);
    Uint8List sigBytes;
    try {
      sigBytes = Uint8List.fromList(base64Url.decode(base64Url.normalize(sig)));
    } on FormatException {
      throw const EntitlementRefused(EntitlementRefusal.malformed);
    }
    if (!mlDsa65Verify(publicKey: keys[i].bytes, message: utf8.encode(text), signature: sigBytes)) {
      throw const EntitlementRefused(EntitlementRefusal.badSignature);
    }
    if (user != null && body['user'] != user) {
      throw const EntitlementRefused(EntitlementRefusal.wrongUser);
    }
    if (nonce != null && body['nonce'] != nonce) {
      throw const EntitlementRefused(EntitlementRefusal.wrongNonce);
    }
    final plans = <String, Entitlement>{};
    final format = entitlementFormat(body)!;
    (body['entitlements'] as Map).forEach(
      (k, v) => plans[k as String] = Entitlement.of(k, v, format: format)!,
    );
    return Entitlements._(
      body,
      plans,
      body['user'] as String,
      body['nonce'] as String,
      signedAt.toUtc(),
      refreshBy.toUtc(),
      keyId as String,
    );
  }
}

/// What the app may rely on at this moment: the last answer that verified, judged against the
/// clock.
class EntitlementView {
  const EntitlementView({
    this.answer,
    required this.now,
    this.fresh = false,
    this.clockUnknown = false,
    this.refusal,
    this.offline = false,
  });

  /// The newest answer that verified, or null when none ever has.
  final Entitlements? answer;

  /// The moment the judgement is made at: the phone's clock.
  final DateTime now;

  /// The answer came from the server a moment ago, rather than from the phone's memory.
  final bool fresh;

  /// The phone's clock is before a server time it has seen: nothing kept can be judged until the
  /// server answers again.
  final bool clockUnknown;

  /// Why the newest answer was refused, when it was: the answer before it is kept and used until
  /// its end.
  final EntitlementRefusal? refusal;

  /// The server could not be reached; the kept answer is used until its end.
  final bool offline;

  /// The kept answer's end has passed.
  bool get stale => answer != null && !now.isBefore(answer!.refreshBy);

  /// Whether the answer may be used at all: it exists, its end has not passed and the clock is
  /// known.
  bool get usable => answer != null && !stale && !clockUnknown;

  Entitlement? operator [](String plan) => answer?.byName[plan];

  /// Whether [plan] is running now. A plan with an end is judged by it too, except in grace, which
  /// the server has already counted as running.
  bool isActive(String plan) {
    final e = this[plan];
    if (e == null || !usable || !e.active) return false;
    final end = e.untilTime;
    return end == null || e.isGrace || now.isBefore(end);
  }

  /// Every plan that is running now.
  List<String> get activePlans => answer == null
      ? const []
      : [
          for (final n in answer!.byName.keys)
            if (isActive(n)) n,
        ];
}
