import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/constants/app_colors.dart';
import '../../core/database/database_helper.dart';
import '../../core/state/agro_data_bus.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/agro_ui_components.dart';
import '../../models/compra_model.dart';
import '../../models/insumo_model.dart';
import '../../models/sync_transaction_model.dart';
import '../../services/auth_service.dart';
import '../../services/report_exporter.dart';
import '../insumos/insumo_detail_screen.dart';

/// Pantalla 7: Informes y Exportación (Kardex, Compras e Inventarios).
class InformesScreen extends StatefulWidget {
  const InformesScreen({super.key});

  @override
  State<InformesScreen> createState() => _InformesScreenState();
}

class _InformesScreenState extends State<InformesScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  late final bool _showComprasTab;
  String _periodo = 'Mes actual'; // 'Mes actual' | 'Todos'
  bool _isLoading = true;
  bool _isExporting = false;

  List<SyncTransactionModel> _movimientos = [];
  List<CompraModel> _compras = [];
  List<InsumoModel> _insumos = [];

  bool get _canViewCompras {
    final rol = (AuthService.instance.currentUser?.rol ?? '').toUpperCase();
    return rol == 'ADMINISTRADOR' || rol == 'ASISTENTE_BODEGA';
  }

  @override
  void initState() {
    super.initState();
    _showComprasTab = _canViewCompras;
    _tabController = TabController(length: _showComprasTab ? 3 : 2, vsync: this);
    _tabController.addListener(() {
      if (mounted && !_tabController.indexIsChanging) {
        setState(() {});
      }
    });
    AgroDataBus.instance.version.addListener(_loadData);
    AgroDataBus.instance.selectedBodega.addListener(_onBodegaChanged);
    _loadData();
  }

  @override
  void dispose() {
    AgroDataBus.instance.version.removeListener(_loadData);
    AgroDataBus.instance.selectedBodega.removeListener(_onBodegaChanged);
    _tabController.dispose();
    super.dispose();
  }

  void _onBodegaChanged() {
    if (mounted) setState(() {});
  }

  String _normalizeRut(String raw) =>
      raw.toUpperCase().replaceAll(RegExp(r'[^0-9K]'), '');

  String _currentMonthPrefix() {
    final now = DateTime.now();
    return '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}';
  }

  Future<void> _loadData() async {
    final movs = await DatabaseHelper.instance.getHistorialMovimientos();
    final compras = _showComprasTab ? await DatabaseHelper.instance.getCompras() : <CompraModel>[];
    final insumos = await DatabaseHelper.instance.getAllInsumos();
    if (mounted) {
      setState(() {
        _movimientos = movs;
        _compras = compras;
        _insumos = insumos;
        _isLoading = false;
      });
    }
  }

  bool _isInCurrentMonth(String iso) {
    try {
      final dt = DateTime.parse(iso).toLocal();
      final now = DateTime.now();
      return dt.year == now.year && dt.month == now.month;
    } catch (_) {
      return iso.startsWith(_currentMonthPrefix());
    }
  }

  List<SyncTransactionModel> get _filteredKardex {
    final user = AuthService.instance.currentUser;
    final isAdmin = (user?.rol ?? '').toUpperCase() == 'ADMINISTRADOR';
    final userRutClean = _normalizeRut(user?.rut ?? '');
    if (!isAdmin && userRutClean.isEmpty) {
      return [];
    }

    return _movimientos.where((tx) {
      if (!isAdmin) {
        final txRut = _normalizeRut(tx.rutUsuario);
        if (!(userRutClean.isNotEmpty && txRut == userRutClean)) return false;
      }
      if (_periodo == 'Mes actual' && !_isInCurrentMonth(tx.fechaLocal)) {
        return false;
      }
      return true;
    }).toList();
  }

  List<CompraModel> get _filteredCompras {
    if (!_showComprasTab) return [];
    if (_periodo != 'Mes actual') return _compras;
    return _compras.where((c) => _isInCurrentMonth(c.fecha)).toList();
  }

  List<InsumoModel> get _filteredInventarios {
    final activeBodega = AgroDataBus.instance.selectedBodega.value;
    if (activeBodega == 'Todas') return _insumos;
    return _insumos.where((i) => i.bodega == activeBodega).toList();
  }

  Future<void> _exportar({required bool asExcel}) async {
    if (_isExporting) return;
    HapticFeedback.selectionClick();
    setState(() => _isExporting = true);

    try {
      final periodoTag = _periodo == 'Mes actual' ? _currentMonthPrefix() : 'historico';
      final activeBodega = AgroDataBus.instance.selectedBodega.value;
      late final ReportExportResult result;

      final tabKey = _showComprasTab
          ? const ['kardex', 'compras', 'inventarios'][_tabController.index]
          : const ['kardex', 'inventarios'][_tabController.index];

      switch (tabKey) {
        case 'kardex':
          result = asExcel
              ? await ReportExporter.instance.exportarKardexCsv(_filteredKardex, periodo: periodoTag)
              : await ReportExporter.instance.exportarKardexReporte(_filteredKardex, periodo: periodoTag);
          break;
        case 'compras':
          result = asExcel
              ? await ReportExporter.instance.exportarComprasCsv(_filteredCompras, periodo: periodoTag)
              : await ReportExporter.instance.exportarComprasReporte(_filteredCompras, periodo: periodoTag);
          break;
        default:
          result = asExcel
              ? await ReportExporter.instance.exportarInventarioCsv(_filteredInventarios, bodega: activeBodega)
              : await ReportExporter.instance.exportarInventarioReporte(_filteredInventarios, bodega: activeBodega);
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Archivo ${result.filename} generado y copiado al portapapeles.'),
            backgroundColor: AppColors.emeraldDark,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('No se pudo exportar el reporte: $e'),
            backgroundColor: AppColors.errorBar,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  String _formatDate(String iso) {
    try {
      final dt = DateTime.parse(iso).toLocal();
      final dd = dt.day.toString().padLeft(2, '0');
      final mm = dt.month.toString().padLeft(2, '0');
      return '$dd-$mm-${dt.year}';
    } catch (_) {
      return iso;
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

  String _formatHora(String iso) {
    try {
      final dt = DateTime.parse(iso).toLocal();
      return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    } catch (_) {
      return '';
    }
  }

  void _openInsumoDetail(InsumoModel item) {
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => InsumoDetailScreen(insumo: item)))
        .then((_) => _loadData());
  }

  Future<void> _openInsumoFromMovement(SyncTransactionModel tx) async {
    InsumoModel? match;
    for (final ins in _insumos) {
      if (ins.id == tx.insumoId) {
        match = ins;
        break;
      }
    }
    match ??= await DatabaseHelper.instance.getInsumoById(tx.insumoId);
    if (!mounted) return;
    if (match != null) {
      _openInsumoDetail(match);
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

  @override
  Widget build(BuildContext context) {
    final user = AuthService.instance.currentUser;
    final isAdmin = (user?.rol ?? '').toUpperCase() == 'ADMINISTRADOR';
    final kardexList = _filteredKardex;
    final comprasList = _filteredCompras;
    final invList = _filteredInventarios;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: Column(
        children: [
          // Encabezado + Periodo + Botones Excel / PDF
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
                          const Text('Informes', style: AppTheme.screenTitleStyle),
                          Text(
                            _showComprasTab
                                ? 'Kardex, compras valorizadas e inventario'
                                : 'Kardex e inventario',
                            style: AppTheme.metadataStyle,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      height: AppTheme.minTouchHeight,
                      child: OutlinedButton.icon(
                        onPressed: _isExporting ? null : () => _exportar(asExcel: true),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, AppTheme.minTouchHeight),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          foregroundColor: AppColors.emeraldDark,
                          side: const BorderSide(color: AppColors.successBorder),
                          backgroundColor: AppColors.oliveLight,
                        ),
                        icon: const Icon(Icons.table_chart_outlined, size: 18),
                        label: const Text('Excel'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      height: AppTheme.minTouchHeight,
                      child: ElevatedButton.icon(
                        onPressed: _isExporting ? null : () => _exportar(asExcel: false),
                        style: ElevatedButton.styleFrom(
                          minimumSize: const Size(0, AppTheme.minTouchHeight),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          backgroundColor: AppColors.primary,
                        ),
                        icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                        label: const Text('PDF'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),

                // Selector de período: Mes actual / Todos
                Row(
                  children: [
                    AgroFilterChipPill(
                      label: 'Mes actual',
                      icon: Icons.calendar_month_outlined,
                      selected: _periodo == 'Mes actual',
                      onTap: () => setState(() => _periodo = 'Mes actual'),
                    ),
                    const SizedBox(width: 8),
                    AgroFilterChipPill(
                      label: 'Todos',
                      icon: Icons.all_inclusive_rounded,
                      selected: _periodo == 'Todos',
                      onTap: () => setState(() => _periodo = 'Todos'),
                    ),
                    const Spacer(),
                    if (!isAdmin)
                      const AgroStatusBadge(
                        label: 'Mis movimientos',
                        tone: AgroBadgeTone.info,
                        compact: true,
                      ),
                  ],
                ),
                const SizedBox(height: 10),

                // Tabs Kardex / Compras / Inventarios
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
                    labelStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                    tabs: [
                      Tab(text: 'Kardex (${kardexList.length})'),
                      if (_showComprasTab) Tab(text: 'Compras (${comprasList.length})'),
                      Tab(text: 'Inventarios (${invList.length})'),
                    ],
                  ),
                ),
              ],
            ),
          ),

          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator(color: AppColors.primary))
                : TabBarView(
                    controller: _tabController,
                    children: [
                      _buildKardexTab(kardexList, isAdmin),
                      if (_showComprasTab) _buildComprasTab(comprasList),
                      _buildInventariosTab(invList),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildListSectionHeader({
    required String title,
    required String subtitle,
    String? trailingBadge,
    AgroBadgeTone tone = AgroBadgeTone.neutral,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title.toUpperCase(), style: AppTheme.sectionLabelStyle),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.metadataStyle,
                ),
              ],
            ),
          ),
          if (trailingBadge != null) ...[
            const SizedBox(width: 8),
            AgroStatusBadge(
              label: trailingBadge,
              tone: tone,
              compact: true,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildKardexRow(SyncTransactionModel tx) {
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
    final fechaCorta = _formatDate(tx.fechaLocal);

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
      padding: const EdgeInsets.only(bottom: 12),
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
                          Text(
                            hora.isNotEmpty ? '$fechaCorta · $hora' : fechaCorta,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textSecondary,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                          if (tx.diio != null && tx.diio!.isNotEmpty)
                            AgroStatusBadge(
                              label: 'DIIO ${DatabaseHelper.instance.formatDiioDisplay(tx.diio!)}',
                              tone: AgroBadgeTone.info,
                              icon: Icons.pets_outlined,
                              compact: true,
                            ),
                          if (tx.documentoReferencia != null &&
                              tx.documentoReferencia!.trim().isNotEmpty)
                            AgroStatusBadge(
                              label: 'Guía ${tx.documentoReferencia!.trim()}',
                              tone: AgroBadgeTone.neutral,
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

  Widget _buildKardexTab(List<SyncTransactionModel> list, bool isAdmin) {
    return RefreshIndicator(
      onRefresh: _loadData,
      color: AppColors.primary,
      child: list.isEmpty
          ? ListView(
              padding: const EdgeInsets.all(16),
              children: [
                AgroEmptyState(
                  icon: Icons.swap_vert_rounded,
                  title: 'Sin movimientos en este período',
                  subtitle: isAdmin
                      ? 'No hay entradas, salidas ni traspasos registrados para el criterio seleccionado.'
                      : 'No registras movimientos propios en este período.',
                ),
              ],
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
              children: [
                _buildListSectionHeader(
                  title: 'Historial de movimientos (Kardex)',
                  subtitle: 'Toca un movimiento para ver folio, guía y trazabilidad',
                  trailingBadge: '${list.length} mov.',
                  tone: AgroBadgeTone.info,
                ),
                ...list.map(_buildKardexRow),
              ],
            ),
    );
  }

  Widget _buildComprasTab(List<CompraModel> compras) {
    final totalClp = compras.fold<double>(0.0, (acc, c) => acc + c.montoTotal);
    return RefreshIndicator(
      onRefresh: _loadData,
      color: AppColors.primary,
      child: compras.isEmpty
          ? ListView(
              padding: const EdgeInsets.all(16),
              children: const [
                AgroEmptyState(
                  icon: Icons.receipt_long_outlined,
                  title: 'Sin compras registradas',
                  subtitle: 'Registra ingresos con Guía de Despacho o Factura desde Ingreso de Compras.',
                ),
              ],
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
              children: [
                Container(
                  margin: const EdgeInsets.only(bottom: 16),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.card,
                    borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('TOTAL PERÍODO', style: AppTheme.sectionLabelStyle),
                            Text(
                              '${compras.length} documento${compras.length == 1 ? '' : 's'} de compra',
                              style: AppTheme.metadataStyle,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        formatClp(totalClp),
                        style: AppTheme.kpiNumberStyle.copyWith(
                          color: AppColors.primary,
                          fontSize: 22,
                        ),
                      ),
                    ],
                  ),
                ),
                _buildListSectionHeader(
                  title: 'Documentos de compra',
                  subtitle: 'Toca un documento para expandir ítems y montos CLP',
                  trailingBadge: '${compras.length} doc.',
                  tone: AgroBadgeTone.neutral,
                ),
                ...compras.map(_buildCompraCard),
              ],
            ),
    );
  }

  Widget _buildCompraCard(CompraModel compra) {
    final synced = compra.syncStatus == 'SINCRONIZADO';
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(color: AppColors.border),
      ),
      child: ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
        shape: const Border(),
        collapsedShape: const Border(),
        iconColor: AppColors.primary,
        collapsedIconColor: AppColors.textMuted,
        title: Row(
          children: [
            Expanded(
              child: Text(
                compra.documentoReferencia.isEmpty ? 'Documento s/n' : compra.documentoReferencia,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTheme.itemTitleStyle.copyWith(fontSize: 15),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              formatClp(compra.montoTotal),
              style: AppTheme.monoStyle.copyWith(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: AppColors.primary,
              ),
            ),
          ],
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 3),
            Text(
              compra.proveedor.isEmpty ? 'Proveedor s/n' : compra.proveedor,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                AgroStatusBadge(
                  label: _formatDate(compra.fecha),
                  tone: AgroBadgeTone.neutral,
                  compact: true,
                ),
                AgroStatusBadge(
                  label: '${compra.items.length} ítem${compra.items.length == 1 ? '' : 's'}',
                  tone: AgroBadgeTone.info,
                  compact: true,
                ),
                AgroStatusBadge(
                  label: synced ? 'Sincronizado' : 'Pendiente',
                  tone: synced ? AgroBadgeTone.optimal : AgroBadgeTone.warning,
                  compact: true,
                ),
              ],
            ),
          ],
        ),
        children: [
          const Divider(height: 1),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Proveedor: ${compra.proveedor.isEmpty ? "No informado" : compra.proveedor}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.metadataStyle.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              if (compra.rutUsuario.isNotEmpty) ...[
                const SizedBox(width: 8),
                Text(
                  'Resp.: ${compra.rutUsuario}',
                  style: AppTheme.metadataStyle,
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          if (compra.items.isEmpty)
            const Text('Sin detalle de ítems.', style: AppTheme.metadataStyle)
          else
            ...compra.items.map(
              (it) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            it.insumoNombre,
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${formatStockNumber(it.cantidad)} ${it.unidadMedida} × ${formatClp(it.costoUnitario)}'
                            '${it.lote != null && it.lote!.isNotEmpty ? ' · Lote ${it.lote}' : ''}',
                            style: AppTheme.metadataStyle,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      formatClp(it.subtotal),
                      style: AppTheme.monoStyle,
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 6),
          const Divider(height: 1),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Total documento (CLP)',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textSecondary,
                ),
              ),
              Text(
                formatClp(compra.montoTotal),
                style: AppTheme.monoStyle.copyWith(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: AppColors.primary,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildInventariosTab(List<InsumoModel> insumos) {
    final valorTotal = insumos.fold<double>(
      0.0,
      (acc, i) => acc + (i.stockActual * i.precioReferencia),
    );
    final bajos = insumos.where((i) => i.bajoStock).length;
    final activeBodega = AgroDataBus.instance.selectedBodega.value;

    return RefreshIndicator(
      onRefresh: _loadData,
      color: AppColors.primary,
      child: insumos.isEmpty
          ? ListView(
              padding: const EdgeInsets.all(16),
              children: const [
                AgroEmptyState(
                  icon: Icons.inventory_2_outlined,
                  title: 'Sin insumos en inventario',
                  subtitle: 'No hay productos registrados para la bodega seleccionada.',
                ),
              ],
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
              children: [
                Container(
                  margin: const EdgeInsets.only(bottom: 16),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.card,
                    borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('VALORIZADO REFERENCIAL', style: AppTheme.sectionLabelStyle),
                            Text(
                              '${insumos.length} ítems · $bajos bajo mínimo',
                              style: AppTheme.metadataStyle,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        formatClp(valorTotal),
                        style: AppTheme.kpiNumberStyle.copyWith(
                          color: AppColors.primary,
                          fontSize: 21,
                        ),
                      ),
                    ],
                  ),
                ),
                _buildListSectionHeader(
                  title: 'Inventario por insumo',
                  subtitle: 'Toca un producto para ver su ficha e historial',
                  trailingBadge: activeBodega == 'Todas'
                      ? 'Todas las bodegas'
                      : formatBodegaShort(activeBodega),
                  tone: AgroBadgeTone.neutral,
                ),
                ...insumos.map((item) {
                  final bajo = item.bajoStock;
                  final valor = item.stockActual * item.precioReferencia;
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
                              color: bajo ? AppColors.warningBorder : AppColors.border,
                            ),
                          ),
                          child: Row(
                            children: [
                              AgroCategoryIcon(categoria: item.categoria, size: 42),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.nombre,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTheme.itemTitleStyle.copyWith(fontSize: 15),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${item.codigo} · ${formatBodegaShort(item.bodega)}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTheme.metadataStyle,
                                    ),
                                    const SizedBox(height: 6),
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 4,
                                      children: [
                                        AgroStatusBadge(
                                          label: item.agotado
                                              ? 'Agotado'
                                              : (bajo ? 'Bajo mínimo' : 'Óptimo'),
                                          tone: item.agotado
                                              ? AgroBadgeTone.critical
                                              : (bajo ? AgroBadgeTone.warning : AgroBadgeTone.optimal),
                                          compact: true,
                                        ),
                                        if (valor > 0)
                                          AgroStatusBadge(
                                            label: formatClp(valor),
                                            tone: AgroBadgeTone.neutral,
                                            compact: true,
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    '${formatStockNumber(item.stockActual)} ${item.unidadMedida}',
                                    style: AppTheme.monoStyle.copyWith(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w800,
                                      color: item.agotado
                                          ? AppColors.error
                                          : (bajo ? AppColors.warning : AppColors.primary),
                                    ),
                                  ),
                                  Text(
                                    'Mín: ${formatStockNumber(item.stockMinimo)}',
                                    style: AppTheme.metadataStyle,
                                  ),
                                ],
                              ),
                              const SizedBox(width: 4),
                              const Icon(
                                Icons.chevron_right_rounded,
                                color: AppColors.textMuted,
                                size: 20,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              ],
            ),
    );
  }
}
