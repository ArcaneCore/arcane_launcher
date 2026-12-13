import 'package:arcane_launcher/schema/setting.dart';
import 'package:arcane_launcher/util/yaml_store.dart';
import 'package:signals/signals.dart';

class SettingViewModel {
  SettingViewModel(this._store);
  final YamlStore _store;
  final _setting = signal(SettingEntity());

  SettingEntity get setting => _setting.value;

  Future<void> fetch() async {
    _setting.value = SettingEntity.fromMap(
      await _store.read(YamlStore.settings) ?? {},
    );
  }

  Future<void> _save(SettingEntity value) async {
    if (_store.sessionOnly) {
      _setting.value = value;
      return;
    }
    await _store.commit({
      YamlStore.settings: {'schema_version': 1, ...value.toMap()},
    });
    _setting.value = value;
  }

  Future<void> updateColor(int color) =>
      _save(SettingEntity(color: color, darkMode: setting.darkMode));

  Future<void> toggleBrightness() =>
      _save(SettingEntity(color: setting.color, darkMode: !setting.darkMode));
}
