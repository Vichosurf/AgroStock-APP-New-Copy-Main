import 'package:flutter/foundation.dart';

/// Bus reactivo ligero para sincronizar todas las pestañas de AgroStock
/// (Dashboard, Inventario, Kardex, Control/Envíos y píldora de estado superior)
/// sin depender de paquetes externos de estado.
class AgroDataBus {
  AgroDataBus._();
  static final AgroDataBus instance = AgroDataBus._();

  /// Se incrementa cada vez que cambian insumos, movimientos, bodegas o cola de sync.
  final ValueNotifier<int> version = ValueNotifier<int>(0);

  /// Cantidad en vivo de transacciones pendientes/error en cola local SQLite.
  final ValueNotifier<int> pendingSyncCount = ValueNotifier<int>(0);

  /// Cantidad en vivo de alertas activas (bajo stock + vencimientos < 30 días).
  final ValueNotifier<int> activeAlertsCount = ValueNotifier<int>(0);

  /// Bodega activa seleccionada desde el encabezado contextual del Dashboard.
  /// 'Todas' muestra el consolidado del predio Moncopulli.
  final ValueNotifier<String> selectedBodega = ValueNotifier<String>('Todas');

  /// Segmento inicial deseado al navegar a la pestaña Control (0: Stock Bajo, 1: Vencimientos, 2: Envíos).
  final ValueNotifier<int> controlTabSegment = ValueNotifier<int>(0);

  void notifyDataChanged() {
    version.value = version.value + 1;
  }

  void setPendingSyncCount(int count) {
    if (pendingSyncCount.value != count) {
      pendingSyncCount.value = count;
    }
  }

  void setActiveAlertsCount(int count) {
    if (activeAlertsCount.value != count) {
      activeAlertsCount.value = count;
    }
  }

  void setSelectedBodega(String bodega) {
    if (selectedBodega.value != bodega) {
      selectedBodega.value = bodega;
    }
  }
}
