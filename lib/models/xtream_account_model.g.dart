// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'xtream_account_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class XtreamAccountAdapter extends TypeAdapter<XtreamAccount> {
  @override
  final int typeId = 0;

  @override
  XtreamAccount read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return XtreamAccount(
      id: fields[0] as String,
      name: fields[1] as String,
      serverUrl: fields[2] as String,
      username: fields[3] as String,
      password: fields[4] as String,
    );
  }

  @override
  void write(BinaryWriter writer, XtreamAccount obj) {
    writer
      ..writeByte(5)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.name)
      ..writeByte(2)
      ..write(obj.serverUrl)
      ..writeByte(3)
      ..write(obj.username)
      ..writeByte(4)
      ..write(obj.password);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is XtreamAccountAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
