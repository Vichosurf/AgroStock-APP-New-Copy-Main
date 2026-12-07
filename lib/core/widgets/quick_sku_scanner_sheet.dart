import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../constants/app_colors.dart';
import '../database/database_helper.dart';
import '../theme/app_theme.dart';
import '../../models/insumo_model.dart';
import 'agro_ui_components.dart';

/// Escáner rápido de SKU / Código de Barras / QR adaptado para terreno.
/// Permite leer con lector Bluetooth/HID o seleccionar instantáneamente un código del catálogo local.
Future<InsumoModel?> showQuickSkuScannerSheet(BuildContext context) {
  return showModalBottomSheet<InsumoModel>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.card,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(AppTheme.sheetRadius)),
    ),
    builder: (_) => const _QuickSkuScannerSheet(),
  );
}

class _QuickSkuScannerSheet extends StatefulWidget {
  const _QuickSkuScannerSheet();

  @override
  State<_QuickSkuScannerSheet> createState() => _QuickSkuScannerSheetState();
}

class _QuickSkuScannerSheetState extends State<_QuickSkuScannerSheet> {
  final TextEditingController _codeCtrl = TextEditingController();
  List<InsumoModel> _insumos = [];
  String _query = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _codeCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final list = await DatabaseHelper.instance.getAllInsumos();
    if (mounted) {
      setState(() => _insumos = list);
    }
  }

  void _selectItem(InsumoModel item) {
    HapticFeedback.mediumImpact();
    Navigator.of(context).pop(item);
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _insumos.where((i) {
      if (_query.trim().isEmpty) return true;
      final q = _query.trim().toLowerCase();
      return i.codigo.toLowerCase().contains(q) ||
          i.nombre.toLowerCase().contains(q) ||
          (i.lote?.toLowerCase().contains(q) ?? false);
    }).toList();

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 12,
          bottom: MediaQuery.of(context).viewInsets.bottom + 16,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.82,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Drag handle
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.inputBorder,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 12),

              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Escanear código o SKU',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      Text(
                        'Lector QR / barras o búsqueda instantánea',
                        style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, color: AppColors.textSecondary),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Visor óptico de escaneo
              Container(
                height: 132,
                decoration: BoxDecoration(
                  color: const Color(0xFF0F172A),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Stack(
                  children: [
                    Positioned(left: 18, top: 16, child: _corner(top: true, left: true)),
                    Positioned(right: 18, top: 16, child: _corner(top: true, left: false)),
                    Positioned(left: 18, bottom: 16, child: _corner(top: false, left: true)),
                    Positioned(right: 18, bottom: 16, child: _corner(top: false, left: false)),
                    Center(
                      child: Container(
                        height: 2,
                        margin: const EdgeInsets.symmetric(horizontal: 34),
                        decoration: BoxDecoration(
                          color: AppColors.emerald.withOpacity(0.85),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.qr_code_scanner_rounded, color: Color(0xFF6EE7B7), size: 32),
                          SizedBox(height: 6),
                          Text(
                            'Apunta al código de barras o etiqueta del envase',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              TextField(
                controller: _codeCtrl,
                autofocus: false,
                onChanged: (v) {
                  setState(() => _query = v);
                  // Auto-selección por coincidencia exacta de código SKU (lector pistola Bluetooth)
                  final exact = _insumos.where(
                    (i) => i.codigo.toLowerCase() == v.trim().toLowerCase(),
                  );
                  if (exact.length == 1) {
                    _selectItem(exact.first);
                  }
                },
                decoration: InputDecoration(
                  hintText: 'Escribe o escanea SKU (ej. FAR-0007, HIG-0005)',
                  prefixIcon: const Icon(Icons.qr_code_2_rounded, color: AppColors.primary),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () {
                            _codeCtrl.clear();
                            setState(() => _query = '');
                          },
                        )
                      : null,
                ),
              ),
              const SizedBox(height: 10),

              const Text(
                'Lectura rápida del catálogo local',
                style: AppTheme.sectionLabelStyle,
              ),
              const SizedBox(height: 8),

              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: filtered.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, idx) {
                    final item = filtered[idx];
                    return InkWell(
                      onTap: () => _selectItem(item),
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.background,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Row(
                          children: [
                            AgroCategoryIcon(categoria: item.categoria, size: 38),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.nombre,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                  Text(
                                    '${item.codigo}${item.lote != null ? " · Lote ${item.lote}" : ""}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Text(
                              '${formatStockNumber(item.stockActual)} ${item.unidadMedida}',
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: AppColors.primary,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _corner({required bool top, required bool left}) {
    const side = BorderSide(color: AppColors.emerald, width: 3.5);
    return Container(
      width: 26,
      height: 26,
      decoration: BoxDecoration(
        border: Border(
          top: top ? side : BorderSide.none,
          bottom: !top ? side : BorderSide.none,
          left: left ? side : BorderSide.none,
          right: !left ? side : BorderSide.none,
        ),
      ),
    );
  }
}
