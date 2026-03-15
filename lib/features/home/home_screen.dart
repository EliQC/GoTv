import 'package:flutter/material.dart';

import '../../models/category_model.dart';
import '../../models/xtream_account_model.dart';
import '../../services/xtream_service.dart';
import 'widgets/category_row.dart';
import 'widgets/favorites_row.dart';

class HomeScreen extends StatefulWidget {
	final XtreamAccount account;

	const HomeScreen({super.key, required this.account});

	@override
	State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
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
