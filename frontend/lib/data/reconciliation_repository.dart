import '../core/api_client.dart';
import '../core/app_config.dart';
import '../core/offline/offline_sync.dart';
import '../core/stock_store.dart';
import '../models/reconciliation.dart';

class ReconciliationRepository {
  ReconciliationRepository(this._api);
  final ApiClient _api;

  String get _base => '/stores/${StockStore.idOr(AppConfig.storeId)}/inventory/reconciliations';

  Future<ReconPage> list({int page = 1, int pageSize = 20}) async => ReconPage.fromJson(
        await _api.get(_base, query: {'page': '$page', 'page_size': '$pageSize'})
            as Map<String, dynamic>,
      );

  Future<Reconciliation> start({String? note}) async {
    if (!OfflineSync.instance.isOnline) {
      // Same rule as the server: one open count at a time.
      final open = (await list()).items.where(
            (r) => r.status == ReconStatus.inProgress || r.status == ReconStatus.pendingApproval,
          );
      if (open.isNotEmpty) {
        throw ApiException('An open reconciliation session already exists for this store.');
      }
    }
    final res = await _api.post(_base, body: {
      if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
    }) as Map<String, dynamic>;
    // Offline: started on this device from the last downloaded batch list.
    if (res['queued'] == true) return (await detail(res['id'].toString(), pageSize: 1)).recon;
    return Reconciliation.fromJson(res);
  }

  /// [view] is one of: all, uncounted, variance.
  Future<ReconDetail> detail(
    String id, {
    String view = 'all',
    String query = '',
    int page = 1,
    int pageSize = 50,
  }) async =>
      ReconDetail.fromJson(
        await _api.get('$_base/$id', query: {
          'view': view,
          if (query.trim().isNotEmpty) 'q': query.trim(),
          'page': '$page',
          'page_size': '$pageSize',
        }) as Map<String, dynamic>,
      );

  /// A null value clears that batch's count. Sent in chunks of 500 (server limit).
  Future<void> saveCounts(String id, Map<String, double?> counts) async {
    final entries = counts.entries.toList();
    for (var i = 0; i < entries.length; i += 500) {
      final chunk = entries.skip(i).take(500);
      await _api.put('$_base/$id/counts', body: {
        'counts': [
          for (final e in chunk) {'batch_id': e.key, 'counted_base': e.value},
        ],
      });
    }
  }

  Future<Reconciliation> submit(String id) => _finish(id, 'submit');

  Future<Reconciliation> approve(String id) => _finish(id, 'approve');

  Future<Reconciliation> cancel(String id) => _finish(id, 'cancel');

  /// Offline the step is kept on this device and synced later (after any
  /// counts saved before it); the count then shows its new status from the
  /// copy worked out on the device.
  Future<Reconciliation> _finish(String id, String step) async {
    final res = await _api.post('$_base/$id/$step') as Map<String, dynamic>;
    if (res['queued'] == true) return (await detail(id, pageSize: 1)).recon;
    return Reconciliation.fromJson(res);
  }
}
