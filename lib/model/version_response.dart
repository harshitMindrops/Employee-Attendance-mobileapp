class VersionResponse {
  final int versionCode;
  final String versionName;
  final String apkUrl;
  final bool forceUpdate;

  VersionResponse({
    required this.versionCode,
    required this.versionName,
    required this.apkUrl,
    required this.forceUpdate,
  });

  factory VersionResponse.fromJson(Map<String, dynamic> json) {
    return VersionResponse(
      versionCode: json['versionCode'] as int,
      versionName: json['versionName'] as String,
      apkUrl: json['apkUrl'] as String,
      forceUpdate: json['forceUpdate'] as bool,
    );
  }
}