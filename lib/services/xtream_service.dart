import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:http/http.dart' as http;

import '../models/category_model.dart';
import '../models/channel_model.dart';
import '../models/xtream_account_model.dart';

class XtreamService {
  const XtreamService();

  Future<bool> validateAccount(XtreamAccount account) async {
    try {
      final server = account.serverUrl.replaceAll(RegExp(r'/$'), '');

      final url =
          '$server/player_api.php?username=${account.username}&password=${account.password}';

      final response = await http.get(Uri.parse(url));

      if (response.statusCode != 200) {
        return false;
      }

      final data = jsonDecode(response.body);

      if (data['user_info'] != null && data['user_info']['auth'] == 1) {
        return true;
      }

      return false;
    } catch (e) {
      debugPrint('Xtream validation error: $e');
      return false;
    }
  }

  Future<List<CategoryModel>> getLiveCategories(XtreamAccount account) async {
    try {
      final server = account.serverUrl.replaceAll(RegExp(r'/$'), '');

      final url =
          '$server/player_api.php?username=${account.username}&password=${account.password}&action=get_live_categories';

      final response = await http.get(Uri.parse(url));

      if (response.statusCode != 200) {
        return [];
      }

      final List data = jsonDecode(response.body);

      return data.map((json) => CategoryModel.fromJson(json)).toList();
    } catch (e) {
      debugPrint('Error loading categories: $e');
      return [];
    }
  }

  Future<List<ChannelModel>> getLiveStreams(
    XtreamAccount account,
    String categoryId,
  ) async {
    try {
      final server = account.serverUrl.replaceAll(RegExp(r'/$'), '');

      final categoryQuery =
          categoryId == 'all' ? '' : '&category_id=$categoryId';
      final url =
          '$server/player_api.php?username=${account.username}&password=${account.password}&action=get_live_streams$categoryQuery';

      final response = await http.get(Uri.parse(url));

      if (response.statusCode != 200) {
        return [];
      }

      final List data = jsonDecode(response.body);

      return data.map((json) => ChannelModel.fromJson(json)).toList();
    } catch (e) {
      debugPrint('Error loading streams: $e');
      return [];
    }
  }
}