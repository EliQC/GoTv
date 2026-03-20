import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hive/hive.dart';
import 'package:video_player/video_player.dart';

import '../accounts/accounts_screen.dart';
import '../home/home_screen_with_movies.dart';
import '../../models/xtream_account_model.dart';

class IntroSplashScreen extends StatefulWidget {
  const IntroSplashScreen({super.key});

  @override
  State<IntroSplashScreen> createState() => _IntroSplashScreenState();
}

class _IntroSplashScreenState extends State<IntroSplashScreen> {
  // Ruta esperada para el video de intro.
  // Puedes reemplazar el archivo sin tocar el código.
  static const String _introVideoAsset = 'assets/intro/videos/intro.mp4';

  // Controlador nativo de video_player.
  VideoPlayerController? _videoController;
  Timer? _safetyTimer;
  Timer? _hardFailSafeTimer;
  bool _navigated = false;
  bool _isReady = false;
  bool _showVideo = false;

  // Construye una superficie de video que cubre toda la pantalla tanto en
  // TV horizontal como en móvil vertical, recortando solo lo necesario.
  Widget _buildResponsiveVideo() {
    final controller = _videoController;
    if (!_isReady || controller == null || !controller.value.isInitialized) {
      return const SizedBox.expand();
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final videoSize = controller.value.size;
        final videoAspectRatio = videoSize.width / videoSize.height;
        final screenAspectRatio = constraints.maxWidth / constraints.maxHeight;

        double width;
        double height;

        if (videoAspectRatio > screenAspectRatio) {
          height = constraints.maxHeight;
          width = height * videoAspectRatio;
        } else {
          width = constraints.maxWidth;
          height = width / videoAspectRatio;
        }

        return Center(
          child: SizedBox(
            width: width,
            height: height,
            child: VideoPlayer(controller),
          ),
        );
      },
    );
  }

  @override
  void initState() {
    super.initState();
    // Failsafe global: nunca quedarse en negro por un init colgado en TV.
    _hardFailSafeTimer = Timer(const Duration(seconds: 10), _goNext);
    _startIntro();
  }

  // Inicializa y reproduce el video automáticamente.
  Future<void> _startIntro() async {
    try {
      final controller = VideoPlayerController.asset(_introVideoAsset);
      _videoController = controller;
      await controller.initialize().timeout(const Duration(seconds: 4));

      if (!mounted) return;

      setState(() => _isReady = true);

      controller
        ..setLooping(false)
        ..play();

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() => _showVideo = true);
      });

      // Listener para detectar fin real del video.
      controller.addListener(_handleVideoTick);

      // Timeout de seguridad (~duración esperada) por si no llega el evento final.
      _safetyTimer = Timer(const Duration(seconds: 7), _goNext);
    } catch (_) {
      // Si falta el asset, no bloqueamos la app: continuamos rápido.
      _safetyTimer = Timer(const Duration(milliseconds: 600), _goNext);
    }
  }

  void _handleVideoTick() {
    final c = _videoController;
    if (c == null || !c.value.isInitialized) return;

    final isFinished = c.value.position >= c.value.duration;
    if (isFinished) {
      _goNext();
    }
  }

  // Navega a Home si hay cuentas guardadas; de lo contrario, a Accounts.
  void _goNext() {
    if (!mounted || _navigated) return;
    _navigated = true;
    _hardFailSafeTimer?.cancel();

    final accountsBox = Hive.box<XtreamAccount>('accounts');
    final savedAccounts = accountsBox.values.toList();
    final Widget nextScreen = savedAccounts.isNotEmpty
      ? HomeScreenWithMovies(account: savedAccounts.first)
        : const AccountsScreen();

    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => nextScreen),
    );
  }

  @override
  void dispose() {
    _hardFailSafeTimer?.cancel();
    _safetyTimer?.cancel();
    _videoController?.removeListener(_handleVideoTick);
    _videoController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          AnimatedOpacity(
            duration: const Duration(milliseconds: 220),
            opacity: _showVideo ? 1 : 0,
            child: _buildResponsiveVideo(),
          ),
        ],
      ),
    );
  }
}
