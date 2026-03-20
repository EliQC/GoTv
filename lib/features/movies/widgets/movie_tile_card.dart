import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../services/xtream_vod_service.dart';

class MovieTileCard extends StatefulWidget {
  final MovieModel movie;
  final VoidCallback onPressed;
  final FocusNode focusNode;
  final ValueChanged<LogicalKeyboardKey> onArrowKey;
  final ValueChanged<bool>? onFocusChanged;
  final bool autofocus;

  const MovieTileCard({
    super.key,
    required this.movie,
    required this.onPressed,
    required this.focusNode,
    required this.onArrowKey,
    this.onFocusChanged,
    this.autofocus = false,
  });

  @override
  State<MovieTileCard> createState() => _MovieTileCardState();
}

class _MovieTileCardState extends State<MovieTileCard> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final borderColor = _focused ? const Color(0xFFFF008C) : Colors.white12;

    return Focus(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      onFocusChange: (focused) {
        if (mounted) setState(() => _focused = focused);
        widget.onFocusChanged?.call(focused);
      },
      // Handle OK / Enter / Select from Android TV remote
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent) {
          return KeyEventResult.ignored;
        }

        final key = event.logicalKey;
        if (key == LogicalKeyboardKey.select ||
            key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.gameButtonA) {
          widget.onPressed();
          return KeyEventResult.handled;
        }

        if (key == LogicalKeyboardKey.arrowUp ||
            key == LogicalKeyboardKey.arrowDown ||
            key == LogicalKeyboardKey.arrowLeft ||
            key == LogicalKeyboardKey.arrowRight) {
          widget.onArrowKey(key);
          return KeyEventResult.handled;
        }

        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: widget.onPressed,
        child: AnimatedScale(
          duration: const Duration(milliseconds: 130),
          scale: _focused ? 1.06 : 1,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
                Expanded(
                  child: Container(
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: const Color(0xFF171717),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: borderColor, width: _focused ? 2.2 : 1),
                      boxShadow: _focused
                          ? [
                              BoxShadow(
                                color: const Color(0x66FF008C),
                                blurRadius: 18,
                                spreadRadius: 1,
                                offset: const Offset(0, 4),
                              ),
                            ]
                          : const [],
                    ),
                    child: widget.movie.streamIcon.isNotEmpty
                        ? Image.network(
                            widget.movie.streamIcon,
                            fit: BoxFit.cover,
                            filterQuality: FilterQuality.medium,
                            errorBuilder: (_, __, ___) => const _PosterFallback(),
                          )
                        : const _PosterFallback(),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  widget.movie.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: _focused ? Colors.white : Colors.white70,
                    fontSize: 14,
                    height: 1.2,
                    fontWeight: _focused ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PosterFallback extends StatelessWidget {
  const _PosterFallback();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Icon(
        Icons.local_movies_rounded,
        color: Colors.white54,
        size: 40,
      ),
    );
  }
}
