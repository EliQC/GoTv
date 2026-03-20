import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'core/theme/app_theme.dart';
import 'features/splash/intro_splash_screen.dart';
import 'models/epg_program_model.dart';
import 'models/xtream_account_model.dart';


// Punto de entrada principal de la aplicación.
// Aquí arrancamos Flutter y montamos el widget raíz.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Hive.initFlutter();
  Hive.registerAdapter(XtreamAccountAdapter());
  Hive.registerAdapter(EpgProgramAdapter());
  await Hive.openBox<XtreamAccount>('accounts');
  await Hive.openBox('favorites');
  await Hive.openBox<List>('epg');
  await Hive.openBox('epg_meta');
 
  runApp(const GootvApp());
}

// Widget raíz de GOOTV.
// Esta clase centraliza la configuración global de la app:
// - Tema
// - Pantalla inicial
// - Configuración visual general de MaterialApp
class GootvApp extends StatelessWidget {
  const GootvApp({super.key});

  @override
  Widget build(BuildContext context) {
    // MaterialApp define el contenedor principal de navegación y estilo.
    return MaterialApp(
      // Oculta la etiqueta "DEBUG" en la esquina superior derecha.
      debugShowCheckedModeBanner: false,
      // Tema oscuro personalizado definido en core/theme.
      theme: AppTheme.darkTheme,
      // Pantalla inicial al abrir la aplicación.
      home: const IntroSplashScreen(),
    );
  }
}
