class ApiConstants {
  // URL base hacia FastAPI desplegada en Railway
  static const String baseUrl = 'https://function-bun-production-569d7430.up.railway.app';

  // Endpoints de Autenticación
  static const String login = '/api/v1/auth/login';
  static const String verifyPin = '/api/v1/auth/verify-pin';
  static const String refreshToken = '/api/v1/auth/refresh';
  static const String logout = '/api/v1/auth/logout';

  // Endpoints de Insumos, Catálogos e Inventario
  static const String insumos = '/api/v1/insumos';
  static const String insumoDetail = '/api/v1/insumos/';
  static const String bodegas = '/api/v1/bodegas';
  static const String categorias = '/api/v1/categorias';

  // Sincronización Offline-First Idempotente (Lotes)
  static const String syncBatch = '/api/v1/sync/batch';
  static const String syncStatus = '/api/v1/sync/status';

  // Movimientos, Compras y Trazabilidad DIIO
  static const String movimientos = '/api/v1/movimientos';
  static const String compras = '/api/v1/compras';
  static const String proveedores = '/api/v1/proveedores';
  static const String animales = '/api/v1/animales/';
  static const String animalesList = '/api/v1/animales';

  // Administración y Réplica Cloud
  static const String adminUsuarios = '/api/v1/admin/usuarios';
  static const String adminAuditoria = '/api/v1/admin/auditoria';
  static const String adminSyncSupabase = '/api/v1/admin/sync-supabase';
  static const String adminResetTransacciones = '/api/v1/admin/reset-transacciones?confirm=true';
  static const String adminUsuariosPendientes = '/api/v1/admin/usuarios/pendientes';
  static const String registerRequest = '/api/v1/auth/register-request';
}
