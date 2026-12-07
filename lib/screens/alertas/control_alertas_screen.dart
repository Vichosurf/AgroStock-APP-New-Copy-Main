import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/constants/app_colors.dart';
import '../../core/database/database_helper.dart';
import '../../core/state/agro_data_bus.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/agro_header.dart';
import '../../core/widgets/agro_ui_components.dart';
import '../../models/insumo_model.dart';
import '../../models/sync_transaction_model.dart';
import '../../services/auth_service.dart';
import '../../services/sync_service.dart';
import '../insumos/insumo_detail_screen.dart';
import '../retiros/quick_movement_sheet.dart';

/// Hub unificado de Control y Envíos (2 tabs):
/// - Envíos (N): Cola local (SQLite), resumen pendientes/errores, Sincronizar, Reintentar/Descartar.
/// - Alertas (N): Stock bajo mínimo (con botón Reponer RBAC) + alertas FEFO (Por vencer / Vencido · Retirar de uso).
/// Mantiene compatibilidad con AgroDataBus.instance.controlTabSegment (0/1 -> Alertas, 2 -> Envíos).
class ControlAlertasScreen extends StatefulWidget {
  final VoidCallback? onSynced;

  const ControlAlertasScreen({super.key, this.onSynced});

  @override
  State<ControlAlertasScreen> createState() => _ControlAlertasScreenState();
}

class _ControlAlertasScreenState extends State<ControlAlertasScreen> {
  // true => Tab Envíos (controlTabSegment == 2), false => Tab Alertas (controlTabSegment == 0/1)
  bool _showEnvios = false;
  List<InsumoModel> _lowStock = [];
  List<InsumoModel> _fefoAlerts = [];
  List<SyncTransactionModel> _syncEvents = [];
  bool _isSyncing = false;
  bool _isOnline = true;
  StreamSubscription<List<ConnectivityResult>>? _connSub;

  @override
  void initState() {
    super.initState();
    _showEnvios = AgroDataBus.instance.controlTabSegment.value == 2;
    AgroDataBus.instance.version.addListener(_loadAll);
    AgroDataBus.instance.controlTabSegment.addListener(_onExternalSegmentChange);
    _checkConnectivity();
    _connSub = Connectivity().onConnectivityChanged.listen((results) {
      if (mounted) {
        setState(() => _isOnline = results.any((r) => r != ConnectivityResult.none));
      }
    });
    _loadAll();
  }

  @override
  void dispose() {
    AgroDataBus.instance.version.removeListener(_loadAll);
    AgroDataBus.instance.controlTabSegment.removeListener(_onExternalSegmentChange);
    _connSub?.cancel();
    super.dispose();
  }

  void _onExternalSegmentChange() {
    final targetEnvios = AgroDataBus.instance.controlTabSegment.value == 2;
    if (mounted && targetEnvios != _showEnvios) {
      setState(() => _showEnvios = targetEnvios);
    }
  }

  Future<void> _checkConnectivity() async {
    try {
      final res = await Connectivity().checkConnectivity();
      if (mounted) {
        setState(() => _isOnline = res.any((r) => r != ConnectivityResult.none));
      }
    } catch (_) {}
  }

  Future<void> _loadAll() async {
    final low = await DatabaseHelper.instance.getInsumosBajoStock();
    final fefoAlerts = await DatabaseHelper.instance.getInsumosConAlertaVencimiento();
    final events = await DatabaseHelper.instance.getHistorialMovimientos();
    if (mounted) {
      setState(() {
        _lowStock = low;
        _fefoAlerts = fefoAlerts;
        _syncEvents = events;
      });
    }
  }

  Future<void> _sincronizarAhora() async {
    if (_isSyncing) return;
    HapticFeedback.mediumImpact();
    setState(() => _isSyncing = true);

    final result = await SyncService.instance.sincronizarColaPendiente();
    await SyncService.instance.sincronizarCatalogoDesdeApi();
    await SyncService.instance.sincronizarAnimalesDesdeApi();
    await _loadAll();
    widget.onSynced?.call();

    if (mounted) {
      setState(() => _isSyncing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(result.mensaje),
          backgroundColor: result.success ? AppColors.emeraldDark : AppColors.textPrimary,
        ),
      );
    }
  }

  Future<void> _abrirReposicionRapida(InsumoModel item) async {
    final deficit = (item.stockMinimo - item.stockActual).clamp(5.0, 99999.0);
    final suggested = (deficit + 10).ceilToDouble();
    final tx = await showQuickMovementSheet(
      context,
      initialMode: QuickMovementMode.entrada,
      preselectedInsumo: item,
      suggestedCantidad: suggested,
    );
    if (tx != null && mounted) {
      showMovementSavedFeedback(context, tx);
      await _loadAll();
    }
  }

  void _openInsumoDetail(InsumoModel item) {
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => InsumoDetailScreen(insumo: item)))
        .then((_) => _loadAll());
  }

  String _formatHora(String iso) {
    try {
      final dt = DateTime.parse(iso).toLocal();
      return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    } catch (_) {
      return '';
    }
  }

  void _selectTab({required bool envios}) {
    HapticFeedback.selectionClick();
    setState(() => _showEnvios = envios);
    AgroDataBus.instance.controlTabSegment.value = envios ? 2 : 0;
  }

  @override
  Widget build(BuildContext context) {
    final user = AuthService.instance.currentUser;
    final rol = (user?.rol ?? '').toUpperCase();
    final canReceive = rol == 'ADMINISTRADOR' || rol == 'ASISTENTE_BODEGA';

    final pendingSyncCount = _syncEvents.where((e) => e.syncStatus != 'SINCRONIZADO').length;
    final alertIds = <String>{
      ..._lowStock.map((e) => e.id),
      ..._fefoAlerts.map((e) => e.id),
    };
    final alertsCount = alertIds.length;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            AgroHeader(
              title: 'Control y Envíos',
              subtitle: 'Cola SQLite, stock mínimo y vencimientos FEFO',
              onBack: Navigator.of(context).canPop() ? () => Navigator.of(context).pop() : null,
              onSyncPillTap: () => _selectTab(envios: true),
            ),

            // 2 Tabs con conteo en vivo: Envíos (N) y Alertas (N)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: AppColors.surfaceSubtle,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(
                  children: [
                    _buildTwoTabButton(
                      selected: _showEnvios,
                      label: 'Envíos ($pendingSyncCount)',
                      icon: Icons.cloud_upload_outlined,
                      onTap: () => _selectTab(envios: true),
                    ),
                    _buildTwoTabButton(
                      selected: !_showEnvios,
                      label: 'Alertas ($alertsCount)',
                      icon: Icons.warning_amber_rounded,
                      onTap: () => _selectTab(envios: false),
                    ),
                  ],
                ),
              ),
            ),

            Expanded(
              child: RefreshIndicator(
                onRefresh: _loadAll,
                color: AppColors.primary,
                child: _showEnvios ? _buildSyncQueueList() : _buildUnifiedAlertsList(canReceive),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTwoTabButton({
    required bool selected,
    required String label,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          constraints: const BoxConstraints(minHeight: AppTheme.minTouchHeight),
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
          decoration: BoxDecoration(
            color: selected ? AppColors.primary : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 17,
                color: selected ? Colors.white : AppColors.olive,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: selected ? Colors.white : AppColors.olive,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ===================== TAB 1: ENVÍOS (COLA LOCAL SQLITE) =====================
  Widget _buildSyncQueueList() {
    final pendientesCount = _syncEvents.where((e) => e.syncStatus == 'PENDIENTE').length;
    final erroresCount = _syncEvents.where((e) => e.syncStatus == 'ERROR').length;
    final enviadosCount = _syncEvents.where((e) => e.syncStatus == 'SINCRONIZADO').length;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
      children: [
        // Tarjeta Cola local (SQLite)
        Container(
          padding: const EdgeInsets.all(AppTheme.cardPadding),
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
                      'Cola local (SQLite)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.itemTitleStyle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  AgroStatusBadge(
                    label: _isOnline ? 'En línea' : 'Modo Offline',
                    tone: _isOnline ? AgroBadgeTone.optimal : AgroBadgeTone.warning,
                    icon: _isOnline ? Icons.wifi_rounded : Icons.wifi_off_rounded,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  _buildMiniSyncCounter('Pendientes', pendientesCount, AppColors.warning),
                  const SizedBox(width: 8),
                  _buildMiniSyncCounter('Errores', erroresCount, AppColors.error),
                  const SizedBox(width: 8),
                  _buildMiniSyncCounter('Enviados', enviadosCount, AppColors.success),
                ],
              ),
              const SizedBox(height: 14),
              ElevatedButton.icon(
                onPressed: _isSyncing ? null : _sincronizarAhora,
                icon: _isSyncing
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                      )
                    : const Icon(Icons.sync_rounded, size: 20),
                label: Text(_isSyncing ? 'Sincronizando...' : 'Sincronizar'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        if (_syncEvents.isEmpty)
          const AgroEmptyState(
            icon: Icons.cloud_done_outlined,
            iconColor: AppColors.success,
            iconBg: AppColors.successLight,
            title: 'Cola de envíos al día',
            subtitle:
                'Todos los movimientos registrados en terreno se encolan aquí automáticamente con respaldo idempotente UUID.',
          )
        else
          ..._syncEvents.map((tx) {
            final isSent = tx.syncStatus == 'SINCRONIZADO';
            final isErr = tx.syncStatus == 'ERROR';
            final sign = tx.isIngreso ? '+' : (tx.isTraspaso ? '' : '-');
            final hora = _formatHora(tx.fechaLocal);

            final String sub;
            if (isSent) {
              sub = tx.isTraspaso
                  ? 'Traspaso interno registrado $hora · ID ${tx.shortUuid}'
                  : 'Confirmado por servidor $hora · ID ${tx.shortUuid}';
            } else if (isErr) {
              sub = '${tx.errorMensaje ?? "Tiempo de espera agotado"} · intento ${tx.intentos}/5';
            } else {
              sub = 'En cola segura SQLite · ID ${tx.shortUuid}';
            }

            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.card,
                borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                border: Border.all(color: isErr ? AppColors.errorBorder : AppColors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          '${tx.insumoNombre} · $sign${formatStockNumber(tx.cantidad)} ${tx.unidadMedida}',
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      AgroStatusBadge(
                        label: isSent ? 'Enviado' : (isErr ? 'Error' : 'Pendiente'),
                        tone: isSent
                            ? AgroBadgeTone.optimal
                            : (isErr ? AgroBadgeTone.critical : AgroBadgeTone.warning),
                        compact: true,
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(sub, style: AppTheme.metadataStyle),
                  if (isErr) ...[
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () async {
                              await DatabaseHelper.instance.reintentarTransaccionError(tx.clientUuid);
                              await _sincronizarAhora();
                            },
                            icon: const Icon(Icons.refresh_rounded, size: 17),
                            label: const Text('Reintentar', style: TextStyle(fontSize: 13)),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () async {
                              final confirmed = await showDialog<bool>(
                                context: context,
                                builder: (dCtx) => AlertDialog(
                                  title: const Text('¿Descartar operación con error?'),
                                  content: const Text(
                                    'Esta acción eliminará el movimiento fallido de la cola local y no podrá recuperarse.',
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.of(dCtx).pop(false),
                                      child: const Text('Cancelar'),
                                    ),
                                    ElevatedButton(
                                      onPressed: () => Navigator.of(dCtx).pop(true),
                                      style: ElevatedButton.styleFrom(backgroundColor: AppColors.error),
                                      child: const Text('Descartar'),
                                    ),
                                  ],
                                ),
                              );
                              if (confirmed != true) return;
                              await DatabaseHelper.instance.descartarTransaccionError(tx.clientUuid);
                              await _loadAll();
                              widget.onSynced?.call();
                            },
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.error,
                              side: const BorderSide(color: AppColors.errorBorder),
                            ),
                            icon: const Icon(Icons.delete_outline_rounded, size: 17),
                            label: const Text('Descartar', style: TextStyle(fontSize: 13)),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            );
          }),
      ],
    );
  }

  Widget _buildMiniSyncCounter(String label, int count, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        decoration: BoxDecoration(
          color: AppColors.background,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          children: [
            Text(
              '$count',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: color,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11.5,
                color: AppColors.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ===================== TAB 2: ALERTAS UNIFICADAS (STOCK BAJO + FEFO) =====================
  Widget _buildUnifiedAlertsList(bool canReceive) {
    if (_lowStock.isEmpty && _fefoAlerts.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(AppTheme.screenPadding),
        children: const [
          AgroEmptyState(
            icon: Icons.verified_rounded,
            iconColor: AppColors.success,
            iconBg: AppColors.successLight,
            title: 'Sin alertas activas',
            subtitle:
                'Todos los insumos están sobre su stock mínimo y no hay lotes vencidos o próximos a vencer.',
          ),
        ],
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        if (_lowStock.isNotEmpty) ...[
          _buildSectionHeader(
            title: 'Insumos bajo mínimo',
            count: _lowStock.length,
            tone: AgroBadgeTone.critical,
          ),
          const SizedBox(height: 8),
          ..._lowStock.map((item) => _buildLowStockCard(item, canReceive)),
          const SizedBox(height: 8),
        ],
        if (_fefoAlerts.isNotEmpty) ...[
          _buildSectionHeader(
            title: 'Alertas FEFO de vencimiento',
            count: _fefoAlerts.length,
            tone: _fefoAlerts.any((i) => i.estaVencido)
                ? AgroBadgeTone.critical
                : AgroBadgeTone.warning,
          ),
          const SizedBox(height: 8),
          ..._fefoAlerts.map(_buildFefoAlertCard),
        ],
      ],
    );
  }

  Widget _buildSectionHeader({
    required String title,
    required int count,
    required AgroBadgeTone tone,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(title.toUpperCase(), style: AppTheme.sectionLabelStyle),
        AgroStatusBadge(label: '$count', tone: tone, compact: true),
      ],
    );
  }

  Widget _buildLowStockCard(InsumoModel item, bool canReceive) {
    final isCritical = item.stockStatus == StockStatusLevel.critical;
    final deficit = (item.stockMinimo - item.stockActual).clamp(0.0, 999999.0);
    final rawCoverage = item.stockMinimo > 0
        ? (item.stockActual / item.stockMinimo) * 100
        : (item.stockActual > 0 ? 100.0 : 0.0);
    final coveragePct = rawCoverage.clamp(0.0, 100.0).round();
    final progressValue = item.stockMinimo <= 0
        ? 0.0
        : (item.stockActual <= 0 ? 0.0 : (item.stockActual / item.stockMinimo).clamp(0.03, 1.0));
    final barColor = isCritical ? AppColors.errorBar : AppColors.warningAccent;
    final costoReposicion = item.precioReferencia > 0 && deficit > 0
        ? deficit * item.precioReferencia
        : 0.0;

    final metaBadges = <Widget>[
      if (item.presentacion != null && item.presentacion!.trim().isNotEmpty)
        AgroStatusBadge(
          label: item.presentacion!.trim(),
          tone: AgroBadgeTone.neutral,
          icon: Icons.inventory_2_outlined,
          compact: true,
        ),
      if (item.lote != null && item.lote!.trim().isNotEmpty)
        AgroStatusBadge(
          label: 'Lote ${item.lote!.trim()}',
          tone: AgroBadgeTone.neutral,
          icon: Icons.qr_code_2_rounded,
          compact: true,
        ),
      if (item.fechaVencimientoFormatted != null)
        AgroStatusBadge(
          label: (item.estaVencido || item.proximoAVencer)
              ? item.expiryBadgeLabel
              : 'Vence ${item.fechaVencimientoFormatted}',
          tone: item.estaVencido
              ? AgroBadgeTone.critical
              : (item.proximoAVencer ? AgroBadgeTone.warning : AgroBadgeTone.neutral),
          icon: Icons.event_outlined,
          compact: true,
        ),
      if (item.requiresDiio)
        const AgroStatusBadge(
          label: 'Requiere DIIO',
          tone: AgroBadgeTone.info,
          icon: Icons.pets_outlined,
          compact: true,
        ),
      if (item.diasResguardoLeche > 0)
        AgroStatusBadge(
          label: 'Resguardo ${item.diasResguardoLeche}d leche',
          tone: AgroBadgeTone.warning,
          icon: Icons.medical_services_outlined,
          compact: true,
        ),
      if (costoReposicion > 0)
        AgroStatusBadge(
          label: 'Reposición est.: ${formatClp(costoReposicion)}',
          tone: AgroBadgeTone.info,
          icon: Icons.payments_outlined,
          compact: true,
        ),
    ];

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        child: InkWell(
          onTap: () => _openInsumoDetail(item),
          borderRadius: BorderRadius.circular(AppTheme.cardRadius),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppTheme.cardRadius),
              border: Border.all(
                color: isCritical ? AppColors.errorBorder : AppColors.warningBorder,
                width: 1.15,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Encabezado: Ícono, Nombre, SKU monospace, Categoría y Bodega física + Semáforo
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AgroCategoryIcon(categoria: item.categoria, size: 42),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.nombre,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Wrap(
                            spacing: 6,
                            runSpacing: 2,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: AppColors.surfaceSubtle,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  item.codigo,
                                  style: AppTheme.monoStyle.copyWith(
                                    fontSize: 11.5,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                              ),
                              Text(
                                item.categoria,
                                style: AppTheme.metadataStyle.copyWith(fontWeight: FontWeight.w600),
                              ),
                            ],
                          ),
                          const SizedBox(height: 3),
                          Row(
                            children: [
                              const Icon(
                                Icons.warehouse_outlined,
                                size: 13.5,
                                color: AppColors.textSecondary,
                              ),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  item.bodega,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTheme.metadataStyle,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    AgroStatusBadge(
                      label: item.stockStatusLabel,
                      tone: isCritical ? AgroBadgeTone.critical : AgroBadgeTone.warning,
                      compact: true,
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Barra de progreso con porcentaje exacto de cobertura
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Cobertura de stock',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        '$coveragePct% del mínimo',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: isCritical ? AppColors.error : AppColors.warning,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: progressValue,
                    minHeight: 7,
                    backgroundColor: AppColors.surfaceSubtle,
                    valueColor: AlwaysStoppedAnimation<Color>(barColor),
                  ),
                ),

                if (metaBadges.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: metaBadges,
                  ),
                ],
                const SizedBox(height: 12),

                // Disponible vs. Mínimo + Déficit exacto a la izquierda, acciones en lateral derecho
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Disponible: ${formatStockNumber(item.stockActual)} ${item.unidadMedida}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Mínimo: ${formatStockNumber(item.stockMinimo)} ${item.unidadMedida}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                              color: AppColors.textSecondary,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            deficit > 0
                                ? 'Faltan ${formatStockNumber(deficit)} ${item.unidadMedida}'
                                : 'En límite mínimo',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: isCritical ? AppColors.error : AppColors.warning,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (canReceive) ...[
                          SizedBox(
                            height: 38,
                            child: ElevatedButton.icon(
                              onPressed: () => _abrirReposicionRapida(item),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.emeraldDark,
                                minimumSize: const Size(0, 38),
                                padding: const EdgeInsets.symmetric(horizontal: 12),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                textStyle: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              icon: const Icon(Icons.add_rounded, size: 16),
                              label: const Text('Reponer'),
                            ),
                          ),
                          const SizedBox(height: 6),
                        ],
                        SizedBox(
                          height: 36,
                          child: OutlinedButton(
                            onPressed: () => _openInsumoDetail(item),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.primary,
                              side: const BorderSide(color: AppColors.border),
                              minimumSize: const Size(0, 36),
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                              textStyle: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text('Ver ficha'),
                                SizedBox(width: 2),
                                Icon(Icons.chevron_right_rounded, size: 16),
                              ],
                            ),
                          ),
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

  Widget _buildFefoAlertCard(InsumoModel item) {
    final expired = item.estaVencido;
    final badgeLabel = expired ? 'Vencido · Retirar de uso' : 'Por vencer';
    final tone = expired ? AgroBadgeTone.critical : AgroBadgeTone.warning;
    final borderColor = expired ? AppColors.errorBorder : AppColors.warningBorder;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        child: InkWell(
          onTap: () => _openInsumoDetail(item),
          borderRadius: BorderRadius.circular(AppTheme.cardRadius),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppTheme.cardRadius),
              border: Border.all(color: borderColor, width: 1.1),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                AgroCategoryIcon(categoria: item.categoria, size: 42),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.nombre,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'Lote ${item.lote ?? "S/N"} · ${item.expiryBadgeLabel} (${item.fechaVencimientoFormatted ?? "—"})',
                        style: AppTheme.metadataStyle,
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          AgroStatusBadge(
                            label: badgeLabel,
                            tone: tone,
                            compact: true,
                          ),
                          Text(
                            '${formatBodegaShort(item.bodega)} · ${formatStockNumber(item.stockActual)} ${item.unidadMedida}',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textSecondary,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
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
}
