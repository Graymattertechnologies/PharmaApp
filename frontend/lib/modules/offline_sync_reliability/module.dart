import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../api_session.dart';
import '../../app_config.dart';
import 'admin/admin_api.dart';
import 'admin/admin_app.dart';
import 'admin/admin_providers.dart';
import 'app/router.dart';
import 'app/theme.dart';
import 'core/auth_session.dart';
import 'core/connectivity_monitor.dart';
import 'data/local/app_database.dart';
import 'data/remote/api_client.dart';
import 'data/remote/integrations_api.dart';
import 'data/remote/languages_api.dart';
import 'data/remote/sync_api.dart';
import 'data/remote/tickets_api.dart';
import 'data/remote/tour_api.dart';
import 'features/integrations/integration_health_controller.dart';
import 'features/sync/sync_manager.dart';
import 'features/sync/sync_providers.dart';
import 'features/tickets/tickets_providers.dart';
import 'features/tour/tour_controller.dart';
import 'features/tour/tour_repository.dart';
import 'l10n/language_controller.dart';
import 'l10n/language_repository.dart';
import 'l10n/translations.dart';
import 'main.dart';
import '../../l10n/catalog.dart';

String _resolveApiBaseUrl() {
  final base = AppConfig.baseUrl;
  final uri = Uri.tryParse(base);
  final origin = (uri != null && uri.hasScheme && uri.hasAuthority)
      ? '${uri.scheme}://${uri.authority}'
      : 'http://127.0.0.1:8000';
  return '$origin/api';
}

class OfflineSyncReliabilityScreen extends StatefulWidget {
  const OfflineSyncReliabilityScreen({
    super.key,
    this.initialRoute = '/',
  });

  final String initialRoute;

  @override
  State<OfflineSyncReliabilityScreen> createState() =>
      _OfflineSyncReliabilityScreenState();
}

class _OfflineSyncReliabilityScreenState
    extends State<OfflineSyncReliabilityScreen> {
  Future<_M12Bootstrap>? _bootstrapFuture;

  @override
  void initState() {
    super.initState();
    _bootstrapFuture = _initM12();
  }

  Future<_M12Bootstrap> _initM12() async {
    final db = AppDatabase();
    final dao = db.outboxDao;
    var deviceId = await dao.readMeta(SyncMetaKeys.deviceId);
    if (deviceId == null) {
      deviceId = 'dev_${const Uuid().v4()}';
      await dao.writeMeta(SyncMetaKeys.deviceId, deviceId);
    }

    const session = DevAuthSession();
    final connectivity = PlusConnectivityMonitor();
    final effectiveBaseUrl = _resolveApiBaseUrl();
    final client = ApiClient(baseUrl: effectiveBaseUrl, session: session);
    final api = HttpSyncApi(client);
    final manager = SyncManager(
      dao: dao,
      api: api,
      connectivity: connectivity,
      session: session,
      deviceId: deviceId,
    );
    await manager.start();

    final languages = LanguageRepository(
      dao: dao,
      api: HttpLanguagesApi(client),
    );
    final translations = await bootstrapLanguage(languages);

    return _M12Bootstrap(
      db: db,
      manager: manager,
      connectivity: connectivity,
      api: api,
      client: client,
      session: session,
      languages: languages,
      translations: translations,
      tourRepo: TourRepository(dao: dao, api: HttpTourApi(client)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_M12Bootstrap>(
      future: _bootstrapFuture,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Scaffold(
            appBar: AppBar(
              title: Text(tx('Offline Sync, Integration & Reliability')),
            ),
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(tx('Could not initialize Offline Sync: ${snapshot.error}')),
              ),
            ),
          );
        }
        final b = snapshot.data;
        if (b == null) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        return ProviderScope(
          retry: (_, _) => null,
          overrides: [
            appDatabaseProvider.overrideWithValue(b.db),
            syncManagerProvider.overrideWithValue(b.manager),
            connectivityProvider.overrideWithValue(b.connectivity),
            syncApiProvider.overrideWithValue(b.api),
            integrationsApiProvider.overrideWithValue(
              HttpIntegrationsApi(b.client),
            ),
            ticketsApiProvider.overrideWithValue(HttpTicketsApi(b.client)),
            authSessionProvider.overrideWithValue(b.session),
            languageRepositoryProvider.overrideWithValue(b.languages),
            initialTranslationsProvider.overrideWithValue(b.translations),
            tourRepositoryProvider.overrideWithValue(b.tourRepo),
          ],
          child: _M12RouterView(initialRoute: widget.initialRoute),
        );
      },
    );
  }
}

class _M12RouterView extends StatefulWidget {
  const _M12RouterView({required this.initialRoute});

  final String initialRoute;

  @override
  State<_M12RouterView> createState() => _M12RouterViewState();
}

class _M12RouterViewState extends State<_M12RouterView> {
  late final GoRouter _router;

  @override
  void initState() {
    super.initState();
    // Opened from Help / Report an issue: tickets only, no M12 home page.
    _router = widget.initialRoute.startsWith('/support')
        ? buildSupportRouter(initialLocation: widget.initialRoute)
        : buildRouter(initialLocation: widget.initialRoute);
  }

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return Theme(
      data: buildTheme(brightness),
      child: Router(
        routerDelegate: _router.routerDelegate,
        routeInformationParser: _router.routeInformationParser,
        routeInformationProvider: _router.routeInformationProvider,
      ),
    );
  }
}

class _M12Bootstrap {
  const _M12Bootstrap({
    required this.db,
    required this.manager,
    required this.connectivity,
    required this.api,
    required this.client,
    required this.session,
    required this.languages,
    required this.translations,
    required this.tourRepo,
  });

  final AppDatabase db;
  final SyncManager manager;
  final PlusConnectivityMonitor connectivity;
  final HttpSyncApi api;
  final ApiClient client;
  final AuthSession session;
  final LanguageRepository languages;
  final Translations translations;
  final TourRepository tourRepo;
}

class SupportConsoleScreen extends StatefulWidget {
  const SupportConsoleScreen({super.key, this.ticketId});

  /// Opens on this ticket; the whole list when not given.
  final String? ticketId;

  @override
  State<SupportConsoleScreen> createState() => _SupportConsoleScreenState();
}

class _SupportConsoleScreenState extends State<SupportConsoleScreen> {
  late final GoRouter _router;
  late final ApiClient _client;
  late final HttpAdminTicketsApi _api;
  late final Future<void> _ready;

  @override
  void initState() {
    super.initState();
    _router = buildAdminRouter(ticketId: widget.ticketId);
    _client = ApiClient(
      baseUrl: _resolveApiBaseUrl(),
      session: const DevAuthSession(),
    );
    _api = HttpAdminTicketsApi(_client);
    _ready = _ensureTranslations();
  }

  Future<void> _ensureTranslations() async {
    if (Translations.current.english.messages.isNotEmpty) return;
    final db = AppDatabase();
    final repo = LanguageRepository(
      dao: db.outboxDao,
      api: HttpLanguagesApi(_client),
    );
    await bootstrapLanguage(repo);
  }

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fullName = ApiSession.user['fullName']?.toString().trim();
    final displayName =
        (fullName != null && fullName.isNotEmpty) ? fullName : 'Super Admin';
    final brightness = Theme.of(context).brightness;
    return FutureBuilder<void>(
      future: _ready,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        return ProviderScope(
          retry: (_, _) => null,
          overrides: [
            adminApiProvider.overrideWithValue(_api),
            adminDisplayNameProvider.overrideWithValue(displayName),
          ],
          child: Theme(
            data: buildTheme(brightness),
            child: Router(
              routerDelegate: _router.routerDelegate,
              routeInformationParser: _router.routeInformationParser,
              routeInformationProvider: _router.routeInformationProvider,
            ),
          ),
        );
      },
    );
  }
}
