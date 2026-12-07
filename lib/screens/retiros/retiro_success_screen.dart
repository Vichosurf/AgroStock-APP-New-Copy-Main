import 'package:flutter/material.dart';
import '../../core/constants/app_colors.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/agro_header.dart';
import '../../core/widgets/agro_ui_components.dart';
import '../../models/sync_transaction_model.dart';
import '../../services/auth_service.dart';
import '../home/main_navigation_screen.dart';
import 'quick_movement_sheet.dart';

class RetiroSuccessScreen extends StatelessWidget {
  final SyncTransactionModel transaccion;
  final double? stockRestante;

  const RetiroSuccessScreen({
    super.key,
    required this.transaccion,
    this.stockRestante,
  });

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

  @override
  Widget build(BuildContext context) {
    final user = AuthService.instance.currentUser;
    final rolLabel = user?.rol ?? 'Operario';
    final isIngreso = transaccion.isIngreso;
    final isTraspaso = transaccion.isTraspaso;
    final isSent = transaccion.syncStatus == 'SINCRONIZADO';
    final cantFmt = formatStockNumber(transaccion.cantidad);
    final rest = stockRestante ?? transaccion.stockResultante;
    final restFmt = rest != null
        ? '${formatStockNumber(rest)} ${transaccion.unidadMedida}'
        : 'Actualizado en SQLite';

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            AgroHeader(
              title: isIngreso
                  ? 'Entrada registrada'
                  : (isTraspaso ? 'Traspaso registrado' : 'Salida registrada'),
              subtitle: 'Comprobante local SQLite',
              onBack: Navigator.of(context).canPop() ? () => Navigator.of(context).pop() : null,
            ),

            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 8),
                    Center(
                      child: Container(
                        width: 68,
                        height: 68,
                        decoration: BoxDecoration(
                          color: isTraspaso ? AppColors.infoAccent : AppColors.emerald,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(Icons.check_rounded, color: Colors.white, size: 38),
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Guardado en este dispositivo',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'El movimiento y su respaldo en cola de sincronización quedaron asegurados.',
                      textAlign: TextAlign.center,
                      style: AppTheme.metadataStyle,
                    ),
                    const SizedBox(height: 16),

                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: AppColors.card,
                        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Column(
                        children: [
                          _buildDetailRow('Insumo', transaccion.insumoNombre),
                          const Divider(height: 18),
                          _buildDetailRow(
                            'Cantidad',
                            '${isIngreso ? "+" : (isTraspaso ? "" : "-")}$cantFmt ${transaccion.unidadMedida}',
                          ),
                          if (transaccion.centroCosto != null && transaccion.centroCosto!.isNotEmpty) ...[
                            const Divider(height: 18),
                            _buildDetailRow(isIngreso ? 'Bodega destino' : 'Centro de costo', transaccion.centroCosto!),
                          ],
                          if (transaccion.lote != null && transaccion.lote!.isNotEmpty) ...[
                            const Divider(height: 18),
                            _buildDetailRow('Lote (FEFO)', transaccion.lote!),
                          ],
                          if (transaccion.diio != null && transaccion.diio!.isNotEmpty) ...[
                            const Divider(height: 18),
                            _buildDetailRow('Animal (DIIO)', transaccion.diio!),
                          ],
                          if (transaccion.documentoReferencia != null &&
                              transaccion.documentoReferencia!.isNotEmpty) ...[
                            const Divider(height: 18),
                            _buildDetailRow('Documento guía', transaccion.documentoReferencia!),
                          ],
                          const Divider(height: 18),
                          _buildDetailRow('Stock resultante', restFmt),
                          const Divider(height: 18),
                          _buildDetailRow('Responsable', '$rolLabel · ${transaccion.rutUsuario}'),
                          const Divider(height: 18),
                          _buildDetailRow('Fecha y hora', _formatFechaHora(transaccion.fechaLocal)),
                          const Divider(height: 18),
                          _buildDetailRow('ID de transacción', transaccion.shortUuid),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: isSent ? AppColors.successLight : AppColors.warningLight,
                        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                        border: Border.all(
                          color: isSent ? AppColors.successBorder : AppColors.warningBorder,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            isSent ? Icons.cloud_done_outlined : Icons.sync_rounded,
                            color: isSent ? AppColors.success : AppColors.warning,
                            size: 22,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  isSent ? 'Registro confirmado' : 'Pendiente de sincronización',
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w700,
                                    color: isSent ? AppColors.success : AppColors.warning,
                                  ),
                                ),
                                Text(
                                  isSent
                                      ? 'El movimiento ya figura confirmado en el sistema.'
                                      : 'Se enviará automáticamente apenas el teléfono detecte cobertura.',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: isSent ? AppColors.success : AppColors.warning,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 22),

                    ElevatedButton.icon(
                      onPressed: () async {
                        final tx = await showQuickMovementSheet(
                          context,
                          initialMode: isIngreso ? QuickMovementMode.entrada : QuickMovementMode.salida,
                        );
                        if (tx != null && context.mounted) {
                          Navigator.of(context).pushReplacement(
                            MaterialPageRoute(
                              builder: (_) => RetiroSuccessScreen(
                                transaccion: tx,
                                stockRestante: tx.stockResultante,
                              ),
                            ),
                          );
                        }
                      },
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Registrar otro movimiento'),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton(
                      onPressed: () {
                        Navigator.of(context).pushAndRemoveUntil(
                          MaterialPageRoute(
                            builder: (_) => const MainNavigationScreen(initialIndex: 0),
                          ),
                          (route) => false,
                        );
                      },
                      child: const Text('Volver al inicio'),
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

  Widget _buildDetailRow(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Flexible(
          flex: 4,
          child: Text(
            label,
            style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          flex: 5,
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}
