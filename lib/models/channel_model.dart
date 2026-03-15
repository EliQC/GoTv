class ChannelModel {
	final int streamId;
	final String name;
	final String? icon;

	ChannelModel({
		required this.streamId,
		required this.name,
		this.icon,
	});

	factory ChannelModel.fromJson(Map<String, dynamic> json) {
		return ChannelModel(
			streamId: json['stream_id'],
			name: json['name'],
			icon: json['stream_icon'],
		);
	}
}
