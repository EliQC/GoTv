import 'package:flutter/material.dart';

import '../../../models/channel_model.dart';
import '../../../models/category_model.dart';
import '../../../models/xtream_account_model.dart';
import '../../../services/xtream_service.dart';
import 'channel_card.dart';

class CategoryRow extends StatefulWidget {
  final CategoryModel category;
  final XtreamAccount account;

  const CategoryRow({
    super.key,
    required this.category,
    required this.account,
  });

  @override
  State<CategoryRow> createState() => _CategoryRowState();
}

class _CategoryRowState extends State<CategoryRow> {
  final XtreamService _xtreamService = const XtreamService();
  late Future<List<ChannelModel>> _channelsFuture;

  @override
  void initState() {
    super.initState();

    _channelsFuture = _xtreamService.getLiveStreams(
      widget.account,
      widget.category.categoryId,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Text(
            widget.category.categoryName,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        SizedBox(
          height: 206,
          child: FutureBuilder<List<ChannelModel>>(
            future: _channelsFuture,
            builder: (context, snapshot) {
              if (!snapshot.hasData) {
                return const Center(
                  child: CircularProgressIndicator(),
                );
              }

              final channels = snapshot.data!;

              return ListView.builder(
                scrollDirection: Axis.horizontal,
                itemCount: channels.length,
                itemBuilder: (context, index) {
                  final channel = channels[index];

                  return ChannelCard(
                    channel: channel,
                    account: widget.account,
                    channels: channels,
                    index: index,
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
