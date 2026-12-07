import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../constants/app_colors.dart';
import '../theme/app_theme.dart';

/// Severidad de semáforo de 3 niveles (+ info) según Design Tokens.
enum AgroBadgeTone { optimal, warning, critical, info, neutral }

/// Badge semántico pastel con texto de alto contraste.
class AgroStatusBadge extends StatelessWidget {
  final String label;
  final AgroBadgeTone tone;
  final IconData? icon;
  final bool compact;

  const AgroStatusBadge({
    super.key,
    required this.label,
    required this.tone,
    this.icon,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final Color bg;
    final Color fg;

    switch (tone) {
      case AgroBadgeTone.optimal:
        bg = AppColors.successLight;
        fg = AppColors.success;
        break;
      case AgroBadgeTone.warning:
        bg = AppColors.warningLight;
        fg = AppColors.warning;
        break;
      case AgroBadgeTone.critical:
        bg = AppColors.errorLight;
        fg = AppColors.error;
        break;
      case AgroBadgeTone.info:
        bg = AppColors.infoLight;
        fg = AppColors.info;
        break;
      case AgroBadgeTone.neutral:
        bg = AppColors.surfaceSubtle;
        fg = AppColors.olive;
        break;
    }

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : 10,
        vertical: compact ? 3 : 5,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: compact ? 12 : 13, color: fg),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: compact ? 11.5 : 12,
                fontWeight: FontWeight.w700,
                color: fg,
                height: 1.1,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Caja de ícono 44x44 contextual por categoría agropecuaria / lechera.
class AgroCategoryIcon extends StatelessWidget {
  final String categoria;
  final double size;

  const AgroCategoryIcon({
    super.key,
    required this.categoria,
    this.size = 44,
  });

  static ({IconData icon, Color bg, Color fg}) styleFor(String categoria) {
    final c = categoria.toLowerCase();
    if (c.contains('sanitario') || c.contains('fármaco') || c.contains('med')) {
      return (
        icon: Icons.vaccines_outlined,
        bg: const Color(0xFFFEF2F2),
        fg: const Color(0xFFB91C1C),
      );
    }
    if (c.contains('higiene') || c.contains('sala') || c.contains('ordeñ')) {
      return (
        icon: Icons.water_drop_outlined,
        bg: const Color(0xFFEFF6FF),
        fg: const Color(0xFF1D4ED8),
      );
    }
    if (c.contains('nutrici') || c.contains('sal') || c.contains('alimento')) {
      return (
        icon: Icons.grain_rounded,
        bg: const Color(0xFFFFFBEB),
        fg: const Color(0xFFB45309),
      );
    }
    if (c.contains('fertiliz')) {
      return (
        icon: Icons.grass_rounded,
        bg: const Color(0xFFECFDF5),
        fg: const Color(0xFF047857),
      );
    }
    if (c.contains('herbicida') || c.contains('fitosan')) {
      return (
        icon: Icons.spa_outlined,
        bg: const Color(0xFFF5F3FF),
        fg: const Color(0xFF6D28D9),
      );
    }
    if (c.contains('sag') || c.contains('identific') || c.contains('repuesto')) {
      return (
        icon: Icons.sell_outlined,
        bg: const Color(0xFFF0FDF4),
        fg: AppColors.primary,
      );
    }
    return (
      icon: Icons.inventory_2_outlined,
      bg: AppColors.surfaceSubtle,
      fg: AppColors.primary,
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = styleFor(categoria);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: st.bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(
        st.icon,
        color: st.fg,
        size: size * 0.52,
      ),
    );
  }
}

/// Estado vacío amigable con ícono ilustrativo, título, subtítulo y botón CTA opcional.
class AgroEmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Color? iconColor;
  final Color? iconBg;

  const AgroEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.actionLabel,
    this.onAction,
    this.iconColor,
    this.iconBg,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: iconBg ?? AppColors.surfaceSubtle,
              shape: BoxShape.circle,
            ),
            child: Icon(
              icon,
              size: 28,
              color: iconColor ?? AppColors.primary,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 13.5,
              color: AppColors.textSecondary,
              height: 1.4,
            ),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: 16),
            SizedBox(
              height: 46,
              child: ElevatedButton.icon(
                onPressed: () {
                  HapticFeedback.selectionClick();
                  onAction!();
                },
                icon: const Icon(Icons.add_rounded, size: 20),
                label: Text(actionLabel!),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Chip táctil ergonómico (>= 40dp altura) para filtros horizontales y centros de costo.
class AgroFilterChipPill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;
  final Color? selectedColor;

  const AgroFilterChipPill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
    this.selectedColor,
  });

  @override
  Widget build(BuildContext context) {
    final activeColor = selectedColor ?? AppColors.primary;
    return Material(
      color: selected ? activeColor : AppColors.card,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        borderRadius: BorderRadius.circular(999),
        child: Container(
          constraints: const BoxConstraints(minHeight: 40),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected ? activeColor : AppColors.inputBorder,
              width: 1.2,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: 15,
                  color: selected ? Colors.white : AppColors.textSecondary,
                ),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: selected ? Colors.white : AppColors.olive,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Formateo uniforme de cantidades numéricas (quita .0 innecesarios).
String formatStockNumber(double value) {
  if (value % 1 == 0) return value.toInt().toString();
  return value.toStringAsFixed(1);
}

/// Formatea montos en pesos chilenos con separador de miles por punto (ej. 330000 -> '$330.000').
String formatClp(double amount) {
  final rounded = amount.round();
  final isNegative = rounded < 0;
  final digits = rounded.abs().toString();
  final buffer = StringBuffer();
  for (int i = 0; i < digits.length; i++) {
    final fromEnd = digits.length - i;
    if (i > 0 && fromEnd % 3 == 0) {
      buffer.write('.');
    }
    buffer.write(digits[i]);
  }
  return '${isNegative ? '-' : ''}\$${buffer.toString()}';
}

/// Extrae iniciales de un nombre completo (ej. 'Rosa Vera' -> 'RV', 'Rosa Vera · Bodeguera' -> 'RV').
String userInitials(String nombre) {
  final primaryPart = nombre.split('·').first.trim();
  final words = primaryPart
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty && RegExp(r'[A-Za-zÁÉÍÓÚÜÑáéíóúüñ0-9]').hasMatch(w[0]))
      .toList();
  if (words.isEmpty) return 'AS';
  if (words.length == 1) {
    final w = words.first;
    return (w.length >= 2 ? w.substring(0, 2) : w).toUpperCase();
  }
  return '${words[0][0]}${words[1][0]}'.toUpperCase();
}

/// Acorta nombres de bodega eliminando 'Bodega ' y 'Bodega de ' (evita "de Nutrición Animal").
String formatBodegaShort(String bodega) {
  final cleaned = bodega.replaceFirst(RegExp(r'^Bodega\s+(de\s+)?', caseSensitive: false), '').trim();
  return cleaned.isEmpty ? bodega : cleaned;
}

/// Centros de costo estándar de una lechería (Guía sección 3.D).
const List<String> kCentrosDeCostoLecheria = [
  'Sala de Ordeña',
  'Vacas en Producción',
  'Ternerera',
  'Potreros / Praderas',
  'Clínica / Manga',
  'Mantención',
];
