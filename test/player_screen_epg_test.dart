import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gootv/features/player/player_screen.dart';
import 'package:gootv/models/channel_model.dart';
import 'package:gootv/models/xtream_account_model.dart';

void main() {
  testWidgets('updates selected channel title when changing channel from side list', (tester) async {
    final account = XtreamAccount(
      id: '1',
      name: 'Cuenta Demo',
      serverUrl: 'http://demo.local',
      username: 'user',
      password: 'pass',
    );

    final channels = [
      ChannelModel(streamId: 101, name: 'ESPN 1', icon: null),
      ChannelModel(streamId: 202, name: 'Discovery', icon: null),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: PlayerScreen(
          channels: channels,
          account: account,
          initialIndex: 0,
          enablePlayback: false,
        ),
      ),
    );

    await tester.pump();

    expect(find.text('ESPN 1'), findsWidgets);

    await tester.tap(find.text('Discovery'));
    await tester.pump();

    expect(find.text('Discovery'), findsWidgets);
  });
}
