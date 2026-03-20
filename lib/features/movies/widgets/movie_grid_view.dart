import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../services/xtream_vod_service.dart';
import 'movie_tile_card.dart';

class MovieGridView extends StatefulWidget {
  final List<MovieModel> movies;
  final ValueChanged<MovieModel> onSelectMovie;
  final ValueChanged<MovieModel>? onFocusMovie;

  const MovieGridView({
    super.key,
    required this.movies,
    required this.onSelectMovie,
    this.onFocusMovie,
  });

  @override
  State<MovieGridView> createState() => _MovieGridViewState();
}

class _MovieGridViewState extends State<MovieGridView> {
  late List<FocusNode> _focusNodes;
  late List<GlobalKey> _itemKeys;
  bool _didRequestInitialFocus = false;

  @override
  void initState() {
    super.initState();
    _createFocusNodes();
  }

  @override
  void didUpdateWidget(covariant MovieGridView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.movies.length != widget.movies.length) {
      _disposeFocusNodes();
      _createFocusNodes();
    }
  }

  void _createFocusNodes() {
    _focusNodes = List<FocusNode>.generate(
      widget.movies.length,
      (index) => FocusNode(debugLabel: 'movie-$index'),
    );
    _itemKeys = List<GlobalKey>.generate(widget.movies.length, (_) => GlobalKey());
    _didRequestInitialFocus = false;
  }

  void _disposeFocusNodes() {
    for (final node in _focusNodes) {
      node.dispose();
    }
  }

  @override
  void dispose() {
    _disposeFocusNodes();
    super.dispose();
  }

  void _focusIndex(int index) {
    if (index < 0 || index >= _focusNodes.length) return;
    _focusNodes[index].requestFocus();

    final context = _itemKeys[index].currentContext;
    if (context != null) {
      Scrollable.ensureVisible(
        context,
        duration: const Duration(milliseconds: 130),
        curve: Curves.easeOut,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    }
  }

  void _handleDirectionalKey({
    required int index,
    required int crossAxisCount,
    required LogicalKeyboardKey key,
  }) {
    int next = index;
    final isRowStart = index % crossAxisCount == 0;
    final isRowEnd = (index + 1) % crossAxisCount == 0 || index == widget.movies.length - 1;

    if (key == LogicalKeyboardKey.arrowLeft) {
      if (isRowStart) return;
      next = index - 1;
    } else if (key == LogicalKeyboardKey.arrowRight) {
      if (isRowEnd) return;
      next = index + 1;
    } else if (key == LogicalKeyboardKey.arrowUp) {
      next = index - crossAxisCount;
    } else if (key == LogicalKeyboardKey.arrowDown) {
      next = index + crossAxisCount;
    }

    if (next < 0 || next >= widget.movies.length) return;
    _focusIndex(next);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!_didRequestInitialFocus && _focusNodes.isNotEmpty) {
          _didRequestInitialFocus = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || _focusNodes.isEmpty) return;
            _focusNodes.first.requestFocus();
          });
        }

        final width = constraints.maxWidth;

        final crossAxisCount = width >= 1700
            ? 8
            : width >= 1450
                ? 7
                : width >= 1200
                    ? 6
                    : width >= 920
                        ? 5
                        : width >= 700
                            ? 4
                            : 3;

        return FocusTraversalGroup(
          policy: ReadingOrderTraversalPolicy(),
          child: GridView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossAxisCount,
              crossAxisSpacing: 14,
              mainAxisSpacing: 16,
              childAspectRatio: 0.58,
            ),
            itemCount: widget.movies.length,
            itemBuilder: (context, index) {
              final movie = widget.movies[index];
              return KeyedSubtree(
                key: _itemKeys[index],
                child: MovieTileCard(
                  movie: movie,
                  focusNode: _focusNodes[index],
                  autofocus: false,
                  onFocusChanged: (focused) {
                    if (focused) {
                      widget.onFocusMovie?.call(movie);
                    }
                  },
                  onArrowKey: (key) => _handleDirectionalKey(
                    index: index,
                    crossAxisCount: crossAxisCount,
                    key: key,
                  ),
                  onPressed: () => widget.onSelectMovie(movie),
                ),
              );
            },
          ),
        );
      },
    );
  }
}
