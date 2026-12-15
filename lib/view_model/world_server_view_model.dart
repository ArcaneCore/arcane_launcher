import 'package:arcane_launcher/core/service_process.dart';
import 'package:arcane_launcher/view_model/config_view_model.dart';

class WorldServerViewModel extends ConfigViewModel {
  WorldServerViewModel(super.servers, super.manager, {super.catalog});

  @override
  ServiceKind get kind => ServiceKind.world;
}
