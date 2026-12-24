import '../../api_session.dart';
import '../../modules/inventory_batches_stock_ledger/services/inventory_service.dart';
import '../server_address.dart';
import '../stock_store.dart';
import 'offline_stock_count.dart';
import 'offline_sync.dart';

/// What "Download for offline" keeps on the device for the shop in use: the
/// lists the main screens open with, in the exact form those screens ask for
/// them (a saved page is found by its address). Pages the person has opened
/// before are refreshed too, by [OfflineSync] itself.
void setUpOfflineDownload(OfflineSync sync) {
  sync.downloadAddresses = offlineDownloadAddresses;
  sync.downloadSteps
    ..clear()
    ..add(_downloadStockAndBatches);
  OfflineStockCount(sync).install();
}

List<Uri> offlineDownloadAddresses() {
  if (!ApiSession.isSignedIn) return const [];
  final origin = ServerAddress.origin;
  final v1 = ServerAddress.v1;
  final shop = StockStore.id;
  if (shop == 'no-shop-open' || shop == StockStore.fallback) {
    return [Uri.parse('$origin/api/users/me')];
  }
  return [
    // Home, New Bill, Stock: the shop's stock lines (medicine search offline
    // is answered from this list).
    Uri.parse('$origin/api/inventory/items'),
    Uri.parse('$origin/api/shops/me'),
    Uri.parse('$origin/api/users/me'),
    // Bills: the first page of "All" and of "Today".
    Uri.parse('$origin/api/bills').replace(queryParameters: {'limit': '30', 'offset': '0'}),
    // Suppliers and purchase orders.
    Uri.parse('$v1/stores/$shop/suppliers').replace(queryParameters: {'active_only': 'false'}),
    Uri.parse('$v1/stores/$shop/suppliers').replace(queryParameters: {'active_only': 'true'}),
    Uri.parse('$v1/stores/$shop/purchase-orders'),
    // Stock counts: the list of counts, and the batches a new count lists
    // (so a count can be started offline).
    Uri.parse('$v1/stores/$shop/inventory/reconciliations').replace(queryParameters: {'page': '1', 'page_size': '20'}),
    Uri.parse('$v1/stores/$shop/inventory/count-lines'),
  ];
}

/// Stock & batches reads its own lists (one per medicine): load them the way
/// the screen does, so every page it needs is saved as it goes.
Future<void> _downloadStockAndBatches() async {
  final shop = StockStore.id;
  if (!ApiSession.isSignedIn || shop == 'no-shop-open' || shop == StockStore.fallback) return;
  final service = InventoryService(initialStoreId: shop);
  try {
    await service.checkBackendConnectivity();
    await Future.wait([
      service.fetchInventoryFromBackend(),
      service.fetchLedgerFromBackend(),
    ]);
  } finally {
    service.dispose();
  }
}
