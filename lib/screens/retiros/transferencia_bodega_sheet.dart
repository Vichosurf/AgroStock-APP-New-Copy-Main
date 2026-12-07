import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/constants/app_colors.dart';
import '../../core/database/database_helper.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/agro_header.dart';
import '../../core/widgets/agro_ui_components.dart';
import '../../models/insumo_model.dart';
import '../../services/auth_service.dart';

bool _canPerformTransfer() {
  final rol = AuthService.instance.currentUser?.rol.toUpperCase() ?? '';
  return rol == 'ADMINISTRADOR' || rol == 'ASISTENTE_BODEGA';
}

/// Bottom Sheet de Traspaso entre Bodegas (móvil).
Future<bool> showTransferenciaBodegaSheet(
  BuildContext context, {
  InsumoModel? preselectedInsumo,
}) async {
  if (!_canPerformTransfer()) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Solo Administrador o Bodeguero pueden realizar traspasos entre bodegas.',
        ),
      ),
    );
    return false;
  }

  final res = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.card,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(AppTheme.sheetRadius)),
    ),
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 12,
        bottom: MediaQuery.of(ctx).viewInsets.bottom + 18,
      ),
      child: SingleChildScrollView(
        child: _TransferenciaBodegaForm(
          preselectedInsumo: preselectedInsumo,
          isBottomSheet: true,
          onCompleted: () => Navigator.of(ctx).pop(true),
          onClose: () => Navigator.of(ctx).pop(false),
        ),
      ),
    ),
  );
  return res ?? false;
}

/// Pantalla completa de Traspaso entre Bodegas (para abrir desde Sidebar tablet o ruta directa).
class TransferenciaBodegaScreen extends StatelessWidget {
  final InsumoModel? preselectedInsumo;

  const TransferenciaBodegaScreen({super.key, this.preselectedInsumo});

  @override
  Widget build(BuildContext context) {
    final authorized = _canPerformTransfer();
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            AgroHeader(
              title: 'Traspaso de Bodega',
              subtitle: 'Movimiento interno entre ubicaciones',
              onBack: Navigator.of(context).canPop() ? () => Navigator.of(context).pop() : null,
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(AppTheme.screenPadding),
                child: authorized
                    ? Container(
                        padding: const EdgeInsets.all(AppTheme.cardPadding),
                        decoration: BoxDecoration(
                          color: AppColors.card,
                          borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: _TransferenciaBodegaForm(
                          preselectedInsumo: preselectedInsumo,
                          isBottomSheet: false,
                          onCompleted: () {
                            if (Navigator.of(context).canPop()) {
                              Navigator.of(context).pop(true);
                            } else {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Traspaso entre bodegas registrado correctamente.'),
                                  backgroundColor: AppColors.emeraldDark,
                                ),
                              );
                            }
                          },
                        ),
                      )
                    : const AgroEmptyState(
                        icon: Icons.lock_outline_rounded,
                        iconColor: AppColors.warning,
                        iconBg: AppColors.warningLight,
                        title: 'Acceso restringido por RBAC',
                        subtitle:
                            'Solo los roles Administrador o Bodeguero pueden autorizar traspasos entre bodegas.',
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TransferenciaBodegaForm extends StatefulWidget {
  final InsumoModel? preselectedInsumo;
  final bool isBottomSheet;
  final VoidCallback onCompleted;
  final VoidCallback? onClose;

  const _TransferenciaBodegaForm({
    this.preselectedInsumo,
    required this.isBottomSheet,
    required this.onCompleted,
    this.onClose,
  });

  @override
  State<_TransferenciaBodegaForm> createState() => _TransferenciaBodegaFormState();
}

class _TransferenciaBodegaFormState extends State<_TransferenciaBodegaForm> {
  List<InsumoModel> _insumos = [];
  List<String> _bodegas = [];
  InsumoModel? _selectedInsumo;
  String? _bodegaDestino;
  String _correlativo = 'TRASP-001';
  final TextEditingController _qtyCtrl = TextEditingController(text: '5');
  final TextEditingController _obsCtrl = TextEditingController();
  bool _saving = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _qtyCtrl.addListener(_onQtyChanged);
    _load();
  }

  @override
  void dispose() {
    _qtyCtrl.removeListener(_onQtyChanged);
    _qtyCtrl.dispose();
    _obsCtrl.dispose();
    super.dispose();
  }

  void _onQtyChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    final insumos = await DatabaseHelper.instance.getAllInsumos();
    final bods = await DatabaseHelper.instance.getAllBodegas();
    final history = await DatabaseHelper.instance.getHistorialMovimientos();
    final bodNames = bods.map((b) => b['nombre'].toString()).toList();
    final traspCount = history.where((t) => t.isTraspaso).length + 1;
    final correlativo = 'TRASP-${traspCount.toString().padLeft(3, '0')}';

    InsumoModel? sel;
    if (widget.preselectedInsumo != null) {
      sel = insumos.firstWhere(
        (i) => i.id == widget.preselectedInsumo!.id,
        orElse: () => widget.preselectedInsumo!,
      );
    } else if (insumos.isNotEmpty) {
      sel = insumos.firstWhere((i) => i.stockActual > 0, orElse: () => insumos.first);
    }

    final destinos = bodNames.where((b) => b != sel?.bodega).toList();
    final defaultQty = _defaultQuantityFor(sel);

    if (mounted) {
      setState(() {
        _insumos = insumos;
        _bodegas = bodNames;
        _selectedInsumo = sel;
        _bodegaDestino = destinos.isNotEmpty ? destinos.first : null;
        _correlativo = correlativo;
        _qtyCtrl.text = formatStockNumber(defaultQty);
        _loading = false;
      });
    }
  }

  double _defaultQuantityFor(InsumoModel? insumo) {
    if (insumo == null || insumo.stockActual <= 0) return 0;
    return math.min(5.0, insumo.stockActual);
  }

  double? _parsedQty() {
    final raw = _qtyCtrl.text.replaceAll(',', '.').trim();
    if (raw.isEmpty) return null;
    return double.tryParse(raw);
  }

  String? _quantityValidationError() {
    final insumo = _selectedInsumo;
    if (insumo == null) return 'Selecciona un insumo';
    if (insumo.stockActual <= 0) return 'Sin stock disponible en bodega origen';
    final qty = _parsedQty();
    if (qty == null || qty <= 0) return 'La cantidad debe ser mayor a 0';
    if (qty > insumo.stockActual) {
      return 'Excede el stock disponible (${formatStockNumber(insumo.stockActual)} ${insumo.unidadMedida})';
    }
    return null;
  }

  void _stepQuantity(double delta) {
    final insumo = _selectedInsumo;
    if (insumo == null || insumo.stockActual <= 0) return;
    HapticFeedback.selectionClick();
    final current = _parsedQty() ?? 0.0;
    final minAllowed = insumo.stockActual >= 1.0 ? 1.0 : insumo.stockActual;
    final next = (current + delta).clamp(minAllowed, insumo.stockActual);
    _qtyCtrl.text = formatStockNumber(next);
  }

  Future<void> _confirmarTraspaso() async {
    if (!_canPerformTransfer()) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Acceso denegado: requiere rol Administrador o Bodeguero.'),
          backgroundColor: AppColors.errorBar,
        ),
      );
      return;
    }
    final err = _quantityValidationError();
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(err), backgroundColor: AppColors.errorBar),
      );
      return;
    }
    final qty = _parsedQty();
    if (_selectedInsumo == null || _bodegaDestino == null || qty == null || _saving) return;
    if (_bodegaDestino == _selectedInsumo!.bodega) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('La bodega destino debe ser distinta a la bodega origen.'),
          backgroundColor: AppColors.errorBar,
        ),
      );
      return;
    }

    setState(() => _saving = true);
    final user = AuthService.instance.currentUser;
    final obsText = _obsCtrl.text.trim();
    final obsFinal = obsText.isEmpty ? _correlativo : '$_correlativo · $obsText';

    await DatabaseHelper.instance.registrarTraspasoBodegaLocal(
      insumo: _selectedInsumo!,
      bodegaDestino: _bodegaDestino!,
      cantidad: qty,
      rutUsuario: user?.rut ?? '15.111.222-3',
      usuarioNombre: user?.nombre ?? 'Operario',
      observacion: obsFinal,
    );

    HapticFeedback.heavyImpact();
    if (mounted) {
      setState(() => _saving = false);
      if (!widget.isBottomSheet) {
        _obsCtrl.clear();
        await _load();
      }
      widget.onCompleted();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 40),
        child: Center(child: CircularProgressIndicator(color: AppColors.primary)),
      );
    }

    final destinos = _bodegas.where((b) => b != _selectedInsumo?.bodega).toList();
    if (_bodegaDestino != null && !destinos.contains(_bodegaDestino)) {
      _bodegaDestino = destinos.isNotEmpty ? destinos.first : null;
    }

    final qtyError = _quantityValidationError();
    final canSubmit = _selectedInsumo != null &&
        _bodegaDestino != null &&
        _bodegaDestino != _selectedInsumo!.bodega &&
        qtyError == null &&
        !_saving;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.isBottomSheet) ...[
          Center(
            child: Container(
              width: 42,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.inputBorder,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],

        // Título estilo Traspaso de Bodega + código correlativo TRASP-XXX
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Flexible(
                        child: Text(
                          'Traspaso de Bodega',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTheme.screenTitleStyle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: AppColors.infoLight,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: AppColors.infoBorder),
                        ),
                        child: Text(
                          _correlativo,
                          style: AppTheme.monoStyle.copyWith(
                            fontSize: 12,
                            color: AppColors.info,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  const Text(
                    'Traslada stock entre ubicaciones del predio',
                    style: AppTheme.metadataStyle,
                  ),
                ],
              ),
            ),
            if (widget.onClose != null)
              IconButton(
                onPressed: widget.onClose,
                icon: const Icon(Icons.close, color: AppColors.textSecondary),
              ),
          ],
        ),
        const SizedBox(height: 16),

        // Select Insumo
        const Text('INSUMO A TRASLADAR', style: AppTheme.sectionLabelStyle),
        const SizedBox(height: 6),
        DropdownButtonFormField<InsumoModel>(
          value: _selectedInsumo,
          isExpanded: true,
          items: _insumos
              .map(
                (i) => DropdownMenuItem(
                  value: i,
                  child: Text(
                    '${i.nombre} (${formatStockNumber(i.stockActual)} ${i.unidadMedida})',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
              .toList(),
          onChanged: (val) {
            if (val != null) {
              setState(() {
                _selectedInsumo = val;
                final nextDest = _bodegas.where((b) => b != val.bodega).toList();
                _bodegaDestino = nextDest.isNotEmpty ? nextDest.first : null;
                _qtyCtrl.text = formatStockNumber(_defaultQuantityFor(val));
              });
            }
          },
        ),
        const SizedBox(height: 12),

        // Bodega origen (solo lectura)
        const Text('BODEGA ORIGEN (SOLO LECTURA)', style: AppTheme.sectionLabelStyle),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: AppColors.surfaceLow,
            borderRadius: BorderRadius.circular(AppTheme.buttonRadius),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              const Icon(Icons.warehouse_outlined, color: AppColors.textSecondary, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _selectedInsumo?.bodega ?? '—',
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              const Icon(Icons.lock_outline_rounded, size: 16, color: AppColors.textMuted),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Bodega destino
        const Text('BODEGA DESTINO', style: AppTheme.sectionLabelStyle),
        const SizedBox(height: 6),
        DropdownButtonFormField<String>(
          value: _bodegaDestino,
          isExpanded: true,
          items: destinos
              .map(
                (b) => DropdownMenuItem(
                  value: b,
                  child: Text(b, overflow: TextOverflow.ellipsis),
                ),
              )
              .toList(),
          onChanged: (val) => setState(() => _bodegaDestino = val),
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: AppColors.infoLight,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppColors.infoBorder),
          ),
          child: const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_outline_rounded, size: 18, color: AppColors.info),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Nota: El traspaso reasigna este SKU completo a la bodega destino seleccionada.',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.info,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Stepper -5 / +5 con input numérico de cantidad
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('CANTIDAD A TRASPASAR', style: AppTheme.sectionLabelStyle),
            if (_selectedInsumo != null)
              Text(
                'Disp: ${formatStockNumber(_selectedInsumo!.stockActual)} ${_selectedInsumo!.unidadMedida}',
                style: AppTheme.metadataStyle.copyWith(
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 64,
              height: AppTheme.minTouchHeight,
              child: OutlinedButton(
                onPressed: (_selectedInsumo != null && _selectedInsumo!.stockActual > 0)
                    ? () => _stepQuantity(-5)
                    : null,
                style: OutlinedButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(64, AppTheme.minTouchHeight),
                ),
                child: const Text(
                  '-5',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _qtyCtrl,
                textAlign: TextAlign.center,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                ],
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
                decoration: InputDecoration(
                  suffixText: _selectedInsumo?.unidadMedida ?? '',
                  suffixStyle: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textSecondary,
                  ),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 64,
              height: AppTheme.minTouchHeight,
              child: OutlinedButton(
                onPressed: (_selectedInsumo != null && _selectedInsumo!.stockActual > 0)
                    ? () => _stepQuantity(5)
                    : null,
                style: OutlinedButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(64, AppTheme.minTouchHeight),
                ),
                child: const Text(
                  '+5',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ],
        ),
        if (qtyError != null) ...[
          const SizedBox(height: 6),
          Text(
            qtyError,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: AppColors.error,
            ),
          ),
        ],
        const SizedBox(height: 12),

        TextField(
          controller: _obsCtrl,
          decoration: const InputDecoration(
            labelText: 'Motivo u observación (opcional)',
            hintText: 'Ej. Abastecimiento turno de ordeña tarde',
          ),
        ),
        const SizedBox(height: 18),

        ElevatedButton.icon(
          onPressed: canSubmit ? _confirmarTraspaso : null,
          icon: const Icon(Icons.swap_horiz_rounded, size: 22),
          label: Text(_saving ? 'Registrando traspaso...' : 'Confirmar traspaso'),
        ),
      ],
    );
  }
}
