import 'package:flutter/material.dart';
import '../../core/constants/app_colors.dart';
import '../../core/database/database_helper.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/agro_header.dart';
import '../../core/widgets/agro_ui_components.dart';
import '../../models/insumo_model.dart';
import '../../services/auth_service.dart';
import '../insumos/insumo_detail_screen.dart';
import '../retiros/quick_movement_sheet.dart';

class AlertasStockScreen extends StatefulWidget {
  const AlertasStockScreen({super.key});

  @override
  State<AlertasStockScreen> createState() => _AlertasStockScreenState();
}

class _AlertasStockScreenState extends State<AlertasStockScreen> {
  List<InsumoModel> _lowStockItems = [];
  String _selectedCat = 'Todas';

  @override
  void initState() {
    super.initState();
    _loadAlertas();
  }

  Future<void> _loadAlertas() async {
    final items = await DatabaseHelper.instance.getInsumosBajoStock();
    if (mounted) {
      setState(() => _lowStockItems = items);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rol = (AuthService.instance.currentUser?.rol ?? '').toUpperCase();
    final canReceive = rol == 'ADMINISTRADOR' || rol == 'ASISTENTE_BODEGA';

    final categories = <String>{'Todas', ..._lowStockItems.map((e) => e.categoria)}.toList();
    final filtered = _selectedCat == 'Todas'
        ? _lowStockItems
        : _lowStockItems.where((i) => i.categoria == _selectedCat).toList();

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            AgroHeader(
              title: 'Alertas de stock',
              subtitle: 'Insumos bajo el stock mínimo',
              onBack: () => Navigator.of(context).pop(),
            ),

            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: SizedBox(
                height: 40,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: categories.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (context, idx) {
                    final cat = categories[idx];
                    return AgroFilterChipPill(
                      label: cat == 'Todas' ? 'Todas (${_lowStockItems.length})' : cat,
                      selected: _selectedCat == cat,
                      onTap: () => setState(() => _selectedCat = cat),
                    );
                  },
                ),
              ),
            ),

            Expanded(
              child: RefreshIndicator(
                onRefresh: _loadAlertas,
                color: AppColors.primary,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                  children: [
                    if (filtered.isEmpty)
                      const AgroEmptyState(
                        icon: Icons.verified_rounded,
                        iconColor: AppColors.success,
                        iconBg: AppColors.successLight,
                        title: 'Sin alertas en esta categoría',
                        subtitle: 'Todos los insumos de esta categoría se encuentran sobre su nivel mínimo.',
                      )
                    else
                      ...filtered.map((item) => _buildAlertCard(item, canReceive)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openInsumoDetail(InsumoModel item) {
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => InsumoDetailScreen(insumo: item)))
        .then((_) => _loadAlertas());
  }

  Future<void> _reponerInsumo(InsumoModel item) async {
    final deficit = (item.stockMinimo - item.stockActual).clamp(5.0, 99999.0);
    final tx = await showQuickMovementSheet(
      context,
      initialMode: QuickMovementMode.entrada,
      preselectedInsumo: item,
      suggestedCantidad: (deficit + 10).ceilToDouble(),
    );
    if (tx != null && mounted) {
      showMovementSavedFeedback(context, tx);
      await _loadAlertas();
    }
  }

  Widget _buildAlertCard(InsumoModel item, bool canReceive) {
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
                width: 1.2,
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
                            style: AppTheme.itemTitleStyle.copyWith(fontSize: 15),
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
                              onPressed: () => _reponerInsumo(item),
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
}
