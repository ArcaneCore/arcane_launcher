import 'package:arcane_launcher/core/service_process.dart';
import 'package:arcane_launcher/view_model/service_view_model.dart';

class MysqldViewModel extends ServiceViewModel {
  MysqldViewModel(super.servers, super.manager);

  @override
  ServiceKind get kind => ServiceKind.mysql;
}
