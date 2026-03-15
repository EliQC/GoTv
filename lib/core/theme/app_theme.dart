import 'package:flutter/material.dart';

// Configuración central del tema visual de GOOTV.
// Tema oscuro estilo Netflix con Material 3.
class AppTheme {
	AppTheme._();

	// Paleta base de la marca GOOTV.
	// Definimos colores como constantes para reutilizarlos en toda la app.
	static const Color primary = Color(0xFFFF008C);
	static const Color background = Color(0xFF0D0D0D);
	static const Color surface = Color(0xFF1A1A1A);
	static const Color textPrimary = Color(0xFFFFFFFF);
	static const Color textSecondary = Color(0xFFB3B3B3);

	// Tema oscuro global.
	// Este getter se usa desde MaterialApp para aplicar una apariencia uniforme.
	static ThemeData get darkTheme {
		// ColorScheme define el sistema de colores principal en Material 3.
		const colorScheme = ColorScheme.dark(
			primary: primary,
			secondary: primary,
			surface: surface,
			onPrimary: textPrimary,
			onSecondary: textPrimary,
			onSurface: textPrimary,
		);

		// ThemeData agrupa estilos globales de widgets comunes.
		return ThemeData(
			// Activamos Material 3 para usar componentes y comportamiento modernos.
			useMaterial3: true,
			brightness: Brightness.dark,
			// Fondo base para pantallas tipo Scaffold.
			scaffoldBackgroundColor: background,
			colorScheme: colorScheme,
			// Estilo de AppBar reutilizable en toda la aplicación.
			appBarTheme: const AppBarTheme(
				backgroundColor: background,
				foregroundColor: textPrimary,
				centerTitle: false,
				elevation: 0,
			),
			// Apariencia estándar de Cards.
			cardTheme: CardThemeData(
				color: surface,
				shape: RoundedRectangleBorder(
					borderRadius: BorderRadius.circular(12),
				),
			),
			// Tipografías globales para títulos y texto general.
			textTheme: const TextTheme(
				headlineLarge: TextStyle(color: textPrimary, fontWeight: FontWeight.w700),
				headlineMedium: TextStyle(color: textPrimary, fontWeight: FontWeight.w700),
				titleLarge: TextStyle(color: textPrimary, fontWeight: FontWeight.w600),
				titleMedium: TextStyle(color: textPrimary, fontWeight: FontWeight.w500),
				bodyLarge: TextStyle(color: textPrimary),
				bodyMedium: TextStyle(color: textSecondary),
				bodySmall: TextStyle(color: textSecondary),
			),
			// Color por defecto para iconos.
			iconTheme: const IconThemeData(color: textPrimary),
			// Separadores visuales suaves para listas y secciones.
			dividerColor: textSecondary.withValues(alpha: 0.2),
			// Estilo base para campos de texto e inputs.
			inputDecorationTheme: InputDecorationTheme(
				filled: true,
				fillColor: surface,
				labelStyle: const TextStyle(color: textSecondary),
				hintStyle: const TextStyle(color: textSecondary),
				border: OutlineInputBorder(
					borderRadius: BorderRadius.circular(12),
					borderSide: BorderSide.none,
				),
			),
		);
	}
}
