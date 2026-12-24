import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';

import 'api/api_client.dart' as group3_api;
import 'api_session.dart';
import 'app_config.dart';
import 'app_scope.dart';
import 'core/alerts/alert_center.dart';
import 'core/api_client.dart';
import 'core/widgets/module_drawer.dart';
import 'data/expiry_repository.dart';
import 'data/low_stock_repository.dart';
import 'data/reconciliation_repository.dart';
import 'features/dashboard/screens/dashboard_frame.dart';
import 'screens/admin_history_screen.dart';
import 'features/dashboard/screens/purchases_screen.dart';
import 'features/dashboard/screens/today_overview_screen.dart';
import 'features/dashboard/screens/summary_screen.dart';
import 'features/dashboard/screens/today_screen.dart';
import 'l10n/app_strings.dart';
import 'modules/customer_order_notifications/module.dart';
import 'modules/customers_refills_prescriptions/module.dart';
import 'modules/inventory_batches_stock_ledger/screens/inventory_dashboard_screen.dart';
import 'modules/inventory_batches_stock_ledger/services/inventory_service.dart';
import 'modules/offline_sync_reliability/module.dart';
import 'modules/outward_sales_report_scanning/module.dart';
import 'modules/purchase_invoice_scanning/module.dart';
import 'modules/suppliers_purchase_orders/module.dart';
import 'modules/udhaar_credit_payments/module.dart';
import 'modules/whatsapp_notifications/module.dart';
import 'screens/account_setup_screen.dart';
import 'screens/create_shop_screen.dart';
import 'screens/dashboard_screen.dart';
import 'screens/email_history_screen.dart';
import 'screens/expiry_dashboard_screen.dart';
import 'core/offline/offline_sync.dart';
import 'core/offline/offline_download.dart';
import 'widgets/offline_banner.dart';
import 'core/theme/brand_colors.dart';
import 'screens/home_shell.dart';
import 'screens/sync_status_screen.dart';
import 'widgets/pharmacy_bottom_navigation.dart';
import 'screens/hubs/customers_hub_screen.dart';
import 'screens/hubs/sales_reports_hub_screen.dart';
import 'screens/hubs/stock_hub_screen.dart';
import 'screens/legal_information_screen.dart';
import 'screens/login_screen.dart';
import 'screens/low_stock_screen.dart';
import 'screens/new_bill_screen.dart';
import 'screens/bills/bills_screen.dart';
import 'screens/master_catalogue_screen.dart';
import 'screens/notifications_screen.dart';
import 'screens/prescriptions_screen.dart';
import 'screens/reconciliation_screen.dart';
import 'screens/sales_report_screen.dart';
import 'screens/scan_inventory_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/shop_list_screen.dart';
import 'screens/shop_screen.dart';
import 'screens/welcome_screen.dart';
import 'widgets/app_shell.dart';
import 'widgets/shop_in_use.dart';

import 'core/localization/language_controller.dart';
import 'features/shell/screens/main_shell_screen.dart';
import 'features/transactions/screens/transactions_hub_screen.dart';
import 'modules/catalogue_search_units/module.dart';
import 'modules/suppliers_purchase_orders/providers/supplier_po_provider.dart';
import 'core/stock_store.dart';
import 'l10n/strings.dart';
import 'l10n/catalog.dart';

void main() {
  // A plain network client, created outside the app's zone so the offline
  // layer can use it to sync without looping back into itself.
  final network = http.Client();
  // Every request in the app goes through the offline layer: saves made
  // without a connection are queued and synced when it returns, and screens
  // show their last loaded data while offline.
  http.runWithClient(() async {
    WidgetsFlutterBinding.ensureInitialized();
    // Open in the language chosen on this device last time.
    await AppLanguage.restore();
    SupplierPOProvider(); // loads when someone signs in
    // One bottom bar for the whole app; module screens use their back button.
    PharmacyBottomNavigation.visible = false;
    // Open signed in when this device kept the sign-in (also offline).
    if (await ApiSession.restore()) {
      // Online: renew the token now so the first screens do not get 401s.
      // Offline this fails fast and the app opens on the saved data.
      final renewed = await ApiSession.refresh()
          .timeout(const Duration(seconds: 5), onTimeout: () => false);
      if (!renewed && ApiSession.sessionEnded) ApiSession.clear();
    }
    await AlertCenter.instance.loadDeviceSettings();
    setUpOfflineDownload(OfflineSync.instance);
    OfflineSync.instance.start(network);
    runApp(const PharmacyApp());
  }, () => OfflineAwareClient(network, OfflineSync.instance));
}

class PharmacyApp extends StatefulWidget {
  const PharmacyApp({
    super.key,
    this.home,
    this.apiClient,
    this.initialLanguage = 'en',
  });

  final Widget? home;
  final group3_api.ApiClient? apiClient;
  final String initialLanguage;

  @override
  State<PharmacyApp> createState() => _PharmacyAppState();
}

class _PharmacyAppState extends State<PharmacyApp> {
  final LanguageController _langController = LanguageController();
  late group3_api.ApiClient _api;
  late String _language;

  @override
  void initState() {
    super.initState();
    _langController.addListener(_onLocaleChange);
    // A test or preview may start in a given language; otherwise the saved one.
    if (widget.initialLanguage != 'en') {
      AppLanguage.current = widget.initialLanguage;
      AppLanguage.notifier.value = widget.initialLanguage;
    }
    _language = AppLanguage.current;
    AppLanguage.notifier.addListener(_onAppLanguage);
    _api =
        widget.apiClient ??
        group3_api.ApiClient(
          baseUrl: AppConfig.baseUrl,
          headers: {
            'X-User-Id': AppConfig.userId,
            'X-Store-Id': AppConfig.storeId,
            'X-Store-Role': AppConfig.storeRole,
            'X-Store-Name': AppConfig.storeName,
          },
        );
  }

  @override
  void dispose() {
    _langController.removeListener(_onLocaleChange);
    AppLanguage.notifier.removeListener(_onAppLanguage);
    super.dispose();
  }

  /// Pages that can be opened without signing in.
  static const Set<String> _publicPages = {'/login', '/terms', '/privacy'};

  /// Every other page asks a signed-out person to sign in first (e.g. an old
  /// bookmark). Only in the real app; tests open pages directly.
  late final Map<String, WidgetBuilder> _guardedRoutes = {
    for (final MapEntry(key: name, value: page) in _routes.entries)
      name: _publicPages.contains(name)
          ? page
          : (context) => ApiSession.keepsSignIn && !ApiSession.isSignedIn
              ? const LoginScreen()
              : page(context),
  };

  /// The pages open when the app starts or is reloaded at [address]: one Home,
  /// then the page itself, so Back leads to Home.
  List<Route<dynamic>> _firstPages(String address) {
    Route<dynamic> page(String name, WidgetBuilder builder) =>
        MaterialPageRoute<dynamic>(builder: builder, settings: RouteSettings(name: name));
    final name = Uri.tryParse(address)?.path ?? '/';
    final home = startScreen();
    final signedIn = home is DashboardScreen;
    final builder = name.startsWith('/tickets/')
        ? (BuildContext _) => SupportConsoleScreen(ticketId: name.substring('/tickets/'.length))
        : _routes[name];
    final atStart = name == '/' || name == '/dashboard' || builder == null;
    return [
      page(signedIn ? '/dashboard' : '/', (_) => home),
      if (signedIn && !atStart && name != '/login') page(name, builder),
      if (!signedIn && _publicPages.contains(name)) page(name, builder!),
      if (!signedIn && name != '/' && !_publicPages.contains(name))
        page('/login', (_) => const LoginScreen()),
    ];
  }

  late final Map<String, WidgetBuilder> _routes = {
    '/login': (_) => const LoginScreen(),
    '/terms': (_) =>
        const LegalInformationScreen(document: LegalDocument.terms),
    '/privacy': (_) =>
        const LegalInformationScreen(document: LegalDocument.privacy),
    '/account-setup': (_) => const AccountSetupScreen(),
    '/dashboard': (_) => DashboardScreen(
      userRole: ApiSession.user['role']?.toString() ?? '',
      userName: ApiSession.user['fullName']?.toString() ?? 'Account',
    ),
    '/shop': (_) => ShopScreen(
      userRole: ApiSession.user['role']?.toString() ?? '',
      shopId: ApiSession.user['ownerStoreId']?.toString(),
    ),
    '/shops': (_) => const ShopListScreen(),
    '/scan': (_) => ScanInventoryScreen(
      userRole: ApiSession.user['role']?.toString() ?? '',
      storeId: ApiSession.user['ownerStoreId']?.toString(),
    ),
    '/notifications': (_) => const NotificationsScreen(),
    '/settings': (context) => SettingsScreen(
      passwordUpdated:
          ModalRoute.of(context)?.settings.arguments == true,
    ),
    '/new-bill': (_) => const NewBillScreen(),
    '/bills': (_) => const BillsScreen(),
    '/master-catalogue': (_) => const MasterCatalogueScreen(),
    '/sales-report': (_) => const SalesReportScreen(),
    '/outward-sales': (_) => const OutwardSalesReportScanningScreen(),
    '/m7-shell': (ctx) => MainShellScreen(
      onLogout: () {
        ApiSession.clear();
        Navigator.of(ctx)
            .pushNamedAndRemoveUntil('/login', (route) => false);
      },
    ),
    '/create-shop': (_) => const CreateShopScreen(),
    '/email-history': (_) => const EmailHistoryScreen(),
    '/admin-issues': (_) => const SupportConsoleScreen(),
    // Super Admin: sign-ins, shop changes, bills and stock actions.
    '/admin-history': (_) => const AdminHistoryScreen(),
    '/prescriptions': (_) => PrescriptionsScreen(
      userRole: ApiSession.user['role']?.toString() ?? '',
      shopId: ApiSession.user['ownerStoreId']?.toString(),
    ),
    // Optional argument: a batch number to open the Batches tab on
    // (Today's "View batch").
    '/inventory': (ctx) {
      final arg = ModalRoute.of(ctx)?.settings.arguments;
      return Module5InventoryScreen(
        initialBatchSearch: arg is String && arg.isNotEmpty ? arg : null,
      );
    },
    '/m6': (_) => const PharmacyHome(),
    '/expiry': (_) => const ExpiryDashboardScreen(),
    '/low-stock': (_) => const LowStockScreen(),
    '/reconcile': (_) => const ReconciliationScreen(),
    // Home card's heading: today at a glance, with links to the pages below.
    '/today-overview': (_) => TodayOverviewScreen(storeId: StockStore.idOr('demo-store')),
    // Home's buttons pass the page to open and show only that page;
    // with no page given, all three pages are offered as tabs.
    '/today-dashboard': (ctx) {
      final page = ModalRoute.of(ctx)?.settings.arguments as DashboardTab?;
      return DashboardHome(
        initialTab: page ?? DashboardTab.today,
        singlePage: page != null,
      );
    },
    // Sync status for the whole app (replaces the old M12 home page).
    '/offline-sync': (_) => const SyncStatusScreen(),
    '/support': (_) => const OfflineSyncReliabilityScreen(initialRoute: '/support'),
    // Bottom-bar hubs: Home · Stock · ＋ · Purchases · Customers.
    '/stock': (_) => const StockHubScreen(),
    '/purchases': (_) => const AppShell(
      selectedTab: AppTab.purchases,
      hideBackButton: true,
      body: TransactionsHubScreen(
        showTopBar: false,
        includeSalesTab: false,
      ),
    ),
    // Old name for the Purchases tab, kept for existing links.
    '/transactions': (_) => const AppShell(
      selectedTab: AppTab.purchases,
      body: TransactionsHubScreen(
        showTopBar: false,
        includeSalesTab: false,
      ),
    ),
    '/customers-hub': (_) => const CustomersHubScreen(),
    '/sales-hub': (_) => const SalesReportsHubScreen(),
    '/group3': (_) => const HomeShell(),
    '/customers': (_) => const CustomersRefillsPrescriptionsScreen(),
    '/udhaar': (_) => const UdhaarCreditPaymentsScreen(),
    '/whatsapp-notifications': (_) =>
        const WhatsappNotificationsScreen(),
    '/customer-orders': (_) => const CustomerOrderNotificationsScreen(),
    '/suppliers': (_) => const SuppliersPurchaseOrdersScreen(),
    '/purchase-invoices': (_) => const PurchaseInvoiceScanningScreen(),
    '/catalogue': (_) => const CatalogueModuleScreen(),
  };

  /// The owner picked a language (Settings or a language button): every
  /// screen, including ones already open, redraws in it.
  void _onAppLanguage() {
    if (!mounted) return;
    setState(() => _language = AppLanguage.current);
    void rebuild(Element element) {
      element.markNeedsBuild();
      element.visitChildren(rebuild);
    }

    (context as Element).visitChildren(rebuild);
  }

  void _onLocaleChange() {
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        Provider<ExpiryRepository>(
          create: (_) => ExpiryRepository(ApiClient()),
        ),
        Provider<LowStockRepository>(
          create: (_) => LowStockRepository(ApiClient()),
        ),
        Provider<ReconciliationRepository>(
          create: (_) => ReconciliationRepository(ApiClient()),
        ),
      ],
      child: AppScope(
        api: _api,
        strings: AppStrings(_language),
        onLanguageChanged: AppLanguage.set,
        child: MaterialApp(
          navigatorKey: appNavigatorKey,
          scaffoldMessengerKey: OfflineSync.instance.messengerKey,
          title: tx('Pharmacy Store'),
          debugShowCheckedModeBanner: false,
          locale: _langController.locale,
          theme: ThemeData(
            useMaterial3: true,
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFF0F766E),
              primary: const Color(0xFF0F766E),
              surface: const Color(0xFFF8FAFC),
            ),
            scaffoldBackgroundColor: const Color(0xFFF1F5F9),
            appBarTheme: const AppBarTheme(
              // Same dark green and height as the Home header.
              backgroundColor: BrandColors.header,
              toolbarHeight: BrandColors.headerHeight,
              foregroundColor: Colors.white,
              elevation: 0,
              centerTitle: true,
            ),
          ),
          // The screens are designed for light surfaces; the old dark theme put
          // dark text on a dark background when the device was in dark mode.
          themeMode: ThemeMode.light,
          builder: (context, child) =>
              MobileViewWrapper(
                child: ShopInUseBar(
                  child: OfflineBanner(child: child ?? const SizedBox.shrink()),
                ),
              ),
          home: widget.home,
          routes: widget.home != null
              ? _guardedRoutes
              : {'/': (_) => startScreen(), ..._guardedRoutes},
          onGenerateInitialRoutes: widget.home == null ? _firstPages : null,
          onGenerateRoute: (settings) {
            final name = settings.name ?? '';
            if (name.startsWith('/tickets/')) {
              final hasToken = (ApiSession.accessToken ?? '').isNotEmpty;
              return MaterialPageRoute<void>(
                settings: settings,
                builder: (_) => hasToken
                    ? SupportConsoleScreen(ticketId: name.substring('/tickets/'.length))
                    : (widget.home ?? const WelcomeScreen()),
              );
            }
            return null;
          },
        ),
      ),
    );
  }
}

/// Hosts the three dashboard tabs, keeping each screen's state alive.
class DashboardHome extends StatefulWidget {
  const DashboardHome({
    super.key,
    this.initialTab = DashboardTab.today,
    this.singlePage = false,
    this.storeId,
  });

  /// Tab to open on (Home's buttons open Summary or Purchases directly).
  final DashboardTab initialTab;

  /// Show only [initialTab], titled with its name, without the tab row.
  final bool singlePage;

  /// Shop to show; the signed-in shop when not given.
  final String? storeId;

  @override
  State<DashboardHome> createState() => _DashboardHomeState();
}

class _DashboardHomeState extends State<DashboardHome> {
  late DashboardTab _tab = widget.initialTab;
  late final String _storeId = widget.storeId ?? StockStore.idOr('demo-store');

  @override
  Widget build(BuildContext context) {
    final String shop = (DashboardShop.name ?? '').trim();
    if (widget.singlePage) {
      final String page = switch (widget.initialTab) {
        DashboardTab.today => "Today's tasks",
        DashboardTab.summary => 'Daily summary',
        DashboardTab.purchases => 'Purchases',
      };
      return Scaffold(
        appBar: AppBar(
          titleSpacing: 0,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(tx(page), overflow: TextOverflow.ellipsis),
              if (shop.isNotEmpty)
                Text(
                  tx(shop),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: Colors.white70),
                ),
            ],
          ),
        ),
        body: DashboardHost(child: _page(widget.initialTab)),
      );
    }
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(tx(shop.isEmpty ? 'Today & reports' : shop), overflow: TextOverflow.ellipsis),
            if (shop.isNotEmpty)
              Text(
                tx('Today & reports'),
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: Colors.white70),
              ),
          ],
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(46),
          child: Row(
            children: <Widget>[
              for (final DashboardTab t in DashboardTab.values)
                Expanded(
                  child: InkWell(
                    key: Key('dashboard_tab_${t.name}'),
                    onTap: () => setState(() => _tab = t),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: <Widget>[
                        Text(
                          tx(switch (t) {
                            DashboardTab.today => 'Today',
                            DashboardTab.summary => 'Summary',
                            DashboardTab.purchases => 'Purchases',
                          }),
                          style: TextStyle(
                            color: t == _tab ? Colors.white : Colors.white70,
                            fontSize: 14,
                            fontWeight: t == _tab ? FontWeight.w700 : FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Container(
                          height: 3,
                          color: t == _tab ? Colors.white : Colors.transparent,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      body: DashboardHost(child: _tabs()),
    );
  }

  Widget _tabs() {
    return IndexedStack(
      index: _tab.index,
      children: <Widget>[for (final DashboardTab t in DashboardTab.values) _page(t)],
    );
  }

  Widget _page(DashboardTab t) {
    void select(DashboardTab next) => setState(() => _tab = next);
    return switch (t) {
      DashboardTab.today => TodayScreen(storeId: _storeId, activeTab: _tab, onTabSelected: select),
      DashboardTab.summary => SummaryScreen(storeId: _storeId, activeTab: _tab, onTabSelected: select),
      DashboardTab.purchases => PurchasesScreen(storeId: _storeId, activeTab: _tab, onTabSelected: select),
    };
  }
}

class Module5InventoryScreen extends StatefulWidget {
  const Module5InventoryScreen({super.key, this.initialBatchSearch});

  /// When set, opens on the Batches tab searched to this batch number.
  final String? initialBatchSearch;

  @override
  State<Module5InventoryScreen> createState() => _Module5InventoryScreenState();
}

class _Module5InventoryScreenState extends State<Module5InventoryScreen> {
  late final InventoryService _inventoryService;
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  @override
  void initState() {
    super.initState();
    _inventoryService = InventoryService(initialStoreId: StockStore.id);
    final batch = widget.initialBatchSearch;
    if (batch != null) _inventoryService.setSearchQuery(batch);
    _inventoryService.syncAllFromBackend();
  }

  @override
  void dispose() {
    _inventoryService.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: _scaffoldKey,
      drawer: const ModuleDrawer(activeModuleNumber: 5),
      body: InventoryDashboardScreen(
        service: _inventoryService,
        onOpenDrawer: () => _scaffoldKey.currentState?.openDrawer(),
        initialSearch: widget.initialBatchSearch,
      ),
    );
  }
}

class PharmacyHome extends StatefulWidget {
  const PharmacyHome({super.key});

  @override
  State<PharmacyHome> createState() => _PharmacyHomeState();
}

class _PharmacyHomeState extends State<PharmacyHome> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final pages = [
      const BlankHomePage(),
      const ExpiryDashboardScreen(),
      const LowStockScreen(),
      const ReconciliationScreen(),
      const SettingsPage(),
    ];

    return Scaffold(
      body: IndexedStack(index: _index, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (value) => setState(() => _index = value),
        destinations: [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            label: tx('Home'),
          ),
          NavigationDestination(
            icon: Icon(Icons.event_busy_outlined),
            label: tx('Expiry'),
          ),
          NavigationDestination(
            icon: Icon(Icons.inventory_2_outlined),
            label: tx('Low Stock'),
          ),
          NavigationDestination(
            icon: Icon(Icons.fact_check_outlined),
            label: tx('Reconcile'),
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            label: tx('Settings'),
          ),
        ],
      ),
    );
  }
}

class BlankHomePage extends StatelessWidget {
  const BlankHomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: Column(
          children: [
            Text(
              tx('Pharmacy Store'),
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            Text(
              tx('Mobile View'),
              style: TextStyle(fontSize: 11, color: Colors.white70),
            ),
          ],
        ),
      ),
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 76,
                  height: 76,
                  decoration: BoxDecoration(
                    color: const Color(0xFFCCFBF1),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Icon(
                    Icons.local_pharmacy_rounded,
                    size: 40,
                    color: Color(0xFF0F766E),
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  tx('Pharmacy App'),
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  tx('Manage expiry, low stock, and inventory reconciliation from the navigation bar.'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    color: Color(0xFF64748B),
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tx('Settings'))),
      body: Center(
        child: Text(tx('Settings – not implemented yet')),
      ),
    );
  }
}

const double kMobileFrameWidth = 360;
const Color kMobileFrameBackdrop = Color(0xFFE2E8F0);

class MobileViewWrapper extends StatelessWidget {
  const MobileViewWrapper({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth > 500) {
          return Scaffold(
            backgroundColor: kMobileFrameBackdrop,
            body: Center(
              child: Container(
                width: kMobileFrameWidth,
                height: constraints.maxHeight > 620
                    ? 680
                    : constraints.maxHeight * 0.96,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(28),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.12),
                      blurRadius: 24,
                      offset: const Offset(0, 8),
                    ),
                  ],
                  border: Border.all(
                    color: const Color(0xFFCBD5E1),
                    width: 1.5,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: child,
              ),
            ),
          );
        }
        return child;
      },
    );
  }
}


/// Where the app opens: Home when this device kept a sign-in (shop owner or
/// Super Admin who has finished setup), otherwise the welcome pages.
Widget startScreen() {
  final role = ApiSession.user['role']?.toString() ?? '';
  final ready = ApiSession.isSignedIn &&
      (role == 'SUPER_ADMIN' ||
          (role == 'SHOP_OWNER' && ApiSession.onboarding['mustChangePassword'] != true));
  if (!ready) return const WelcomeScreen();
  return DashboardScreen(
    userRole: role,
    userName: ApiSession.user['fullName']?.toString() ?? 'Account',
  );
}
