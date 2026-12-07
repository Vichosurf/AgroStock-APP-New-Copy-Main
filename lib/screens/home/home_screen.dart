import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/constants/app_colors.dart';
import '../../core/database/database_helper.dart';
import '../../core/state/agro_data_bus.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/agro_ui_components.dart';
import '../../models/insumo_model.dart';
import '../../models/sync_transaction_model.dart';
import '../../services/auth_service.dart';
import '../admin/admin_ingreso_insumo_screen.dart';
import '../alertas/control_alertas_screen.dart';
import '../animales/ficha_animal_screen.dart';
import '../insumos/insumo_detail_screen.dart';
import '../retiros/transferencia_bodega_sheet.dart';

/// Pantalla 3: Dashboard Operativo AgroStock Field.
class HomeScreen extends StatefulWidget {
  final Function(int) onTabChange;
  final Function(int)? onOpenControlSegment;
  final void Function(String mode)? onOpenKardexMode;
  final VoidCallback? onOpenStockLowFilter;

  const HomeScreen({
    super.key,
    required this.onTabChange,
    this.onOpenControlSegment,
    this.onOpenKardexMode,
    this.onOpenStockLowFilter,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List<InsumoModel> _allInsumos = [];
  List<String> _bodegas = ['Todas'];
  List<SyncTransactionModel> _allHistory = [];
  List<Map<String, dynamic>> _animalesResguardo = [];
  int _pendingCount = 0;

  @override
  void initState() {
    super.initState();
    AgroDataBus.instance.version.addListener(_loadData);
    AgroDataBus.instance.selectedBodega.addListener(_onBodegaChanged);
    _loadData();
  }

  @override
  void dispose() {
    AgroDataBus.instance.version.removeListener(_loadData);
    AgroDataBus.instance.selectedBodega.removeListener(_onBodegaChanged);
    super.dispose();
  }

  void _onBodegaChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadData() async {
    final insumos = await DatabaseHelper.instance.getAllInsumos();
    final bodRows = await DatabaseHelper.instance.getAllBodegas();
    final history = await DatabaseHelper.instance.getHistorialMovimientos();
    final pending = await DatabaseHelper.instance.countTransaccionesPendientes();
    final resguardos = await DatabaseHelper.instance.getAnimalesEnResguardoLeche();

    final bodList = ['Todas', ...bodRows.map((b) => b['nombre'].toString())];

    if (mounted) {
      setState(() {
        _allInsumos = insumos;
        _bodegas = bodList.toSet().toList();
        _allHistory = history;
        _pendingCount = pending;
        _animalesResguardo = resguardos;
      });
    }
  }

  String _formatRoleLabel(String? rol) {
    switch ((rol ?? '').toUpperCase()) {
      case 'ADMINISTRADOR':
        return 'Administrador';
      case 'ASISTENTE_BODEGA':
        return 'Bodeguero';
      case 'OPERARIO_SANITARIO':
        return 'Sanitario';
      default:
        return 'Operario';
    }
  }

  Future<void> _openBodegaSelector() async {
    HapticFeedback.selectionClick();
    final current = AgroDataBus.instance.selectedBodega.value;
    final bodegasCount = (_bodegas.length - 1).clamp(0, 999);

    final selected = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppTheme.sheetRadius)),
      ),
      builder: (ctx) {
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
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
                const Text(
                  'Seleccionar bodega activa',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Filtra indicadores de stock e informes por ubicación.',
                  style: AppTheme.metadataStyle,
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _bodegas.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 6),
                    itemBuilder: (_, idx) {
                      final b = _bodegas[idx];
                      final isSel = b == current;
                      final count = b == 'Todas'
                          ? _allInsumos.length
                          : _allInsumos.where((i) => i.bodega == b).length;
                      return InkWell(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          Navigator.of(ctx).pop(b);
                        },
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          decoration: BoxDecoration(
                            color: isSel ? AppColors.oliveLight : AppColors.background,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: isSel ? AppColors.primary : AppColors.border,
                              width: isSel ? 1.5 : 1,
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                b == 'Todas' ? Icons.domain_rounded : Icons.warehouse_outlined,
                                color: isSel ? AppColors.primary : AppColors.textSecondary,
                                size: 20,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  b == 'Todas' ? 'Todas ($bodegasCount bodegas)' : b,
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: isSel ? FontWeight.w700 : FontWeight.w600,
                                    color: isSel ? AppColors.primary : AppColors.textPrimary,
                                  ),
                                ),
                              ),
                              Text(
                                '$count ítems',
                                style: AppTheme.monoStyle.copyWith(
                                  fontSize: 12.5,
                                  color: AppColors.textSecondary,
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
        );
      },
    );

    if (selected != null) {
      AgroDataBus.instance.setSelectedBodega(selected);
    }
  }

  void _openColaOffline() {
    HapticFeedback.selectionClick();
    AgroDataBus.instance.controlTabSegment.value = 2;
    Navigator.of(context)
        .push(
          MaterialPageRoute(
            builder: (_) => ControlAlertasScreen(
              onSynced: () => DatabaseHelper.instance.refreshReactiveCounters(notifyVersion: true),
            ),
          ),
        )
        .then((_) => _loadData());
  }

  Future<void> _openTransferSheet() async {
    HapticFeedback.selectionClick();
    final ok = await showTransferenciaBodegaSheet(context);
    if (ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Traspaso entre bodegas registrado correctamente.'),
          backgroundColor: AppColors.emeraldDark,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = AuthService.instance.currentUser;
    final rol = (user?.rol ?? 'OPERARIO').toUpperCase();
    final isAdmin = rol == 'ADMINISTRADOR';
    final canReceive = isAdmin || rol == 'ASISTENTE_BODEGA';
    final roleLabel = _formatRoleLabel(rol);
    final nombreUsuario = (user?.nombre ?? roleLabel).split('·').first.trim();

    final activeBodega = AgroDataBus.instance.selectedBodega.value;
    final bodegasCount = (_bodegas.length - 1).clamp(0, 999);
    final scopedInsumos = activeBodega == 'Todas'
        ? _allInsumos
        : _allInsumos.where((i) => i.bodega == activeBodega).toList();

    final lowStockCount = scopedInsumos.where((i) => i.bajoStock).length;
    final criticalStockCount = scopedInsumos.where((i) => i.stockStatus == StockStatusLevel.critical).length;

    final now = DateTime.now();
    final todayMovs = _allHistory.where((tx) {
      try {
        final dt = DateTime.parse(tx.fechaLocal).toLocal();
        return dt.year == now.year && dt.month == now.month && dt.day == now.day;
      } catch (_) {
        return false;
      }
    }).toList();
    final recentActivity = _allHistory.take(4).toList();

    final bodegaSelectorLabel = activeBodega == 'Todas'
        ? 'Todas ($bodegasCount bodegas)'
        : formatBodegaShort(activeBodega);

    return Scaffold(
      backgroundColor: AppColors.background,
      body: RefreshIndicator(
        onRefresh: _loadData,
        color: AppColors.primary,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
          children: [
            // Saludo por rol + Selector de bodega activa
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.card,
                borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                border: Border.all(color: AppColors.border, width: 1),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Hola, $nombreUsuario',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTheme.screenTitleStyle,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '$roleLabel · Agrícola Moncopulli',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTheme.metadataStyle,
                            ),
                          ],
                        ),
                      ),
                      AgroStatusBadge(
                        label: roleLabel,
                        tone: isAdmin ? AgroBadgeTone.optimal : AgroBadgeTone.info,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  InkWell(
                    onTap: _openBodegaSelector,
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: AppTheme.minTouchHeight),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceLow,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.warehouse_outlined, color: AppColors.primary, size: 19),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              bodegaSelectorLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                          const Icon(Icons.keyboard_arrow_down_rounded, color: AppColors.textSecondary),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Banner condicional de vacas en resguardo
            if (_animalesResguardo.isNotEmpty) ...[
              _buildMilkWithdrawalBanner(),
              const SizedBox(height: 12),
            ],

            // 3 KPI cards clicables
            Row(
              children: [
                Expanded(
                  child: _buildKpiCard(
                    title: 'Insumos bajo mín.',
                    subtitle: criticalStockCount > 0 ? '$criticalStockCount críticos' : 'Ver alertas',
                    value: '$lowStockCount',
                    valueColor: criticalStockCount > 0
                        ? AppColors.errorBar
                        : (lowStockCount > 0 ? AppColors.warning : AppColors.success),
                    icon: Icons.trending_down_rounded,
                    onTap: () {
                      if (widget.onOpenStockLowFilter != null) {
                        widget.onOpenStockLowFilter!();
                      } else {
                        widget.onTabChange(2);
                      }
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _buildKpiCard(
                    title: 'Movimientos hoy',
                    subtitle: 'Kardex del día',
                    value: '${todayMovs.length}',
                    valueColor: AppColors.primary,
                    icon: Icons.swap_vert_rounded,
                    onTap: () => widget.onTabChange(3),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _buildKpiCard(
                    title: 'Cola de envíos',
                    subtitle: _pendingCount > 0 ? 'Por sincronizar' : 'Al día',
                    value: '$_pendingCount',
                    valueColor: _pendingCount > 0 ? AppColors.warning : AppColors.emerald,
                    icon: Icons.cloud_upload_outlined,
                    onTap: _openColaOffline,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Acciones rápidas respetando RBAC
            const Text('ACCIONES RÁPIDAS DE BODEGA', style: AppTheme.sectionLabelStyle),
            const SizedBox(height: 10),

            Row(
              children: [
                Expanded(
                  child: _buildPrimaryActionCard(
                    title: 'Salida de insumo',
                    subtitle: 'Uso en lechería o potreros',
                    icon: Icons.north_rounded,
                    bgColor: AppColors.outflow,
                    onTap: () {
                      if (widget.onOpenKardexMode != null) {
                        widget.onOpenKardexMode!('SALIDA');
                      } else {
                        widget.onTabChange(1);
                      }
                    },
                  ),
                ),
                if (canReceive) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: _buildPrimaryActionCard(
                      title: 'Ingreso a bodega',
                      subtitle: 'Reposición rápida de stock',
                      icon: Icons.south_rounded,
                      bgColor: AppColors.emerald,
                      onTap: () {
                        if (widget.onOpenKardexMode != null) {
                          widget.onOpenKardexMode!('INGRESO');
                        } else {
                          widget.onTabChange(1);
                        }
                      },
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),

            Row(
              children: [
                Expanded(
                  child: _buildSecondaryActionButton(
                    icon: Icons.pets_outlined,
                    label: 'Resguardo DIIO',
                    onTap: () {
                      Navigator.of(context)
                          .push(MaterialPageRoute(builder: (_) => const FichaAnimalScreen()))
                          .then((_) => _loadData());
                    },
                  ),
                ),
                if (canReceive) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: _buildSecondaryActionButton(
                      icon: Icons.swap_horiz_rounded,
                      label: 'Traspasar bodega',
                      onTap: _openTransferSheet,
                    ),
                  ),
                ],
              ],
            ),

            if (canReceive) ...[
              const SizedBox(height: 10),
              InkWell(
                onTap: () {
                  HapticFeedback.selectionClick();
                  Navigator.of(context)
                      .push(MaterialPageRoute(builder: (_) => const AdminIngresoInsumoScreen()))
                      .then((_) => _loadData());
                },
                borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 56),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.card,
                    borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                    border: Border.all(color: AppColors.primary.withValues(alpha: 0.45), width: 1.2),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: AppColors.successLight,
                          borderRadius: BorderRadius.circular(11),
                        ),
                        child: const Icon(Icons.receipt_long_outlined, color: AppColors.primary),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Registrar Compra (Guía / Factura)',
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textPrimary,
                              ),
                            ),
                            Text(
                              'Ingreso con proveedor, costo CLP y lote FEFO',
                              style: AppTheme.metadataStyle,
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right_rounded, color: AppColors.primary),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 18),

            // Últimos movimientos con enlace Ver todos -> Informes
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('ÚLTIMOS MOVIMIENTOS', style: AppTheme.sectionLabelStyle),
                      Text(
                        'Toca un movimiento para ver su detalle',
                        style: AppTheme.metadataStyle,
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: () => widget.onTabChange(3),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('Ver Kardex'),
                      SizedBox(width: 2),
                      Icon(Icons.chevron_right_rounded, size: 18),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),

            if (recentActivity.isEmpty)
              AgroEmptyState(
                icon: Icons.receipt_long_outlined,
                title: 'Sin movimientos registrados',
                subtitle: 'Registra una salida o ingreso rápido en la pestaña Kardex.',
                actionLabel: 'Salida de insumo',
                onAction: () {
                  if (widget.onOpenKardexMode != null) {
                    widget.onOpenKardexMode!('SALIDA');
                  } else {
                    widget.onTabChange(1);
                  }
                },
              )
            else
              ...recentActivity.map(_buildRecentMovementRow),
          ],
        ),
      ),
    );
  }

  Widget _buildMilkWithdrawalBanner() {
    final first = _animalesResguardo.first;
    final count = _animalesResguardo.length;
    return InkWell(
      onTap: () {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => FichaAnimalScreen(initialDiio: first['diio'].toString()),
          ),
        );
      },
      borderRadius: BorderRadius.circular(AppTheme.cardRadius),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.errorLight,
          borderRadius: BorderRadius.circular(AppTheme.cardRadius),
          border: Border.all(color: AppColors.errorBorder, width: 1.2),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: AppColors.errorBar,
                borderRadius: BorderRadius.circular(11),
              ),
              child: const Icon(Icons.medical_services_outlined, color: Colors.white, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    count == 1
                        ? '1 vaca en período de resguardo de leche'
                        : '$count vacas en período de resguardo de leche',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: AppColors.error,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'DIIO ${first['diio']} · ${first['insumo_nombre']} (${first['dias_restantes']}d restantes)',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5, color: AppColors.error),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: AppColors.error),
          ],
        ),
      ),
    );
  }

  String _formatHora(String iso) {
    try {
      final dt = DateTime.parse(iso).toLocal();
      return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    } catch (_) {
      return '';
    }
  }

  String _formatDateTime(String iso) {
    try {
      final dt = DateTime.parse(iso).toLocal();
      final dd = dt.day.toString().padLeft(2, '0');
      final mm = dt.month.toString().padLeft(2, '0');
      final hh = dt.hour.toString().padLeft(2, '0');
      final min = dt.minute.toString().padLeft(2, '0');
      return '$dd-$mm-${dt.year} $hh:$min';
    } catch (_) {
      return iso;
    }
  }

  Future<void> _openInsumoFromMovement(SyncTransactionModel tx) async {
    InsumoModel? match;
    for (final ins in _allInsumos) {
      if (ins.id == tx.insumoId) {
        match = ins;
        break;
      }
    }
    match ??= await DatabaseHelper.instance.getInsumoById(tx.insumoId);
    if (!mounted) return;
    if (match != null) {
      Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => InsumoDetailScreen(insumo: match!)))
          .then((_) => _loadData());
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('La ficha de este insumo no está disponible en el catálogo local.'),
        ),
      );
    }
  }

  void _showMovementDetailSheet(SyncTransactionModel tx) {
    HapticFeedback.selectionClick();
    final isIngreso = tx.isIngreso;
    final isTraspaso = tx.isTraspaso;
    final isSent = tx.syncStatus == 'SINCRONIZADO';
    final isErr = tx.syncStatus == 'ERROR';
    final sign = isIngreso ? '+' : (isTraspaso ? '' : '-');
    final cantFmt = formatStockNumber(tx.cantidad);

    final String tipoLabel = isIngreso
        ? 'Entrada a bodega'
        : (isTraspaso ? 'Traspaso entre bodegas' : 'Salida / Consumo');
    final IconData dirIcon = isIngreso
        ? Icons.south_rounded
        : (isTraspaso ? Icons.swap_horiz_rounded : Icons.north_rounded);
    final Color iconBg = isIngreso
        ? AppColors.successLight
        : (isTraspaso ? AppColors.infoLight : AppColors.outflowLight);
    final Color iconFg = isIngreso
        ? AppColors.success
        : (isTraspaso ? AppColors.info : AppColors.outflow);

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppTheme.sheetRadius)),
      ),
      builder: (ctx) {
        return SafeArea(
          top: false,
          child: DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.72,
            minChildSize: 0.45,
            maxChildSize: 0.92,
            builder: (_, scrollCtrl) {
              return SingleChildScrollView(
                controller: scrollCtrl,
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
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
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: iconBg,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(dirIcon, color: iconFg, size: 24),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                tipoLabel,
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                              Text(
                                'Folio ${tx.shortUuid} · ${_formatDateTime(tx.fechaLocal)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTheme.metadataStyle,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        AgroStatusBadge(
                          label: isSent ? 'Sincronizado' : (isErr ? 'Error' : 'Pendiente'),
                          tone: isSent
                              ? AgroBadgeTone.optimal
                              : (isErr ? AgroBadgeTone.critical : AgroBadgeTone.warning),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppColors.background,
                        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Column(
                        children: [
                          _buildDetailSheetRow('Insumo', tx.insumoNombre),
                          if (tx.insumoCodigo.isNotEmpty) ...[
                            const Divider(height: 18),
                            _buildDetailSheetRow('Código SKU', tx.insumoCodigo, mono: true),
                          ],
                          const Divider(height: 18),
                          _buildDetailSheetRow('Tipo', tx.tipoMovimiento),
                          const Divider(height: 18),
                          _buildDetailSheetRow(
                            'Cantidad',
                            '$sign$cantFmt ${tx.unidadMedida}',
                            valueColor: iconFg,
                          ),
                          if (tx.stockResultante != null) ...[
                            const Divider(height: 18),
                            _buildDetailSheetRow(
                              'Stock resultante',
                              '${formatStockNumber(tx.stockResultante!)} ${tx.unidadMedida}',
                            ),
                          ],
                          if (tx.centroCosto != null && tx.centroCosto!.trim().isNotEmpty) ...[
                            const Divider(height: 18),
                            _buildDetailSheetRow(
                              isIngreso ? 'Bodega / Origen' : 'Centro de costo',
                              tx.centroCosto!.trim(),
                            ),
                          ],
                          if (tx.bodegaDestino != null && tx.bodegaDestino!.trim().isNotEmpty) ...[
                            const Divider(height: 18),
                            _buildDetailSheetRow('Bodega destino', tx.bodegaDestino!.trim()),
                          ],
                          if (tx.diio != null && tx.diio!.trim().isNotEmpty) ...[
                            const Divider(height: 18),
                            _buildDetailSheetRow(
                              'Animal (DIIO)',
                              DatabaseHelper.instance.formatDiioDisplay(tx.diio!),
                            ),
                          ],
                          if (tx.lote != null && tx.lote!.trim().isNotEmpty) ...[
                            const Divider(height: 18),
                            _buildDetailSheetRow('Lote (FEFO)', tx.lote!.trim()),
                          ],
                          if (tx.documentoReferencia != null &&
                              tx.documentoReferencia!.trim().isNotEmpty) ...[
                            const Divider(height: 18),
                            _buildDetailSheetRow('Documento / Guía', tx.documentoReferencia!.trim()),
                          ],
                          if (tx.observacion.trim().isNotEmpty) ...[
                            const Divider(height: 18),
                            _buildDetailSheetRow('Observación', tx.observacion.trim()),
                          ],
                          const Divider(height: 18),
                          _buildDetailSheetRow('Fecha y hora', _formatDateTime(tx.fechaLocal)),
                          const Divider(height: 18),
                          _buildDetailSheetRow(
                            'Usuario',
                            tx.rutUsuario.isNotEmpty ? tx.rutUsuario : 'No informado',
                          ),
                          const Divider(height: 18),
                          _buildDetailSheetRow('Folio / UUID', tx.clientUuid, mono: true),
                          if (tx.serverId != null && tx.serverId!.trim().isNotEmpty) ...[
                            const Divider(height: 18),
                            _buildDetailSheetRow('ID servidor', tx.serverId!.trim(), mono: true),
                          ],
                          const Divider(height: 18),
                          _buildDetailSheetRow(
                            'Estado sync',
                            isSent
                                ? 'Sincronizado'
                                : (isErr
                                    ? 'Error (${tx.intentos}/5)${tx.errorMensaje != null ? ": ${tx.errorMensaje}" : ""}'
                                    : 'Pendiente de envío'),
                            valueColor: isSent
                                ? AppColors.success
                                : (isErr ? AppColors.error : AppColors.warning),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () {
                              Navigator.of(ctx).pop();
                              _openInsumoFromMovement(tx);
                            },
                            icon: const Icon(Icons.inventory_2_outlined, size: 18),
                            label: const Text('Ver insumo'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ElevatedButton(
                            onPressed: () => Navigator.of(ctx).pop(),
                            child: const Text('Cerrar'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildDetailSheetRow(
    String label,
    String value, {
    bool mono = false,
    Color? valueColor,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Flexible(
          flex: 4,
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: AppColors.textSecondary,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          flex: 6,
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: (mono ? AppTheme.monoStyle : const TextStyle()).copyWith(
              fontSize: mono ? 12.5 : 13.5,
              fontWeight: FontWeight.w700,
              color: valueColor ?? AppColors.textPrimary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRecentMovementRow(SyncTransactionModel tx) {
    final isIngreso = tx.isIngreso;
    final isTraspaso = tx.isTraspaso;
    final isSent = tx.syncStatus == 'SINCRONIZADO';
    final isErr = tx.syncStatus == 'ERROR';

    final IconData dirIcon;
    final Color iconBg;
    final Color iconFg;
    final Color qtyColor;
    final String sign;

    if (isIngreso) {
      dirIcon = Icons.south_rounded;
      iconBg = AppColors.successLight;
      iconFg = AppColors.success;
      qtyColor = AppColors.success;
      sign = '+';
    } else if (isTraspaso) {
      dirIcon = Icons.swap_horiz_rounded;
      iconBg = AppColors.infoLight;
      iconFg = AppColors.info;
      qtyColor = AppColors.info;
      sign = '';
    } else {
      dirIcon = Icons.north_rounded;
      iconBg = AppColors.outflowLight;
      iconFg = AppColors.outflow;
      qtyColor = AppColors.outflow;
      sign = '-';
    }

    final cantFmt = formatStockNumber(tx.cantidad);
    final hora = _formatHora(tx.fechaLocal);

    final String contextLine;
    if (tx.centroCosto != null && tx.centroCosto!.trim().isNotEmpty) {
      contextLine = tx.observacion.trim().isNotEmpty &&
              !tx.observacion.toLowerCase().contains(tx.centroCosto!.toLowerCase())
          ? '${tx.centroCosto} · ${tx.observacion}'
          : tx.centroCosto!;
    } else if (tx.observacion.trim().isNotEmpty) {
      contextLine = tx.observacion.trim();
    } else if (isIngreso) {
      contextLine = tx.documentoReferencia != null && tx.documentoReferencia!.isNotEmpty
          ? 'Guía ${tx.documentoReferencia}'
          : 'Recepción en bodega';
    } else {
      contextLine = 'Consumo en terreno';
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        child: InkWell(
          onTap: () => _showMovementDetailSheet(tx),
          borderRadius: BorderRadius.circular(AppTheme.cardRadius),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppTheme.cardRadius),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: iconBg,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(dirIcon, color: iconFg, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              tx.insumoNombre,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '$sign$cantFmt ${tx.unidadMedida}',
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w800,
                              color: qtyColor,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        contextLine,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (hora.isNotEmpty)
                            Text(
                              hora,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textSecondary,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          if (tx.rutUsuario.isNotEmpty)
                            Text(
                              '· ${tx.rutUsuario}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.textMuted,
                              ),
                            ),
                          if (tx.diio != null && tx.diio!.isNotEmpty)
                            AgroStatusBadge(
                              label: 'DIIO ${DatabaseHelper.instance.formatDiioDisplay(tx.diio!)}',
                              tone: AgroBadgeTone.info,
                              icon: Icons.pets_outlined,
                              compact: true,
                            ),
                          AgroStatusBadge(
                            label: isSent
                                ? (isTraspaso ? 'Local' : 'Enviado')
                                : (isErr ? 'Error' : 'Pendiente'),
                            tone: isSent
                                ? AgroBadgeTone.optimal
                                : (isErr ? AgroBadgeTone.critical : AgroBadgeTone.warning),
                            compact: true,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                const Icon(Icons.chevron_right_rounded, color: AppColors.textMuted, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildKpiCard({
    required String title,
    required String subtitle,
    required String value,
    required Color valueColor,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return Material(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(AppTheme.cardRadius),
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppTheme.cardRadius),
            border: Border.all(color: AppColors.border, width: 1),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Icon(icon, size: 19, color: valueColor),
                  const Icon(Icons.chevron_right_rounded, size: 15, color: AppColors.textMuted),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                value,
                style: AppTheme.kpiNumberStyle.copyWith(color: valueColor, fontSize: 24),
              ),
              const SizedBox(height: 2),
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPrimaryActionCard({
    required String title,
    required String subtitle,
    required IconData icon,
    required Color bgColor,
    required VoidCallback onTap,
  }) {
    return Material(
      color: bgColor,
      borderRadius: BorderRadius.circular(AppTheme.cardRadius),
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        child: Container(
          constraints: const BoxConstraints(minHeight: 84),
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: Colors.white, size: 20),
              ),
              const SizedBox(height: 10),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  color: Colors.white.withValues(alpha: 0.88),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSecondaryActionButton({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return Material(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(AppTheme.cardRadius),
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        child: Container(
          constraints: const BoxConstraints(minHeight: AppTheme.minTouchHeight),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppTheme.cardRadius),
            border: Border.all(color: AppColors.border, width: 1),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 19, color: AppColors.primary),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
