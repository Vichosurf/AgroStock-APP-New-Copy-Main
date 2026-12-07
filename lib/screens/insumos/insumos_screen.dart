import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/constants/app_colors.dart';
import '../../core/database/database_helper.dart';
import '../../core/state/agro_data_bus.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/agro_ui_components.dart';
import '../../core/widgets/quick_sku_scanner_sheet.dart';
import '../../models/insumo_model.dart';
import '../../services/auth_service.dart';
import '../../services/sync_service.dart';
import '../admin/admin_inventario_crud_screen.dart';
import '../retiros/quick_movement_sheet.dart';
import 'insumo_detail_screen.dart';

/// Pantalla 6: Stock en Bodega (Consultar Stock + Conteo Manual RBAC).
class InsumosScreen extends StatefulWidget {
  final VoidCallback? onOpenSyncTab;
  final String? initialFilter; // 'Todos' | 'Bajo mínimo' | 'Con DIIO'
  final int filterVersion;
  final void Function(InsumoModel insumo)? onRegistrarSalida;

  const InsumosScreen({
    super.key,
    this.onOpenSyncTab,
    this.initialFilter,
    this.filterVersion = 0,
    this.onRegistrarSalida,
  });

  @override
  State<InsumosScreen> createState() => _InsumosScreenState();
}

class _InsumosScreenState extends State<InsumosScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _conteoStockCtrl = TextEditingController();
  final TextEditingController _conteoMotivoCtrl = TextEditingController();

  List<InsumoModel> _allInsumos = [];
  List<InsumoModel> _filteredInsumos = [];
  String _searchQuery = '';
  String _selectedPill = 'Todos'; // 'Todos' | 'Bajo mínimo' | 'Con DIIO'
  bool _isSyncingRemote = false;

  InsumoModel? _conteoInsumo;
  bool _isSavingConteo = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    if (widget.initialFilter != null && widget.initialFilter!.isNotEmpty) {
      _selectedPill = widget.initialFilter!;
    }
    AgroDataBus.instance.version.addListener(_loadLocalInsumos);
    AgroDataBus.instance.selectedBodega.addListener(_applyFilters);
    _loadInsumos(syncRemote: true);
  }

  @override
  void didUpdateWidget(covariant InsumosScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.filterVersion != oldWidget.filterVersion &&
        widget.initialFilter != null &&
        widget.initialFilter!.isNotEmpty) {
      setState(() {
        _selectedPill = widget.initialFilter!;
        _tabController.animateTo(0);
      });
      _applyFilters();
    }
  }

  @override
  void dispose() {
    AgroDataBus.instance.version.removeListener(_loadLocalInsumos);
    AgroDataBus.instance.selectedBodega.removeListener(_applyFilters);
    _tabController.dispose();
    _searchCtrl.dispose();
    _conteoStockCtrl.dispose();
    _conteoMotivoCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadLocalInsumos() async {
    final list = await DatabaseHelper.instance.getAllInsumos();
    if (!mounted) return;
    setState(() {
      _allInsumos = list;
      if (_conteoInsumo != null) {
        _conteoInsumo = list.firstWhere(
          (i) => i.id == _conteoInsumo!.id,
          orElse: () => list.isNotEmpty ? list.first : _conteoInsumo!,
        );
      } else if (list.isNotEmpty) {
        _conteoInsumo = list.first;
        _conteoStockCtrl.text = formatStockNumber(list.first.stockActual);
      }
    });
    _applyFilters();
  }

  Future<void> _loadInsumos({bool syncRemote = false}) async {
    await _loadLocalInsumos();
    if (syncRemote) {
      if (mounted) setState(() => _isSyncingRemote = true);
      await SyncService.instance.sincronizarCatalogoDesdeApi();
      await _loadLocalInsumos();
      if (mounted) setState(() => _isSyncingRemote = false);
    }
  }

  List<InsumoModel> get _bodegaScoped {
    final activeBodega = AgroDataBus.instance.selectedBodega.value;
    if (activeBodega == 'Todas') return _allInsumos;
    return _allInsumos.where((i) => i.bodega == activeBodega).toList();
  }

  void _applyFilters() {
    if (!mounted) return;
    final scoped = _bodegaScoped;
    setState(() {
      _filteredInsumos = scoped.where((item) {
        if (_selectedPill == 'Bajo mínimo' && !item.bajoStock) return false;
        if (_selectedPill == 'Con DIIO' && !item.requiresDiio) return false;
        if (_searchQuery.trim().isNotEmpty) {
          final q = _searchQuery.trim().toLowerCase();
          return item.nombre.toLowerCase().contains(q) ||
              item.codigo.toLowerCase().contains(q) ||
              item.categoria.toLowerCase().contains(q) ||
              (item.lote?.toLowerCase().contains(q) ?? false);
        }
        return true;
      }).toList();
    });
  }

  Future<void> _registrarSalidaRapida(InsumoModel item) async {
    if (widget.onRegistrarSalida != null) {
      widget.onRegistrarSalida!(item);
      return;
    }
    final tx = await showQuickMovementSheet(
      context,
      initialMode: QuickMovementMode.salida,
      preselectedInsumo: item,
    );
    if (tx != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Salida registrada: -${formatStockNumber(tx.cantidad)} ${tx.unidadMedida}'),
          backgroundColor: AppColors.emeraldDark,
        ),
      );
      await _loadLocalInsumos();
    }
  }

  Future<void> _abrirFichaEnBodega(InsumoModel item) async {
    HapticFeedback.selectionClick();
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => InsumoDetailScreen(insumo: item)),
    );
    await _loadLocalInsumos();
  }

  Future<void> _abrirEscaner() async {
    HapticFeedback.selectionClick();
    final found = await showQuickSkuScannerSheet(context);
    if (found != null && mounted) {
      await _abrirFichaInsumoModal(found);
    }
  }

  Future<void> _abrirFichaInsumoModal(InsumoModel item) async {
    HapticFeedback.selectionClick();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppTheme.sheetRadius)),
      ),
      builder: (ctx) {
        final stockTone = item.stockStatus == StockStatusLevel.critical
            ? AgroBadgeTone.critical
            : (item.stockStatus == StockStatusLevel.warning ? AgroBadgeTone.warning : AgroBadgeTone.optimal);

        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: SingleChildScrollView(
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
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Ficha del Insumo',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AgroCategoryIcon(categoria: item.categoria, size: 48),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.nombre,
                              style: const TextStyle(
                                fontSize: 16.5,
                                fontWeight: FontWeight.w800,
                                color: AppColors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              children: [
                                AgroStatusBadge(
                                  label: 'SKU ${item.codigo}',
                                  tone: AgroBadgeTone.neutral,
                                  compact: true,
                                ),
                                AgroStatusBadge(
                                  label: item.stockStatusLabel,
                                  tone: stockTone,
                                  compact: true,
                                ),
                                if (item.requiresDiio)
                                  const AgroStatusBadge(
                                    label: 'Exige DIIO SAG',
                                    tone: AgroBadgeTone.info,
                                    icon: Icons.pets_outlined,
                                    compact: true,
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.background,
                      borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildFichaRow('Bodega', formatBodegaShort(item.bodega)),
                        _buildFichaRow(
                          'Stock disponible',
                          '${formatStockNumber(item.stockActual)} ${item.unidadMedida} (Mín. ${formatStockNumber(item.stockMinimo)})',
                          monoValue: true,
                        ),
                        _buildFichaRow('Categoría', item.categoria),
                        _buildFichaRow('Lote FEFO', item.lote?.isNotEmpty == true ? item.lote! : 'Sin lote'),
                        _buildFichaRow(
                          'Vencimiento',
                          item.fechaVencimientoFormatted != null
                              ? '${item.fechaVencimientoFormatted} (${item.expiryBadgeLabel})'
                              : 'Sin vencimiento',
                        ),
                        _buildFichaRow(
                          'Resguardo leche',
                          item.diasResguardoLeche > 0
                              ? '${item.diasResguardoLeche} días de retiro'
                              : 'No aplica',
                        ),
                        const Divider(height: 16),
                        const Text('Descripción', style: AppTheme.sectionLabelStyle),
                        const SizedBox(height: 4),
                        Text(
                          item.descripcion.trim().isNotEmpty
                              ? item.descripcion
                              : 'Sin descripción técnica registrada.',
                          style: AppTheme.metadataStyle.copyWith(fontSize: 13.5, height: 1.35),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton.icon(
                    onPressed: () async {
                      Navigator.of(ctx).pop();
                      await _registrarSalidaRapida(item);
                    },
                    style: ElevatedButton.styleFrom(backgroundColor: AppColors.outflow),
                    icon: const Icon(Icons.north_rounded),
                    label: const Text('Registrar Salida'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      _abrirFichaEnBodega(item);
                    },
                    icon: const Icon(Icons.open_in_new_rounded, size: 18),
                    label: const Text('Ver ficha en bodega'),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildFichaRow(String label, String value, {bool monoValue = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(label, style: AppTheme.metadataStyle.copyWith(fontWeight: FontWeight.w600)),
          ),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: monoValue
                  ? AppTheme.monoStyle.copyWith(fontSize: 13.5, fontWeight: FontWeight.w700)
                  : const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _aplicarConteoManual() async {
    final insumo = _conteoInsumo;
    if (insumo == null) return;
    final nuevo = double.tryParse(_conteoStockCtrl.text.replaceAll(',', '.'));
    if (nuevo == null || nuevo < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Ingresa una cantidad física válida (>= 0).'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }
    final motivo = _conteoMotivoCtrl.text.trim().isEmpty
        ? 'Conteo manual en bodega'
        : _conteoMotivoCtrl.text.trim();

    setState(() => _isSavingConteo = true);
    final user = AuthService.instance.currentUser;
    final ok = await DatabaseHelper.instance.ajustarStockDirectoLocal(
      insumoId: insumo.id,
      nuevoStock: nuevo,
      motivo: motivo,
      usuarioNombre: user?.nombre ?? 'Administrador',
      rutUsuario: user?.rut ?? '15.111.222-3',
    );
    if (!mounted) return;
    setState(() => _isSavingConteo = false);

    if (ok) {
      HapticFeedback.heavyImpact();
      _conteoMotivoCtrl.clear();
      await _loadLocalInsumos();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Stock de ${insumo.nombre} ajustado a ${formatStockNumber(nuevo)} ${insumo.unidadMedida}.',
          ),
          backgroundColor: AppColors.emeraldDark,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final rol = (AuthService.instance.currentUser?.rol ?? '').toUpperCase();
    final isAdmin = rol == 'ADMINISTRADOR';
    final scoped = _bodegaScoped;
    final totalCount = scoped.length;
    final lowCount = scoped.where((i) => i.bajoStock).length;
    final diioCount = scoped.where((i) => i.requiresDiio).length;
    final activeBodega = AgroDataBus.instance.selectedBodega.value;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: Column(
        children: [
          // Encabezado + Sub-tabs Consultar Stock / Conteo Manual
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
            decoration: const BoxDecoration(
              color: AppColors.card,
              border: Border(bottom: BorderSide(color: AppColors.border, width: 1)),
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
                          const Text('Stock en Bodega', style: AppTheme.screenTitleStyle),
                          Text(
                            activeBodega == 'Todas'
                                ? '$totalCount insumos · Todas las bodegas'
                                : '$totalCount insumos · ${formatBodegaShort(activeBodega)}',
                            style: AppTheme.metadataStyle,
                          ),
                        ],
                      ),
                    ),
                    if (isAdmin)
                      SizedBox(
                        height: AppTheme.minTouchHeight,
                        child: OutlinedButton.icon(
                          onPressed: () {
                            Navigator.of(context)
                                .push(MaterialPageRoute(builder: (_) => const AdminInventarioCrudScreen()))
                                .then((_) => _loadLocalInsumos());
                          },
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, AppTheme.minTouchHeight),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                          ),
                          icon: const Icon(Icons.edit_note_rounded, size: 20),
                          label: const Text('Editar insumos'),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Container(
                  decoration: BoxDecoration(
                    color: AppColors.surfaceLow,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: TabBar(
                    controller: _tabController,
                    indicatorSize: TabBarIndicatorSize.tab,
                    dividerColor: Colors.transparent,
                    indicator: BoxDecoration(
                      color: AppColors.primary,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    labelColor: Colors.white,
                    unselectedLabelColor: AppColors.textSecondary,
                    labelStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                    tabs: const [
                      Tab(text: 'Consultar Stock'),
                      Tab(text: 'Ajustar stock'),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (_isSyncingRemote)
            const LinearProgressIndicator(
              minHeight: 2.5,
              color: AppColors.emerald,
              backgroundColor: AppColors.successLight,
            ),

          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildConsultarStockTab(
                  totalCount: totalCount,
                  lowCount: lowCount,
                  diioCount: diioCount,
                  activeBodega: activeBodega,
                ),
                _buildConteoManualTab(isAdmin),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildConsultarStockTab({
    required int totalCount,
    required int lowCount,
    required int diioCount,
    required String activeBodega,
  }) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (val) {
                    _searchQuery = val;
                    _applyFilters();
                  },
                  decoration: InputDecoration(
                    hintText: 'Buscar insumo, SKU o lote...',
                    prefixIcon: const Icon(Icons.search_rounded, color: AppColors.textSecondary),
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.close_rounded, size: 19),
                            onPressed: () {
                              _searchCtrl.clear();
                              _searchQuery = '';
                              _applyFilters();
                            },
                          )
                        : null,
                  ),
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
                    onTap: _abrirEscaner,
                    borderRadius: BorderRadius.circular(12),
                    child: const Tooltip(
                      message: 'Escanear SKU / código',
                      child: Icon(Icons.qr_code_scanner_rounded, color: Colors.white, size: 22),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),

        SizedBox(
          height: 42,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              AgroFilterChipPill(
                label: 'Todos ($totalCount)',
                selected: _selectedPill == 'Todos',
                onTap: () {
                  setState(() => _selectedPill = 'Todos');
                  _applyFilters();
                },
              ),
              const SizedBox(width: 8),
              AgroFilterChipPill(
                label: 'Bajo mínimo ($lowCount)',
                icon: Icons.warning_amber_rounded,
                selected: _selectedPill == 'Bajo mínimo',
                selectedColor: AppColors.warning,
                onTap: () {
                  setState(() => _selectedPill = 'Bajo mínimo');
                  _applyFilters();
                },
              ),
              const SizedBox(width: 8),
              AgroFilterChipPill(
                label: 'Con DIIO ($diioCount)',
                icon: Icons.pets_outlined,
                selected: _selectedPill == 'Con DIIO',
                selectedColor: AppColors.info,
                onTap: () {
                  setState(() => _selectedPill = 'Con DIIO');
                  _applyFilters();
                },
              ),
            ],
          ),
        ),

        if (activeBodega != 'Todas')
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Row(
              children: [
                AgroStatusBadge(
                  label: 'Bodega: ${formatBodegaShort(activeBodega)}',
                  tone: AgroBadgeTone.info,
                  icon: Icons.warehouse_outlined,
                ),
                const SizedBox(width: 8),
                InkWell(
                  onTap: () => AgroDataBus.instance.setSelectedBodega('Todas'),
                  child: const Text(
                    'Ver todas',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 10),

        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  'Listado de insumos (${_filteredInsumos.length} de $totalCount)',
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.sectionLabelStyle,
                ),
              ),
              const SizedBox(width: 8),
              AgroStatusBadge(
                label: lowCount > 0 ? '$lowCount bajo mínimo' : 'Sin alertas',
                tone: lowCount > 0 ? AgroBadgeTone.warning : AgroBadgeTone.optimal,
                compact: true,
              ),
            ],
          ),
        ),

        Expanded(
          child: RefreshIndicator(
            onRefresh: () => _loadInsumos(syncRemote: true),
            color: AppColors.primary,
            child: _filteredInsumos.isEmpty
                ? ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      AgroEmptyState(
                        icon: Icons.inventory_2_outlined,
                        title: 'Sin insumos para este filtro',
                        subtitle: 'Ajusta el texto de búsqueda o vuelve al filtro Todos.',
                        actionLabel: 'Mostrar todos',
                        onAction: () {
                          _searchCtrl.clear();
                          _searchQuery = '';
                          _selectedPill = 'Todos';
                          AgroDataBus.instance.setSelectedBodega('Todas');
                          _applyFilters();
                        },
                      ),
                    ],
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 2, 16, 24),
                    itemCount: _filteredInsumos.length,
                    itemBuilder: (context, index) => _buildInsumoCard(_filteredInsumos[index]),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildInsumoCard(InsumoModel item) {
    final stockTone = item.stockStatus == StockStatusLevel.critical
        ? AgroBadgeTone.critical
        : (item.stockStatus == StockStatusLevel.warning ? AgroBadgeTone.warning : AgroBadgeTone.optimal);

    final Color barColor;
    switch (item.stockStatus) {
      case StockStatusLevel.critical:
        barColor = AppColors.errorBar;
        break;
      case StockStatusLevel.warning:
        barColor = AppColors.warningAccent;
        break;
      case StockStatusLevel.optimal:
        barColor = AppColors.emerald;
        break;
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppTheme.cardRadius),
          onTap: () => _abrirFichaInsumoModal(item),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppTheme.cardRadius),
              border: Border.all(
                color: item.stockStatus == StockStatusLevel.critical || item.estaVencido
                    ? AppColors.errorBorder
                    : AppColors.border,
                width: 1,
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          AgroCategoryIcon(categoria: item.categoria, size: 40),
                          const SizedBox(width: 10),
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
                                const SizedBox(height: 2),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 2,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      item.codigo,
                                      style: AppTheme.monoStyle.copyWith(
                                        fontSize: 11.5,
                                        color: AppColors.textSecondary,
                                      ),
                                    ),
                                    Text(
                                      '· ${item.categoria} · ${formatBodegaShort(item.bodega)}',
                                      style: AppTheme.metadataStyle,
                                    ),
                                  ],
                                ),
                                if (item.lote != null || item.fechaVencimientoFormatted != null) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    '${item.lote != null ? "Lote ${item.lote}" : ""}${item.lote != null && item.fechaVencimientoFormatted != null ? " · " : ""}${item.fechaVencimientoFormatted != null ? "Vence ${item.fechaVencimientoFormatted}" : ""}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: item.tieneAlertaVencimiento ? FontWeight.w700 : FontWeight.w500,
                                      color: item.estaVencido
                                          ? AppColors.error
                                          : (item.proximoAVencer ? AppColors.warning : AppColors.textMuted),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            '${formatStockNumber(item.stockActual)} ${item.unidadMedida}',
                            style: AppTheme.monoStyle.copyWith(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: item.stockStatus == StockStatusLevel.optimal ? AppColors.textPrimary : barColor,
                            ),
                          ),
                          Text(
                            'Mín. ${formatStockNumber(item.stockMinimo)}',
                            style: AppTheme.monoStyle.copyWith(fontSize: 11.5, color: AppColors.textMuted),
                          ),
                          AgroStatusBadge(
                            label: item.stockStatusLabel,
                            tone: stockTone,
                            compact: true,
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: item.nivelStockRatio,
                          minHeight: 5,
                          backgroundColor: AppColors.surfaceSubtle,
                          valueColor: AlwaysStoppedAnimation<Color>(barColor),
                        ),
                      ),
                      if (item.requiresDiio || item.tieneAlertaVencimiento || item.diasResguardoLeche > 0) ...[
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            if (item.requiresDiio)
                              const AgroStatusBadge(
                                label: 'DIIO',
                                tone: AgroBadgeTone.info,
                                icon: Icons.pets_outlined,
                                compact: true,
                              ),
                            if (item.tieneAlertaVencimiento)
                              AgroStatusBadge(
                                label: item.expiryBadgeLabel,
                                tone: item.estaVencido ? AgroBadgeTone.critical : AgroBadgeTone.warning,
                                compact: true,
                              ),
                            if (item.diasResguardoLeche > 0)
                              AgroStatusBadge(
                                label: 'Resg. ${item.diasResguardoLeche}d',
                                tone: AgroBadgeTone.neutral,
                                compact: true,
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    _buildCardSideButton(
                      label: 'Salida',
                      icon: Icons.north_rounded,
                      bg: AppColors.outflowLight,
                      fg: AppColors.outflow,
                      borderColor: AppColors.outflow.withValues(alpha: 0.28),
                      onTap: () => _registrarSalidaRapida(item),
                    ),
                    const SizedBox(height: 6),
                    _buildCardSideButton(
                      label: 'Ver ficha',
                      icon: Icons.open_in_new_rounded,
                      bg: AppColors.surfaceSubtle,
                      fg: AppColors.primary,
                      borderColor: AppColors.border,
                      onTap: () => _abrirFichaEnBodega(item),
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

  Widget _buildCardSideButton({
    required String label,
    required IconData icon,
    required Color bg,
    required Color fg,
    required Color borderColor,
    required VoidCallback onTap,
  }) {
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Container(
          width: 82,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: borderColor),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: fg),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: fg,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildConteoManualTab(bool isAdmin) {
    if (!isAdmin) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: AppColors.card,
              borderRadius: BorderRadius.circular(AppTheme.cardRadius),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: const BoxDecoration(
                    color: AppColors.warningLight,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.lock_outline_rounded, color: AppColors.warning, size: 28),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Ajustar stock · Solo lectura',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Los ajustes directos de stock y la gestión de insumos de bodega están habilitados únicamente para el rol Administrador.',
                  textAlign: TextAlign.center,
                  style: AppTheme.metadataStyle,
                ),
              ],
            ),
          ),
        ],
      );
    }

    final selected = _conteoInsumo;
    final parsedStock = double.tryParse(_conteoStockCtrl.text.replaceAll(',', '.'));
    final diff = (selected != null && parsedStock != null) ? parsedStock - selected.stockActual : 0.0;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.card,
              borderRadius: BorderRadius.circular(AppTheme.cardRadius),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Ajuste directo de inventario físico', style: AppTheme.itemTitleStyle),
                const SizedBox(height: 4),
                const Text(
                  'Registra diferencias de conteo físico en bodega y encola el movimiento AJUSTE para sincronización.',
                  style: AppTheme.metadataStyle,
                ),
                const SizedBox(height: 14),

                const Text('Insumo', style: AppTheme.sectionLabelStyle),
                const SizedBox(height: 6),
                DropdownButtonFormField<InsumoModel>(
                  initialValue: selected != null && _allInsumos.any((i) => i.id == selected.id)
                      ? _allInsumos.firstWhere((i) => i.id == selected.id)
                      : (_allInsumos.isNotEmpty ? _allInsumos.first : null),
                  isExpanded: true,
                  items: _allInsumos
                      .map((i) => DropdownMenuItem(
                            value: i,
                            child: Text(
                              '${i.nombre} (${formatStockNumber(i.stockActual)} ${i.unidadMedida})',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ))
                      .toList(),
                  onChanged: (val) {
                    if (val != null) {
                      setState(() {
                        _conteoInsumo = val;
                        _conteoStockCtrl.text = formatStockNumber(val.stockActual);
                      });
                    }
                  },
                ),
                const SizedBox(height: 12),

                if (selected != null)
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceLow,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.warehouse_outlined, size: 16, color: AppColors.primary),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                selected.bodega,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                            Text(
                              selected.codigo,
                              style: AppTheme.monoStyle.copyWith(fontSize: 12, color: AppColors.textSecondary),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Flexible(
                              child: Text(
                                'Stock actual: ${formatStockNumber(selected.stockActual)} ${selected.unidadMedida}',
                                overflow: TextOverflow.ellipsis,
                                style: AppTheme.monoStyle.copyWith(fontWeight: FontWeight.w800),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Mín. ${formatStockNumber(selected.stockMinimo)} ${selected.unidadMedida}',
                              style: AppTheme.metadataStyle.copyWith(
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton.icon(
                            onPressed: () => _abrirFichaEnBodega(selected),
                            style: TextButton.styleFrom(
                              minimumSize: const Size(0, 36),
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                            ),
                            icon: const Icon(Icons.open_in_new_rounded, size: 16),
                            label: const Text('Ver ficha en bodega'),
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 12),

                TextField(
                  controller: _conteoStockCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  style: AppTheme.monoStyle.copyWith(fontSize: 18, fontWeight: FontWeight.w800),
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: 'Nuevo stock físico (${selected?.unidadMedida ?? "u"})',
                    hintText: '0',
                  ),
                ),
                const SizedBox(height: 10),

                TextField(
                  controller: _conteoMotivoCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Motivo del ajuste',
                    hintText: 'Conteo físico mensual / merma / rotura',
                  ),
                ),
                if (selected != null && parsedStock != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: diff == 0 ? AppColors.surfaceLow : AppColors.oliveLight,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: diff == 0 ? AppColors.border : AppColors.successBorder),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Diferencia resultante', style: AppTheme.metadataStyle),
                        Text(
                          '${diff >= 0 ? '+' : ''}${formatStockNumber(diff)} ${selected.unidadMedida}',
                          style: AppTheme.monoStyle.copyWith(
                            color: diff < 0 ? AppColors.outflow : AppColors.primary,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 16),

                ElevatedButton.icon(
                  onPressed: _isSavingConteo || selected == null ? null : _aplicarConteoManual,
                  icon: _isSavingConteo
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                        )
                      : const Icon(Icons.fact_check_outlined),
                  label: Text(_isSavingConteo ? 'Aplicando ajuste...' : 'Aplicar ajuste de stock'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          OutlinedButton.icon(
            onPressed: () {
              Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => const AdminInventarioCrudScreen()))
                  .then((_) => _loadLocalInsumos());
            },
            icon: const Icon(Icons.inventory_outlined),
            label: const Text('Gestionar insumos de bodega'),
          ),
        ],
      ),
    );
  }
}
