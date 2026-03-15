import 'package:hive/hive.dart';

part 'epg_program_model.g.dart';

@HiveType(typeId: 3)
class EpgProgram extends HiveObject {
  @HiveField(0)
  String channel;

  @HiveField(1)
  String title;

  @HiveField(2)
  String description;

  @HiveField(3)
  DateTime start;

  @HiveField(4)
  DateTime end;

  EpgProgram({
    required this.channel,
    required this.title,
    required this.description,
    required this.start,
    required this.end,
  });
}
