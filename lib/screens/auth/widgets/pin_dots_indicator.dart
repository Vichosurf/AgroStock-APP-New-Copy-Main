import 'package:flutter/material.dart';
import '../../../core/constants/app_colors.dart';

class PinDotsIndicator extends StatelessWidget {
  final String pin;
  final int maxLength;
  final bool isVisible;
  final VoidCallback onToggleVisibility;

  const PinDotsIndicator({
    super.key,
    required this.pin,
    this.maxLength = 6,
    required this.isVisible,
    required this.onToggleVisibility,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 58,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border, width: 1.2),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0A000000),
            blurRadius: 4,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          const SizedBox(width: 32), // Balance para centrar los puntos
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(maxLength, (index) {
                final isFilled = index < pin.length;

                if (isVisible && isFilled) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                    child: Text(
                      pin[index],
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: AppColors.primary,
                      ),
                    ),
                  );
                }

                return Container(
                  margin: const EdgeInsets.symmetric(horizontal: 7),
                  width: 16,
                  height: 16,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isFilled ? AppColors.primary : Colors.transparent,
                    border: Border.all(
                      color: isFilled ? AppColors.primary : AppColors.border,
                      width: 2,
                    ),
                  ),
                );
              }),
            ),
          ),
          IconButton(
            icon: Icon(
              isVisible ? Icons.visibility : Icons.visibility_off,
              color: AppColors.textMuted,
              size: 22,
            ),
            onPressed: onToggleVisibility,
            tooltip: isVisible ? 'Ocultar PIN' : 'Mostrar PIN',
          ),
        ],
      ),
    );
  }
}
