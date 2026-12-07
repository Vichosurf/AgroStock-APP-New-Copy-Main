import 'package:flutter/material.dart';
import '../../../core/constants/app_colors.dart';

class NumericKeypad extends StatelessWidget {
  final Function(String) onDigitPress;
  final VoidCallback onClear;
  final VoidCallback onBackspace;

  const NumericKeypad({
    super.key,
    required this.onDigitPress,
    required this.onClear,
    required this.onBackspace,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildRow(['1', '2', '3']),
        const SizedBox(height: 10),
        _buildRow(['4', '5', '6']),
        const SizedBox(height: 10),
        _buildRow(['7', '8', '9']),
        const SizedBox(height: 10),
        _buildSpecialRow(),
      ],
    );
  }

  Widget _buildRow(List<String> digits) {
    return Row(
      children: digits.map((digit) {
        return Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5),
            child: _buildDigitButton(digit),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildDigitButton(String digit) {
    return SizedBox(
      height: 56,
      child: ElevatedButton(
        onPressed: () => onDigitPress(digit),
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.primary,
          foregroundColor: Colors.white,
          elevation: 2,
          shadowColor: Colors.black26,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          padding: EdgeInsets.zero,
        ),
        child: Text(
          digit,
          style: const TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }

  Widget _buildSpecialRow() {
    return Row(
      children: [
        // Botón BORRAR
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5),
            child: SizedBox(
              height: 56,
              child: ElevatedButton(
                onPressed: onClear,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.keySpecialBg,
                  foregroundColor: AppColors.keySpecialText,
                  elevation: 1,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  padding: EdgeInsets.zero,
                ),
                child: const Text(
                  'BORRAR',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ),
          ),
        ),
        // Dígito 0
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5),
            child: _buildDigitButton('0'),
          ),
        ),
        // Botón Retroceso (Backspace)
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5),
            child: SizedBox(
              height: 56,
              child: ElevatedButton(
                onPressed: onBackspace,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.keySpecialBg,
                  foregroundColor: AppColors.keySpecialText,
                  elevation: 1,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  padding: EdgeInsets.zero,
                ),
                child: const Icon(
                  Icons.backspace_outlined,
                  size: 22,
                  color: AppColors.keySpecialText,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
