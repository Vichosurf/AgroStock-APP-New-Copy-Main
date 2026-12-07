import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/constants/api_constants.dart';
import '../../core/constants/app_colors.dart';
import '../../core/database/database_helper.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/agro_ui_components.dart';
import '../../models/insumo_model.dart';
import '../../services/auth_service.dart';
import '../../services/sync_service.dart';
import '../insumos/insumo_detail_screen.dart';
import 'admin_inventario_crud_screen.dart';

class AdminReportesScreen extends StatefulWidget {
  final String initialTab;

  const AdminReportesScreen({super.key, this.initialTab = 'Usuarios'});

  @override
  State<AdminReportesScreen> createState() => _AdminReportesScreenState();
}

class _AdminReportesScreenState extends State<AdminReportesScreen> {
  late String _activeTab;
  bool _loading = true;
  List<Map<String, dynamic>> _pendientesAprobacion = [];
  List<Map<String, dynamic>> _usuarios = [];
  List<InsumoModel> _insumos = [];
  List<Map<String, dynamic>> _bodegas = [];
  List<Map<String, dynamic>> _auditoria = [];

  @override
  void initState() {
    super.initState();
    _activeTab = (widget.initialTab == 'Inventario CRUD' || widget.initialTab == 'Insumos de bodega')
        ? 'Inventario'
        : widget.initialTab;
    _loadAdminData();
  }

  Future<void> _loadAdminData() async {
    setState(() => _loading = true);

    final pendientes = await DatabaseHelper.instance.getUsuariosPendientesAprobacion();
    final usuarios = await DatabaseHelper.instance.getAllUsuariosLocales();
    final insumos = await DatabaseHelper.instance.getAllInsumos();
    final bodegas = await DatabaseHelper.instance.getAllBodegas();
    final auditoria = await DatabaseHelper.instance.getAuditoriaReciente(limit: 30);

    if (mounted) {
      setState(() {
        _pendientesAprobacion = pendientes;
        _usuarios = usuarios;
        _insumos = insumos;
        _bodegas = bodegas;
        _auditoria = auditoria;
        _loading = false;
      });
    }
  }

  String _formatHoraRelativa(String? isoDate) {
    if (isoDate == null || isoDate.isEmpty) return 'Hoy';
    try {
      final dt = DateTime.parse(isoDate).toLocal();
      final now = DateTime.now();
      final hh = dt.hour.toString().padLeft(2, '0');
      final mm = dt.minute.toString().padLeft(2, '0');
      if (dt.year == now.year && dt.month == now.month && dt.day == now.day) {
        return 'Hoy $hh:$mm';
      }
      return '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')} $hh:$mm';
    } catch (_) {
      return 'Reciente';
    }
  }

  ({String label, AgroBadgeTone tone}) _rolBadge(String rol) {
    switch (rol.toUpperCase()) {
      case 'OPERARIO_SANITARIO':
        return (label: 'Operario Sanitario', tone: AgroBadgeTone.info);
      case 'ASISTENTE_BODEGA':
        return (label: 'Bodeguero', tone: AgroBadgeTone.optimal);
      case 'ADMINISTRADOR':
        return (label: 'Administrador', tone: AgroBadgeTone.warning);
      default:
        return (label: 'Operario', tone: AgroBadgeTone.neutral);
    }
  }

  Future<void> _restablecerPinDialog(Map<String, dynamic> u) async {
    final pinCtrl = TextEditingController();
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: AppColors.card,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(AppTheme.sheetRadius)),
        ),
        builder: (ctx) {
          return Padding(
            padding: EdgeInsets.only(
              left: 20,
              right: 20,
              top: 20,
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Restablecer PIN · ${u['nombre']}',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '${u['rut']} · ${_rolBadge(u['rol'].toString()).label}',
                  style: AppTheme.monoStyle.copyWith(color: AppColors.textSecondary),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: pinCtrl,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(labelText: 'Nuevo PIN de 6 dígitos'),
                ),
                const SizedBox(height: 10),
                ElevatedButton(
                  onPressed: () async {
                    final newPin = pinCtrl.text.trim();
                    if (!RegExp(r'^\d{6}$').hasMatch(newPin)) {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('El PIN debe tener exactamente 6 dígitos numéricos.'),
                            backgroundColor: AppColors.warning,
                          ),
                        );
                      }
                      return;
                    }
                    final rut = u['rut'].toString();
                    if (AuthService.instance.hasRemoteSession) {
                      await SyncService.instance.actualizarUsuarioRemoto(
                        rut: rut,
                        pin: newPin,
                      );
                    }
                    await DatabaseHelper.instance.guardarUsuarioLocal(
                      rut: rut,
                      nombre: u['nombre'].toString(),
                      rol: u['rol'].toString(),
                      pin: newPin,
                      activo: (u['activo'] ?? 1) == 1,
                      usuarioAdmin: AuthService.instance.currentUser?.nombre ?? 'Administrador',
                    );
                    HapticFeedback.mediumImpact();
                    if (ctx.mounted) Navigator.of(ctx).pop();
                    await _loadAdminData();
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('PIN restablecido para ${u['nombre']}.'),
                          backgroundColor: AppColors.emeraldDark,
                        ),
                      );
                    }
                  },
                  child: const Text('Guardar nuevo PIN'),
                ),
              ],
            ),
          );
        },
      );
    } finally {
      pinCtrl.dispose();
    }
  }

  Future<void> _abrirModalCrearUsuario() async {
    final rutCtrl = TextEditingController();
    final nombreCtrl = TextEditingController();
    final pinCtrl = TextEditingController();
    String rol = 'OPERARIO';

    try {
      await showModalBottomSheet<void>(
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
                  top: 20,
                  bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'Nuevo usuario autorizado',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: rutCtrl,
                        decoration: const InputDecoration(labelText: 'RUT (Ej: 18.444.555-6)'),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: nombreCtrl,
                        decoration: const InputDecoration(labelText: 'Nombre completo'),
                      ),
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String>(
                        value: rol,
                        decoration: const InputDecoration(labelText: 'Rol RBAC'),
                        items: const [
                          DropdownMenuItem(value: 'OPERARIO', child: Text('Operario')),
                          DropdownMenuItem(value: 'OPERARIO_SANITARIO', child: Text('Operario Sanitario')),
                          DropdownMenuItem(value: 'ASISTENTE_BODEGA', child: Text('Bodeguero')),
                          DropdownMenuItem(value: 'ADMINISTRADOR', child: Text('Administrador')),
                        ],
                        onChanged: (v) {
                          if (v != null) setModalState(() => rol = v);
                        },
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: pinCtrl,
                        keyboardType: TextInputType.number,
                        maxLength: 6,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        decoration: const InputDecoration(labelText: 'PIN de 6 dígitos'),
                      ),
                      const SizedBox(height: 10),
                      ElevatedButton(
                        onPressed: () async {
                          final rut = rutCtrl.text.trim();
                          final nombre = nombreCtrl.text.trim();
                          final pinVal = pinCtrl.text.trim();
                          if (rut.isEmpty || nombre.isEmpty) {
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Completa RUT y nombre completo.'),
                                  backgroundColor: AppColors.warning,
                                ),
                              );
                            }
                            return;
                          }
                          if (!RegExp(r'^\d{6}$').hasMatch(pinVal)) {
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('El PIN debe tener exactamente 6 dígitos numéricos.'),
                                  backgroundColor: AppColors.warning,
                                ),
                              );
                            }
                            return;
                          }
                          final remote = await SyncService.instance.crearUsuarioRemoto(
                            rut: rut,
                            nombre: nombre,
                            rol: rol,
                            pin: pinVal,
                          );
                          await DatabaseHelper.instance.guardarUsuarioLocal(
                            rut: rut,
                            nombre: nombre,
                            rol: rol,
                            pin: pinVal,
                            activo: true,
                            usuarioAdmin: AuthService.instance.currentUser?.nombre ?? 'Administrador',
                          );
                          HapticFeedback.mediumImpact();
                          if (ctx.mounted) Navigator.of(ctx).pop();
                          await _loadAdminData();
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(remote.ok ? 'Usuario creado y sincronizado.' : remote.message),
                                backgroundColor: remote.ok ? AppColors.emeraldDark : AppColors.warning,
                              ),
                            );
                          }
                        },
                        child: const Text('Crear usuario'),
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

  Future<void> _abrirModalFormularioBodega({Map<String, dynamic>? bodegaActual}) async {
    final isEdit = bodegaActual != null;
    final nombreCtrl = TextEditingController(text: bodegaActual?['nombre']?.toString() ?? '');
    final sectorCtrl = TextEditingController(text: bodegaActual?['sector']?.toString() ?? '');
    final respCtrl = TextEditingController(
      text: bodegaActual?['responsable']?.toString() ?? 'Administrador General',
    );

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppTheme.sheetRadius)),
      ),
      builder: (ctx) {
        return Padding(
          padding: EdgeInsets.only(
            left: 20,
            right: 20,
            top: 20,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                isEdit ? 'Editar bodega' : 'Nueva bodega',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: nombreCtrl,
                decoration: const InputDecoration(labelText: 'Nombre de la bodega *'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: sectorCtrl,
                decoration: const InputDecoration(labelText: 'Sector / Ubicación en el predio *'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: respCtrl,
                decoration: const InputDecoration(labelText: 'Responsable asignado'),
              ),
              const SizedBox(height: 14),
              ElevatedButton(
                onPressed: () async {
                  if (nombreCtrl.text.trim().isEmpty) return;
                  final adminName = AuthService.instance.currentUser?.nombre ?? 'Administrador';
                  if (isEdit) {
                    await DatabaseHelper.instance.actualizarBodegaLocal(
                      id: bodegaActual['id'] as int,
                      nombreAntiguo: bodegaActual['nombre'].toString(),
                      nombreNuevo: nombreCtrl.text,
                      sector: sectorCtrl.text.isEmpty ? 'Sector Principal' : sectorCtrl.text,
                      responsable: respCtrl.text,
                      usuarioNombre: adminName,
                    );
                  } else {
                    await DatabaseHelper.instance.crearBodegaLocal(
                      nombre: nombreCtrl.text,
                      sector: sectorCtrl.text.isEmpty ? 'Sector Principal' : sectorCtrl.text,
                      responsable: respCtrl.text,
                      usuarioNombre: adminName,
                    );
                  }
                  HapticFeedback.mediumImpact();
                  if (ctx.mounted) Navigator.of(ctx).pop();
                  await _loadAdminData();
                },
                child: Text(isEdit ? 'Guardar cambios' : 'Crear bodega'),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _abrirModalOpcionesCloud() async {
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
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Operaciones Cloud (Railway & Supabase)',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 12),
                ListTile(
                  tileColor: AppColors.background,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: const BorderSide(color: AppColors.border),
                  ),
                  leading: const Icon(Icons.sync_rounded, color: AppColors.primary),
                  title: const Text(
                    'Sincronizar cola y catálogo',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  onTap: () async {
                    Navigator.of(ctx).pop();
                    final res = await SyncService.instance.sincronizarColaPendiente();
                    await SyncService.instance.sincronizarCatalogoDesdeApi();
                    await SyncService.instance.sincronizarAnimalesDesdeApi();
                    await _loadAdminData();
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(res.mensaje), backgroundColor: AppColors.emeraldDark),
                      );
                    }
                  },
                ),
                const SizedBox(height: 10),
                ListTile(
                  tileColor: AppColors.background,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: const BorderSide(color: AppColors.border),
                  ),
                  leading: const Icon(Icons.storage_outlined, color: AppColors.primary),
                  title: const Text(
                    'Sync Supabase',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: const Text(
                    'Forzar réplica inmediata hacia PostgreSQL/Supabase',
                    style: AppTheme.metadataStyle,
                  ),
                  onTap: () async {
                    Navigator.of(ctx).pop();
                    final res = await SyncService.instance.postAdminAction(ApiConstants.adminSyncSupabase);
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(res.ok ? 'Réplica hacia Supabase completada.' : res.message),
                          backgroundColor: res.ok ? AppColors.emeraldDark : AppColors.warning,
                        ),
                      );
                    }
                  },
                ),
                const SizedBox(height: 10),
                ListTile(
                  tileColor: AppColors.errorLight,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: const BorderSide(color: AppColors.errorBorder),
                  ),
                  leading: const Icon(Icons.cleaning_services_outlined, color: AppColors.error),
                  title: const Text(
                    'Reset transacciones',
                    style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.error),
                  ),
                  subtitle: const Text(
                    'Limpia movimientos, cola offline y auditoría (SQLite + Cloud)',
                    style: TextStyle(fontSize: 12, color: AppColors.error),
                  ),
                  onTap: () async {
                    Navigator.of(ctx).pop();
                    final confirmed = await showDialog<bool>(
                      context: context,
                      builder: (dCtx) => AlertDialog(
                        title: const Text('Confirmar reset de transacciones'),
                        content: const Text(
                          'Se eliminarán las transacciones locales y remotas para reiniciar las pruebas con catálogo base.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.of(dCtx).pop(false),
                            child: const Text('Cancelar'),
                          ),
                          ElevatedButton(
                            onPressed: () => Navigator.of(dCtx).pop(true),
                            style: ElevatedButton.styleFrom(backgroundColor: AppColors.error),
                            child: const Text('Resetear'),
                          ),
                        ],
                      ),
                    );
                    if (confirmed != true) return;

                    await DatabaseHelper.instance.limpiarDatosTransaccionalesLocales();
                    final res = await SyncService.instance.postAdminAction(
                      ApiConstants.adminResetTransacciones,
                    );
                    await SyncService.instance.sincronizarCatalogoDesdeApi();
                    await _loadAdminData();
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            res.ok
                                ? 'Transacciones local y cloud reseteadas.'
                                : 'SQLite local limpia (${res.message}).',
                          ),
                          backgroundColor: res.ok ? AppColors.emeraldDark : AppColors.warning,
                        ),
                      );
                    }
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final tabs = [
      (key: 'Usuarios', label: 'Usuarios'),
      (key: 'Bodegas', label: 'Bodegas (${_bodegas.length})'),
      (key: 'Inventario', label: 'Insumos de bodega'),
      (key: 'Auditoría', label: 'Auditoría'),
    ];

    return Scaffold(
      backgroundColor: AppColors.background,
      floatingActionButton: _activeTab == 'Usuarios'
          ? FloatingActionButton.extended(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              onPressed: _abrirModalCrearUsuario,
              icon: const Icon(Icons.person_add_alt_1_rounded),
              label: const Text('Nuevo usuario', style: TextStyle(fontWeight: FontWeight.w700)),
            )
          : _activeTab == 'Bodegas'
              ? FloatingActionButton.extended(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                  onPressed: () => _abrirModalFormularioBodega(),
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Nueva bodega', style: TextStyle(fontWeight: FontWeight.w700)),
                )
              : null,
      body: SafeArea(
        child: Column(
          children: [
            // Header limpio Stitch: Título Administración + badge RBAC Activo + Cloud menu
            Container(
              decoration: const BoxDecoration(
                color: AppColors.card,
                border: Border(
                  bottom: BorderSide(color: AppColors.border, width: 1),
                ),
              ),
              padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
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
                          'Administración',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTheme.screenTitleStyle,
                        ),
                        SizedBox(height: 1),
                        Text(
                          'Usuarios, bodegas, insumos y auditoría',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTheme.metadataStyle,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  const AgroStatusBadge(
                    label: 'RBAC Activo',
                    tone: AgroBadgeTone.optimal,
                    icon: Icons.verified_user_outlined,
                    compact: true,
                  ),
                  IconButton(
                    tooltip: 'Opciones Cloud',
                    onPressed: _abrirModalOpcionesCloud,
                    icon: const Icon(Icons.cloud_sync_outlined, color: AppColors.primary),
                  ),
                ],
              ),
            ),

            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: SizedBox(
                height: 40,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: tabs.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (context, idx) {
                    final t = tabs[idx];
                    return AgroFilterChipPill(
                      label: t.label,
                      selected: _activeTab == t.key,
                      onTap: () => setState(() => _activeTab = t.key),
                    );
                  },
                ),
              ),
            ),

            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator(color: AppColors.primary))
                  : RefreshIndicator(
                      onRefresh: _loadAdminData,
                      color: AppColors.primary,
                      child: _buildActiveSection(),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActiveSection() {
    switch (_activeTab) {
      case 'Usuarios':
        return _buildUsuariosSection();
      case 'Bodegas':
        return _buildBodegasSection();
      case 'Inventario':
        return _buildInventarioOverviewSection();
      case 'Auditoría':
        return _buildAuditoriaSection();
      default:
        return _buildUsuariosSection();
    }
  }

  Widget _buildUsuariosSection() {
    final adminName = AuthService.instance.currentUser?.nombre ?? 'Administrador';

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 90),
      children: [
        if (_pendientesAprobacion.isNotEmpty) ...[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('SOLICITUDES PENDIENTES', style: AppTheme.sectionLabelStyle),
              AgroStatusBadge(
                label: '${_pendientesAprobacion.length}',
                tone: AgroBadgeTone.warning,
                compact: true,
              ),
            ],
          ),
          const SizedBox(height: 8),
        ],

        ..._pendientesAprobacion.map((p) {
          final rut = p['rut']?.toString() ?? '22.222.222-2';
          final nombre = p['nombre']?.toString() ?? 'Solicitud de cuenta';
          final rol = p['rol']?.toString() ?? 'OPERARIO';
          final roleBadge = _rolBadge(rol);

          return Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.warningLight,
              borderRadius: BorderRadius.circular(AppTheme.cardRadius),
              border: Border.all(color: AppColors.warningBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(Icons.person_add_outlined, color: AppColors.warning, size: 20),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Solicitud pendiente de aprobación',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          color: AppColors.warning,
                        ),
                      ),
                    ),
                    AgroStatusBadge(
                      label: roleBadge.label,
                      tone: roleBadge.tone,
                      compact: true,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  nombre,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  rut,
                  style: AppTheme.monoStyle.copyWith(color: AppColors.warning),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton(
                        onPressed: () async {
                          if (AuthService.instance.hasRemoteSession) {
                            await SyncService.instance.resolverAprobacionUsuarioRemota(
                              idUsuarioOIdentificador: rut,
                              aprobar: true,
                            );
                          }
                          await DatabaseHelper.instance.resolverAprobacionUsuario(
                            rut: rut,
                            aprobar: true,
                            usuarioAdmin: adminName,
                          );
                          await _loadAdminData();
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('Cuenta $rut aprobada y activada.'),
                                backgroundColor: AppColors.emeraldDark,
                              ),
                            );
                          }
                        },
                        child: const Text('Aprobar'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () async {
                          if (AuthService.instance.hasRemoteSession) {
                            await SyncService.instance.resolverAprobacionUsuarioRemota(
                              idUsuarioOIdentificador: rut,
                              aprobar: false,
                            );
                          }
                          await DatabaseHelper.instance.resolverAprobacionUsuario(
                            rut: rut,
                            aprobar: false,
                            usuarioAdmin: adminName,
                          );
                          await _loadAdminData();
                        },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.error,
                          side: const BorderSide(color: AppColors.errorBorder),
                        ),
                        child: const Text('Rechazar'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        }),

        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('USUARIOS AUTORIZADOS', style: AppTheme.sectionLabelStyle),
            Text(
              '${_usuarios.length}',
              style: AppTheme.monoStyle.copyWith(color: AppColors.textSecondary),
            ),
          ],
        ),
        const SizedBox(height: 8),

        ..._usuarios.map((u) {
          final rut = u['rut']?.toString() ?? '';
          final nombre = u['nombre']?.toString() ?? '';
          final rol = u['rol']?.toString() ?? 'OPERARIO';
          final isActivo = (u['activo'] ?? 1) == 1;
          final badge = _rolBadge(rol);

          return Container(
            margin: const EdgeInsets.only(bottom: 10),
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
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: isActivo ? AppColors.oliveLight : AppColors.surfaceLow,
                        shape: BoxShape.circle,
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Text(
                        userInitials(nombre),
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: AppColors.primary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(nombre, style: AppTheme.itemTitleStyle),
                          const SizedBox(height: 2),
                          Text(
                            rut,
                            style: AppTheme.monoStyle.copyWith(
                              fontSize: 12.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Switch(
                      value: isActivo,
                      activeThumbColor: AppColors.primary,
                      onChanged: (v) async {
                        HapticFeedback.selectionClick();
                        await DatabaseHelper.instance.actualizarEstadoUsuarioLocal(
                          rut: rut,
                          activo: v,
                          usuarioAdmin: adminName,
                        );
                        if (AuthService.instance.hasRemoteSession) {
                          await SyncService.instance.actualizarUsuarioRemoto(
                            rut: rut,
                            activo: v,
                          );
                        }
                        await _loadAdminData();
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Divider(height: 1),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    AgroStatusBadge(label: badge.label, tone: badge.tone, compact: true),
                    TextButton.icon(
                      onPressed: () => _restablecerPinDialog(u),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, AppTheme.minTouchHeight),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      icon: const Icon(Icons.lock_reset_rounded, size: 18),
                      label: const Text('Restablecer PIN'),
                    ),
                  ],
                ),
              ],
            ),
          );
        }),
      ],
    );
  }

  Widget _buildBodegasSection() {
    final mapCount = <String, int>{};
    for (final i in _insumos) {
      mapCount[i.bodega] = (mapCount[i.bodega] ?? 0) + 1;
    }

    if (_bodegas.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(AppTheme.screenPadding),
        children: const [
          AgroEmptyState(
            icon: Icons.warehouse_outlined,
            title: 'Sin bodegas activas',
            subtitle: 'Crea una bodega para organizar el inventario del predio.',
          ),
        ],
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 90),
      itemCount: _bodegas.length,
      itemBuilder: (context, index) {
        final b = _bodegas[index];
        final nombre = b['nombre'].toString();
        final count = mapCount[nombre] ?? 0;

        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.card,
            borderRadius: BorderRadius.circular(AppTheme.cardRadius),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: AppColors.oliveLight,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: const Icon(Icons.warehouse_outlined, color: AppColors.primary, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(nombre, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(
                      '${b['sector']} · $count producto${count == 1 ? "" : "s"}',
                      style: AppTheme.metadataStyle.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Editar bodega',
                icon: const Icon(Icons.edit_outlined, color: AppColors.primary),
                onPressed: () => _abrirModalFormularioBodega(bodegaActual: b),
              ),
              if (_bodegas.length > 1)
                IconButton(
                  tooltip: 'Desactivar bodega',
                  icon: const Icon(Icons.delete_outline_rounded, color: AppColors.error),
                  onPressed: () async {
                    await DatabaseHelper.instance.eliminarBodegaLocal(
                      b['id'] as int,
                      nombre,
                      usuarioNombre: AuthService.instance.currentUser?.nombre ?? 'Administrador',
                    );
                    await _loadAdminData();
                  },
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildInventarioOverviewSection() {
    final lowCount = _insumos.where((i) => i.bajoStock).length;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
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
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(
                      '${_insumos.length} insumos activos',
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.itemTitleStyle.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  AgroStatusBadge(
                    label: '$lowCount bajo mínimo',
                    tone: lowCount > 0 ? AgroBadgeTone.warning : AgroBadgeTone.optimal,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                'Gestiona códigos SKU, presentaciones, lotes FEFO, vencimientos, resguardo de leche y stock en bodega.',
                style: AppTheme.metadataStyle,
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () {
                        Navigator.of(context)
                            .push(MaterialPageRoute(builder: (_) => const AdminInventarioCrudScreen()))
                            .then((_) => _loadAdminData());
                      },
                      icon: const Icon(Icons.edit_note_rounded, size: 20),
                      label: const Text('Editar insumos'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.of(context)
                            .push(
                              MaterialPageRoute(
                                builder: (_) => const AdminInventarioCrudScreen(openCreateOnStart: true),
                              ),
                            )
                            .then((_) => _loadAdminData());
                      },
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Nuevo insumo'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Lista de insumos en bodega', style: AppTheme.sectionLabelStyle),
            AgroStatusBadge(
              label: '${_insumos.length}',
              tone: AgroBadgeTone.neutral,
              compact: true,
            ),
          ],
        ),
        const SizedBox(height: 10),

        if (_insumos.isEmpty)
          const AgroEmptyState(
            icon: Icons.inventory_2_outlined,
            title: 'Sin insumos en bodega',
            subtitle: 'Crea un nuevo insumo para comenzar a controlar existencias y lotes.',
          )
        else
          ..._insumos.map((item) {
            final isLow = item.bajoStock;
            final stockTone = item.stockStatus == StockStatusLevel.critical
                ? AgroBadgeTone.critical
                : (isLow ? AgroBadgeTone.warning : AgroBadgeTone.optimal);

            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Material(
                color: AppColors.card,
                borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    Navigator.of(context)
                        .push(MaterialPageRoute(builder: (_) => InsumoDetailScreen(insumo: item)))
                        .then((_) => _loadAdminData());
                  },
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                      border: Border.all(
                        color: item.stockStatus == StockStatusLevel.critical
                            ? AppColors.errorBorder
                            : (isLow ? AppColors.warningBorder : AppColors.border),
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
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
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
                              const SizedBox(height: 5),
                              Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    '${formatStockNumber(item.stockActual)} ${item.unidadMedida}',
                                    style: AppTheme.monoStyle.copyWith(
                                      fontSize: 13.5,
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
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 4),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'Editar insumo',
                              visualDensity: VisualDensity.compact,
                              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                              padding: EdgeInsets.zero,
                              onPressed: () {
                                Navigator.of(context)
                                    .push(
                                      MaterialPageRoute(
                                        builder: (_) => AdminInventarioCrudScreen(initialEditInsumo: item),
                                      ),
                                    )
                                    .then((_) => _loadAdminData());
                              },
                              icon: const Icon(Icons.edit_outlined, size: 19, color: AppColors.primary),
                            ),
                            const Icon(
                              Icons.chevron_right_rounded,
                              size: 20,
                              color: AppColors.textMuted,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }),
      ],
    );
  }

  Widget _buildAuditoriaSection() {
    if (_auditoria.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(AppTheme.screenPadding),
        children: const [
          AgroEmptyState(
            icon: Icons.fact_check_outlined,
            title: 'Sin eventos de auditoría',
            subtitle:
                'Las operaciones administrativas, ingresos, traspasos y ajustes quedarán auditados aquí.',
          ),
        ],
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 20),
      itemCount: _auditoria.length,
      itemBuilder: (context, index) {
        final a = _auditoria[index];
        final titulo = (a['titulo'] ?? 'Operación registrada').toString();
        final usuario = (a['usuario'] ?? 'Administrador').toString();
        final hora = _formatHoraRelativa(a['fecha']?.toString());
        final detalle = (a['detalle'] ?? '').toString();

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
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AppColors.successLight,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.check_rounded, color: AppColors.success, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(titulo, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
                    if (detalle.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(detalle, style: AppTheme.metadataStyle),
                    ],
                    const SizedBox(height: 4),
                    Text(
                      '$usuario · $hora',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppColors.textMuted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
