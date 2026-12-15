import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

String requiredSecret(String name) {
  final value = Platform.environment[name];
  if (value == null || value.trim().isEmpty || value != value.trim()) {
    throw StateError('Check $name in the quest-private environment');
  }
  return value;
}

void main(List<String> arguments) {
  final data = utf8.encode(
    jsonEncode([
      requiredSecret('DANDANAPI_APPID'),
      requiredSecret('DANDANAPI_KEY'),
    ]),
  );

  // Both pieces ship in the client. This masks literals, not runtime access.
  final random = Random.secure();
  final mask = Uint8List(data.length);
  final masked = Uint8List(data.length);
  for (var i = 0; i < data.length; i++) {
    mask[i] = random.nextInt(256);
    masked[i] = data[i] ^ mask[i];
  }
  File(arguments.single).writeAsStringSync(
    jsonEncode({
      'DANDAN_DATA': base64Encode(masked),
      'DANDAN_MASK': base64Encode(mask),
    }),
  );
}
