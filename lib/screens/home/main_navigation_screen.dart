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
import '../../models/insumo_model.dart';
import '../../services/auth_service.dart';
import '../../services/sync_service.dart';
import '../admin/admin_ingreso_insumo_screen.dart';
import '../admin/admin_reportes_screen.dart';
import '../alertas/control_alertas_screen.dart';
import '../animales/ficha_animal_screen.dart';
import '../historial/historial_screen.dart';
import '../informes/informes_screen.dart';
import '../insumos/insumos_screen.dart';
import '../perfil/perfil_screen.dart';
import '../retiros/transferencia_bodega_sheet.dart';
import 'home_screen.dart';

/// Shell principal AgroStock Field:
/// 0. Inicio
/// 1. Kardex (Movimiento Rápido)
/// 2. Stock (Consultar Stock + Conteo Manual)
/// 3. Informes (Kardex, Compras, Inventarios + Excel/PDF)
class MainNavigationScreen extends StatefulWidget {
  final int initialIndex;

  const MainNavigationScreen({super.key, this.initialIndex = 0});

  @override
  State<MainNavigationScreen> createState() => _MainNavigationScreenState();
}

class _MainNavigationScreenState extends State<MainNavigationScreen> {
  late int _currentIndex;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  bool _isSyncing = false;
  bool _wasOffline = false;

  String _kardexInitialMode = 'SALIDA';
  int _kardexModeVersion = 0;
  InsumoModel? _kardexInitialInsumo;

  String _stockInitialFilter = 'Todos';
  int _stockFilterVersion = 0;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex.clamp(0, 3);
    DatabaseHelper.instance.refreshReactiveCounters();
    _verificarConectividadInicial();
    _connectivitySub = Connectivity().onConnectivityChanged.listen((results) {
      final isConnected = results.any((r) => r != ConnectivityResult.none);
      if (!isConnected) {
        _wasOffline = true;
        return;
      }
      if (_wasOffline) {
        _wasOffline = false;
        _ejecutarSincronizacion(isRecovery: true);
      }
    });
  }

  Future<void> _verificarConectividadInicial() async {
    try {
      final results = await Connectivity().checkConnectivity();
      if (!mounted) return;
      final isConnected = results.any((r) => r != ConnectivityResult.none);
      if (isConnected) {
        await _ejecutarSincronizacion(isRecovery: false);
      } else {
        _wasOffline = true;
      }
    } catch (_) {}
  }

  Future<void> _ejecutarSincronizacion({bool isRecovery = false}) async {
    if (_isSyncing) return;
    _isSyncing = true;
    try {
      final res = await SyncService.instance.sincronizarColaPendiente();
      await SyncService.instance.sincronizarCatalogoDesdeApi();
      await SyncService.instance.sincronizarAnimalesDesdeApi();
      await SyncService.instance.sincronizarMovimientosDesdeApi();
      await DatabaseHelper.instance.refreshReactiveCounters(notifyVersion: true);
      if (mounted && res.totalProcesados > 0) {
        final prefix = isRecovery ? 'Conexión recuperada' : 'Sincronización';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$prefix: ${res.mensaje}'),
            backgroundColor: AppColors.emeraldDark,
          ),
        );
      }
    } catch (e) {
      debugPrint('Error durante sincronización automática: $e');
    } finally {
      _isSyncing = false;
    }
  }

  @override
  void dispose() {
    _connectivitySub?.cancel();
    super.dispose();
  }

  void _onTabTapped(int index) {
    if (index != _currentIndex) {
      HapticFeedback.selectionClick();
    }
    setState(() => _currentIndex = index.clamp(0, 3));
    DatabaseHelper.instance.refreshReactiveCounters();
  }

  void _openKardexWithMode(String mode, {InsumoModel? insumo}) {
    HapticFeedback.selectionClick();
    setState(() {
      _kardexInitialMode = mode;
      _kardexInitialInsumo = insumo;
      _kardexModeVersion++;
      _currentIndex = 1;
    });
  }

  void _openStockFiltered(String filter) {
    HapticFeedback.selectionClick();
    setState(() {
      _stockInitialFilter = filter;
      _stockFilterVersion++;
      _currentIndex = 2;
    });
  }

  void _openControlAlertas({int segment = 2}) {
    HapticFeedback.selectionClick();
    AgroDataBus.instance.controlTabSegment.value = segment;
    Navigator.of(context)
        .push(
          MaterialPageRoute(
            builder: (_) => ControlAlertasScreen(
              onSynced: () => DatabaseHelper.instance.refreshReactiveCounters(notifyVersion: true),
            ),
          ),
        )
        .then((_) => DatabaseHelper.instance.refreshReactiveCounters());
  }

  void _openPerfil() {
    HapticFeedback.selectionClick();
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const PerfilScreen()))
        .then((_) {
          if (mounted) setState(() {});
          DatabaseHelper.instance.refreshReactiveCounters();
        });
  }

  void _openIngresoCompras() {
    HapticFeedback.selectionClick();
    final rol = (AuthService.instance.currentUser?.rol ?? '').toUpperCase();
    if (rol != 'ADMINISTRADOR' && rol != 'ASISTENTE_BODEGA') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Solo Administrador o Bodeguero pueden ingresar compras.'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const AdminIngresoInsumoScreen()),
    );
  }

  void _openDiioResguardo() {
    HapticFeedback.selectionClick();
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const FichaAnimalScreen()),
    );
  }

  Future<void> _openTraspasoBodega() async {
    HapticFeedback.selectionClick();
    final ok = await showTransferenciaBodegaSheet(context);
    if (ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Traspaso entre bodegas registrado correctamente.'),
          backgroundColor: AppColors.emeraldDark,
        ),
      );
    }
  }

  void _openAdministracion() {
    HapticFeedback.selectionClick();
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const AdminReportesScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = AuthService.instance.currentUser;
    final rol = (user?.rol ?? 'OPERARIO').toUpperCase();
    final isAdmin = rol == 'ADMINISTRADOR';
    final canReceive = isAdmin || rol == 'ASISTENTE_BODEGA';
    final isWide = MediaQuery.sizeOf(context).width >= 720;

    final screens = [
      HomeScreen(
        onTabChange: _onTabTapped,
        onOpenControlSegment: (seg) => _openControlAlertas(segment: seg),
        onOpenKardexMode: (mode) => _openKardexWithMode(mode),
        onOpenStockLowFilter: () => _openStockFiltered('Bajo mínimo'),
      ),
      HistorialScreen(
        initialMode: _kardexInitialMode,
        modeVersion: _kardexModeVersion,
        initialInsumo: _kardexInitialInsumo,
        onOpenSyncTab: () => _openControlAlertas(segment: 2),
      ),
      InsumosScreen(
        initialFilter: _stockInitialFilter,
        filterVersion: _stockFilterVersion,
        onOpenSyncTab: () => _openControlAlertas(segment: 2),
        onRegistrarSalida: (insumo) => _openKardexWithMode('SALIDA', insumo: insumo),
      ),
      const InformesScreen(),
    ];

    final mainContent = IndexedStack(
      index: _currentIndex,
      children: screens,
    );

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            AgroFieldTopBar(
              title: 'AgroStock',
              subtitle: 'Agrícola Moncopulli',
              userInitials: userInitials(user?.nombre ?? 'AS'),
              onTapBrand: () => _onTabTapped(0),
              onTapNetwork: () => _openControlAlertas(segment: 2),
              onTapProfile: _openPerfil,
            ),
            Expanded(
              child: isWide
                  ? Row(
                      children: [
                        _buildSidebar(isAdmin: isAdmin, canReceive: canReceive),
                        Expanded(child: mainContent),
                      ],
                    )
                  : mainContent,
            ),
          ],
        ),
      ),
      bottomNavigationBar: isWide ? null : _buildMobileBottomNav(),
    );
  }

  Widget _buildSidebar({required bool isAdmin, required bool canReceive}) {
    return Container(
      width: 244,
      decoration: const BoxDecoration(
        color: AppColors.card,
        border: Border(right: BorderSide(color: AppColors.border, width: 1)),
      ),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(12, 14, 12, 20),
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Text('NAVEGACIÓN PRINCIPAL', style: AppTheme.sectionLabelStyle),
          ),
          const SizedBox(height: 6),
          _buildSidebarTile(
            icon: Icons.home_outlined,
            activeIcon: Icons.home_rounded,
            label: 'Inicio',
            selected: _currentIndex == 0,
            onTap: () => _onTabTapped(0),
          ),
          _buildSidebarTile(
            icon: Icons.swap_vert_outlined,
            activeIcon: Icons.swap_vert_rounded,
            label: 'Kardex',
            selected: _currentIndex == 1,
            onTap: () => _onTabTapped(1),
          ),
          _buildSidebarTile(
            icon: Icons.inventory_2_outlined,
            activeIcon: Icons.inventory_2_rounded,
            label: 'Stock',
            selected: _currentIndex == 2,
            onTap: () => _onTabTapped(2),
          ),
          _buildSidebarTile(
            icon: Icons.assessment_outlined,
            activeIcon: Icons.assessment_rounded,
            label: 'Informes',
            selected: _currentIndex == 3,
            onTap: () => _onTabTapped(3),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Divider(height: 1),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Text('OPERACIONES Y CONTROL', style: AppTheme.sectionLabelStyle),
          ),
          const SizedBox(height: 6),
          if (canReceive)
            _buildSidebarTile(
              icon: Icons.receipt_long_outlined,
              activeIcon: Icons.receipt_long_rounded,
              label: 'Ingreso Compras',
              onTap: _openIngresoCompras,
            ),
          _buildSidebarTile(
            icon: Icons.pets_outlined,
            activeIcon: Icons.pets_rounded,
            label: 'DIIO / Resguardo',
            onTap: _openDiioResguardo,
          ),
          if (canReceive)
            _buildSidebarTile(
              icon: Icons.swap_horiz_rounded,
              activeIcon: Icons.swap_horiz_rounded,
              label: 'Traspaso Bodega',
              onTap: _openTraspasoBodega,
            ),
          ValueListenableBuilder<int>(
            valueListenable: AgroDataBus.instance.pendingSyncCount,
            builder: (context, pending, _) {
              return _buildSidebarTile(
                icon: Icons.cloud_upload_outlined,
                activeIcon: Icons.cloud_upload_rounded,
                label: 'Cola Offline',
                badgeCount: pending,
                onTap: () => _openControlAlertas(segment: 2),
              );
            },
          ),
          if (isAdmin)
            _buildSidebarTile(
              icon: Icons.admin_panel_settings_outlined,
              activeIcon: Icons.admin_panel_settings_rounded,
              label: 'Administración',
              onTap: _openAdministracion,
            ),
        ],
      ),
    );
  }

  Widget _buildSidebarTile({
    required IconData icon,
    required IconData activeIcon,
    required String label,
    bool selected = false,
    int badgeCount = 0,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: selected ? AppColors.oliveLight : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            constraints: const BoxConstraints(minHeight: AppTheme.minTouchHeight),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: selected ? Border.all(color: AppColors.successBorder) : null,
            ),
            child: Row(
              children: [
                Icon(
                  selected ? activeIcon : icon,
                  size: 21,
                  color: selected ? AppColors.primary : AppColors.textSecondary,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                      color: selected ? AppColors.primary : AppColors.textPrimary,
                    ),
                  ),
                ),
                if (badgeCount > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppColors.warningLight,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '$badgeCount',
                      style: AppTheme.monoStyle.copyWith(
                        fontSize: 11.5,
                        color: AppColors.warning,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMobileBottomNav() {
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.card,
        border: Border(top: BorderSide(color: AppColors.border, width: 1)),
      ),
      child: ValueListenableBuilder<int>(
        valueListenable: AgroDataBus.instance.activeAlertsCount,
        builder: (context, alertsCount, _) {
          return ValueListenableBuilder<int>(
            valueListenable: AgroDataBus.instance.pendingSyncCount,
            builder: (context, pendingCount, __) {
              final badge = alertsCount + pendingCount;
              return BottomNavigationBar(
                currentIndex: _currentIndex,
                onTap: _onTabTapped,
                type: BottomNavigationBarType.fixed,
                backgroundColor: AppColors.card,
                elevation: 0,
                selectedItemColor: AppColors.primary,
                unselectedItemColor: AppColors.textSecondary,
                selectedLabelStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                unselectedLabelStyle: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500),
                items: [
                  const BottomNavigationBarItem(
                    icon: Icon(Icons.home_outlined),
                    activeIcon: Icon(Icons.home_rounded),
                    label: 'Inicio',
                  ),
                  const BottomNavigationBarItem(
                    icon: Icon(Icons.swap_vert_outlined),
                    activeIcon: Icon(Icons.swap_vert_rounded),
                    label: 'Kardex',
                  ),
                  const BottomNavigationBarItem(
                    icon: Icon(Icons.inventory_2_outlined),
                    activeIcon: Icon(Icons.inventory_2_rounded),
                    label: 'Stock',
                  ),
                  BottomNavigationBarItem(
                    icon: _buildBadgedIcon(Icons.assessment_outlined, badge),
                    activeIcon: _buildBadgedIcon(Icons.assessment_rounded, badge),
                    label: 'Informes',
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildBadgedIcon(IconData icon, int count) {
    if (count <= 0) return Icon(icon);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Icon(icon),
        Positioned(
          top: -4,
          right: -8,
          child: Container(
            constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
            padding: const EdgeInsets.symmetric(horizontal: 4),
            decoration: BoxDecoration(
              color: AppColors.errorBar,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.white, width: 1.2),
            ),
            alignment: Alignment.center,
            child: Text(
              count > 99 ? '99+' : '$count',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 9.5,
                fontWeight: FontWeight.w800,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
