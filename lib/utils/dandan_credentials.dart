import 'dart:convert';

final Map<String, String> dandanCredentials = _loadCredentials();

Map<String, String> _loadCredentials() {
  const data = String.fromEnvironment('DANDAN_DATA');
  const mask = String.fromEnvironment('DANDAN_MASK');
  if (data.isEmpty && mask.isEmpty) {
    // Preserve upstream local builds and builds without credentials.
    return const {
      'id': String.fromEnvironment('DANDANAPI_APPID'),
      'value': String.fromEnvironment('DANDANAPI_KEY'),
    };
  }

  final bytes = base64Decode(data);
  final pad = base64Decode(mask);
  if (bytes.length != pad.length) {
    throw StateError('Invalid danmaku build configuration');
  }
  for (var i = 0; i < bytes.length; i++) {
    bytes[i] ^= pad[i];
  }
  final values = jsonDecode(utf8.decode(bytes)) as List;
  return {'id': values[0] as String, 'value': values[1] as String};
}
