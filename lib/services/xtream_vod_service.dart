import 'dart:convert';

import 'package:http/http.dart' as http;

/// Minimal VOD model for Xtream Codes responses.
class MovieModel {
  final int streamId;
  final String name;
  final String streamIcon;
  final String categoryId;
  final String containerExtension;

  const MovieModel({
    required this.streamId,
    required this.name,
    required this.streamIcon,
    required this.categoryId,
    required this.containerExtension,
  });

  factory MovieModel.fromJson(Map<String, dynamic> json) {
    return MovieModel(
      streamId: int.tryParse('${json['stream_id'] ?? 0}') ?? 0,
      name: '${json['name'] ?? ''}',
      streamIcon: '${json['stream_icon'] ?? ''}',
      categoryId: '${json['category_id'] ?? ''}',
      containerExtension: '${json['container_extension'] ?? ''}',
    );
  }
}

class VodCategoryModel {
  final String categoryId;
  final String categoryName;

  const VodCategoryModel({
    required this.categoryId,
    required this.categoryName,
  });

  factory VodCategoryModel.fromJson(Map<String, dynamic> json) {
    return VodCategoryModel(
      categoryId: '${json['category_id'] ?? ''}',
      categoryName: '${json['category_name'] ?? ''}',
    );
  }
}

/// Service for fetching VOD (movies) from Xtream Codes API.
class XtreamVodService {
  static const String _serverBase = 'http://192.168.10.2:80';

  const XtreamVodService();

  Future<List<MovieModel>> getVodStreams({
    required String username,
    required String password,
  }) async {
    final uri = Uri.parse(
      '$_serverBase/player_api.php?username=$username&password=$password&action=get_vod_streams',
    );

    try {
      final response = await http.get(uri);

      if (response.statusCode != 200) {
        throw Exception('VOD request failed with status ${response.statusCode}');
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! List) {
        throw Exception('Unexpected VOD response format');
      }

      return decoded
          .whereType<Map<String, dynamic>>()
          .map(MovieModel.fromJson)
          .toList();
    } catch (e) {
      // Keep a predictable return type for the app while surfacing the error.
      throw Exception('Unable to fetch VOD streams: $e');
    }
  }

  Future<List<VodCategoryModel>> getVodCategories({
    required String username,
    required String password,
  }) async {
    final uri = Uri.parse(
      '$_serverBase/player_api.php?username=$username&password=$password&action=get_vod_categories',
    );

    try {
      final response = await http.get(uri);

      if (response.statusCode != 200) {
        throw Exception('VOD categories request failed with status ${response.statusCode}');
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! List) {
        throw Exception('Unexpected VOD categories response format');
      }

      return decoded
          .whereType<Map<String, dynamic>>()
          .map(VodCategoryModel.fromJson)
          .where((category) => category.categoryId.isNotEmpty)
          .toList();
    } catch (e) {
      throw Exception('Unable to fetch VOD categories: $e');
    }
  }
}
