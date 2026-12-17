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

List<String> _localCredentials(String directory) {
  final file = Directory(directory)
      .listSync(followLinks: false)
      .whereType<File>()
      .where((entry) => entry.path.toLowerCase().endsWith('.txt'))
      .single;
  final lines = file.readAsLinesSync();
  if (lines.length < 2 ||
      lines.take(2).any((line) => line.trim().isEmpty || line != line.trim()) ||
      lines.skip(2).any((line) => line.trim().isNotEmpty)) {
    throw const FormatException();
  }
  return lines.take(2).toList();
}

void main(List<String> arguments) {
  late final List<String> credentials;
  if (arguments.length == 3 && arguments[1] == '--local-dir') {
    try {
      credentials = _localCredentials(arguments[2]);
    } catch (_) {
      stderr.writeln('Expected one UTF-8 TXT containing two nonempty lines.');
      exitCode = 1;
      return;
    }
  } else if (arguments.length == 1) {
    credentials = [
      requiredSecret('DANDANAPI_APPID'),
      requiredSecret('DANDANAPI_KEY'),
    ];
  } else {
    throw ArgumentError('Expected output file and optional --local-dir path.');
  }
  final data = utf8.encode(jsonEncode(credentials));

  // Both pieces ship in the client. This masks literals, not runtime access.
  final random = Random.secure();
  final mask = Uint8List(data.length);
  final masked = Uint8List(data.length);
  for (var i = 0; i < data.length; i++) {
    mask[i] = random.nextInt(256);
    masked[i] = data[i] ^ mask[i];
  }
  File(arguments.first).writeAsStringSync(
    jsonEncode({
      'DANDAN_DATA': base64Encode(masked),
      'DANDAN_MASK': base64Encode(mask),
    }),
  );
}
