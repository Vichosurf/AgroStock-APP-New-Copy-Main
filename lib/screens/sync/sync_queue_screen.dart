import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/constants/app_colors.dart';
import '../../core/database/database_helper.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/agro_header.dart';
import '../../core/widgets/agro_ui_components.dart';
import '../../models/sync_transaction_model.dart';
import '../../services/sync_service.dart';

class SyncQueueScreen extends StatefulWidget {
  final VoidCallback? onSynced;

  const SyncQueueScreen({super.key, this.onSynced});

  @override
  State<SyncQueueScreen> createState() => _SyncQueueScreenState();
}

class _SyncQueueScreenState extends State<SyncQueueScreen> {
  List<SyncTransactionModel> _allEvents = [];
  bool _isSyncing = false;
  bool _isOnline = true;
  StreamSubscription<List<ConnectivityResult>>? _connSub;

  @override
  void initState() {
    super.initState();
    _loadData();
    _checkConn();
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

  Future<void> _checkConn() async {
    try {
      final res = await Connectivity().checkConnectivity();
      if (mounted) {
        setState(() => _isOnline = res.any((r) => r != ConnectivityResult.none));
      }
    } catch (_) {}
  }

  Future<void> _loadData() async {
    final all = await DatabaseHelper.instance.getHistorialMovimientos();
    if (mounted) {
      setState(() => _allEvents = all);
    }
  }

  Future<void> _sincronizar() async {
    HapticFeedback.mediumImpact();
    setState(() => _isSyncing = true);

    final result = await SyncService.instance.sincronizarColaPendiente();
    await SyncService.instance.sincronizarCatalogoDesdeApi();
    await _loadData();
    widget.onSynced?.call();

    if (mounted) {
      setState(() => _isSyncing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(result.mensaje),
          backgroundColor: result.success ? AppColors.emeraldDark : AppColors.textPrimary,
        ),
      );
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

  @override
  Widget build(BuildContext context) {
    final pendientesCount = _allEvents.where((e) => e.syncStatus == 'PENDIENTE').length;
    final erroresCount = _allEvents.where((e) => e.syncStatus == 'ERROR').length;
    final enviadosCount = _allEvents.where((e) => e.syncStatus == 'SINCRONIZADO').length;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            AgroHeader(
              title: 'Envíos',
              subtitle: 'Cola de sincronización Offline-First',
              onBack: Navigator.of(context).canPop() ? () => Navigator.of(context).pop() : null,
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _loadData,
                color: AppColors.primary,
                child: ListView(
                  padding: const EdgeInsets.all(16),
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
                              Text(
                                _isOnline ? 'Conexión disponible' : 'Modo sin señal',
                                style: const TextStyle(fontSize: 13.5, color: AppColors.textSecondary),
                              ),
                              AgroStatusBadge(
                                label: _isOnline ? 'Lista para enviar' : 'Offline',
                                tone: _isOnline ? AgroBadgeTone.optimal : AgroBadgeTone.warning,
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Text(
                            '$pendientesCount pendientes · $erroresCount con error · $enviadosCount enviados',
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                          const SizedBox(height: 12),
                          ElevatedButton.icon(
                            onPressed: _isSyncing ? null : _sincronizar,
                            icon: _isSyncing
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                                  )
                                : const Icon(Icons.sync_rounded, size: 20),
                            label: Text(_isSyncing ? 'Sincronizando...' : 'Sincronizar ahora'),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    if (_allEvents.isEmpty)
                      const AgroEmptyState(
                        icon: Icons.cloud_done_outlined,
                        iconColor: AppColors.success,
                        iconBg: AppColors.successLight,
                        title: 'Cola de envíos vacía',
                        subtitle: 'No hay transacciones pendientes por enviar al servidor.',
                      )
                    else
                      ..._allEvents.map((tx) {
                        final isSent = tx.syncStatus == 'SINCRONIZADO';
                        final isErr = tx.syncStatus == 'ERROR';
                        final sign = tx.isIngreso ? '+' : (tx.isTraspaso ? '' : '-');
                        final hora = _formatHora(tx.fechaLocal);
                        final sub = isSent
                            ? 'Confirmado $hora · ID ${tx.shortUuid}'
                            : (isErr
                                ? '${tx.errorMensaje ?? "Error de red"} · intento ${tx.intentos}/5'
                                : 'ID ${tx.shortUuid} · pendiente de envío');

                        return Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: AppColors.card,
                            borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                            border: Border.all(color: isErr ? AppColors.errorBorder : AppColors.border),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '${tx.insumoNombre} · $sign${formatStockNumber(tx.cantidad)} ${tx.unidadMedida}',
                                      style: const TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                  ),
                                  AgroStatusBadge(
                                    label: isSent ? 'Enviado' : (isErr ? 'Error' : 'Pendiente'),
                                    tone: isSent
                                        ? AgroBadgeTone.optimal
                                        : (isErr ? AgroBadgeTone.critical : AgroBadgeTone.warning),
                                    compact: true,
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(sub, style: AppTheme.metadataStyle),
                            ],
                          ),
                        );
                      }),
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
