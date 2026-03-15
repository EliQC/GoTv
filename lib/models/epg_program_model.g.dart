// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'epg_program_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class EpgProgramAdapter extends TypeAdapter<EpgProgram> {
  @override
  final int typeId = 3;

  @override
  EpgProgram read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return EpgProgram(
      channel: fields[0] as String,
      title: fields[1] as String,
      description: fields[2] as String,
      start: fields[3] as DateTime,
      end: fields[4] as DateTime,
    );
  }

  @override
  void write(BinaryWriter writer, EpgProgram obj) {
    writer
      ..writeByte(5)
      ..writeByte(0)
      ..write(obj.channel)
      ..writeByte(1)
      ..write(obj.title)
      ..writeByte(2)
      ..write(obj.description)
      ..writeByte(3)
      ..write(obj.start)
      ..writeByte(4)
      ..write(obj.end);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EpgProgramAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
