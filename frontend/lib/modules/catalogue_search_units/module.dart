import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/module_drawer.dart';
import 'models/medicine_model.dart';
import 'services/catalogue_service.dart';
import 'widgets/add_edit_medicine_dialog.dart';
import 'widgets/medicine_detail_sheet.dart';
import 'widgets/pack_unit_converter_card.dart';

/// Screen for Module 2: Medicine Catalogue, Search & Units.
/// Authoritatively handles:
/// - Stable Product Identity (MED-XXXXXX)
/// - Duplicate collision checks on exact (name, strength, form)
/// - Pack-to-base unit conversion factors (>= 1)
/// - Ranked search across names, generic composition, category, manufacturer, and product ID.
class CatalogueModuleScreen extends StatefulWidget {
  final VoidCallback? onOpenDrawer;
  final CatalogueService? service;

  const CatalogueModuleScreen({
    super.key,
    this.onOpenDrawer,
    this.service,
  });

  @override
  State<CatalogueModuleScreen> createState() => _CatalogueModuleScreenState();
}

class _CatalogueModuleScreenState extends State<CatalogueModuleScreen>
    with SingleTickerProviderStateMixin {
  late final CatalogueService _service;
  late final TabController _tabController;

  final TextEditingController _searchController = TextEditingController();
  String _selectedCategory = 'All';
  String _statusFilter = 'active'; // 'active', 'all', 'inactive', 'low_stock'

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? CatalogueService();
    _tabController = TabController(length: 3, vsync: this);
    // Background sync from backend API
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _service.syncFromBackend();
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _openAddMedicineModal() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AddEditMedicineDialog(service: _service),
    );
  }

  void _openDetailSheet(Medicine med) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => MedicineDetailSheet(medicine: med, service: _service),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _service,
      builder: (context, _) {
        final filteredMeds = _service.search(
          query: _searchController.text,
          status: _statusFilter,
          category: _selectedCategory,
        );

        return Scaffold(
          backgroundColor: AppTheme.backgroundLight,
          drawer: widget.onOpenDrawer == null ? const ModuleDrawer(activeModuleNumber: 2) : null,
          appBar: AppBar(
            backgroundColor: AppTheme.backgroundLight,
            elevation: 0,
            leadingWidth: Navigator.of(context).canPop() ? 92 : 56,
            leading: Builder(
              builder: (ctx) {
                final canPop = Navigator.of(ctx).canPop();
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (canPop)
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Back',
                        icon: const Icon(
                          Icons.arrow_back_rounded,
                          size: 20,
                          color: AppTheme.slateDark,
                        ),
                        onPressed: () => Navigator.of(ctx).maybePop(),
                      ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: AppTheme.surfaceCard,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: AppTheme.slateBorder),
                        ),
                        child: const Icon(Icons.grid_view_rounded, size: 16, color: AppTheme.slateDark),
                      ),
                      tooltip: 'All System Modules',
                      onPressed: () {
                        if (widget.onOpenDrawer != null) {
                          widget.onOpenDrawer!();
                        } else {
                          Scaffold.of(ctx).openDrawer();
                        }
                      },
                    ),
                  ],
                );
              },
            ),
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: const [
                    Flexible(
                      child: Text(
                        'Pharmacy Store',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: AppTheme.slateDark),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    SizedBox(width: 4),
                    Text(
                      '• Module 2',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppTheme.primaryTeal),
                    ),
                  ],
                ),
                const Text(
                  'Medicine Catalogue, Search & Units',
                  style: TextStyle(fontSize: 11, color: AppTheme.slateMuted),
                ),
              ],
            ),
            actions: [
              IconButton(
                icon: _service.isLoading
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.primaryTeal),
                      )
                    : const Icon(Icons.sync_rounded, size: 20, color: AppTheme.slateDark),
                tooltip: 'Sync Catalogue with Backend',
                onPressed: _service.isLoading ? null : () => _service.syncFromBackend(),
              ),
              const SizedBox(width: 8),
            ],
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(48),
              child: Container(
                color: AppTheme.backgroundLight,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TabBar(
                  controller: _tabController,
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  labelColor: AppTheme.primaryTeal,
                  unselectedLabelColor: AppTheme.slateMuted,
                  indicatorColor: AppTheme.primaryTeal,
                  indicatorWeight: 3,
                  labelStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  tabs: [
                    Tab(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.medication_outlined, size: 16),
                          const SizedBox(width: 6),
                          Text('Catalogue (${filteredMeds.length})'),
                        ],
                      ),
                    ),
                    const Tab(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.swap_horiz_rounded, size: 16),
                          SizedBox(width: 6),
                          Text('Unit Converter'),
                        ],
                      ),
                    ),
                    const Tab(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.verified_outlined, size: 16),
                          SizedBox(width: 6),
                          Text('Rules & Invariants'),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          body: TabBarView(
            controller: _tabController,
            children: [
              // TAB 1: Catalogue & Search
              _buildCatalogueTab(filteredMeds),

              // TAB 2: Interactive Unit Converter
              _buildConverterTab(),

              // TAB 3: Rules & Data Contracts
              _buildRulesTab(),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            backgroundColor: AppTheme.primaryTeal,
            foregroundColor: Colors.white,
            elevation: 2,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Add Medicine', style: TextStyle(fontWeight: FontWeight.bold)),
            onPressed: _openAddMedicineModal,
          ),
        );
      },
    );
  }

  // ===========================================================================
  // TAB 1: CATALOGUE LIST & SEARCH
  // ===========================================================================

  Widget _buildCatalogueTab(List<Medicine> meds) {
    return Column(
      children: [
        // KPI Strip
        Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          color: AppTheme.backgroundLight,
          child: Row(
            children: [
              _buildKpiCard('Total Items', _service.totalMedicines.toString(), Icons.folder_copy_outlined, AppTheme.blueInfo),
              const SizedBox(width: 8),
              _buildKpiCard('Active', _service.activeMedicinesCount.toString(), Icons.check_circle_outline, AppTheme.emeraldGreen),
              const SizedBox(width: 8),
              _buildKpiCard('Low Stock', _service.lowStockCount.toString(), Icons.warning_amber_rounded, AppTheme.roseDanger),
            ],
          ),
        ),

        // Search Bar
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: TextField(
            controller: _searchController,
            decoration: InputDecoration(
              hintText: 'Search by Brand, Composition, ID, Manufacturer...',
              prefixIcon: const Icon(Icons.search, color: AppTheme.primaryTeal, size: 20),
              suffixIcon: _searchController.text.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear, size: 18, color: AppTheme.slateMuted),
                      onPressed: () {
                        _searchController.clear();
                        setState(() {});
                      },
                    )
                  : null,
            ),
            onChanged: (_) => setState(() {}),
          ),
        ),

        // Status & Category Filter Chips
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Row(
            children: [
              // Status selector
              _buildFilterChip('Active Only', _statusFilter == 'active', () {
                setState(() => _statusFilter = 'active');
              }),
              _buildFilterChip('All Items', _statusFilter == 'all', () {
                setState(() => _statusFilter = 'all');
              }),
              _buildFilterChip('Low Stock', _statusFilter == 'low_stock', () {
                setState(() => _statusFilter = 'low_stock');
              }),
              _buildFilterChip('Inactive', _statusFilter == 'inactive', () {
                setState(() => _statusFilter = 'inactive');
              }),

              const VerticalDivider(width: 16, thickness: 1, color: AppTheme.slateBorder),

              // Categories
              ...['All', ...MedicineCategories.all].map((cat) {
                final isSelected = _selectedCategory == cat;
                return _buildFilterChip(cat, isSelected, () {
                  setState(() => _selectedCategory = cat);
                });
              }),
            ],
          ),
        ),

        const SizedBox(height: 4),

        // Medicines List
        Expanded(
          child: meds.isEmpty
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.medication_liquid_outlined, size: 48, color: AppTheme.slateMuted),
                      const SizedBox(height: 12),
                      Text(
                        _searchController.text.isNotEmpty
                            ? 'No medicines match "${_searchController.text}"'
                            : 'No medicines in catalogue',
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppTheme.slateDark),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Try clearing search filters or add a new medicine.',
                        style: TextStyle(fontSize: 12, color: AppTheme.slateMuted),
                      ),
                    ],
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 80),
                  itemCount: meds.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final med = meds[index];
                    return _buildMedicineCard(med);
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildMedicineCard(Medicine med) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: med.isLowStock && med.isActive ? AppTheme.amberWarning.withValues(alpha: 0.5) : AppTheme.slateBorder,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => _openDetailSheet(med),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Top row: Product ID, Category, Status badge
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: AppTheme.tealTint,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: AppTheme.primaryTeal.withValues(alpha: 0.3)),
                      ),
                      child: Text(
                        med.productId,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.primaryTealDark,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: AppTheme.backgroundLight,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        med.category,
                        style: const TextStyle(fontSize: 10, color: AppTheme.slateMuted),
                      ),
                    ),
                    const Spacer(),
                    if (!med.isActive)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppTheme.roseLight,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const Text(
                          'INACTIVE',
                          style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: AppTheme.roseDanger),
                        ),
                      )
                    else if (med.isLowStock)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppTheme.amberLight,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const Text(
                          'LOW STOCK',
                          style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: AppTheme.amberWarning),
                        ),
                      ),
                  ],
                ),

                const SizedBox(height: 10),

                // Name & Composition
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            med.name,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: AppTheme.slateDark,
                            ),
                          ),
                          if (med.genericName.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              med.genericName,
                              style: const TextStyle(
                                fontSize: 12,
                                fontStyle: FontStyle.italic,
                                color: AppTheme.slateMuted,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    // Strength badge
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: AppTheme.backgroundLight,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: AppTheme.slateBorder),
                      ),
                      child: Text(
                        med.strength,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.slateDark,
                        ),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 10),
                const Divider(color: AppTheme.slateBorder, height: 1),
                const SizedBox(height: 10),

                // Conversion formula & Stock breakdown
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.swap_horiz_rounded, size: 14, color: AppTheme.primaryTeal),
                        const SizedBox(width: 4),
                        Text(
                          '1 ${med.packUnit} = ${med.unitsPerPack} ${med.saleUnit}s',
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppTheme.primaryTealDark),
                        ),
                      ],
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${med.currentStock} ${med.saleUnit}s',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: med.isLowStock ? AppTheme.roseDanger : AppTheme.slateDark,
                          ),
                        ),
                        Text(
                          ' (${med.stockInPacksSummary})',
                          style: const TextStyle(fontSize: 10, color: AppTheme.slateMuted),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildKpiCard(String title, String value, IconData icon, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: AppTheme.surfaceCard,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppTheme.slateBorder),
        ),
        child: Row(
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(value, style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: color)),
                  Text(
                    title,
                    style: const TextStyle(fontSize: 10, color: AppTheme.slateMuted),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFilterChip(String label, bool isSelected, VoidCallback onSelected) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: FilterChip(
        label: Text(label, style: TextStyle(fontSize: 11, color: isSelected ? Colors.white : AppTheme.slateDark)),
        selected: isSelected,
        selectedColor: AppTheme.primaryTeal,
        backgroundColor: AppTheme.surfaceCard,
        checkmarkColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        onSelected: (_) => onSelected(),
      ),
    );
  }

  // ===========================================================================
  // TAB 2: INTERACTIVE PACK & UNIT CONVERTER TOOL
  // ===========================================================================

  Widget _buildConverterTab() {
    final activeMeds = _service.medicines.where((m) => m.isActive).toList();

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Interactive Standalone Converter Card
        const PackUnitConverterCard(
          packUnit: 'strip',
          saleUnit: 'tablet',
          unitsPerPack: 10,
          samplePackPrice: 120.0,
          isInteractive: true,
        ),

        const SizedBox(height: 20),

        // Quick conversion test for existing catalogue items
        const Text(
          'Quick Medicine Ratio Check',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: AppTheme.slateDark),
        ),
        const SizedBox(height: 6),
        const Text(
          'Tap any medicine to test its pack-to-loose conversion factor.',
          style: TextStyle(fontSize: 12, color: AppTheme.slateMuted),
        ),
        const SizedBox(height: 12),

        ...activeMeds.take(5).map((m) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: PackUnitConverterCard(
              packUnit: m.packUnit,
              saleUnit: m.saleUnit,
              unitsPerPack: m.unitsPerPack,
              isInteractive: true,
            ),
          );
        }),
      ],
    );
  }

  // ===========================================================================
  // TAB 3: RULES & INTEGRITY INVARIANTS
  // ===========================================================================

  Widget _buildRulesTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _buildRuleCard(
          number: '1',
          title: 'Authoritative Stable Product Identity',
          description:
              'Product IDs are generated as immutable "MED-XXXXXX" (e.g. MED-000101). Editing a medicine preserves its productId unconditionally.',
          icon: Icons.fingerprint_rounded,
        ),
        const SizedBox(height: 12),
        _buildRuleCard(
          number: '2',
          title: 'Normalized Duplicate Detection',
          description:
              'Duplicate validation checks exact normalized (name, strength, form) for active medicines. Different strengths (e.g. Paracetamol 500mg vs 650mg) or forms (Tablet vs Syrup) are permitted distinct catalogue items.',
          icon: Icons.copy_outlined,
        ),
        const SizedBox(height: 12),
        _buildRuleCard(
          number: '3',
          title: 'Pack-to-Base Unit Conversion Invariant',
          description:
              'Every product defines a pack_unit, sale_unit, and integer conversion factor >= 1 (e.g., 1 strip = 10 tablets). Inward stock is normalized: Base Units = Packs × Factor. Stored ledger movements always represent normalized base units.',
          icon: Icons.calculate_outlined,
        ),
        const SizedBox(height: 12),
        _buildRuleCard(
          number: '4',
          title: 'Soft Deactivation vs Deletion',
          description:
              'Medicines are never hard deleted to preserve relational integrity across historical purchase orders, inward goods receipts, and sales movements. Inactive medicines can be reactivated anytime.',
          icon: Icons.archive_outlined,
        ),
      ],
    );
  }

  Widget _buildRuleCard({
    required String number,
    required String title,
    required String description,
    required IconData icon,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.slateBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: AppTheme.tealTint,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Center(
              child: Icon(icon, color: AppTheme.primaryTeal, size: 20),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Rule $number: $title',
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: AppTheme.slateDark),
                ),
                const SizedBox(height: 6),
                Text(
                  description,
                  style: const TextStyle(fontSize: 12, color: AppTheme.slateMuted, height: 1.4),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
