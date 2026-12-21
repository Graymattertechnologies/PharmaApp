import '../api_session.dart';

/// The shop whose stock every screen reads and writes.
///
/// All stock (New Bill, supplier bills, purchase-order receipts, sales
/// registers, manual adjustments, stock counts) lives in one list on the
/// server, keyed by the signed-in shop's real id. Screens used to send
/// placeholder ids such as 'main_store' or 'default_store', which split the
/// stock into separate piles; they now all use this.
abstract final class StockStore {
  /// Used only when nobody is signed in (e.g. widget tests).
  static const String fallback = 'main_store';

  static String get id => idOr(fallback);

  /// The signed-in shop, or [placeholder] when nobody is signed in (keeps a
  /// module's old default for its own tests).
  static String idOr(String placeholder) {
    final user = ApiSession.user;
    final value = (user['ownerStoreId'] ?? user['storeId'] ?? '').toString().trim();
    if (value.isNotEmpty) return value;
    // Signed in without a shop (a Super Admin who has not opened one): the
    // server refuses this id, so no sample or other shop's data can appear.
    return ApiSession.isSignedIn ? 'no-shop-open' : placeholder;
  }
}
