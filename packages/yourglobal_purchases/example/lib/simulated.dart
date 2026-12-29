// A session on a simulated backend and a simulated app store, from package:yourglobal_purchases/testing.dart.
import 'package:yourglobal_purchases/testing.dart';
import 'package:yourglobal_purchases/yourglobal_purchases.dart';

Future<PurchaseSession> simulatedSession() async {
  final server = FakeBackendServer(app: 'windowsill', clock: DateTime.now)
    ..paywalls['windowsill-plus'] = _paywall
    ..setPlacement(
      'add_plant',
      paywall: 'windowsill-plus',
      selected: 'year',
      packages: [
        FakeBackendServer.package('month', 'plus_month', google: 'plus_month', plan: 'plus'),
        FakeBackendServer.package('year', 'plus_year', google: 'plus_year', plan: 'plus'),
      ],
    );
  final store =
      FakeStoreGateway(
          kind: StoreKind.play,
          products: [
            FakeStoreGateway.product('plus_month', price: '€2.99', rawPrice: 2.99),
            FakeStoreGateway.product('plus_year', price: '€29.99', rawPrice: 29.99, period: 'P1Y'),
          ],
        )
        // The store takes the payment as soon as the user presses Continue.
        ..onBuy = (product, accountId) => [
          FakeStoreGateway.purchase(product.id, accountId: accountId, store: StoreKind.play),
        ];
  final storage = MemoryStorage();
  final session = PurchaseSession(
    backend: await server.backend(storage),
    gateway: store,
    storage: storage,
    appName: 'Windowsill',
    planName: 'Plus',
  );
  await session.start();
  return session;
}

/// The paywall as the dashboard publishes it. You design it there; you do not write this by hand.
const Map<String, Object?> _paywall = {
  'schema': 1,
  'default_locale': 'en',
  'theme': {
    'background': {'light': '#f7f2e8', 'dark': '#151a15'},
    'surface': {'light': '#ffffff', 'dark': '#1f261f'},
    'text': {'light': '#1f2a20', 'dark': '#f1efe6'},
    'muted': {'light': '#5c6656', 'dark': '#aab3a4'},
    'accent': {'light': '#2e5a3c', 'dark': '#9cc7a4'},
    'on_accent': {'light': '#ffffff', 'dark': '#10170f'},
  },
  'words': {
    'en': {
      'title': 'Room for all your plants',
      'lead': '{{app}} {{plan}} reminds you of every plant.',
      'f1': 'As many plants as you like',
      'f2': 'A reminder for each of them',
      'f3': 'Cancel whenever you like',
      'best': 'Save {{saving}}',
      'buy': 'Continue',
      'close': 'Not now',
      'restore': 'Restore purchases',
      'terms': 'Terms',
      'privacy': 'Privacy',
    },
  },
  'steps': [
    {
      'id': 'main',
      'body': [
        {'type': 'space', 'size': 24},
        {'type': 'text', 'role': 'title', 'words': 'title'},
        {'type': 'text', 'role': 'body', 'colour': 'muted', 'words': 'lead'},
        {
          'type': 'features',
          'items': [
            {'icon': 'check-circle', 'words': 'f1'},
            {'icon': 'bell', 'words': 'f2'},
            {'icon': 'heart', 'words': 'f3'},
          ],
        },
        {
          'type': 'packages',
          'layout': 'row',
          'badges': [
            {'package': 'year', 'words': 'best'},
          ],
        },
      ],
      'foot': [
        {'type': 'purchase', 'words': 'buy'},
        {'type': 'button', 'action': 'close', 'look': 'plain', 'words': 'close'},
        {
          'type': 'stack',
          'axis': 'row',
          'gap': 12,
          'align': 'center',
          'children': [
            {'type': 'button', 'action': 'restore', 'look': 'plain', 'words': 'restore'},
            {
              'type': 'button',
              'action': 'terms',
              'look': 'plain',
              'words': 'terms',
              'url': 'https://example.com/terms',
            },
            {
              'type': 'button',
              'action': 'privacy',
              'look': 'plain',
              'words': 'privacy',
              'url': 'https://example.com/privacy',
            },
          ],
        },
      ],
    },
  ],
};
