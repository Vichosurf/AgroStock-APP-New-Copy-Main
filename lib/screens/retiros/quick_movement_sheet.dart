import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/constants/app_colors.dart';
import '../../core/database/database_helper.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/agro_ui_components.dart';
import '../../core/widgets/quick_sku_scanner_sheet.dart';
import '../../models/insumo_model.dart';
import '../../models/sync_transaction_model.dart';
import '../../services/auth_service.dart';
import 'retiro_success_screen.dart';

enum QuickMovementMode { salida, entrada }

/// Bottom Sheet en 3 Pasos para Entrada y Salida en terreno (< 15 segundos).
/// Aplica Guía Sección 3.D + benchmarks internacionales (Sortly / Herdwatch):
/// 1. Selección rápida del insumo (con escáner SKU y validación FEFO / DIIO)
/// 2. Cantidad con botones grandes -/+, incrementos rápidos (+1/+5/+10) y stock resultante en vivo
/// 3. Destino / Centro de Costo (chips en 1 toque para Salidas) o Proveedor/Guía (para Entradas)
Future<SyncTransactionModel?> showQuickMovementSheet(
  BuildContext context, {
  QuickMovementMode initialMode = QuickMovementMode.salida,
  InsumoModel? preselectedInsumo,
  double? suggestedCantidad,
  String? preselectedDiio,
}) {
  return showModalBottomSheet<SyncTransactionModel>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.card,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(AppTheme.sheetRadius)),
    ),
    builder: (_) => _QuickMovementBottomSheet(
      initialMode: initialMode,
      preselectedInsumo: preselectedInsumo,
      suggestedCantidad: suggestedCantidad,
      preselectedDiio: preselectedDiio,
    ),
  );
}

class _QuickMovementBottomSheet extends StatefulWidget {
  final QuickMovementMode initialMode;
  final InsumoModel? preselectedInsumo;
  final double? suggestedCantidad;
  final String? preselectedDiio;

  const _QuickMovementBottomSheet({
    required this.initialMode,
    this.preselectedInsumo,
    this.suggestedCantidad,
    this.preselectedDiio,
  });

  @override
  State<_QuickMovementBottomSheet> createState() => _QuickMovementBottomSheetState();
}

class _QuickMovementBottomSheetState extends State<_QuickMovementBottomSheet> {
  late QuickMovementMode _mode;
  List<InsumoModel> _insumos = [];
  List<String> _bodegas = [];
  List<Map<String, dynamic>> _animales = [];

  InsumoModel? _selectedInsumo;
  bool _showInsumoPicker = false;
  String _pickerQuery = '';

  double _cantidad = 1.0;
  final TextEditingController _cantidadCtrl = TextEditingController(text: '1');
  final TextEditingController _obsCtrl = TextEditingController();
  final TextEditingController _diioCtrl = TextEditingController();
  final TextEditingController _guiaCtrl = TextEditingController(text: 'GD-2026-0842');
  final TextEditingController _loteCtrl = TextEditingController();

  String _selectedCentroCosto = 'Sala de Ordeña';
  String _selectedProveedor = 'Cooprinsem Osorno · Puyehue';
  String _selectedBodegaDestino = 'Bodega Central Moncopulli';

  Map<String, dynamic>? _animalValidado;
  bool _confirmExpiredOverride = false;
  bool _isSaving = false;

  final List<String> _proveedores = const [
    'Cooprinsem Osorno · Puyehue',
    'Insumos Agrícolas del Sur Ltda.',
    'BioAgro Chile S.A.',
    'Veterinaria Moncopulli SpA',
  ];

  bool get _canReceive {
    final rol = (AuthService.instance.currentUser?.rol ?? '').toUpperCase();
    return rol == 'ADMINISTRADOR' || rol == 'ASISTENTE_BODEGA';
  }

  bool get _canDiio {
    final rol = (AuthService.instance.currentUser?.rol ?? '').toUpperCase();
    return rol == 'ADMINISTRADOR' || rol == 'OPERARIO_SANITARIO';
  }

  bool get _isSalida => _mode == QuickMovementMode.salida;

  @override
  void initState() {
    super.initState();
    _mode = (widget.initialMode == QuickMovementMode.entrada && !_canReceive)
        ? QuickMovementMode.salida
        : widget.initialMode;

    if (widget.suggestedCantidad != null && widget.suggestedCantidad! > 0) {
      _cantidad = widget.suggestedCantidad!;
    } else {
      _cantidad = _mode == QuickMovementMode.entrada ? 20.0 : 1.0;
    }
    _cantidadCtrl.text = formatStockNumber(_cantidad);

    if (widget.preselectedDiio != null && widget.preselectedDiio!.isNotEmpty) {
      _diioCtrl.text = widget.preselectedDiio!;
    }

    _diioCtrl.addListener(_validarDiio);
    _loadData();
  }

  @override
  void dispose() {
    _cantidadCtrl.dispose();
    _obsCtrl.dispose();
    _diioCtrl.dispose();
    _guiaCtrl.dispose();
    _loteCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    final list = await DatabaseHelper.instance.getAllInsumos();
    final bods = await DatabaseHelper.instance.getAllBodegas();
    final anims = await DatabaseHelper.instance.getAllAnimales();

    // Orden FEFO: insumos próximos a vencer o con menor stock primero en búsqueda
    final bodNames = bods.map((b) => b['nombre'].toString()).toList();
    if (bodNames.isEmpty) bodNames.add('Bodega Central Moncopulli');

    InsumoModel? initial;
    if (widget.preselectedInsumo != null) {
      initial = list.firstWhere(
        (i) => i.id == widget.preselectedInsumo!.id,
        orElse: () => widget.preselectedInsumo!,
      );
    } else if (widget.preselectedDiio != null) {
      final sanitarios = list.where((i) => i.requiresDiio);
      initial = sanitarios.isNotEmpty ? sanitarios.first : (list.isNotEmpty ? list.first : null);
    } else if (list.isNotEmpty) {
      initial = list.first;
    }

    if (mounted) {
      setState(() {
        _insumos = list;
        _bodegas = bodNames;
        _animales = anims;
        _selectedInsumo = initial;
        _showInsumoPicker = widget.preselectedInsumo == null;
        if (initial != null) {
          _applyInsumoDefaults(initial);
        }
      });
      await _validarDiio();
    }
  }

  void _applyInsumoDefaults(InsumoModel item) {
    _confirmExpiredOverride = false;
    _loteCtrl.text = item.lote ?? '';
    if (_bodegas.contains(item.bodega)) {
      _selectedBodegaDestino = item.bodega;
    }
    // Centro de costo inteligente según categoría del insumo
    final cat = item.categoria.toLowerCase();
    if (cat.contains('higiene')) {
      _selectedCentroCosto = 'Sala de Ordeña';
    } else if (cat.contains('sanitario')) {
      _selectedCentroCosto = 'Clínica / Manga';
    } else if (cat.contains('nutrici')) {
      _selectedCentroCosto = 'Vacas en Producción';
    } else if (cat.contains('fertiliz') || cat.contains('herbicida')) {
      _selectedCentroCosto = 'Potreros / Praderas';
    } else {
      _selectedCentroCosto = 'Mantención';
    }
    // Si exige DIIO y aún no hay DIIO ingresado, sugerir primer animal activo
    if (item.requiresDiio && _diioCtrl.text.trim().isEmpty && _animales.isNotEmpty) {
      final active = _animales.where((a) => a['estado'] == 'ACTIVO');
      if (active.isNotEmpty) {
        _diioCtrl.text = DatabaseHelper.instance.formatDiioDisplay(active.first['diio'].toString());
      }
    }
  }

  Future<void> _validarDiio() async {
    final found = await DatabaseHelper.instance.buscarAnimalPorDiio(_diioCtrl.text);
    if (mounted) {
      setState(() => _animalValidado = found);
    }
  }

  void _setCantidad(double val) {
    final clamped = val.clamp(1.0, 999999.0);
    HapticFeedback.selectionClick();
    setState(() {
      _cantidad = clamped;
      _cantidadCtrl.text = formatStockNumber(clamped);
    });
  }

  void _addIncrement(double delta) {
    _setCantidad(_cantidad + delta);
  }

  List<int> _incrementsFor(InsumoModel? item) {
    final u = (item?.unidadMedida ?? '').toLowerCase();
    if (u == 'kg') return [1, 5, 10, 25];
    if (u == 'l') return [1, 5, 10, 20];
    return [1, 5, 10];
  }

  bool get _diioValidAndActive {
    if (_animalValidado == null) return false;
    return (_animalValidado!['estado'] ?? '').toString().toUpperCase() == 'ACTIVO';
  }

  bool get _canSubmit {
    if (_isSaving || _selectedInsumo == null || _cantidad <= 0) return false;
    final item = _selectedInsumo!;
    if (_isSalida) {
      if (_cantidad > item.stockActual) return false;
      if (item.estaVencido && !_confirmExpiredOverride) return false;
      if (item.requiresDiio) {
        if (!_canDiio || !_diioValidAndActive) return false;
      }
      return true;
    } else {
      if (!_canReceive) return false;
      if (_guiaCtrl.text.trim().isEmpty) return false;
      return true;
    }
  }

  Future<void> _abrirEscanerSku() async {
    final found = await showQuickSkuScannerSheet(context);
    if (found != null && mounted) {
      setState(() {
        _selectedInsumo = found;
        _showInsumoPicker = false;
        _applyInsumoDefaults(found);
      });
      await _validarDiio();
    }
  }

  Future<void> _confirmar() async {
    if (!_canSubmit || _selectedInsumo == null) return;
    setState(() => _isSaving = true);

    final item = _selectedInsumo!;
    final user = AuthService.instance.currentUser;
    final rut = user?.rut ?? '14.821.903-K';
    final userName = user?.nombre ?? 'Operario';

    if (_isSalida) {
      final stockRestante = item.stockActual - _cantidad;
      final ok = await DatabaseHelper.instance.descontarStockLocal(item.id, _cantidad);
      if (!ok) {
        if (mounted) {
          setState(() => _isSaving = false);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Stock insuficiente para realizar esta salida.'),
              backgroundColor: AppColors.errorBar,
            ),
          );
        }
        return;
      }

      final diioFormatted = item.requiresDiio
          ? DatabaseHelper.instance.formatDiioDisplay(_diioCtrl.text)
          : null;

      final tx = SyncTransactionModel(
        insumoId: item.id,
        insumoCodigo: item.codigo,
        insumoNombre: item.nombre,
        tipoMovimiento: 'EGRESO',
        cantidad: _cantidad,
        unidadMedida: item.unidadMedida,
        observacion: _obsCtrl.text.trim().isEmpty ? _selectedCentroCosto : _obsCtrl.text.trim(),
        centroCosto: _selectedCentroCosto,
        lote: item.lote,
        diio: diioFormatted,
        rutUsuario: rut,
        syncStatus: 'PENDIENTE',
        stockResultante: stockRestante,
      );

      await DatabaseHelper.instance.encolarTransaccion(tx);
      HapticFeedback.heavyImpact();

      if (mounted) {
        Navigator.of(context).pop(tx);
      }
    } else {
      final stockFinal = item.stockActual + _cantidad;
      final doc = _guiaCtrl.text.trim();
      final loteFinal = _loteCtrl.text.trim().isNotEmpty ? _loteCtrl.text.trim().toUpperCase() : item.lote;

      await DatabaseHelper.instance.sumarStockLocal(
        item.id,
        _cantidad,
        nuevaBodega: _selectedBodegaDestino,
        nuevoLote: loteFinal,
      );

      await DatabaseHelper.instance.registrarAuditoriaLocal(
        titulo: 'Ingresaste ${formatStockNumber(_cantidad)} ${item.unidadMedida} de ${item.nombre}',
        detalle: '$_selectedBodegaDestino · Guía $doc · $_selectedProveedor',
        usuario: userName,
        rol: user?.rol ?? 'ASISTENTE_BODEGA',
        entidad: 'movimiento',
        accion: 'INGRESO',
      );

      final tx = SyncTransactionModel(
        insumoId: item.id,
        insumoCodigo: item.codigo,
        insumoNombre: item.nombre,
        tipoMovimiento: 'INGRESO',
        cantidad: _cantidad,
        unidadMedida: item.unidadMedida,
        observacion: 'Proveedor · $_selectedProveedor${_obsCtrl.text.trim().isNotEmpty ? " · ${_obsCtrl.text.trim()}" : ""}',
        centroCosto: _selectedBodegaDestino.replaceAll('Bodega ', ''),
        lote: loteFinal,
        documentoReferencia: doc,
        rutUsuario: rut,
        syncStatus: 'PENDIENTE',
        stockResultante: stockFinal,
      );

      await DatabaseHelper.instance.encolarTransaccion(tx);
      HapticFeedback.heavyImpact();

      if (mounted) {
        Navigator.of(context).pop(tx);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = _selectedInsumo;
    final stockDisp = item?.stockActual ?? 0.0;
    final stockAfter = _isSalida ? (stockDisp - _cantidad) : (stockDisp + _cantidad);
    final exceeds = _isSalida && item != null && _cantidad > stockDisp;
    final willBeLow = _isSalida && item != null && !exceeds && stockAfter <= item.stockMinimo;
    final unidad = item?.unidadMedida ?? 'u';
    final increments = _incrementsFor(item);

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.92,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Drag handle + encabezado del sheet
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 12, 8),
              child: Column(
                children: [
                  Container(
                    width: 42,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.inputBorder,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: AppColors.surfaceSubtle,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: _buildModeTab(
                                  label: 'Salida / Consumo',
                                  icon: Icons.north_rounded,
                                  selected: _isSalida,
                                  activeColor: AppColors.primary,
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    setState(() => _mode = QuickMovementMode.salida);
                                  },
                                ),
                              ),
                              Expanded(
                                child: _buildModeTab(
                                  label: 'Entrada / Recepción',
                                  icon: Icons.south_rounded,
                                  selected: !_isSalida,
                                  activeColor: AppColors.emeraldDark,
                                  onTap: () {
                                    if (!_canReceive) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(
                                          content: Text('Solo Bodeguero y Administrador pueden registrar entradas.'),
                                          backgroundColor: AppColors.warning,
                                        ),
                                      );
                                      return;
                                    }
                                    HapticFeedback.selectionClick();
                                    setState(() => _mode = QuickMovementMode.entrada);
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close, color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const Divider(height: 1),

            // Contenido desplazable en 3 pasos claros
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // ================= PASO 1: INSUMO Y LOTE FEFO =================
                    _buildStepHeader('1', 'Selección de insumo'),
                    const SizedBox(height: 8),

                    if (_showInsumoPicker || item == null)
                      _buildInlineInsumoPicker()
                    else
                      _buildSelectedInsumoCard(item),

                    // Guardrail de producto vencido (Herdwatch Safety Pattern)
                    if (_isSalida && item != null && item.estaVencido) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.errorLight,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.errorBorder),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.gpp_maybe_rounded, color: AppColors.error, size: 20),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Lote vencido (${item.fechaVencimientoFormatted ?? ""})',
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.error,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              'Este insumo superó su fecha de vencimiento FEFO. Verifica si corresponde a descarte sanitario antes de confirmar.',
                              style: TextStyle(fontSize: 12, color: AppColors.error, height: 1.3),
                            ),
                            const SizedBox(height: 6),
                            CheckboxListTile(
                              value: _confirmExpiredOverride,
                              onChanged: (v) {
                                HapticFeedback.selectionClick();
                                setState(() => _confirmExpiredOverride = v ?? false);
                              },
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              controlAffinity: ListTileControlAffinity.leading,
                              activeColor: AppColors.errorBar,
                              title: const Text(
                                'Confirmo retiro controlado / descarte de lote vencido',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.error,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    // Bloque de trazabilidad DIIO inline (si el insumo lo exige en Salida)
                    if (_isSalida && item != null && item.requiresDiio) ...[
                      const SizedBox(height: 12),
                      _buildDiioInlineSection(item),
                    ],

                    const SizedBox(height: 16),

                    // ================= PASO 2: CANTIDAD Y LOTE =================
                    _buildStepHeader('2', 'Cantidad y stock resultante'),
                    const SizedBox(height: 8),

                    Row(
                      children: [
                        _buildStepperBtn(
                          icon: Icons.remove_rounded,
                          onTap: () => _setCantidad(_cantidad - 1),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: SizedBox(
                            height: 58,
                            child: TextField(
                              controller: _cantidadCtrl,
                              textAlign: TextAlign.center,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              style: const TextStyle(
                                fontSize: 28,
                                fontWeight: FontWeight.w800,
                                color: AppColors.textPrimary,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                              decoration: InputDecoration(
                                contentPadding: const EdgeInsets.symmetric(vertical: 8),
                                suffixText: ' $unidad ',
                                suffixStyle: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                              onChanged: (v) {
                                final parsed = double.tryParse(v.replaceAll(',', '.'));
                                if (parsed != null && parsed >= 0) {
                                  setState(() => _cantidad = parsed);
                                }
                              },
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        _buildStepperBtn(
                          icon: Icons.add_rounded,
                          onTap: () => _setCantidad(_cantidad + 1),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    // Botones de incremento rápido según unidad (+1, +5, +10, +25)
                    Row(
                      children: [
                        for (final inc in increments)
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 3),
                              child: OutlinedButton(
                                onPressed: () => _addIncrement(inc.toDouble()),
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 42),
                                  padding: EdgeInsets.zero,
                                  side: const BorderSide(color: AppColors.inputBorder, width: 1.2),
                                  foregroundColor: AppColors.textPrimary,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                child: Text(
                                  '+$inc',
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    fontFeatures: [FontFeature.tabularFigures()],
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    // Preview dinámico de stock resultante
                    if (item != null)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        decoration: BoxDecoration(
                          color: exceeds
                              ? AppColors.errorLight
                              : (willBeLow ? AppColors.warningLight : AppColors.oliveLight),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: exceeds
                                ? AppColors.errorBorder
                                : (willBeLow ? AppColors.warningBorder : AppColors.successBorder),
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                exceeds
                                    ? 'Supera el stock disponible (${formatStockNumber(stockDisp)} $unidad)'
                                    : (willBeLow
                                        ? 'Quedará bajo stock mínimo (${formatStockNumber(item.stockMinimo)} $unidad)'
                                        : (_isSalida ? 'Stock resultante' : 'Nuevo stock tras ingreso')),
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: exceeds
                                      ? AppColors.error
                                      : (willBeLow ? AppColors.warning : AppColors.success),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '${formatStockNumber(stockDisp)} → ${formatStockNumber(stockAfter)} $unidad',
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w800,
                                color: exceeds
                                    ? AppColors.error
                                    : (willBeLow ? AppColors.warning : AppColors.primary),
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                      ),

                    const SizedBox(height: 16),

                    // ================= PASO 3: DESTINO / CENTRO DE COSTO O RECEPCIÓN =================
                    if (_isSalida) ...[
                      _buildStepHeader('3', 'Destino / Centro de costo'),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: kCentrosDeCostoLecheria.map((cc) {
                          return AgroFilterChipPill(
                            label: cc,
                            selected: _selectedCentroCosto == cc,
                            onTap: () => setState(() => _selectedCentroCosto = cc),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _obsCtrl,
                        scrollPadding: const EdgeInsets.only(bottom: 120),
                        decoration: const InputDecoration(
                          hintText: 'Observación opcional (ej. Ordeña AM, Lote 2)',
                          prefixIcon: Icon(Icons.notes_rounded, size: 19, color: AppColors.textSecondary),
                        ),
                      ),
                    ] else ...[
                      _buildStepHeader('3', 'Recepción, guía y bodega destino'),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        value: _selectedProveedor,
                        decoration: const InputDecoration(
                          labelText: 'Proveedor',
                          prefixIcon: Icon(Icons.local_shipping_outlined, size: 19),
                        ),
                        items: _proveedores
                            .map((p) => DropdownMenuItem(
                                  value: p,
                                  child: Text(p, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14)),
                                ))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setState(() => _selectedProveedor = v);
                        },
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _guiaCtrl,
                              scrollPadding: const EdgeInsets.only(bottom: 120),
                              onChanged: (_) => setState(() {}),
                              decoration: const InputDecoration(
                                labelText: 'Guía / Factura *',
                                hintText: 'GD-2026-0842',
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: _loteCtrl,
                              scrollPadding: const EdgeInsets.only(bottom: 120),
                              decoration: const InputDecoration(
                                labelText: 'Lote (FEFO)',
                                hintText: 'Ej. LOT-2611A',
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String>(
                        value: _bodegas.contains(_selectedBodegaDestino)
                            ? _selectedBodegaDestino
                            : (_bodegas.isNotEmpty ? _bodegas.first : null),
                        decoration: const InputDecoration(
                          labelText: 'Bodega destino',
                          prefixIcon: Icon(Icons.warehouse_outlined, size: 19),
                        ),
                        items: _bodegas
                            .map((b) => DropdownMenuItem(
                                  value: b,
                                  child: Text(formatBodegaShort(b), overflow: TextOverflow.ellipsis),
                                ))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setState(() => _selectedBodegaDestino = v);
                        },
                      ),
                    ],
                    if (MediaQuery.of(context).viewInsets.bottom > 80) ...[
                      const SizedBox(height: 16),
                      ElevatedButton.icon(
                        onPressed: _canSubmit ? _confirmar : null,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _isSalida ? AppColors.primary : AppColors.emeraldDark,
                          minimumSize: const Size.fromHeight(50),
                        ),
                        icon: Icon(_isSalida ? Icons.north_rounded : Icons.south_rounded, size: 20),
                        label: Text(
                          _isSalida
                              ? 'Confirmar Salida (-${formatStockNumber(_cantidad)} $unidad)'
                              : 'Confirmar Entrada (+${formatStockNumber(_cantidad)} $unidad)',
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),

            // Botón principal anclado en la zona del pulgar (se integra en el scroll cuando el teclado está abierto)
            if (MediaQuery.of(context).viewInsets.bottom <= 80)
              Container(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                decoration: const BoxDecoration(
                  color: AppColors.card,
                  border: Border(top: BorderSide(color: AppColors.border)),
                ),
                child: ElevatedButton.icon(
                  onPressed: _canSubmit ? _confirmar : null,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _isSalida ? AppColors.primary : AppColors.emeraldDark,
                    minimumSize: const Size.fromHeight(54),
                  ),
                  icon: _isSaving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                        child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                      )
                    : Icon(_isSalida ? Icons.north_rounded : Icons.south_rounded, size: 22),
                label: Text(
                  _isSaving
                      ? 'Guardando...'
                      : (_isSalida
                          ? 'Confirmar Salida (-${formatStockNumber(_cantidad)} $unidad)'
                          : 'Confirmar Entrada (+${formatStockNumber(_cantidad)} $unidad)'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildModeTab({
    required String label,
    required IconData icon,
    required bool selected,
    required Color activeColor,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        decoration: BoxDecoration(
          color: selected ? activeColor : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 16, color: selected ? Colors.white : AppColors.textSecondary),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: selected ? Colors.white : AppColors.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStepHeader(String stepNum, String title) {
    return Row(
      children: [
        Container(
          width: 22,
          height: 22,
          decoration: const BoxDecoration(
            color: AppColors.primary,
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: Text(
            stepNum,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          title,
          style: AppTheme.sectionLabelStyle,
        ),
      ],
    );
  }

  Widget _buildSelectedInsumoCard(InsumoModel item) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AgroCategoryIcon(categoria: item.categoria, size: 42),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.nombre,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Disponible: ${formatStockNumber(item.stockActual)} ${item.unidadMedida}${item.presentacion != null ? " · ${item.presentacion}" : ""}',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: () => setState(() => _showInsumoPicker = true),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  minimumSize: const Size(0, 36),
                ),
                child: const Text('Cambiar'),
              ),
            ],
          ),
          if (item.lote != null || item.fechaVencimientoFormatted != null || item.diasResguardoLeche > 0) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (item.lote != null)
                  AgroStatusBadge(
                    label: 'FEFO · Lote ${item.lote}',
                    tone: item.estaVencido
                        ? AgroBadgeTone.critical
                        : (item.proximoAVencer ? AgroBadgeTone.warning : AgroBadgeTone.optimal),
                    icon: Icons.auto_awesome_outlined,
                    compact: true,
                  ),
                if (item.fechaVencimientoFormatted != null)
                  AgroStatusBadge(
                    label: item.expiryBadgeLabel,
                    tone: item.estaVencido
                        ? AgroBadgeTone.critical
                        : (item.proximoAVencer ? AgroBadgeTone.warning : AgroBadgeTone.neutral),
                    compact: true,
                  ),
                if (item.diasResguardoLeche > 0)
                  AgroStatusBadge(
                    label: 'Resguardo leche: ${item.diasResguardoLeche}d',
                    tone: AgroBadgeTone.info,
                    icon: Icons.medical_information_outlined,
                    compact: true,
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildInlineInsumoPicker() {
    final matches = _insumos.where((i) {
      if (_pickerQuery.trim().isEmpty) return true;
      final q = _pickerQuery.trim().toLowerCase();
      return i.nombre.toLowerCase().contains(q) ||
          i.codigo.toLowerCase().contains(q) ||
          (i.lote?.toLowerCase().contains(q) ?? false);
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                onChanged: (v) => setState(() => _pickerQuery = v),
                decoration: const InputDecoration(
                  hintText: 'Buscar insumo por nombre o SKU...',
                  prefixIcon: Icon(Icons.search, size: 20, color: AppColors.textSecondary),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 48,
              height: 48,
              child: OutlinedButton(
                onPressed: _abrirEscanerSku,
                style: OutlinedButton.styleFrom(
                  padding: EdgeInsets.zero,
                  side: const BorderSide(color: AppColors.primary, width: 1.5),
                ),
                child: const Icon(Icons.qr_code_scanner_rounded, size: 22),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          constraints: const BoxConstraints(maxHeight: 190),
          decoration: BoxDecoration(
            color: AppColors.background,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.border),
          ),
          child: ListView.separated(
            shrinkWrap: true,
            padding: const EdgeInsets.all(6),
            itemCount: matches.length,
            separatorBuilder: (_, __) => const SizedBox(height: 4),
            itemBuilder: (context, idx) {
              final ins = matches[idx];
              final isSel = _selectedInsumo?.id == ins.id;
              return InkWell(
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() {
                    _selectedInsumo = ins;
                    _showInsumoPicker = false;
                    _applyInsumoDefaults(ins);
                  });
                  _validarDiio();
                },
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: isSel ? AppColors.oliveLight : AppColors.card,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: isSel ? AppColors.primary : AppColors.border,
                    ),
                  ),
                  child: Row(
                    children: [
                      AgroCategoryIcon(categoria: ins.categoria, size: 34),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              ins.nombre,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textPrimary,
                              ),
                            ),
                            Text(
                              '${ins.codigo}${ins.requiresDiio ? " · DIIO" : ""}${ins.tieneAlertaVencimiento ? " · ${ins.expiryBadgeLabel}" : ""}',
                              style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
                            ),
                          ],
                        ),
                      ),
                      Text(
                        '${formatStockNumber(ins.stockActual)} ${ins.unidadMedida}',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: ins.bajoStock ? AppColors.errorBar : AppColors.primary,
                          fontFeatures: const [FontFeature.tabularFigures()],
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
    );
  }

  Widget _buildDiioInlineSection(InsumoModel item) {
    if (!_canDiio) {
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.errorLight,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.errorBorder),
        ),
        child: const Row(
          children: [
            Icon(Icons.lock_outline_rounded, color: AppColors.error, size: 20),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'Insumo bajo control SAG (DIIO): solo roles Sanitario y Administrador pueden retirarlo.',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.error),
              ),
            ),
          ],
        ),
      );
    }

    final isInactive = _animalValidado != null && _animalValidado!['estado'] != 'ACTIVO';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.infoLight.withOpacity(0.5),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.infoBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.pets_outlined, size: 18, color: AppColors.info),
              SizedBox(width: 6),
              Text(
                'Trazabilidad SAG obligatoria (DIIO)',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.info),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 36,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _animales.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (context, idx) {
                final a = _animales[idx];
                final disp = DatabaseHelper.instance.formatDiioDisplay(a['diio'].toString());
                final active = a['estado'] == 'ACTIVO';
                final isSelected =
                    DatabaseHelper.instance.normalizeDiioDigits(_diioCtrl.text) == a['diio'].toString();
                return InkWell(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    _diioCtrl.text = disp;
                  },
                  borderRadius: BorderRadius.circular(999),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: isSelected
                          ? (active ? AppColors.primary : AppColors.warningAccent)
                          : AppColors.card,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: isSelected ? Colors.transparent : AppColors.infoBorder,
                      ),
                    ),
                    child: Text(
                      active ? disp : '$disp (Baja)',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: isSelected ? Colors.white : (active ? AppColors.info : AppColors.warning),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _diioCtrl,
            keyboardType: TextInputType.number,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
            decoration: const InputDecoration(
              hintText: 'DIIO 9 dígitos (ej. 152 034 871)',
              prefixIcon: Icon(Icons.qr_code_scanner_rounded, size: 20, color: AppColors.info),
              isDense: true,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Icon(
                _diioValidAndActive
                    ? Icons.check_circle_rounded
                    : (isInactive ? Icons.block_rounded : Icons.error_outline_rounded),
                size: 16,
                color: _diioValidAndActive
                    ? AppColors.success
                    : (isInactive ? AppColors.warning : AppColors.error),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _diioValidAndActive
                      ? 'Válido · ${_animalValidado!['raza']} (${_animalValidado!['lote']})'
                      : (isInactive
                          ? 'Animal dado de baja en el maestro: bloqueado.'
                          : 'Ingresa un DIIO activo registrado en el predio.'),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: _diioValidAndActive
                        ? AppColors.success
                        : (isInactive ? AppColors.warning : AppColors.error),
                  ),
                ),
              ),
            ],
          ),
          if (_diioValidAndActive && item.diasResguardoLeche > 0) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: AppColors.warningLight,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  const Icon(Icons.warning_amber_rounded, size: 15, color: AppColors.warning),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Activará período de resguardo de leche por ${item.diasResguardoLeche} días.',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.warning,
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

  Widget _buildStepperBtn({required IconData icon, required VoidCallback onTap}) {
    return SizedBox(
      width: 58,
      height: 58,
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          padding: EdgeInsets.zero,
          side: const BorderSide(color: AppColors.primary, width: 1.5),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
        child: Icon(icon, size: 26, color: AppColors.primary),
      ),
    );
  }
}

/// Helper para mostrar retroalimentación verde inmediata tras guardar desde el Bottom Sheet.
void showMovementSavedFeedback(BuildContext context, SyncTransactionModel tx) {
  final isIngreso = tx.isIngreso;
  final sign = isIngreso ? '+' : '-';
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      backgroundColor: isIngreso ? AppColors.emeraldDark : AppColors.primary,
      duration: const Duration(seconds: 4),
      content: Text(
        '${isIngreso ? "Entrada" : "Salida"} guardada: $sign${formatStockNumber(tx.cantidad)} ${tx.unidadMedida} de ${tx.insumoNombre}',
      ),
      action: SnackBarAction(
        label: 'Comprobante',
        textColor: Colors.white,
        onPressed: () {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => RetiroSuccessScreen(
                transaccion: tx,
                stockRestante: tx.stockResultante,
              ),
            ),
          );
        },
      ),
    ),
  );
}
