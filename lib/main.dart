import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'core/database/database_helper.dart';
import 'core/theme/app_theme.dart';
import 'screens/auth/login_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Inicializar base de datos local SQLite y sembrar catálogo base
  try {
    await DatabaseHelper.instance.database;
  } catch (e) {
    debugPrint('Inicialización base de datos SQLite: $e');
  }

  // Configurar barra de estado transparente y estilo limpio
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
    ),
  );

  runApp(const AgroStockApp());
}

class AgroStockApp extends StatelessWidget {
  const AgroStockApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AgroStock - Agrícola Moncopulli',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      home: const LoginScreen(),
    );
  }
}
