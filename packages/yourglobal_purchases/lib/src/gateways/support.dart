// Small helpers the store gateways share. Nothing here touches a plugin.

/// The store could not be asked what it sells (a billing fault, no connection). The paywall shows
/// "not available" for it. The message never carries a purchase token or a signed transaction.
class StoreQueryException implements Exception {
  const StoreQueryException(this.message);

  final String message;

  @override
  String toString() => 'StoreQueryException: $message';
}

const String _removed = '[removed]';

// A purchase token or a signed transaction is one unbroken run of base64url characters and dots;
// nothing a user reads is.
final RegExp _tokenLike = RegExp(r'[A-Za-z0-9_\-.]{32,}');

/// [text] with every proof taken out: each of [known] wherever it stands, and anything shaped like
/// a token or a signed transaction. A proof is a bearer credential (model.dart), so it must not
/// reach an error message, a state or a log line.
String withoutProof(String text, {Iterable<String> known = const []}) {
  var out = text;
  for (final proof in known) {
    if (proof.isNotEmpty) out = out.replaceAll(proof, _removed);
  }
  return out.replaceAll(_tokenLike, _removed);
}

/// The store's message of an error, with no proof in it; null when the store said nothing.
String? storeErrorText(String? message, {Iterable<String> known = const []}) {
  if (message == null || message.isEmpty) return null;
  return withoutProof(message, known: known);
}
