import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/constants/app_colors.dart';
import '../../core/database/database_helper.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/agro_ui_components.dart';
import '../../services/auth_service.dart';
import '../../services/sync_service.dart';
import '../home/main_navigation_screen.dart';
import 'widgets/agrostock_logo.dart';
import 'widgets/numeric_keypad.dart';
import 'widgets/pin_dots_indicator.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final TextEditingController _rutController = TextEditingController(text: '14.821.903-K');
  String _pin = '';
  bool _isPinVisible = false;
  bool _isLoading = false;
  bool _isOnline = true;
  String? _errorMessage;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;

  static const List<({String label, String rut})> _demoProfiles = [
    (label: 'Bodega', rut: '16.222.333-4'),
    (label: 'Operario', rut: '14.821.903-K'),
    (label: 'Sanitario', rut: '17.333.444-5'),
    (label: 'Admin', rut: '15.111.222-3'),
  ];

  @override
  void initState() {
    super.initState();
    _rutController.addListener(_onRutChanged);
    _checkConnectivity();
    try {
      _connectivitySub = Connectivity().onConnectivityChanged.listen((results) {
        if (mounted) {
          setState(() {
            _isOnline = results.any((r) => r != ConnectivityResult.none);
          });
        }
      });
    } catch (_) {}
  }

  void _onRutChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _checkConnectivity() async {
    try {
      final results = await Connectivity().checkConnectivity();
      if (mounted) {
        setState(() {
          _isOnline = results.any((r) => r != ConnectivityResult.none);
        });
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _connectivitySub?.cancel();
    _rutController.removeListener(_onRutChanged);
    _rutController.dispose();
    super.dispose();
  }

  bool _esRutValidoModulo11(String rawRut) {
    final clean = rawRut.toUpperCase().replaceAll(RegExp(r'[^0-9K]'), '');
    if (clean.length < 7) return false;
    final body = clean.substring(0, clean.length - 1);
    final dv = clean.substring(clean.length - 1);
    if (int.tryParse(body) == null) return false;

    int sum = 0;
    int factor = 2;
    for (int i = body.length - 1; i >= 0; i--) {
      sum += int.parse(body[i]) * factor;
      factor = factor == 7 ? 2 : factor + 1;
    }
    final mod = 11 - (sum % 11);
    final expectedDv = mod == 11 ? '0' : (mod == 10 ? 'K' : mod.toString());
    return dv == expectedDv;
  }

  void _onDigitPressed(String digit) {
    if (_pin.length < 6) {
      HapticFeedback.lightImpact();
      setState(() {
        _pin += digit;
        _errorMessage = null;
      });
      if (_pin.length == 6) {
        _login();
      }
    }
  }

  void _onBackspace() {
    if (_pin.isNotEmpty) {
      HapticFeedback.selectionClick();
      setState(() {
        _pin = _pin.substring(0, _pin.length - 1);
        _errorMessage = null;
      });
    }
  }

  void _onClearPin() {
    if (_pin.isNotEmpty || _errorMessage != null) {
      HapticFeedback.selectionClick();
      setState(() {
        _pin = '';
        _errorMessage = null;
      });
    }
  }

  void _selectDemoProfile(String rut) {
    HapticFeedback.selectionClick();
    setState(() {
      _rutController.text = rut;
      _pin = '123456';
      _errorMessage = null;
    });
    _login();
  }

  Future<void> _login() async {
    if (_pin.length < 6) {
      setState(() {
        _errorMessage = 'Ingresa los 6 dígitos de tu PIN';
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      await AuthService.instance.loginWithRutAndPin(
        rut: _rutController.text,
        pin: _pin,
      );
      HapticFeedback.heavyImpact();

      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const MainNavigationScreen()),
      );
    } catch (e) {
      setState(() {
        _errorMessage = e.toString().replaceAll('Exception: ', '');
      });
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _abrirModalCrearCuenta() async {
    final rutCtrl = TextEditingController();
    final nombreCtrl = TextEditingController();
    final pinCtrl = TextEditingController();
    String rolSolicitado = 'OPERARIO';

    try {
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
                          const Expanded(
                            child: Text(
                              'Solicitar creación de cuenta',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.of(ctx).pop(),
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                      const Text(
                        'Tu cuenta quedará pendiente hasta que el Administrador la apruebe en el panel de Administración.',
                        style: AppTheme.metadataStyle,
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: rutCtrl,
                        decoration: const InputDecoration(labelText: 'RUT (Ej: 22.222.222-2)'),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: nombreCtrl,
                        decoration: const InputDecoration(labelText: 'Nombre completo'),
                      ),
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String>(
                        initialValue: rolSolicitado,
                        decoration: const InputDecoration(labelText: 'Rol solicitado'),
                        items: const [
                          DropdownMenuItem(value: 'OPERARIO', child: Text('Operario de terreno')),
                          DropdownMenuItem(value: 'OPERARIO_SANITARIO', child: Text('Operario Sanitario (DIIO)')),
                          DropdownMenuItem(value: 'ASISTENTE_BODEGA', child: Text('Bodeguero / Asistente')),
                        ],
                        onChanged: (v) {
                          if (v != null) setModalState(() => rolSolicitado = v);
                        },
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: pinCtrl,
                        keyboardType: TextInputType.number,
                        maxLength: 6,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        obscureText: true,
                        decoration: const InputDecoration(labelText: 'PIN de 6 dígitos'),
                      ),
                      const SizedBox(height: 12),
                      ElevatedButton(
                        onPressed: () async {
                          final rut = rutCtrl.text.trim();
                          final nombre = nombreCtrl.text.trim();
                          final pin = pinCtrl.text.trim();
                          if (rut.isEmpty ||
                              nombre.isEmpty ||
                              !RegExp(r'^\d{6}$').hasMatch(pin)) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Completa RUT, nombre y un PIN numérico de 6 dígitos.'),
                              ),
                            );
                            return;
                          }
                          final remoto = await SyncService.instance.solicitarCuentaRemota(
                            rut: rut,
                            nombre: nombre,
                            rol: rolSolicitado,
                            pin: pin,
                          );
                          if (remoto.statusCode != null && remoto.statusCode! >= 400) {
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(remoto.message),
                                  backgroundColor: AppColors.errorBar,
                                ),
                              );
                            }
                            return;
                          }
                          await DatabaseHelper.instance.registrarSolicitudCuentaLocal(
                            rut: rut,
                            nombre: nombre,
                            rol: rolSolicitado,
                            pin: pin,
                          );
                          if (ctx.mounted) Navigator.of(ctx).pop();
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  remoto.ok
                                      ? 'Solicitud enviada · Pendiente de aprobación del Administrador.'
                                      : 'Solicitud guardada localmente · ${remoto.message}',
                                ),
                                backgroundColor: AppColors.emeraldDark,
                              ),
                            );
                          }
                        },
                        child: const Text('Enviar solicitud de cuenta'),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      );
    } finally {
      rutCtrl.dispose();
      nombreCtrl.dispose();
      pinCtrl.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final rutValido = _esRutValidoModulo11(_rutController.text);

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Center(child: AgroStockLogo(height: 92)),
                  const SizedBox(height: 8),

                  // Badge Modo Online · Listo Offline
                  Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: _isOnline ? AppColors.successLight : AppColors.warningLight,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: _isOnline ? AppColors.successBorder : AppColors.warningBorder,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: _isOnline ? AppColors.emerald : AppColors.warningAccent,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              _isOnline
                                  ? 'Modo Online · Listo Offline'
                                  : 'Modo Offline · Listo Offline',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: _isOnline ? AppColors.success : AppColors.warning,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Perfiles rápidos demo (PIN 123456)
                  if (kDebugMode) ...[
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (int i = 0; i < _demoProfiles.length; i++) ...[
                            if (i > 0) const SizedBox(width: 6),
                            _buildQuickRoleChip(_demoProfiles[i].label, _demoProfiles[i].rut),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],

                  // Tarjeta RUT + PIN
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.card,
                      borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                      border: Border.all(color: AppColors.border, width: 1),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text('RUT', style: AppTheme.sectionLabelStyle),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _rutController,
                          style: AppTheme.monoStyle.copyWith(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                          decoration: const InputDecoration(hintText: '12.345.678-5'),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Icon(
                              rutValido ? Icons.check_circle_rounded : Icons.info_outline_rounded,
                              size: 15,
                              color: rutValido ? AppColors.emerald : AppColors.textSecondary,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                rutValido
                                    ? 'RUT válido (módulo 11)'
                                    : 'Formato RUT chileno (cálculo módulo 11)',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: rutValido ? AppColors.success : AppColors.textSecondary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        const Text('PIN de 6 dígitos', style: AppTheme.sectionLabelStyle),
                        const SizedBox(height: 8),
                        LayoutBuilder(
                          builder: (context, constraints) {
                            final indicator = PinDotsIndicator(
                              pin: _pin,
                              maxLength: 6,
                              isVisible: _isPinVisible,
                              onToggleVisibility: () {
                                HapticFeedback.selectionClick();
                                setState(() => _isPinVisible = !_isPinVisible);
                              },
                            );
                            if (constraints.maxWidth < 300) {
                              return FittedBox(
                                fit: BoxFit.scaleDown,
                                child: SizedBox(width: 300, child: indicator),
                              );
                            }
                            return indicator;
                          },
                        ),
                        const SizedBox(height: 8),
                        if (_errorMessage != null)
                          Text(
                            _errorMessage!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AppColors.error,
                            ),
                          )
                        else
                          const Text(
                            'Funciona sin conexión · 5 intentos fallidos bloquean 5 min',
                            textAlign: TextAlign.center,
                            style: AppTheme.metadataStyle,
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Teclado Numérico reutilizable (>= 48dp por tecla)
                  NumericKeypad(
                    onDigitPress: _onDigitPressed,
                    onClear: _onClearPin,
                    onBackspace: _onBackspace,
                  ),
                  const SizedBox(height: 14),

                  ElevatedButton(
                    onPressed: _isLoading ? null : _login,
                    child: _isLoading
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5),
                          )
                        : const Text('Ingresar'),
                  ),
                  const SizedBox(height: 8),

                  TextButton(
                    onPressed: _abrirModalCrearCuenta,
                    child: const Text('Solicitar creación de cuenta'),
                  ),
                  const SizedBox(height: 4),

                  const Text(
                    '¿Olvidaste tu PIN? Solicita reinicio al Administrador',
                    textAlign: TextAlign.center,
                    style: AppTheme.metadataStyle,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildQuickRoleChip(String label, String rut) {
    final isSelected = _rutController.text.trim() == rut;
    return AgroFilterChipPill(
      label: label,
      selected: isSelected,
      onTap: () => _selectDemoProfile(rut),
    );
  }
}
