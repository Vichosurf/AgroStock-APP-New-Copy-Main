import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/constants/app_colors.dart';
import '../../core/database/database_helper.dart';
import '../../core/state/agro_data_bus.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/agro_ui_components.dart';
import '../../models/sync_transaction_model.dart';
import '../retiros/registrar_retiro_screen.dart';

/// Control DIIO SAG con detección offline de Período de Resguardo de Leche
/// para cumplimiento sanitario en lechería.
class FichaAnimalScreen extends StatefulWidget {
  final String? initialDiio;

  const FichaAnimalScreen({super.key, this.initialDiio});

  @override
  State<FichaAnimalScreen> createState() => _FichaAnimalScreenState();
}

class _FichaAnimalScreenState extends State<FichaAnimalScreen> {
  late final TextEditingController _diioController;
  List<Map<String, dynamic>> _animales = [];
  Map<String, dynamic>? _animalActual;
  List<SyncTransactionModel> _tratamientos = [];
  Map<String, dynamic>? _resguardoActivo;

  @override
  void initState() {
    super.initState();
    final initialFormatted = DatabaseHelper.instance.formatDiioDisplay(
      widget.initialDiio ?? '152034871',
    );
    _diioController = TextEditingController(text: initialFormatted);
    _diioController.addListener(_consultarFicha);
    AgroDataBus.instance.version.addListener(_cargarAnimales);
    _cargarAnimales();
  }

  @override
  void dispose() {
    AgroDataBus.instance.version.removeListener(_cargarAnimales);
    _diioController.removeListener(_consultarFicha);
    _diioController.dispose();
    super.dispose();
  }

  Future<void> _cargarAnimales() async {
    final list = await DatabaseHelper.instance.getAllAnimales();
    if (mounted) {
      setState(() => _animales = list);
    }
    await _consultarFicha();
  }

  Future<void> _consultarFicha() async {
    final rawText = _diioController.text;
    final found = await DatabaseHelper.instance.buscarAnimalPorDiio(rawText);
    final movs = await DatabaseHelper.instance.getMovimientosPorDiio(rawText);
    final resguardos = await DatabaseHelper.instance.getAnimalesEnResguardoLeche();
    final digits = DatabaseHelper.instance.normalizeDiioDigits(rawText);

    Map<String, dynamic>? activeHold;
    for (final r in resguardos) {
      if (r['diio_digits'] == digits) {
        activeHold = r;
        break;
      }
    }

    if (mounted) {
      setState(() {
        _animalActual = found;
        _tratamientos = movs;
        _resguardoActivo = activeHold;
      });
    }
  }

  String _formatFechaHora(String iso) {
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

  String _formatFechaCorta(DateTime dt) {
    final dd = dt.day.toString().padLeft(2, '0');
    final mm = dt.month.toString().padLeft(2, '0');
    return '$dd-$mm-${dt.year}';
  }

  @override
  Widget build(BuildContext context) {
    final animal = _animalActual;
    final isActive = animal != null && animal['estado'] == 'ACTIVO';
    final digits = DatabaseHelper.instance.normalizeDiioDigits(_diioController.text);
    final diioFormatted = DatabaseHelper.instance.formatDiioDisplay(
      digits.isNotEmpty ? digits : _diioController.text,
    );
    final diioCanonical = digits.isEmpty ? 'CL-—' : 'CL-$digits';

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            // Header limpio Stitch con título Control DIIO SAG + badge Trazabilidad
            Container(
              decoration: const BoxDecoration(
                color: AppColors.card,
                border: Border(
                  bottom: BorderSide(color: AppColors.border, width: 1),
                ),
              ),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Row(
                children: [
                  if (Navigator.of(context).canPop()) ...[
                    InkWell(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        Navigator.of(context).pop();
                      },
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: AppColors.surfaceSubtle,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: const Icon(
                          Icons.arrow_back_ios_new_rounded,
                          color: AppColors.textPrimary,
                          size: 18,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Control DIIO SAG',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTheme.screenTitleStyle,
                        ),
                        SizedBox(height: 1),
                        Text(
                          'Identificador oficial bovino (9 dígitos)',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTheme.metadataStyle,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  const AgroStatusBadge(
                    label: 'Trazabilidad',
                    tone: AgroBadgeTone.info,
                    icon: Icons.verified_outlined,
                    compact: true,
                  ),
                ],
              ),
            ),

            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(AppTheme.screenPadding),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Buscador DIIO real (9 dígitos)
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppColors.card,
                        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text('BUSCAR ARETE DIIO', style: AppTheme.sectionLabelStyle),
                              Text(
                                '${digits.length.clamp(0, 9)}/9 dígitos',
                                style: AppTheme.monoStyle.copyWith(
                                  fontSize: 12,
                                  color: digits.length == 9 ? AppColors.success : AppColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _diioController,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.allow(RegExp(r'[0-9\s\-CLcl]')),
                              LengthLimitingTextInputFormatter(15),
                            ],
                            style: AppTheme.monoStyle.copyWith(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                            decoration: InputDecoration(
                              hintText: '152 034 871 (9 dígitos)',
                              prefixIcon: const Icon(Icons.qr_code_scanner_rounded, color: AppColors.primary),
                              suffixIcon: _diioController.text.isNotEmpty
                                  ? IconButton(
                                      tooltip: 'Limpiar DIIO',
                                      onPressed: () => _diioController.clear(),
                                      icon: const Icon(Icons.clear_rounded, color: AppColors.textMuted),
                                    )
                                  : null,
                            ),
                          ),
                          if (_animales.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            SizedBox(
                              height: 40,
                              child: ListView.separated(
                                scrollDirection: Axis.horizontal,
                                itemCount: _animales.length,
                                separatorBuilder: (_, __) => const SizedBox(width: 8),
                                itemBuilder: (context, idx) {
                                  final a = _animales[idx];
                                  final rawDigits = DatabaseHelper.instance.normalizeDiioDigits(
                                    a['diio'].toString(),
                                  );
                                  final formatted = DatabaseHelper.instance.formatDiioDisplay(rawDigits);
                                  final isSelected = digits == rawDigits;
                                  return AgroFilterChipPill(
                                    label: 'CL-$rawDigits',
                                    selected: isSelected,
                                    onTap: () => _diioController.text = formatted,
                                  );
                                },
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Banner dinámico de resguardo / ordeña
                    if (isActive) ...[
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: _resguardoActivo != null
                              ? AppColors.warningLight
                              : AppColors.successLight,
                          borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                          border: Border.all(
                            color: _resguardoActivo != null
                                ? AppColors.warningBorder
                                : AppColors.successBorder,
                            width: 1.2,
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              _resguardoActivo != null
                                  ? Icons.warning_amber_rounded
                                  : Icons.verified_rounded,
                              color: _resguardoActivo != null ? AppColors.warning : AppColors.success,
                              size: 26,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _resguardoActivo != null
                                        ? 'EN RESGUARDO DE LECHE (${_resguardoActivo!['dias_restantes']} días)'
                                        : 'APTA PARA ORDEÑA',
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w800,
                                      color: _resguardoActivo != null
                                          ? AppColors.warning
                                          : AppColors.success,
                                      fontFeatures: const [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    _resguardoActivo != null
                                        ? 'Tratada con ${_resguardoActivo!['insumo_nombre']} · Liberación: ${_formatFechaCorta(_resguardoActivo!['fin_resguardo'] as DateTime)}'
                                        : 'Sin períodos de resguardo lácteo activos para este DIIO.',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: _resguardoActivo != null
                                          ? AppColors.warning
                                          : AppColors.success,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],

                    // Tarjeta ficha del animal (CL-XXXXXXXXX, raza, estado ACTIVO/INACTIVO, lote/sector)
                    Container(
                      padding: const EdgeInsets.all(AppTheme.cardPadding),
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
                              Container(
                                width: 44,
                                height: 44,
                                decoration: BoxDecoration(
                                  color: isActive ? AppColors.successLight : AppColors.warningLight,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Icon(
                                  Icons.pets_rounded,
                                  color: isActive ? AppColors.success : AppColors.warning,
                                  size: 22,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      diioCanonical,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTheme.monoStyle.copyWith(
                                        fontSize: 17,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      animal != null
                                          ? (animal['raza'] ?? 'Holstein Friesian').toString()
                                          : (digits.length == 9
                                              ? 'DIIO no registrado en maestro local'
                                              : 'Ingresa los 9 dígitos del arete SAG'),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTheme.metadataStyle,
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              AgroStatusBadge(
                                label: animal == null
                                    ? 'NO REGISTRADO'
                                    : (isActive ? 'ACTIVO' : 'INACTIVO'),
                                tone: animal == null
                                    ? AgroBadgeTone.critical
                                    : (isActive ? AgroBadgeTone.optimal : AgroBadgeTone.warning),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          const Divider(height: 1),
                          const SizedBox(height: 10),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(
                                Icons.location_on_outlined,
                                size: 17,
                                color: AppColors.textSecondary,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  animal != null
                                      ? 'Lote / Sector: ${animal['lote']}'
                                      : 'Sincroniza el maestro de animales o verifica el arete ingresado.',
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w500,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Lista Tratamientos aplicados
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Tratamientos aplicados', style: AppTheme.sectionLabelStyle),
                        Text(
                          '${_tratamientos.length}',
                          style: AppTheme.monoStyle.copyWith(
                            fontSize: 12.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),

                    if (_tratamientos.isEmpty)
                      const AgroEmptyState(
                        icon: Icons.vaccines_outlined,
                        title: 'Sin tratamientos registrados',
                        subtitle: 'Cuando apliques fármacos sanitarios a este DIIO quedarán trazados aquí.',
                      )
                    else
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                        decoration: BoxDecoration(
                          color: AppColors.card,
                          borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Column(
                          children: [
                            for (int i = 0; i < _tratamientos.length; i++) ...[
                              if (i > 0) const Divider(height: 1),
                              Padding(
                                padding: const EdgeInsets.symmetric(vertical: 12),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 40,
                                      height: 40,
                                      decoration: BoxDecoration(
                                        color: AppColors.infoLight,
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: const Icon(
                                        Icons.vaccines_outlined,
                                        color: AppColors.info,
                                        size: 20,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            _tratamientos[i].insumoNombre,
                                            style: const TextStyle(
                                              fontSize: 14.5,
                                              fontWeight: FontWeight.w700,
                                              color: AppColors.textPrimary,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            '${_formatFechaHora(_tratamientos[i].fechaLocal)}'
                                            '${_tratamientos[i].lote != null ? " · Lote ${_tratamientos[i].lote}" : ""}'
                                            '${_tratamientos[i].centroCosto != null ? " · ${_tratamientos[i].centroCosto}" : ""}',
                                            style: AppTheme.metadataStyle,
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      '${formatStockNumber(_tratamientos[i].cantidad)} ${_tratamientos[i].unidadMedida}',
                                      style: const TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w800,
                                        color: AppColors.textPrimary,
                                        fontFeatures: [FontFeature.tabularFigures()],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    const SizedBox(height: 20),

                    // Botón Registrar tratamiento a este DIIO
                    ElevatedButton.icon(
                      onPressed: isActive && digits.length == 9
                          ? () {
                              HapticFeedback.selectionClick();
                              Navigator.of(context)
                                  .push(
                                    MaterialPageRoute(
                                      builder: (_) => RegistrarRetiroScreen(
                                        preselectedDiio: diioFormatted,
                                      ),
                                    ),
                                  )
                                  .then((_) => _consultarFicha());
                            }
                          : null,
                      icon: const Icon(Icons.vaccines_outlined, size: 20),
                      label: const Text('Registrar tratamiento a este DIIO'),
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
