/// A store's app and its yourglobal.store backend.
///
/// [YourGlobalApp] is the app's shopper as a visitor the store remembers: what they look at and put
/// in a cart feeds the store's reminders, suggestions and reports, as the storefront's own visits
/// do. No method takes an address or a hash: an app on a phone cannot say who its user is, only
/// what they did. The store's own server links the visitor to a user, or a tracked link the app
/// opened does.
///
/// [AppBackend] is the backend that the app's manifest (`backend.yaml`) defines: the user's sign-in
/// (email code, Google, Apple), the state the manifest keeps for them, the routes that run as jobs,
/// purchases, offers and push registration, and billing: what is offered ([Offerings]), what the
/// user may use ([EntitlementView], signed and checked against the keys the build carries), their
/// attributes and currencies. `yg app client --lang dart` writes the typed half of it from the
/// manifest.
library;

export 'src/app.dart'
    show YourGlobalApp, CartLine, PushPlatform, PushReceipt, YourGlobalAppError, maxBatch;
export 'src/backend.dart'
    show
        AppBackend,
        AppEvent,
        AppJob,
        AppPack,
        AppSession,
        paywallSchema,
        Credential,
        StateCollection,
        StateItem,
        StateOwner,
        StatePage;
export 'src/condition.dart' show conditionHolds;
export 'src/entitlements.dart'
    show
        Entitlement,
        EntitlementKey,
        EntitlementRefusal,
        EntitlementRefused,
        EntitlementVerifier,
        EntitlementView,
        Entitlements,
        PriceChange,
        entitlementText,
        mlDsa65Verify;
export 'src/offerings.dart' show OfferingPackage, Offerings, Placement, ShowLimit;
export 'src/storage.dart' show AppStorage, MemoryStorage;
