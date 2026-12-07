import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/constants/app_colors.dart';
import '../../core/database/database_helper.dart';
import '../../core/state/agro_data_bus.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/agro_header.dart';
import '../../core/widgets/agro_ui_components.dart';
import '../../services/auth_service.dart';
import '../../services/sync_service.dart';
import '../admin/admin_reportes_screen.dart';
import '../alertas/control_alertas_screen.dart';
import '../auth/login_screen.dart';

class PerfilScreen extends StatefulWidget {
  const PerfilScreen({super.key});

  @override
  State<PerfilScreen> createState() => _PerfilScreenState();
}

class _PerfilScreenState extends State<PerfilScreen> {
  bool _isSyncing = false;
  bool _isOnline = true;
  StreamSubscription<List<ConnectivityResult>>? _connSub;

  @override
  void initState() {
    super.initState();
    _checkInitialConn();
    _connSub = Connectivity().onConnectivityChanged.listen((results) {
      if (mounted) {
        setState(() => _isOnline = results.any((r) => r != ConnectivityResult.none));
      }
    });
  }

  @override
  void dispose() {
    _connSub?.cancel();
    super.dispose();
  }

  Future<void> _checkInitialConn() async {
    try {
      final results = await Connectivity().checkConnectivity();
      if (mounted) {
        setState(() => _isOnline = results.any((r) => r != ConnectivityResult.none));
      }
    } catch (_) {}
  }

  ({String label, AgroBadgeTone tone}) _unifiedRoleBadge(String? rawRol) {
    switch ((rawRol ?? '').toUpperCase()) {
      case 'ADMINISTRADOR':
        return (label: 'Administrador', tone: AgroBadgeTone.warning);
      case 'ASISTENTE_BODEGA':
        return (label: 'Bodeguero', tone: AgroBadgeTone.optimal);
      case 'OPERARIO_SANITARIO':
        return (label: 'Operario Sanitario', tone: AgroBadgeTone.info);
      default:
        return (label: 'Operario', tone: AgroBadgeTone.neutral);
    }
  }

  Future<void> _manualSync() async {
    if (_isSyncing) return;
    HapticFeedback.mediumImpact();
    setState(() => _isSyncing = true);

    final res = await SyncService.instance.sincronizarColaPendiente();
    await SyncService.instance.sincronizarCatalogoDesdeApi();
    await SyncService.instance.sincronizarAnimalesDesdeApi();

    if (mounted) {
      setState(() => _isSyncing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.mensaje),
          backgroundColor: res.success ? AppColors.emeraldDark : AppColors.textPrimary,
        ),
      );
    }
  }

  Future<void> _abrirSelectorBodega() async {
    HapticFeedback.selectionClick();
    final rows = await DatabaseHelper.instance.getAllBodegas();
    final bodegas = <String>[
      'Todas',
      ...rows.map((b) => (b['nombre'] ?? '').toString()).where((n) => n.isNotEmpty),
    ];
    if (!mounted) return;

    final current = AgroDataBus.instance.selectedBodega.value;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppTheme.sheetRadius)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 42,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Bodega principal',
                  style: AppTheme.screenTitleStyle,
                ),
                const SizedBox(height: 4),
                const Text(
                  'Selecciona la bodega predeterminada para filtrar stock y operaciones.',
                  style: AppTheme.metadataStyle,
                ),
                const SizedBox(height: 14),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(ctx).size.height * 0.5,
                  ),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: bodegas.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, index) {
                      final bodega = bodegas[index];
                      final selected = bodega == current;
                      final displayLabel = bodega == 'Todas' ? 'Todas las bodegas' : bodega;
                      return Material(
                        color: selected ? AppColors.oliveLight : AppColors.card,
                        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                        child: InkWell(
                          onTap: () {
                            HapticFeedback.selectionClick();
                            AgroDataBus.instance.setSelectedBodega(bodega);
                            Navigator.of(ctx).pop();
                          },
                          borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                          child: Container(
                            constraints: const BoxConstraints(minHeight: AppTheme.minTouchHeight),
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                              border: Border.all(
                                color: selected ? AppColors.primary : AppColors.border,
                                width: selected ? 1.5 : 1,
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  bodega == 'Todas'
                                      ? Icons.dashboard_customize_outlined
                                      : Icons.warehouse_outlined,
                                  size: 20,
                                  color: selected ? AppColors.primary : AppColors.textSecondary,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    displayLabel,
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                ),
                                if (selected)
                                  const Icon(Icons.check_circle_rounded, color: AppColors.primary, size: 20),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _abrirModalPinSeguridad({required bool isAdmin}) async {
    HapticFeedback.selectionClick();
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppTheme.sheetRadius)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 42,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.border,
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
                        color: AppColors.infoLight,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.lock_outline_rounded, color: AppColors.info),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Seguridad PIN de acceso', style: AppTheme.screenTitleStyle),
                          Text('Protección criptográfica PBKDF2', style: AppTheme.metadataStyle),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceLow,
                    borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Almacenamiento local cifrado',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                      ),
                      SizedBox(height: 6),
                      Text(
                        'Tu PIN de 6 dígitos nunca se guarda en texto plano. El acceso offline en terreno se valida localmente mediante hash PBKDF2-HMAC-SHA256 (10.000 iteraciones y salt aleatorio por usuario).',
                        style: TextStyle(fontSize: 13, color: AppColors.textSecondary, height: 1.4),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.warningLight,
                    borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                    border: Border.all(color: AppColors.warningBorder),
                  ),
                  child: const Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.support_agent_rounded, color: AppColors.warning, size: 20),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '¿Necesitas reiniciar tu PIN? Solicita el restablecimiento directamente al Administrador de la lechería desde el módulo Administración → Usuarios.',
                          style: TextStyle(fontSize: 13, color: AppColors.warning, height: 1.35, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                if (isAdmin) ...[
                  ElevatedButton.icon(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const AdminReportesScreen()),
                      );
                    },
                    icon: const Icon(Icons.admin_panel_settings_outlined, size: 20),
                    label: const Text('Ir a Administración de Usuarios'),
                  ),
                  const SizedBox(height: 8),
                ],
                OutlinedButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Entendido'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _logout() async {
    HapticFeedback.selectionClick();
    await AuthService.instance.logout();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = AuthService.instance.currentUser;
    final isGuest = user?.isGuest ?? true;
    final rutDisplay = isGuest ? 'MODO INVITADO' : (user?.rut ?? '14.821.903-K');
    final nombreDisplay = user?.nombre ?? 'Operario Invitado';
    final rolUpper = (user?.rol ?? '').toUpperCase();
    final isAdmin = rolUpper == 'ADMINISTRADOR';
    final roleBadge = _unifiedRoleBadge(user?.rol);
    final initials = userInitials(nombreDisplay);

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            AgroHeader(
              title: 'Mi Cuenta',
              subtitle: '${roleBadge.label} · Agrícola Moncopulli',
              onBack: Navigator.of(context).canPop() ? () => Navigator.of(context).pop() : null,
              onSyncPillTap: () {
                AgroDataBus.instance.controlTabSegment.value = 2;
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const ControlAlertasScreen()),
                );
              },
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(AppTheme.screenPadding),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Tarjeta de identidad del usuario
                    Container(
                      padding: const EdgeInsets.all(AppTheme.cardPadding),
                      decoration: BoxDecoration(
                        color: AppColors.card,
                        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 60,
                            height: 60,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: AppColors.primary,
                              shape: BoxShape.circle,
                              border: Border.all(color: AppColors.successBorder, width: 2),
                            ),
                            child: Text(
                              initials,
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                                letterSpacing: 0.4,
                              ),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  nombreDisplay,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  rutDisplay,
                                  style: AppTheme.monoStyle.copyWith(color: AppColors.textSecondary),
                                ),
                                const SizedBox(height: 8),
                                AgroStatusBadge(
                                  label: roleBadge.label,
                                  tone: roleBadge.tone,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    const Text('CONFIGURACIÓN Y OPERACIÓN', style: AppTheme.sectionLabelStyle),
                    const SizedBox(height: 8),

                    // Lista de filas interactivas en tarjeta blanca con borde 1px #C0C9BB
                    Container(
                      decoration: BoxDecoration(
                        color: AppColors.card,
                        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Column(
                        children: [
                          // 1. Sincronización
                          ValueListenableBuilder<int>(
                            valueListenable: AgroDataBus.instance.pendingSyncCount,
                            builder: (context, pending, _) {
                              return Padding(
                                padding: const EdgeInsets.all(14),
                                child: Row(
                                  children: [
                                    _RowIconBox(
                                      icon: _isOnline ? Icons.sync_rounded : Icons.wifi_off_rounded,
                                      bg: _isOnline ? AppColors.successLight : AppColors.warningLight,
                                      fg: _isOnline ? AppColors.success : AppColors.warning,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Text('Sincronización', style: AppTheme.itemTitleStyle),
                                          const SizedBox(height: 2),
                                          Text(
                                            pending == 0
                                                ? '${_isOnline ? "En línea" : "Sin señal"} · 0 pendientes'
                                                : '${_isOnline ? "En línea" : "Offline"} · $pending pendiente${pending == 1 ? "" : "s"}',
                                            style: AppTheme.metadataStyle.copyWith(
                                              fontFeatures: const [FontFeature.tabularFigures()],
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    ElevatedButton(
                                      onPressed: _isSyncing ? null : _manualSync,
                                      style: ElevatedButton.styleFrom(
                                        minimumSize: const Size(0, AppTheme.minTouchHeight),
                                        padding: const EdgeInsets.symmetric(horizontal: 14),
                                      ),
                                      child: _isSyncing
                                          ? const SizedBox(
                                              width: 18,
                                              height: 18,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                                color: Colors.white,
                                              ),
                                            )
                                          : const Text('Sincronizar', style: TextStyle(fontSize: 13.5)),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                          const Divider(height: 1),

                          // 2. Bodega principal
                          ValueListenableBuilder<String>(
                            valueListenable: AgroDataBus.instance.selectedBodega,
                            builder: (context, bodega, _) {
                              final labelBodega =
                                  bodega == 'Todas' ? 'Todas las bodegas' : formatBodegaShort(bodega);
                              return _PerfilActionRow(
                                icon: Icons.warehouse_outlined,
                                iconBg: AppColors.oliveLight,
                                iconFg: AppColors.primary,
                                title: 'Bodega principal',
                                subtitle: labelBodega,
                                onTap: _abrirSelectorBodega,
                              );
                            },
                          ),
                          const Divider(height: 1),

                          // 3. PIN de acceso
                          _PerfilActionRow(
                            icon: Icons.pin_outlined,
                            iconBg: AppColors.infoLight,
                            iconFg: AppColors.info,
                            title: 'PIN de acceso',
                            subtitle: 'Seguridad PBKDF2 y reinicio de clave',
                            onTap: () => _abrirModalPinSeguridad(isAdmin: isAdmin),
                          ),
                          const Divider(height: 1),

                          // 4. Cola Offline y Alertas
                          ValueListenableBuilder<int>(
                            valueListenable: AgroDataBus.instance.pendingSyncCount,
                            builder: (context, pending, _) {
                              return ValueListenableBuilder<int>(
                                valueListenable: AgroDataBus.instance.activeAlertsCount,
                                builder: (context, alerts, _) {
                                  return _PerfilActionRow(
                                    icon: Icons.notifications_active_outlined,
                                    iconBg: (pending > 0 || alerts > 0)
                                        ? AppColors.warningLight
                                        : AppColors.surfaceLow,
                                    iconFg: (pending > 0 || alerts > 0)
                                        ? AppColors.warning
                                        : AppColors.textSecondary,
                                    title: 'Cola Offline y Alertas',
                                    subtitle: '$pending pendientes · $alerts alertas activas',
                                    onTap: () {
                                      HapticFeedback.selectionClick();
                                      Navigator.of(context).push(
                                        MaterialPageRoute(builder: (_) => const ControlAlertasScreen()),
                                      );
                                    },
                                  );
                                },
                              );
                            },
                          ),

                          // 5. Administración y Usuarios (SOLO ADMINISTRADOR)
                          if (isAdmin) ...[
                            const Divider(height: 1),
                            _PerfilActionRow(
                              icon: Icons.admin_panel_settings_outlined,
                              iconBg: AppColors.warningLight,
                              iconFg: AppColors.warning,
                              title: 'Administración y Usuarios',
                              subtitle: 'Gestión RBAC, bodegas, CRUD y auditoría',
                              onTap: () {
                                HapticFeedback.selectionClick();
                                Navigator.of(context).push(
                                  MaterialPageRoute(builder: (_) => const AdminReportesScreen()),
                                );
                              },
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),

                    // Cerrar sesión
                    OutlinedButton.icon(
                      onPressed: _logout,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.error,
                        side: const BorderSide(color: AppColors.errorBorder, width: 1.5),
                      ),
                      icon: const Icon(Icons.logout_rounded, size: 20),
                      label: const Text('Cerrar sesión'),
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

class _RowIconBox extends StatelessWidget {
  final IconData icon;
  final Color bg;
  final Color fg;

  const _RowIconBox({
    required this.icon,
    required this.bg,
    required this.fg,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(11),
      ),
      child: Icon(icon, color: fg, size: 21),
    );
  }
}

class _PerfilActionRow extends StatelessWidget {
  final IconData icon;
  final Color iconBg;
  final Color iconFg;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _PerfilActionRow({
    required this.icon,
    required this.iconBg,
    required this.iconFg,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 64),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            _RowIconBox(icon: icon, bg: iconBg, fg: iconFg),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppTheme.itemTitleStyle),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.metadataStyle.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
          ],
        ),
      ),
    );
  }
}
