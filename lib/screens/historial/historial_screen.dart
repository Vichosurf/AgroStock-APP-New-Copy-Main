import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/constants/app_colors.dart';
import '../../core/database/database_helper.dart';
import '../../core/state/agro_data_bus.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/agro_ui_components.dart';
import '../../core/widgets/movement_timeline_card.dart';
import '../../core/widgets/quick_sku_scanner_sheet.dart';
import '../../models/insumo_model.dart';
import '../../models/sync_transaction_model.dart';
import '../../services/auth_service.dart';
import '../retiros/retiro_success_screen.dart';

/// Pantalla 4: Kardex — Movimiento Rápido (SALIDA / INGRESO) + Últimos movimientos de hoy.
class HistorialScreen extends StatefulWidget {
  final VoidCallback? onOpenSyncTab;
  final String initialMode; // 'SALIDA' | 'INGRESO'
  final String? initialDiio;
  final int modeVersion;
  final InsumoModel? initialInsumo;

  const HistorialScreen({
    super.key,
    this.onOpenSyncTab,
    this.initialMode = 'SALIDA',
    this.initialDiio,
    this.modeVersion = 0,
    this.initialInsumo,
  });

  @override
  State<HistorialScreen> createState() => _HistorialScreenState();
}

class _HistorialScreenState extends State<HistorialScreen> {
  late String _mode; // 'SALIDA' | 'INGRESO'
  List<InsumoModel> _insumos = [];
  List<SyncTransactionModel> _allMovements = [];
  List<Map<String, dynamic>> _animales = [];
  List<Map<String, dynamic>> _resguardosActivos = [];

  InsumoModel? _selectedInsumo;
  double _cantidad = 1.0;

  final TextEditingController _cantidadCtrl = TextEditingController(text: '1');
  final TextEditingController _diioCtrl = TextEditingController();
  final TextEditingController _guiaCtrl = TextEditingController();
  final TextEditingController _obsCtrl = TextEditingController();

  String _selectedCentroCosto = 'Sala de Ordeña';
  Map<String, dynamic>? _animalValidado;
  bool _confirmExpiredOverride = false;
  bool _isSaving = false;
  bool _todayExpanded = false;

  bool get _isSalida => _mode == 'SALIDA';

  bool get _canReceive {
    final rol = (AuthService.instance.currentUser?.rol ?? '').toUpperCase();
    return rol == 'ADMINISTRADOR' || rol == 'ASISTENTE_BODEGA';
  }

  bool get _canDiio {
    final rol = (AuthService.instance.currentUser?.rol ?? '').toUpperCase();
    return rol == 'ADMINISTRADOR' || rol == 'OPERARIO_SANITARIO';
  }

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode.toUpperCase() == 'INGRESO' ? 'INGRESO' : 'SALIDA';
    if (widget.initialDiio != null && widget.initialDiio!.trim().isNotEmpty) {
      _diioCtrl.text = widget.initialDiio!.trim();
    }
    _diioCtrl.addListener(_validarDiio);
    AgroDataBus.instance.version.addListener(_loadData);
    _loadData(preselectInsumo: widget.initialInsumo);
  }

  @override
  void didUpdateWidget(covariant HistorialScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.modeVersion != oldWidget.modeVersion) {
      final nextMode = widget.initialMode.toUpperCase() == 'INGRESO' ? 'INGRESO' : 'SALIDA';
      setState(() {
        _mode = nextMode;
        _confirmExpiredOverride = false;
        if (widget.initialInsumo != null) {
          _selectedInsumo = _insumos.firstWhere(
            (i) => i.id == widget.initialInsumo!.id,
            orElse: () => widget.initialInsumo!,
          );
          _applyInsumoDefaults(_selectedInsumo!);
        }
        if (widget.initialDiio != null && widget.initialDiio!.trim().isNotEmpty) {
          _diioCtrl.text = widget.initialDiio!.trim();
        } else {
          _diioCtrl.clear();
          _animalValidado = null;
        }
        _guiaCtrl.clear();
      });
      _validarDiio();
    }
  }

  @override
  void dispose() {
    AgroDataBus.instance.version.removeListener(_loadData);
    _diioCtrl.removeListener(_validarDiio);
    _cantidadCtrl.dispose();
    _diioCtrl.dispose();
    _guiaCtrl.dispose();
    _obsCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadData({InsumoModel? preselectInsumo}) async {
    final insumos = await DatabaseHelper.instance.getAllInsumos();
    final movs = await DatabaseHelper.instance.getHistorialMovimientos();
    final anims = await DatabaseHelper.instance.getAllAnimales();
    final resguardos = await DatabaseHelper.instance.getAnimalesEnResguardoLeche();

    if (!mounted) return;
    setState(() {
      _insumos = insumos;
      _allMovements = movs;
      _animales = anims;
      _resguardosActivos = resguardos;

      if (preselectInsumo != null) {
        _selectedInsumo = insumos.firstWhere(
          (i) => i.id == preselectInsumo.id,
          orElse: () => preselectInsumo,
        );
        _applyInsumoDefaults(_selectedInsumo!);
      } else if (_selectedInsumo != null) {
        _selectedInsumo = insumos.firstWhere(
          (i) => i.id == _selectedInsumo!.id,
          orElse: () => insumos.isNotEmpty ? insumos.first : _selectedInsumo!,
        );
      } else if (insumos.isNotEmpty) {
        _selectedInsumo = insumos.first;
        _applyInsumoDefaults(insumos.first);
      }
    });
    await _validarDiio();
  }

  void _applyInsumoDefaults(InsumoModel item) {
    _confirmExpiredOverride = false;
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
  }

  Future<void> _validarDiio() async {
    if (_diioCtrl.text.trim().isEmpty) {
      if (mounted && _animalValidado != null) {
        setState(() => _animalValidado = null);
      }
      return;
    }
    final found = await DatabaseHelper.instance.buscarAnimalPorDiio(_diioCtrl.text);
    if (mounted) {
      setState(() => _animalValidado = found);
    }
  }

  void _setCantidad(double val) {
    final clamped = val.clamp(0.01, 999999.0);
    HapticFeedback.selectionClick();
    setState(() {
      _cantidad = clamped;
      _cantidadCtrl.text = formatStockNumber(clamped);
    });
  }

  Future<void> _abrirEscanerSku() async {
    HapticFeedback.selectionClick();
    final found = await showQuickSkuScannerSheet(context);
    if (found != null && mounted) {
      setState(() {
        _selectedInsumo = _insumos.firstWhere(
          (i) => i.id == found.id,
          orElse: () => found,
        );
        _applyInsumoDefaults(_selectedInsumo!);
      });
    }
  }

  String _nextFolio() {
    if (_isSalida) {
      final count = _allMovements.where((m) => m.isSalida).length + 1;
      return 'SAL-${count.toString().padLeft(4, '0')}';
    } else {
      final count = _allMovements.where((m) => m.isIngreso).length + 1;
      return 'ING-${count.toString().padLeft(4, '0')}';
    }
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

  Future<void> _confirmarMovimiento() async {
    if (!_canSubmit || _selectedInsumo == null) return;
    setState(() => _isSaving = true);

    final item = _selectedInsumo!;
    final user = AuthService.instance.currentUser;
    final rut = user?.rut ?? '14.821.903-K';
    final userName = user?.nombre ?? 'Operario';
    final folio = _nextFolio();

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
        documentoReferencia: folio,
        rutUsuario: rut,
        syncStatus: 'PENDIENTE',
        stockResultante: stockRestante,
      );

      await DatabaseHelper.instance.encolarTransaccion(tx);
      HapticFeedback.heavyImpact();

      if (mounted) {
        setState(() {
          _isSaving = false;
          _cantidad = 1.0;
          _cantidadCtrl.text = '1';
          _diioCtrl.clear();
          _obsCtrl.clear();
          _animalValidado = null;
          _confirmExpiredOverride = false;
        });
        await _loadData();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Salida $folio registrada: -${formatStockNumber(tx.cantidad)} ${tx.unidadMedida} de ${tx.insumoNombre}',
            ),
            backgroundColor: AppColors.outflow,
          ),
        );
      }
    } else {
      final stockFinal = item.stockActual + _cantidad;
      final guia = _guiaCtrl.text.trim();

      await DatabaseHelper.instance.sumarStockLocal(item.id, _cantidad);
      await DatabaseHelper.instance.registrarAuditoriaLocal(
        titulo: 'Ingresaste ${formatStockNumber(_cantidad)} ${item.unidadMedida} de ${item.nombre}',
        detalle: '${formatBodegaShort(item.bodega)} · Guía $guia',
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
        observacion: _obsCtrl.text.trim().isEmpty ? 'Recepción guía $guia' : _obsCtrl.text.trim(),
        centroCosto: formatBodegaShort(item.bodega),
        lote: item.lote,
        documentoReferencia: guia,
        rutUsuario: rut,
        syncStatus: 'PENDIENTE',
        stockResultante: stockFinal,
      );

      await DatabaseHelper.instance.encolarTransaccion(tx);
      HapticFeedback.heavyImpact();

      if (mounted) {
        setState(() {
          _isSaving = false;
          _cantidad = 1.0;
          _cantidadCtrl.text = '1';
          _guiaCtrl.clear();
          _obsCtrl.clear();
        });
        await _loadData();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Ingreso $folio registrado: +${formatStockNumber(tx.cantidad)} ${tx.unidadMedida} de ${tx.insumoNombre}',
            ),
            backgroundColor: AppColors.emeraldDark,
          ),
        );
      }
    }
  }

  List<SyncTransactionModel> get _todayMovements {
    final now = DateTime.now();
    return _allMovements.where((tx) {
      try {
        final dt = DateTime.parse(tx.fechaLocal).toLocal();
        return dt.year == now.year && dt.month == now.month && dt.day == now.day;
      } catch (_) {
        return false;
      }
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final item = _selectedInsumo;
    final stockDisp = item?.stockActual ?? 0.0;
    final stockAfter = _isSalida ? (stockDisp - _cantidad) : (stockDisp + _cantidad);
    final exceeds = _isSalida && item != null && _cantidad > stockDisp;
    final unidad = item?.unidadMedida ?? 'u';
    final folio = _nextFolio();
    final activeAnimals = _animales
        .where((a) => (a['estado'] ?? '').toString().toUpperCase() == 'ACTIVO')
        .toList();
    final todayMovs = _todayMovements;

    final diioDigits = DatabaseHelper.instance.normalizeDiioDigits(_diioCtrl.text);
    final resguardoAnimal = diioDigits.isEmpty
        ? null
        : _resguardosActivos
            .where((r) => r['diio_digits'] == diioDigits)
            .cast<Map<String, dynamic>?>()
            .firstWhere((_) => true, orElse: () => null);

    final accentColor = _isSalida ? AppColors.outflow : AppColors.emerald;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: RefreshIndicator(
        onRefresh: _loadData,
        color: AppColors.primary,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            // Cabecera + Tabs SALIDA / INGRESO + Folio correlativo
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.card,
                borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Expanded(
                        child: Text(
                          'Kardex · Movimiento Rápido',
                          style: AppTheme.screenTitleStyle,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: _isSalida ? AppColors.outflowLight : AppColors.successLight,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          folio,
                          style: AppTheme.monoStyle.copyWith(
                            color: accentColor,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceLow,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: _buildModeTabButton(
                            label: 'SALIDA',
                            icon: Icons.north_rounded,
                            selected: _isSalida,
                            activeColor: AppColors.outflow,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() => _mode = 'SALIDA');
                            },
                          ),
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: _buildModeTabButton(
                            label: 'INGRESO',
                            icon: Icons.south_rounded,
                            selected: !_isSalida,
                            activeColor: AppColors.emerald,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() => _mode = 'INGRESO');
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!_isSalida && !_canReceive) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppColors.warningLight,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppColors.warningBorder),
                      ),
                      child: const Row(
                        children: [
                          Icon(Icons.lock_outline_rounded, size: 18, color: AppColors.warning),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Solo roles Administrador o Bodeguero pueden confirmar ingresos a bodega.',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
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
            ),
            const SizedBox(height: 12),

            // Selector de Insumo + Escáner SKU
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.card,
                borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Insumo', style: AppTheme.sectionLabelStyle),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<InsumoModel>(
                          initialValue: item != null && _insumos.any((i) => i.id == item.id)
                              ? _insumos.firstWhere((i) => i.id == item.id)
                              : (_insumos.isNotEmpty ? _insumos.first : null),
                          isExpanded: true,
                          items: _insumos
                              .map((ins) => DropdownMenuItem(
                                    value: ins,
                                    child: Text(
                                      '${ins.nombre} (${formatStockNumber(ins.stockActual)} ${ins.unidadMedida})',
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 14),
                                    ),
                                  ))
                              .toList(),
                          onChanged: (val) {
                            if (val != null) {
                              setState(() {
                                _selectedInsumo = val;
                                _applyInsumoDefaults(val);
                              });
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: AppTheme.minTouchHeight,
                        height: AppTheme.minTouchHeight,
                        child: Material(
                          color: AppColors.primary,
                          borderRadius: BorderRadius.circular(12),
                          child: InkWell(
                            onTap: _abrirEscanerSku,
                            borderRadius: BorderRadius.circular(12),
                            child: const Tooltip(
                              message: 'Escanear SKU',
                              child: Icon(Icons.qr_code_scanner_rounded, color: Colors.white, size: 22),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (item != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceLow,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Row(
                        children: [
                          AgroCategoryIcon(categoria: item.categoria, size: 36),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${item.codigo} · ${formatBodegaShort(item.bodega)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTheme.metadataStyle.copyWith(fontWeight: FontWeight.w600),
                                ),
                                if (item.lote != null || item.fechaVencimientoFormatted != null)
                                  Text(
                                    '${item.lote != null ? "Lote ${item.lote}" : ""}'
                                    '${item.lote != null && item.fechaVencimientoFormatted != null ? " · " : ""}'
                                    '${item.fechaVencimientoFormatted != null ? "Vence ${item.fechaVencimientoFormatted}" : ""}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTheme.metadataStyle,
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Disp: ${formatStockNumber(item.stockActual)} ${item.unidadMedida}',
                            style: AppTheme.monoStyle.copyWith(
                              fontWeight: FontWeight.w800,
                              color: item.bajoStock ? AppColors.warning : AppColors.primary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  // Alerta lote vencido en SALIDA
                  if (_isSalida && item != null && item.estaVencido) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppColors.errorLight,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppColors.errorBorder),
                      ),
                      child: CheckboxListTile(
                        value: _confirmExpiredOverride,
                        onChanged: (v) => setState(() => _confirmExpiredOverride = v ?? false),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        activeColor: AppColors.errorBar,
                        title: Text(
                          'Lote vencido (${item.fechaVencimientoFormatted ?? ""}): confirmo descarte controlado',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.error,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Campo condicional Arete DIIO SAG (si SALIDA y requiresDiio)
            if (_isSalida && item != null && item.requiresDiio) ...[
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.card,
                  borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                  border: Border.all(color: AppColors.infoBorder),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.pets_outlined, size: 18, color: AppColors.info),
                        const SizedBox(width: 6),
                        const Expanded(
                          child: Text(
                            'Arete DIIO SAG (Obligatorio)',
                            style: AppTheme.sectionLabelStyle,
                          ),
                        ),
                        if (item.diasResguardoLeche > 0)
                          AgroStatusBadge(
                            label: 'Resguardo ${item.diasResguardoLeche}d leche',
                            tone: AgroBadgeTone.warning,
                            compact: true,
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),

                    if (!_canDiio)
                      Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppColors.errorLight,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppColors.errorBorder),
                        ),
                        child: const Row(
                          children: [
                            Icon(Icons.gpp_bad_outlined, color: AppColors.error, size: 18),
                            SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Validación RBAC: Solo Operario Sanitario o Administrador pueden aplicar insumos con DIIO.',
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

                    TextField(
                      controller: _diioCtrl,
                      style: AppTheme.monoStyle.copyWith(fontSize: 16, fontWeight: FontWeight.w700),
                      decoration: InputDecoration(
                        hintText: 'Ej. 152 034 871',
                        prefixIcon: const Icon(Icons.tag_rounded, color: AppColors.info),
                        suffixIcon: _diioCtrl.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.close_rounded, size: 18),
                                onPressed: () {
                                  _diioCtrl.clear();
                                  setState(() => _animalValidado = null);
                                },
                              )
                            : null,
                      ),
                    ),
                    const SizedBox(height: 8),

                    if (_diioCtrl.text.trim().isNotEmpty)
                      Row(
                        children: [
                          Icon(
                            _diioValidAndActive ? Icons.check_circle_rounded : Icons.error_outline_rounded,
                            size: 16,
                            color: _diioValidAndActive ? AppColors.emerald : AppColors.error,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _animalValidado == null
                                  ? 'Arete DIIO no encontrado en maestro SAG local'
                                  : (_diioValidAndActive
                                      ? 'Animal activo · ${_animalValidado!['raza']} (${_animalValidado!['lote']})'
                                      : 'Animal en estado ${_animalValidado!['estado']} (no habilitado)'),
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: _diioValidAndActive ? AppColors.success : AppColors.error,
                              ),
                            ),
                          ),
                        ],
                      ),

                    if (resguardoAnimal != null || item.diasResguardoLeche > 0) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppColors.warningLight,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppColors.warningBorder),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.medical_services_outlined, color: AppColors.warning, size: 18),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                resguardoAnimal != null
                                    ? 'Alerta resguardo activo: DIIO ${resguardoAnimal['diio']} (${resguardoAnimal['dias_restantes']}d restantes en leche).'
                                    : 'Alerta de resguardo: este fármaco activa ${item.diasResguardoLeche} días de retiro de leche al animal.',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.warning,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    if (activeAnimals.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      const Text('Animales activos (toque para asignar)', style: AppTheme.metadataStyle),
                      const SizedBox(height: 6),
                      SizedBox(
                        height: 42,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: activeAnimals.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 8),
                          itemBuilder: (_, idx) {
                            final animal = activeAnimals[idx];
                            final formatted = DatabaseHelper.instance.formatDiioDisplay(
                              animal['diio'].toString(),
                            );
                            final selected = DatabaseHelper.instance.normalizeDiioDigits(_diioCtrl.text) ==
                                DatabaseHelper.instance.normalizeDiioDigits(formatted);
                            return AgroFilterChipPill(
                              label: formatted,
                              icon: Icons.pets_outlined,
                              selected: selected,
                              selectedColor: AppColors.info,
                              onTap: () {
                                _diioCtrl.text = formatted;
                              },
                            );
                          },
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],

            // Campo condicional N° Guía (si INGRESO) o Centro de Costo (si SALIDA)
            if (!_isSalida)
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.card,
                  borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                  border: Border.all(color: AppColors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text('N° Guía / Documento de respaldo *', style: AppTheme.sectionLabelStyle),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _guiaCtrl,
                      onChanged: (_) => setState(() {}),
                      style: AppTheme.monoStyle.copyWith(fontSize: 15, fontWeight: FontWeight.w700),
                      decoration: const InputDecoration(
                        hintText: 'Ej. GD-2026-0842',
                        prefixIcon: Icon(Icons.description_outlined, color: AppColors.emerald),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _obsCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Observación (opcional)',
                        hintText: 'Proveedor o detalle de recepción',
                      ),
                    ),
                  ],
                ),
              )
            else
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.card,
                  borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                  border: Border.all(color: AppColors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text('Destino / Centro de costo', style: AppTheme.sectionLabelStyle),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: kCentrosDeCostoLecheria
                          .map((cc) => AgroFilterChipPill(
                                label: cc,
                                selected: _selectedCentroCosto == cc,
                                onTap: () => setState(() => _selectedCentroCosto = cc),
                              ))
                          .toList(),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _obsCtrl,
                      decoration: const InputDecoration(
                        hintText: 'Observación opcional (ej. Ordeña AM)',
                        prefixIcon: Icon(Icons.notes_rounded, size: 19, color: AppColors.textSecondary),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 12),

            // Cantidad Stepper -/+ y botones rápidos +1, +5, +10, +25
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.card,
                borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Cantidad', style: AppTheme.sectionLabelStyle),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      _buildStepperButton(
                        icon: Icons.remove_rounded,
                        onTap: () => _setCantidad(_cantidad - 1),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: SizedBox(
                          height: 54,
                          child: TextField(
                            controller: _cantidadCtrl,
                            textAlign: TextAlign.center,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            style: AppTheme.kpiNumberStyle.copyWith(fontSize: 24),
                            decoration: InputDecoration(
                              contentPadding: const EdgeInsets.symmetric(vertical: 8),
                              suffixText: ' $unidad ',
                              suffixStyle: AppTheme.metadataStyle.copyWith(fontWeight: FontWeight.w700),
                            ),
                            onChanged: (v) {
                              final trimmed = v.trim();
                              if (trimmed.isEmpty) {
                                setState(() => _cantidad = 0.0);
                                return;
                              }
                              final p = double.tryParse(trimmed.replaceAll(',', '.'));
                              setState(() => _cantidad = (p == null || p <= 0) ? 0.0 : p);
                            },
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      _buildStepperButton(
                        icon: Icons.add_rounded,
                        onTap: () => _setCantidad(_cantidad + 1),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      for (final inc in [1, 5, 10, 25])
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 3),
                            child: SizedBox(
                              height: AppTheme.minTouchHeight,
                              child: OutlinedButton(
                                onPressed: () => _setCantidad(_cantidad + inc),
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, AppTheme.minTouchHeight),
                                  padding: EdgeInsets.zero,
                                  foregroundColor: AppColors.textPrimary,
                                ),
                                child: Text(
                                  '+$inc',
                                  style: AppTheme.monoStyle.copyWith(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (item != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: exceeds ? AppColors.errorLight : AppColors.oliveLight,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: exceeds ? AppColors.errorBorder : AppColors.successBorder,
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              exceeds
                                  ? 'Supera el stock disponible (${formatStockNumber(stockDisp)} $unidad)'
                                  : 'Stock resultante',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: exceeds ? AppColors.error : AppColors.success,
                              ),
                            ),
                          ),
                          Text(
                            '${formatStockNumber(stockDisp)} → ${formatStockNumber(stockAfter)} $unidad',
                            style: AppTheme.monoStyle.copyWith(
                              fontWeight: FontWeight.w800,
                              color: exceeds ? AppColors.error : AppColors.primary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  ElevatedButton.icon(
                    onPressed: _canSubmit ? _confirmarMovimiento : null,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: accentColor,
                      minimumSize: const Size.fromHeight(52),
                    ),
                    icon: _isSaving
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                          )
                        : Icon(_isSalida ? Icons.north_rounded : Icons.south_rounded),
                    label: Text(_isSalida ? 'Confirmar Salida' : 'Confirmar Ingreso'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Sección colapsable "Últimos movimientos de hoy"
            Container(
              decoration: BoxDecoration(
                color: AppColors.card,
                borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                border: Border.all(color: AppColors.border),
              ),
              child: ExpansionTile(
                initiallyExpanded: _todayExpanded,
                onExpansionChanged: (v) => setState(() => _todayExpanded = v),
                shape: const Border(),
                tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                title: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Últimos movimientos de hoy',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    AgroStatusBadge(
                      label: '${todayMovs.length}',
                      tone: todayMovs.isEmpty ? AgroBadgeTone.neutral : AgroBadgeTone.optimal,
                      compact: true,
                    ),
                  ],
                ),
                children: [
                  if (todayMovs.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        'Aún no se registran movimientos hoy.',
                        style: AppTheme.metadataStyle,
                      ),
                    )
                  else
                    ...todayMovs.map(
                      (tx) => MovementTimelineCard(
                        tx: tx,
                        onTap: () {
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
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildModeTabButton({
    required String label,
    required IconData icon,
    required bool selected,
    required Color activeColor,
    required VoidCallback onTap,
  }) {
    return Material(
      color: selected ? activeColor : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          height: AppTheme.minTouchHeight,
          alignment: Alignment.center,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 18, color: selected ? Colors.white : AppColors.textSecondary),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: selected ? Colors.white : AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStepperButton({required IconData icon, required VoidCallback onTap}) {
    return SizedBox(
      width: 52,
      height: 54,
      child: Material(
        color: AppColors.surfaceLow,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.border),
            ),
            child: Icon(icon, color: AppColors.primary, size: 24),
          ),
        ),
      ),
    );
  }
}
