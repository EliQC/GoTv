import 'package:flutter_test/flutter_test.dart';
import 'package:gootv/services/epg_service.dart';

void main() {
  group('EpgService.normalizeChannel', () {
    test('removes quality suffixes and numbers', () {
      expect(EpgService.normalizeChannel('ESPN 1 HD'), 'espn');
      expect(EpgService.normalizeChannel('FOX SPORTS 2'), 'fox sports');
      expect(EpgService.normalizeChannel('Latina HD'), 'latina');
    });

    test('normalizes punctuation and epg ids', () {
      expect(EpgService.normalizeChannel('foxsports2.us'), 'foxsports us');
      expect(EpgService.normalizeChannel('latina.pe'), 'latina pe');
    });
  });
}
