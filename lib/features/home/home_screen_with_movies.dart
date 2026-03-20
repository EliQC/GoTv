import 'package:flutter/material.dart';

import '../../models/category_model.dart';
import '../../models/xtream_account_model.dart';
import '../../services/xtream_service.dart';
import '../movies/movies_screen_v2.dart';
import 'widgets/category_row.dart';
import 'widgets/favorites_row.dart';

/// Home variant that adds a Movies entry without changing existing files.
///
/// Use this screen where you currently open HomeScreen:
/// HomeScreenWithMovies(account: account)
class HomeScreenWithMovies extends StatefulWidget {
  final XtreamAccount account;

  const HomeScreenWithMovies({super.key, required this.account});

  @override
  State<HomeScreenWithMovies> createState() => _HomeScreenWithMoviesState();
}

class _HomeScreenWithMoviesState extends State<HomeScreenWithMovies> {
  final XtreamService _xtreamService = const XtreamService();
  late Future<List<CategoryModel>> _categoriesFuture;

  @override
  void initState() {
    super.initState();
    _categoriesFuture = _xtreamService.getLiveCategories(widget.account).then((categories) {
      return [
        CategoryModel(categoryId: 'all', categoryName: 'General'),
        ...categories,
      ];
    });
  }

  void _openMovies() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MoviesScreenV2(account: widget.account),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF000000),
      appBar: AppBar(
        backgroundColor: const Color(0xFFFF008C),
        title: Text(
          widget.account.name,
          style: const TextStyle(color: Colors.white),
        ),
        actions: [
          // TV-friendly action entry: focusable and activatable with OK/Enter.
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: Colors.white,
                backgroundColor: const Color(0x26FFFFFF),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: _openMovies,
              icon: const Icon(Icons.movie_filter_rounded),
              label: const Text('Movies'),
            ),
          ),
        ],
      ),
      body: FutureBuilder<List<CategoryModel>>(
        future: _categoriesFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          if (snapshot.hasError || !snapshot.hasData) {
            return const Center(
              child: Text(
                'Error cargando categorias',
                style: TextStyle(color: Colors.white),
              ),
            );
          }

          final categories = snapshot.data!;

          return ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            itemCount: categories.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return FavoritesRow(account: widget.account);
              }

              final category = categories[index - 1];

              return CategoryRow(
                category: category,
                account: widget.account,
              );
            },
          );
        },
      ),
    );
  }
}
