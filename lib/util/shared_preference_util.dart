import 'dart:convert';
import 'dart:io';

import 'package:arcane_launcher/schema/setting.dart';
import 'package:path/path.dart' as p;

/// Read the former Windows shared_preferences file directly. Calling the old
/// plugin's getInstance() also created the application support directory.
class SharedPreferenceUtil {
  SharedPreferenceUtil({this.roamingDirectory});

  final String? roamingDirectory;

  Future<SettingEntity?> legacyTheme() async {
    final base =
        roamingDirectory ??
        (Platform.isWindows ? Platform.environment['APPDATA'] : null);
    if (base == null || !p.isAbsolute(base)) return null;
    // CompanyName / ProductName of the legacy Windows runner.
    final file = File(
      p.join(base, 'com.example', 'arcane_launcher', 'shared_preferences.json'),
    );
    if (!await file.exists()) return null;
    final text = await file.readAsString();
    if (text.trim().isEmpty) return null;
    final prefs = jsonDecode(text) as Map;
    if (!prefs.containsKey('flutter.color') &&
        !prefs.containsKey('flutter.dark_mode')) {
      return null;
    }
    return SettingEntity.fromMap({
      'color': prefs['flutter.color'],
      'dark_mode': prefs['flutter.dark_mode'],
    });
  }
}
