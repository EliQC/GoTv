import 'package:hive/hive.dart';

class FavoriteService {
  static const String boxName = 'favorites';

  Box get _box => Hive.box(boxName);

  bool isFavorite(int streamId) {
    return _box.containsKey(streamId);
  }

  void toggleFavorite(int streamId) {
    if (_box.containsKey(streamId)) {
      _box.delete(streamId);
    } else {
      _box.put(streamId, true);
    }
  }

  List<int> getFavorites() {
    return _box.keys.whereType<int>().toList();
  }
}
