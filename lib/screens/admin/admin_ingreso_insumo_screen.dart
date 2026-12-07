import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/constants/app_colors.dart';
import '../../core/database/database_helper.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/agro_ui_components.dart';
import '../../models/compra_model.dart';
import '../../models/insumo_model.dart';
import '../../services/auth_service.dart';
import '../../services/sync_service.dart';

/// Pantalla 5: Ingreso de Compras multipunto (Guía Despacho / Factura Elect.).
class AdminIngresoInsumoScreen extends StatefulWidget {
  final InsumoModel? preselectedInsumo;

  const AdminIngresoInsumoScreen({super.key, this.preselectedInsumo});

  @override
  State<AdminIngresoInsumoScreen> createState() => _AdminIngresoInsumoScreenState();
}

class _AdminIngresoInsumoScreenState extends State<AdminIngresoInsumoScreen> {
  final TextEditingController _proveedorCtrl = TextEditingController();
  final TextEditingController _folioCtrl = TextEditingController();

  String _tipoDocumento = 'Guía Despacho'; // 'Guía Despacho' | 'Factura Elect.'
  List<String> _proveedores = [];
  List<InsumoModel> _insumos = [];
  List<String> _bodegas = ['Bodega Central Moncopulli'];
  final List<CompraItemModel> _items = [];
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _loadInitialData();
  }

  @override
  void dispose() {
    _proveedorCtrl.dispose();
    _folioCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadInitialData() async {
    final insumos = await DatabaseHelper.instance.getAllInsumos();
    final provRows = await DatabaseHelper.instance.getAllProveedores();
    final bodRows = await DatabaseHelper.instance.getAllBodegas();

    final provNames = provRows
        .map((r) => (r['nombre'] ?? '').toString().trim())
        .where((n) => n.isNotEmpty)
        .toSet()
        .toList();
    final bodNames = bodRows
        .map((b) => (b['nombre'] ?? '').toString().trim())
        .where((n) => n.isNotEmpty)
        .toList();
    if (bodNames.isEmpty) bodNames.add('Bodega Central Moncopulli');

    if (mounted) {
      setState(() {
        _insumos = insumos;
        _proveedores = provNames;
        _bodegas = bodNames;
      });
    }
  }

  double get _totalCompra => _items.fold<double>(0.0, (acc, it) => acc + it.subtotal);

  Future<InsumoModel?> _abrirModalCrearNuevoProducto(BuildContext parentContext) async {
    final nombreCtrl = TextEditingController();
    final codigoCtrl = TextEditingController();
    final stockMinCtrl = TextEditingController(text: '30');
    final presCtrl = TextEditingController();
    final precioCtrl = TextEditingController(text: '0');
    String categoria = 'Nutrición Animal';
    String unidad = 'sacos';
    String bodega = _bodegas.first;
    bool requiresDiio = false;

    return showModalBottomSheet<InsumoModel>(
      context: parentContext,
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
                left: 20,
                right: 20,
                top: 16,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Crear nuevo producto',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () => Navigator.of(ctx).pop(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: nombreCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Nombre del producto *',
                        hintText: 'Ej. Sal mineral bovino 25 kg',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: presCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Presentación (opcional)',
                        hintText: 'Ej. Saco 25 kg, Bidón 20 L',
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: codigoCtrl,
                            decoration: const InputDecoration(
                              labelText: 'SKU (opcional)',
                              hintText: 'Auto',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: stockMinCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(labelText: 'Stock mínimo'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: categoria,
                            isExpanded: true,
                            decoration: const InputDecoration(labelText: 'Categoría'),
                            items: const [
                              'Fertilizante',
                              'Herbicida',
                              'Higiene y Sala',
                              'Sanitario Animal',
                              'Nutrición Animal',
                              'Identificación y SAG',
                            ]
                                .map((c) => DropdownMenuItem(
                                      value: c,
                                      child: Text(c, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                                    ))
                                .toList(),
                            onChanged: (v) {
                              if (v != null) setModalState(() => categoria = v);
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: unidad,
                            decoration: const InputDecoration(labelText: 'Unidad'),
                            items: const ['sacos', 'unidades', 'kg', 'L', 'dosis', 'frascos']
                                .map((u) => DropdownMenuItem(value: u, child: Text(u)))
                                .toList(),
                            onChanged: (v) {
                              if (v != null) setModalState(() => unidad = v);
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: bodega,
                            isExpanded: true,
                            decoration: const InputDecoration(labelText: 'Bodega'),
                            items: _bodegas
                                .map((b) => DropdownMenuItem(
                                      value: b,
                                      child: Text(formatBodegaShort(b), overflow: TextOverflow.ellipsis),
                                    ))
                                .toList(),
                            onChanged: (v) {
                              if (v != null) setModalState(() => bodega = v);
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: precioCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(labelText: 'Precio ref. CLP'),
                          ),
                        ),
                      ],
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      activeThumbColor: AppColors.primary,
                      title: const Text(
                        'Exige trazabilidad DIIO (SAG)',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                      ),
                      value: requiresDiio,
                      onChanged: (val) => setModalState(() => requiresDiio = val),
                    ),
                    const SizedBox(height: 10),
                    ElevatedButton(
                      onPressed: () async {
                        if (nombreCtrl.text.trim().isEmpty) return;
                        final sMin = double.tryParse(stockMinCtrl.text) ?? 30;
                        final pRef = double.tryParse(precioCtrl.text) ?? 0;
                        final remote = await SyncService.instance.crearProductoRemoto(
                          codigoSku: codigoCtrl.text,
                          nombre: nombreCtrl.text,
                          categoria: categoria,
                          descripcion: '',
                          stockActual: 0,
                          stockMinimo: sMin,
                          unidadMedida: unidad,
                          requiresDiio: requiresDiio,
                          bodega: bodega,
                        );
                        final serverModel = remote.ok && remote.data is InsumoModel
                            ? remote.data as InsumoModel
                            : null;
                        final nuevo = await DatabaseHelper.instance.crearInsumoLocal(
                          codigo: serverModel?.codigo ?? codigoCtrl.text,
                          nombre: nombreCtrl.text,
                          categoria: categoria,
                          descripcion: '',
                          stockInicial: 0,
                          stockMinimo: sMin,
                          unidadMedida: unidad,
                          requiresDiio: requiresDiio,
                          bodega: bodega,
                          presentacion: presCtrl.text,
                          forcedId: serverModel?.id,
                          synced: serverModel != null,
                        );
                        if (ctx.mounted) {
                          Navigator.of(ctx).pop(
                            pRef > 0 ? nuevo.copyWith(precioReferencia: pRef) : nuevo,
                          );
                        }
                      },
                      child: const Text('Crear y seleccionar'),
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

  Future<void> _abrirModalAgregarItem() async {
    InsumoModel? selected = widget.preselectedInsumo != null && _insumos.any((i) => i.id == widget.preselectedInsumo!.id)
        ? _insumos.firstWhere((i) => i.id == widget.preselectedInsumo!.id)
        : (_insumos.isNotEmpty ? _insumos.first : null);

    final qtyCtrl = TextEditingController(text: '10');
    final priceCtrl = TextEditingController(
      text: selected != null && selected.precioReferencia > 0
          ? selected.precioReferencia.round().toString()
          : '',
    );
    final loteCtrl = TextEditingController();
    final vencCtrl = TextEditingController();

    final added = await showModalBottomSheet<CompraItemModel>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppTheme.sheetRadius)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final qty = double.tryParse(qtyCtrl.text.replaceAll(',', '.')) ?? 0.0;
            final price = double.tryParse(priceCtrl.text.replaceAll(',', '.')) ?? 0.0;
            final subtotal = qty * price;

            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 14,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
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
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Agregar ítem a compra',
                          style: TextStyle(
                            fontSize: 18,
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
                    const SizedBox(height: 8),

                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Producto', style: AppTheme.sectionLabelStyle),
                        if ((AuthService.instance.currentUser?.rol ?? '').toUpperCase() ==
                            'ADMINISTRADOR')
                          TextButton.icon(
                            onPressed: () async {
                              final created = await _abrirModalCrearNuevoProducto(ctx);
                              if (created != null) {
                                await _loadInitialData();
                                if (ctx.mounted) {
                                  setModalState(() {
                                    selected = _insumos.firstWhere(
                                      (i) => i.id == created.id,
                                      orElse: () => created,
                                    );
                                    if (selected!.precioReferencia > 0) {
                                      priceCtrl.text =
                                          selected!.precioReferencia.round().toString();
                                    }
                                  });
                                }
                              }
                            },
                            icon: const Icon(Icons.add_circle_outline, size: 17),
                            label: const Text('Nuevo producto'),
                          ),
                      ],
                    ),
                    DropdownButtonFormField<InsumoModel>(
                      initialValue: selected != null && _insumos.any((i) => i.id == selected!.id)
                          ? _insumos.firstWhere((i) => i.id == selected!.id)
                          : (_insumos.isNotEmpty ? _insumos.first : null),
                      isExpanded: true,
                      items: _insumos
                          .map((ins) => DropdownMenuItem(
                                value: ins,
                                child: Text(
                                  '${ins.nombre} (${ins.codigo})',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ))
                          .toList(),
                      onChanged: (val) {
                        if (val != null) {
                          setModalState(() {
                            selected = val;
                            if (val.precioReferencia > 0 && priceCtrl.text.trim().isEmpty) {
                              priceCtrl.text = val.precioReferencia.round().toString();
                            }
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 10),

                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: qtyCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            style: AppTheme.monoStyle.copyWith(fontSize: 16, fontWeight: FontWeight.w800),
                            onChanged: (_) => setModalState(() {}),
                            decoration: InputDecoration(
                              labelText: 'Cantidad (${selected?.unidadMedida ?? "u"}) *',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: priceCtrl,
                            keyboardType: TextInputType.number,
                            style: AppTheme.monoStyle.copyWith(fontSize: 16, fontWeight: FontWeight.w800),
                            onChanged: (_) => setModalState(() {}),
                            decoration: const InputDecoration(
                              labelText: 'Precio unit. CLP *',
                              hintText: '15000',
                            ),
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
                              labelText: 'Lote FEFO (opc.)',
                              hintText: 'Ej. LOT-2612',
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
                                initialDate: now.add(const Duration(days: 180)),
                                firstDate: now.subtract(const Duration(days: 30)),
                                lastDate: now.add(const Duration(days: 1825)),
                              );
                              if (picked != null) {
                                final iso =
                                    '${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
                                setModalState(() => vencCtrl.text = iso);
                              }
                            },
                            decoration: const InputDecoration(
                              labelText: 'Vencimiento (opc.)',
                              hintText: 'YYYY-MM-DD',
                              suffixIcon: Icon(Icons.calendar_today_outlined, size: 18),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        color: AppColors.oliveLight,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppColors.successBorder),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('Subtotal línea', style: AppTheme.sectionLabelStyle),
                          Text(
                            formatClp(subtotal),
                            style: AppTheme.monoStyle.copyWith(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: AppColors.primary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    ElevatedButton.icon(
                      onPressed: selected == null || qty <= 0
                          ? null
                          : () {
                              final item = CompraItemModel(
                                insumoId: selected!.id,
                                insumoCodigo: selected!.codigo,
                                insumoNombre: selected!.nombre,
                                cantidad: qty,
                                unidadMedida: selected!.unidadMedida,
                                costoUnitario: price < 0 ? 0 : price,
                                lote: loteCtrl.text.trim().isEmpty ? null : loteCtrl.text.trim().toUpperCase(),
                                fechaVencimiento: vencCtrl.text.trim().isEmpty ? null : vencCtrl.text.trim(),
                              );
                              Navigator.of(ctx).pop(item);
                            },
                      icon: const Icon(Icons.add_shopping_cart_rounded),
                      label: const Text('Agregar ítem a la compra'),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    if (added != null && mounted) {
      HapticFeedback.selectionClick();
      setState(() => _items.add(added));
    }
  }

  Future<void> _registrarCompra() async {
    final proveedor = _proveedorCtrl.text.trim();
    final folio = _folioCtrl.text.trim();

    if (proveedor.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Selecciona o escribe un proveedor.'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }
    if (folio.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('El N° Folio del documento es obligatorio.'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }
    if (_items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Agrega al menos un ítem a la compra.'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }

    setState(() => _isSaving = true);
    final user = AuthService.instance.currentUser;
    final rut = user?.rut ?? '16.222.333-4';
    final userName = user?.nombre ?? 'Bodeguero';

    final compra = CompraModel(
      proveedor: proveedor,
      tipoDocumento: _tipoDocumento,
      numeroFolio: folio,
      montoTotal: _totalCompra,
      rutUsuario: rut,
      items: List<CompraItemModel>.from(_items),
    );

    final saved = await DatabaseHelper.instance.registrarCompraLocal(
      compra,
      encolarSync: false,
      usuarioNombre: userName,
    );

    final remote = await SyncService.instance.registrarCompraRemota(saved);
    if (remote.ok) {
      await DatabaseHelper.instance.marcarCompraSincronizada(saved.id);
    }

    HapticFeedback.heavyImpact();
    if (!mounted) return;
    setState(() => _isSaving = false);

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          remote.ok
              ? 'Compra ${saved.documentoReferencia} registrada y sincronizada (${formatClp(saved.montoTotal)}).'
              : 'Compra ${saved.documentoReferencia} guardada en bodega (${formatClp(saved.montoTotal)}) · Pendiente de sync.',
        ),
        backgroundColor: AppColors.emeraldDark,
      ),
    );
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            // Header: Ingreso de Compras + badge Con Guía
            Container(
              padding: const EdgeInsets.fromLTRB(12, 10, 16, 10),
              decoration: const BoxDecoration(
                color: AppColors.card,
                border: Border(bottom: BorderSide(color: AppColors.border, width: 1)),
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: AppTheme.minTouchHeight,
                    height: AppTheme.minTouchHeight,
                    child: IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 19),
                    ),
                  ),
                  const SizedBox(width: 4),
                  const Expanded(
                    child: Text(
                      'Ingreso de Compras',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.screenTitleStyle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  const AgroStatusBadge(
                    label: 'Con Guía',
                    tone: AgroBadgeTone.optimal,
                    icon: Icons.receipt_long_outlined,
                  ),
                ],
              ),
            ),

            // Formulario de cabecera + lista dinámica de ítems
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
                children: [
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
                        const Text('Proveedor *', style: AppTheme.sectionLabelStyle),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _proveedorCtrl,
                          decoration: InputDecoration(
                            hintText: 'Selecciona o escribe un proveedor',
                            prefixIcon: const Icon(Icons.local_shipping_outlined, color: AppColors.primary),
                            suffixIcon: _proveedores.isEmpty
                                ? null
                                : PopupMenuButton<String>(
                                    tooltip: 'Elegir proveedor registrado',
                                    icon: const Icon(Icons.arrow_drop_down_rounded),
                                    onSelected: (val) => setState(() => _proveedorCtrl.text = val),
                                    itemBuilder: (_) => _proveedores
                                        .map((p) => PopupMenuItem<String>(value: p, child: Text(p)))
                                        .toList(),
                                  ),
                          ),
                        ),
                        if (_proveedores.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          SizedBox(
                            height: 40,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              itemCount: _proveedores.length,
                              separatorBuilder: (_, __) => const SizedBox(width: 6),
                              itemBuilder: (_, idx) {
                                final p = _proveedores[idx];
                                return AgroFilterChipPill(
                                  label: p,
                                  selected: _proveedorCtrl.text.trim() == p,
                                  onTap: () => setState(() => _proveedorCtrl.text = p),
                                );
                              },
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),

                        const Text('Tipo documento', style: AppTheme.sectionLabelStyle),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Expanded(
                              child: AgroFilterChipPill(
                                label: 'Guía Despacho',
                                icon: Icons.local_shipping_outlined,
                                selected: _tipoDocumento == 'Guía Despacho',
                                onTap: () => setState(() => _tipoDocumento = 'Guía Despacho'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: AgroFilterChipPill(
                                label: 'Factura Elect.',
                                icon: Icons.receipt_outlined,
                                selected: _tipoDocumento == 'Factura Elect.',
                                onTap: () => setState(() => _tipoDocumento = 'Factura Elect.'),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        const Text('N° Folio *', style: AppTheme.sectionLabelStyle),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _folioCtrl,
                          style: AppTheme.monoStyle.copyWith(fontSize: 15, fontWeight: FontWeight.w700),
                          decoration: const InputDecoration(
                            hintText: 'Ej. 004512 o GD-2026-0842',
                            prefixIcon: Icon(Icons.tag_rounded, color: AppColors.primary),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Ítems de la compra (${_items.length})',
                        style: AppTheme.sectionLabelStyle,
                      ),
                      SizedBox(
                        height: AppTheme.minTouchHeight,
                        child: OutlinedButton.icon(
                          onPressed: _abrirModalAgregarItem,
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, AppTheme.minTouchHeight),
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                          ),
                          icon: const Icon(Icons.add_rounded, size: 20),
                          label: const Text('Agregar ítem'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  if (_items.isEmpty)
                    AgroEmptyState(
                      icon: Icons.add_shopping_cart_rounded,
                      title: 'Sin ítems agregados',
                      subtitle: 'Agrega uno o más productos con cantidad, precio unitario y datos FEFO.',
                      actionLabel: 'Agregar ítem',
                      onAction: _abrirModalAgregarItem,
                    )
                  else
                    ...List.generate(_items.length, (idx) {
                      final it = _items[idx];
                      return Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppColors.card,
                          borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    it.insumoNombre,
                                    style: AppTheme.itemTitleStyle.copyWith(fontSize: 15),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    '${formatStockNumber(it.cantidad)} ${it.unidadMedida} × ${formatClp(it.costoUnitario)}',
                                    style: AppTheme.monoStyle.copyWith(color: AppColors.textSecondary),
                                  ),
                                  if (it.lote != null || it.fechaVencimiento != null) ...[
                                    const SizedBox(height: 6),
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 4,
                                      children: [
                                        if (it.lote != null)
                                          AgroStatusBadge(
                                            label: 'Lote ${it.lote}',
                                            tone: AgroBadgeTone.neutral,
                                            compact: true,
                                          ),
                                        if (it.fechaVencimiento != null)
                                          AgroStatusBadge(
                                            label: 'Vence ${it.fechaVencimiento}',
                                            tone: AgroBadgeTone.info,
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
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  formatClp(it.subtotal),
                                  style: AppTheme.monoStyle.copyWith(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.primary,
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Quitar ítem',
                                  onPressed: () {
                                    HapticFeedback.selectionClick();
                                    setState(() => _items.removeAt(idx));
                                  },
                                  icon: const Icon(Icons.delete_outline_rounded, color: AppColors.error),
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    }),
                ],
              ),
            ),

            // Pie con TOTAL COMPRA en CLP y botón Registrar compra en bodega
            Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              decoration: const BoxDecoration(
                color: AppColors.card,
                border: Border(top: BorderSide(color: AppColors.border, width: 1)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'TOTAL COMPRA',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: AppColors.olive,
                          letterSpacing: 0.4,
                        ),
                      ),
                      Text(
                        formatClp(_totalCompra),
                        style: AppTheme.kpiNumberStyle.copyWith(
                          color: AppColors.primary,
                          fontSize: 24,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ElevatedButton.icon(
                    onPressed: _isSaving ? null : _registrarCompra,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.emeraldDark,
                      minimumSize: const Size.fromHeight(52),
                    ),
                    icon: _isSaving
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                          )
                        : const Icon(Icons.check_circle_outline_rounded),
                    label: Text(_isSaving ? 'Registrando compra...' : 'Registrar compra en bodega'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
