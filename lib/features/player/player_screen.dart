import 'dart:async';

import 'package:better_player_plus/better_player_plus.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../models/channel_model.dart';
import '../../models/xtream_account_model.dart';

// ─────────────────────────────────────────────────────────────────────────────
// PlayerScreen – TV-style IPTV zapping overlay (Tivimate-like)
// ─────────────────────────────────────────────────────────────────────────────

class PlayerScreen extends StatefulWidget {
	final List<ChannelModel> channels;
	final XtreamAccount account;
	final int initialIndex;
	final bool enablePlayback;
	final String? movieUrl;
	final String? movieTitle;
	final List<String>? movieFallbackUrls;
	final BetterPlayerController? preloadedVodController;

	const PlayerScreen({
		super.key,
		required this.channels,
		required this.account,
		required this.initialIndex,
		this.enablePlayback = true,
		this.movieUrl,
		this.movieTitle,
		this.movieFallbackUrls,
		this.preloadedVodController,
	});

	@override
	State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen>
		with WidgetsBindingObserver, SingleTickerProviderStateMixin {
	bool get _isVod => widget.movieUrl != null && widget.movieUrl!.isNotEmpty;
	bool get _allowVodTouchControls => _isVod;
	static const bool _enableLiveRecLogsInRelease =
			bool.fromEnvironment('LIVE_REC_LOGS', defaultValue: false);

	// ── Player ────────────────────────────────────────────────────────────────
	BetterPlayerController? _betterPlayerController;
	Widget? _playerView;
	late final Map<int, String> _streamTsUrlById;
	late final Map<int, String> _streamM3u8UrlById;
	bool _preferM3u8 = false;
	bool _isRecoveringPlayback = false;
	int _channelChangeRequestId = 0;
	int _recoveryAttemptsForChannel = 0;
	DateTime? _lastRecoveryAt;
	DateTime? _lastChannelLoadAt;
	DateTime? _lastProgressAt;
	Duration? _lastObservedPosition;
	int _stallTicks = 0;
	int _noProgressTicks = 0;
	int? _loadedChannelIndex;
	Timer? _recoverDebounce;
	Timer? _previewDebounce;
	Timer? _freezeWatchdogTimer;
	Timer? _liveReconnectTimer;
	Timer? _handoverRescueTimer;
	int _handoverRescueAttempt = 0;
	int _liveReconnectCycle = 0;
	DateTime? _reconnectStartTime;
	bool _showLiveLoadingOverlay = false;
	bool _isSignalLost = false;
	bool _isSoftRecovering = false;
	bool _isStreamStalled = false;
	DateTime? _lastSoftReconnectAt;
	DateTime? _offlineStartedAt;
	DateTime? _lastConnectivityChangeAt;
	DateTime? _lastFinishedEventAt;
	int _lastLoggedNoProgressBucket = -1;
	late final List<String> _vodCandidateUrls;
	int _vodCandidateIndex = 0;

	// ── Network connectivity monitoring ───────────────────────────────────────
	StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;
	bool _wasOffline = false;

	// ── VOD overlay (TV remote) ───────────────────────────────────────────────
	bool _vodControlsVisible = false;
	bool _vodPaused = false;
	bool _vodShowTitle = true;
	bool _vodForcePlayIcon = false;
	bool _vodAutoPlayWhenReady = false;
	DateTime? _vodLoadStartedAt;
	DateTime? _vodPlaybackStartedAt;
	DateTime? _vodBufferingStartedAt;
	DateTime? _lastVodProgressWallAt;
	Duration? _lastVodProgressPos;
	bool _vodAudioTrackSelectionDone = false;
	bool _vodVideoTrackSelectionDone = false;
	int _vodSelectedVideoResolution = 0;
	int _vodSelectedVideoBitrate = 0;
	Duration _vodBufferingTotal = Duration.zero;
	int _vodBufferingCount = 0;
	int _vodStutterCount = 0;
	int _lastVodStatsBucket = -1;
	Timer? _vodAutoHideTimer;
	Timer? _vodSeekHoldTimer;
	Timer? _vodSeekIndicatorHideTimer;
	LogicalKeyboardKey? _vodSeekDirection;
	int _vodSeekSpeedLevel = 0;
	int _vodSeekAccumulatedMs = 0;
	bool _vodSeekIndicatorVisible = false;

	// ── Indices ───────────────────────────────────────────────────────────────
	// _playingIndex  : canal que suena/se ve (confirmado con OK)
	// _highlightedIdx: cursor resaltado en la barra lateral
	late final ValueNotifier<int> _playingIndex;
	late final ValueNotifier<int> _highlightedIdx;

	// ── Sidebar animation (slide desde la izquierda) ──────────────────────────
	late final AnimationController _sidebarAnim;
	late final Animation<Offset> _sidebarSlide;
	Timer? _autoHideTimer;
	Timer? _channelInfoTimer;
	bool _showChannelInfo = true;

	// ── Scroll ────────────────────────────────────────────────────────────────
	final ScrollController _listCtrl = ScrollController();
	static const double _tileH = 64.0;
	static const double _sidebarW = 290.0;
	// Balanced profiles: smoother playback with still-fast startup.
	static const BetterPlayerBufferingConfiguration _liveBuffering =
			BetterPlayerBufferingConfiguration(
				minBufferMs: 1500,
				maxBufferMs: 12000,
				bufferForPlaybackMs: 250,
				bufferForPlaybackAfterRebufferMs: 700,
			);
	static const BetterPlayerBufferingConfiguration _vodBuffering =
			BetterPlayerBufferingConfiguration(
				minBufferMs: 6000,
				maxBufferMs: 30000,
				bufferForPlaybackMs: 700,
				bufferForPlaybackAfterRebufferMs: 1200,
			);
	static const double _targetPlayerVolume = 1.0;

	// ── URL helpers ───────────────────────────────────────────────────────────

	Future<void> _setKeepAwake(bool on) async {
		try {
			on ? await WakelockPlus.enable() : await WakelockPlus.disable();
		} catch (_) {}
	}

	void _liveDbg(String message) {
		if (!kDebugMode && !_enableLiveRecLogsInRelease) return;
		debugPrint('[LIVE-REC] $message');
	}

	void _vodDbg(String message) {
		_liveDbg('VOD $message');
	}

	String _durationMs(Duration d) => '${d.inMilliseconds}ms';

	void _logVodStatsSnapshot(String source) {
		if (!_isVod) return;
		final value = _betterPlayerController?.videoPlayerController?.value;
		if (value == null || !value.initialized) return;
		final size = value.size ?? Size.zero;
		final buffered = value.buffered;
		final position = value.position;
		Duration bufferAhead = Duration.zero;
		for (final range in buffered) {
			if (range.end > position) {
				final ahead = range.end - position;
				if (ahead > bufferAhead) bufferAhead = ahead;
			}
		}
		_vodDbg(
				'stats[$source] pos=${position.inSeconds}s bufferAhead=${bufferAhead.inSeconds}s '
				'res=${size.width.toInt()}x${size.height.toInt()} bufferingCount=$_vodBufferingCount '
				'bufferingTotal=${_durationMs(_vodBufferingTotal)} stutters=$_vodStutterCount',
		);
	}

	void _onVodProgress(Duration pos) {
		final now = DateTime.now();
		if (_lastVodProgressWallAt != null && _lastVodProgressPos != null) {
			final wallDelta = now.difference(_lastVodProgressWallAt!);
			final posDelta = pos - _lastVodProgressPos!;
			if (wallDelta >= const Duration(milliseconds: 1300) &&
					posDelta <= const Duration(milliseconds: 450)) {
				_vodStutterCount += 1;
				_vodDbg(
						'stutter detected wall=${_durationMs(wallDelta)} posDelta=${_durationMs(posDelta)} total=$_vodStutterCount',
				);
			}
		}
		_lastVodProgressWallAt = now;
		_lastVodProgressPos = pos;

		final bucket = pos.inSeconds ~/ 15;
		if (bucket != _lastVodStatsBucket) {
			_lastVodStatsBucket = bucket;
			_logVodStatsSnapshot('progress');
		}
	}

	String _audioTrackText(BetterPlayerAsmsAudioTrack track) {
		final mime = (track.mimeType ?? '').toLowerCase();
		final label = (track.label ?? '').toLowerCase();
		return '$mime $label';
	}

	bool _isProblematicVodAudioCodec(BetterPlayerAsmsAudioTrack track) {
		final text = _audioTrackText(track);
		return text.contains('eac3') ||
				text.contains('ec-3') ||
				text.contains('ec3') ||
				text.contains('dd+') ||
				text.contains('dolby') ||
				text.contains('ac-4') ||
				text.contains('ac4');
	}

	int _vodAudioTrackScore(BetterPlayerAsmsAudioTrack track) {
		final text = _audioTrackText(track);
		if (_isProblematicVodAudioCodec(track)) return -200;
		if (text.contains('aac') || text.contains('mp4a')) return 120;
		if (text.contains('ac3')) return 90;
		if (text.contains('opus')) return 80;
		return 40;
	}

	void _trySelectPreferredVodAudioTrack({required String reason}) {
		if (!_isVod || _betterPlayerController == null) return;
		if (_vodAudioTrackSelectionDone) return;
		final tracks = _betterPlayerController!.betterPlayerAsmsAudioTracks;
		if (tracks == null || tracks.length < 2) {
			_vodAudioTrackSelectionDone = true;
			return;
		}
		final current = _betterPlayerController!.betterPlayerAsmsAudioTrack;
		final sorted = [...tracks]
				..sort((a, b) => _vodAudioTrackScore(b).compareTo(_vodAudioTrackScore(a)));
		final best = sorted.first;
		if (current != null && current == best) {
			_vodAudioTrackSelectionDone = true;
			_vodDbg('audio track already optimal reason=$reason label=${current.label} mime=${current.mimeType}');
			return;
		}
		final currentProblematic = current != null && _isProblematicVodAudioCodec(current);
		if (current != null &&
				!currentProblematic &&
				_vodAudioTrackScore(best) <= _vodAudioTrackScore(current)) {
			_vodAudioTrackSelectionDone = true;
			return;
		}
		_betterPlayerController!.setAudioTrack(best);
		_vodAudioTrackSelectionDone = true;
		final fromLabel = current == null ? 'default' : (current.label ?? 'unknown');
		final fromMime = current == null ? 'default' : (current.mimeType ?? 'unknown');
		_vodDbg('audio track switched reason=$reason from=$fromLabel/$fromMime to=${best.label}/${best.mimeType}');
	}

	// ─────────────────────────────────────────────────────────────────────────
	// Video Quality Adaptive Selection
	// ─────────────────────────────────────────────────────────────────────────

	/// Detects maximum supported video resolution for device.
	/// TV Box (Amlogic MTK): 1920x1080 stable, 4K causes stutter/drops
	/// Mobile: Usually supports 1080p, may support 4K on flagship devices
	int _getMaxDeviceVideoResolution() {
		// Get device screen size to estimate capabilities
		final screenSize = MediaQuery.of(context).size;
		final maxDim = (screenSize.width > screenSize.height ? screenSize.width : screenSize.height).toInt();

		// Conservative device detection: cap to 1080p for TV-class and older devices
		// 4K support on mobile requires recent flagship hardware
		if (maxDim >= 2160) {
			// Only allow 4K on modern devices (heuristic: large screen suggests high-end)
			return 2160; // 4K: 3840x2160
		}
		if (maxDim >= 1080) {
			return 1080; // 1080p: 1920x1080 (most compatible, stable on TV Box)
		}
		if (maxDim >= 720) {
			return 720; // 720p: 1280x720
		}
		return 480; // Fallback: 854x480
	}

	/// Get maximum bitrate threshold for a resolution (in kbps)
	/// Prevents device saturation on playback decode/render
	int _getMaxBitrateForResolution(int maxHeight) {
		if (maxHeight >= 2160) return 25000; // 4K: up to 25Mbps
		if (maxHeight >= 1080) return 8000; // 1080p: up to 8Mbps (conservative for TV Box)
		if (maxHeight >= 720) return 4000; // 720p: up to 4Mbps
		return 2000; // 480p and below: up to 2Mbps
	}

	/// Extract video track height (resolution) from label or description
	/// Expected formats: "1080p", "1920x1080", "height: 1080", etc.
	int _parseVideoTrackHeight(dynamic track) {
		try {
			final label = (track is Map ? track['label'] : track?.label)?.toString().toLowerCase() ?? '';
			const patterns = ['2160p', '1080p', '720p', '480p', '360p'];
			for (final p in patterns) {
				if (label.contains(p)) {
					return int.parse(p.replaceAll(RegExp(r'[^0-9]'), ''));
				}
			}
			// Try to extract numbers: "1920x1080" -> 1080
			final match = RegExp(r'(\d{3,4})').firstMatch(label);
			if (match != null) {
				final height = int.parse(match.group(1)!);
				if (height >= 360 && height <= 2160) return height;
			}
		} catch (_) {}
		return 0; // Unknown
	}

	/// Extract bitrate from track label (in kbps)
	/// Expected formats: "5Mbps", "5000kbps", "bitrate: 5M", etc.
	int _parseVideoTrackBitrate(dynamic track) {
		try {
			final label = (track is Map ? track['label'] : track?.label)?.toString().toLowerCase() ?? '';
			// Match Mbps values
			final mbps = RegExp(r'(\d+(?:\.\d+)?)\s*mbps').firstMatch(label);
			if (mbps != null) {
				return (double.parse(mbps.group(1)!) * 1000).toInt();
			}
			// Match kbps values
			final kbps = RegExp(r'(\d+(?:\.\d+)?)\s*kbps').firstMatch(label);
			if (kbps != null) {
				return int.parse(kbps.group(1)!);
			}
		} catch (_) {}
		return 0; // Unknown
	}

	/// Score video track: higher score = better quality (if device can handle it)
	/// Returns negative score for incompatible tracks
	int _vodVideoTrackScore(dynamic track) {
		final height = _parseVideoTrackHeight(track);
		final bitrate = _parseVideoTrackBitrate(track);
		final maxHeight = _getMaxDeviceVideoResolution();
		final maxBitrate = _getMaxBitrateForResolution(maxHeight);

		// Too high resolution for device -> penalize heavily
		if (height > maxHeight) {
			return -100 - (height - maxHeight) ~/ 100;
		}

		// Bitrate exceeds device limit -> penalize
		if (bitrate > maxBitrate && bitrate > 0) {
			return -50 - ((bitrate - maxBitrate) ~/ 1000);
		}

		// Resolution unknown -> low score but acceptable
		if (height == 0) return 10;

		// Score based on resolution: prefer closest to max without exceeding
		// Each 100 height units = 1 point, up to the max device can handle
		int score = height;
		// Bitrate bonus: lower bitrate for same resolution = efficiency bonus
		if (bitrate > 0 && bitrate < maxBitrate ~/ 2) {
			score += 50;
		}
		return score;
	}

	void _trySelectPreferredVodVideoTrack({required String reason}) {
		if (!_isVod || _betterPlayerController == null) return;
		if (_vodVideoTrackSelectionDone) return;

		_vodVideoTrackSelectionDone = true;

		// Note: BetterPlayer Plus v1.1.5 may not expose video track ASMS API.
		// Future versions should support betterPlayerAsmsVideoTracks/setVideoTrack.
		// For now, we use device-aware buffering instead: smaller buffer helps weaker devices.
		// Audio codec selection (already implemented) handles audio quality adaptation.
		
		final maxHeight = _getMaxDeviceVideoResolution();
		final maxBitrate = _getMaxBitrateForResolution(maxHeight);
		_vodSelectedVideoResolution = maxHeight;
		_vodSelectedVideoBitrate = maxBitrate;

		_vodDbg('video quality: device max resolution=${maxHeight}p bitrate=${maxBitrate ~/ 1000}Mbps reason=$reason');

		// Try to use video track selection if API is available (future versions)
		try {
			// Dynamic check: see if the properties exist
			final controller = _betterPlayerController;
			if (controller == null) return;

			// Try accessing via reflection (noSuchMethod handler)
			final tracks = (controller as dynamic).betterPlayerAsmsVideoTracks;
			final current = (controller as dynamic).betterPlayerAsmsVideoTrack;
			final setVideoTrack = (controller as dynamic).setVideoTrack;

			if (tracks == null || tracks.isEmpty || current == null || setVideoTrack == null) {
				return;
			}

			// If we reach here, API is available - use smart selection
			final trackList = [...tracks];
			trackList.sort((a, b) => _vodVideoTrackScore(b).compareTo(_vodVideoTrackScore(a)));
			final best = trackList.first;

			if (current != best && _vodVideoTrackScore(best) > _vodVideoTrackScore(current)) {
				setVideoTrack(best);
				_vodSelectedVideoResolution = _parseVideoTrackHeight(best);
				_vodSelectedVideoBitrate = _parseVideoTrackBitrate(best);
				_vodDbg('video track: switched to ${_vodSelectedVideoResolution}p/${_vodSelectedVideoBitrate ~/ 1000}Mbps');
			}
		} catch (_) {
			// API not available - that's OK, device takes default
		}
	}

	void _handleConnectivityChange(List<ConnectivityResult> results) {
		_lastConnectivityChangeAt = DateTime.now();
		final isCurrentlyOnline =
				results.isNotEmpty && !results.contains(ConnectivityResult.none);
		_liveDbg('connectivity changed online=$isCurrentlyOnline wasOffline=$_wasOffline');
		if (_isVod || !widget.enablePlayback || _betterPlayerController == null) {
			_wasOffline = !isCurrentlyOnline;
			return;
		}

		if (!isCurrentlyOnline) {
			_offlineStartedAt ??= DateTime.now();
			if (DateTime.now().difference(_offlineStartedAt!) < const Duration(seconds: 2)) {
				_liveDbg('connectivity none debounce waiting');
				return;
			}
			_wasOffline = true;
			_isSignalLost = true;
			_isStreamStalled = true;
			_liveDbg('connectivity offline confirmed -> start hard reconnect');
			_setLiveLoadingOverlay(true);
			_reconnectStartTime ??= DateTime.now();
			_startLiveReconnectLoop();
			return;
		}

		_offlineStartedAt = null;
		if (_wasOffline) {
			_wasOffline = false;
			_isSignalLost = true;
			_liveDbg('connectivity restored -> start hard reconnect');
			_setLiveLoadingOverlay(true);
			_reconnectStartTime ??= DateTime.now();
			_startLiveReconnectLoop();
			return;
		}

		_scheduleHandoverRescue();

		_wasOffline = false;
	}

	void _scheduleHandoverRescue() {
		if (_isVod || !widget.enablePlayback || _betterPlayerController == null) return;
		_handoverRescueTimer?.cancel();
		_handoverRescueAttempt = 0;
		void scheduleTick(Duration delay) {
			_handoverRescueTimer?.cancel();
			_handoverRescueTimer = Timer(delay, () {
			if (!mounted || _isVod || !widget.enablePlayback) return;
			if (_isSignalLost || _isSoftRecovering || _liveReconnectTimer?.isActive == true) {
				return;
			}
			final now = DateTime.now();
			final noRecentProgress =
					_lastProgressAt == null ||
					now.difference(_lastProgressAt!) >= const Duration(milliseconds: 900);
			if (!noRecentProgress) return;
			final attempt = _handoverRescueAttempt + 1;
			_liveDbg('handover rescue attempt=$attempt -> soft reconnect');
			unawaited(_softReconnect(ignoreCooldown: true));
			_handoverRescueAttempt = attempt;
			if (_handoverRescueAttempt < 2) {
				scheduleTick(const Duration(milliseconds: 1400));
			}
			});
		}

		scheduleTick(const Duration(milliseconds: 900));
	}

	String _buildStreamUrl(ChannelModel ch, {required bool useM3u8}) {
		final base = widget.account.serverUrl.endsWith('/')
				? widget.account.serverUrl
						.substring(0, widget.account.serverUrl.length - 1)
				: widget.account.serverUrl;
		return '$base/live/${widget.account.username}/${widget.account.password}/${ch.streamId}.${useM3u8 ? 'm3u8' : 'ts'}';
	}

	String _activeStreamUrlFor(ChannelModel ch) => _preferM3u8
			? (_streamM3u8UrlById[ch.streamId] ?? _buildStreamUrl(ch, useM3u8: true))
			: (_streamTsUrlById[ch.streamId] ?? _buildStreamUrl(ch, useM3u8: false));

	BetterPlayerVideoFormat? _videoFormatForUrl(String url) {
		final u = url.toLowerCase();
		if (u.contains('.m3u8')) return BetterPlayerVideoFormat.hls;
		if (u.contains('.mpd')) return BetterPlayerVideoFormat.dash;
		return null;
	}

	BetterPlayerDataSource _buildNetworkDataSource(
		String url, {
		required bool liveStream,
		bool useCache = false,
	}) {
		final buffering = liveStream ? _liveBuffering : _vodBuffering;
		return BetterPlayerDataSource(
			BetterPlayerDataSourceType.network,
			url,
			liveStream: liveStream,
			videoFormat: _videoFormatForUrl(url),
			useAsmsTracks: true,
			useAsmsAudioTracks: true,
			useAsmsSubtitles: true,
			bufferingConfiguration: buffering,
			cacheConfiguration: useCache
					? const BetterPlayerCacheConfiguration(
							useCache: true,
							maxCacheSize: 120 * 1024 * 1024,
							maxCacheFileSize: 40 * 1024 * 1024,
							preCacheSize: 24 * 1024 * 1024,
						)
					: null,
		);
	}

	List<String> _buildVodCandidateUrls() {
		final unique = <String>{};
		if (widget.movieUrl != null && widget.movieUrl!.isNotEmpty) {
			unique.add(widget.movieUrl!);
		}
		if (widget.movieFallbackUrls != null) {
			for (final url in widget.movieFallbackUrls!) {
				if (url.isNotEmpty) {
					unique.add(url);
				}
			}
		}
		return unique.toList();
	}

	Future<void> _loadVodCandidate(int index) async {
		if (!widget.enablePlayback || _betterPlayerController == null) return;
		if (index < 0 || index >= _vodCandidateUrls.length) return;
		_vodCandidateIndex = index;
		_vodLoadStartedAt = DateTime.now();
		_vodPlaybackStartedAt = null;
		_vodBufferingStartedAt = null;
		_vodBufferingTotal = Duration.zero;
		_vodBufferingCount = 0;
		_vodStutterCount = 0;
		_vodAudioTrackSelectionDone = false;
		_vodVideoTrackSelectionDone = false;
		_vodSelectedVideoResolution = 0;
		_vodSelectedVideoBitrate = 0;
		_lastVodProgressWallAt = null;
		_lastVodProgressPos = null;
		_lastVodStatsBucket = -1;
		_vodDbg('load start candidate=${index + 1}/${_vodCandidateUrls.length}');
		final ds = _buildNetworkDataSource(
			_vodCandidateUrls[_vodCandidateIndex],
			liveStream: false,
			useCache: true,
		);
		// Pre-cache VOD chunks before setup to reduce startup stalls.
		unawaited(
				_betterPlayerController!
						.preCache(ds)
						.timeout(const Duration(milliseconds: 900))
						.catchError((_) {}),
		);
		await _betterPlayerController!.setupDataSource(ds);
		_vodDbg('datasource configured candidate=${index + 1}');
		_startVodPlaybackWhenReady();
	}

	void _startVodPlaybackWhenReady() {
		if (!_isVod || _betterPlayerController == null) return;
		final initialized =
				_betterPlayerController!.videoPlayerController?.value.initialized ?? false;
		if (initialized) {
			_vodAutoPlayWhenReady = false;
			unawaited(_betterPlayerController!.play().catchError((_) {}));
			return;
		}
		_vodAutoPlayWhenReady = true;
	}

	// ── VOD remote control methods ─────────────────────────────────────────────

	void _toggleVodPlayPause() {
		final c = _betterPlayerController;
		if (c == null) return;
		_vodForcePlayIcon = false;
		if (c.isPlaying() == true) {
			c.pause();
			if (mounted) setState(() => _vodPaused = true);
		} else {
			c.play();
			if (mounted) setState(() => _vodPaused = false);
		}
		_showVodOverlay();
	}

	void _seekVod(Duration delta, {bool showOverlay = true}) {
		final c = _betterPlayerController;
		if (c == null) return;
		final current = c.videoPlayerController?.value.position ?? Duration.zero;
		final duration = c.videoPlayerController?.value.duration ?? Duration.zero;
		final raw = current + delta;
		final target = raw < Duration.zero ? Duration.zero : (raw > duration ? duration : raw);
		c.seekTo(target);
		if (showOverlay) _showVodOverlay();
	}

	Duration _seekStepForLevel(int level) {
		if (level < 4) return const Duration(seconds: 2);
		if (level < 8) return const Duration(seconds: 5);
		if (level < 12) return const Duration(seconds: 10);
		if (level < 16) return const Duration(seconds: 20);
		if (level < 24) return const Duration(seconds: 30);
		if (level < 32) return const Duration(seconds: 45);
		return const Duration(seconds: 60);
	}

	void _seekVodTick() {
		final direction = _vodSeekDirection;
		if (direction == null) return;
		final base = _seekStepForLevel(_vodSeekSpeedLevel);
		final delta = direction == LogicalKeyboardKey.arrowRight
				? base
				: Duration(milliseconds: -base.inMilliseconds);
		_seekVod(delta, showOverlay: false);
		_vodSeekAccumulatedMs += delta.inMilliseconds;
		if (mounted) {
			setState(() => _vodSeekIndicatorVisible = true);
		}
		_vodSeekSpeedLevel += 1;
	}

	void _startVodSeek(LogicalKeyboardKey direction) {
		if (_vodSeekDirection == direction && _vodSeekHoldTimer?.isActive == true) {
			return;
		}
		_stopVodSeek();
		_vodForcePlayIcon = false;
		_vodSeekIndicatorHideTimer?.cancel();
		_vodSeekDirection = direction;
		_vodSeekSpeedLevel = 0;
		_vodSeekAccumulatedMs = 0;
		_showVodOverlay();
		_seekVodTick();
		_vodSeekHoldTimer = Timer.periodic(const Duration(milliseconds: 180), (_) {
			_seekVodTick();
		});
	}

	void _stopVodSeek() {
		_vodSeekHoldTimer?.cancel();
		_vodSeekHoldTimer = null;
		_vodSeekDirection = null;
		_vodSeekSpeedLevel = 0;
		_vodAutoHideTimer?.cancel();
		_vodAutoHideTimer = Timer(const Duration(milliseconds: 350), () {
			if (!mounted) return;
			setState(() => _vodControlsVisible = false);
		});
		_vodSeekIndicatorHideTimer?.cancel();
		_vodSeekIndicatorHideTimer = Timer(const Duration(milliseconds: 350), () {
			if (!mounted) return;
			setState(() {
				_vodSeekIndicatorVisible = false;
				_vodSeekAccumulatedMs = 0;
			});
		});
	}

	void _showVodOverlay() {
		_vodAutoHideTimer?.cancel();
		if (mounted) setState(() => _vodControlsVisible = true);
		_vodAutoHideTimer = Timer(const Duration(seconds: 4), () {
			if (mounted) setState(() => _vodControlsVisible = false);
		});
	}

	void _showVodEntryPlayIndicator() {
		_vodAutoHideTimer?.cancel();
		final isPlaying = _betterPlayerController?.isPlaying() == true;
		_vodForcePlayIcon = !isPlaying;
		_vodPaused = !isPlaying;
		_vodControlsVisible = true;
		_vodAutoHideTimer = Timer(const Duration(milliseconds: 1700), () {
			if (!mounted) return;
			setState(() {
				_vodForcePlayIcon = false;
				_vodControlsVisible = false;
			});
		});
	}

	void _setLiveLoadingOverlay(bool visible) {
		if (_isVod) return;
		if (_showLiveLoadingOverlay == visible) return;
		if (!mounted) return;
		_liveDbg('overlay -> ${visible ? 'ON' : 'OFF'} signalLost=$_isSignalLost stalled=$_isStreamStalled reconnectActive=${_liveReconnectTimer?.isActive == true}');
		setState(() => _showLiveLoadingOverlay = visible);
	}

	// ── Sidebar control ───────────────────────────────────────────────────────

	bool get _sidebarVisible =>
			_sidebarAnim.status == AnimationStatus.forward ||
			_sidebarAnim.status == AnimationStatus.completed;

	void _showSidebar() {
		if (_sidebarVisible) {
			_resetAutoHide();
			return;
		}
		_sidebarAnim.forward();
		_resetAutoHide();
	}

	void _hideSidebar() {
		_autoHideTimer?.cancel();
		_sidebarAnim.reverse();
	}

	void _resetAutoHide() {
		_autoHideTimer?.cancel();
		_autoHideTimer = Timer(const Duration(seconds: 5), () {
			if (_sidebarVisible) {
				_confirmChannel(_highlightedIdx.value);
			}
		});
	}

	void _scrollToIndex(int index) {
		if (!_listCtrl.hasClients) return;
		WidgetsBinding.instance.addPostFrameCallback((_) {
			if (!_listCtrl.hasClients) return;
			final target = (index * _tileH)
					.clamp(0.0, _listCtrl.position.maxScrollExtent);
			_listCtrl.animateTo(
				target,
				duration: const Duration(milliseconds: 200),
				curve: Curves.easeOut,
			);
		});
	}

	// ── Channel navigation ────────────────────────────────────────────────────

	void _navigate(int delta) {
		final next = (_highlightedIdx.value + delta)
				.clamp(0, widget.channels.length - 1);
		if (next == _highlightedIdx.value) return;
		_highlightedIdx.value = next;
		_scrollToIndex(next);
		_showSidebar();
		// Keep zapping responsive on TV remote.
		_previewDebounce?.cancel();
		_previewDebounce = Timer(const Duration(milliseconds: 140), () {
			_loadChannel(next);
		});
	}

	void _confirmChannel(int index) {
		_previewDebounce?.cancel();
		_playingIndex.value = index;
		_highlightedIdx.value = index;
		_showChannelInfoTemporarily();
		if (_loadedChannelIndex != index) {
			_loadChannel(index);
		}
		_hideSidebar();
	}

	void _showChannelInfoTemporarily() {
		_channelInfoTimer?.cancel();
		if (!_showChannelInfo) {
			setState(() => _showChannelInfo = true);
		}
		_channelInfoTimer = Timer(const Duration(seconds: 3), () {
			if (!mounted) return;
			setState(() => _showChannelInfo = false);
		});
	}

	void _loadChannel(int index, {bool resetRecoveryState = true}) {
		if (!widget.enablePlayback || _betterPlayerController == null) return;
		if (index < 0 || index >= widget.channels.length) return;
		// Normal zapping should stay fluid; keep overlay visible if actively reconnecting.
		if (resetRecoveryState && _liveReconnectTimer?.isActive != true) {
			_setLiveLoadingOverlay(false);
		}
		if (resetRecoveryState) {
			_recoveryAttemptsForChannel = 0;
			_stopLiveReconnectLoop();
		}
		_stallTicks = 0;
		_noProgressTicks = 0;
		_loadedChannelIndex = index;
		_lastChannelLoadAt = DateTime.now();
		_lastProgressAt = _lastChannelLoadAt;
		_lastObservedPosition = null;
		_startFreezeWatchdog();
		final ch = widget.channels[index];
		final url = _activeStreamUrlFor(ch);
		final reqId = ++_channelChangeRequestId;
		final ds = _buildNetworkDataSource(url, liveStream: true);
		unawaited(
			_betterPlayerController!.setupDataSource(ds).then((_) {
				if (!mounted || reqId != _channelChangeRequestId) return;
				_betterPlayerController?.play();
			}).catchError((_) {}),
		);
	}

	// ── Recovery ──────────────────────────────────────────────────────────────

	void _startLiveReconnectLoop() {
		if (_isVod || !widget.enablePlayback || _betterPlayerController == null) {
			return;
		}
		_isSignalLost = true;
		_liveDbg('hard reconnect loop requested');
		_setLiveLoadingOverlay(true);
		_reconnectStartTime ??= DateTime.now();
		if (_liveReconnectTimer?.isActive == true) {
			_liveDbg('hard reconnect loop already active');
			return;
		}
		_liveReconnectCycle = 0;
		_lastObservedPosition = null;
		_lastProgressAt = null;
		_liveDbg('hard reconnect loop started');
		_attemptLiveReconnectOnce();
		_liveReconnectTimer = Timer.periodic(const Duration(seconds: 2), (_) {
			_attemptLiveReconnectOnce();
		});
	}

	bool _hasConfirmedLivePlaybackRecovery() {
		if (_isVod) return true;
		final value = _betterPlayerController?.videoPlayerController?.value;
		if (value == null || !value.initialized || !value.isPlaying) {
			return false;
		}
		if (_lastProgressAt == null || _lastObservedPosition == null) {
			return false;
		}
		final recentProgress =
				DateTime.now().difference(_lastProgressAt!) <= const Duration(seconds: 5);
		final positionConsistent = value.position >= _lastObservedPosition!;
		return recentProgress && positionConsistent;
	}

	Future<void> _softReconnect({bool ignoreCooldown = false}) async {
		if (_isVod || !widget.enablePlayback || _betterPlayerController == null) return;
		if (_isSoftRecovering) return;
		if (_liveReconnectTimer?.isActive == true) return;
		if (!ignoreCooldown && _lastSoftReconnectAt != null &&
				DateTime.now().difference(_lastSoftReconnectAt!) < const Duration(seconds: 6)) {
			_liveDbg('soft reconnect skipped by cooldown');
			return;
		}
		final index = _playingIndex.value;
		if (index < 0 || index >= widget.channels.length) return;

		_isSoftRecovering = true;
		_lastSoftReconnectAt = DateTime.now();
		// After datasource refresh some streams restart timestamps from zero.
		// Reset observed baseline to avoid keeping stalled=true with valid progress.
		_lastObservedPosition = null;
		_lastProgressAt = null;
		_liveDbg('soft reconnect start channel=$index');
		try {
			final url = _activeStreamUrlFor(widget.channels[index]);
			final ds = _buildNetworkDataSource(url, liveStream: true);
			await _betterPlayerController!.setupDataSource(ds);
			await _betterPlayerController!.play();
			_liveDbg('soft reconnect success channel=$index');
		} catch (_) {
			// Soft reconnect is best-effort and should stay silent.
			_liveDbg('soft reconnect failed channel=$index');
		} finally {
			_isSoftRecovering = false;
		}
	}

	void _attemptLiveReconnectOnce() {
		if (!mounted || _isVod || !widget.enablePlayback) {
			_stopLiveReconnectLoop();
			return;
		}
		if (_hasConfirmedLivePlaybackRecovery()) {
			_liveDbg('hard reconnect recovered by real progress');
			_stopLiveReconnectLoop();
			_isSignalLost = false;
			_isStreamStalled = false;
			_noProgressTicks = 0;
			_reconnectStartTime = null;
			_setLiveLoadingOverlay(false);
			return;
		}
		_isSignalLost = true;
		_setLiveLoadingOverlay(true);
		// Track reconnection duration for diagnostics; PRO IPTV mode: retry indefinitely.
		if (_reconnectStartTime != null) {
			final elapsed = DateTime.now().difference(_reconnectStartTime!);
			if (elapsed.inSeconds % 30 == 0) {
				// Log every 30s without stopping attempts
			}
		}
		if (_betterPlayerController == null) {
			return;
		}
		final index = _playingIndex.value;
		if (index < 0 || index >= widget.channels.length) {
			return;
		}
		_liveReconnectCycle += 1;
		final phase = _liveReconnectCycle % 3;
		_liveDbg('hard reconnect tick cycle=$_liveReconnectCycle phase=$phase channel=$index');
		if (phase == 1) {
			// 1) Lightweight kick.
			_liveDbg('hard reconnect action=play');
			unawaited(_betterPlayerController!.play().catchError((_) {}));
			return;
		}

		if (phase == 2) {
			// 2) Refresh same source.
			_liveDbg('hard reconnect action=setup same format');
			final ch = widget.channels[index];
			final url = _activeStreamUrlFor(ch);
			final ds = _buildNetworkDataSource(url, liveStream: true);
			unawaited(_betterPlayerController!.setupDataSource(ds).then((_) {
				_betterPlayerController?.play();
			}).catchError((_) {}));
			return;
		}

		// 3) Toggle format and refresh source.
		if (_liveReconnectCycle % 3 == 0) {
			_preferM3u8 = !_preferM3u8;
			_liveDbg('hard reconnect action=toggle format preferM3u8=$_preferM3u8');
		}
		_isRecoveringPlayback = true;
		_loadChannel(index, resetRecoveryState: false);
		_isRecoveringPlayback = false;
	}

	void _stopLiveReconnectLoop() {
		_liveReconnectTimer?.cancel();
		_liveReconnectTimer = null;
		_liveReconnectCycle = 0;
		_liveDbg('hard reconnect loop stopped');
	}

	void _onPlayerEvent(BetterPlayerEvent event) {
		final type = event.betterPlayerEventType;
		final name = type.name;
		if (_isVod && (kDebugMode || _enableLiveRecLogsInRelease)) {
			_vodDbg('event=$name');
		}
		if (kDebugMode && !_isVod) {
			_liveDbg('player event=$name signalLost=$_isSignalLost stalled=$_isStreamStalled reconnect=${_liveReconnectTimer?.isActive == true}');
		}
		if (_isVod && name == 'progress') {
			final pos = _betterPlayerController?.videoPlayerController?.value.position;
			if (pos != null) {
				_onVodProgress(pos);
			}
		}
		if (_isVod && type == BetterPlayerEventType.initialized) {
			final now = DateTime.now();
			if (_vodLoadStartedAt != null) {
				_vodDbg('initialized in ${_durationMs(now.difference(_vodLoadStartedAt!))}');
			}
			_trySelectPreferredVodAudioTrack(reason: 'initialized');
			_trySelectPreferredVodVideoTrack(reason: 'initialized');
			_logVodStatsSnapshot('initialized');
		}
		if (_isVod && name == 'bufferingStart') {
			_vodBufferingStartedAt ??= DateTime.now();
			_vodBufferingCount += 1;
			_vodDbg('bufferingStart count=$_vodBufferingCount');
		}
		if (_isVod && name == 'bufferingEnd') {
			final started = _vodBufferingStartedAt;
			if (started != null) {
				final elapsed = DateTime.now().difference(started);
				_vodBufferingTotal += elapsed;
				_vodDbg('bufferingEnd elapsed=${_durationMs(elapsed)} total=${_durationMs(_vodBufferingTotal)}');
				_vodBufferingStartedAt = null;
			}
		}
		if (_isVod && name == 'play' && _vodPlaybackStartedAt == null) {
			_vodPlaybackStartedAt = DateTime.now();
			if (_vodLoadStartedAt != null) {
				_vodDbg('first play in ${_durationMs(_vodPlaybackStartedAt!.difference(_vodLoadStartedAt!))}');
			}
		}
		if (!_isVod && name == 'progress') {
			final value = _betterPlayerController?.videoPlayerController?.value;
			final pos = value?.position;
			if (pos != null) {
				if (_lastObservedPosition == null || pos > _lastObservedPosition!) {
					_lastObservedPosition = pos;
					_lastProgressAt = DateTime.now();
					_lastFinishedEventAt = null;
					if (_isStreamStalled) {
						_isStreamStalled = false;
						if (mounted) setState(() {});
					}
					if ((_isSignalLost || _liveReconnectTimer?.isActive == true) &&
							_hasConfirmedLivePlaybackRecovery()) {
						_liveDbg('progress-based recovery confirmed -> stop hard reconnect');
						_stopLiveReconnectLoop();
						_isSignalLost = false;
						_reconnectStartTime = null;
						_noProgressTicks = 0;
						_stallTicks = 0;
						_setLiveLoadingOverlay(false);
					}
				}
			}
		}
		if (name == 'exception') {
			if (!_isVod) {
				_isSignalLost = true;
				_setLiveLoadingOverlay(true);
				_reconnectStartTime ??= DateTime.now();
				_startLiveReconnectLoop();
			}
			if (_isVod) {
				if (_vodCandidateIndex + 1 < _vodCandidateUrls.length) {
					unawaited(_loadVodCandidate(_vodCandidateIndex + 1).catchError((_) {}));
				}
				return;
			}
			return;
		}
		if (type == BetterPlayerEventType.initialized && _isVod && _vodAutoPlayWhenReady) {
			_vodAutoPlayWhenReady = false;
			unawaited(_betterPlayerController?.play().catchError((_) {}));
		}
		if (!_isVod && (name == 'finished' || name == 'completed')) {
			// Some live feeds emit transient EOS; confirm with watchdog before hard reconnect.
			_lastFinishedEventAt = DateTime.now();
			if (!_isStreamStalled) {
				_isStreamStalled = true;
				if (mounted) setState(() {});
			}
			// Try a silent refresh immediately to reduce visible freeze on unstable live feeds.
			unawaited(_softReconnect());
			_liveDbg('player EOS/completed detected -> waiting watchdog confirmation');
			return;
		}
		if (!_isVod && name == 'bufferingStart') {
			final now = DateTime.now();
			final recentProgress =
					_lastProgressAt != null &&
					now.difference(_lastProgressAt!) < const Duration(seconds: 2);
			_liveDbg('bufferingStart recentProgress=$recentProgress');
			if (!recentProgress && !_isStreamStalled) {
				_isStreamStalled = true;
				if (mounted) setState(() {});
			}
			if (_isSignalLost || _liveReconnectTimer?.isActive == true) {
				_setLiveLoadingOverlay(true);
			}
		}
		if (name == 'play' || name == 'initialized' || name == 'bufferingEnd') {
			if (!_isVod && !_hasConfirmedLivePlaybackRecovery()) {
				if (_isSignalLost || _liveReconnectTimer?.isActive == true) {
					_setLiveLoadingOverlay(true);
				}
				return;
			}
			_stopLiveReconnectLoop();
			_isSignalLost = false;
			_isStreamStalled = false;
			_noProgressTicks = 0;
			_setLiveLoadingOverlay(false);
			_reconnectStartTime = null;
			_recoveryAttemptsForChannel = 0;
			_stallTicks = 0;
			final volume = _betterPlayerController?.videoPlayerController?.value.volume;
			if (volume != null && volume < _targetPlayerVolume) {
				_betterPlayerController?.setVolume(_targetPlayerVolume);
			}
			if (_isVod) {
				if (_vodPaused && mounted) {
					setState(() => _vodPaused = false);
				}
				if (_vodShowTitle && mounted) {
					setState(() => _vodShowTitle = false);
				}
			}
		}
	}

	void _startFreezeWatchdog() {
		_freezeWatchdogTimer?.cancel();
		_freezeWatchdogTimer = Timer.periodic(const Duration(seconds: 2), (_) {
			if (!mounted || !widget.enablePlayback || _isRecoveringPlayback) {
				return;
			}
			final now = DateTime.now();
			if (_lastFinishedEventAt != null) {
				final sinceFinished = now.difference(_lastFinishedEventAt!);
				final recentProgress =
						_lastProgressAt != null && now.difference(_lastProgressAt!) < const Duration(seconds: 2);
				if (recentProgress) {
					_lastFinishedEventAt = null;
				} else if (sinceFinished >= const Duration(seconds: 2)) {
					_liveDbg('watchdog confirmed EOS without recovery -> hard reconnect');
					_isSignalLost = true;
					_isStreamStalled = true;
					_setLiveLoadingOverlay(true);
					_reconnectStartTime ??= now;
					_startLiveReconnectLoop();
					_lastFinishedEventAt = null;
					return;
				}
			}
			final videoController = _betterPlayerController?.videoPlayerController;
			final value = videoController?.value;
			if (value == null || !value.initialized) {
				_noProgressTicks += 1;
				_isStreamStalled = true;
				if (_noProgressTicks >= 2) {
					_isSignalLost = true;
					_setLiveLoadingOverlay(true);
					_reconnectStartTime ??= now;
					_stallTicks += 1;
					if (_stallTicks == 1) {
						_recover();
					} else {
						_startLiveReconnectLoop();
					}
				}
				return;
			}

			if (!value.isPlaying) {
				_noProgressTicks += 1;
				_isStreamStalled = true;
				if (_noProgressTicks >= 2) {
					_isSignalLost = true;
					_setLiveLoadingOverlay(true);
					_reconnectStartTime ??= now;
					_stallTicks += 1;
					if (_stallTicks == 1) {
						_recover();
					} else {
						_startLiveReconnectLoop();
					}
				}
				return;
			}

			_stallTicks = 0;
			_noProgressTicks = 0;
			if (_lastChannelLoadAt != null &&
				now.difference(_lastChannelLoadAt!) < const Duration(seconds: 6)) {
				return;
			}
			final position = value.position;
			if (_lastObservedPosition == null || position > _lastObservedPosition!) {
				_lastObservedPosition = position;
				_lastProgressAt = now;
				if (_isStreamStalled) {
					_isStreamStalled = false;
					if (mounted) setState(() {});
				}
				if (_isSignalLost && _hasConfirmedLivePlaybackRecovery()) {
					_stopLiveReconnectLoop();
					_reconnectStartTime = null;
					_recoveryAttemptsForChannel = 0;
					_isSignalLost = false;
					_setLiveLoadingOverlay(false);
				}
				return;
			}

			final noProgressFor = _lastProgressAt == null
					? const Duration(seconds: 0)
					: now.difference(_lastProgressAt!);
			final recentConnectivityChange =
					_lastConnectivityChangeAt != null &&
					now.difference(_lastConnectivityChangeAt!) <= const Duration(seconds: 8);
			final softReconnectThreshold = recentConnectivityChange
					? const Duration(seconds: 2)
					: const Duration(seconds: 3);
			if (noProgressFor >= softReconnectThreshold) {
				_noProgressTicks += 1;
				final bucket = noProgressFor.inSeconds;
				if (bucket != _lastLoggedNoProgressBucket) {
					_lastLoggedNoProgressBucket = bucket;
					_liveDbg('watchdog no-progress ${noProgressFor.inMilliseconds}ms ticks=$_noProgressTicks softRecovering=$_isSoftRecovering netChangeRecent=$recentConnectivityChange');
				}
				if (!_isStreamStalled) {
					_isStreamStalled = true;
					if (mounted) setState(() {});
				}
				if (_noProgressTicks >= 1 && noProgressFor < const Duration(seconds: 7)) {
					unawaited(_softReconnect());
					return;
				}
				if (_noProgressTicks < 2) {
					return;
				}
				_liveDbg('watchdog escalated to hard reconnect noProgress=${noProgressFor.inMilliseconds}ms');
				_isSignalLost = true;
				_setLiveLoadingOverlay(true);
				_reconnectStartTime ??= now;
				_stallTicks += 1;
				if (_stallTicks == 1) {
					_recover();
				} else {
					_startLiveReconnectLoop();
				}
			}
		});
	}

	void _recover() {
		if (_isVod) return;
		if (_isRecoveringPlayback) return;
		if (!widget.enablePlayback || _betterPlayerController == null) return;
		if (_recoveryAttemptsForChannel >= 6) {
			_startLiveReconnectLoop();
			return;
		}
		final now = DateTime.now();
		if (_lastRecoveryAt != null &&
				now.difference(_lastRecoveryAt!) < const Duration(milliseconds: 1400)) {
			return;
		}
		_lastRecoveryAt = now;
		_recoveryAttemptsForChannel++;
		_stallTicks = 0;
		_recoverDebounce?.cancel();
		final backoffMs = <int>[250, 450, 750, 1100, 1600, 2200][
				(_recoveryAttemptsForChannel - 1).clamp(0, 5)
		];
		_recoverDebounce = Timer(Duration(milliseconds: backoffMs), () {
			if (!mounted || _isRecoveringPlayback) return;
			_isRecoveringPlayback = true;
			if (_recoveryAttemptsForChannel == 1) {
				unawaited(_betterPlayerController?.play().catchError((_) {}));
			} else if (_recoveryAttemptsForChannel == 2) {
				final index = _playingIndex.value;
				if (index >= 0 && index < widget.channels.length) {
					final url = _activeStreamUrlFor(widget.channels[index]);
					final ds = _buildNetworkDataSource(url, liveStream: true);
					unawaited(_betterPlayerController?.setupDataSource(ds).then((_) {
						_betterPlayerController?.play();
					}).catchError((_) {}));
				}
			} else {
				_preferM3u8 = !_preferM3u8;
				_loadChannel(_playingIndex.value, resetRecoveryState: false);
			}
			_isRecoveringPlayback = false;
		});
	}

	// ── Key handling ──────────────────────────────────────────────────────────

	KeyEventResult _handleRemoteKey(FocusNode _, KeyEvent event) {
		final k = event.logicalKey;

		// ── VOD (movie) mode ─────────────────────────────────────────────────────
		if (_isVod) {
			if (event is KeyUpEvent) {
				if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.arrowRight) {
					_stopVodSeek();
					return KeyEventResult.handled;
				}
				return KeyEventResult.ignored;
			}

			if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
				return KeyEventResult.ignored;
			}

			if (k == LogicalKeyboardKey.select ||
					k == LogicalKeyboardKey.enter ||
					k == LogicalKeyboardKey.gameButtonA) {
				_stopVodSeek();
				_toggleVodPlayPause();
				return KeyEventResult.handled;
			}
			if (k == LogicalKeyboardKey.arrowLeft) {
				_startVodSeek(LogicalKeyboardKey.arrowLeft);
				return KeyEventResult.handled;
			}
			if (k == LogicalKeyboardKey.arrowRight) {
				_startVodSeek(LogicalKeyboardKey.arrowRight);
				return KeyEventResult.handled;
			}
			if (k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.arrowDown) {
				_showVodOverlay();
				return KeyEventResult.handled;
			}
			return KeyEventResult.ignored;
		}

		if (event is! KeyDownEvent) return KeyEventResult.ignored;

		if (k == LogicalKeyboardKey.arrowUp) {
			_navigate(-1);
			return KeyEventResult.handled;
		}
		if (k == LogicalKeyboardKey.arrowDown) {
			_navigate(1);
			return KeyEventResult.handled;
		}
		if (k == LogicalKeyboardKey.select ||
				k == LogicalKeyboardKey.enter ||
				k == LogicalKeyboardKey.gameButtonA) {
			if (_sidebarVisible) {
				_confirmChannel(_highlightedIdx.value);
			} else {
				_showSidebar();
			}
			return KeyEventResult.handled;
		}
		if (k == LogicalKeyboardKey.arrowLeft ||
				k == LogicalKeyboardKey.escape ||
				k == LogicalKeyboardKey.goBack) {
			if (_sidebarVisible) {
				_hideSidebar();
				return KeyEventResult.handled;
			}
			return KeyEventResult.ignored;
		}
		if (k == LogicalKeyboardKey.arrowRight) {
			_showSidebar();
			return KeyEventResult.handled;
		}
		return KeyEventResult.ignored;
	}

	// ── Lifecycle ─────────────────────────────────────────────────────────────

	@override
	void initState() {
		super.initState();
		WidgetsBinding.instance.addObserver(this);
		_liveDbg('init player vod=$_isVod enablePlayback=${widget.enablePlayback} releaseLogs=$_enableLiveRecLogsInRelease');
		if (widget.enablePlayback) unawaited(_setKeepAwake(true));

		_streamTsUrlById = {
			for (final ch in widget.channels)
				ch.streamId: _buildStreamUrl(ch, useM3u8: false),
		};
		_streamM3u8UrlById = {
			for (final ch in widget.channels)
				ch.streamId: _buildStreamUrl(ch, useM3u8: true),
		};

		_playingIndex = ValueNotifier(widget.initialIndex);
		_highlightedIdx = ValueNotifier(widget.initialIndex);
		_loadedChannelIndex = _isVod ? null : widget.initialIndex;
		_vodCandidateUrls = _isVod ? _buildVodCandidateUrls() : const <String>[];

		// Animación: slide desde la IZQUIERDA
		_sidebarAnim = AnimationController(
			vsync: this,
			duration: const Duration(milliseconds: 280),
		);
		_sidebarSlide = Tween<Offset>(
			begin: const Offset(-1.0, 0.0),
			end: Offset.zero,
		).animate(CurvedAnimation(
			parent: _sidebarAnim,
			curve: Curves.easeOutCubic,
			reverseCurve: Curves.easeInCubic,
		));

		if (!_isVod) {
			// Mostrar barra al abrir y auto-ocultar tras 5 s.
			_sidebarAnim.forward();
			_resetAutoHide();
			_showChannelInfoTemporarily();
		}

		if (widget.enablePlayback) {
			if (_isVod && widget.preloadedVodController != null) {
				_betterPlayerController = widget.preloadedVodController;
			} else {
				final ds = _isVod
						? (_vodCandidateUrls.isNotEmpty
								? _buildNetworkDataSource(
										_vodCandidateUrls.first,
										liveStream: false,
										useCache: true,
								)
								: null)
						: _buildNetworkDataSource(
								_activeStreamUrlFor(widget.channels[widget.initialIndex]),
								liveStream: true,
							);
				_betterPlayerController = BetterPlayerController(
					BetterPlayerConfiguration(
						autoPlay: _isVod ? false : true,
						fullScreenByDefault: false,
						allowedScreenSleep: false,
						aspectRatio: 16 / 9,
						// VOD uses cover to eliminate letterboxing on TV.
						fit: _isVod ? BoxFit.cover : BoxFit.fill,
						// Mobile VOD tests need touch controls; live keeps TV-style hidden controls.
						controlsConfiguration: _isVod
								? const BetterPlayerControlsConfiguration(
										showControls: true,
										enablePlayPause: true,
										enableProgressBar: true,
										enableProgressText: true,
										enableProgressBarDrag: true,
										enableSkips: false,
										enableFullscreen: true,
										enableMute: true,
										enableOverflowMenu: false,
										enablePlaybackSpeed: true,
										enableSubtitles: false,
										enableQualities: false,
										enablePip: false,
										enableRetry: true,
										enableAudioTracks: false,
										showControlsOnInitialize: false,
								)
								: const BetterPlayerControlsConfiguration(
										showControls: false,
										enablePlayPause: false,
										enableProgressBar: false,
										enableProgressText: false,
										enableProgressBarDrag: false,
										enableSkips: false,
										enableFullscreen: false,
										enableMute: false,
										enableOverflowMenu: false,
										enablePlaybackSpeed: false,
										enableSubtitles: false,
										enableQualities: false,
										enablePip: false,
										enableRetry: false,
										enableAudioTracks: false,
										showControlsOnInitialize: false,
								),

					),
					betterPlayerDataSource: ds,
				);
			}
			_betterPlayerController!.setVolume(_targetPlayerVolume);
			_betterPlayerController!.addEventsListener(_onPlayerEvent);
			_playerView = IgnorePointer(
				ignoring: !_allowVodTouchControls,
				child: BetterPlayer(controller: _betterPlayerController!),
			);
			if (_isVod) {
				_startVodPlaybackWhenReady();
				_showVodEntryPlayIndicator();
			}
		}

		// Monitor network connectivity for automatic reconnection
		if (!_isVod && widget.enablePlayback) {
			unawaited(
				Connectivity()
						.checkConnectivity()
						.then((results) {
					final isOnline = results.isNotEmpty && !results.contains(ConnectivityResult.none);
					_wasOffline = !isOnline;
				}),
			);
			_connectivitySubscription =
					Connectivity().onConnectivityChanged.listen(_handleConnectivityChange);
		}
	}

	@override
	void didChangeAppLifecycleState(AppLifecycleState state) {
		if (!widget.enablePlayback) return;
		if (state == AppLifecycleState.resumed) {
			unawaited(_setKeepAwake(true));
		}
		if (state == AppLifecycleState.paused ||
				state == AppLifecycleState.inactive ||
				state == AppLifecycleState.detached) {
			unawaited(_setKeepAwake(false));
		}
	}

	@override
	void dispose() {
		WidgetsBinding.instance.removeObserver(this);
		unawaited(_setKeepAwake(false));
		_sidebarAnim.dispose();
		_autoHideTimer?.cancel();
		_channelInfoTimer?.cancel();
		_previewDebounce?.cancel();
		_handoverRescueTimer?.cancel();
		_freezeWatchdogTimer?.cancel();
		_stopLiveReconnectLoop();
		_recoverDebounce?.cancel();
		_listCtrl.dispose();
		_vodAutoHideTimer?.cancel();
		_vodSeekHoldTimer?.cancel();
		_vodSeekIndicatorHideTimer?.cancel();
		_betterPlayerController?.removeEventsListener(_onPlayerEvent);
		_playingIndex.dispose();
		_highlightedIdx.dispose();
		_betterPlayerController?.dispose();
		_connectivitySubscription?.cancel();
		super.dispose();
	}

	// ── Build helpers ─────────────────────────────────────────────────────────

	Widget _channelLogo(ChannelModel ch, {double size = 38}) {
		if (ch.icon != null && ch.icon!.isNotEmpty) {
			return ClipRRect(
				borderRadius: BorderRadius.circular(6),
				child: Image.network(
					ch.icon!,
					width: size,
					height: size,
					fit: BoxFit.cover,
					errorBuilder: (_, __, ___) =>
							Icon(Icons.tv, color: Colors.white54, size: size * 0.7),
				),
			);
		}
		return Icon(Icons.tv, color: Colors.white54, size: size * 0.7);
	}

	Widget _hintChip(String key, String label) => Row(
				mainAxisSize: MainAxisSize.min,
				children: [
					Container(
						padding:
								const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
						decoration: BoxDecoration(
							color: Colors.white.withValues(alpha: 0.15),
							borderRadius: BorderRadius.circular(4),
						),
						child: Text(
							key,
							style: const TextStyle(
								color: Colors.white,
								fontSize: 11,
								fontWeight: FontWeight.bold,
							),
						),
					),
					const SizedBox(width: 4),
					Text(
						label,
						style: TextStyle(
							color: Colors.white.withValues(alpha: 0.5),
							fontSize: 10,
						),
					),
				],
			);

	/// Barra lateral de canales con SlideTransition desde la izquierda
	Widget _buildSidebar() {
		return SlideTransition(
			position: _sidebarSlide,
			child: Container(
				width: _sidebarW,
				decoration: BoxDecoration(
					gradient: LinearGradient(
						begin: Alignment.centerLeft,
						end: Alignment.centerRight,
						colors: [
							Colors.black.withValues(alpha: 0.82),
							Colors.black.withValues(alpha: 0.48),
						],
					),
				),
				child: SafeArea(
					child: Column(
						children: [
							Container(
								padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
								child: Row(
									children: [
										const Icon(Icons.live_tv, color: Color(0xFFFF008C), size: 18),
										const SizedBox(width: 8),
										const Text(
											'CANALES',
											style: TextStyle(
												color: Colors.white,
												fontSize: 12,
												fontWeight: FontWeight.bold,
											),
										),
										const Spacer(),
										Text(
											'${widget.channels.length}',
											style: TextStyle(color: Colors.white.withValues(alpha: 0.35), fontSize: 11),
										),
									],
								),
							),
							Expanded(
								child: ValueListenableBuilder<int>(
									valueListenable: _highlightedIdx,
									builder: (ctx, hi, _) {
										return ListView.builder(
											controller: _listCtrl,
											itemExtent: _tileH,
											itemCount: widget.channels.length,
											itemBuilder: (ctx, i) {
												final ch = widget.channels[i];
												final active = i == hi;
												return AnimatedContainer(
													duration: const Duration(milliseconds: 130),
													margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
													decoration: BoxDecoration(
														color: active
																? const Color(0x33FF008C)
																: Colors.transparent,
														borderRadius: BorderRadius.circular(9),
														border: Border.all(
															color: active
																	? const Color(0xAAFF008C)
																	: Colors.transparent,
														),
													),
													child: Row(
														children: [
															AnimatedContainer(
																duration: const Duration(milliseconds: 130),
																width: 4,
																height: active ? 42 : 0,
																margin: const EdgeInsets.only(left: 4, right: 8),
																decoration: BoxDecoration(
																	color: const Color(0xFFFF008C),
																	borderRadius: BorderRadius.circular(6),
																),
															),
															Expanded(
																child: ListTile(
																	onTap: () => _confirmChannel(i),
																	contentPadding: const EdgeInsets.symmetric(horizontal: 4),
																	leading: _channelLogo(ch, size: 32),
																	title: Text(
																		ch.name,
																		maxLines: 1,
																		overflow: TextOverflow.ellipsis,
																		style: TextStyle(
																			color: active ? Colors.white : Colors.white70,
																			fontWeight: active ? FontWeight.bold : FontWeight.normal,
																		),
																	),
																	trailing: active
																		? const Icon(Icons.play_arrow_rounded, color: Color(0xFFFF008C), size: 20)
																		: null,
																),
															),
														],
													),
												);
											},
										);
									},
								),
							),
							Container(
								padding: const EdgeInsets.all(10),
								child: Row(
									mainAxisAlignment: MainAxisAlignment.spaceEvenly,
									children: [
										_hintChip('↑↓', 'Navegar'),
										_hintChip('OK', 'Ver'),
										_hintChip('◀', 'Cerrar'),
									],
								),
							),
						],
					),
				),
			),
		);
	}

	/// Info del canal activo en la esquina inferior izquierda
	Widget _buildChannelInfo() {
		return Positioned(
			left: 16,
			bottom: 16,
			right: 16,
			child: ValueListenableBuilder<int>(
				valueListenable: _playingIndex,
				builder: (ctx, pi, _) {
					final ch = widget.channels[pi];
					return IgnorePointer(
						ignoring: !_showChannelInfo,
						child: AnimatedOpacity(
							opacity: _showChannelInfo ? 1 : 0,
							duration: const Duration(milliseconds: 220),
							child: Row(
								crossAxisAlignment: CrossAxisAlignment.end,
								children: [
									_channelLogo(ch, size: 44),
									const SizedBox(width: 10),
									Column(
										crossAxisAlignment: CrossAxisAlignment.start,
										mainAxisSize: MainAxisSize.min,
										children: [
											Text(
												ch.name,
												style: const TextStyle(
													color: Colors.white,
													fontSize: 16,
													fontWeight: FontWeight.bold,
													shadows: [
														Shadow(blurRadius: 6, color: Colors.black),
													],
												),
											),
											const Text(
												'● EN VIVO',
												style: TextStyle(
													color: Color(0xFFFF5252),
													fontSize: 10,
													fontWeight: FontWeight.bold,
													shadows: [
														Shadow(blurRadius: 4, color: Colors.black),
													],
												),
											),
										],
									),
								],
							),
						),
					);
				},
			),
		);
	}

	// ── VOD overlay (auto-hides after 4 s on inactivity) ─────────────────────

	String _formatDuration(Duration d) {
		final h = d.inHours;
		final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
		final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
		return h > 0 ? '$h:$m:$s' : '$m:$s';
	}

	String _formatSignedSeek(int milliseconds) {
		final sign = milliseconds >= 0 ? '+' : '-';
		final abs = Duration(milliseconds: milliseconds.abs());
		return '$sign${_formatDuration(abs)}';
	}

	Widget _buildVodOverlay() {
		final c = _betterPlayerController;
		return AnimatedOpacity(
			duration: const Duration(milliseconds: 200),
			opacity: _vodControlsVisible ? 1.0 : 0.0,
			child: IgnorePointer(
				ignoring: !_vodControlsVisible,
				child: Stack(
					children: [
						// Top shadow
						Positioned(
							top: 0, left: 0, right: 0, height: 90,
							child: DecoratedBox(
								decoration: BoxDecoration(
									gradient: LinearGradient(
										begin: Alignment.topCenter,
										end: Alignment.bottomCenter,
										colors: [
											Colors.black.withValues(alpha: 0.80),
											Colors.transparent,
										],
									),
								),
							),
						),
						// Center indicator (play/pause or active seek)
						Center(
							child: AnimatedSwitcher(
								duration: const Duration(milliseconds: 120),
								child: _vodSeekIndicatorVisible
										? Container(
												key: const ValueKey('seek-indicator'),
												padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
												decoration: BoxDecoration(
													gradient: LinearGradient(
														begin: Alignment.topLeft,
														end: Alignment.bottomRight,
														colors: [
															const Color(0xDD1A0011),
															const Color(0xCC3A0025),
														],
													),
													borderRadius: BorderRadius.circular(14),
													border: Border.all(color: const Color(0xFFFF008C), width: 1.6),
													boxShadow: const [
														BoxShadow(
															color: Color(0x66FF008C),
															blurRadius: 18,
															spreadRadius: 1,
														),
													],
												),
												child: Row(
													mainAxisSize: MainAxisSize.min,
													children: [
														Icon(
															_vodSeekAccumulatedMs >= 0
																	? Icons.fast_forward_rounded
																	: Icons.fast_rewind_rounded,
															color: const Color(0xFFFF4FB4),
															size: 34,
														),
														const SizedBox(width: 10),
														Text(
															_formatSignedSeek(_vodSeekAccumulatedMs),
															style: const TextStyle(
																color: Color(0xFFFF4FB4),
																fontSize: 22,
																fontWeight: FontWeight.w700,
															),
														),
													],
												),
										)
										: Icon(
												(_vodForcePlayIcon || _vodPaused)
														? Icons.play_arrow_rounded
														: Icons.pause_rounded,
												key: const ValueKey('play-pause-indicator'),
												size: 72,
												color: const Color(0xFFFF4FB4),
										),
							),
						),
						// Bottom bar: progress + hints
						Positioned(
							bottom: 0, left: 0, right: 0,
							child: Container(
								decoration: BoxDecoration(
									gradient: LinearGradient(
										begin: Alignment.bottomCenter,
										end: Alignment.topCenter,
										colors: [
											Colors.black.withValues(alpha: 0.88),
											Colors.transparent,
										],
									),
								),
								padding: const EdgeInsets.fromLTRB(28, 40, 28, 22),
								child: Column(
									mainAxisSize: MainAxisSize.min,
									crossAxisAlignment: CrossAxisAlignment.start,
									children: [
										if (_vodShowTitle && (widget.movieTitle?.isNotEmpty ?? false))
											Padding(
												padding: const EdgeInsets.only(bottom: 12),
												child: Text(
													widget.movieTitle!,
													maxLines: 1,
													overflow: TextOverflow.ellipsis,
													style: const TextStyle(
														color: Colors.white,
														fontSize: 20,
														fontWeight: FontWeight.w700,
														shadows: [Shadow(blurRadius: 8, color: Colors.black)],
													),
												),
											),
										if (c?.videoPlayerController != null)
											ValueListenableBuilder(
												valueListenable: c!.videoPlayerController!,
												builder: (_, value, __) {
													final pos = value.position;
													final dur = value.duration ?? Duration.zero;
													final progress = dur.inMilliseconds > 0
															? (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0)
															: 0.0;
													return Column(
														crossAxisAlignment: CrossAxisAlignment.stretch,
														children: [
															ClipRRect(
																borderRadius: BorderRadius.circular(2),
																child: LinearProgressIndicator(
																	value: progress,
																	minHeight: 4,
																	backgroundColor: Colors.white30,
																	valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFFFF008C)),
																),
															),
															const SizedBox(height: 6),
															Row(
																mainAxisAlignment: MainAxisAlignment.spaceBetween,
																children: [
																	Text(_formatDuration(pos),
																		style: const TextStyle(color: Colors.white70, fontSize: 12)),
																	Text(_formatDuration(dur),
																		style: const TextStyle(color: Colors.white70, fontSize: 12)),
																],
															),
														],
													);
												},
											),
										const SizedBox(height: 10),
										Row(
											mainAxisAlignment: MainAxisAlignment.center,
											children: [
												_hintChip('◀', 'A gusto (mantener)'),
												const SizedBox(width: 16),
												_hintChip('OK', _vodPaused ? 'Play' : 'Pause'),
												const SizedBox(width: 16),
												_hintChip('▶', 'A gusto (mantener)'),
											],
										),
									],
								),
							),
						),
					],
				),
			),
		);
	}

	@override
	Widget build(BuildContext context) {
		if (_isVod) {
			return Scaffold(
				backgroundColor: Colors.black,
				body: Focus(
					autofocus: true,
					onKeyEvent: _handleRemoteKey,
					child: Stack(
						children: [
							// True fullscreen video – no AppBar, no title
							if (_betterPlayerController != null)
								Positioned.fill(
									child: _playerView!,
								)
							else
								const Positioned.fill(
									child: ColoredBox(color: Colors.black),
								),
							// TV remote overlay (auto-hides)
							Positioned.fill(child: _buildVodOverlay()),
						],
					),
				),
			);
		}

		return Scaffold(
			backgroundColor: Colors.black,
			body: ClipRect(
				child: Focus(
					autofocus: true,
					onKeyEvent: _handleRemoteKey,
					child: Stack(
						children: [
							// ── Video ─────────────────────────────────────────────
							if (widget.enablePlayback && _betterPlayerController != null)
								Positioned.fill(
									child: _playerView!,
								)
							else
								Positioned.fill(child: Container(color: Colors.black)),

							// ── Degradado inferior (vignette) ──────────────────────
							Positioned(
								left: 0,
								right: 0,
								bottom: 0,
								height: 110,
								child: DecoratedBox(
									decoration: BoxDecoration(
										gradient: LinearGradient(
											begin: Alignment.topCenter,
											end: Alignment.bottomCenter,
											colors: [
												Colors.transparent,
												Colors.black.withValues(alpha: 0.75),
											],
										),
									),
								),
							),

							// ── Info canal (esquina inferior izquierda) ────────────
							_buildChannelInfo(),

							if (_showLiveLoadingOverlay)
								Positioned.fill(
									child: IgnorePointer(
										child: Container(
											color: Colors.black.withValues(alpha: 0.55),
											child: Center(
												child: Container(
													padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
													decoration: BoxDecoration(
														color: Colors.black.withValues(alpha: 0.78),
														borderRadius: BorderRadius.circular(16),
														border: Border.all(color: const Color(0xFFFF008C), width: 2),
														boxShadow: const [
															BoxShadow(
																color: Color(0x66FF008C),
																blurRadius: 20,
																spreadRadius: 2,
															),
														],
													),
													child: Column(
														mainAxisSize: MainAxisSize.min,
														children: [
															SizedBox(
																width: 38,
																height: 38,
																child: CircularProgressIndicator(
																	strokeWidth: 3.5,
																	valueColor: AlwaysStoppedAnimation<Color>(Color(0xFFFF008C)),
																),
															),
															SizedBox(height: 16),
															Text(
																'Buscando señal...',
																style: TextStyle(
																	color: Colors.white,
																	fontSize: 18,
																	fontWeight: FontWeight.w700,
																	letterSpacing: 0.5,
																),
															),
															SizedBox(height: 8),
															Text(
																'Reconectando',
																style: TextStyle(
																	color: Color(0xFFFF008C),
																	fontSize: 13,
																	fontWeight: FontWeight.w500,
																	letterSpacing: 1.2,
																),
															),
														],
													),
												),
											),
										),
									),
								),

							// ── Barra lateral (slide desde la IZQUIERDA kakkjdaodnineicniscniw nifnikndksn ) ───────────
							Positioned(
								left: 0,
								top: 0,
								bottom: 0,
								width: _sidebarW,
								child: _buildSidebar(),
							),
						],
					),
				),
			),
		);
	}
}
