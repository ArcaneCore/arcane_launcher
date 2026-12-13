class SettingEntity {
  int? id;
  int color;
  bool darkMode;

  static const defaultColor = 0xff4877ed;
  SettingEntity({this.id, this.color = defaultColor, this.darkMode = true});

  factory SettingEntity.fromMap(Map<String, Object?> map) {
    return SettingEntity(
      id: map['id'] as int?,
      color: map['color'] as int? ?? defaultColor,
      darkMode:
          map['dark_mode'] == null ||
          map['dark_mode'] == true ||
          map['dark_mode'] == 1,
    );
  }

  Map<String, Object?> toMap() {
    return {if (id != null) 'id': id, 'color': color, 'dark_mode': darkMode};
  }
}
