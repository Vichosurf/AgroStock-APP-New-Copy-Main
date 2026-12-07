# Prompt para IA en Android Studio (Compilación y Pruebas de AgroStock Flutter)

Copia y pega este documento completo en el asistente de IA de **Android Studio** con el repositorio `TheNiuR/AgroStock-APP` abierto:

---

## Contexto del Proyecto
Estoy trabajando en la aplicación móvil **AgroStock** (Flutter + SQLite Offline-First) ubicada en este repositorio.
- El backend FastAPI ya está desplegado en Railway en: `https://function-bun-production-569d7430.up.railway.app` (configurado en `lib/core/constants/api_constants.dart`).
- El código Dart de la app está completo en `lib/` (`main.dart`, `models/`, `services/`, `core/database/database_helper.dart`, `screens/`), y los tests unitarios están en `test/sync_transaction_test.dart`.
- **Nota**: El repositorio actualmente contiene `lib/`, `test/` y `pubspec.yaml`, pero puede que falte generar la carpeta nativa `android/` (y/o `assets/images/`) en este equipo.

## Tareas que necesito que ejecutes paso a paso

1. **Verificar/Generar plataforma Android y dependencias**:
   - Ejecuta `flutter doctor` para verificar el SDK de Flutter y Android.
   - Si no existe la carpeta `android/`, ejecuta `flutter create --platforms=android .` (sin sobrescribir `lib/`, `test/` ni `pubspec.yaml`).
   - Asegúrate de que `assets/images/` exista (si falta, crea el directorio o ajusta `pubspec.yaml` si no hay imágenes aún) para que `flutter pub get` no falle.
   - Ejecuta `flutter pub get`.

2. **Configurar permisos y AndroidManifest**:
   - Verifica `android/app/src/main/AndroidManifest.xml` e incluye:
     - `<uses-permission android:name="android.permission.INTERNET" />`
     - `<uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" />`
   - Verifica que `minSdk` en `android/app/build.gradle` (o `build.gradle.kts`) sea al menos `21`.

3. **Ejecutar análisis y pruebas Flutter (`UT-06`)**:
   - Ejecuta `flutter analyze` y corrige cualquier error de compilación o importación si aparece.
   - Ejecuta `flutter test` y muéstrame la salida completa de `test/sync_transaction_test.dart`.

4. **Compilar APK y probar en Emulador / Dispositivo (`IT-02`)**:
   - Ejecuta `flutter build apk --release` y dime la ruta exacta del APK generado (`build/app/outputs/flutter-apk/app-release.apk`).
   - Lanza la app en el emulador Android (`flutter run`) y guíame para probar:
     - **Login Operario**: RUT `14821903K` / PIN `123456`
     - **Login Operario Sanitario (DIIO)**: RUT `173334445` / PIN `123456` (DIIO válido: `CL-123456789`)
     - **Login Asistente Bodega (Ingresos)**: RUT `162223334` / PIN `123456`
     - **Login Administrador (Reportes)**: RUT `151112223` / PIN `123456`
     - **Prueba Offline-First**: activar Modo Avión en el emulador, registrar un retiro, desactivar Modo Avión y comprobar que la sincronización automática (o manual desde la pestaña Movimientos) envía el lote a `https://function-bun-production-569d7430.up.railway.app/api/v1/sync/batch`.
