import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import '../models/epg_program_model.dart';

class EpgService {
  static const String _epgUrl =
      'https://epgshare01.online/epgshare01/epg_ripper_ALL_SOURCES1.xml.gz';
  static const String _epgBoxName = 'epg';
  static const String _epgMetaBoxName = 'epg_meta';
  static const String _epgLastUpdateKey = 'last_update';

  const EpgService();

  static String normalizeChannel(String name) {
    var normalized = name.toLowerCase().trim();

    const replacements = {
      'á': 'a',
      'é': 'e',
      'í': 'i',
      'ó': 'o',
      'ú': 'u',
      'ä': 'a',
      'ë': 'e',
      'ï': 'i',
      'ö': 'o',
      'ü': 'u',
      'ñ': 'n',
    };

    replacements.forEach((key, value) {
      normalized = normalized.replaceAll(key, value);
    });

    normalized = normalized
        .replaceAll(RegExp(r'\b(fhd|uhd|hd|sd|tv|channel|canal|4k)\b'), ' ')
        .replaceAll(RegExp(r'[0-9]+'), ' ')
        .replaceAll(RegExp(r'[^a-z\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    return normalized;
  }

  static Future<void> updateEpg({http.Client? client}) async {
    try {
      await _updateEpgInternal(client: client);
    } catch (_) {
      // Ignore EPG refresh failures and keep existing local cache.
    }
  }

  static Future<void> updateEpgForChannels(
    List<String> allowedChannels, {
    http.Client? client,
  }) async {
    try {
      await _updateEpgInternal(
        client: client,
        allowedChannels: allowedChannels,
      );
    } catch (_) {
      // Ignore EPG refresh failures and keep existing local cache.
    }
  }

  static Future<void> _updateEpgInternal({
    http.Client? client,
    List<String>? allowedChannels,
  }) async {
      final activeClient = client ?? http.Client();
      final response = await activeClient.get(Uri.parse(_epgUrl));
      if (response.statusCode != 200 || response.bodyBytes.isEmpty) return;

      final decompressedBytes = GZipDecoder().decodeBytes(response.bodyBytes);
      final xmlString = utf8.decode(decompressedBytes, allowMalformed: true);
      final document = XmlDocument.parse(xmlString);
      final channelAliases = _buildChannelAliases(document);
      final allowedKeys = _buildAllowedKeys(allowedChannels ?? const []);
      final programmes = document.findAllElements('programme');

      final box = Hive.box<List>(_epgBoxName);
      final indexedPrograms = <String, List<EpgProgram>>{};

      for (final programme in programmes) {
        final channelId = (programme.getAttribute('channel') ?? '').trim();
        if (channelId.isEmpty) continue;

        final aliases = channelAliases[channelId] ?? {_normalizeKey(channelId)};
        if (allowedKeys.isNotEmpty && !_aliasesMatchAllowed(aliases, allowedKeys)) {
          continue;
        }

        final title = programme.findElements('title').isNotEmpty
            ? programme.findElements('title').first.innerText.trim()
            : '';
        final desc = programme.findElements('desc').isNotEmpty
            ? programme.findElements('desc').first.innerText.trim()
            : '';

        final startRaw = programme.getAttribute('start') ?? '';
        final stopRaw = programme.getAttribute('stop') ?? '';

        final startDate = _parseXmltvDate(startRaw);
        final endDate = _parseXmltvDate(stopRaw);
        if (startDate == null || endDate == null) continue;

        final program =
          EpgProgram(
            channel: channelId,
            title: title,
            description: desc,
            start: startDate,
            end: endDate,
          );

        for (final key in aliases) {
          final list = indexedPrograms[key] ?? <EpgProgram>[];
          list.add(program);
          indexedPrograms[key] = list;
        }
      }

      await box.clear();
      for (final entry in indexedPrograms.entries) {
        entry.value.sort((a, b) => a.start.compareTo(b.start));
        await box.put(entry.key, entry.value);
      }

      final metaBox = Hive.box(_epgMetaBoxName);
      await metaBox.put(_epgLastUpdateKey, DateTime.now().toIso8601String());
  }

  static Future<void> updateEpgIfNeeded({
    http.Client? client,
    List<String>? allowedChannels,
  }) async {
    final metaBox = Hive.box(_epgMetaBoxName);
    final value = metaBox.get(_epgLastUpdateKey);
    DateTime? lastUpdate;

    if (value is String) {
      lastUpdate = DateTime.tryParse(value);
    }

    final shouldUpdate =
        lastUpdate == null || DateTime.now().difference(lastUpdate) >= const Duration(hours: 24);

    if (shouldUpdate) {
      await _updateEpgInternal(
        client: client,
        allowedChannels: allowedChannels,
      );
    }
  }

  static EpgProgram? getNow(String channelName) {
    final programs = _getProgramsForChannel(channelName);
    if (programs.isEmpty) return null;

    final now = DateTime.now();
    for (final p in programs) {
      if ((now.isAfter(p.start) || now.isAtSameMomentAs(p.start)) && now.isBefore(p.end)) {
        return p;
      }
    }

    return null;
  }

  static List<EpgProgram> getNowAndNextPrograms(String channelName) {
    final channelPrograms = _getProgramsForChannel(channelName);
    if (channelPrograms.isEmpty) return [];

    final now = DateTime.now();

    EpgProgram? current;
    for (final program in channelPrograms) {
      if ((now.isAfter(program.start) || now.isAtSameMomentAs(program.start)) &&
          now.isBefore(program.end)) {
        current = program;
      }
    }

    if (current == null) {
      if (channelPrograms.isNotEmpty) {
        return [channelPrograms.first];
      }
      return [];
    }

    final result = <EpgProgram>[current];
    for (final program in channelPrograms) {
      if (program.start.isAfter(current.start)) {
        result.add(program);
        break;
      }
    }

    return result;
  }

  static List<EpgProgram> _getProgramsForChannel(String channelName) {
    final box = Hive.box<List>(_epgBoxName);

    for (final key in _candidateKeys(channelName)) {
      final raw = box.get(key);
      final programs = _castProgramList(raw);
      if (programs.isNotEmpty) {
        programs.sort((a, b) => a.start.compareTo(b.start));
        return programs;
      }
    }

    return [];
  }

  static Set<String> _candidateKeys(String channelName) {
    final trimmed = channelName.trim();
    if (trimmed.isEmpty) return {};

    return {
      _normalizeKey(trimmed),
      _compactKey(trimmed),
    };
  }

  static Map<String, Set<String>> _buildChannelAliases(XmlDocument document) {
    final aliases = <String, Set<String>>{};

    for (final channelElement in document.findAllElements('channel')) {
      final id = (channelElement.getAttribute('id') ?? '').trim();
      if (id.isEmpty) continue;

      final keys = <String>{
        _normalizeKey(id),
        _compactKey(id),
      };

      for (final displayName in channelElement.findElements('display-name')) {
        final name = displayName.innerText.trim();
        if (name.isEmpty) continue;
        keys.add(_normalizeKey(name));
        keys.add(_compactKey(name));
      }

      aliases[id] = keys;
    }

    return aliases;
  }

  static List<EpgProgram> _castProgramList(dynamic raw) {
    if (raw is! List) return const [];
    return raw.whereType<EpgProgram>().toList();
  }

  static String _normalizeKey(String value) {
    return normalizeChannel(value);
  }

  static String _compactKey(String value) {
    final normalized = normalizeChannel(value);
    return normalized.replaceAll(RegExp(r'[^a-z0-9]'), '');
  }

  static DateTime? _parseXmltvDate(String value) {
    final trimmed = value.trim();
    if (trimmed.length < 14) return null;

    final digits = trimmed.substring(0, 14);
    final normalized =
        '${digits.substring(0, 4)}-${digits.substring(4, 6)}-${digits.substring(6, 8)} '
        '${digits.substring(8, 10)}:${digits.substring(10, 12)}:${digits.substring(12, 14)}';

    return DateTime.tryParse(normalized);
  }

  static Set<String> _buildAllowedKeys(List<String> channelNames) {
    final keys = <String>{};
    for (final name in channelNames) {
      final trimmed = name.trim();
      if (trimmed.isEmpty) continue;
      keys.add(_normalizeKey(trimmed));
      keys.add(_compactKey(trimmed));
    }
    return keys;
  }

  static bool _aliasesMatchAllowed(Set<String> aliases, Set<String> allowedKeys) {
    for (final alias in aliases) {
      final normalizedAlias = _normalizeKey(alias);
      final compactAlias = _compactKey(alias);

      for (final allowed in allowedKeys) {
        if (normalizedAlias.contains(allowed) || allowed.contains(normalizedAlias)) {
          return true;
        }
        if (compactAlias.contains(allowed) || allowed.contains(compactAlias)) {
          return true;
        }
      }
    }
    return false;
  }

}
