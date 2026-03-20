import 'package:flutter/material.dart';
import 'dart:async';
import 'package:better_player_plus/better_player_plus.dart';

import '../../models/channel_model.dart';
import '../../models/xtream_account_model.dart';
import '../../services/xtream_vod_service.dart';
import '../player/player_screen.dart';
import 'widgets/movie_grid_view.dart';

/// FEATURE: Movies module for GoTV IPTV app.
///
/// New implementation that reuses existing service/model and is TV-oriented.
class MoviesScreenV2 extends StatefulWidget {
  final XtreamAccount account;

  const MoviesScreenV2({super.key, required this.account});

  @override
  State<MoviesScreenV2> createState() => _MoviesScreenV2State();
}

class _MoviesScreenV2State extends State<MoviesScreenV2> {
  // STREAM PRELOADING FOR FAST PLAYBACK
  //
  // When a movie card receives Android TV focus, preload that stream in the
  // background without starting playback. On OK, PlayerScreen reuses this
  // preloaded controller for faster startup.
  final XtreamVodService _vodService = const XtreamVodService();
  late Future<List<MovieModel>> _moviesFuture;
  BetterPlayerController? _preloadedPrimaryController;
  int? _preloadedPrimaryStreamId;
  BetterPlayerController? _preloadedSecondaryController;
  int? _preloadedSecondaryStreamId;
  Timer? _preloadDebounce;
  int _primaryPreloadToken = 0;
  int _secondaryPreloadToken = 0;
  List<MovieModel> _currentMovies = const <MovieModel>[];
  static const int _primaryPreCacheBytes = 28 * 1024 * 1024;
  static const int _secondaryPreCacheBytes = 10 * 1024 * 1024;

  @override
  void initState() {
    super.initState();
    _moviesFuture = _vodService.getVodStreams(
      username: widget.account.username,
      password: widget.account.password,
    );
  }

  String _buildMoviePlaybackUrl(MovieModel movie) {
    return 'http://192.168.10.2:80/movie/${widget.account.username}/${widget.account.password}/${movie.streamId}.m3u8';
  }

  BetterPlayerVideoFormat? _videoFormatForUrl(String url) {
    final lower = url.toLowerCase();
    if (lower.contains('.m3u8')) return BetterPlayerVideoFormat.hls;
    if (lower.contains('.mpd')) return BetterPlayerVideoFormat.dash;
    return null;
  }

  void _disposeController(BetterPlayerController? controller) {
    if (controller != null) {
      controller.dispose();
    }
  }

  void _disposeAllPreloaded({BetterPlayerController? except}) {
    if (!identical(_preloadedPrimaryController, except)) {
      _disposeController(_preloadedPrimaryController);
    }
    if (!identical(_preloadedSecondaryController, except)) {
      _disposeController(_preloadedSecondaryController);
    }
    if (!identical(_preloadedPrimaryController, except)) {
      _preloadedPrimaryController = null;
      _preloadedPrimaryStreamId = null;
    }
    if (!identical(_preloadedSecondaryController, except)) {
      _preloadedSecondaryController = null;
      _preloadedSecondaryStreamId = null;
    }
  }

  void _onMovieFocused(MovieModel movie) {
    _preloadDebounce?.cancel();
    _preloadDebounce = Timer(const Duration(milliseconds: 180), () {
      final focusedIndex = _currentMovies.indexWhere((m) => m.streamId == movie.streamId);
      final nextMovie = focusedIndex >= 0 && focusedIndex + 1 < _currentMovies.length
          ? _currentMovies[focusedIndex + 1]
          : null;

      unawaited(() async {
        await _preloadPrimary(movie);
        if (nextMovie != null && nextMovie.streamId != movie.streamId) {
          await _preloadSecondary(nextMovie);
        } else {
          _disposeController(_preloadedSecondaryController);
          _preloadedSecondaryController = null;
          _preloadedSecondaryStreamId = null;
        }
      }());
    });
  }

  Future<void> _preloadPrimary(MovieModel movie) async {
    if (_preloadedPrimaryStreamId == movie.streamId && _preloadedPrimaryController != null) {
      return;
    }

    if (_preloadedSecondaryStreamId == movie.streamId && _preloadedSecondaryController != null) {
      _disposeController(_preloadedPrimaryController);
      _preloadedPrimaryController = _preloadedSecondaryController;
      _preloadedPrimaryStreamId = _preloadedSecondaryStreamId;
      _preloadedSecondaryController = null;
      _preloadedSecondaryStreamId = null;
      return;
    }

    final token = ++_primaryPreloadToken;
    _disposeController(_preloadedPrimaryController);
    _preloadedPrimaryController = null;
    _preloadedPrimaryStreamId = null;

    final controller = await _createPreloadedController(
      movie,
      preCacheSizeBytes: _primaryPreCacheBytes,
    );
    if (controller == null) return;

    if (!mounted || token != _primaryPreloadToken) {
      controller.dispose();
      return;
    }

    _preloadedPrimaryController = controller;
    _preloadedPrimaryStreamId = movie.streamId;
  }

  Future<void> _preloadSecondary(MovieModel movie) async {
    if (_preloadedSecondaryStreamId == movie.streamId && _preloadedSecondaryController != null) {
      return;
    }

    if (_preloadedPrimaryStreamId == movie.streamId && _preloadedPrimaryController != null) {
      return;
    }

    final token = ++_secondaryPreloadToken;
    _disposeController(_preloadedSecondaryController);
    _preloadedSecondaryController = null;
    _preloadedSecondaryStreamId = null;

    final controller = await _createPreloadedController(
      movie,
      preCacheSizeBytes: _secondaryPreCacheBytes,
    );
    if (controller == null) return;

    if (!mounted || token != _secondaryPreloadToken) {
      controller.dispose();
      return;
    }

    _preloadedSecondaryController = controller;
    _preloadedSecondaryStreamId = movie.streamId;
  }

  Future<BetterPlayerController?> _createPreloadedController(
    MovieModel movie, {
    required int preCacheSizeBytes,
  }) async {
    if (!mounted) return null;

    final url = _buildMoviePlaybackUrl(movie);
    final controller = BetterPlayerController(
      const BetterPlayerConfiguration(
        autoPlay: false,
        handleLifecycle: false,
        fit: BoxFit.cover,
        controlsConfiguration: BetterPlayerControlsConfiguration(
          showControls: false,
          showControlsOnInitialize: false,
        ),
      ),
    );

    try {
      final ds = BetterPlayerDataSource(
        BetterPlayerDataSourceType.network,
        url,
        liveStream: false,
        videoFormat: _videoFormatForUrl(url),
        useAsmsTracks: true,
        useAsmsAudioTracks: true,
        useAsmsSubtitles: true,
        bufferingConfiguration: const BetterPlayerBufferingConfiguration(
          // Larger VOD buffers improve startup stability and smoother seeks.
          minBufferMs: 20000,
          maxBufferMs: 60000,
          bufferForPlaybackMs: 2500,
          bufferForPlaybackAfterRebufferMs: 5000,
        ),
        cacheConfiguration: BetterPlayerCacheConfiguration(
          useCache: true,
          maxCacheSize: 120 * 1024 * 1024,
          maxCacheFileSize: 40 * 1024 * 1024,
          preCacheSize: preCacheSizeBytes,
        ),
      );
      // Warm up chunks before setup; controller is considered reusable only after setup succeeds.
      try {
        await controller.preCache(ds);
      } catch (_) {}
      await controller.setupDataSource(ds);
      return controller;
    } catch (_) {
      controller.dispose();
      return null;
    }
  }

  List<String> _buildMovieFallbackUrls(MovieModel movie) {
    final basePath =
        'http://192.168.10.2:80/movie/${widget.account.username}/${widget.account.password}/${movie.streamId}';
    final ext = movie.containerExtension.trim().toLowerCase();
    final urls = <String>[
      '$basePath.m3u8',
      if (ext.isNotEmpty) '$basePath.$ext',
      '$basePath.mp4',
    ];
    return urls.toSet().toList();
  }

  void _openMovie(MovieModel movie) {
    final movieUrl = _buildMoviePlaybackUrl(movie);
    final fallbackUrls = _buildMovieFallbackUrls(movie);
    BetterPlayerController? reusableController;
    if (_preloadedPrimaryStreamId == movie.streamId) {
      reusableController = _preloadedPrimaryController;
      _preloadedPrimaryController = null;
      _preloadedPrimaryStreamId = null;
    } else if (_preloadedSecondaryStreamId == movie.streamId) {
      reusableController = _preloadedSecondaryController;
      _preloadedSecondaryController = null;
      _preloadedSecondaryStreamId = null;
    }
    _disposeAllPreloaded(except: reusableController);

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          channels: const <ChannelModel>[],
          account: widget.account,
          initialIndex: 0,
          movieUrl: movieUrl,
          movieTitle: movie.name,
          movieFallbackUrls: fallbackUrls,
          preloadedVodController: reusableController,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _preloadDebounce?.cancel();
    _disposeAllPreloaded();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0B0B0B),
      appBar: AppBar(
        backgroundColor: const Color(0xFFFF008C),
        title: const Text(
          'Movies',
          style: TextStyle(color: Colors.white),
        ),
      ),
      body: FutureBuilder<List<MovieModel>>(
        future: _moviesFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.wifi_off_rounded, color: Colors.white70, size: 44),
                    const SizedBox(height: 12),
                    const Text(
                      'Network error loading movies',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '${snapshot.error}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white70),
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      onPressed: () {
                        setState(() {
                          _moviesFuture = _vodService.getVodStreams(
                            username: widget.account.username,
                            password: widget.account.password,
                          );
                        });
                      },
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            );
          }

          final movies = snapshot.data ?? const <MovieModel>[];
          _currentMovies = movies;
          if (movies.isEmpty) {
            return const Center(
              child: Text(
                'No movies available',
                style: TextStyle(color: Colors.white70),
              ),
            );
          }

          return MovieGridView(
            movies: movies,
            onSelectMovie: _openMovie,
            onFocusMovie: _onMovieFocused,
          );
        },
      ),
    );
  }
}
