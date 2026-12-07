import 'package:flutter/material.dart';
import '../constants/app_colors.dart';
import '../database/database_helper.dart';
import '../theme/app_theme.dart';
import '../../models/sync_transaction_model.dart';
import 'agro_ui_components.dart';

/// Tarjeta unificada de movimiento para Kardex y Actividad Reciente (Guía 3.E):
/// - Flecha verde hacia abajo (↓) para Entradas
/// - Flecha naranja/roja hacia arriba (↑) para Salidas
/// - Flecha azul bidireccional (⇄) para Traspasos entre bodegas
/// - Muestra centro de costo / proveedor / DIIO, hora, responsable y stock resultante.
class MovementTimelineCard extends StatelessWidget {
  final SyncTransactionModel tx;
  final VoidCallback? onTap;

  const MovementTimelineCard({
    super.key,
    required this.tx,
    this.onTap,
  });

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
    final isIngreso = tx.isIngreso;
    final isTraspaso = tx.isTraspaso;
    final isSent = tx.syncStatus == 'SINCRONIZADO';
    final isErr = tx.syncStatus == 'ERROR';

    final IconData dirIcon;
    final Color iconBg;
    final Color iconFg;
    final Color qtyColor;
    final String sign;

    if (isIngreso) {
      dirIcon = Icons.south_rounded; // ↓ Entrada a bodega
      iconBg = AppColors.successLight;
      iconFg = AppColors.success;
      qtyColor = AppColors.success;
      sign = '+';
    } else if (isTraspaso) {
      dirIcon = Icons.swap_horiz_rounded; // ⇄ Traspaso
      iconBg = AppColors.infoLight;
      iconFg = AppColors.info;
      qtyColor = AppColors.info;
      sign = '';
    } else {
      dirIcon = Icons.north_rounded; // ↑ Salida / Consumo
      iconBg = AppColors.outflowLight;
      iconFg = AppColors.outflow;
      qtyColor = AppColors.outflow;
      sign = '-';
    }

    final cantFmt = formatStockNumber(tx.cantidad);
    final hora = _formatHora(tx.fechaLocal);

    final String contextLine;
    if (tx.centroCosto != null && tx.centroCosto!.trim().isNotEmpty) {
      contextLine = tx.observacion.trim().isNotEmpty &&
              !tx.observacion.toLowerCase().contains(tx.centroCosto!.toLowerCase())
          ? '${tx.centroCosto} · ${tx.observacion}'
          : tx.centroCosto!;
    } else if (tx.observacion.trim().isNotEmpty) {
      contextLine = tx.observacion.trim();
    } else if (isIngreso) {
      contextLine = tx.documentoReferencia != null && tx.documentoReferencia!.isNotEmpty
          ? 'Guía ${tx.documentoReferencia}'
          : 'Recepción de proveedor';
    } else {
      contextLine = 'Consumo en terreno';
    }

    final cardContent = Container(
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
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: iconBg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(dirIcon, color: iconFg, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Fila 1: Nombre del producto + Cantidad movida destacada
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        tx.insumoNombre,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '$sign$cantFmt ${tx.unidadMedida}',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: qtyColor,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),

                // Fila 2: Centro de costo / Proveedor / Observación
                Text(
                  contextLine,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 6),

                // Fila 3: Metadatos (Hora, Responsable, DIIO, Stock resultante y Estado Sync)
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (hora.isNotEmpty)
                      Text(
                        hora,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textSecondary,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    if (tx.rutUsuario.isNotEmpty)
                      Text(
                        '· ${tx.rutUsuario}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textMuted,
                        ),
                      ),
                    if (tx.stockResultante != null)
                      AgroStatusBadge(
                        label: 'Stock: ${formatStockNumber(tx.stockResultante!)} ${tx.unidadMedida}',
                        tone: AgroBadgeTone.neutral,
                        compact: true,
                      ),
                    if (tx.diio != null && tx.diio!.isNotEmpty)
                      AgroStatusBadge(
                        label: 'DIIO ${DatabaseHelper.instance.formatDiioDisplay(tx.diio!)}',
                        tone: AgroBadgeTone.info,
                        icon: Icons.pets_outlined,
                        compact: true,
                      ),
                    if (tx.lote != null && tx.lote!.isNotEmpty)
                      AgroStatusBadge(
                        label: 'Lote ${tx.lote}',
                        tone: AgroBadgeTone.neutral,
                        compact: true,
                      ),
                    AgroStatusBadge(
                      label: isSent ? (isTraspaso ? 'Local' : 'Enviado') : (isErr ? 'Error' : 'Pendiente'),
                      tone: isSent
                          ? AgroBadgeTone.optimal
                          : (isErr ? AgroBadgeTone.critical : AgroBadgeTone.warning),
                      compact: true,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );

    if (onTap == null) return cardContent;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppTheme.cardRadius),
      child: cardContent,
    );
  }
}
