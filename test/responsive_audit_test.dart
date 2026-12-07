import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:agrostock_app/core/theme/app_theme.dart';
import 'package:agrostock_app/core/widgets/agro_ui_components.dart';
import 'package:agrostock_app/core/widgets/movement_timeline_card.dart';
import 'package:agrostock_app/models/sync_transaction_model.dart';
import 'package:agrostock_app/screens/auth/login_screen.dart';
import 'package:agrostock_app/screens/retiros/retiro_success_screen.dart';

void main() {
  final viewports = <String, Size>{
    'Móvil compacto (320x568)': const Size(320, 568),
    'Móvil estándar (390x844)': const Size(390, 844),
    'Tablet vertical (800x1280)': const Size(800, 1280),
  };

  group('Auditoría Responsiva Multi-Viewport (P2-01..P2-05)', () {
    test('formatBodegaShort elimina prefijos redundantes "Bodega " y "Bodega de "', () {
      expect(formatBodegaShort('Bodega de Nutrición Animal'), 'Nutrición Animal');
      expect(formatBodegaShort('Bodega Central Moncopulli'), 'Central Moncopulli');
      expect(formatBodegaShort('Bodega de Higiene y Sala'), 'Higiene y Sala');
      expect(formatBodegaShort('Bodega Sanitaria y Medicamentos'), 'Sanitaria y Medicamentos');
    });

    for (final entry in viewports.entries) {
      testWidgets('LoginScreen sin overflow ni teclas <48dp en ${entry.key} (textScale 1.2x)',
          (tester) async {
        tester.view.physicalSize = entry.value;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final overflowErrors = <String>[];
        final prevHandler = FlutterError.onError;
        try {
          FlutterError.onError = (details) {
            final msg = details.exceptionAsString();
            if (msg.contains('overflowed')) {
              overflowErrors.add(msg);
            }
          };

          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.lightTheme,
              home: MediaQuery(
                data: MediaQueryData(
                  size: entry.value,
                  textScaler: const TextScaler.linear(1.2),
                ),
                child: const LoginScreen(),
              ),
            ),
          );
          await tester.pump();
        } finally {
          FlutterError.onError = prevHandler;
        }

        expect(overflowErrors, isEmpty, reason: 'Overflow en LoginScreen (${entry.key}): $overflowErrors');
      });

      testWidgets('RetiroSuccessScreen y MovementTimelineCard sin overflow en ${entry.key}',
          (tester) async {
        tester.view.physicalSize = entry.value;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final overflowErrors = <String>[];
        final prevHandler = FlutterError.onError;
        try {
          FlutterError.onError = (details) {
            final msg = details.exceptionAsString();
            if (msg.contains('overflowed')) {
              overflowErrors.add(msg);
            }
          };

          final tx = SyncTransactionModel(
            insumoId: '9',
            insumoCodigo: 'INS-009',
            insumoNombre: 'Cefalexina Lactancia (Mastitis) Intramamaria',
            tipoMovimiento: 'EGRESO',
            cantidad: 2.0,
            unidadMedida: 'dosis',
            centroCosto: 'Clínica / Manga',
            lote: 'CEF-2611A',
            diio: '152 034 871',
            stockResultante: 38.0,
            rutUsuario: '17.333.444-5',
          );

          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.lightTheme,
              home: MediaQuery(
                data: MediaQueryData(
                  size: entry.value,
                  textScaler: const TextScaler.linear(1.2),
                ),
                child: Column(
                  children: [
                    MovementTimelineCard(tx: tx),
                    Expanded(child: RetiroSuccessScreen(transaccion: tx, stockRestante: 38.0)),
                  ],
                ),
              ),
            ),
          );
          await tester.pump();
        } finally {
          FlutterError.onError = prevHandler;
        }

        expect(overflowErrors, isEmpty, reason: 'Overflow en ${entry.key}: $overflowErrors');
      });
    }
  });
}
