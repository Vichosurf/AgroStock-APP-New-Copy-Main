import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/constants/app_colors.dart';
import '../../core/database/database_helper.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/agro_header.dart';
import '../../models/insumo_model.dart';
import '../../models/sync_transaction_model.dart';
import '../../services/auth_service.dart';
import 'retiro_success_screen.dart';

class IdentificarAnimalScreen extends StatefulWidget {
  final InsumoModel insumo;
  final double cantidad;
  final String observacion;
  final String? centroCosto;
  final String? initialDiio;

  const IdentificarAnimalScreen({
    super.key,
    required this.insumo,
    required this.cantidad,
    required this.observacion,
    this.centroCosto,
    this.initialDiio,
  });

  @override
  State<IdentificarAnimalScreen> createState() => _IdentificarAnimalScreenState();
}

class _IdentificarAnimalScreenState extends State<IdentificarAnimalScreen> {
  late final TextEditingController _diioController;
  Map<String, dynamic>? _animalEncontrado;
  List<Map<String, dynamic>> _catalogoAnimales = [];
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _diioController = TextEditingController(
      text: widget.initialDiio ?? '152 034 871',
    );
    _cargarMaestroYValidar();
    _diioController.addListener(_validarDiioEnMaestro);
  }

  @override
  void dispose() {
    _diioController.dispose();
    super.dispose();
  }

  Future<void> _cargarMaestroYValidar() async {
    final list = await DatabaseHelper.instance.getAllAnimales();
    if (mounted) {
      setState(() => _catalogoAnimales = list);
    }
    await _validarDiioEnMaestro();
  }

  Future<void> _validarDiioEnMaestro() async {
    final found = await DatabaseHelper.instance.buscarAnimalPorDiio(_diioController.text);
    if (mounted) {
      setState(() => _animalEncontrado = found);
    }
  }

  bool get _esDiioValidoYActivo {
    if (_animalEncontrado == null) return false;
    return (_animalEncontrado!['estado'] ?? '').toString().toUpperCase() == 'ACTIVO';
  }

  Future<void> _confirmarRetiroConDiio() async {
    if (!_esDiioValidoYActivo || _isSaving) return;

    setState(() => _isSaving = true);

    final user = AuthService.instance.currentUser;
    final rut = user?.rut ?? '17.333.444-5';
    final stockRestante = widget.insumo.stockActual - widget.cantidad;

    final ok = await DatabaseHelper.instance.descontarStockLocal(
      widget.insumo.id,
      widget.cantidad,
    );

    if (!ok) {
      if (mounted) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Stock insuficiente.'), backgroundColor: AppColors.errorBar),
        );
      }
      return;
    }

    final formattedDiio = DatabaseHelper.instance.formatDiioDisplay(_diioController.text);
    final tx = SyncTransactionModel(
      insumoId: widget.insumo.id,
      insumoCodigo: widget.insumo.codigo,
      insumoNombre: widget.insumo.nombre,
      tipoMovimiento: 'EGRESO',
      cantidad: widget.cantidad,
      unidadMedida: widget.insumo.unidadMedida,
      observacion: widget.observacion.isEmpty ? 'Tratamiento sanitario con DIIO' : widget.observacion,
      centroCosto: widget.centroCosto ?? 'Clínica / Manga',
      lote: widget.insumo.lote,
      diio: formattedDiio,
      rutUsuario: rut,
      syncStatus: 'PENDIENTE',
      stockResultante: stockRestante,
    );

    await DatabaseHelper.instance.encolarTransaccion(tx);
    HapticFeedback.heavyImpact();

    if (!mounted) return;
    setState(() => _isSaving = false);

    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(
        builder: (_) => RetiroSuccessScreen(
          transaccion: tx,
          stockRestante: stockRestante,
        ),
      ),
      (route) => route.isFirst,
    );
  }

  @override
  Widget build(BuildContext context) {
    final digits = DatabaseHelper.instance.normalizeDiioDigits(_diioController.text);
    final animal = _animalEncontrado;
    final isInactive = animal != null && animal['estado'] != 'ACTIVO';

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            AgroHeader(
              title: 'Identificar animal',
              subtitle: 'Paso 2 de 2 · Validación DIIO SAG',
              onBack: () => Navigator.of(context).pop(),
            ),

            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Visor de Escáner DIIO
                    Container(
                      height: 185,
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Stack(
                        children: [
                          Positioned(left: 18, top: 18, child: _buildCorner(top: true, left: true)),
                          Positioned(right: 18, top: 18, child: _buildCorner(top: true, left: false)),
                          Positioned(left: 18, bottom: 18, child: _buildCorner(top: false, left: true)),
                          Positioned(right: 18, bottom: 18, child: _buildCorner(top: false, left: false)),
                          Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.qr_code_scanner_rounded, color: AppColors.emerald, size: 36),
                                const SizedBox(height: 8),
                                const Text(
                                  'Apunta la cámara al arete DIIO o usa bastón RFID',
                                  style: TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600),
                                ),
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 6,
                                  children: _catalogoAnimales.map((a) {
                                    final d = DatabaseHelper.instance.formatDiioDisplay(a['diio'].toString());
                                    final act = a['estado'] == 'ACTIVO';
                                    return ActionChip(
                                      backgroundColor: act ? const Color(0xFF1E293B) : const Color(0xFF334155),
                                      side: BorderSide(
                                        color: act ? AppColors.emerald : AppColors.warningBorder,
                                      ),
                                      label: Text(
                                        d,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: act ? const Color(0xFF6EE7B7) : AppColors.warningBorder,
                                          fontFeatures: const [FontFeature.tabularFigures()],
                                        ),
                                      ),
                                      onPressed: () {
                                        HapticFeedback.mediumImpact();
                                        _diioController.text = d;
                                      },
                                    );
                                  }).toList(),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    const Text('O escribe el DIIO (9 dígitos)', style: AppTheme.sectionLabelStyle),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _diioController,
                      keyboardType: TextInputType.number,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.0,
                        color: AppColors.textPrimary,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                      decoration: const InputDecoration(hintText: '152 034 871'),
                    ),
                    const SizedBox(height: 12),

                    // Validación maestro local
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: _esDiioValidoYActivo
                            ? AppColors.successLight
                            : (isInactive ? AppColors.warningLight : AppColors.errorLight),
                        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                        border: Border.all(
                          color: _esDiioValidoYActivo
                              ? AppColors.successBorder
                              : (isInactive ? AppColors.warningBorder : AppColors.errorBorder),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            _esDiioValidoYActivo
                                ? Icons.check_circle_rounded
                                : (isInactive ? Icons.block_rounded : Icons.error_outline_rounded),
                            color: _esDiioValidoYActivo
                                ? AppColors.success
                                : (isInactive ? AppColors.warning : AppColors.error),
                            size: 24,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _esDiioValidoYActivo
                                      ? 'DIIO válido y activo'
                                      : (isInactive ? 'Animal inactivo: bloqueado' : 'No existe en el maestro: bloqueado'),
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: _esDiioValidoYActivo
                                        ? AppColors.success
                                        : (isInactive ? AppColors.warning : AppColors.error),
                                  ),
                                ),
                                Text(
                                  _esDiioValidoYActivo
                                      ? '${animal!['raza']} · ${animal['lote']}'
                                      : (isInactive
                                          ? 'El animal figura dado de baja en el predio.'
                                          : (digits.isEmpty
                                              ? 'Ingresa un arete DIIO de 9 dígitos.'
                                              : 'El DIIO $digits no está registrado en el maestro local.')),
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: _esDiioValidoYActivo
                                        ? AppColors.success
                                        : (isInactive ? AppColors.warning : AppColors.error),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),

                    if (_esDiioValidoYActivo && widget.insumo.diasResguardoLeche > 0) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppColors.warningLight,
                          borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                          border: Border.all(color: AppColors.warningBorder),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.medical_information_outlined, color: AppColors.warning, size: 22),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Período de resguardo de leche: ${widget.insumo.diasResguardoLeche} días tras la aplicación de ${widget.insumo.nombre}.',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.warning,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 22),

                    ElevatedButton(
                      onPressed: (_esDiioValidoYActivo && !_isSaving) ? _confirmarRetiroConDiio : null,
                      child: _isSaving
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                            )
                          : const Text('Confirmar retiro sanitario'),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'El botón se habilita solo con un DIIO activo validado contra el maestro local.',
                      textAlign: TextAlign.center,
                      style: AppTheme.metadataStyle,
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

  Widget _buildCorner({required bool top, required bool left}) {
    const side = BorderSide(color: AppColors.emerald, width: 3.5);
    return Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(
        border: Border(
          top: top ? side : BorderSide.none,
          bottom: !top ? side : BorderSide.none,
          left: left ? side : BorderSide.none,
          right: !left ? side : BorderSide.none,
        ),
      ),
    );
  }
}
