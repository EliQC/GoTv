import 'package:hive/hive.dart';

part 'xtream_account_model.g.dart';

@HiveType(typeId: 0)
class XtreamAccount {
	@HiveField(0)
	final String id;

	@HiveField(1)
	final String name;

	@HiveField(2)
	final String serverUrl;

	@HiveField(3)
	final String username;

	@HiveField(4)
	final String password;

	const XtreamAccount({
		required this.id,
		required this.name,
		required this.serverUrl,
		required this.username,
		required this.password,
	});

	factory XtreamAccount.fromJson(Map<String, dynamic> json) {
		return XtreamAccount(
			id: json['id'] as String,
			name: json['name'] as String,
			serverUrl: json['serverUrl'] as String,
			username: json['username'] as String,
			password: json['password'] as String,
		);
	}

	Map<String, dynamic> toJson() {
		return {
			'id': id,
			'name': name,
			'serverUrl': serverUrl,
			'username': username,
			'password': password,
		};
	}
}
