import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../../../models/category_model.dart';
import '../../../models/channel_model.dart';
import '../../../models/xtream_account_model.dart';
import '../../../services/favorite_service.dart';
import '../../../services/xtream_service.dart';
import 'channel_card.dart';

class FavoritesRow extends StatefulWidget {
  final XtreamAccount account;

  const FavoritesRow({super.key, required this.account});

  @override
  State<FavoritesRow> createState() => _FavoritesRowState();
}

class _FavoritesRowState extends State<FavoritesRow> {
  final XtreamService _xtreamService = const XtreamService();
  final FavoriteService _favoriteService = FavoriteService();
  late Future<List<ChannelModel>> _allChannelsFuture;

  @override
  void initState() {
    super.initState();
    _allChannelsFuture = _loadAllChannels();
  }

  Future<List<ChannelModel>> _loadAllChannels() async {
    final categories = await _xtreamService.getLiveCategories(widget.account);
    final byId = <int, ChannelModel>{};

    for (final CategoryModel category in categories) {
      final channels = await _xtreamService.getLiveStreams(
        widget.account,
        category.categoryId,
      );

      for (final channel in channels) {
        byId[channel.streamId] = channel;
      }
    }

    return byId.values.toList();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 10),
          child: Text(
            '⭐ Favoritos',
            style: TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        SizedBox(
          height: 206,
          child: FutureBuilder<List<ChannelModel>>(
            future: _allChannelsFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }

              if (snapshot.hasError || !snapshot.hasData) {
                return const Center(
                  child: Text(
                    'No se pudieron cargar favoritos',
                    style: TextStyle(color: Colors.white70),
                  ),
                );
              }

              final allChannels = snapshot.data!;

              return ValueListenableBuilder<Box>(
                valueListenable: Hive.box(FavoriteService.boxName).listenable(),
                builder: (context, box, _) {
                  final favoriteIds = _favoriteService.getFavorites().toSet();
                  final favoriteChannels = allChannels
                      .where((channel) => favoriteIds.contains(channel.streamId))
                      .toList();

                  if (favoriteChannels.isEmpty) {
                    return const Center(
                      child: Text(
                        'Sin canales favoritos',
                        style: TextStyle(color: Colors.white70),
                      ),
                    );
                  }

                  return ListView.builder(
                    scrollDirection: Axis.horizontal,
                    itemCount: favoriteChannels.length,
                    itemBuilder: (context, index) {
                      final channel = favoriteChannels[index];

                      return ChannelCard(
                        channel: channel,
                        account: widget.account,
                        channels: favoriteChannels,
                        index: index,
                      );
                    },
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}
