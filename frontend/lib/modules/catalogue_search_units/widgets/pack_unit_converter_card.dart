import 'package:flutter/material.dart';
import '../../../core/theme/app_theme.dart';
import '../services/catalogue_service.dart';
import '../../../l10n/catalog.dart';

/// Interactive Pack and Unit Converter Widget (Module 2).
/// Demonstrates bidirectional conversion between pack units (e.g. strip)
/// and smallest sale base units (e.g. tablet), enforcing immutable conversion rules.
class PackUnitConverterCard extends StatefulWidget {
  final String packUnit;
  final String saleUnit;
  final int unitsPerPack;
  final double? samplePackPrice;
  final bool isInteractive;

  const PackUnitConverterCard({
    super.key,
    required this.packUnit,
    required this.saleUnit,
    required this.unitsPerPack,
    this.samplePackPrice,
    this.isInteractive = true,
  });

  @override
  State<PackUnitConverterCard> createState() => _PackUnitConverterCardState();
}

class _PackUnitConverterCardState extends State<PackUnitConverterCard> {
  final TextEditingController _packsController = TextEditingController(text: '3');
  final TextEditingController _looseController = TextEditingController(text: '35');
  final TextEditingController _priceController = TextEditingController();

  int _calculatedBaseUnits = 0;
  String _calculatedPacksSummary = '';
  double? _calculatedLoosePrice;

  @override
  void initState() {
    super.initState();
    if (widget.samplePackPrice != null) {
      _priceController.text = widget.samplePackPrice!.toStringAsFixed(2);
    }
    _recalculate();
  }

  void _recalculate() {
    final factor = widget.unitsPerPack > 0 ? widget.unitsPerPack : 1;

    // Packs -> Base Units
    final packs = int.tryParse(_packsController.text.trim()) ?? 0;
    _calculatedBaseUnits = CatalogueService.packsToUnits(packs, factor);

    // Base Units -> Packs + Loose
    final loose = int.tryParse(_looseController.text.trim()) ?? 0;
    final res = CatalogueService.unitsToPacks(loose, factor);
    if (res.looseUnits == 0) {
      _calculatedPacksSummary = '${res.packs} ${widget.packUnit}${res.packs != 1 ? 's' : ''}';
    } else {
      _calculatedPacksSummary =
          '${res.packs} ${widget.packUnit}${res.packs != 1 ? 's' : ''} + ${res.looseUnits} ${widget.saleUnit}${res.looseUnits != 1 ? 's' : ''}';
    }

    // Price per loose unit
    final price = double.tryParse(_priceController.text.trim());
    if (price != null && price > 0) {
      _calculatedLoosePrice = CatalogueService.looseUnitPrice(price, factor);
    } else {
      _calculatedLoosePrice = null;
    }

    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _packsController.dispose();
    _looseController.dispose();
    _priceController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final factor = widget.unitsPerPack > 0 ? widget.unitsPerPack : 1;

    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.slateBorder),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppTheme.tealTint,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.swap_horiz_rounded,
                  color: AppTheme.primaryTeal,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tx('Pack & Unit Conversion Math'),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.slateDark,
                      ),
                    ),
                    Text(
                      '1 ${widget.packUnit} = $factor ${widget.saleUnit}${factor > 1 ? 's' : ''} (Conversion factor: $factor)',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppTheme.slateMuted,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: AppTheme.emeraldLight,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  tx('×$factor Ratio'),
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.primaryTealDark,
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 16),
          const Divider(color: AppTheme.slateBorder, height: 1),
          const SizedBox(height: 16),

          // Two Conversion Columns
          Row(
            children: [
              // Direction 1: Packs -> Base Units
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppTheme.backgroundLight,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.slateBorder),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tx('Packs → ${widget.saleUnit.toUpperCase()}S'),
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.primaryTealDark,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _packsController,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          suffixText: widget.packUnit,
                          suffixStyle: const TextStyle(fontSize: 11, color: AppTheme.slateMuted),
                        ),
                        onChanged: (_) => _recalculate(),
                      ),
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(8),
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color: AppTheme.tealTint,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(tx('Inward Stock Result:'), style: TextStyle(fontSize: 10, color: AppTheme.slateMuted)),
                            Text(
                              '$_calculatedBaseUnits ${widget.saleUnit}s',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: AppTheme.primaryTealDark,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(width: 12),

              // Direction 2: Base Units -> Packs + Remainder
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppTheme.backgroundLight,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.slateBorder),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${widget.saleUnit.toUpperCase()}S → PACKS',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.blueInfo,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _looseController,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          suffixText: widget.saleUnit,
                          suffixStyle: const TextStyle(fontSize: 11, color: AppTheme.slateMuted),
                        ),
                        onChanged: (_) => _recalculate(),
                      ),
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(8),
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color: AppTheme.blueLight,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(tx('Pack Breakdown:'), style: TextStyle(fontSize: 10, color: AppTheme.slateMuted)),
                            Text(
                              tx(_calculatedPacksSummary),
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: AppTheme.slateDark,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),

          // Price Converter Row
          if (widget.isInteractive) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.backgroundLight,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.slateBorder),
              ),
              child: Row(
                children: [
                  const Icon(Icons.currency_rupee, size: 18, color: AppTheme.primaryTeal),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tx('Pack Price → Single ${widget.saleUnit.toUpperCase()} Price'),
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: AppTheme.slateDark),
                        ),
                        Text(
                          tx('Formula: Price ÷ $factor'),
                          style: const TextStyle(fontSize: 10, color: AppTheme.slateMuted),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    width: 90,
                    child: TextField(
                      controller: _priceController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        prefixText: '₹',
                      ),
                      onChanged: (_) => _recalculate(),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: AppTheme.tealTint,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      tx(_calculatedLoosePrice != null ? '₹${_calculatedLoosePrice!.toStringAsFixed(2)} / ${widget.saleUnit}' : '—'),
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.primaryTealDark,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

