import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:pharmacy_app/modules/purchase_invoice_scanning/invoice_api_service.dart';
import 'package:pharmacy_app/theme/pharmacy_theme.dart';

import '../../l10n/catalog.dart';

/// Where a value is printed: a page and a box in fractions of that page.
class BillPlace {
  final int page;
  final Rect box;

  const BillPlace(this.page, this.box);

  static BillPlace? fromJson(Object? json) {
    if (json is! Map || json['box'] is! List || (json['box'] as List).length != 4) return null;
    final box = [for (final v in json['box'] as List) (v as num).toDouble()];
    return BillPlace((json['page'] as num?)?.toInt() ?? 0, Rect.fromLTRB(box[0], box[1], box[2], box[3]));
  }
}

/// The bill's pages, zoomable, with one place marked.
class BillImageView extends StatefulWidget {
  final InvoiceApiService api;
  final String invoiceId;
  final int pages;
  final BillPlace? place;

  const BillImageView({super.key, required this.api, required this.invoiceId, required this.pages, this.place});

  @override
  State<BillImageView> createState() => _BillImageViewState();
}

class _BillImageViewState extends State<BillImageView> {
  final _zoom = TransformationController();
  final Map<int, ui.Image> _images = {};
  int _page = 0;
  bool _failed = false;
  Size _view = Size.zero;

  @override
  void initState() {
    super.initState();
    _page = widget.place?.page ?? 0;
    _load(_page);
  }

  @override
  void didUpdateWidget(BillImageView old) {
    super.didUpdateWidget(old);
    final place = widget.place;
    if (place != null && !identical(place, old.place)) {
      if (place.page != _page) _open(place.page);
      WidgetsBinding.instance.addPostFrameCallback((_) => _showPlace());
    }
  }

  @override
  void dispose() {
    _zoom.dispose();
    for (final image in _images.values) {
      image.dispose();
    }
    super.dispose();
  }

  void _open(int page) {
    setState(() {
      _page = page;
      _zoom.value = Matrix4.identity();
    });
    _load(page);
  }

  Future<void> _load(int page) async {
    if (_images.containsKey(page)) return;
    setState(() => _failed = false);
    ui.Image? image;
    final bytes = await widget.api.billPage(widget.invoiceId, page);
    if (bytes != null) {
      try {
        image = await decodeImageFromList(bytes);
      } catch (_) {
        image = null;
      }
    }
    if (!mounted) {
      image?.dispose();
      return;
    }
    setState(() {
      if (image != null) {
        _images[page] = image;
      } else if (page == _page) {
        _failed = true;
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _showPlace());
  }

  /// Zoom so the marked place sits in the middle, with its surroundings.
  void _showPlace() {
    final place = widget.place;
    final image = _images[_page];
    if (!mounted || place == null || image == null || place.page != _page || _view.isEmpty) return;
    final paper = _paper(image);
    final box = _on(paper, place.box);
    final scale = (_view.width * 0.5 / box.width).clamp(1.0, 3.0);
    double shift(double centre, double size) => (size / 2 - centre * scale).clamp(size - size * scale, 0.0);
    _zoom.value = Matrix4.identity()
      ..translateByDouble(shift(box.center.dx, _view.width), shift(box.center.dy, _view.height), 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
  }

  Rect _paper(ui.Image image) {
    final fitted = applyBoxFit(BoxFit.contain, Size(image.width.toDouble(), image.height.toDouble()), _view);
    return Alignment.topCenter.inscribe(fitted.destination, Offset.zero & _view);
  }

  Rect _on(Rect paper, Rect box) => Rect.fromLTRB(
    paper.left + box.left * paper.width - 1.5,
    paper.top + box.top * paper.height - 1.5,
    paper.left + box.right * paper.width + 1.5,
    paper.top + box.bottom * paper.height + 1.5,
  );

  @override
  Widget build(BuildContext context) {
    final image = _images[_page];
    final place = widget.place;
    return Column(
      children: [
        if (widget.pages > 1)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                key: const Key('bill_previous_page'),
                tooltip: tx('Previous page'),
                onPressed: _page > 0 ? () => _open(_page - 1) : null,
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              Text(tx('Page ${_page + 1} of ${widget.pages}'), style: const TextStyle(fontSize: 12.5)),
              IconButton(
                key: const Key('bill_next_page'),
                tooltip: tx('Next page'),
                onPressed: _page + 1 < widget.pages ? () => _open(_page + 1) : null,
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ),
        Expanded(
          child: Container(
            key: const Key('bill_image'),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: CareStockColors.almond,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: CareStockColors.line),
            ),
            child: LayoutBuilder(
              builder: (context, limits) {
                _view = limits.biggest;
                if (image == null) {
                  return Center(
                    child: _failed
                        ? TextButton.icon(
                            onPressed: () => _load(_page),
                            icon: const Icon(Icons.refresh_rounded),
                            label: Text(tx('The bill image could not be loaded. Try again.')),
                          )
                        : const CircularProgressIndicator(strokeWidth: 2),
                  );
                }
                final paper = _paper(image);
                return InteractiveViewer(
                  transformationController: _zoom,
                  maxScale: 6,
                  child: Stack(
                    children: [
                      Positioned.fromRect(
                        rect: paper,
                        child: RawImage(image: image, fit: BoxFit.fill),
                      ),
                      if (place != null && place.page == _page)
                        Positioned.fromRect(
                          key: const Key('bill_highlight'),
                          rect: _on(paper, place.box),
                          child: IgnorePointer(
                            child: ValueListenableBuilder<Matrix4>(
                              valueListenable: _zoom,
                              // The same thin line at every zoom.
                              builder: (_, zoom, _) => DecoratedBox(
                                decoration: BoxDecoration(
                                  color: CareStockColors.danger.withValues(alpha: 0.12),
                                  border: Border.all(
                                    color: CareStockColors.danger,
                                    width: 2 / zoom.getMaxScaleOnAxis(),
                                  ),
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}
