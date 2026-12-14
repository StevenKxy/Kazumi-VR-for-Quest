import 'dart:io';

class AppExit {
  AppExit._();

  static Future<Never> quit() async => exit(0);
}
