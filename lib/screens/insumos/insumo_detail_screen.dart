import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/constants/app_colors.dart';
import '../../core/database/database_helper.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/agro_header.dart';
import '../../core/widgets/agro_ui_components.dart';
import '../../core/widgets/movement_timeline_card.dart';
import '../../models/insumo_model.dart';
import '../../models/sync_transaction_model.dart';
import '../../services/auth_service.dart';
import '../../services/sync_service.dart';
import '../admin/admin_inventario_crud_screen.dart';
import '../retiros/quick_movement_sheet.dart';
import '../retiros/transferencia_bodega_sheet.dart';

/// Ficha detallada de un insumo con semáforo de stock, lote/FEFO,
/// período de resguardo de leche, acciones rápidas de terreno e historial del producto.
class InsumoDetailScreen extends StatefulWidget {
  final InsumoModel insumo;

  const InsumoDetailScreen({super.key, required this.insumo});

  @override
  State<InsumoDetailScreen> createState() => _InsumoDetailScreenState();
}

class _InsumoDetailScreenState extends State<InsumoDetailScreen> {
  late InsumoModel _insumo;
  List<SyncTransactionModel> _movimientos = [];

  @override
  void initState() {
    super.initState();
    _insumo = widget.insumo;
    _reload();
  }

  Future<void> _reload() async {
    final fresh = await DatabaseHelper.instance.getInsumoById(_insumo.id);
    final movs = await DatabaseHelper.instance.getMovimientosPorInsumo(_insumo.id);
    if (mounted) {
      setState(() {
        if (fresh != null) _insumo = fresh;
        _movimientos = movs;
      });
    }
  }

  Future<void> _abrirMovimiento(QuickMovementMode mode) async {
    HapticFeedback.selectionClick();
    final tx = await showQuickMovementSheet(
      context,
      initialMode: mode,
      preselectedInsumo: _insumo,
    );
    if (tx != null && mounted) {
      showMovementSavedFeedback(context, tx);
      await _reload();
    }
  }

  Future<void> _abrirTraspaso() async {
    HapticFeedback.selectionClick();
    final ok = await showTransferenciaBodegaSheet(context, preselectedInsumo: _insumo);
    if (ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Ubicación de bodega actualizada.'),
          backgroundColor: AppColors.emeraldDark,
        ),
      );
      await _reload();
    }
  }

  Future<void> _abrirEditarInsumo() async {
    HapticFeedback.selectionClick();
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AdminInventarioCrudScreen(initialEditInsumo: _insumo),
      ),
    );
    await _reload();
  }

  Future<void> _abrirAjustarStock() async {
    HapticFeedback.selectionClick();
    double nuevoStock = _insumo.stockActual;
    final ctrl = TextEditingController(text: formatStockNumber(_insumo.stockActual));
    String motivo = 'Conteo físico de inventario';

    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: AppColors.card,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(AppTheme.sheetRadius)),
        ),
        builder: (ctx) {
          return StatefulBuilder(
            builder: (ctx, setModalState) {
              final diff = nuevoStock - _insumo.stockActual;
              final diffStr = diff >= 0 ? '+${formatStockNumber(diff)}' : formatStockNumber(diff);

              return Padding(
                padding: EdgeInsets.only(
                  left: 16,
                  right: 16,
                  top: 16,
                  bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Ajustar stock: ${_insumo.nombre}',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${_insumo.codigo} · ${_insumo.bodega}',
                      style: AppTheme.metadataStyle,
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        SizedBox(
                          width: 54,
                          height: 54,
                          child: OutlinedButton(
                            onPressed: () {
                              HapticFeedback.selectionClick();
                              final n = (nuevoStock - 5).clamp(0.0, 999999.0);
                              setModalState(() {
                                nuevoStock = n;
                                ctrl.text = formatStockNumber(n);
                              });
                            },
                            style: OutlinedButton.styleFrom(padding: EdgeInsets.zero),
                            child: const Icon(Icons.remove_rounded),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: ctrl,
                            textAlign: TextAlign.center,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            style: const TextStyle(
                              fontSize: 28,
                              fontWeight: FontWeight.w800,
                              color: AppColors.textPrimary,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                            decoration: InputDecoration(suffixText: ' ${_insumo.unidadMedida}'),
                            onChanged: (v) {
                              final p = double.tryParse(v.replaceAll(',', '.'));
                              if (p != null && p >= 0) setModalState(() => nuevoStock = p);
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        SizedBox(
                          width: 54,
                          height: 54,
                          child: OutlinedButton(
                            onPressed: () {
                              HapticFeedback.selectionClick();
                              final n = (nuevoStock + 5).clamp(0.0, 999999.0);
                              setModalState(() {
                                nuevoStock = n;
                                ctrl.text = formatStockNumber(n);
                              });
                            },
                            style: OutlinedButton.styleFrom(padding: EdgeInsets.zero),
                            child: const Icon(Icons.add_rounded),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.oliveLight,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.successBorder),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Flexible(
                            child: Text(
                              'Había: ${formatStockNumber(_insumo.stockActual)}',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              'Dif: $diffStr',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.primary),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              'Quedarán: ${formatStockNumber(nuevoStock)}',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w800),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      value: motivo,
                      decoration: const InputDecoration(labelText: 'Motivo de ajuste'),
                      items: const [
                        'Conteo físico de inventario',
                        'Merma o envase dañado',
                        'Corrección de guía de ingreso',
                        'Ajuste administrativo Moncopulli',
                      ].map((m) => DropdownMenuItem(value: m, child: Text(m))).toList(),
                      onChanged: (v) {
                        if (v != null) setModalState(() => motivo = v);
                      },
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      onPressed: () async {
                        final user = AuthService.instance.currentUser;
                        await DatabaseHelper.instance.ajustarStockDirectoLocal(
                          insumoId: _insumo.id,
                          nuevoStock: nuevoStock,
                          motivo: motivo,
                          usuarioNombre: user?.nombre ?? 'Administrador',
                          rutUsuario: user?.rut ?? '15.111.222-3',
                          encolarSync: true,
                        );
                        HapticFeedback.heavyImpact();
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        await SyncService.instance.sincronizarColaPendiente();
                        await _reload();
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'Stock ajustado a ${formatStockNumber(nuevoStock)} ${_insumo.unidadMedida}.',
                              ),
                              backgroundColor: AppColors.emeraldDark,
                            ),
                          );
                        }
                      },
                      child: const Text('Confirmar ajuste'),
                    ),
                  ],
                ),
              );
            },
          );
        },
      );
    } finally {
      ctrl.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final rol = (AuthService.instance.currentUser?.rol ?? '').toUpperCase();
    final isAdmin = rol == 'ADMINISTRADOR';
    final canReceive = isAdmin || rol == 'ASISTENTE_BODEGA';

    final stockTone = _insumo.stockStatus == StockStatusLevel.critical
        ? AgroBadgeTone.critical
        : (_insumo.stockStatus == StockStatusLevel.warning
            ? AgroBadgeTone.warning
            : AgroBadgeTone.optimal);

    final barColor = _insumo.stockStatus == StockStatusLevel.critical
        ? AppColors.errorBar
        : (_insumo.stockStatus == StockStatusLevel.warning
            ? AppColors.warningAccent
            : AppColors.emerald);

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            AgroHeader(
              title: 'Ficha en bodega',
              subtitle: '${_insumo.codigo} · ${formatBodegaShort(_insumo.bodega)}',
              onBack: () => Navigator.of(context).pop(),
              trailingActions: [
                if (isAdmin)
                  IconButton(
                    tooltip: 'Editar insumo',
                    onPressed: _abrirEditarInsumo,
                    icon: const Icon(Icons.edit_outlined, color: AppColors.primary),
                  ),
              ],
            ),

            Expanded(
              child: RefreshIndicator(
                onRefresh: _reload,
                color: AppColors.primary,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
                  children: [
                    // Tarjeta Hero del Producto y Nivel de Stock
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: AppColors.card,
                        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              AgroCategoryIcon(categoria: _insumo.categoria, size: 54),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _insumo.nombre,
                                      style: const TextStyle(
                                        fontSize: 19,
                                        fontWeight: FontWeight.w800,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 6,
                                      children: [
                                        AgroStatusBadge(
                                          label: _insumo.stockStatusLabel,
                                          tone: stockTone,
                                        ),
                                        if (_insumo.requiresDiio)
                                          const AgroStatusBadge(
                                            label: 'Exige DIIO SAG',
                                            tone: AgroBadgeTone.info,
                                            icon: Icons.pets_outlined,
                                          ),
                                        if (_insumo.tieneAlertaVencimiento)
                                          AgroStatusBadge(
                                            label: _insumo.expiryBadgeLabel,
                                            tone: _insumo.estaVencido
                                                ? AgroBadgeTone.critical
                                                : AgroBadgeTone.warning,
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),

                          // Panel numérico de existencias
                          Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: AppColors.background,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: Column(
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Text(
                                          'Stock disponible',
                                          style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                                        ),
                                        Text(
                                          '${formatStockNumber(_insumo.stockActual)} ${_insumo.unidadMedida}',
                                          style: AppTheme.kpiNumberStyle.copyWith(color: barColor),
                                        ),
                                      ],
                                    ),
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.end,
                                      children: [
                                        const Text(
                                          'Stock mínimo',
                                          style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                                        ),
                                        Text(
                                          '${formatStockNumber(_insumo.stockMinimo)} ${_insumo.unidadMedida}',
                                          style: const TextStyle(
                                            fontSize: 17,
                                            fontWeight: FontWeight.w700,
                                            color: AppColors.textPrimary,
                                            fontFeatures: [FontFeature.tabularFigures()],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(4),
                                  child: LinearProgressIndicator(
                                    value: _insumo.nivelStockRatio,
                                    minHeight: 8,
                                    backgroundColor: AppColors.border,
                                    valueColor: AlwaysStoppedAnimation<Color>(barColor),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (_insumo.descripcion.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Text(
                              _insumo.descripcion,
                              style: const TextStyle(
                                fontSize: 13.5,
                                color: AppColors.textSecondary,
                                height: 1.4,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Especificaciones técnicas, FEFO y Resguardo de Leche
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: AppColors.card,
                        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Column(
                        children: [
                          _specRow(Icons.warehouse_outlined, 'Bodega asignada', _insumo.bodega),
                          const Divider(height: 20),
                          _specRow(Icons.category_outlined, 'Categoría', _insumo.categoria),
                          if (_insumo.presentacion != null && _insumo.presentacion!.isNotEmpty) ...[
                            const Divider(height: 20),
                            _specRow(Icons.inventory_2_outlined, 'Presentación', _insumo.presentacion!),
                          ],
                          const Divider(height: 20),
                          _specRow(Icons.qr_code_outlined, 'Código SKU', _insumo.codigo),
                          const Divider(height: 20),
                          _specRow(Icons.tag_rounded, 'Lote activo (FEFO)', _insumo.lote ?? 'Sin lote asignado'),
                          const Divider(height: 20),
                          _specRow(
                            Icons.event_outlined,
                            'Vencimiento',
                            _insumo.fechaVencimientoFormatted != null
                                ? '${_insumo.fechaVencimientoFormatted} (${_insumo.expiryBadgeLabel})'
                                : 'No aplica',
                            highlightColor: _insumo.estaVencido
                                ? AppColors.error
                                : (_insumo.proximoAVencer ? AppColors.warning : null),
                          ),
                          const Divider(height: 20),
                          _specRow(
                            Icons.payments_outlined,
                            'Precio referencia',
                            _insumo.precioReferencia > 0
                                ? '${formatClp(_insumo.precioReferencia)} / ${_insumo.unidadMedida}'
                                : 'Sin precio registrado',
                          ),
                          if (_insumo.diasResguardoLeche > 0) ...[
                            const Divider(height: 20),
                            _specRow(
                              Icons.medical_information_outlined,
                              'Resguardo de leche',
                              '${_insumo.diasResguardoLeche} días tras aplicación',
                              highlightColor: AppColors.error,
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Acciones rápidas en zona cómoda
                    Row(
                      children: [
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: () => _abrirMovimiento(QuickMovementMode.salida),
                            style: ElevatedButton.styleFrom(backgroundColor: AppColors.outflow),
                            icon: const Icon(Icons.north_rounded, size: 20),
                            label: const Text('Registrar salida'),
                          ),
                        ),
                        if (canReceive) ...[
                          const SizedBox(width: 10),
                          Expanded(
                            child: ElevatedButton.icon(
                              onPressed: () => _abrirMovimiento(QuickMovementMode.entrada),
                              style: ElevatedButton.styleFrom(backgroundColor: AppColors.emeraldDark),
                              icon: const Icon(Icons.south_rounded, size: 20),
                              label: const Text('Reponer stock'),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (isAdmin) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _abrirAjustarStock,
                              icon: const Icon(Icons.tune_rounded, size: 19),
                              label: const Text('Ajustar stock'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _abrirEditarInsumo,
                              icon: const Icon(Icons.edit_outlined, size: 19),
                              label: const Text('Editar insumo'),
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (canReceive) ...[
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: _abrirTraspaso,
                        icon: const Icon(Icons.swap_horiz_rounded, size: 20),
                        label: const Text('Traspasar bodega'),
                      ),
                    ],

                    const SizedBox(height: 20),
                    const Text('Últimos movimientos de este insumo', style: AppTheme.sectionLabelStyle),
                    const SizedBox(height: 10),
                    if (_movimientos.isEmpty)
                      const AgroEmptyState(
                        icon: Icons.history_rounded,
                        title: 'Sin movimientos registrados',
                        subtitle: 'Cuando registres salidas, entradas o traspasos de este insumo aparecerán aquí.',
                      )
                    else
                      ..._movimientos.take(5).map((tx) => MovementTimelineCard(tx: tx)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _specRow(IconData icon, String label, String value, {Color? highlightColor}) {
    return Row(
      children: [
        Icon(icon, size: 20, color: highlightColor ?? AppColors.textSecondary),
        const SizedBox(width: 10),
        Text(label, style: const TextStyle(fontSize: 13.5, color: AppColors.textSecondary)),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: highlightColor ?? AppColors.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}
