import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/constants/app_colors.dart';
import '../../core/database/database_helper.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/agro_header.dart';
import '../../core/widgets/agro_ui_components.dart';
import '../../models/insumo_model.dart';
import '../../services/auth_service.dart';
import '../../services/sync_service.dart';
import '../insumos/insumo_detail_screen.dart';
import 'admin_ingreso_insumo_screen.dart';

class AdminInventarioCrudScreen extends StatefulWidget {
  final bool onlyLowStockInitial;
  final bool openCreateOnStart;
  final InsumoModel? initialEditInsumo;

  const AdminInventarioCrudScreen({
    super.key,
    this.onlyLowStockInitial = false,
    this.openCreateOnStart = false,
    this.initialEditInsumo,
  });

  @override
  State<AdminInventarioCrudScreen> createState() => _AdminInventarioCrudScreenState();
}

class _AdminInventarioCrudScreenState extends State<AdminInventarioCrudScreen> {
  List<InsumoModel> _allInsumos = [];
  List<InsumoModel> _filtered = [];
  List<String> _bodegas = [];
  String _search = '';
  String _selectedBodegaFilter = 'Todas';
  late bool _onlyLowStock;
  bool _showArchived = false;
  bool _didAutoOpenForm = false;

  @override
  void initState() {
    super.initState();
    _onlyLowStock = widget.onlyLowStockInitial;
    _loadData();
  }

  Future<void> _loadData() async {
    final list = await DatabaseHelper.instance.getAllInsumos(includeInactive: true);
    final bodRows = await DatabaseHelper.instance.getAllBodegas();
    final bodNames = ['Todas', ...bodRows.map((b) => b['nombre'].toString())];

    if (mounted) {
      setState(() {
        _allInsumos = list;
        _bodegas = bodNames.toSet().toList();
        _applyFilter();
      });

      if (!_didAutoOpenForm && (widget.openCreateOnStart || widget.initialEditInsumo != null)) {
        _didAutoOpenForm = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (widget.initialEditInsumo != null) {
            final match = _allInsumos.cast<InsumoModel?>().firstWhere(
                  (i) => i?.id == widget.initialEditInsumo!.id,
                  orElse: () => widget.initialEditInsumo,
                );
            _abrirFormularioProducto(productoActual: match);
          } else if (widget.openCreateOnStart) {
            _abrirFormularioProducto();
          }
        });
      }
    }
  }

  void _applyFilter() {
    setState(() {
      _filtered = _allInsumos.where((item) {
        if (!_showArchived && !item.activo) return false;
        if (_showArchived && item.activo) return false;
        if (_onlyLowStock && !item.bajoStock) return false;
        if (_selectedBodegaFilter != 'Todas' && item.bodega != _selectedBodegaFilter) return false;
        if (_search.isNotEmpty) {
          final q = _search.toLowerCase();
          return item.nombre.toLowerCase().contains(q) ||
              item.codigo.toLowerCase().contains(q) ||
              item.categoria.toLowerCase().contains(q) ||
              (item.lote?.toLowerCase().contains(q) ?? false);
        }
        return true;
      }).toList();
    });
  }

  Future<void> _abrirFormularioProducto({InsumoModel? productoActual}) async {
    final isEdit = productoActual != null;
    final nombreCtrl = TextEditingController(text: productoActual?.nombre ?? '');
    final codigoCtrl = TextEditingController(text: productoActual?.codigo ?? '');
    final presCtrl = TextEditingController(text: productoActual?.presentacion ?? '');
    final loteCtrl = TextEditingController(text: productoActual?.lote ?? '');
    final vencCtrl = TextEditingController(text: productoActual?.fechaVencimiento ?? '');
    final resguardoCtrl = TextEditingController(
      text: productoActual != null && productoActual.diasResguardoLeche > 0
          ? productoActual.diasResguardoLeche.toString()
          : '0',
    );
    final descCtrl = TextEditingController(text: productoActual?.descripcion ?? '');
    final stockActualCtrl = TextEditingController(
      text: productoActual != null ? formatStockNumber(productoActual.stockActual) : '0',
    );
    final stockMinCtrl = TextEditingController(
      text: productoActual != null ? formatStockNumber(productoActual.stockMinimo) : '30',
    );

    const categorias = [
      'Fertilizante',
      'Herbicida',
      'Higiene y Sala',
      'Sanitario Animal',
      'Nutrición Animal',
      'Identificación y SAG',
    ];
    String categoria = productoActual != null && categorias.contains(productoActual.categoria)
        ? productoActual.categoria
        : 'Fertilizante';

    const unidades = ['kg', 'L', 'unidades', 'dosis', 'sacos', 'frascos'];
    String unidad = productoActual != null && unidades.contains(productoActual.unidadMedida)
        ? productoActual.unidadMedida
        : 'kg';

    final bodegasDisponibles = _bodegas.where((b) => b != 'Todas').toList();
    if (bodegasDisponibles.isEmpty) bodegasDisponibles.add('Bodega Central Moncopulli');
    String bodega = productoActual != null && bodegasDisponibles.contains(productoActual.bodega)
        ? productoActual.bodega
        : bodegasDisponibles.first;

    bool requiresDiio = productoActual?.requiresDiio ?? false;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppTheme.sheetRadius)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Padding(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                top: 14,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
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
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          isEdit ? 'Editar insumo' : 'Crear nuevo insumo',
                          style: const TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.of(ctx).pop(),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: nombreCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Nombre del producto *',
                        hintText: 'Ej. Bolos Ruminales de Calcio',
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: codigoCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Código SKU',
                              hintText: 'Auto si vacío',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            value: unidad,
                            decoration: const InputDecoration(labelText: 'Unidad'),
                            items: unidades.map((u) => DropdownMenuItem(value: u, child: Text(u))).toList(),
                            onChanged: (v) {
                              if (v != null) setModalState(() => unidad = v);
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: presCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Presentación',
                        hintText: 'Ej. Saco 25 kg, Bidón 20 L, Frasco 500 ml',
                      ),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      value: categoria,
                      decoration: const InputDecoration(labelText: 'Categoría'),
                      items: categorias.map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(),
                      onChanged: (v) {
                        if (v != null) setModalState(() => categoria = v);
                      },
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      value: bodega,
                      decoration: const InputDecoration(labelText: 'Bodega asignada'),
                      items: bodegasDisponibles.map((b) => DropdownMenuItem(value: b, child: Text(b))).toList(),
                      onChanged: (v) {
                        if (v != null) setModalState(() => bodega = v);
                      },
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: stockActualCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: InputDecoration(labelText: isEdit ? 'Stock actual' : 'Stock inicial'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: stockMinCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(labelText: 'Stock mínimo'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: loteCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Lote (FEFO)',
                              hintText: 'Ej. LOT-2611A',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: vencCtrl,
                            readOnly: true,
                            onTap: () async {
                              final now = DateTime.now();
                              final picked = await showDatePicker(
                                context: ctx,
                                initialDate: now.add(const Duration(days: 120)),
                                firstDate: now.subtract(const Duration(days: 365)),
                                lastDate: now.add(const Duration(days: 1825)),
                              );
                              if (picked != null) {
                                final iso =
                                    '${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
                                setModalState(() => vencCtrl.text = iso);
                              }
                            },
                            decoration: const InputDecoration(
                              labelText: 'Vencimiento',
                              hintText: 'YYYY-MM-DD',
                              suffixIcon: Icon(Icons.calendar_today_outlined, size: 17),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: resguardoCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Días resguardo de leche (0 si no aplica)',
                        hintText: 'Ej. 4 para antibiótico lactancia',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: descCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(labelText: 'Ficha técnica / Descripción'),
                    ),
                    const SizedBox(height: 6),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      activeColor: AppColors.primary,
                      title: const Text(
                        'Requiere DIIO Obligatorio (Trazabilidad SAG)',
                        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                      ),
                      subtitle: const Text(
                        'Bloquea retiros a operarios sin rol sanitario o sin arete DIIO',
                        style: TextStyle(fontSize: 12),
                      ),
                      value: requiresDiio,
                      onChanged: (v) => setModalState(() => requiresDiio = v),
                    ),
                    const SizedBox(height: 12),
                    ElevatedButton(
                      onPressed: () async {
                        if (nombreCtrl.text.trim().isEmpty) return;
                        final sActual = double.tryParse(stockActualCtrl.text) ?? 0.0;
                        final sMin = double.tryParse(stockMinCtrl.text) ?? 30.0;
                        final diasResg = int.tryParse(resguardoCtrl.text) ?? 0;

                        if (isEdit) {
                          final actualizado = productoActual.copyWith(
                            codigo: codigoCtrl.text.trim().isEmpty || codigoCtrl.text.trim().toUpperCase() == 'AUTO'
                                ? productoActual.codigo
                                : codigoCtrl.text.trim().toUpperCase(),
                            nombre: nombreCtrl.text.trim(),
                            categoria: categoria,
                            descripcion: descCtrl.text.trim(),
                            stockActual: sActual,
                            stockMinimo: sMin,
                            unidadMedida: unidad,
                            requiresDiio: requiresDiio,
                            bodega: bodega,
                            presentacion: presCtrl.text.trim().isEmpty ? null : presCtrl.text.trim(),
                            lote: loteCtrl.text.trim().isEmpty ? null : loteCtrl.text.trim().toUpperCase(),
                            fechaVencimiento: vencCtrl.text.trim().isEmpty ? null : vencCtrl.text.trim(),
                            diasResguardoLeche: diasResg,
                          );
                          await DatabaseHelper.instance.actualizarInsumoLocal(
                            actualizado,
                            motivoAuditoria: 'Actualizaste ${actualizado.nombre}',
                          );
                          final remote = await SyncService.instance.actualizarProductoRemoto(actualizado);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(remote.ok ? 'Producto actualizado y sincronizado.' : remote.message),
                                backgroundColor: remote.ok ? AppColors.emeraldDark : AppColors.warning,
                              ),
                            );
                          }
                        } else {
                          final remote = await SyncService.instance.crearProductoRemoto(
                            codigoSku: codigoCtrl.text,
                            nombre: nombreCtrl.text,
                            categoria: categoria,
                            descripcion: descCtrl.text,
                            stockActual: sActual,
                            stockMinimo: sMin,
                            unidadMedida: unidad,
                            requiresDiio: requiresDiio,
                            bodega: bodega,
                          );
                          final serverModel = remote.ok && remote.data is InsumoModel
                              ? remote.data as InsumoModel
                              : null;

                          // Si el servidor devolvió 409/422 (ej. SKU duplicado), informar sin crear duplicado huérfano
                          if (!remote.ok && remote.statusCode != null && remote.statusCode! >= 400 && remote.statusCode! < 500) {
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(remote.message), backgroundColor: AppColors.errorBar),
                              );
                            }
                            return;
                          }

                          final creado = await DatabaseHelper.instance.crearInsumoLocal(
                            codigo: serverModel?.codigo ?? codigoCtrl.text,
                            nombre: nombreCtrl.text,
                            categoria: categoria,
                            descripcion: descCtrl.text,
                            stockInicial: sActual,
                            stockMinimo: sMin,
                            unidadMedida: unidad,
                            requiresDiio: requiresDiio,
                            bodega: bodega,
                            presentacion: presCtrl.text,
                            lote: loteCtrl.text,
                            fechaVencimiento: vencCtrl.text,
                            diasResguardoLeche: diasResg,
                            forcedId: serverModel?.id,
                            synced: serverModel != null,
                          );
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  serverModel != null
                                      ? 'Producto creado y sincronizado (${creado.codigo}).'
                                      : remote.message,
                                ),
                                backgroundColor: serverModel != null ? AppColors.emeraldDark : AppColors.warning,
                              ),
                            );
                          }
                        }

                        HapticFeedback.mediumImpact();
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        await _loadData();
                      },
                      child: Text(isEdit ? 'Guardar cambios' : 'Crear insumo'),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _abrirDialogoAjusteDirecto(InsumoModel item) async {
    double nuevoStock = item.stockActual;
    final ctrl = TextEditingController(text: formatStockNumber(item.stockActual));
    String motivo = 'Conteo físico de inventario';

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppTheme.sheetRadius)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final diff = nuevoStock - item.stockActual;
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
                    'Ajustar conteo físico: ${item.nombre}',
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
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
                          decoration: InputDecoration(suffixText: ' ${item.unidadMedida}'),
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
                            'Había: ${formatStockNumber(item.stockActual)}',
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
                    decoration: const InputDecoration(labelText: 'Motivo de auditoría'),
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
                        insumoId: item.id,
                        nuevoStock: nuevoStock,
                        motivo: motivo,
                        usuarioNombre: user?.nombre ?? 'Administrador',
                        rutUsuario: user?.rut ?? '15.111.222-3',
                        encolarSync: true,
                      );
                      HapticFeedback.heavyImpact();
                      if (ctx.mounted) Navigator.of(ctx).pop();
                      await SyncService.instance.sincronizarColaPendiente();
                      await _loadData();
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
  }

  @override
  Widget build(BuildContext context) {
    final lowStockAllCount = _allInsumos.where((i) => i.activo && i.bajoStock).length;
    final summaryTotal = _filtered.length;
    final summaryLow = _filtered.where((i) => i.bajoStock).length;
    final summaryValorizado = _filtered.fold<double>(
      0.0,
      (sum, i) => sum + (i.stockActual * i.precioReferencia),
    );

    return Scaffold(
      backgroundColor: AppColors.background,
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        onPressed: () => _abrirFormularioProducto(),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Nuevo insumo', style: TextStyle(fontWeight: FontWeight.w700)),
      ),
      body: SafeArea(
        child: Column(
          children: [
            AgroHeader(
              title: _onlyLowStock ? 'Alertas de stock' : 'Gestor de insumos de bodega',
              subtitle: 'Catálogo, lotes FEFO, vencimientos y existencias',
              onBack: () => Navigator.of(context).pop(),
              trailingActions: [
                IconButton(
                  tooltip: 'Reponer stock',
                  icon: const Icon(Icons.south_rounded, color: AppColors.primary),
                  onPressed: () {
                    Navigator.of(context)
                        .push(MaterialPageRoute(builder: (_) => const AdminIngresoInsumoScreen()))
                        .then((_) => _loadData());
                  },
                ),
              ],
            ),

            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: TextField(
                onChanged: (v) {
                  _search = v;
                  _applyFilter();
                },
                decoration: const InputDecoration(
                  hintText: 'Buscar por nombre, SKU, lote o categoría...',
                  prefixIcon: Icon(Icons.search_rounded, color: AppColors.textSecondary),
                ),
              ),
            ),

            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Row(
                children: [
                  AgroFilterChipPill(
                    label: 'Bajo mínimo ($lowStockAllCount)',
                    selected: _onlyLowStock,
                    selectedColor: AppColors.warningAccent,
                    onTap: () {
                      _onlyLowStock = !_onlyLowStock;
                      _applyFilter();
                    },
                  ),
                  const SizedBox(width: 8),
                  AgroFilterChipPill(
                    label: 'Archivados',
                    selected: _showArchived,
                    selectedColor: AppColors.errorBar,
                    onTap: () {
                      _showArchived = !_showArchived;
                      _applyFilter();
                    },
                  ),
                  const SizedBox(width: 8),
                  Container(
                    height: 40,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: AppColors.card,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: AppColors.inputBorder),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: _bodegas.contains(_selectedBodegaFilter) ? _selectedBodegaFilter : 'Todas',
                        items: _bodegas
                            .map((b) => DropdownMenuItem(
                                  value: b,
                                  child: Text(
                                    b == 'Todas' ? 'Todas las bodegas' : b.replaceAll('Bodega ', ''),
                                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                                  ),
                                ))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) {
                            _selectedBodegaFilter = v;
                            _applyFilter();
                          }
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Barra resumen superior de la lista
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: AppColors.card,
                  borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: _buildSummaryMetric(
                        label: 'Total',
                        value: '$summaryTotal',
                        color: AppColors.textPrimary,
                      ),
                    ),
                    Container(width: 1, height: 28, color: AppColors.border),
                    Expanded(
                      child: _buildSummaryMetric(
                        label: 'Bajo mínimo',
                        value: '$summaryLow',
                        color: summaryLow > 0 ? AppColors.warning : AppColors.success,
                      ),
                    ),
                    Container(width: 1, height: 28, color: AppColors.border),
                    Expanded(
                      child: _buildSummaryMetric(
                        label: 'Valorizado',
                        value: formatClp(summaryValorizado),
                        color: AppColors.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ),

            Expanded(
              child: _filtered.isEmpty
                  ? ListView(
                      padding: const EdgeInsets.all(16),
                      children: const [
                        AgroEmptyState(
                          icon: Icons.inventory_2_outlined,
                          title: 'Sin insumos para este filtro',
                          subtitle: 'Ajusta el buscador o crea un nuevo insumo con el botón inferior.',
                        ),
                      ],
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 92),
                      itemCount: _filtered.length,
                      itemBuilder: (context, index) => _buildCrudCard(_filtered[index]),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSummaryMetric({
    required String label,
    required String value,
    required Color color,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTheme.metadataStyle.copyWith(fontSize: 11.5, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: AppTheme.monoStyle.copyWith(
                fontSize: 14.5,
                fontWeight: FontWeight.w800,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _toggleArchivarInsumo(InsumoModel item) async {
    if (item.activo) {
      await DatabaseHelper.instance.eliminarInsumoLocal(item.id);
      await SyncService.instance.actualizarProductoRemoto(item.copyWith(activo: false));
    } else {
      await DatabaseHelper.instance.restaurarInsumoLocal(item.id);
      await SyncService.instance.actualizarProductoRemoto(item.copyWith(activo: true));
    }
    await _loadData();
  }

  Widget _buildCrudCard(InsumoModel item) {
    final isLow = item.bajoStock;
    final stockTone = item.stockStatus == StockStatusLevel.critical
        ? AgroBadgeTone.critical
        : (isLow ? AgroBadgeTone.warning : AgroBadgeTone.optimal);

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppTheme.cardRadius),
          onTap: () {
            HapticFeedback.selectionClick();
            Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => InsumoDetailScreen(insumo: item)))
                .then((_) => _loadData());
          },
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppTheme.cardRadius),
              border: Border.all(
                color: item.stockStatus == StockStatusLevel.critical
                    ? AppColors.errorBorder
                    : (isLow ? AppColors.warningBorder : AppColors.border),
                width: isLow ? 1.2 : 1.0,
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AgroCategoryIcon(categoria: item.categoria, size: 42),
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
                            const SizedBox(height: 3),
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
                                style: AppTheme.metadataStyle.copyWith(fontSize: 11.5),
                              ),
                            ],
                            const SizedBox(height: 6),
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
                                    color: isLow ? AppColors.errorBar : AppColors.primary,
                                  ),
                                ),
                                Text(
                                  'Mín. ${formatStockNumber(item.stockMinimo)}',
                                  style: AppTheme.metadataStyle.copyWith(
                                    fontFeatures: const [FontFeature.tabularFigures()],
                                  ),
                                ),
                                AgroStatusBadge(
                                  label: item.stockStatusLabel,
                                  tone: stockTone,
                                  compact: true,
                                ),
                                if (item.precioReferencia > 0)
                                  Text(
                                    formatClp(item.stockActual * item.precioReferencia),
                                    style: AppTheme.monoStyle.copyWith(
                                      fontSize: 11.5,
                                      color: AppColors.textMuted,
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                // Barra lateral derecha compacta de acciones
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceLow,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Reponer',
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints(minWidth: 36, minHeight: 34),
                        padding: EdgeInsets.zero,
                        icon: const Icon(Icons.add_circle_outline, size: 19, color: AppColors.success),
                        onPressed: () {
                          Navigator.of(context)
                              .push(
                                MaterialPageRoute(
                                  builder: (_) => AdminIngresoInsumoScreen(preselectedInsumo: item),
                                ),
                              )
                              .then((_) => _loadData());
                        },
                      ),
                      IconButton(
                        tooltip: 'Ajustar stock',
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints(minWidth: 36, minHeight: 34),
                        padding: EdgeInsets.zero,
                        icon: const Icon(Icons.tune_rounded, size: 19, color: AppColors.primary),
                        onPressed: () => _abrirDialogoAjusteDirecto(item),
                      ),
                      PopupMenuButton<String>(
                        tooltip: 'Más acciones',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 36, minHeight: 34),
                        icon: const Icon(Icons.more_vert_rounded, size: 19, color: AppColors.olive),
                        onSelected: (action) async {
                          switch (action) {
                            case 'reponer':
                              Navigator.of(context)
                                  .push(
                                    MaterialPageRoute(
                                      builder: (_) => AdminIngresoInsumoScreen(preselectedInsumo: item),
                                    ),
                                  )
                                  .then((_) => _loadData());
                              break;
                            case 'ajustar':
                              await _abrirDialogoAjusteDirecto(item);
                              break;
                            case 'editar':
                              await _abrirFormularioProducto(productoActual: item);
                              break;
                            case 'archivar':
                              await _toggleArchivarInsumo(item);
                              break;
                          }
                        },
                        itemBuilder: (_) => [
                          const PopupMenuItem(
                            value: 'reponer',
                            child: Row(
                              children: [
                                Icon(Icons.add_circle_outline, size: 18, color: AppColors.success),
                                SizedBox(width: 8),
                                Text('Reponer'),
                              ],
                            ),
                          ),
                          const PopupMenuItem(
                            value: 'ajustar',
                            child: Row(
                              children: [
                                Icon(Icons.tune_rounded, size: 18, color: AppColors.primary),
                                SizedBox(width: 8),
                                Text('Ajustar stock'),
                              ],
                            ),
                          ),
                          const PopupMenuItem(
                            value: 'editar',
                            child: Row(
                              children: [
                                Icon(Icons.edit_outlined, size: 18, color: AppColors.olive),
                                SizedBox(width: 8),
                                Text('Editar'),
                              ],
                            ),
                          ),
                          PopupMenuItem(
                            value: 'archivar',
                            child: Row(
                              children: [
                                Icon(
                                  item.activo ? Icons.archive_outlined : Icons.restore_rounded,
                                  size: 18,
                                  color: item.activo ? AppColors.error : AppColors.success,
                                ),
                                const SizedBox(width: 8),
                                Text(item.activo ? 'Archivar' : 'Restaurar'),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
