import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/constants/app_colors.dart';
import '../../core/database/database_helper.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/agro_header.dart';
import '../../core/widgets/agro_ui_components.dart';
import '../../models/insumo_model.dart';
import '../../models/sync_transaction_model.dart';
import '../../services/auth_service.dart';
import 'identificar_animal_screen.dart';
import 'retiro_success_screen.dart';

class RegistrarRetiroScreen extends StatefulWidget {
  final InsumoModel? preselectedInsumo;
  final String? preselectedDiio;

  const RegistrarRetiroScreen({
    super.key,
    this.preselectedInsumo,
    this.preselectedDiio,
  });

  @override
  State<RegistrarRetiroScreen> createState() => _RegistrarRetiroScreenState();
}

class _RegistrarRetiroScreenState extends State<RegistrarRetiroScreen> {
  List<InsumoModel> _insumos = [];
  InsumoModel? _selectedInsumo;
  double _cantidad = 1.0;
  String _selectedCentroCosto = 'Sala de Ordeña';
  final TextEditingController _cantidadController = TextEditingController(text: '1');
  final TextEditingController _observacionController = TextEditingController();
  bool _isLoading = false;

  bool get _canDiio {
    final rol = AuthService.instance.currentUser?.rol.toUpperCase() ?? '';
    return rol == 'ADMINISTRADOR' || rol == 'OPERARIO_SANITARIO';
  }

  @override
  void initState() {
    super.initState();
    _loadInsumos();
  }

  @override
  void dispose() {
    _cantidadController.dispose();
    _observacionController.dispose();
    super.dispose();
  }

  Future<void> _loadInsumos() async {
    final list = await DatabaseHelper.instance.getAllInsumos();
    if (mounted) {
      setState(() {
        _insumos = list;
        if (widget.preselectedInsumo != null) {
          _selectedInsumo = _insumos.firstWhere(
            (i) => i.id == widget.preselectedInsumo!.id,
            orElse: () => widget.preselectedInsumo!,
          );
        } else if (widget.preselectedDiio != null) {
          final sanitarios = _insumos.where((i) => i.requiresDiio);
          _selectedInsumo = sanitarios.isNotEmpty ? sanitarios.first : (_insumos.isNotEmpty ? _insumos.first : null);
        } else if (_insumos.isNotEmpty) {
          _selectedInsumo = _insumos.first;
        }
      });
    }
  }

  void _setCantidad(double val) {
    final clamped = val.clamp(1.0, 999999.0);
    HapticFeedback.selectionClick();
    setState(() {
      _cantidad = clamped;
      _cantidadController.text = formatStockNumber(clamped);
    });
  }

  Future<void> _continuarOConfirmar() async {
    if (_selectedInsumo == null) return;

    if (_cantidad <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Ingresa una cantidad mayor a 0')),
      );
      return;
    }

    if (_cantidad > _selectedInsumo!.stockActual) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No es posible retirar más stock del disponible.'),
          backgroundColor: AppColors.errorBar,
        ),
      );
      return;
    }

    if (_selectedInsumo!.requiresDiio) {
      if (!_canDiio) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Solo roles Sanitario y Administrador pueden retirar fármacos con DIIO.'),
            backgroundColor: AppColors.errorBar,
          ),
        );
        return;
      }

      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => IdentificarAnimalScreen(
            insumo: _selectedInsumo!,
            cantidad: _cantidad,
            observacion: _observacionController.text.trim(),
            centroCosto: _selectedCentroCosto,
            initialDiio: widget.preselectedDiio,
          ),
        ),
      );
      return;
    }

    setState(() => _isLoading = true);

    final user = AuthService.instance.currentUser;
    final rut = user?.rut ?? '14.821.903-K';
    final stockRestante = _selectedInsumo!.stockActual - _cantidad;

    final stockOk = await DatabaseHelper.instance.descontarStockLocal(_selectedInsumo!.id, _cantidad);
    if (!stockOk) {
      if (mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Stock insuficiente.'), backgroundColor: AppColors.errorBar),
        );
      }
      return;
    }

    final transaccion = SyncTransactionModel(
      insumoId: _selectedInsumo!.id,
      insumoCodigo: _selectedInsumo!.codigo,
      insumoNombre: _selectedInsumo!.nombre,
      tipoMovimiento: 'EGRESO',
      cantidad: _cantidad,
      unidadMedida: _selectedInsumo!.unidadMedida,
      observacion: _observacionController.text.trim().isEmpty
          ? _selectedCentroCosto
          : _observacionController.text.trim(),
      centroCosto: _selectedCentroCosto,
      lote: _selectedInsumo!.lote,
      diio: null,
      rutUsuario: rut,
      syncStatus: 'PENDIENTE',
      stockResultante: stockRestante,
    );

    await DatabaseHelper.instance.encolarTransaccion(transaccion);
    HapticFeedback.heavyImpact();

    if (!mounted) return;
    setState(() => _isLoading = false);

    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => RetiroSuccessScreen(
          transaccion: transaccion,
          stockRestante: stockRestante,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final insumo = _selectedInsumo;
    final exigeDiio = insumo?.requiresDiio ?? false;
    final stockDisp = insumo?.stockActual ?? 0.0;
    final stockDespues = stockDisp - _cantidad;
    final isExceeded = _cantidad > stockDisp;
    final unidad = insumo?.unidadMedida ?? 'unidades';

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            AgroHeader(
              title: 'Registrar salida',
              subtitle: exigeDiio ? 'Paso 1 de 2 · Exige DIIO' : 'Consumo de bodega',
              onBack: () => Navigator.of(context).pop(),
            ),

            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_insumos.length > 1) ...[
                      const Text('Producto', style: AppTheme.sectionLabelStyle),
                      const SizedBox(height: 6),
                      DropdownButtonFormField<InsumoModel>(
                        value: _selectedInsumo,
                        isExpanded: true,
                        items: _insumos.map((i) {
                          return DropdownMenuItem(
                            value: i,
                            child: Text(
                              '${i.nombre} (${formatStockNumber(i.stockActual)} ${i.unidadMedida})',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
                            ),
                          );
                        }).toList(),
                        onChanged: (val) {
                          if (val != null) setState(() => _selectedInsumo = val);
                        },
                      ),
                      const SizedBox(height: 12),
                    ],

                    if (insumo != null)
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppColors.card,
                          borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Row(
                          children: [
                            AgroCategoryIcon(categoria: insumo.categoria, size: 44),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(insumo.nombre, style: AppTheme.itemTitleStyle),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${insumo.codigo} · ${insumo.bodega.replaceAll("Bodega ", "")}${insumo.lote != null ? " · Lote ${insumo.lote}" : ""}',
                                    style: AppTheme.metadataStyle,
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Disponible: ${formatStockNumber(stockDisp)} $unidad',
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.primary,
                                      fontFeatures: [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (exigeDiio)
                              const AgroStatusBadge(label: 'DIIO', tone: AgroBadgeTone.info),
                          ],
                        ),
                      ),
                    const SizedBox(height: 14),

                    const Text('Cantidad', style: AppTheme.sectionLabelStyle),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        SizedBox(
                          width: 60,
                          height: 60,
                          child: OutlinedButton(
                            onPressed: () => _setCantidad(_cantidad - 1),
                            style: OutlinedButton.styleFrom(padding: EdgeInsets.zero),
                            child: const Icon(Icons.remove_rounded, size: 26),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: SizedBox(
                            height: 60,
                            child: TextField(
                              controller: _cantidadController,
                              textAlign: TextAlign.center,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              style: const TextStyle(
                                fontSize: 28,
                                fontWeight: FontWeight.w800,
                                color: AppColors.textPrimary,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                              onChanged: (v) {
                                final p = double.tryParse(v.replaceAll(',', '.'));
                                if (p != null && p >= 0) setState(() => _cantidad = p);
                              },
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        SizedBox(
                          width: 60,
                          height: 60,
                          child: OutlinedButton(
                            onPressed: () => _setCantidad(_cantidad + 1),
                            style: OutlinedButton.styleFrom(padding: EdgeInsets.zero),
                            child: const Icon(Icons.add_rounded, size: 26),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    Row(
                      children: [1, 5, 10, 25].map((inc) {
                        return Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 3),
                            child: OutlinedButton(
                              onPressed: () => _setCantidad(_cantidad + inc),
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, 42),
                                padding: EdgeInsets.zero,
                                side: const BorderSide(color: AppColors.inputBorder),
                                foregroundColor: AppColors.textPrimary,
                              ),
                              child: Text('+$inc', style: const TextStyle(fontWeight: FontWeight.w700)),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),

                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: isExceeded ? AppColors.errorLight : AppColors.oliveLight,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isExceeded ? AppColors.errorBorder : AppColors.successBorder,
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            isExceeded ? 'Supera el stock disponible' : 'Stock resultante',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: isExceeded ? AppColors.error : AppColors.success,
                            ),
                          ),
                          Text(
                            '${formatStockNumber(stockDespues)} $unidad',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: isExceeded ? AppColors.error : AppColors.primary,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    const Text('Destino / Centro de costo', style: AppTheme.sectionLabelStyle),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: kCentrosDeCostoLecheria.map((cc) {
                        return AgroFilterChipPill(
                          label: cc,
                          selected: _selectedCentroCosto == cc,
                          onTap: () => setState(() => _selectedCentroCosto = cc),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 14),

                    const Text('Observación (opcional)', style: AppTheme.sectionLabelStyle),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _observacionController,
                      decoration: InputDecoration(
                        hintText: exigeDiio ? 'Ej. Tratamiento antiparasitario' : 'Ej. Ordeña AM',
                      ),
                    ),
                    const SizedBox(height: 22),

                    ElevatedButton(
                      onPressed: (_isLoading || isExceeded) ? null : _continuarOConfirmar,
                      child: _isLoading
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                            )
                          : Text(exigeDiio ? 'Continuar a DIIO' : 'Confirmar salida'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
