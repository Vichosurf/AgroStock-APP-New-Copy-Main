import 'package:flutter/material.dart';
import '../../../core/constants/app_colors.dart';

class AgroStockLogo extends StatelessWidget {
  final double height;
  final bool showText;

  const AgroStockLogo({
    super.key,
    this.height = 110,
    this.showText = true,
  });

  @override
  Widget build(BuildContext context) {
    final bool isCompact = height < 90;
    final double circleSize = isCompact ? (showText ? height * 0.56 : height * 0.85) : 64;
    final double iconSize = circleSize * 0.62;
    final double fontSize = isCompact ? 20 : 26;

    return Image.asset(
      'assets/images/logo_agrostock.png',
      height: height,
      fit: BoxFit.contain,
      errorBuilder: (context, error, stackTrace) {
        // Fallback visual adaptable que nunca se desborda ni superpone con widgets inferiores
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: circleSize,
              height: circleSize,
              decoration: BoxDecoration(
                color: AppColors.primary.withOpacity(0.12),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.eco,
                size: iconSize,
                color: AppColors.primary,
              ),
            ),
            if (showText) ...[
              SizedBox(height: isCompact ? 6 : 8),
              RichText(
                text: TextSpan(
                  children: [
                    TextSpan(
                      text: 'Agro',
                      style: TextStyle(
                        fontSize: fontSize,
                        fontWeight: FontWeight.w900,
                        color: AppColors.primary,
                        letterSpacing: -0.5,
                      ),
                    ),
                    TextSpan(
                      text: 'Stock',
                      style: TextStyle(
                        fontSize: fontSize,
                        fontWeight: FontWeight.w900,
                        color: AppColors.dark,
                        letterSpacing: -0.5,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}
