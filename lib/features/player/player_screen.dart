import 'dart:async';

import 'package:better_player_plus/better_player_plus.dart';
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

	const PlayerScreen({
		super.key,
		required this.channels,
		required this.account,
		required this.initialIndex,
		this.enablePlayback = true,
	});

	@override
	State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen>
		with WidgetsBindingObserver, SingleTickerProviderStateMixin {
	// ── Player ────────────────────────────────────────────────────────────────
	BetterPlayerController? _betterPlayerController;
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
	int? _loadedChannelIndex;
	Timer? _recoverDebounce;
	Timer? _previewDebounce;
	Timer? _freezeWatchdogTimer;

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

	// ── URL helpers ───────────────────────────────────────────────────────────

	Future<void> _setKeepAwake(bool on) async {
		try {
			on ? await WakelockPlus.enable() : await WakelockPlus.disable();
		} catch (_) {}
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
		// Debounce 400 ms antes de cargar el stream (preview)
		_previewDebounce?.cancel();
		_previewDebounce = Timer(const Duration(milliseconds: 400), () {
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
		if (resetRecoveryState) {
			_recoveryAttemptsForChannel = 0;
		}
		_loadedChannelIndex = index;
		_lastChannelLoadAt = DateTime.now();
		_lastProgressAt = _lastChannelLoadAt;
		_lastObservedPosition = null;
		_startFreezeWatchdog();
		final ch = widget.channels[index];
		final url = _activeStreamUrlFor(ch);
		final reqId = ++_channelChangeRequestId;
		unawaited(_betterPlayerController!.pause().catchError((_) {}));
		final ds = BetterPlayerDataSource(
			BetterPlayerDataSourceType.network,
			url,
			liveStream: true,
		);
		unawaited(
			_betterPlayerController!.setupDataSource(ds).then((_) {
				if (!mounted || reqId != _channelChangeRequestId) return;
				_betterPlayerController?.play();
			}).catchError((_) {}),
		);
	}

	// ── Recovery ──────────────────────────────────────────────────────────────

	void _onPlayerEvent(BetterPlayerEvent event) {
		final name = event.betterPlayerEventType.name;
		if (name == 'exception') {
			_recover();
			return;
		}
		if (name == 'play' || name == 'initialized' || name == 'bufferingEnd') {
			_lastProgressAt = DateTime.now();
			_recoveryAttemptsForChannel = 0;
		}
	}

	void _startFreezeWatchdog() {
		_freezeWatchdogTimer?.cancel();
		_freezeWatchdogTimer = Timer.periodic(const Duration(seconds: 3), (_) {
			if (!mounted || !widget.enablePlayback || _isRecoveringPlayback) {
				return;
			}
			final videoController = _betterPlayerController?.videoPlayerController;
			final value = videoController?.value;
			if (value == null || !value.initialized || !value.isPlaying) {
				return;
			}
			final now = DateTime.now();
			if (_lastChannelLoadAt != null &&
				now.difference(_lastChannelLoadAt!) < const Duration(seconds: 6)) {
				return;
			}
			final position = value.position;
			if (_lastObservedPosition == null || position > _lastObservedPosition!) {
				_lastObservedPosition = position;
				_lastProgressAt = now;
				return;
			}
			if (_lastProgressAt != null &&
				now.difference(_lastProgressAt!) >= const Duration(seconds: 6)) {
				_recover();
			}
		});
	}

	void _recover() {
		if (_isRecoveringPlayback) return;
		if (!widget.enablePlayback || _betterPlayerController == null) return;
		if (_recoveryAttemptsForChannel >= 2) return;
		final now = DateTime.now();
		if (_lastRecoveryAt != null &&
				now.difference(_lastRecoveryAt!) < const Duration(seconds: 2)) {
			return;
		}
		_lastRecoveryAt = now;
		_recoveryAttemptsForChannel++;
		_recoverDebounce?.cancel();
		_recoverDebounce = Timer(const Duration(milliseconds: 200), () {
			if (!mounted || _isRecoveringPlayback) return;
			_isRecoveringPlayback = true;
			_preferM3u8 = !_preferM3u8;
			_loadChannel(_playingIndex.value, resetRecoveryState: false);
			_isRecoveringPlayback = false;
		});
	}

	// ── Key handling ──────────────────────────────────────────────────────────

	KeyEventResult _handleRemoteKey(FocusNode _, KeyEvent event) {
		if (event is! KeyDownEvent) return KeyEventResult.ignored;
		final k = event.logicalKey;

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
		_loadedChannelIndex = widget.initialIndex;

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

		// Mostrar barra al abrir y auto-ocultar tras 5 s.
		_sidebarAnim.forward();
		_resetAutoHide();
		_showChannelInfoTemporarily();

		if (widget.enablePlayback) {
			final initCh = widget.channels[widget.initialIndex];
			final ds = BetterPlayerDataSource(
				BetterPlayerDataSourceType.network,
				_activeStreamUrlFor(initCh),
				liveStream: true,
			);
			_betterPlayerController = BetterPlayerController(
				const BetterPlayerConfiguration(
					autoPlay: true,
					fullScreenByDefault: false,
					allowedScreenSleep: false,
					aspectRatio: 16 / 9,
					fit: BoxFit.fill,
					// Sin controles nativos: el control remoto los reemplaza
					controlsConfiguration: BetterPlayerControlsConfiguration(
						showControls: false,
					),
				),
				betterPlayerDataSource: ds,
			);
			_betterPlayerController!.addEventsListener(_onPlayerEvent);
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
		_freezeWatchdogTimer?.cancel();
		_recoverDebounce?.cancel();
		_listCtrl.dispose();
		_betterPlayerController?.removeEventsListener(_onPlayerEvent);
		_playingIndex.dispose();
		_highlightedIdx.dispose();
		_betterPlayerController?.dispose();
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
							Colors.black.withValues(alpha: 0.97),
							Colors.black.withValues(alpha: 0.78),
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
												return ListTile(
													onTap: () => _confirmChannel(i),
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

	@override
	Widget build(BuildContext context) {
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
									child: BetterPlayer(
										controller: _betterPlayerController!,
									),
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

							// ── Barra lateral (slide desde la IZQUIERDA) ───────────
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
